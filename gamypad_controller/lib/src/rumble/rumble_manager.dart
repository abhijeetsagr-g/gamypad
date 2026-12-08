import 'dart:async';
import 'dart:math' as math;

import 'package:gamypad_controller/src/rumble/vibrator.dart';
import 'package:protocol/protocol.dart';

/// Turns rumble messages from the PC into vibration on the phone.
///
/// A phone has one actuator, not a strong and a weak motor, so every playing
/// effect is reduced to `max(strong, weak)` and the loudest playing effect
/// wins. Both numbers stay in the protocol so better hardware can use them
/// later.
///
/// Plain Dart: it owns timers and talks to a [VibratorDriver], nothing else,
/// and it never touches the input path.
///
/// Safety properties, all of which have tests:
///  * every effect ends on its own after a bounded time, so a lost `stop`
///    datagram (this is UDP) cannot leave the phone buzzing;
///  * a restarted or replaced effect never stacks;
///  * the number of tracked effects is bounded;
///  * [cancelAll] always cancels the vibrator, and runs on disable, dispose,
///    disconnect and reconnect (see `rumble_provider.dart`).
class RumbleManager {
  RumbleManager({
    required this.vibrator,
    int Function()? nowMs,
    this.maxEffectDuration = const Duration(seconds: 10),
    this.maxEffects = 32,
    this.log,
  }) : _nowMs = nowMs ?? _monotonicNowMs() {
    unawaited(_loadCapabilities());
  }

  final VibratorDriver vibrator;

  /// Upper bound on any single effect, and the stand-in for Linux's
  /// "duration 0 = until stopped".
  final Duration maxEffectDuration;

  /// Most effects tracked at once; the oldest is evicted past this.
  final int maxEffects;

  /// Diagnostics sink (one line per call), or null for silence. Purely
  /// observational: it never changes what the vibrator is told.
  final void Function(String line)? log;

  /// How many platform vibrate() calls were issued, and how many requests were
  /// folded into an already-running vibration. See the diagnostics lines.
  int issuedCalls = 0;
  int dedupedCalls = 0;

  /// Without amplitude control the motor is on or off, so very faint effects
  /// (below 12.5% of full scale) are dropped rather than buzzing at full
  /// strength.
  static const onOffThreshold = 8192;

  /// Phones without amplitude control get intensity by pulsing the motor:
  /// `duty`% of every [pwmPeriodMs] on. A duty below [pwmMinDuty] is too short
  /// for a rotating motor to spin up, and from [pwmContinuousDuty] up the
  /// pulses are not worth it, so that is a plain continuous buzz.
  static const pwmPeriodMs = 60;
  static const pwmMinDuty = 25;
  static const pwmContinuousDuty = 90;

  /// A change smaller than this many amplitude steps (out of 255) is not worth
  /// restarting the motor for.
  static const amplitudeStep = 8;

  /// Every vibrate() replaces the running vibration, so a game changing
  /// intensity every frame would keep restarting the motor and never let it
  /// settle. Changes are applied at most this often; the latest one wins.
  static const minReissueIntervalMs = 40;

  /// How long before the running vibration ends it is topped up, if the effect
  /// has been extended meanwhile.
  static const topUpGuardMs = 60;

  /// Two requests whose end times differ by less than this are the same
  /// vibration. Stops a game that restarts an effect every frame from
  /// re-issuing a platform call every frame.
  static const _endTolerance = 50;

  final int Function() _nowMs;
  final Map<int, _Effect> _effects = {};

  VibratorCapabilities? _capabilities;
  bool _enabled = false;
  bool _disposed = false;

  // What the vibrator was last told to do, to avoid redundant calls. The key is
  // the amplitude (1..255), or the duty percent without amplitude control.
  int? _nativeKey;
  int _nativeUntilMs = 0;
  int _lastIssueMs = 0;
  Timer? _rateTimer;
  Timer? _topUpTimer;

  bool get enabled => _enabled;

  /// Effects currently tracked (waiting out a delay, or playing).
  int get activeEffectCount => _effects.length;

  /// Turning this off silences the phone immediately and makes
  /// [handle] ignore everything.
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (!value) cancelAll();
  }

  /// Feeds one message in. Anything that is not rumble is ignored, as is
  /// everything while [enabled] is false.
  void handle(Message message) {
    if (message is! RumbleMessage || !_enabled || _disposed) return;
    _logReceived(message);
    switch (message) {
      case RumbleEffectStart():
        _start(message);
      case RumbleEffectStop(:final effectId):
        if (_remove(effectId)) _apply();
      case RumbleEffectRemove(:final effectId):
        if (_remove(effectId)) _apply();
      case RumbleStopAll():
        cancelAll();
    }
  }

  /// Forgets every effect and stops the vibrator, unconditionally.
  void cancelAll() {
    for (final effect in _effects.values) {
      effect.cancelTimers();
    }
    _effects.clear();
    _nativeKey = null;
    _clearTimers();
    unawaited(_safely(vibrator.cancel));
  }

  void dispose() {
    if (_disposed) return;
    cancelAll();
    _disposed = true;
  }

  // --- effects ---------------------------------------------------------

  void _start(RumbleEffectStart m) {
    // A start for a known id is a restart/replace, never a second copy.
    _remove(m.effectId);
    while (_effects.length >= maxEffects) {
      _remove(_effects.keys.first);
    }

    final level = math.max(m.strong, m.weak);
    final maxMs = maxEffectDuration.inMilliseconds;
    final durationMs = m.durationMs == 0
        ? maxMs
        : math.min(m.durationMs, maxMs);
    final delayMs = math.min(m.delayMs, maxMs);

    if (level == 0) {
      // A silent effect has nothing to play, but it may have replaced a loud
      // one just above.
      _apply();
      return;
    }

    final effect = _Effect(
      id: m.effectId,
      level: level,
      durationMs: durationMs,
    );
    _effects[effect.id] = effect;

    if (delayMs == 0) {
      _begin(effect);
    } else {
      effect.delayTimer = Timer(
        Duration(milliseconds: delayMs),
        () => _begin(effect),
      );
      _apply(); // the effect it replaced, if any, is gone
    }
  }

  void _begin(_Effect effect) {
    if (!identical(_effects[effect.id], effect)) return;
    effect.delayTimer = null;
    effect.endsAtMs = _nowMs() + effect.durationMs;
    effect.endTimer = Timer(
      Duration(milliseconds: effect.durationMs),
      () => _finish(effect),
    );
    _apply();
  }

  void _finish(_Effect effect) {
    if (!identical(_effects[effect.id], effect)) return;
    _remove(effect.id);
    _apply();
  }

  bool _remove(int id) {
    final effect = _effects.remove(id);
    if (effect == null) return false;
    effect.cancelTimers();
    return true;
  }

  // --- vibrator --------------------------------------------------------

  Future<void> _loadCapabilities() async {
    try {
      _capabilities = await vibrator.capabilities();
    } catch (_) {
      _capabilities = VibratorCapabilities.none;
    }
    log?.call(
      '[rumble] capabilities: hasVibrator=${_capabilities!.hasVibrator} '
      'hasAmplitudeControl=${_capabilities!.hasAmplitudeControl}',
    );
    if (!_disposed) _apply();
  }

  /// Works out what the single actuator should be doing right now and tells
  /// it, but only if that differs from what it is already doing.
  void _apply() {
    final caps = _capabilities;
    if (caps == null) return; // _loadCapabilities re-applies once known
    if (_disposed || !_enabled || !caps.hasVibrator) {
      _silence();
      return;
    }

    final now = _nowMs();
    var level = 0;
    var until = 0;
    for (final effect in _effects.values) {
      final end = effect.endsAtMs;
      if (end == null || end <= now) continue; // delayed, or already over
      if (effect.level > level) {
        level = effect.level;
        until = end;
      } else if (effect.level == level && end > until) {
        until = end;
      }
    }

    if (level == 0 || (!caps.hasAmplitudeControl && level < onOffThreshold)) {
      if (level != 0) {
        log?.call(
          '[rumble] DROPPED: level=$level (${_pct(level)}%) is below the '
          'on/off threshold $onOffThreshold and the phone has no amplitude '
          'control',
        );
      }
      _silence();
      return;
    }

    // How to ask this phone for this level.
    final int key;
    final int amplitude;
    int? duty;
    if (caps.hasAmplitudeControl) {
      amplitude = (level * 255 / rumbleMagnitudeMax).round().clamp(1, 255);
      key = amplitude;
    } else {
      amplitude = VibratorDriver.defaultAmplitude;
      final percent = (level * 100 / rumbleMagnitudeMax).round().clamp(
        pwmMinDuty,
        100,
      );
      if (percent >= pwmContinuousDuty) {
        key = 100; // continuous
      } else {
        key = ((percent / 5).round() * 5).clamp(pwmMinDuty, 95);
        duty = key;
      }
    }

    // The vibrator stops by itself at _nativeUntilMs.
    if (_nativeKey != null && now >= _nativeUntilMs) _nativeKey = null;

    if (_nativeKey != null) {
      final changed =
          (key - _nativeKey!).abs() >=
          (caps.hasAmplitudeControl ? amplitudeStep : 1);
      if (changed) {
        final wait = _lastIssueMs + minReissueIntervalMs - now;
        if (wait > 0) {
          // Too soon to restart the motor; apply the latest state shortly.
          _rateTimer ??= Timer(Duration(milliseconds: wait), () {
            _rateTimer = null;
            _apply();
          });
          dedupedCalls++;
          return;
        }
      } else {
        // Same intensity. Only touch the vibrator if it is about to run out
        // while the effect has been extended (a game re-sending every frame).
        final runningOut =
            until > _nativeUntilMs + _endTolerance &&
            _nativeUntilMs - now <= topUpGuardMs;
        if (!runningOut) {
          dedupedCalls++;
          return;
        }
      }
    }

    _issue(
      now: now,
      level: level,
      until: until,
      key: key,
      amplitude: amplitude,
      duty: duty,
      hasAmplitudeControl: caps.hasAmplitudeControl,
    );
  }

  void _issue({
    required int now,
    required int level,
    required int until,
    required int key,
    required int amplitude,
    required int? duty,
    required bool hasAmplitudeControl,
  }) {
    _clearTimers();
    _nativeKey = key;
    _nativeUntilMs = until;
    _lastIssueMs = now;
    issuedCalls++;
    final mode = hasAmplitudeControl
        ? 'amplitude=$amplitude/255'
        : duty != null
        ? 'no amplitude control: pulsed, duty=$duty% period=${pwmPeriodMs}ms'
        : 'no amplitude control: continuous full-strength buzz';
    log?.call(
      '[rumble] vibrate: level=$level (${_pct(level)}%) -> $mode '
      'duration=${until - now}ms '
      'amplitudeControl=$hasAmplitudeControl '
      '[issued=$issuedCalls deduped=$dedupedCalls]',
    );
    unawaited(
      _safely(
        () => vibrator.vibrate(
          durationMs: until - now,
          amplitude: amplitude,
          dutyPercent: duty,
          periodMs: duty == null ? null : pwmPeriodMs,
        ),
      ),
    );

    // If the effect is extended while this runs, renew it just before it ends.
    final topUpIn = until - now - topUpGuardMs;
    if (topUpIn > 0) {
      _topUpTimer = Timer(Duration(milliseconds: topUpIn), () {
        _topUpTimer = null;
        _apply();
      });
    }
  }

  void _clearTimers() {
    _rateTimer?.cancel();
    _rateTimer = null;
    _topUpTimer?.cancel();
    _topUpTimer = null;
  }

  void _silence() {
    _clearTimers();
    if (_nativeKey == null) return;
    _nativeKey = null;
    log?.call('[rumble] cancel');
    unawaited(_safely(vibrator.cancel));
  }

  Future<void> _safely(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {
      // Vibration is best-effort; it must never take the app down.
    }
  }

  static int _pct(int level) => (level * 100 / rumbleMagnitudeMax).round();

  void _logReceived(RumbleMessage message) {
    final out = log;
    if (out == null) return;
    switch (message) {
      case RumbleEffectStart():
        out(
          '[rumble] rx effect_start id=${message.effectId} '
          'strong=${message.strong} weak=${message.weak} '
          'duration=${message.durationMs}ms delay=${message.delayMs}ms '
          '(max=${math.max(message.strong, message.weak)}, '
          '${_pct(math.max(message.strong, message.weak))}%)',
        );
      case RumbleEffectStop():
        out('[rumble] rx effect_stop id=${message.effectId}');
      case RumbleEffectRemove():
        out('[rumble] rx effect_remove id=${message.effectId}');
      case RumbleStopAll():
        out('[rumble] rx stop_all');
    }
  }

  static int Function() _monotonicNowMs() {
    final clock = Stopwatch()..start();
    return () => clock.elapsedMilliseconds;
  }
}

class _Effect {
  _Effect({required this.id, required this.level, required this.durationMs});

  final int id;

  /// `max(strong, weak)`, 1..65535.
  final int level;
  final int durationMs;

  Timer? delayTimer;
  Timer? endTimer;

  /// Set once the delay has elapsed and the effect is playing.
  int? endsAtMs;

  void cancelTimers() {
    delayTimer?.cancel();
    delayTimer = null;
    endTimer?.cancel();
    endTimer = null;
  }
}
