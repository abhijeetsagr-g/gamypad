import 'package:flutter_test/flutter_test.dart';
import 'package:gamypad_controller/src/rumble/rumble_manager.dart';
import 'package:gamypad_controller/src/rumble/vibrator.dart';
import 'package:gamypad_controller/src/settings/setting_model.dart';
import 'package:protocol/protocol.dart';

class _Call {
  _Call.vibrate(
    this.durationMs,
    this.amplitude,
    this.duty,
    this.periodMs,
    this.atMs,
  ) : cancel = false;
  _Call.cancel(this.atMs)
    : durationMs = null,
      amplitude = null,
      duty = null,
      periodMs = null,
      cancel = true;

  /// Fake-clock time at which the call was made.
  final int atMs;

  final int? durationMs;
  final int? amplitude;
  final int? duty;
  final int? periodMs;
  final bool cancel;

  @override
  String toString() =>
      cancel ? 'cancel' : 'vibrate($durationMs ms, $amplitude)';
}

class _FakeVibrator implements VibratorDriver {
  _FakeVibrator({
    this.hasVibrator = true,
    this.hasAmplitudeControl = true,
    this.failing = false,
    this.clock,
  });

  final int Function()? clock;
  int get _now => clock?.call() ?? 0;

  final bool hasVibrator;
  final bool hasAmplitudeControl;
  final bool failing;
  final calls = <_Call>[];

  List<_Call> get vibrations => calls.where((c) => !c.cancel).toList();

  @override
  Future<VibratorCapabilities> capabilities() async => VibratorCapabilities(
    hasVibrator: hasVibrator,
    hasAmplitudeControl: hasAmplitudeControl,
  );

  @override
  Future<void> vibrate({
    required int durationMs,
    required int amplitude,
    int? dutyPercent,
    int? periodMs,
  }) async {
    calls.add(
      _Call.vibrate(durationMs, amplitude, dutyPercent, periodMs, _now),
    );
    if (failing) throw StateError('vibrator exploded');
  }

  @override
  Future<void> cancel() async {
    calls.add(_Call.cancel(_now));
    if (failing) throw StateError('vibrator exploded');
  }
}

RumbleEffectStart _start(
  int id, {
  int strong = 65535,
  int weak = 0,
  int durationMs = 1000,
  int delayMs = 0,
}) => RumbleEffectStart(
  effectId: id,
  strong: strong,
  weak: weak,
  durationMs: durationMs,
  delayMs: delayMs,
);

void main() {
  /// Runs [body] on a fake clock with an enabled manager whose capabilities
  /// have already loaded.
  void scenario(
    String name,
    void Function(FakeAsync async, RumbleManager manager, _FakeVibrator v)
    body, {
    _FakeVibrator? vibrator,
    bool enabled = true,
  }) {
    test(name, () {
      fakeAsync((async) {
        final v = vibrator ?? _FakeVibrator();
        final manager = RumbleManager(
          vibrator: v,
          nowMs: () => async.elapsed.inMilliseconds,
        );
        manager.enabled = enabled;
        async.flushMicrotasks(); // capabilities load
        body(async, manager, v);
        manager.dispose();
      });
    });
  }

  group('mapping', () {
    scenario('full strong magnitude is full amplitude', (async, m, v) {
      m.handle(_start(1));
      async.flushMicrotasks();
      expect(v.vibrations.single.amplitude, 255);
      expect(v.vibrations.single.durationMs, 1000);
    });

    scenario('the stronger of strong and weak wins', (async, m, v) {
      m.handle(_start(1, strong: 10000, weak: 65535));
      async.flushMicrotasks();
      expect(v.vibrations.single.amplitude, 255);
    });

    scenario('half magnitude is about half amplitude', (async, m, v) {
      m.handle(_start(1, strong: 32768));
      async.flushMicrotasks();
      expect(v.vibrations.single.amplitude, 128);
    });

    scenario('a tiny magnitude still vibrates at amplitude 1', (async, m, v) {
      m.handle(_start(1, strong: 1));
      async.flushMicrotasks();
      expect(v.vibrations.single.amplitude, 1);
    });

    scenario('zero magnitude does nothing', (async, m, v) {
      m.handle(_start(1, strong: 0, weak: 0));
      async.flushMicrotasks();
      expect(v.vibrations, isEmpty);
      expect(m.activeEffectCount, 0);
    });
  });

  group('lifecycle', () {
    scenario('an effect ends by itself after its duration', (async, m, v) {
      m.handle(_start(1, durationMs: 500));
      async.flushMicrotasks();
      expect(m.activeEffectCount, 1);
      async.elapse(const Duration(milliseconds: 499));
      expect(m.activeEffectCount, 1);
      async.elapse(const Duration(milliseconds: 2));
      async.flushMicrotasks();
      expect(m.activeEffectCount, 0);
      expect(v.calls.last.cancel, true);
    });

    scenario('stop cancels the effect', (async, m, v) {
      m.handle(_start(1));
      m.handle(const RumbleEffectStop(effectId: 1));
      async.flushMicrotasks();
      expect(m.activeEffectCount, 0);
      expect(v.calls.last.cancel, true);
    });

    scenario('remove cancels the effect', (async, m, v) {
      m.handle(_start(1));
      m.handle(const RumbleEffectRemove(effectId: 1));
      async.flushMicrotasks();
      expect(m.activeEffectCount, 0);
      expect(v.calls.last.cancel, true);
    });

    scenario('stopping an unknown id is harmless', (async, m, v) {
      m.handle(const RumbleEffectStop(effectId: 99));
      m.handle(const RumbleEffectRemove(effectId: 99));
      async.flushMicrotasks();
      expect(v.calls, isEmpty);
    });

    scenario('stop_all cancels everything', (async, m, v) {
      m.handle(_start(1));
      m.handle(_start(2, strong: 20000));
      m.handle(const RumbleStopAll());
      async.flushMicrotasks();
      expect(m.activeEffectCount, 0);
      expect(v.calls.last.cancel, true);
      async.elapse(const Duration(seconds: 30)); // nothing fires later
      async.flushMicrotasks();
      expect(v.vibrations.length, 1); // only the original start
    });

    scenario('a delayed effect waits, then plays', (async, m, v) {
      m.handle(_start(1, delayMs: 300, durationMs: 400));
      async.flushMicrotasks();
      expect(v.vibrations, isEmpty);
      async.elapse(const Duration(milliseconds: 299));
      async.flushMicrotasks();
      expect(v.vibrations, isEmpty);
      async.elapse(const Duration(milliseconds: 2));
      async.flushMicrotasks();
      expect(v.vibrations.single.durationMs, 400); // timer fired at 300 ms
    });

    scenario('stopping during the delay means it never plays', (async, m, v) {
      m.handle(_start(1, delayMs: 300));
      m.handle(const RumbleEffectStop(effectId: 1));
      async.elapse(const Duration(seconds: 2));
      async.flushMicrotasks();
      expect(v.vibrations, isEmpty);
    });
  });

  group('several effects, one actuator', () {
    scenario('the louder effect wins, then the quieter takes over', (
      async,
      m,
      v,
    ) {
      m.handle(_start(1, strong: 20000, durationMs: 2000));
      m.handle(_start(2, strong: 60000, durationMs: 500));
      async.flushMicrotasks();
      // The change is applied once the motor has had its minimum run.
      async.elapse(
        const Duration(milliseconds: RumbleManager.minReissueIntervalMs + 1),
      );
      async.flushMicrotasks();
      expect(v.vibrations.last.amplitude, 233); // 60000 -> 233

      async.elapse(const Duration(milliseconds: 501));
      async.flushMicrotasks();
      final after = v.vibrations.last;
      expect(after.amplitude, 78); // 20000 -> 78
      expect(after.durationMs, 1500); // switched at 500 ms; ends at 2000 ms
    });

    scenario('stopping the loud effect drops back to the quiet one', (
      async,
      m,
      v,
    ) {
      m.handle(_start(1, strong: 20000, durationMs: 2000));
      m.handle(_start(2, strong: 60000, durationMs: 2000));
      m.handle(const RumbleEffectStop(effectId: 2));
      async.flushMicrotasks();
      expect(v.vibrations.last.amplitude, 78);
    });
  });

  group('replacement and spam', () {
    scenario('restarting an id replaces it, never stacks', (async, m, v) {
      m.handle(_start(1, strong: 65535, durationMs: 5000));
      m.handle(_start(1, strong: 10000, durationMs: 200));
      async.flushMicrotasks();
      expect(m.activeEffectCount, 1);
      async.elapse(
        const Duration(milliseconds: RumbleManager.minReissueIntervalMs + 1),
      );
      async.flushMicrotasks();
      expect(v.vibrations.last.amplitude, 39);
      async.elapse(const Duration(milliseconds: 201));
      async.flushMicrotasks();
      expect(m.activeEffectCount, 0);
      // The first effect's 5 s timer was cancelled, not left to fire.
      async.elapse(const Duration(seconds: 10));
      async.flushMicrotasks();
      expect(v.calls.last.cancel, true);
    });

    scenario(
      'a game restarting an effect every frame does not flood the vibrator',
      (async, m, v) {
        for (var i = 0; i < 120; i++) {
          m.handle(_start(1, durationMs: 1000));
          async.elapse(const Duration(milliseconds: 16));
          async.flushMicrotasks();
        }
        expect(m.activeEffectCount, 1);
        // ~1.9 s of play: one re-issue every ~50 ms, not one per frame.
        expect(v.vibrations.length < 60, true);
      },
    );

    scenario('a flood of distinct ids is bounded', (async, m, v) {
      for (var i = 0; i < 500; i++) {
        m.handle(_start(i, durationMs: 5000));
      }
      expect(m.activeEffectCount <= 32, true);
    });
  });

  group('bounds', () {
    scenario('duration 0 (until stopped) is capped', (async, m, v) {
      m.handle(_start(1, durationMs: 0));
      async.flushMicrotasks();
      expect(v.vibrations.single.durationMs, 10000);
      async.elapse(const Duration(milliseconds: 10001));
      async.flushMicrotasks();
      expect(m.activeEffectCount, 0);
    });

    scenario('a huge duration is capped', (async, m, v) {
      m.handle(_start(1, durationMs: 65535));
      async.flushMicrotasks();
      expect(v.vibrations.single.durationMs, 10000);
    });

    scenario('a huge delay is capped too', (async, m, v) {
      m.handle(_start(1, delayMs: 65535, durationMs: 100));
      async.elapse(const Duration(milliseconds: 10001));
      async.flushMicrotasks();
      expect(v.vibrations.length, 1);
    });
  });

  group('enabled setting', () {
    scenario('disabled: messages are ignored', (async, m, v) {
      m.handle(_start(1));
      async.flushMicrotasks();
      expect(v.calls, isEmpty);
      expect(m.activeEffectCount, 0);
    }, enabled: false);

    scenario('disabling mid-effect cancels immediately', (async, m, v) {
      m.handle(_start(1, durationMs: 5000));
      async.flushMicrotasks();
      m.enabled = false;
      async.flushMicrotasks();
      expect(v.calls.last.cancel, true);
      expect(m.activeEffectCount, 0);
      m.handle(_start(2));
      async.flushMicrotasks();
      expect(m.activeEffectCount, 0);
    });

    scenario('re-enabling works again', (async, m, v) {
      m.enabled = false;
      m.enabled = true;
      m.handle(_start(1));
      async.flushMicrotasks();
      expect(v.vibrations.length, 1);
    });

    scenario('cancelAll always reaches the vibrator', (async, m, v) {
      m.cancelAll();
      async.flushMicrotasks();
      expect(v.calls.single.cancel, true);
    });

    scenario('non-rumble messages are ignored', (async, m, v) {
      m.handle(const Pong());
      m.handle(const ButtonMessage(button: GamepadButton.A, pressed: true));
      async.flushMicrotasks();
      expect(v.calls, isEmpty);
    });

    test(
      'the setting defaults to off, round-trips, and survives old saves',
      () {
        expect(const SettingModel().realtimeRumble, false);
        final on = const SettingModel().copyWith(realtimeRumble: true);
        expect(SettingModel.decode(on.encode()).realtimeRumble, true);
        expect(SettingModel.decode(on.encode()), on);
        // A save written before this setting existed.
        expect(SettingModel.decode('{"vibrate":true}').realtimeRumble, false);
        // Garbage in the field falls back to off.
        expect(
          SettingModel.decode('{"realtimeRumble":"yes"}').realtimeRumble,
          false,
        );
      },
    );
  });

  group('no amplitude control: duty-cycle intensity', () {
    int? dutyFor(int strong) {
      int? duty;
      fakeAsync((async) {
        final v = _FakeVibrator(hasAmplitudeControl: false);
        final m = RumbleManager(
          vibrator: v,
          nowMs: () => async.elapsed.inMilliseconds,
        )..enabled = true;
        async.flushMicrotasks();
        m.handle(_start(1, strong: strong));
        async.flushMicrotasks();
        duty = v.vibrations.isEmpty ? -1 : v.vibrations.single.duty;
        m.dispose();
      });
      return duty;
    }

    test('maps strength to duty, continuous near full, dropped when faint', () {
      expect(dutyFor(65535), null); // 100% -> continuous buzz
      expect(dutyFor(60000), null); // 92% -> continuous
      expect(dutyFor(49152), 75);
      expect(dutyFor(32768), 50);
      expect(dutyFor(16384), 25);
      expect(
        dutyFor(10000),
        25,
      ); // floor: shorter pulses cannot spin the motor up
      expect(dutyFor(3000), -1); // below the on/off threshold: nothing
    });

    test('phones with amplitude control never get a duty cycle', () {
      fakeAsync((async) {
        final v = _FakeVibrator();
        final m = RumbleManager(
          vibrator: v,
          nowMs: () => async.elapsed.inMilliseconds,
        )..enabled = true;
        async.flushMicrotasks();
        m.handle(_start(1, strong: 32768));
        async.flushMicrotasks();
        expect(v.vibrations.single.duty, null);
        expect(v.vibrations.single.periodMs, null);
        m.dispose();
      });
    });
  });

  group('not restarting the motor needlessly', () {
    /// Milliseconds in [from, to) not covered by any issued vibration.
    int gap(_FakeVibrator v, int from, int to) {
      var uncovered = 0;
      for (var t = from; t < to; t++) {
        final covered = v.calls.any(
          (c) => !c.cancel && c.atMs <= t && t < c.atMs + c.durationMs!,
        );
        if (!covered) uncovered++;
      }
      return uncovered;
    }

    test(
      'a constant effect re-sent every frame is a handful of calls, no gap',
      () {
        fakeAsync((async) {
          final v = _FakeVibrator(clock: () => async.elapsed.inMilliseconds);
          final m = RumbleManager(
            vibrator: v,
            nowMs: () => async.elapsed.inMilliseconds,
          )..enabled = true;
          async.flushMicrotasks();
          for (var i = 0; i < 125; i++) {
            m.handle(_start(1, strong: 40000, durationMs: 1000));
            async.elapse(const Duration(milliseconds: 16));
            async.flushMicrotasks();
          }
          // The game kept the effect alive until ~2000 ms, then went quiet; let
          // the last restart (which lasts 1000 ms) play out.
          async.elapse(const Duration(milliseconds: 1100));
          async.flushMicrotasks();
          expect(
            v.vibrations.length <= 4,
            true,
            reason: '${v.vibrations.length} vibrate() calls',
          );
          expect(gap(v, 0, 2980), 0);
          m.dispose();
        });
      },
    );

    test(
      'a 60 Hz intensity ramp is rate-limited and ends on the latest value',
      () {
        fakeAsync((async) {
          final v = _FakeVibrator(clock: () => async.elapsed.inMilliseconds);
          final m = RumbleManager(
            vibrator: v,
            nowMs: () => async.elapsed.inMilliseconds,
          )..enabled = true;
          async.flushMicrotasks();
          var last = 0;
          for (var i = 0; i < 120; i++) {
            last = 13000 + (i * 400); // rising every frame
            m.handle(_start(1, strong: last, durationMs: 200));
            async.elapse(const Duration(milliseconds: 16));
            async.flushMicrotasks();
          }
          async.elapse(const Duration(milliseconds: 60));
          async.flushMicrotasks();
          // At most one change per interval over ~2 s, never one per frame.
          expect(
            v.vibrations.length <= 55,
            true,
            reason: '${v.vibrations.length}',
          );
          // The vibrator was left at (about) the final requested strength.
          final expected = (last * 255 / 65535).round();
          expect((v.vibrations.last.amplitude! - expected).abs() <= 8, true);
          m.dispose();
        });
      },
    );

    test('a change too small to feel does not restart the motor', () {
      fakeAsync((async) {
        final v = _FakeVibrator();
        final m = RumbleManager(
          vibrator: v,
          nowMs: () => async.elapsed.inMilliseconds,
        )..enabled = true;
        async.flushMicrotasks();
        m.handle(_start(1, strong: 40000, durationMs: 1000));
        async.elapse(const Duration(milliseconds: 100));
        m.handle(_start(1, strong: 40500, durationMs: 1000)); // ~3 steps of 255
        async.flushMicrotasks();
        expect(v.vibrations.length, 1);
        m.dispose();
      });
    });

    test('cancelAll leaves no timer behind to restart the vibration', () {
      fakeAsync((async) {
        final v = _FakeVibrator();
        final m = RumbleManager(
          vibrator: v,
          nowMs: () => async.elapsed.inMilliseconds,
        )..enabled = true;
        async.flushMicrotasks();
        m.handle(_start(1, strong: 20000, durationMs: 3000));
        m.handle(_start(2, strong: 60000, durationMs: 3000)); // rate-limited
        m.cancelAll();
        async.flushMicrotasks();
        final calls = v.calls.length;
        async.elapse(const Duration(seconds: 30));
        async.flushMicrotasks();
        expect(v.calls.length, calls);
        m.dispose();
      });
    });
  });

  group('diagnostics', () {
    test(
      'logging is observational: same vibrator calls with or without it',
      () {
        List<String> run(void Function(String)? log) {
          final out = <String>[];
          fakeAsync((async) {
            final v = _FakeVibrator();
            final m = RumbleManager(
              vibrator: v,
              nowMs: () => async.elapsed.inMilliseconds,
              log: log,
            )..enabled = true;
            async.flushMicrotasks();
            for (var i = 0; i < 30; i++) {
              m.handle(_start(1, strong: 20000 + i * 1000, durationMs: 300));
              async.elapse(const Duration(milliseconds: 16));
              async.flushMicrotasks();
            }
            async.elapse(const Duration(seconds: 1));
            async.flushMicrotasks();
            out.addAll(v.calls.map((c) => '$c'));
            m.dispose();
          });
          return out;
        }

        expect(run(null), run((_) {}));
      },
    );

    test('reports received intensity, mapped amplitude, duration and caps', () {
      final lines = <String>[];
      fakeAsync((async) {
        final m = RumbleManager(
          vibrator: _FakeVibrator(),
          nowMs: () => async.elapsed.inMilliseconds,
          log: lines.add,
        )..enabled = true;
        async.flushMicrotasks();
        m.handle(_start(7, strong: 32768, weak: 100, durationMs: 400));
        async.flushMicrotasks();
        m.dispose();
      });
      final all = lines.join('\n');
      expect(all.contains('hasAmplitudeControl=true'), true);
      expect(all.contains('rx effect_start id=7 strong=32768 weak=100'), true);
      expect(all.contains('amplitude=128/255'), true);
      expect(all.contains('duration=400ms'), true);
    });

    test(
      'says so when a faint effect is dropped without amplitude control',
      () {
        final lines = <String>[];
        fakeAsync((async) {
          final m = RumbleManager(
            vibrator: _FakeVibrator(hasAmplitudeControl: false),
            nowMs: () => async.elapsed.inMilliseconds,
            log: lines.add,
          )..enabled = true;
          async.flushMicrotasks();
          m.handle(_start(1, strong: 3000));
          async.flushMicrotasks();
          m.dispose();
        });
        expect(lines.any((l) => l.contains('DROPPED')), true);
        expect(lines.any((l) => l.contains('hasAmplitudeControl=false')), true);
      },
    );

    test('counts issued and deduplicated platform calls', () {
      fakeAsync((async) {
        final m = RumbleManager(
          vibrator: _FakeVibrator(),
          nowMs: () => async.elapsed.inMilliseconds,
        )..enabled = true;
        async.flushMicrotasks();
        for (var i = 0; i < 20; i++) {
          m.handle(_start(1, strong: 40000, durationMs: 1000));
          async.elapse(const Duration(milliseconds: 16));
          async.flushMicrotasks();
        }
        expect(m.issuedCalls > 0, true);
        expect(m.dedupedCalls > 0, true);
        m.dispose();
      });
    });
  });

  group('hardware', () {
    scenario('no vibrator: never vibrates', (async, m, v) {
      m.handle(_start(1));
      async.flushMicrotasks();
      expect(v.vibrations, isEmpty);
    }, vibrator: _FakeVibrator(hasVibrator: false));

    scenario('no amplitude control: intensity becomes a pulse duty cycle', (
      async,
      m,
      v,
    ) {
      m.handle(_start(1, strong: 40000)); // 61%
      async.flushMicrotasks();
      final c = v.vibrations.single;
      expect(c.amplitude, VibratorDriver.defaultAmplitude);
      expect(c.duty, 60);
      expect(c.periodMs, RumbleManager.pwmPeriodMs);
      expect(c.durationMs, 1000);
    }, vibrator: _FakeVibrator(hasAmplitudeControl: false));

    scenario('no amplitude control: faint rumble stays off', (async, m, v) {
      m.handle(_start(1, strong: 1000, weak: 2000));
      async.flushMicrotasks();
      expect(v.vibrations, isEmpty);
    }, vibrator: _FakeVibrator(hasAmplitudeControl: false));

    scenario('a failing vibrator never throws out of the manager', (
      async,
      m,
      v,
    ) {
      m.handle(_start(1));
      m.handle(const RumbleEffectStop(effectId: 1));
      m.cancelAll();
      async.flushMicrotasks();
      expect(m.activeEffectCount, 0);
    }, vibrator: _FakeVibrator(failing: true));

    test('messages before capabilities load are applied once they do', () {
      fakeAsync((async) {
        final v = _FakeVibrator();
        final m = RumbleManager(
          vibrator: v,
          nowMs: () => async.elapsed.inMilliseconds,
        )..enabled = true;
        m.handle(_start(1, durationMs: 800)); // before microtasks run
        expect(v.vibrations, isEmpty);
        async.flushMicrotasks();
        expect(v.vibrations.single.amplitude, 255);
        m.dispose();
      });
    });
  });
}
