import 'dart:convert';

import 'vocabulary/buttons.dart';

// Send This Messages Instead of Manually Writing Json Between Server and Client

/// Inclusive bounds for a [TriggerMessage] value.
///
/// Triggers are unsigned on real Xbox 360 hardware, reported as a single byte.
const int triggerMin = 0;
const int triggerMax = 255;

/// Inclusive bounds for each axis of a [StickMessage].
///
/// Sticks are *signed* 16-bit, matching what a real Xbox 360 controller
/// reports and what `gamypad_pc/native/Gamepad.cpp` configures for
/// `ABS_X`/`ABS_Y`/`ABS_RX`/`ABS_RY`. This is deliberately different from
/// [triggerMin]/[triggerMax] — the asymmetry is in the hardware, not here.
const int stickMin = -32767;
const int stickMax = 32767;

/// A centred stick. Zero is exactly halfway, so the range is symmetric.
const int stickCenter = 0;

/// Inclusive bounds for each gyroscope axis of a [MotionMessage], in
/// millidegrees per second (±2000 °/s, the usual range of a game-controller
/// IMU).
const int gyroMax = 2000000;
const int gyroMin = -gyroMax;

/// Inclusive bounds for each accelerometer axis of a [MotionMessage], in
/// milli-g (±16 g). A phone at rest reads about 1000 on whichever axis points
/// at the sky.
const int accelMax = 16000;
const int accelMin = -accelMax;

/// Version of the rumble sub-protocol. A rumble message carrying any other
/// version is rejected (and therefore ignored by both transports), so a future
/// incompatible revision cannot be misread by an old peer.
const int rumbleProtocolVersion = 1;

/// Inclusive bounds for the `strong` / `weak` magnitudes of a rumble effect.
///
/// These are the Linux `struct ff_rumble_effect` ranges (unsigned 16-bit) and
/// stay in that range on the wire. Scaling to a phone's actuator is the
/// receiver's job.
const int rumbleMagnitudeMin = 0;
const int rumbleMagnitudeMax = 65535;

/// Inclusive bounds for `durationMs` / `delayMs`. Linux stores `replay.length`
/// and `replay.delay` as unsigned 16-bit milliseconds. A duration of 0 means
/// "until stopped" on Linux; receivers decide how to bound that.
const int rumbleTimeMinMs = 0;
const int rumbleTimeMaxMs = 65535;

/// Inclusive bounds for an `effectId`. Linux effect ids are signed 16-bit and
/// non-negative once assigned.
const int rumbleEffectIdMin = 0;
const int rumbleEffectIdMax = 32767;

/// Messages exactly as they are on the wire (JSON).
///
/// Every message uses the same two keys. `action` names the input, `value`
/// carries the payload:
///
///   Ping:     {"type":"ping"}
///   Pong:     {"type":"pong"}
///   Button:   {"action":"A","value":1}              1 pressed, 0 released
///   Trigger:  {"action":"LT","value":255}           triggerMin..triggerMax
///   Stick:    {"action":"leftStick","value":{"x":32767,"y":-32767}}
///   Motion:   {"action":"motion","value":{"gx":0,"gy":0,"gz":0,"ax":0,"ay":1000,"az":0}}
///
/// The `type` key is reserved for connection health; everything else is input.
///
/// The one exception travels the other way (PC to phone): force-feedback
/// ("rumble") messages carry `"protocol":"rumble"` and their own `version` and
/// `type`. See [RumbleMessage].
sealed class Message {
  const Message();
  Map<String, dynamic> toJson();

  String encode() => jsonEncode(toJson());

  factory Message.fromJson(Map<String, dynamic> json) {
    // Rumble messages reuse the `type` key for their own vocabulary, so they
    // are recognised by `protocol` first.
    if (json['protocol'] == RumbleMessage.protocol) {
      return RumbleMessage.parse(json);
    }

    final type = json['type'];
    if (type != null) {
      return switch (type) {
        'ping' => const Ping(),
        'pong' => const Pong(),
        _ => throw FormatException('Unknown message type: $type'),
      };
    }

    final action = json['action'];
    if (action == null) {
      throw FormatException('Message has neither "type" nor "action": $json');
    }
    final value = json['value'];

    if (action == MotionMessage.action) return MotionMessage.parse(value);

    final button = _byName(GamepadButton.values, action);
    if (button != null) {
      return ButtonMessage(button: button, pressed: _asFlag(value));
    }

    final trigger = _byName(GamepadTrigger.values, action);
    if (trigger != null) {
      return TriggerMessage(
        trigger: trigger,
        value: _asInt(value, 'value', triggerMin, triggerMax),
      );
    }

    final stick = _byName(GamepadStick.values, action);
    if (stick != null) {
      return StickMessage.parse(stick, value);
    }

    throw FormatException('Unknown action: $action');
  }
}

T? _byName<T extends Enum>(List<T> values, Object? name) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  return null;
}

/// Reads an int that may have arrived as a JSON number or a numeric string.
int _asInt(Object? raw, String field, int min, int max) {
  int? parsed;
  if (raw is int) {
    parsed = raw;
  } else if (raw is num) {
    parsed = raw.toInt();
  } else if (raw is String) {
    parsed = int.tryParse(raw);
  }
  if (parsed == null) {
    throw FormatException('"$field" must be an int, got: $raw');
  }
  if (parsed < min || parsed > max) {
    throw FormatException('"$field" must be $min..$max, got: $parsed');
  }
  return parsed;
}

/// Buttons carry 1 for pressed and 0 for released.
bool _asFlag(Object? raw) => _asInt(raw, 'value', 0, 1) == 1;

/// Like [_asInt], but an out-of-range number is pulled into range instead of
/// rejected. Rumble values come from a game, not a UI, so a wild one should
/// still do something bounded rather than be dropped. A missing or non-numeric
/// value is still an error.
int _asClampedInt(Object? raw, String field, int min, int max) {
  num? parsed;
  if (raw is num) {
    parsed = raw;
  } else if (raw is String) {
    parsed = num.tryParse(raw);
  }
  if (parsed == null || parsed.isNaN || parsed.isInfinite) {
    throw FormatException('"$field" must be a number, got: $raw');
  }
  return parsed.toInt().clamp(min, max);
}

// Watchdogs Functions, to check health of connection
final class Ping extends Message {
  const Ping();

  @override
  Map<String, dynamic> toJson() => {'type': 'ping'};
}

final class Pong extends Message {
  const Pong();

  @override
  Map<String, dynamic> toJson() => {'type': 'pong'};
}

// Buttons Messages
final class ButtonMessage extends Message {
  final GamepadButton button;
  final bool pressed;

  const ButtonMessage({required this.button, required this.pressed});

  @override
  Map<String, dynamic> toJson() => {
    'action': button.name,
    'value': pressed ? 1 : 0,
  };
}

// Trigger Messages, analog over triggerMin..triggerMax
final class TriggerMessage extends Message {
  final GamepadTrigger trigger;
  final int value;

  const TriggerMessage({required this.trigger, required this.value})
    : assert(value >= triggerMin && value <= triggerMax);

  factory TriggerMessage.parse(GamepadTrigger trigger, Object? raw) {
    return TriggerMessage(
      trigger: trigger,
      value: _asInt(raw, 'value', triggerMin, triggerMax),
    );
  }

  double get normalized => value / triggerMax;

  bool get pressed => value > 0;

  @override
  Map<String, dynamic> toJson() => {'action': trigger.name, 'value': value};
}

// Stick Message, two axes over stickMin..stickMax each
final class StickMessage extends Message {
  final GamepadStick stick;
  final int x;
  final int y;

  const StickMessage({required this.stick, required this.x, required this.y})
    : assert(x >= stickMin && x <= stickMax),
      assert(y >= stickMin && y <= stickMax);

  factory StickMessage.parse(GamepadStick stick, Object? raw) {
    if (raw is! Map) {
      throw FormatException('Stick "value" must be an object, got: $raw');
    }
    final x = raw['x'];
    final y = raw['y'];
    if (x == null || y == null) {
      throw FormatException('Stick "value" needs both x and y: $raw');
    }
    return StickMessage(
      stick: stick,
      x: _asInt(x, 'x', stickMin, stickMax),
      y: _asInt(y, 'y', stickMin, stickMax),
    );
  }

  /// How far this axis is from centre, as -1.0..1.0.
  double get xOffset => x / stickMax;
  double get yOffset => y / stickMax;

  @override
  Map<String, dynamic> toJson() => {
    'action': stick.name,
    'value': {'x': x, 'y': y},
  };
}

/// One reading of the controller's motion sensors, in the *controller* frame:
/// x to the player's right, y up, z towards the player — the same axes a
/// DualShock/DualSense reports. The sender converts from its own device frame.
///
/// Gyro is angular velocity in millidegrees per second, accelerometer is
/// milli-g, both [gyroMin]..[gyroMax] / [accelMin]..[accelMax].
final class MotionMessage extends Message {
  /// The `action` token. Not a button, trigger or stick name.
  static const action = 'motion';

  final int gx, gy, gz;
  final int ax, ay, az;

  const MotionMessage({
    this.gx = 0,
    this.gy = 0,
    this.gz = 0,
    this.ax = 0,
    this.ay = 0,
    this.az = 0,
  }) : assert(gx >= gyroMin && gx <= gyroMax),
       assert(gy >= gyroMin && gy <= gyroMax),
       assert(gz >= gyroMin && gz <= gyroMax),
       assert(ax >= accelMin && ax <= accelMax),
       assert(ay >= accelMin && ay <= accelMax),
       assert(az >= accelMin && az <= accelMax);

  factory MotionMessage.parse(Object? raw) {
    if (raw is! Map) {
      throw FormatException('Motion "value" must be an object, got: $raw');
    }
    int gyro(String key) => _asInt(raw[key], key, gyroMin, gyroMax);
    int accel(String key) => _asInt(raw[key], key, accelMin, accelMax);
    return MotionMessage(
      gx: gyro('gx'),
      gy: gyro('gy'),
      gz: gyro('gz'),
      ax: accel('ax'),
      ay: accel('ay'),
      az: accel('az'),
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'action': action,
    'value': {'gx': gx, 'gy': gy, 'gz': gz, 'ax': ax, 'ay': ay, 'az': az},
  };
}

/// Force feedback, PC to phone. A game rumbles the virtual pad; the PC turns
/// that into one of these and the phone vibrates.
///
/// Rumble has its own tiny sub-protocol, versioned independently of input:
///
///   {"protocol":"rumble","version":1,"type":"effect_start","effectId":12,
///    "effectType":"rumble","strong":50000,"weak":25000,"durationMs":1000,
///    "delayMs":0}
///   {"protocol":"rumble","version":1,"type":"effect_stop","effectId":12}
///   {"protocol":"rumble","version":1,"type":"effect_remove","effectId":12}
///   {"protocol":"rumble","version":1,"type":"stop_all"}
///
/// Magnitudes stay in the Linux 0..65535 range in transit; time is in
/// milliseconds. [RumbleMessage.parse] clamps out-of-range numbers and throws
/// [FormatException] for anything it does not understand, which both
/// transports already treat as "drop the datagram", so unknown rumble types
/// are ignored safely.
sealed class RumbleMessage extends Message {
  const RumbleMessage();

  /// The value of the `protocol` key that marks a rumble message.
  static const protocol = 'rumble';

  /// The only `effectType` defined by version 1.
  static const effectTypeRumble = 'rumble';

  /// The wire `type` token, e.g. `effect_start`.
  String get type;

  /// The Linux effect id this message is about, or null for [RumbleStopAll].
  int? get effectId;

  Map<String, dynamic> get _header => {
    'protocol': protocol,
    'version': rumbleProtocolVersion,
    'type': type,
  };

  factory RumbleMessage.parse(Map<String, dynamic> json) {
    if (json['protocol'] != protocol) {
      throw FormatException('Not a rumble message: $json');
    }
    final version = json['version'];
    if (version != rumbleProtocolVersion) {
      throw FormatException('Unsupported rumble version: $version');
    }

    int id() => _asClampedInt(
      json['effectId'],
      'effectId',
      rumbleEffectIdMin,
      rumbleEffectIdMax,
    );

    final type = json['type'];
    switch (type) {
      case RumbleEffectStart.wireType:
        final effectType = json['effectType'];
        if (effectType != effectTypeRumble) {
          throw FormatException('Unknown rumble effectType: $effectType');
        }
        return RumbleEffectStart(
          effectId: id(),
          strong: _asClampedInt(
            json['strong'],
            'strong',
            rumbleMagnitudeMin,
            rumbleMagnitudeMax,
          ),
          weak: _asClampedInt(
            json['weak'],
            'weak',
            rumbleMagnitudeMin,
            rumbleMagnitudeMax,
          ),
          durationMs: _asClampedInt(
            json['durationMs'],
            'durationMs',
            rumbleTimeMinMs,
            rumbleTimeMaxMs,
          ),
          delayMs: _asClampedInt(
            json['delayMs'],
            'delayMs',
            rumbleTimeMinMs,
            rumbleTimeMaxMs,
          ),
        );
      case RumbleEffectStop.wireType:
        return RumbleEffectStop(effectId: id());
      case RumbleEffectRemove.wireType:
        return RumbleEffectRemove(effectId: id());
      case RumbleStopAll.wireType:
        return const RumbleStopAll();
      default:
        throw FormatException('Unknown rumble type: $type');
    }
  }
}

/// Start (or restart, or replace) the effect [effectId].
///
/// [durationMs] of 0 is Linux's "until stopped"; the receiver bounds it.
/// [delayMs] is how long to wait before the effect begins.
final class RumbleEffectStart extends RumbleMessage {
  static const wireType = 'effect_start';

  @override
  final int effectId;
  final int strong;
  final int weak;
  final int durationMs;
  final int delayMs;

  const RumbleEffectStart({
    required this.effectId,
    required this.strong,
    required this.weak,
    required this.durationMs,
    this.delayMs = 0,
  }) : assert(effectId >= rumbleEffectIdMin && effectId <= rumbleEffectIdMax),
       assert(strong >= rumbleMagnitudeMin && strong <= rumbleMagnitudeMax),
       assert(weak >= rumbleMagnitudeMin && weak <= rumbleMagnitudeMax),
       assert(durationMs >= rumbleTimeMinMs && durationMs <= rumbleTimeMaxMs),
       assert(delayMs >= rumbleTimeMinMs && delayMs <= rumbleTimeMaxMs);

  @override
  String get type => wireType;

  @override
  Map<String, dynamic> toJson() => {
    ..._header,
    'effectId': effectId,
    'effectType': RumbleMessage.effectTypeRumble,
    'strong': strong,
    'weak': weak,
    'durationMs': durationMs,
    'delayMs': delayMs,
  };
}

/// Stop playing [effectId]. The effect still exists on the PC and may be
/// started again.
final class RumbleEffectStop extends RumbleMessage {
  static const wireType = 'effect_stop';

  @override
  final int effectId;

  const RumbleEffectStop({required this.effectId})
    : assert(effectId >= rumbleEffectIdMin && effectId <= rumbleEffectIdMax);

  @override
  String get type => wireType;

  @override
  Map<String, dynamic> toJson() => {..._header, 'effectId': effectId};
}

/// The effect [effectId] was erased on the PC; forget it entirely.
final class RumbleEffectRemove extends RumbleMessage {
  static const wireType = 'effect_remove';

  @override
  final int effectId;

  const RumbleEffectRemove({required this.effectId})
    : assert(effectId >= rumbleEffectIdMin && effectId <= rumbleEffectIdMax);

  @override
  String get type => wireType;

  @override
  Map<String, dynamic> toJson() => {..._header, 'effectId': effectId};
}

/// Silence everything. Sent when the PC server stops, and usable as a panic
/// button.
final class RumbleStopAll extends RumbleMessage {
  static const wireType = 'stop_all';

  const RumbleStopAll();

  @override
  String get type => wireType;

  @override
  int? get effectId => null;

  @override
  Map<String, dynamic> toJson() => _header;
}
