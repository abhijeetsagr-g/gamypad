import 'dart:async';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:gamypad_pc/src/device/gamepad_device.dart';
import 'package:protocol/protocol.dart';

import 'gamepad_ffi.dart';
import 'rumble_event.dart';

class UinputDevice implements GamepadDevice {
  UinputDevice() : _handle = gamepadNew() {
    _rumble = StreamController<RumbleMessage>.broadcast(
      onListen: _startRumblePolling,
      onCancel: _stopRumblePolling,
    );
  }

  /// How often native is asked for new force-feedback events. Native queues
  /// and answers the kernel on its own thread, so this only bounds how late a
  /// vibration reaches the phone.
  static const rumblePollInterval = Duration(milliseconds: 8);

  /// Events handled per tick at most, so a flood cannot starve the UI thread.
  static const _rumbleBatch = 32;

  final Pointer<Void> _handle;
  bool _disposed = false;

  late final StreamController<RumbleMessage> _rumble;
  Timer? _rumblePoll;
  Pointer<NativeRumbleEvent>? _rumbleEvent;

  // Created on the first motion message: most sessions never send one, and the
  // device is visible system-wide while it exists.
  Pointer<Void>? _motion;
  bool _motionFailed = false;

  bool _up = false;
  bool _down = false;
  bool _left = false;
  bool _right = false;

  static const _dpad = {
    GamepadButton.UP,
    GamepadButton.DOWN,
    GamepadButton.LEFT,
    GamepadButton.RIGHT,
  };

  @override
  void setButton(GamepadButton button, bool pressed) {
    if (_dpad.contains(button)) {
      switch (button) {
        case GamepadButton.UP:
          _up = pressed;
        case GamepadButton.DOWN:
          _down = pressed;
        case GamepadButton.LEFT:
          _left = pressed;
        case GamepadButton.RIGHT:
          _right = pressed;
        default:
          break;
      }
      gamepadSetDpad(
        _handle,
        (_right ? 1 : 0) - (_left ? 1 : 0),
        (_down ? 1 : 0) - (_up ? 1 : 0),
      );
      return;
    }

    final key = button.name.toNativeUtf8();
    try {
      pressed ? gamepadPressKey(_handle, key) : gamepadReleaseKey(_handle, key);
    } finally {
      malloc.free(key);
    }
  }

  @override
  void setStick(GamepadStick stick, int x, int y) {
    gamepadSetAxis(_handle, stick.index, x, y);
  }

  @override
  void setTrigger(GamepadTrigger trigger, int value) {
    gamepadSetTrigger(_handle, trigger.index, value);
  }

  @override
  Stream<RumbleMessage> get rumble => _rumble.stream;

  void _startRumblePolling() {
    if (_disposed || _rumblePoll != null) return;
    final event = _rumbleEvent ??= calloc<NativeRumbleEvent>();
    // Anything queued before anyone listened is stale; do not replay it.
    while (gamepadPollRumble(_handle, event) != 0) {}
    _rumblePoll = Timer.periodic(rumblePollInterval, (_) => _pollRumble());
  }

  void _stopRumblePolling() {
    _rumblePoll?.cancel();
    _rumblePoll = null;
  }

  void _pollRumble() {
    final event = _rumbleEvent;
    if (_disposed || event == null) return;
    for (var i = 0; i < _rumbleBatch; i++) {
      if (gamepadPollRumble(_handle, event) == 0) return;
      final message = rumbleMessageFromNative(
        type: event.ref.type,
        effectId: event.ref.effectId,
        strong: event.ref.strong,
        weak: event.ref.weak,
        durationMs: event.ref.durationMs,
        delayMs: event.ref.delayMs,
      );
      if (message != null) _rumble.add(message);
    }
  }

  @override
  void setMotion(MotionMessage m) {
    if (_motionFailed) return;
    var handle = _motion;
    if (handle == null) {
      handle = motionNew();
      if (handle == nullptr) {
        _motionFailed = true;
        return;
      }
      _motion = handle;
    }
    motionSet(handle, m.gx, m.gy, m.gz, m.ax, m.ay, m.az);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stopRumblePolling();
    final event = _rumbleEvent;
    if (event != null) calloc.free(event);
    _rumbleEvent = null;
    unawaited(_rumble.close());
    final motion = _motion;
    if (motion != null) motionDelete(motion);
    _motion = null;
    if (_up || _down || _left || _right) {
      _up = _down = _left = _right = false;
      gamepadSetDpad(_handle, 0, 0);
    }
    gamepadDelete(_handle);
  }
}
