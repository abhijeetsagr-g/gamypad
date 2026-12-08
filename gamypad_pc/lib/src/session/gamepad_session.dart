import 'dart:async';
import 'dart:io';

import 'package:gamypad_pc/src/device/gamepad_device.dart';
import 'package:gamypad_pc/src/transport/message_socket.dart';
import 'package:protocol/protocol.dart';

void _trace(String message) {
  stderr.writeln('[session] $message');
}

class GamepadSession {
  final MessageSocket socket;
  final GamepadDevice device;

  GamepadSession({required this.socket, required this.device});

  StreamSubscription<Message>? _subscription;
  StreamSubscription<RumbleMessage>? _rumbleSubscription;

  Stream<ConnectionState> get state => socket.state;
  int get port => socket.port;

  Future<void> start({int port = 0}) async {
    _trace('start() called');
    _subscription = socket.messages.listen(
      apply,
      onError: (Object error, StackTrace stack) {
        _trace('stream error: $error');
        Error.throwWithStackTrace(error, stack);
      },
    );
    _trace('subscribed to ${socket.runtimeType}.messages');
    // Force feedback flows the other way: game -> device -> phone. A plain
    // listener keeps it off the input path entirely.
    _rumbleSubscription = device.rumble.listen((message) {
      _trace('rumble -> phone: ${message.encode()}');
      socket.send(message);
    });
    try {
      await socket.start(port: port);
      _trace('socket.start() returned, port=${socket.port}');
    } catch (e, st) {
      _trace('socket.start() THREW ${e.runtimeType}: $e');
      _trace('stack: $st');
      // Leave nothing subscribed, or a retry would apply every message twice.
      await _subscription?.cancel();
      _subscription = null;
      await _rumbleSubscription?.cancel();
      _rumbleSubscription = null;
      rethrow;
    }
  }

  Future<void> stop() async {
    _trace('stop() called');
    // Tell the phone to go quiet while the socket can still reach it.
    socket.send(const RumbleStopAll());
    await _rumbleSubscription?.cancel();
    _rumbleSubscription = null;
    await _subscription?.cancel();
    _subscription = null;
    _trace('subscription cancelled');
    await socket.stop();
    _trace('socket stopped');
  }

  void dispose() {
    _trace('dispose() -> device.dispose()');
    device.dispose();
  }

  void apply(Message message) {
    switch (message) {
      case ButtonMessage(:final button, :final pressed):
        device.setButton(button, pressed);
      case TriggerMessage(:final trigger, :final value):
        device.setTrigger(trigger, value);
      case StickMessage(:final stick, :final x, :final y):
        device.setStick(stick, x, y);
      case MotionMessage():
        device.setMotion(message);
      case RumbleMessage():
        // Rumble only travels PC -> phone; nothing to do if one comes back.
        break;
      case Ping():
        socket.send(const Pong());
      case Pong():
        break;
    }
  }
}
