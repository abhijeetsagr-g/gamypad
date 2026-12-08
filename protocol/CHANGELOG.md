## 1.0.0

- Initial version.

## 1.1.0

- Add `MotionMessage` (`action: "motion"`): gyro in millidegrees/s and accelerometer in milli-g, in the controller frame.

## 1.2.0

- Add rumble (force feedback, PC to phone): `RumbleEffectStart`, `RumbleEffectStop`, `RumbleEffectRemove`, `RumbleStopAll`, under the sealed `RumbleMessage`. Marked by `"protocol":"rumble"` with its own `version` (1); magnitudes stay in the Linux 0..65535 range, time is in milliseconds, out-of-range values are clamped when parsing.
