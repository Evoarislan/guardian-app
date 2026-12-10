# Android detection event handoff contract

## Status and scope

Design-only specification. No event bridge, database, classifier activation, or
SOS integration is implemented by this document. The native foreground service
continues to count accelerometer samples only. Do not enable the classifier or
change its notification until parity CI and device validation are complete.

The handoff is deliberately **at-least-once with idempotent consumption**, not
best-effort fire-and-forget and not exactly-once. A detection may be replayed
after process death; the consumer must make replay harmless.

## Ownership boundaries

- **Native service:** owns sensor lifecycle, monotonic timestamps, classifier
  invocation (only after parity gate), and a durable native pending-event
  outbox. It does not own user-facing escalation policy.
- **Flutter adapter:** drains pending native events, validates/version-checks
  the contract, persists each event in Guardian's durable event store, and
  acknowledges the native outbox row only after the Dart-side durable write
  succeeds.
- **Existing incident/cancel-window flow:** remains the sole owner of the
  countdown, cancellation, user confirmation, and escalation decisions.
- **SOS integrations:** are never called directly by the service or classifier.

No event may bypass the existing cancel window. An inactivity event is
low-confidence and must not be treated as proof of a fall.

## Version 1 event envelope

The bridge should use a typed envelope with these required fields:

| Field | Type | Contract |
|---|---|---|
| schemaVersion | integer | Starts at 1; unknown major versions are rejected and retained for diagnostics |
| eventId | UUID string | Generated once by native code when first persisted; immutable across retries |
| eventType | string | fall_pattern or inactivity only |
| observedAtUtcMs | integer | Wall-clock timestamp derived from a paired clock sample |
| observedAtElapsedMs | integer | Monotonic elapsed-realtime timestamp for ordering within a boot |
| bootSessionId | string | Random identifier generated once per boot/session and persisted; distinguishes elapsed-time epochs |
| source | string | phone_sensor |
| freshness | string | live at creation; consumer must not relabel stale replay as live |
| classifierVersion | string | Explicit implementation/config version |
| details | object | Allow-listed scalar classifier details only |
| createdAtUtcMs | integer | Time the outbox row was committed |

Do not serialize arbitrary Kotlin objects, stack traces, contact details, or
personal health data into the envelope. Keep the allow-list for details
specific to event type. Validate numeric ranges and required keys on both sides.

### Clock translation

At sample receipt, capture System.currentTimeMillis() and
SystemClock.elapsedRealtimeNanos() close together. Convert the sensor's
monotonic nanoseconds to elapsed milliseconds, then translate to UTC using the
paired offset:

observedAtUtcMs = pairedWallClockUtcMs + (sampleElapsedMs - pairedElapsedMs)

Never interpret SensorEvent.timestamp as Unix time. Persist both clocks and
the boot-session identifier. A reboot starts a new elapsed-time epoch. If the
paired offset is unavailable or inconsistent, preserve the monotonic timestamp
and mark the UTC timestamp unavailable rather than fabricating one. Wall-clock
changes after event creation must not mutate an existing event.

## Native outbox

Use a small SQLite table (Android platform SQLite; no new ORM required) with
at least:

- event_id primary key
- schema_version
- event_type
- payload_json
- created_at_utc_ms
- delivery_state (pending / acknowledged)
- attempt_count
- last_attempt_utc_ms

Insert the event and its immutable ID in one transaction before notifying
Flutter. Keep pending rows across service and process restarts. Acknowledge by
ID only after the Dart consumer confirms its own durable transaction. A
duplicate insert for the same ID must be a no-op, not a new event. Do not delete
unacknowledged rows on service stop, app task removal, or transient channel
failure.

Bound storage with a documented retention policy. Never silently evict
unacknowledged events to satisfy a size cap; if storage is full or corrupt,
surface a persistent, actionable monitoring-unavailable state and do not
pretend monitoring is safe.

## Flutter drain and idempotency

1. On app startup/resume and when the native bridge signals new data, request a
   bounded batch of pending envelopes.
2. Validate schema, event type, source, freshness, timestamp fields, and details.
   Reject malformed/unknown payloads without acknowledging them; record a
   privacy-safe diagnostic and expose a recoverable error state.
3. In one Dart-side durable transaction, insert the event using eventId as a
   unique key and record its ingestion status. If the ID already exists,
   treat it as successfully ingested (idempotent replay).
4. Only after the durable transaction commits, acknowledge that ID to native.
   If the app dies between steps 3 and 4, native replays it and Dart deduplicates.
5. Dispatch the already-persisted event to the existing incident flow. The
   incident flow must also deduplicate by event ID before opening a cancel
   window, so repeated delivery cannot open multiple windows.
6. Keep ingestion, incident creation, cancel-window completion, and escalation
   status separate. Acknowledging native delivery must not imply the user
   confirmed an alert or that escalation succeeded.

The bridge must support bounded batches, explicit acknowledgements, retry after
channel/process failure, and a query for pending count. Do not rely on a
one-shot MethodChannel callback as the only copy of an event.

## Consent, permissions, and user-visible state

- Monitoring remains explicitly user-started and user-stoppable.
- The service notification must accurately describe the current capability.
- If the user disables monitoring, stop sensor collection; preserve already
  persisted pending events for safe ingestion unless the user separately
  requests deletion under a clearly explained data policy.
- Do not send SMS, place calls, or contact emergency services from this layer.
- Do not treat foreground-service permission or a running notification as
  evidence that the sensor is delivering samples.
- Do not claim background protection when sensor availability, outbox health,
  or event handoff is unknown.

## Acceptance tests before activation

### Native outbox tests

- Event insert survives service stop/recreation and process restart.
- Duplicate event ID does not create a second row.
- Pending rows remain pending after failed channel delivery.
- Acknowledgement changes only the addressed row.
- Corrupt payload, database-full, and migration failure are visible and do not
  silently discard pending events.
- Bounded batch pagination does not skip or reorder pending rows.

### Flutter consumer tests

- Valid event is durably inserted before native acknowledgement.
- Crash/retry between insert and acknowledgement is deduplicated.
- Duplicate event ID cannot open a second incident or cancel window.
- Unknown schema, malformed details, and unsupported event types are rejected.
- Old boot-session elapsed timestamps are never compared as if they belong to
  the current boot.
- Clock rollback/forward does not rewrite stored event timestamps.

### Incident-flow tests

- Both event types enter only the existing confirmation/cancel-window path.
- The cancel window is shown once per event ID.
- User cancellation prevents escalation for that event.
- Timeout behavior follows the existing explicit consent and contact settings.
- No native service/classifier code calls SOS, telephony, SMS, or contacts.

### Device gate

Before enabling in a release, test on supported physical Android versions:
service start/stop, task removal, process death, reboot, permission denial,
missing accelerometer, storage failure, notification state, battery impact,
clock changes, and Flutter engine unavailable/recreated. Record device/API
matrix and observed outcomes. Synthetic parity alone is not a device test and
does not establish real-world fall-detection accuracy.

## Implementation order

1. Make current classifier parity tests and Android build green; explain any
   pre-existing Flutter test failures by comparison with the base branch.
2. Finish complete generated-trace parity and threshold/boundary review.
3. Implement and test the native SQLite outbox independently of classification.
4. Implement Dart durable ingestion and acknowledgement/replay tests.
5. Add event-ID deduplication to the existing incident/cancel-window boundary.
6. Only after the above, connect the classifier to the outbox behind an
   explicit user opt-in and a clearly disclosed, staged feature gate.
7. Complete physical-device and wearer-safe validation before any claim of
   background fall protection.
