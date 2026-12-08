import 'package:flutter/services.dart';
import 'package:gamypad_controller/src/rumble/vibrator.dart';

/// Talks to `RumbleVibrator.kt`, which wraps Android's `Vibrator` /
/// `VibratorManager`. The existing `haptic_feedback` plugin only does fixed
/// taps, so rumble needs its own channel for timed, variable-amplitude
/// vibration.
class MethodChannelVibrator implements VibratorDriver {
  const MethodChannelVibrator();

  static const channelName = 'com.zeenfic.gamypad/vibrator';
  static const _channel = MethodChannel(channelName);

  @override
  Future<VibratorCapabilities> capabilities() async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'capabilities',
      );
      return VibratorCapabilities(
        hasVibrator: result?['hasVibrator'] == true,
        hasAmplitudeControl: result?['hasAmplitudeControl'] == true,
      );
    } on PlatformException {
      return VibratorCapabilities.none;
    } on MissingPluginException {
      return VibratorCapabilities.none;
    }
  }

  @override
  Future<void> vibrate({
    required int durationMs,
    required int amplitude,
    int? dutyPercent,
    int? periodMs,
  }) async {
    try {
      await _channel.invokeMethod<void>('vibrate', {
        'durationMs': durationMs,
        'amplitude': amplitude,
        'dutyPercent': ?dutyPercent,
        'periodMs': ?periodMs,
      });
    } on PlatformException {
      // A failed buzz is not worth surfacing; the next effect tries again.
    } on MissingPluginException {
      // Not running on Android.
    }
  }

  @override
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on PlatformException {
      // Nothing to cancel, or the vibrator is gone.
    } on MissingPluginException {
      // Not running on Android.
    }
  }
}
