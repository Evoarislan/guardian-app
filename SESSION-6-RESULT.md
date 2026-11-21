# SESSION 6 RESULT: phone sensor adapter + health store reads

Both real-data adapters are built behind the existing contracts. **Neither
has touched real hardware or a real health store.** The VM has no phone, no
accelerometer, no Health Connect and no HealthKit. Everything below that
says "tested" means tested on synthetic traces or fake fixtures.

## Plugin outcomes

| Part | Package | Outcome |
|---|---|---|
| 1 | `sensors_plus ^7.1.1` | **Resolved** from pub.dev; `flutter analyze` clean. It is the live source on Android/iOS (`SensorsPlusAccelSource`). Never started on this VM. |
| 2 | `health ^14.0.0` | **Resolved** from pub.dev; `flutter analyze` clean. `HealthPackageSource` wraps it. Never called against a real store. |

No fallback route was needed for either part. The injectable interfaces
(`AccelSource`, `HealthPlatformSource`) exist anyway, and the labelled
fallbacks (`SyntheticAccelSource`, `UnavailableHealthSource`) are what run
on this VM and in tests.

`flutter build web` still compiles with both packages (160.9 s, output to
/tmp, not committed). The only warnings are the pre-existing `flutter_tts`
wasm dry-run notes.

## Part 1: PhoneSensorAdapter (lib/adapters/)

- `phone_sensor_config.dart`: `PhoneSensorConfig`, the ONE place for all 13
  settings (values shown on the Phone protection screen). Defaults:
  free-fall < 0.5 g for >= 80 ms; impact >= 2.5 g within 1000 ms of free-fall;
  500 ms settle; stillness |mag-1| <= 0.15 g for 3000 ms; sample gap > 500 ms
  breaks a candidate; inactivity 20 min with motion tolerance 0.08 g and
  gaps > 10 s not counted as stillness; check-in prompt grace 30 min;
  `missedCheckInEscalates` false.
- `motion_detector.dart`: pure, timestamp-driven detector (no timers).
  Hard-fall signature (free-fall -> impact -> stillness) and inactivity /
  long-lie.
- `accel_sources.dart`: `AccelSource` interface; `SensorsPlusAccelSource`
  (m/s² to g, source `phone_sensor`, `isLive` true); `SyntheticAccelSource`
  (source `synthetic`, `isLive` false, refuses samples not labelled
  synthetic); `defaultAccelSource()` picks the real sensor on Android/iOS
  only; the SYNTHETIC trace builders.
- `checkin_scheduler.dart`: missed check-in hook on the engine's `Scheduler`
  (waiting -> soft prompt -> grace -> missed; check-in at any point cancels;
  optional daily re-arm).
- `phone_sensor_adapter.dart`: `PhoneSensorAdapter implements PhoneSensors`
  (`onAccelerometer`, `onFallPattern`, `stop`) plus `onTrigger`. A trigger's
  source and freshness are **derived** from the source that produced it. A
  fake-clock check-in is labelled `simulated`; only the real scheduler gets
  `live`.
- `protections.dart` + `lib/screens/phone_protection_screen.dart`: "Which
  protections are active on this phone". A sensing protection counts only if
  the source is a real sensor AND samples have arrived, and even then it is
  "LIMITED", never "active": the Android foreground service is not built, and
  iOS suspends apps in the background. Both limits are in the copy, per OS.
- Wiring: when the adapter fires a cascade-tier trigger the Phone protection
  screen opens the interactive rehearsal with `sensorTrigger`; that calls
  `InteractiveRehearsal.startFromPhoneTrigger` which uses the same
  `engine.trigger()` path, cancel window, Session 5 alarm and voice prompt as
  the simulator. The log's `trigger_received.details.signal` keeps the
  trigger's own label (`synthetic` / `simulated` in every test here). The
  rehearsal banner says whether the trigger was a SYNTHETIC trace or a sensor.
- The manual control is labelled on screen: "SIMULATION (not a real sensor)
  ... Play SYNTHETIC fall trace (SIMULATED)". It exists only when the source
  is synthetic.
- Missed check-in default tier is **digest** (ARCHITECTURE section 4: lowest
  tier first): it never reaches the engine unless the wearer policy
  `missedCheckInEscalates` is on. The digest flag is in-memory only; no kin
  digest exists.

### Thresholds not tuned
`phone_sensor_config.dart` was written before the traces and was **not
edited afterwards**. No before/after value exists. Every detector test
(fall, no-fall near-misses, inactivity) passed on the first run; the only
first-run failures were in the screen and default-source tests (see
"Failures on the record", item 3).

### Synthetic traces used (every sample `source: 'synthetic'`)
Hand-built shapes, NOT recordings of a person or phone:
- `syntheticFallTrace`: 2 s rest, 300 ms at 0.1 g, impact 4.0 g peak, 5 s
  stillness. Expect one `fall_pattern`.
- `syntheticWalkingTrace`: 30 s at 0.6-1.4 g, ~2 Hz. Expect nothing.
- `syntheticFallThenMovementTrace`: free-fall + impact, then the phone moves.
  Expect nothing.
- `syntheticImpactWithoutFreeFallTrace`: 2.9 g impact, no free-fall, then
  still. Expect nothing.
- `syntheticSoftLandingTrace`: free-fall, 1.8 g landing, still. Expect
  nothing.
- `syntheticFlatTrace`: motionless 1 g at 1 Hz for 19:59 (nothing), 20:00
  (one `inactivity`, confidence `low`), 30:00 (still exactly one).
- A fall trace with 2 s of samples removed after the impact: nothing (gap).

A pass on any of these says nothing about a real phone. The false-positive
behaviour on real motion (stairs, putting a phone down hard, a bag, a bus) has
**not been observed**.

## Part 2: HealthStoreAdapter (lib/adapters/)

- `health_store.dart`: added the `HealthStore` contract interface; the mock
  now implements it (behaviour unchanged).
- `health_store_adapter.dart`: `HealthStoreAdapter implements HealthStore`
  over a `HealthPlatformSource`; `UnavailableHealthSource`;
  `HealthFreshnessConfig` (same style as Part 1); `assessReading()`;
  `formatAge`; `latestPerType`.
- `health_package_source.dart`: `HealthPackageSource` over the `health`
  package, plus the pure mapping helpers `rawFromPoint`, `stepsSample`,
  `healthTypeFor`. Sleep is `SLEEP_SESSION` on Android and `SLEEP_ASLEEP` on
  iOS. Steps use the platform's own de-duplicated daily total with the latest
  record time as `observedAt`.
- Types: heart_rate, spo2, steps, sleep. Weight is **not** read: the contract
  does not carry it.
- Every observation keeps `source` (`health_connect` / `healthkit`) and
  `ts` = observedAt (the sample's own time, not the fetch time).
- Freshness is `fetched` with an age, **never `live`**: there is no code path
  that produces `live` from a store. The mock is `simulated`.
- **The rule** (`assessReading`): older than the bound (default 30 min) =>
  `digestOnly`, `canTriggerCascade` false. Also digest-only: simulated
  readings, future-dated readings, steps and sleep (only heart_rate and spo2
  can ever be cascade-eligible). The simulated and non-guardrail exclusions
  are my addition beyond the spec's stale rule. Even an eligible reading
  starts nothing today: **no threshold rule exists**, so no vitals reading can
  reach the engine. That remainder stays open in tasks.md.
- `lib/screens/vitals_screen.dart` ("Vitals from health store"): per type,
  value + source + `fetched, N min ago (observed at HH:MM)` + a DIGEST ONLY
  note where the rule applies. With no real store (this VM) it shows "NO
  HEALTH STORE AVAILABLE" and the reason, and **no values at all, simulated
  or otherwise**. It also says real reads are not verified.

### Platform plumbing (static only, NOT built)
- Android: `AndroidManifest.xml` has READ-only Health Connect permissions
  (heart rate, oxygen saturation, steps, sleep), the `queries` entries, the
  permissions-rationale intent filter and the `ViewPermissionUsageActivity`
  alias; `MainActivity` now extends `FlutterFragmentActivity` (the plugin
  needs it); `compileSdk = 37` (the plugin's stated requirement; Flutter's
  default is lower). AGP 9.3.1 and Gradle 9.5.0 in the repo already meet the
  plugin's stated minimums.
- iOS: `NSHealthShareUsageDescription` in `Info.plist` (read only; no
  `NSHealthUpdateUsageDescription` because nothing is written);
  `Runner.entitlements` with `com.apple.developer.healthkit`; the three
  Runner build configurations in `project.pbxproj` point at it via
  `CODE_SIGN_ENTITLEMENTS` (a hand edit of 3 lines).
- None of this has been built. The VM has no Android SDK and no Xcode. The
  plugin README's `<activity-alias>` and queries were applied from its docs.
  The alias targets MainActivity because no privacy-policy screen exists.

## Verification

```
flutter analyze   -> No issues found!
flutter test      -> 00:42 +190: All tests passed!      (was 118; +72)
  phone_sensor_test.dart      +37
  health_store_test.dart      +31
  home_destinations_test.dart  +4
cd engine && npm test -> 21 passed, 0 failed, 21 total
git diff --stat -- engine lib/engine   -> (empty)
git status --short engine lib/engine   -> (empty)
```

Gate items:
- **Tests green**: yes (above). Includes cancel and full-lapse runs from a
  sensor-opened episode, a digest-tier trigger refused by the engine path,
  the stale-reading rule at the exact 30:00 / 30:00.001 boundary, and the
  mapping of plugin `HealthDataPoint` objects constructed in the test.
- **Log verifies**: `ctl.log.verify().ok` is asserted true after the
  sensor-opened cancel run and after the full unacknowledged run.
- **Live reproduction**: NOT performed as a judge would. No display and no
  phone on this VM. The flow is covered by widget tests only (Phone
  protection -> SYNTHETIC fall control -> rehearsal screen with banner and
  I'M OK). The drop test and live sensing are not done.
- **Labels audited**: by reading the code and by assertions (synthetic
  trigger `synthetic`/`simulated`; vitals rows `fetched`, no row text says
  live; no `UNLABELLED` row on the sensor-opened rehearsal). Caveat:
  timeline rows carry the run-level label (`simulator` / `simulated`, because
  everything after the trigger is simulated). The trigger's own source is in
  the banner and the log entry, not on each timeline row. For a future
  real-sensor trigger the rows will therefore understate liveness, which is
  the safe direction. I did not do a full on-screen walk-through.
- **Prohibitions grepped** over `lib/`, `android/app/src`, `ios/Runner`: hits
  are only the pre-existing "never calls 911" disclaimers, the disabled
  Noonlight dispatcher (`lib/engine/dispatcher.dart`, unmodified), and
  disclaimer text ("not clinically validated", "no diagnosis"). No dialing, no
  credentials, no network calls in the new files (grep for `http`, `dart:io`,
  `HttpClient` in the new adapter and screen files: no matches).
- `git diff` for `engine/` and `lib/engine/`: empty. No engine change was
  needed, so no proposal is attached.

## NOT verified / NOT done (stated plainly)
- **On-device sensing**: `SensorsPlusAccelSource` has never run. Sampling
  rate, timestamp behaviour (I use `event.timestamp`), battery cost and the
  detector's behaviour on real motion are unknown.
- **Real health-store reads**: `HealthPackageSource` has never read a record.
  Untested assumptions: Health Connect / HealthKit return the units and
  values I map (SpO2 as a percent or a fraction; sleep value as minutes),
  `getTotalStepsInInterval` behaves as documented, and the `limit` argument
  returns the newest points. iOS sleep is the latest ASLEEP segment, not a
  night total.
- **Real-phone drop test**: not done.
- **Android foreground service**: not built. I declared no service and no
  foreground-service permission on purpose: a manifest entry for a class that
  does not exist would claim something that is not there. Sensing runs only
  while the Phone protection screen is open; there is no background sensing on
  either OS in this build.
- **Android / iOS builds**: neither attempted (no SDK, no Xcode). The
  `compileSdk = 37`, MainActivity, manifest and entitlement edits are
  unverified by a build.
- **Long-lie gentle prompt** (ARCHITECTURE section 4): not built. Inactivity
  opens the cancel window directly. A phone set down on a table is
  indistinguishable from a long lie and is flagged low confidence only.
- **Check-in**: in-process timer only. No persistence, no notification, no
  background run; it is lost on app close.
- **No vitals threshold rule**: nothing from the health store can start an
  escalation.
- **`currentLocation()`** from the JS phone-sensors contract is not
  implemented in Dart (no location plugin added). The rehearsal still uses the
  labelled simulator location.
- The detection settings are not clinically validated and not tuned against
  any real data.
- `tasks.md` now has the Phase 2 PhoneSensorAdapter box and the Phase 3
  HealthStoreAdapter box checked **for code + synthetic/fake tests only**.
  The foreground service, long-lie prompt, drop test, on-device verification
  of reads, and the threshold remainder are separate unchecked lines.

## Failures on the record
1. **Accidental repo-wide reformat.** After the code compiled I ran
   `dart format lib test`, which rewrote ~25 tracked files including
   `lib/engine/*` (forbidden territory). I caught it from `git status`,
   reverted every tracked file I had not meant to touch with `git checkout`,
   re-applied my six intended edits by script, and confirmed
   `git diff --stat -- engine lib/engine` is empty. No engine content was
   ever committed changed. (I later ran `dart format` on
   `lib/screens/home_screen.dart` only, a file I was already restructuring, so
   its diff is larger than the logical change.)
2. **120 px floor broken, then fixed.** Adding the second row of small home
   buttons (and a longer footer line) dropped the big buttons to 95.5 px
   (measured at 411x891; baseline 134.5). Two existing tests failed
   (`shell_test` "home: two big buttons", `consent_test` "big buttons stay >=
   120px", each reporting 36.5 px before I shortened the text). Fix: the home
   body now scrolls (`SingleChildScrollView` + `IntrinsicHeight`) and each big
   button has `minHeight: 120` (`bigButtonMinHeight`). New
   `home_destinations_test.dart` asserts >= 120 at 360x640, 411x891 and
   320x568. I also shortened the two label strings I had lengthened.
3. **First run of `phone_sensor_test.dart`: 3 failures, all test harness.**
   `flutter_test` reports Android as the default platform, so
   `defaultAccelSource()` returned the real sensors_plus source in tests. I set
   a non-phone platform override and injected a synthetic adapter in the screen
   tests. No threshold was changed.
4. One test (screen label audit) first failed on a `findsOneWidget` that
   matched two stacked screens; changed to `findsWidgets`.
5. Removed `ACTIVITY_RECOGNITION` from the manifest after adding it: nothing
   requests it at runtime and Health Connect steps do not need it.
