import 'package:protocol/protocol.dart';

/// Values of `RumbleEventType` in native/Gamepad.h.
const int nativeRumbleStart = 1;
const int nativeRumbleStop = 2;
const int nativeRumbleRemove = 3;
const int nativeRumbleStopAll = 4;

/// Turns one native force-feedback event into a protocol message, clamping
/// every field into the protocol's ranges. Returns null for an event type it
/// does not know, so a newer native library cannot crash an older Dart layer.
///
/// Kept apart from the FFI file so it can be tested without loading
/// `libgamepad.so`.
RumbleMessage? rumbleMessageFromNative({
  required int type,
  required int effectId,
  required int strong,
  required int weak,
  required int durationMs,
  required int delayMs,
}) {
  final id = effectId.clamp(rumbleEffectIdMin, rumbleEffectIdMax);
  switch (type) {
    case nativeRumbleStart:
      return RumbleEffectStart(
        effectId: id,
        strong: strong.clamp(rumbleMagnitudeMin, rumbleMagnitudeMax),
        weak: weak.clamp(rumbleMagnitudeMin, rumbleMagnitudeMax),
        durationMs: durationMs.clamp(rumbleTimeMinMs, rumbleTimeMaxMs),
        delayMs: delayMs.clamp(rumbleTimeMinMs, rumbleTimeMaxMs),
      );
    case nativeRumbleStop:
      return RumbleEffectStop(effectId: id);
    case nativeRumbleRemove:
      return RumbleEffectRemove(effectId: id);
    case nativeRumbleStopAll:
      return const RumbleStopAll();
    default:
      return null;
  }
}
