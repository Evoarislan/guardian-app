# Android foreground monitoring foundation

## Scope

This change adds an Android foreground-service lifecycle and a persistent, honest status notification. The service subscribes to the device accelerometer while it is running and reports a bounded sample count. Raw sensor samples are not stored.

**This is not background fall detection.** The existing fall classifier, check-in scheduler, cancel window, and escalation engine still run in Flutter while the protection screen is active. The native service does not yet classify falls, forward classified events into the Dart engine, run check-ins, or contact anyone. The notification and Android-only opt-in UI explicitly say so.

## Platform behavior

- Flutter controls the service through the monitoring MethodChannel with start and stop methods.
- The Phone protection screen exposes an explicit Android-only start/stop control; its local status is not a persisted or OS-verified service state.
- Android displays an ongoing low-importance notification while the service runs.
- The service is not exported; other apps cannot start or control it.
- Android may still stop the process under system or user restrictions.
- Android 14+ special-use foreground-service policy applies. Distribution requires checking current Play policy and target-SDK requirements.

## Not included

- Background execution of the Dart MotionDetector.
- Native fall-pattern classification or event handoff to Dart.
- SOS countdown or escalation while the Flutter UI is absent.
- Scheduled check-ins or reboot restoration.
- iOS background implementation.
- Physical-device, battery, process-death, or Android-version validation.

## Next engineering steps

1. Define a versioned native event contract and durable pending-event handoff.
2. Port fall classification into the service with deterministic parity tests against Dart; do not change thresholds silently.
3. Hand a classified event into the existing cancel-window/SOS flow safely when the Flutter UI is absent or the process is recreated.
4. Persist only the minimum required monitoring configuration and recover safely after process recreation/reboot with explicit user consent.
5. Validate on supported Android devices and document battery/OS limitations.
6. Design a separate iOS approach within Apple background-execution rules.
