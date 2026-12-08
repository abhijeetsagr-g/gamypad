import 'dart:ffi';

import 'package:ffi/ffi.dart';

// Bind to libgamepad.so
final DynamicLibrary _lib = DynamicLibrary.open('libgamepad.so');

// C Function typedefs
typedef _GamepadNewC = Pointer<Void> Function();
typedef _GamepadDeleteC = Void Function(Pointer<Void>);
typedef _GamepadPressKeyC = Void Function(Pointer<Void>, Pointer<Utf8>);
typedef _GamepadReleaseKeyC = Void Function(Pointer<Void>, Pointer<Utf8>);
typedef _GamepadSetAxisC = Void Function(Pointer<Void>, Int32, Int32, Int32);
typedef _GamepadSetTriggerC = Void Function(Pointer<Void>, Int32, Int32);
typedef _GamepadSetDpadC = Void Function(Pointer<Void>, Int32, Int32);
typedef _GamepadPollRumbleC = Int32 Function(
  Pointer<Void>,
  Pointer<NativeRumbleEvent>,
);
typedef _MotionSetC = Void Function(
  Pointer<Void>,
  Int32,
  Int32,
  Int32,
  Int32,
  Int32,
  Int32,
);

/// One force-feedback event from native. Layout must match `RumbleEvent` in
/// native/Gamepad.h exactly: six consecutive int32s.
final class NativeRumbleEvent extends Struct {
  @Int32()
  external int type;
  @Int32()
  external int effectId;
  @Int32()
  external int strong;
  @Int32()
  external int weak;
  @Int32()
  external int durationMs;
  @Int32()
  external int delayMs;
}

// Dart typedefs
typedef GamepadNew = Pointer<Void> Function();
typedef GamepadDelete = void Function(Pointer<Void>);
typedef GamepadPressKey = void Function(Pointer<Void>, Pointer<Utf8>);
typedef GamepadReleaseKey = void Function(Pointer<Void>, Pointer<Utf8>);
typedef GamepadSetAxis = void Function(Pointer<Void>, int, int, int);
typedef GamepadSetTrigger = void Function(Pointer<Void>, int, int);
typedef GamepadSetDpad = void Function(Pointer<Void>, int, int);
typedef GamepadPollRumble = int Function(
  Pointer<Void>,
  Pointer<NativeRumbleEvent>,
);
typedef MotionSet = void Function(Pointer<Void>, int, int, int, int, int, int);

// Use this function to run those C++ functions
final GamepadNew gamepadNew = _lib.lookupFunction<_GamepadNewC, GamepadNew>(
  'Gamepad_new',
);
final GamepadDelete gamepadDelete = _lib
    .lookupFunction<_GamepadDeleteC, GamepadDelete>('Gamepad_delete');
final GamepadPressKey gamepadPressKey = _lib
    .lookupFunction<_GamepadPressKeyC, GamepadPressKey>('Gamepad_pressKey');
final GamepadReleaseKey gamepadReleaseKey = _lib
    .lookupFunction<_GamepadReleaseKeyC, GamepadReleaseKey>(
      'Gamepad_releaseKey',
    );
final GamepadSetAxis gamepadSetAxis = _lib
    .lookupFunction<_GamepadSetAxisC, GamepadSetAxis>('Gamepad_setAxis');
final GamepadSetTrigger gamepadSetTrigger = _lib
    .lookupFunction<_GamepadSetTriggerC, GamepadSetTrigger>(
      'Gamepad_setTrigger',
    );
final GamepadSetDpad gamepadSetDpad = _lib
    .lookupFunction<_GamepadSetDpadC, GamepadSetDpad>('Gamepad_setDpad');

/// Copies the oldest pending rumble event into the struct and returns 1, or
/// returns 0 when there is none. Never blocks.
final GamepadPollRumble gamepadPollRumble = _lib
    .lookupFunction<_GamepadPollRumbleC, GamepadPollRumble>(
      'Gamepad_pollRumble',
    );

/// Returns a null pointer when the motion device cannot be created.
final GamepadNew motionNew = _lib.lookupFunction<_GamepadNewC, GamepadNew>(
  'Motion_new',
);
final GamepadDelete motionDelete = _lib
    .lookupFunction<_GamepadDeleteC, GamepadDelete>('Motion_delete');
final MotionSet motionSet = _lib.lookupFunction<_MotionSetC, MotionSet>(
  'Motion_set',
);
