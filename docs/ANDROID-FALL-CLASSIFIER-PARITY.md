# Android fall-classifier parity contract

## Status

A pure Kotlin classifier port and shared versioned synthetic fixtures now exist.
The Kotlin classifier is deliberately **not connected** to the Android foreground
service, event persistence, the Flutter engine, or SOS escalation. CI validation
is pending; no claim is made yet that the Android build or native tests pass.
The foreground service remains a sensor-counting foundation only.

This document is the acceptance contract for the classifier port and any future
service integration. It does not claim that phone accelerometry can reliably
identify a person's fall. Both Dart and Kotlin tests consume
`test/fixtures/motion_classifier_v1.tsv`; it currently covers representative
positive, negative, timing-boundary, gap, and inactivity scenarios. The fixture
data is synthetic, not recorded from a person or a phone; full parity coverage
of every generated Dart trace remains a pre-enablement requirement.

## Single source of truth

The current Dart implementation is:

- `lib/adapters/motion_detector.dart`
- `lib/adapters/phone_sensor_config.dart`
- `lib/adapters/accel_sources.dart`

The Android implementation must be a behaviorally equivalent port of these
files, not a separately tuned algorithm. Do not change thresholds to make
synthetic traces pass. Any threshold change requires a separately reviewed
Dart change, updated synthetic and real-device validation notes, and explicit
disclosure in the session result.

## Fixed default configuration

| Setting | Default | Meaning |
|---|---:|---|
| `freeFallThresholdG` | 0.5 g | Free-fall when magnitude is strictly below |
| `freeFallMinMs` | 80 ms | Minimum continuous free-fall duration |
| `impactThresholdG` | 2.5 g | Impact when magnitude is greater than or equal |
| `impactWithinMsOfFreeFall` | 1,000 ms | Maximum delay after free-fall ends |
| `impactSettleMs` | 500 ms | Ignore impact settling/bounce period |
| `stillnessWindowMs` | 3,000 ms | Required stillness after settling |
| `stillnessToleranceG` | 0.15 g | Still if magnitude is within 1 g ± tolerance |
| `maxSampleGapMs` | 500 ms | Break pending fall candidate across larger gaps |
| `inactivityMs` | 1,200,000 ms | Possible inactivity / long-lie interval |
| `motionToleranceG` | 0.08 g | Motion if magnitude deviates more than this from 1 g |
| `inactivityMaxGapMs` | 10,000 ms | Restart inactivity clock after larger gaps |

The other two config values concern check-in scheduling and do not belong in
the accelerometer classifier: `checkInPromptGraceMs` (30 minutes) and
`missedCheckInEscalates` (false).

## Sensor normalization and time

1. Android accelerometer `SensorEvent.values[0..2]` are in m/s². Divide each
   axis by 9.80665 before calculating magnitude, matching
   `SensorsPlusAccelSource`. Never compare raw m/s² values to thresholds in g.
2. Use all three axes and Euclidean magnitude
   `sqrt(x*x + y*y + z*z)`; do not use a single axis or remove gravity.
3. `SensorEvent.timestamp` is monotonic nanoseconds, not Unix epoch time.
   Convert to elapsed milliseconds for all interval/gap comparisons. If an
   event timestamp must be displayed or persisted as a wall-clock instant,
   translate it using a paired wall-clock/elapsed-realtime offset; do not
   mix monotonic and epoch timestamps.
4. Sensor delivery is best-effort. A requested sampling delay is not a
   guaranteed rate. Missing samples must never be treated as stillness.

## Fall state machine

The native state machine must preserve this sequence and boundary behavior:

1. `watching`: enter `freeFall` when magnitude is **< 0.5 g**.
2. `freeFall`: track minimum magnitude. When magnitude is no longer below
   threshold, require elapsed duration **>= 80 ms**. Otherwise reset.
3. `armed`: require an impact within **1,000 ms** of free-fall end. An impact
   is magnitude **>= 2.5 g**. If the time window expires, reset.
4. `settling`: wait at least **500 ms** from impact.
5. `still`: require every subsequent sample to remain within **1 g ± 0.15 g**
   for **3,000 ms**. Any out-of-band sample resets the candidate.
6. Emit one `fall_pattern` event on completion, including rounded `peakG`,
   `minG`, `freeFallMs`, and `stillForMs`; then reset to `watching`.

A gap strictly greater than 500 ms while a fall candidate is pending resets
that candidate before processing the next sample. Preserve the Dart transition
ordering when a sample ends free-fall and also qualifies as impact.

## Inactivity state machine

- First sample starts the stillness clock.
- A sample whose magnitude differs from 1 g by **more than 0.08 g** resets
  the inactivity clock and clears the fired flag.
- A gap strictly greater than 10,000 ms also restarts the clock; never infer
  inactivity across an interval when the service was not receiving samples.
- Emit one low-confidence `inactivity` event after **20 minutes** of
  uninterrupted stillness. A later motion sample rearms it.

This is a possible long-lie signal, not proof that the wearer is on the floor.

## Event and escalation boundary

The classifier must emit typed detection events only. It must not own or call
the Guardian escalation engine, send SMS/calls, contact emergency services,
or bypass consent. A future event bridge must preserve:

- type (`fall_pattern` or `inactivity`)
- observed wall-clock timestamp
- source (`phone_sensor`) and freshness (`live`)
- details and classifier/config version
- a stable event ID for deduplication

A durable pending-event/outbox layer and an explicit, tested Dart consumer are
required before background detections can enter the existing 60-second cancel
window. Replayed events after process restart must not open duplicate windows.

## Required parity and safety tests before enabling classification

1. Port the existing synthetic Dart traces to a shared, versioned fixture
   format, then feed identical samples into Dart and Kotlin implementations.
2. Compare event count, event type, completion sample/time, and details within
   explicitly documented floating-point rounding tolerance.
3. Include threshold-boundary cases (just below/at/above each threshold),
   short free-fall, impact without free-fall, soft landing, movement after
   impact, exact and over-limit sample gaps, duplicate/out-of-order timestamps,
   and long inactivity gaps.
4. Verify repeated start/stop, service recreation, process death, reboot,
   notification dismissal, permission denial, and unavailable sensor on
   representative physical Android devices and API levels.
5. Test event persistence, deduplication, clock changes, and cancel-window
   behavior independently from classifier parity.
6. Keep the user-facing notification explicit until classification and the
   event-to-escalation path are fully implemented and verified.

Synthetic parity proves only that the two implementations agree on the same
inputs. It does not validate sensitivity, specificity, false-alarm rate, or
real-world fall detection performance. Physical-device and wearer testing,
with informed consent and a safe test protocol, remains necessary.
