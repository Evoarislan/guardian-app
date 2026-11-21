// The platform layer over the Flutter `health` package (Health Connect
// on Android, HealthKit on iOS).
//
// NOT VERIFIED ON A DEVICE: the VM has no Health Connect or HealthKit
// runtime, so [HealthPackageSource] has never read a real record. Only
// the pure mapping helpers below are tested (with HealthDataPoint objects
// constructed in the test, not read from a store).

import 'package:flutter/foundation.dart';
import 'package:health/health.dart';

import 'health_store_adapter.dart';

/// Contract type -> health package type, per OS. Sleep differs: Android
/// has whole sessions; iOS has per-stage samples (we read ASLEEP).
HealthDataType? healthTypeFor(String contractType, {required bool android}) {
  switch (contractType) {
    case 'heart_rate':
      return HealthDataType.HEART_RATE;
    case 'spo2':
      return HealthDataType.BLOOD_OXYGEN;
    case 'steps':
      return HealthDataType.STEPS;
    case 'sleep':
      return android
          ? HealthDataType.SLEEP_SESSION
          : HealthDataType.SLEEP_ASLEEP;
  }
  return null;
}

String unitFor(String contractType) => switch (contractType) {
  'heart_rate' => 'bpm',
  'spo2' => '%',
  'steps' => 'count',
  'sleep' => 'minutes',
  _ => '',
};

/// Pure mapping of one plugin data point to a [RawHealthSample]; null if
/// the point has no numeric value. SpO2 reported as a fraction (<= 1) is
/// converted to percent: a real SpO2 below 1% is not plausible, so a
/// fraction is the only sensible reading of such a value.
RawHealthSample? rawFromPoint(HealthDataPoint p, String contractType) {
  final v = p.value;
  if (v is! NumericHealthValue) return null;
  num value = v.numericValue;
  if (contractType == 'spo2' && value <= 1.0) value = value * 100;
  return RawHealthSample(
    type: contractType,
    value: value,
    unit: unitFor(contractType),
    observedAt: p.dateTo.millisecondsSinceEpoch,
    store: p.sourcePlatform == HealthPlatformType.appleHealth
        ? 'healthkit'
        : 'health_connect',
    sourceName: p.sourceName,
    deviceModel: p.deviceModel,
  );
}

/// Pure: one aggregated steps sample from the platform's own total (it
/// de-duplicates overlapping sources) plus the raw step records, which
/// supply WHEN (latest record end) and WHO (distinct source names). Null
/// when there are no records: a total with nothing behind it is not
/// reported.
RawHealthSample? stepsSample({
  required int total,
  required List<HealthDataPoint> records,
}) {
  if (records.isEmpty) return null;
  final latest = records.reduce((a, b) => a.dateTo.isAfter(b.dateTo) ? a : b);
  final names = {for (final r in records) r.sourceName}.toList()..sort();
  return RawHealthSample(
    type: 'steps',
    value: total,
    unit: 'count',
    observedAt: latest.dateTo.millisecondsSinceEpoch,
    store: latest.sourcePlatform == HealthPlatformType.appleHealth
        ? 'healthkit'
        : 'health_connect',
    sourceName: names.join(', '),
    deviceModel: null,
  );
}

class HealthPackageSource implements HealthPlatformSource {
  HealthPackageSource([this._health]);

  Health? _health;
  bool _configured = false;

  bool get _android => defaultTargetPlatform == TargetPlatform.android;
  bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  Future<Health> _h() async {
    final h = _health ??= Health();
    if (!_configured) {
      await h.configure();
      _configured = true;
    }
    return h;
  }

  List<HealthDataType> _types(List<String> contract) => [
    for (final t in contract)
      if (healthTypeFor(t, android: _android) != null)
        healthTypeFor(t, android: _android)!,
  ];

  @override
  Future<HealthSourceStatus> status() async {
    if (kIsWeb || !(_android || _ios)) {
      return const HealthSourceStatus.unavailable(
        'This is not an Android or iOS phone: there is no Health Connect '
        'or HealthKit here.',
      );
    }
    try {
      if (_android) {
        final h = await _h();
        final s = await h.getHealthConnectSdkStatus();
        if (s != HealthConnectSdkStatus.sdkAvailable) {
          return HealthSourceStatus.unavailable(
            s == HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired
                ? 'Health Connect needs to be installed or updated on this '
                      'phone.'
                : 'Health Connect is not available on this phone.',
          );
        }
        return const HealthSourceStatus.available('health_connect');
      }
      return const HealthSourceStatus.available('healthkit');
    } catch (e) {
      return HealthSourceStatus.unavailable(
        'The health store could not be reached: $e',
      );
    }
  }

  @override
  Future<bool> requestPermissions(List<String> types) async {
    try {
      final h = await _h();
      final list = _types(types);
      return await h.requestAuthorization(
        list,
        permissions: [for (final _ in list) HealthDataAccess.READ],
      );
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<RawHealthSample>> read({
    required List<String> types,
    required int fromMs,
    required int toMs,
    required int maxPerType,
  }) async {
    final h = await _h();
    final start = DateTime.fromMillisecondsSinceEpoch(fromMs);
    final end = DateTime.fromMillisecondsSinceEpoch(toMs);
    final out = <RawHealthSample>[];
    for (final c in types) {
      final t = healthTypeFor(c, android: _android);
      if (t == null) continue;
      final points = await h.getHealthDataFromTypes(
        types: [t],
        startTime: start,
        endTime: end,
        limit: c == 'steps' ? null : maxPerType,
      );
      if (c == 'steps') {
        final midnight = DateTime(end.year, end.month, end.day);
        final total = await h.getTotalStepsInInterval(midnight, end);
        final s = stepsSample(
          total: total,
          records: [
            for (final p in points)
              if (!p.dateTo.isBefore(midnight)) p,
          ],
        );
        if (s != null) out.add(s);
        continue;
      }
      for (final p in points) {
        final r = rawFromPoint(p, c);
        if (r != null) out.add(r);
      }
    }
    return out;
  }
}

/// Real store on Android/iOS; a labelled "unavailable" source elsewhere.
HealthPlatformSource defaultHealthSource() {
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)) {
    return HealthPackageSource();
  }
  return const UnavailableHealthSource(
    'This is not an Android or iOS phone: there is no Health Connect or '
    'HealthKit here.',
  );
}
