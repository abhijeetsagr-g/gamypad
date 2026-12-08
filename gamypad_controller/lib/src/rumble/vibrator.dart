/// What the phone's vibration hardware can do.
class VibratorCapabilities {
  const VibratorCapabilities({
    required this.hasVibrator,
    required this.hasAmplitudeControl,
  });

  /// No vibrator, or it could not be queried.
  static const none = VibratorCapabilities(
    hasVibrator: false,
    hasAmplitudeControl: false,
  );

  final bool hasVibrator;

  /// Whether intensity can be set. Without it the motor is on or off.
  final bool hasAmplitudeControl;
}

/// The phone's vibrator, as seen by [RumbleManager]. A seam so the manager is
/// plain Dart and testable without a device.
abstract interface class VibratorDriver {
  Future<VibratorCapabilities> capabilities();

  /// Vibrates for [durationMs], replacing whatever is running.
  ///
  /// [amplitude] is 1..255, or [defaultAmplitude] to let the device choose
  /// (used when intensity cannot be controlled).
  ///
  /// [dutyPercent] (1..99) is for phones that cannot vary amplitude: instead
  /// of one steady buzz, the motor is pulsed on and off, [dutyPercent] of
  /// every [periodMs] on, which feels weaker than a continuous buzz. Both are
  /// ignored by phones that do have amplitude control.
  Future<void> vibrate({
    required int durationMs,
    required int amplitude,
    int? dutyPercent,
    int? periodMs,
  });

  /// Stops any vibration immediately.
  Future<void> cancel();

  /// Android's `VibrationEffect.DEFAULT_AMPLITUDE`.
  static const defaultAmplitude = -1;
}
