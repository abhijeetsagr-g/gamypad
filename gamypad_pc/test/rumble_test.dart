import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamypad_pc/src/device/gamepad_device.dart';
import 'package:gamypad_pc/src/device/rumble_event.dart';
import 'package:gamypad_pc/src/session/gamepad_session.dart';
import 'package:gamypad_pc/src/transport/message_socket.dart';
import 'package:protocol/protocol.dart';

class _FakeDevice implements GamepadDevice {
  final rumbleBus = StreamController<RumbleMessage>.broadcast(sync: true);
  final buttons = <(GamepadButton, bool)>[];

  @override
  Stream<RumbleMessage> get rumble => rumbleBus.stream;
  @override
  void setButton(GamepadButton button, bool pressed) =>
      buttons.add((button, pressed));
  @override
  void setTrigger(GamepadTrigger trigger, int value) {}
  @override
  void setStick(GamepadStick stick, int x, int y) {}
  @override
  void setMotion(MotionMessage motion) {}
  @override
  void dispose() {}
}

class _FakeSocket implements MessageSocket {
  final sent = <Message>[];
  final bus = StreamController<Message>.broadcast(sync: true);

  @override
  Stream<Message> get messages => bus.stream;
  @override
  Stream<ConnectionState> get state => const Stream.empty();
  @override
  int get port => 1234;
  @override
  void send(Message message) => sent.add(message);
  @override
  Future<void> start({int port = 0}) async {}
  @override
  Future<void> stop() async {}
}

void main() {
  group('rumbleMessageFromNative', () {
    test('maps a start event field for field', () {
      final m = rumbleMessageFromNative(
        type: nativeRumbleStart,
        effectId: 12,
        strong: 50000,
        weak: 25000,
        durationMs: 1000,
        delayMs: 30,
      ) as RumbleEffectStart;
      expect(m.effectId, 12);
      expect(m.strong, 50000);
      expect(m.weak, 25000);
      expect(m.durationMs, 1000);
      expect(m.delayMs, 30);
    });

    test('maps stop, remove and stop-all', () {
      expect(
        rumbleMessageFromNative(
          type: nativeRumbleStop,
          effectId: 4,
          strong: 0,
          weak: 0,
          durationMs: 0,
          delayMs: 0,
        ),
        isA<RumbleEffectStop>(),
      );
      expect(
        rumbleMessageFromNative(
          type: nativeRumbleRemove,
          effectId: 4,
          strong: 0,
          weak: 0,
          durationMs: 0,
          delayMs: 0,
        ),
        isA<RumbleEffectRemove>(),
      );
      expect(
        rumbleMessageFromNative(
          type: nativeRumbleStopAll,
          effectId: -1,
          strong: 0,
          weak: 0,
          durationMs: 0,
          delayMs: 0,
        ),
        isA<RumbleStopAll>(),
      );
    });

    test('clamps out-of-range values and ignores unknown types', () {
      final m = rumbleMessageFromNative(
        type: nativeRumbleStart,
        effectId: -3,
        strong: 1 << 20,
        weak: -1,
        durationMs: 1 << 20,
        delayMs: -1,
      ) as RumbleEffectStart;
      expect(m.effectId, rumbleEffectIdMin);
      expect(m.strong, rumbleMagnitudeMax);
      expect(m.weak, rumbleMagnitudeMin);
      expect(m.durationMs, rumbleTimeMaxMs);
      expect(m.delayMs, rumbleTimeMinMs);

      expect(
        rumbleMessageFromNative(
          type: 99,
          effectId: 0,
          strong: 0,
          weak: 0,
          durationMs: 0,
          delayMs: 0,
        ),
        isNull,
      );
    });
  });

  group('GamepadSession rumble', () {
    late _FakeDevice device;
    late _FakeSocket socket;
    late GamepadSession session;

    setUp(() async {
      device = _FakeDevice();
      socket = _FakeSocket();
      session = GamepadSession(socket: socket, device: device);
      await session.start();
    });

    test('forwards device rumble to the phone', () {
      const effect = RumbleEffectStart(
        effectId: 1,
        strong: 100,
        weak: 50,
        durationMs: 500,
      );
      device.rumbleBus.add(effect);
      device.rumbleBus.add(const RumbleEffectStop(effectId: 1));
      expect(socket.sent.length, 2);
      expect(socket.sent[0], isA<RumbleEffectStart>());
      expect(socket.sent[1], isA<RumbleEffectStop>());
    });

    test('input still reaches the device while rumble is flowing', () {
      device.rumbleBus.add(const RumbleStopAll());
      socket.bus.add(
        const ButtonMessage(button: GamepadButton.A, pressed: true),
      );
      expect(device.buttons, [(GamepadButton.A, true)]);
    });

    test('an incoming rumble message is ignored, not echoed or applied', () {
      socket.bus.add(const RumbleStopAll());
      expect(socket.sent, isEmpty);
      expect(device.buttons, isEmpty);
    });

    test('stop() silences the phone and stops forwarding', () async {
      await session.stop();
      expect(socket.sent.last, isA<RumbleStopAll>());
      final sentAfterStop = socket.sent.length;
      device.rumbleBus.add(const RumbleEffectStop(effectId: 1));
      expect(socket.sent.length, sentAfterStop);
    });
  });
}
