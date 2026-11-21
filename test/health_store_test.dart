// Session 6 Part 2: HealthStoreAdapter, freshness rule, plugin mapping,
// and the vitals view.
//
// NOTHING here read a real Health Connect or HealthKit store. Samples
// come from FakeHealthSource (test/support, every sample tagged
// 'FAKE TEST FIXTURE') or are HealthDataPoint objects constructed in the
// test. The adapter labels store data 'fetched' with an age, and these
// tests assert it is never called 'live'.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guardian_app/adapters/health_package_source.dart';
import 'package:guardian_app/adapters/health_store.dart';
import 'package:guardian_app/adapters/health_store_adapter.dart';
import 'package:guardian_app/screens/vitals_screen.dart';
import 'package:health/health.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_health_source.dart';

const int _min = 60 * 1000;
const int _now = 1000000000000; // fixed "now" for deterministic ages

HealthStoreAdapter _adapter(FakeHealthSource s) =>
    HealthStoreAdapter(source: s, now: () => _now);

HealthObservation _obs(
  String type,
  int ageMs, {
  String source = 'health_connect',
  num value = 70,
}) => HealthObservation(
  type: type,
  value: value,
  unit: 'u',
  ts: _now - ageMs,
  source: source,
  deviceLabel: fakeFixtureLabel,
);

HealthDataPoint _point(
  HealthDataType type,
  num v, {
  required DateTime to,
  DateTime? from,
  HealthPlatformType platform = HealthPlatformType.googleHealthConnect,
  String name = 'fake.app',
}) => HealthDataPoint(
  uuid: 'u-$v',
  value: NumericHealthValue(numericValue: v),
  type: type,
  unit: HealthDataUnit.NO_UNIT,
  dateFrom: from ?? to,
  dateTo: to,
  sourcePlatform: platform,
  sourceDeviceId: 'dev',
  sourceId: 'src',
  sourceName: name,
  deviceModel: 'FAKE TEST FIXTURE',
);

void main() {
  group('adapter behind the contract', () {
    test('implements the HealthStore contract, like the mock', () {
      expect(MockHealthStoreAdapter(), isA<HealthStore>());
      expect(_adapter(FakeHealthSource()), isA<HealthStore>());
    });

    test(
      'unavailable source: empty list, reason given, never invents data',
      () async {
        final src = FakeHealthSource(available: false, reason: 'no store here');
        final a = _adapter(src);
        expect((await a.status()).available, isFalse);
        expect((await a.status()).reason, 'no store here');
        expect(await a.readObservations(), isEmpty);
        expect(await a.latestObservation('heart_rate'), isNull);
        expect(src.readCalls, 0);
      },
    );

    test('UnavailableHealthSource returns nothing and says why', () async {
      final a = HealthStoreAdapter(
        source: const UnavailableHealthSource('VM: no health store'),
      );
      expect(await a.readObservations(), isEmpty);
      expect((await a.status()).reason, contains('VM'));
    });

    test(
      'keeps source + observedAt; newest first; contract types only',
      () async {
        final src = FakeHealthSource(
          samples: [
            fakeSample('heart_rate', 70, observedAt: _now - 50 * _min),
            fakeSample('heart_rate', 75, observedAt: _now - 5 * _min),
            fakeSample(
              'spo2',
              97,
              observedAt: _now - 8 * _min,
              store: 'healthkit',
            ),
            fakeSample('steps', 4200, observedAt: _now - 20 * _min),
            fakeSample('sleep', 410, observedAt: _now - 300 * _min),
            fakeSample('weight', 70, observedAt: _now - _min),
          ],
        );
        final rows = await _adapter(src).readObservations();
        expect(rows.map((r) => r.type).toSet(), {
          'heart_rate',
          'spo2',
          'steps',
          'sleep',
        });
        expect(
          rows.map((r) => r.ts).toList(),
          (rows.map((r) => r.ts).toList()..sort()).reversed.toList(),
        );
        final hr = rows.first;
        expect(hr.type, 'heart_rate');
        expect(hr.ts, _now - 5 * _min); // observedAt, not fetch time
        expect(hr.source, 'health_connect');
        expect(hr.deviceLabel, fakeFixtureLabel);
        expect(rows.firstWhere((r) => r.type == 'spo2').source, 'healthkit');
      },
    );

    test('latestObservation returns the newest of that type', () async {
      final src = FakeHealthSource(
        samples: [
          fakeSample('heart_rate', 70, observedAt: _now - 50 * _min),
          fakeSample('heart_rate', 75, observedAt: _now - 5 * _min),
        ],
      );
      final o = await _adapter(src).latestObservation('heart_rate');
      expect(o!.value, 75);
    });

    test('sinceTs filters; a window past the data returns empty', () async {
      final src = FakeHealthSource(
        samples: [fakeSample('heart_rate', 70, observedAt: _now - 50 * _min)],
      );
      final a = _adapter(src);
      expect(await a.readObservations(sinceTs: _now - 10 * _min), isEmpty);
      expect(await a.readObservations(sinceTs: _now - 60 * _min), hasLength(1));
    });

    test('requestPermissions asks for the contract set', () async {
      final src = FakeHealthSource();
      await _adapter(src).requestPermissions();
      expect(src.lastPermissionRequest, healthContractTypes);
    });

    test('contract set is exactly HR, SpO2, steps, sleep (no weight)', () {
      expect(healthContractTypes, ['heart_rate', 'spo2', 'steps', 'sleep']);
    });
  });

  group('freshness is fetched + age, never live', () {
    test('store sources are fetched; the mock is simulated', () {
      expect(freshnessLabel(_obs('heart_rate', 0)), 'fetched');
      expect(
        freshnessLabel(_obs('heart_rate', 0, source: 'healthkit')),
        'fetched',
      );
      expect(
        freshnessLabel(_obs('heart_rate', 0, source: 'simulated')),
        'simulated',
      );
    });

    test('no assessment of any reading ever says live', () {
      for (final src in ['health_connect', 'healthkit', 'simulated']) {
        for (final age in [0, 5 * _min, 3 * 60 * _min]) {
          final a = assessReading(
            _obs('heart_rate', age, source: src),
            nowMs: _now,
          );
          expect(a.freshness, isNot('live'));
        }
      }
    });

    test('formatAge', () {
      expect(formatAge(10 * 1000), 'under a minute ago');
      expect(formatAge(12 * _min), '12 min ago');
      expect(formatAge(185 * _min), '3 h 5 min ago');
      expect(formatAge(72 * 60 * _min), '3 days ago');
      expect(formatAge(-10 * _min), contains('future'));
    });

    test('latestPerType picks the newest per type regardless of order', () {
      final m = latestPerType([
        _obs('heart_rate', 40 * _min, value: 1),
        _obs('heart_rate', 5 * _min, value: 2),
        _obs('heart_rate', 20 * _min, value: 3),
        _obs('spo2', 9 * _min, value: 4),
      ]);
      expect(m['heart_rate']!.value, 2);
      expect(m['spo2']!.value, 4);
    });
  });

  group(
    'THE RULE: stale readings are digest items, never cascade triggers',
    () {
      test('fresh HR within the bound is cascade-eligible (nothing more)', () {
        final a = assessReading(_obs('heart_rate', 5 * _min), nowMs: _now);
        expect(a.use, ReadingUse.cascadeEligible);
        expect(a.canTriggerCascade, isTrue);
      });

      test(
        'exactly at the 30-minute bound is still within; one ms over is not',
        () {
          expect(
            assessReading(
              _obs('spo2', 30 * _min),
              nowMs: _now,
            ).canTriggerCascade,
            isTrue,
          );
          final over = assessReading(_obs('spo2', 30 * _min + 1), nowMs: _now);
          expect(over.canTriggerCascade, isFalse);
          expect(over.use, ReadingUse.digestOnly);
          expect(over.reason, 'older_than_freshness_bound');
        },
      );

      test('every guardrail type older than the bound is digest-only', () {
        for (final type in ['heart_rate', 'spo2']) {
          for (final age in [31 * _min, 3 * 60 * _min, 47 * 60 * _min]) {
            final a = assessReading(_obs(type, age), nowMs: _now);
            expect(a.canTriggerCascade, isFalse, reason: '$type $age');
          }
        }
      });

      test(
        'the bound is configurable in the same style as the sensor config',
        () {
          const c = HealthFreshnessConfig(freshnessBoundMs: 10 * _min);
          expect(
            assessReading(
              _obs('heart_rate', 11 * _min),
              nowMs: _now,
              config: c,
            ).canTriggerCascade,
            isFalse,
          );
          expect(
            assessReading(
              _obs('heart_rate', 9 * _min),
              nowMs: _now,
              config: c,
            ).canTriggerCascade,
            isTrue,
          );
          expect(const HealthFreshnessConfig().freshnessBoundMs, 30 * _min);
          expect(const HealthFreshnessConfig().toJson().length, 5);
        },
      );

      test('steps and sleep are context, never triggers, even when fresh', () {
        for (final t in ['steps', 'sleep']) {
          final a = assessReading(_obs(t, _min), nowMs: _now);
          expect(a.canTriggerCascade, isFalse);
          expect(a.reason, 'not_a_guardrail_type');
        }
      });

      test('simulated readings never trigger, however fresh', () {
        final a = assessReading(
          _obs('heart_rate', _min, source: 'simulated'),
          nowMs: _now,
        );
        expect(a.canTriggerCascade, isFalse);
        expect(a.reason, 'simulated_never_triggers');
      });

      test('a timestamp in the future is not trusted', () {
        final a = assessReading(_obs('heart_rate', -10 * _min), nowMs: _now);
        expect(a.canTriggerCascade, isFalse);
        expect(a.reason, 'timestamp_in_future');
      });

      test('end to end: a stale adapter reading is digest-only', () async {
        final src = FakeHealthSource(
          samples: [
            fakeSample('heart_rate', 140, observedAt: _now - 2 * 60 * _min),
          ],
        );
        final o = await _adapter(src).latestObservation('heart_rate');
        expect(assessReading(o!, nowMs: _now).canTriggerCascade, isFalse);
      });
    },
  );

  group('plugin mapping (HealthDataPoints constructed in the test)', () {
    test('heart rate: value, observedAt = dateTo, store, device', () {
      final to = DateTime.fromMillisecondsSinceEpoch(_now - 3 * _min);
      final r = rawFromPoint(
        _point(HealthDataType.HEART_RATE, 66, to: to),
        'heart_rate',
      )!;
      expect(r.value, 66);
      expect(r.unit, 'bpm');
      expect(r.observedAt, to.millisecondsSinceEpoch);
      expect(r.store, 'health_connect');
      expect(r.sourceName, 'fake.app');
      expect(r.deviceModel, 'FAKE TEST FIXTURE');
    });

    test('iOS platform maps to healthkit', () {
      final r = rawFromPoint(
        _point(
          HealthDataType.HEART_RATE,
          66,
          to: DateTime.fromMillisecondsSinceEpoch(_now),
          platform: HealthPlatformType.appleHealth,
        ),
        'heart_rate',
      )!;
      expect(r.store, 'healthkit');
    });

    test('SpO2 fraction becomes percent; a percent stays a percent', () {
      final to = DateTime.fromMillisecondsSinceEpoch(_now);
      final frac = rawFromPoint(
        _point(HealthDataType.BLOOD_OXYGEN, 0.97, to: to),
        'spo2',
      )!;
      expect(frac.value, closeTo(97, 1e-9));
      final pct = rawFromPoint(
        _point(HealthDataType.BLOOD_OXYGEN, 96, to: to),
        'spo2',
      )!;
      expect(pct.value, 96);
      expect(pct.unit, '%');
    });

    test('a non-numeric value maps to null (skipped, not guessed)', () {
      final p = _point(
        HealthDataType.HEART_RATE,
        1,
        to: DateTime.fromMillisecondsSinceEpoch(_now),
      )..value = NutritionHealthValue();
      expect(rawFromPoint(p, 'heart_rate'), isNull);
    });

    test('steps: platform total + latest record time + distinct sources', () {
      final t1 = DateTime.fromMillisecondsSinceEpoch(_now - 60 * _min);
      final t2 = DateTime.fromMillisecondsSinceEpoch(_now - 10 * _min);
      final s = stepsSample(
        total: 4321,
        records: [
          _point(HealthDataType.STEPS, 100, to: t1, name: 'b.app'),
          _point(HealthDataType.STEPS, 200, to: t2, name: 'a.app'),
        ],
      )!;
      expect(s.value, 4321);
      expect(s.observedAt, t2.millisecondsSinceEpoch);
      expect(s.sourceName, 'a.app, b.app');
      expect(stepsSample(total: 5, records: const []), isNull);
    });

    test('type mapping per OS (sleep differs)', () {
      expect(
        healthTypeFor('heart_rate', android: true),
        HealthDataType.HEART_RATE,
      );
      expect(
        healthTypeFor('spo2', android: false),
        HealthDataType.BLOOD_OXYGEN,
      );
      expect(
        healthTypeFor('sleep', android: true),
        HealthDataType.SLEEP_SESSION,
      );
      expect(
        healthTypeFor('sleep', android: false),
        HealthDataType.SLEEP_ASLEEP,
      );
      expect(healthTypeFor('weight', android: true), isNull);
    });

    test(
      'default source on a non-phone platform is the unavailable source',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          final s = defaultHealthSource();
          expect(s, isA<UnavailableHealthSource>());
          expect((await s.status()).available, isFalse);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    test('HealthPackageSource.status on a non-phone platform never touches '
        'the plugin', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        final st = await HealthPackageSource().status();
        expect(st.available, isFalse);
        expect(st.reason, contains('not an Android or iOS phone'));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('vitals view', () {
    void tall(WidgetTester t) {
      t.view.physicalSize = const Size(900, 4000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
    }

    testWidgets('no real store: says so, shows NO values, no simulation', (
      tester,
    ) async {
      tall(tester);
      final a = HealthStoreAdapter(
        source: const UnavailableHealthSource('VM: no health store'),
        now: () => _now,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: VitalsScreen(adapter: a, now: () => _now),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vitals-unavailable')), findsOneWidget);
      expect(find.textContaining('NO HEALTH STORE AVAILABLE'), findsOneWidget);
      expect(find.textContaining('VM: no health store'), findsOneWidget);
      expect(
        find.textContaining('No simulated values are shown'),
        findsOneWidget,
      );
      for (final t in healthContractTypes) {
        expect(find.byKey(Key('vitals-row-$t')), findsNothing);
      }
      expect(find.textContaining(' bpm'), findsNothing);
      expect(find.textContaining('SIMULATED'), findsNothing);
      expect(find.byKey(const Key('vitals-not-verified')), findsOneWidget);
    });

    testWidgets('default screen on a non-phone platform shows no values', (
      tester,
    ) async {
      tall(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.pumpWidget(const MaterialApp(home: VitalsScreen()));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vitals-unavailable')), findsOneWidget);
      expect(find.textContaining(' bpm'), findsNothing);
    });

    testWidgets('fake source rows: source + age beside each value; stale is '
        'DIGEST ONLY; nothing says live', (tester) async {
      tall(tester);
      final src = FakeHealthSource(
        samples: [
          fakeSample('heart_rate', 72, observedAt: _now - 12 * _min),
          fakeSample('spo2', 95, observedAt: _now - 95 * _min),
          fakeSample('steps', 3000, observedAt: _now - 5 * _min),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: VitalsScreen(adapter: _adapter(src), now: () => _now),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vitals-banner')), findsOneWidget);

      // Heart rate: 12 min old, within the bound.
      expect(find.textContaining('Heart rate: 72 bpm'), findsOneWidget);
      expect(
        (tester.widget(
          find.byKey(const Key('vitals-age-heart_rate')),
        ) as Text).data,
        'fetched, 12 min ago (observed at '
        '${hhmm(_now - 12 * _min)})',
      );
      expect(
        (tester.widget(
          find.byKey(const Key('vitals-use-heart_rate')),
        ) as Text).data,
        isNot(contains('DIGEST ONLY')),
      );

      // SpO2: 95 min old -> digest only.
      final spo2Age = (tester.widget(
        find.byKey(const Key('vitals-age-spo2')),
      ) as Text).data!;
      expect(spo2Age, startsWith('fetched, 1 h 35 min ago'));
      final spo2Use = (tester.widget(
        find.byKey(const Key('vitals-use-spo2')),
      ) as Text).data!;
      expect(spo2Use, contains('DIGEST ONLY'));
      expect(spo2Use, contains('Cannot start an escalation'));

      // Steps: fresh but context only.
      expect(
        (tester.widget(find.byKey(const Key('vitals-use-steps'))) as Text).data,
        contains('DIGEST ONLY'),
      );

      // Missing type says so, with no invented value.
      expect(find.byKey(const Key('vitals-row-sleep')), findsOneWidget);
      expect(
        find.textContaining('Sleep (latest record): no reading'),
        findsOneWidget,
      );

      // No age line anywhere claims live.
      for (final t in ['heart_rate', 'spo2', 'steps']) {
        final d =
            (tester.widget(find.byKey(Key('vitals-age-$t'))) as Text).data!;
        expect(d.toLowerCase(), isNot(contains('live')));
        expect(d, startsWith('fetched'));
      }
      expect(find.byKey(const Key('vitals-allow')), findsOneWidget);
    });
  });
}
