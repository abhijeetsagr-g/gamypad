import 'package:protocol/protocol.dart';

abstract interface class GamepadDevice {
  void setButton(GamepadButton button, bool pressed);
  void setTrigger(GamepadTrigger trigger, int value);
  void setStick(GamepadStick stick, int x, int y);
  void setMotion(MotionMessage motion);

  /// Force feedback a game sent to the virtual pad, translated to protocol
  /// messages. Events are only collected while something is listening, so a
  /// stopped server does not accumulate rumble.
  Stream<RumbleMessage> get rumble;

  void dispose();
}
