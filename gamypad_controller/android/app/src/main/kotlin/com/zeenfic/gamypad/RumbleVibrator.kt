package com.zeenfic.gamypad

import android.content.Context
import android.os.Build
import android.util.Log
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Bridges the Dart `RumbleManager` to Android's vibrator.
 *
 * Dart decides what should vibrate and for how long; this only executes it.
 * It still bounds everything itself, so a buggy caller cannot leave the phone
 * buzzing: durations are capped and every effect is a one-shot that the
 * system ends on its own.
 */
class RumbleVibrator(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "com.zeenfic.gamypad/vibrator"

        /** Filter logcat with `adb logcat -s GamypadRumble`. */
        private const val TAG = "GamypadRumble"

        /** Hard ceiling for one vibration, regardless of what Dart asks for. */
        const val MAX_DURATION_MS = 10_000L
    }

    private val vibrator: Vibrator? by lazy {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager =
                context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
    }

    /** Stops any vibration. Safe to call at any time. */
    fun cancel() {
        Log.d(TAG, "cancel")
        try {
            vibrator?.cancel()
        } catch (_: Exception) {
            // Nothing useful to do if the vibrator is already gone.
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "capabilities" -> {
                val v = vibrator
                Log.d(
                    TAG,
                    "capabilities: model=${Build.MANUFACTURER} ${Build.MODEL} " +
                        "sdk=${Build.VERSION.SDK_INT} " +
                        "hasVibrator=${v?.hasVibrator()} " +
                        "hasAmplitudeControl=${v?.hasAmplitudeControl()} " +
                        "source=${if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) "VibratorManager.defaultVibrator" else "Vibrator service"}"
                )
                result.success(
                    mapOf(
                        "hasVibrator" to (v?.hasVibrator() == true),
                        "hasAmplitudeControl" to (v?.hasAmplitudeControl() == true),
                    )
                )
            }

            "vibrate" -> {
                val v = vibrator
                if (v == null || !v.hasVibrator()) {
                    result.success(null)
                    return
                }
                val durationMs = (call.argument<Number>("durationMs")?.toLong() ?: 0L)
                    .coerceIn(1L, MAX_DURATION_MS)
                val requested = call.argument<Number>("amplitude")?.toInt()
                    ?: VibrationEffect.DEFAULT_AMPLITUDE
                val amplitude =
                    if (requested == VibrationEffect.DEFAULT_AMPLITUDE || !v.hasAmplitudeControl()) {
                        VibrationEffect.DEFAULT_AMPLITUDE
                    } else {
                        requested.coerceIn(1, 255)
                    }
                val ampControl = v.hasAmplitudeControl()
                val duty = call.argument<Number>("dutyPercent")?.toInt()
                val periodMs = (call.argument<Number>("periodMs")?.toLong() ?: 60L)
                    .coerceIn(20L, 200L)

                // Without amplitude control a steady buzz is always full
                // strength, so intensity is faked by pulsing the motor: on for
                // `duty`% of every period. Finite and bounded: it ends by itself.
                val pulsed = duty != null && duty in 1..99 && !ampControl
                val effect: VibrationEffect
                val effectType: String
                if (pulsed) {
                    val on = (periodMs * duty!! / 100).coerceAtLeast(1L)
                    val off = (periodMs - on).coerceAtLeast(1L)
                    val cycles = ((durationMs + periodMs - 1) / periodMs).toInt().coerceIn(1, 400)
                    val timings = LongArray(cycles * 2)
                    var i = 1 // timings[0] is the initial delay, 0
                    repeat(cycles) {
                        timings[i++] = on
                        if (i < timings.size) timings[i++] = off
                    }
                    effect = VibrationEffect.createWaveform(timings, -1)
                    effectType = "Waveform(duty=$duty% on=${on}ms off=${off}ms cycles=$cycles)"
                } else {
                    effect = VibrationEffect.createOneShot(durationMs, amplitude)
                    effectType = if (amplitude == VibrationEffect.DEFAULT_AMPLITUDE) {
                        "OneShot(DEFAULT_AMPLITUDE: plain on/off)"
                    } else {
                        "OneShot(amplitude=$amplitude)"
                    }
                }
                Log.d(
                    TAG,
                    "vibrate: requestedDuration=${call.argument<Number>("durationMs")}ms " +
                        "appliedDuration=${durationMs}ms " +
                        "requestedAmplitude=$requested appliedAmplitude=$amplitude " +
                        "effect=$effectType hasAmplitudeControl=$ampControl"
                )
                try {
                    v.vibrate(effect)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("vibrate_failed", e.message, null)
                }
            }

            "cancel" -> {
                cancel()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }
}
