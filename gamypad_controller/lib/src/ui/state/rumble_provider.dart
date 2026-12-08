import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gamypad_controller/src/connection/connection_status.dart';
import 'package:gamypad_controller/src/connection/transport_provider.dart';
import 'package:gamypad_controller/src/rumble/method_channel_vibrator.dart';
import 'package:gamypad_controller/src/rumble/rumble_manager.dart';
import 'package:gamypad_controller/src/rumble/vibrator.dart';
import 'package:gamypad_controller/src/settings/setting_model.dart';
import 'package:gamypad_controller/src/ui/state/connection_controller.dart';
import 'package:gamypad_controller/src/ui/state/setting_controller.dart';

/// Logs one `[rumble] ...` line per received message and per vibrator call to
/// logcat (`adb logcat -s flutter GamypadRumble`). Flip to false to silence.
const rumbleDiagnostics = true;

/// The phone's vibrator. Overridden in tests with a fake.
final vibratorProvider = Provider<VibratorDriver>(
  (ref) => const MethodChannelVibrator(),
);

/// Turns rumble from the PC into vibration while the pad is on screen.
///
/// `autoDispose` and watched by the controller screen, like the gyro: when the
/// pad goes away the manager is disposed, which silences the phone.
///
/// The manager is told to stop on *every* connection status change, so a
/// dropped link or a reconnect can never leave a stale effect running.
final rumbleManagerProvider = Provider.autoDispose<RumbleManager>((ref) {
  final manager = RumbleManager(
    vibrator: ref.watch(vibratorProvider),
    log: rumbleDiagnostics ? debugPrint : null,
  );
  ref.onDispose(manager.dispose);

  bool enabledIn(AsyncValue<SettingModel> settings) =>
      settings.value?.realtimeRumble ?? false;

  manager.enabled = enabledIn(ref.read(settingControllerProvider));
  ref.listen(
    settingControllerProvider,
    (_, next) => manager.enabled = enabledIn(next),
  );

  final subscription = ref
      .watch(transportProvider)
      .incoming
      .listen(manager.handle);
  ref.onDispose(subscription.cancel);

  ref.listen<ConnectionStatus>(
    connectionControllerProvider.select((c) => c.status),
    (_, _) => manager.cancelAll(),
  );

  return manager;
});
