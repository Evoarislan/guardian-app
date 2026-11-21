// TEST-ONLY platform source for the health-store adapter.
//
// Every sample it returns is a FAKE fixture, tagged deviceModel
// 'FAKE TEST FIXTURE'. It is never shipped (lives under test/), and no
// test may treat its output as a real or live reading: the adapter
// labels anything from a store 'fetched' with an age, and these tests
// assert exactly that.

import 'package:guardian_app/adapters/health_store_adapter.dart';

const String fakeFixtureLabel = 'FAKE TEST FIXTURE';

RawHealthSample fakeSample(
  String type,
  num value, {
  required int observedAt,
  String store = 'health_connect',
  String sourceName = 'fake.companion.app',
}) => RawHealthSample(
  type: type,
  value: value,
  unit: switch (type) {
    'heart_rate' => 'bpm',
    'spo2' => '%',
    'steps' => 'count',
    'sleep' => 'minutes',
    _ => '',
  },
  observedAt: observedAt,
  store: store,
  sourceName: sourceName,
  deviceModel: fakeFixtureLabel,
);

class FakeHealthSource implements HealthPlatformSource {
  FakeHealthSource({
    this.available = true,
    this.reason = 'fake source unavailable',
    this.store = 'health_connect',
    List<RawHealthSample>? samples,
  }) : samples = samples ?? [];

  final bool available;
  final String reason;
  final String store;
  final List<RawHealthSample> samples;
  int readCalls = 0;
  List<String>? lastPermissionRequest;

  @override
  Future<HealthSourceStatus> status() async => available
      ? HealthSourceStatus.available(store)
      : HealthSourceStatus.unavailable(reason);

  @override
  Future<bool> requestPermissions(List<String> types) async {
    lastPermissionRequest = types;
    return available;
  }

  @override
  Future<List<RawHealthSample>> read({
    required List<String> types,
    required int fromMs,
    required int toMs,
    required int maxPerType,
  }) async {
    readCalls += 1;
    return [
      for (final s in samples)
        if (types.contains(s.type) &&
            s.observedAt >= fromMs &&
            s.observedAt <= toMs)
          s,
    ];
  }
}
