// HealthStoreAdapter: real reads behind the health-store contract
// (adapters/health-store.js, lib/adapters/health_store.dart).
//
//   HealthPlatformSource  (Health Connect / HealthKit via the `health`
//        |                 package, or a fake in tests, or "unavailable")
//        v
//   HealthStoreAdapter  -> HealthObservation (type, value, unit, ts =
//        |                 observedAt, source = store, deviceLabel)
//        v
//   assessReading()     -> age, freshness label, digest-vs-trigger rule
//
// HONESTY:
//  - Health-store data is BATCH. A reading read from a store is labelled
//    'fetched' with its age, never 'live'. There is no code path here
//    that produces 'live'.
//  - Nothing is ever fabricated. If the platform source is unavailable
//    the adapter returns an empty list and explains why in [status].
//  - Contract types: heart_rate, spo2, steps, sleep. (The contract does
//    not carry weight, so weight is not read.)

import 'health_store.dart';

/// Contract types this adapter reads.
const List<String> healthContractTypes = [
  'heart_rate',
  'spo2',
  'steps',
  'sleep',
];

/// Settings in one place, same style as PhoneSensorConfig.
class HealthFreshnessConfig {
  const HealthFreshnessConfig({
    this.freshnessBoundMs = 30 * 60 * 1000,
    this.futureSkewToleranceMs = 60 * 1000,
    this.readWindowMs = 48 * 60 * 60 * 1000,
    this.maxPerType = 500,
    this.guardrailTypes = const ['heart_rate', 'spo2'],
  });

  /// A reading older than this (ms) is downgraded to a digest item and
  /// can never act as a cascade trigger. Default 30 minutes
  /// (docs/ARCHITECTURE.md section 4).
  final int freshnessBoundMs;

  /// A timestamp this far ahead of now (ms) or more is not trusted.
  final int futureSkewToleranceMs;

  /// How far back a read looks when the caller gives no sinceTs.
  final int readWindowMs;

  /// Cap on records per type per read.
  final int maxPerType;

  /// Only these types may ever be cascade-eligible. Steps and sleep are
  /// context, never a trigger.
  final List<String> guardrailTypes;

  Map<String, Object> toJson() => {
    'freshnessBoundMs': freshnessBoundMs,
    'futureSkewToleranceMs': futureSkewToleranceMs,
    'readWindowMs': readWindowMs,
    'maxPerType': maxPerType,
    'guardrailTypes': guardrailTypes,
  };
}

/// One sample as the platform layer reports it (already mapped to the
/// contract's type names and units).
class RawHealthSample {
  const RawHealthSample({
    required this.type,
    required this.value,
    required this.unit,
    required this.observedAt,
    required this.store,
    required this.sourceName,
    this.deviceModel,
  });
  final String type;
  final num value;
  final String unit;

  /// When the sample was taken (epoch ms), NOT when it was fetched.
  final int observedAt;

  /// 'health_connect' | 'healthkit'.
  final String store;

  /// The app that wrote it (e.g. the watch companion app).
  final String sourceName;
  final String? deviceModel;
}

/// Whether the platform layer can read at all, and why not.
class HealthSourceStatus {
  const HealthSourceStatus.available(this.store)
    : available = true,
      reason = null;
  const HealthSourceStatus.unavailable(this.reason)
    : available = false,
      store = null;
  final bool available;
  final String? store;
  final String? reason;
}

/// The platform layer, isolated behind an interface so the adapter and
/// its tests never touch a plugin.
abstract class HealthPlatformSource {
  Future<HealthSourceStatus> status();

  /// Ask the OS for READ access to [types] (contract names). Returns
  /// whether the OS reported success. On iOS this does NOT mean read
  /// access was granted (HealthKit does not say).
  Future<bool> requestPermissions(List<String> types);

  /// At most [maxPerType] samples per type with observedAt in
  /// [fromMs, toMs], newest first.
  Future<List<RawHealthSample>> read({
    required List<String> types,
    required int fromMs,
    required int toMs,
    required int maxPerType,
  });
}

/// The source used where no health store exists (this VM, desktop, web).
class UnavailableHealthSource implements HealthPlatformSource {
  const UnavailableHealthSource(this.reason);
  final String reason;

  @override
  Future<HealthSourceStatus> status() async =>
      HealthSourceStatus.unavailable(reason);

  @override
  Future<bool> requestPermissions(List<String> types) async => false;

  @override
  Future<List<RawHealthSample>> read({
    required List<String> types,
    required int fromMs,
    required int toMs,
    required int maxPerType,
  }) async => const [];
}

class HealthStoreAdapter implements HealthStore {
  HealthStoreAdapter({
    required this.source,
    this.config = const HealthFreshnessConfig(),
    int Function()? now,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final HealthPlatformSource source;
  final HealthFreshnessConfig config;
  final int Function() _now;

  Future<HealthSourceStatus> status() => source.status();

  Future<bool> requestPermissions([List<String>? types]) =>
      source.requestPermissions(types ?? healthContractTypes);

  /// Newest first per type. Empty (never invented) when the store is
  /// unavailable, permission is missing, or there is no data.
  @override
  Future<List<HealthObservation>> readObservations({
    List<String>? types,
    int sinceTs = 0,
  }) async {
    final st = await source.status();
    if (!st.available) return const [];
    final wanted = (types != null && types.isNotEmpty)
        ? types.where(healthContractTypes.contains).toList()
        : healthContractTypes;
    final now = _now();
    final from = sinceTs > 0 ? sinceTs : now - config.readWindowMs;
    final raw = await source.read(
      types: wanted,
      fromMs: from,
      toMs: now,
      maxPerType: config.maxPerType,
    );
    final rows = [
      for (final r in raw)
        if (r.observedAt >= from && wanted.contains(r.type))
          HealthObservation(
            type: r.type,
            value: r.value,
            unit: r.unit,
            ts: r.observedAt,
            source: r.store,
            deviceLabel: r.deviceModel ?? r.sourceName,
          ),
    ];
    rows.sort((a, b) => b.ts.compareTo(a.ts));
    return rows;
  }

  @override
  Future<HealthObservation?> latestObservation(String type) async {
    final rows = await readObservations(types: [type]);
    return rows.isEmpty ? null : rows.first;
  }
}

// --- Freshness and the digest-vs-trigger rule ---------------------------

/// Freshness label for a stored observation: 'simulated' for the mock,
/// otherwise 'fetched'. Never 'live': the stores are batch.
String freshnessLabel(HealthObservation o) =>
    o.source == 'simulated' ? 'simulated' : 'fetched';

enum ReadingUse {
  /// May be considered by a vitals guardrail (a fresh, fetched HR/SpO2).
  cascadeEligible,

  /// A digest item: shown with its age, can NEVER open a cancel window.
  digestOnly,
}

class ReadingAssessment {
  const ReadingAssessment({
    required this.observation,
    required this.ageMs,
    required this.freshness,
    required this.use,
    required this.reason,
  });
  final HealthObservation observation;

  /// now - observedAt (ms). Negative means the timestamp is in the future.
  final int ageMs;

  /// 'fetched' or 'simulated'.
  final String freshness;
  final ReadingUse use;
  final String reason;

  bool get canTriggerCascade => use == ReadingUse.cascadeEligible;
}

/// THE RULE (docs/ARCHITECTURE.md section 4, tasks.md Phase 3): a
/// reading older than the freshness bound is a digest item and can never
/// be a cascade trigger. Also digest-only: simulated readings, readings
/// timestamped in the future, and types that are not guardrail types
/// (steps, sleep). Even an eligible reading triggers nothing today: no
/// threshold rule exists yet, so no vitals value reaches the engine.
ReadingAssessment assessReading(
  HealthObservation o, {
  required int nowMs,
  HealthFreshnessConfig config = const HealthFreshnessConfig(),
}) {
  final age = nowMs - o.ts;
  final fresh = freshnessLabel(o);
  ReadingAssessment make(ReadingUse use, String reason) => ReadingAssessment(
    observation: o,
    ageMs: age,
    freshness: fresh,
    use: use,
    reason: reason,
  );
  if (age < -config.futureSkewToleranceMs) {
    return make(ReadingUse.digestOnly, 'timestamp_in_future');
  }
  if (fresh == 'simulated') {
    return make(ReadingUse.digestOnly, 'simulated_never_triggers');
  }
  if (age > config.freshnessBoundMs) {
    return make(ReadingUse.digestOnly, 'older_than_freshness_bound');
  }
  if (!config.guardrailTypes.contains(o.type)) {
    return make(ReadingUse.digestOnly, 'not_a_guardrail_type');
  }
  return make(ReadingUse.cascadeEligible, 'fresh_fetched_guardrail_reading');
}

/// Plain-language age: "just now", "12 min ago", "3 h 5 min ago".
String formatAge(int ageMs) {
  if (ageMs < -60000) return 'timestamp is in the future (not trusted)';
  final s = ageMs < 0 ? 0 : ageMs ~/ 1000;
  if (s < 60) return 'under a minute ago';
  final m = s ~/ 60;
  if (m < 60) return '$m min ago';
  final h = m ~/ 60;
  if (h < 48) return '$h h ${m % 60} min ago';
  return '${h ~/ 24} days ago';
}

/// Latest observation per contract type (input order irrelevant).
Map<String, HealthObservation> latestPerType(Iterable<HealthObservation> rows) {
  final out = <String, HealthObservation>{};
  for (final r in rows) {
    final cur = out[r.type];
    if (cur == null || r.ts > cur.ts) out[r.type] = r;
  }
  return out;
}
