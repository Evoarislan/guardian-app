# Guardian

**Protection gated on nothing but the phone already in their pocket.**

Guardian is an open-source safety app for people living alone. It is designed to detect a possible fall, give the wearer a chance to cancel, alert trusted contacts in order, and reach a monitored-dispatch handoff only when the contact cascade receives no acknowledgment.

Guardian is a safety and escalation aid—not a medical device. Wearables are optional; the phone is the base device.

## The escalation flow

```
possible fall / trigger
        |
        v
60-second cancel window
        | cancelled                  | no response
        v                           v
      resolved                 ordered contact cascade
                                (120 seconds/contact)
                                      |
                   +------------------+------------------+
                   | acknowledged    | all timeouts    |
                   v                 v                 |
                resolved      monitored dispatch      |
                              (sandbox/disabled)     |
```

- The wearer can cancel during the cancel window and during the contact cascade, before dispatch is invoked.
- Contacts are attempted one at a time, in the configured order.
- An acknowledgment stops the cascade.
- Guardian does not dial emergency numbers directly. Dispatch is a monitored-service interface and is disabled by default in this demo.

## Current implementation

The repository has progressed beyond the original scaffold:

- **Flutter app shell:** wearer home, cancel-window shell, interactive rehearsal, recorded timeline, provider view, consent screen, phone-protection screen, and vitals screen.
- **Dart escalation engine:** deterministic state machine with injectable scheduler, cancellation, sequential contact acknowledgment windows, and dispatcher/notifier interfaces.
- **Interactive rehearsal:** run a simulated episode, cancel during the cancel window or cascade, simulate a kin acknowledgment, or let the cascade exhaust and reach the disabled dispatch step. Rehearsal uses an explicitly scaled clock.
- **Phone sensor adapter:** accelerometer-based fall-pattern detection and inactivity/check-in logic. Sensor monitoring currently runs only while the Phone Protection screen is open; background Android service support is not implemented.
- **Health-store adapter:** reads supported health observations through the platform package, with source and freshness displayed. Real Health Connect/HealthKit reads remain unverified on devices.
- **Consent gates:** wearer-owned, deny-by-default sharing grants. Grants are local in-memory demo state and reset when the app closes.
- **FHIR R4 export:** offline bundle generation for synthetic demo data, with source/freshness labeling. No HAPI server round-trip is implemented/verified.
- **Tamper-evident event log:** hash-chained incident history with verification in the rehearsal and timeline views.
- **Mock adapters and proof fixtures:** simulated inputs are labelled simulated; dispatch remains disabled unless an explicitly configured sandbox implementation is provided.

## Run locally

Install Flutter and Dart compatible with the SDK constraints in `pubspec.yaml`, then:

```bash
flutter pub get
flutter test
```

The pre-existing Node reference engine has its own tests:

```bash
cd engine
npm test
```

For a real-device build, use Flutter's Android/iOS setup guides and review platform permissions before testing. A successful unit test is not proof that sensor behavior, audio playback, or health-store permissions work on a physical phone.

## Honest limits

- Fall detection needs the phone to be on the person. A phone left on a table cannot detect a fall in another room.
- Sensor detection and background monitoring are not yet verified as a continuous, real-world protection service.
- Phone sensor monitoring is foreground-only at present.
- Real health-store reads and platform permission flows need device verification.
- Kin SMS/voice delivery is not integrated in this demo; rehearsal notifications are simulated.
- Dispatch is disabled; no emergency services are contacted.
- Health data can be stale or batch-synced; each value's source and freshness matter.
- Guardian does not diagnose, treat, or replace emergency services or a dedicated medical alert service.

## Frankenstein integration

Guardian brings together phone motion sensing, platform health-store APIs, optional wearable adapters, voice prompts, a sequential contact escalation engine, and a FHIR R4 incident record. These systems have different APIs and data freshness; Guardian normalizes them while preserving source and freshness labels.

## Project disclosures

This is a Kiroween 2026 Frankenstein entry. See the `.kiro/specs/guardian/` documents, `.kiro/steering/` safety and verification rules, and the `SESSION-*-RESULT.md` files for scope, pre-existing-code disclosure, implementation details, and unverified gaps.

## License

MIT. See [LICENSE](LICENSE).
