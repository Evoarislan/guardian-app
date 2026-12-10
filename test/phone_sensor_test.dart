// Session 6 Part 1: PhoneSensorAdapter, motion detector, check-in hook,
// protections report, and the trigger -> cancel-window flow.
//
// EVERY accelerometer trace in this file is SYNTHETIC (hand-built shapes
// from lib/adapters/accel_sources.dart, source = 'synthetic'). None is a
// recording of a person or a phone. Passing here says nothing about how
// the detector behaves on a real phone.
//
// Thresholds are NOT tuned here: every test uses the default
// PhoneSensorConfig, which was fixed before these traces were written.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guardian_app/adapters/accel_sources.dart';
import 'package:guardian_app/adapters/checkin_scheduler.dart';
import 'package:guardian_app/adapters/motion_detector.dart';
import 'package:guardian_app/adapters/phone_sensor_adapter.dart';
import 'package:guardian_app/adapters/phone_sensor_config.dart';
import 'package:guardian_app/adapters/phone_sensors.dart';
import 'package:guardian_app/adapters/protections.dart';
import 'package:guardian_app/consent/consent.dart';
import 'package:guardian_app/engine/guardian_engine.dart';
import 'package:guardian_app/rehearsal/alarm_service.dart';
import 'package:guardian_app/rehearsal/interactive_rehearsal.dart';
import 'package:guardian_app/rehearsal/scaled_scheduler.dart';
import 'package:guardian_app/screens/phone_protection_screen.dart';
import 'package:material_ui/material_ui.dart';


class _ControllerAccelSource implements AccelSource {
  _ControllerAccelSource(this.controller);
  final StreamController<AccelSample> controller;
  @override
  Stream<AccelSample> get samples => controller.stream;
  @override
  bool get isLive => false;
  @override
  String get description => 'test stream';
}

/// TEST-ONLY source that flags itself live so the label DERIVATION
/// (live source -> 'phone_sensor'/'live') can be tested. It carries
/// synthetic samples; it is not a sensor and nothing is shown to a user.
class _TestOnlyFlaggedLiveSource implements AccelSource {
  final _c = StreamController<AccelSample>.broadcast(sync: true);
  @override
  bool get isLive => true;
  @override
  String get description => 'test-only';
  @override
  Stream<AccelSample> get samples => _c.stream;
  void push(List<AccelSample> s) => s.forEach(_c.add);
}

class _MockAlarm implements AlarmService {
  final List<String> calls = [];
  bool _on = false;
  @override
  bool get isSounding => _on;
  @override
  bool get canProduceSound => false;
  @override
  String? get lastError => null;
  @override
  String get description => 'mock alarm';
  @override
  Future<void> start() async {
    _on = true;
    calls.add('start');
  }

  @override
  Future<void> stop() async {
    _on = false;
    calls.add('stop');
  }

  @override
  Future<void> speak(String text) async => calls.add('speak');
}

List<MotionEvent> _run(List<AccelSample> trace, [PhoneSensorConfig? c]) {
  final d = MotionDetector(c ?? const PhoneSensorConfig());
  return [for (final s in trace) ...d.feed(s)];
}

void main() {
  group('config', () {
    test(
      'all values visible in one object; defaults are the documented ones',
      () {
        final j = const PhoneSensorConfig().toJson();
        expect(j['freeFallThresholdG'], 0.5);
        expect(j['impactThresholdG'], 2.5);
        expect(j['stillnessWindowMs'], 3000);
        expect(j['inactivityMs'], 20 * 60 * 1000);
        expect(j['checkInPromptGraceMs'], 30 * 60 * 1000);
        expect(j['missedCheckInEscalates'], isFalse);
        expect(j.length, 13);
      },
    );
  });

  group('synthetic traces are labelled', () {
    test('every sample of every trace says synthetic', () {
      final all = [
        syntheticFallTrace(),
        syntheticFallThenMovementTrace(),
        syntheticImpactWithoutFreeFallTrace(),
        syntheticSoftLandingTrace(),
        syntheticWalkingTrace(),
        syntheticFlatTrace(ms: 60000),
      ];
      for (final t in all) {
        expect(t, isNotEmpty);
        expect(t.every((s) => s.source == 'synthetic'), isTrue);
      }
    });

    test('the synthetic source refuses anything not labelled synthetic', () {
      final src = SyntheticAccelSource();
      expect(src.isLive, isFalse);
      expect(
        () => src.play([
          const AccelSample(x: 0, y: 1, z: 0, ts: 0, source: 'phone_sensor'),
        ]),
        throwsArgumentError,
      );
    });
  });

  group('hard-fall signature (SYNTHETIC traces)', () {
    test('free-fall + impact + stillness fires exactly one fall_pattern', () {
      final ev = _run(syntheticFallTrace());
      final falls = ev
          .where((e) => e.type == MotionEventType.fallPattern)
          .toList();
      expect(falls, hasLength(1));
      expect(falls.single.details['peakG'], 4.0);
      expect(falls.single.details['stillForMs'], greaterThanOrEqualTo(3000));
    });

    test('normal walking triggers nothing', () {
      expect(_run(syntheticWalkingTrace()), isEmpty);
    });

    test('free-fall + impact then the phone is moved: no fall', () {
      expect(_run(syntheticFallThenMovementTrace()), isEmpty);
    });

    test('hard impact with no free-fall (sat down hard): no fall', () {
      expect(_run(syntheticImpactWithoutFreeFallTrace()), isEmpty);
    });

    test('free-fall onto a soft landing (below impact threshold): no fall', () {
      expect(_run(syntheticSoftLandingTrace()), isEmpty);
    });

    test('a gap in the data breaks a pending candidate', () {
      final t = syntheticFallTrace();
      // Remove 2 s of samples right after the impact: stillness cannot be
      // claimed over missing data.
      final impactIdx = t.indexWhere((s) => s.y > 3.9);
      final cut = [...t.take(impactIdx + 5), ...t.skip(impactIdx + 5 + 100)];
      expect(_run(cut), isEmpty);
    });
  });

  group('inactivity / long-lie (SYNTHETIC flat traces)', () {
    const twenty = 20 * 60 * 1000;

    test('flat for just under 20 min: nothing', () {
      expect(_run(syntheticFlatTrace(ms: twenty - 1000)), isEmpty);
    });

    test('flat for 20 min: one inactivity event, marked low confidence', () {
      final ev = _run(syntheticFlatTrace(ms: twenty));
      expect(ev, hasLength(1));
      expect(ev.single.type, MotionEventType.inactivity);
      expect(ev.single.details['confidence'], 'low');
    });

    test('fires once, not on every later sample', () {
      expect(_run(syntheticFlatTrace(ms: twenty + 600000)), hasLength(1));
    });

    test('movement resets the clock', () {
      final d = MotionDetector();
      final flat = syntheticFlatTrace(ms: twenty - 1000);
      for (final s in flat) {
        expect(d.feed(s), isEmpty);
      }
      // One burst of movement, then another 19 min of flat: still nothing.
      final t0 = flat.last.ts + 1000;
      d.feed(AccelSample(x: 0, y: 1.6, z: 0, ts: t0, source: 'synthetic'));
      final more = syntheticFlatTrace(startTs: t0 + 1000, ms: twenty - 2000);
      for (final s in more) {
        expect(d.feed(s), isEmpty);
      }
    });

    test('a long gap (sensor not watching) does not count as stillness', () {
      final d = MotionDetector();
      d.feed(const AccelSample(x: 0, y: 1, z: 0, ts: 0, source: 'synthetic'));
      // 25 minutes later: nothing was observed in between.
      final ev = d.feed(
        const AccelSample(
          x: 0,
          y: 1,
          z: 0,
          ts: 25 * 60 * 1000,
          source: 'synthetic',
        ),
      );
      expect(ev, isEmpty);
    });
  });

  group('Phone protection app lifecycle', () {
    testWidgets('pausing the app stops sensor subscription and resume restarts it', (tester) async {
      final controller = StreamController<AccelSample>.broadcast();
      final adapter = PhoneSensorAdapter(source: _ControllerAccelSource(controller));
      await tester.pumpWidget(MaterialApp(home: PhoneProtectionScreen(adapter: adapter, os: PhoneOs.android)));
      adapter.checkIn.expectDaily(9 * 60);
      expect(adapter.running, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(adapter.running, isFalse);
      expect(find.textContaining('APP NOT WATCHING'), findsOneWidget);
      expect(find.byKey(const Key('checkin-lifecycle-warning')), findsOneWidget);
      expect(adapter.checkIn.state, CheckInState.idle);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(adapter.running, isTrue);
      expect(adapter.checkIn.state, CheckInState.idle);
      await tester.pumpWidget(const SizedBox.shrink());
      adapter.stop();
      await controller.close();
    });
  });

  group('PhoneSensorAdapter stream lifecycle', () {
    test('restart clears prior-session sample evidence until fresh data arrives', () async {
      final controller = StreamController<AccelSample>.broadcast();
      final adapter = PhoneSensorAdapter(
        source: _ControllerAccelSource(controller),
      );
      adapter.start();
      controller.add(const AccelSample(
        x: 0, y: 1, z: 0, ts: 123, source: 'synthetic',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(adapter.samplesReceived, 1);
      expect(adapter.lastSampleTs, 123);

      adapter.stop();
      adapter.start();
      expect(adapter.running, isTrue);
      expect(adapter.samplesReceived, 0);
      expect(adapter.lastSampleTs, isNull);

      controller.add(const AccelSample(
        x: 0, y: 1, z: 0, ts: 456, source: 'synthetic',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(adapter.samplesReceived, 1);
      expect(adapter.lastSampleTs, 456);
      adapter.stop();
      await controller.close();
    });

    test('completed sensor stream clears running state and can restart', () async {
      final controller = StreamController<AccelSample>();
      final source = _ControllerAccelSource(controller);
      final adapter = PhoneSensorAdapter(source: source);
      adapter.start();
      expect(adapter.running, isTrue);
      controller.add(const AccelSample(
        x: 0, y: 1, z: 0, ts: 1, source: 'synthetic',
      ));
      await controller.close();
      await Future<void>.delayed(Duration.zero);
      expect(adapter.running, isFalse);
      expect(adapter.sourceEnded, isTrue);
      adapter.start();
      expect(adapter.running, isTrue);
      expect(adapter.sourceEnded, isFalse);
      adapter.stop();
    });

    test('stream errors are surfaced without falsely clearing live state', () async {
      final controller = StreamController<AccelSample>();
      final adapter = PhoneSensorAdapter(
        source: _ControllerAccelSource(controller),
      )..start();
      controller.addError(StateError('sensor unavailable'));
      await Future<void>.delayed(Duration.zero);
      expect(adapter.lastError, isA<StateError>());
      expect(adapter.running, isTrue);
      await controller.close();
      await Future<void>.delayed(Duration.zero);
      expect(adapter.running, isFalse);
      expect(adapter.sourceEnded, isTrue);
      adapter.stop();
    });
  });

  group('PhoneSensorAdapter', () {
    test('synthetic fall trace -> trigger labelled synthetic/simulated', () {
      final src = SyntheticAccelSource();
      final a = PhoneSensorAdapter(source: src, scheduler: FakeScheduler(0))
        ..start();
      final got = <PhoneTrigger>[];
      final contractFalls = <Map<String, dynamic>>[];
      var accelCount = 0;
      a.onTrigger(got.add);
      a.onFallPattern(contractFalls.add);
      a.onAccelerometer((_) => accelCount++);
      src.play(syntheticFallTrace());
      expect(got, hasLength(1));
      final t = got.single;
      expect(t.type, 'fall_pattern');
      expect(t.source, 'synthetic');
      expect(t.freshness, 'simulated');
      expect(t.isSimulated, isTrue);
      expect(t.tier, TriggerTier.cascade);
      expect(t.feedsEngine, isTrue);
      // The contract callback gets the contract shape, still labelled.
      expect(contractFalls.single['type'], 'fall_pattern');
      expect(contractFalls.single['source'], 'synthetic');
      expect(contractFalls.single['freshness'], 'simulated');
      expect(accelCount, a.samplesReceived);
      expect(a.samplesReceived, greaterThan(100));
      a.stop();
      src.play(syntheticFallTrace());
      expect(got, hasLength(1)); // stopped: nothing more
    });

    test(
      'label is DERIVED from the source: live flag -> phone_sensor/live',
      () {
        final src = _TestOnlyFlaggedLiveSource();
        final a = PhoneSensorAdapter(source: src, scheduler: FakeScheduler(0))
          ..start();
        final got = <PhoneTrigger>[];
        a.onTrigger(got.add);
        src.push(syntheticFallTrace());
        expect(got.single.source, 'phone_sensor');
        expect(got.single.freshness, 'live');
        a.stop();
      },
    );

    test('normal walking through the adapter emits no trigger', () {
      final src = SyntheticAccelSource();
      final a = PhoneSensorAdapter(source: src, scheduler: FakeScheduler(0))
        ..start();
      src.play(syntheticWalkingTrace());
      expect(a.triggers, isEmpty);
      a.stop();
    });

    test('contract: the mock and the adapter are both PhoneSensors', () {
      expect(MockPhoneSensorsAdapter(), isA<PhoneSensors>());
      final a = PhoneSensorAdapter(source: SyntheticAccelSource());
      expect(a, isA<PhoneSensors>());
    });

    test('default source on a non-phone platform is synthetic, not live', () {
      // flutter_test reports Android by default, so set the host platform.
      for (final p in [TargetPlatform.linux, TargetPlatform.macOS]) {
        debugDefaultTargetPlatformOverride = p;
        try {
          expect(defaultAccelSource().isLive, isFalse);
          expect(defaultAccelSource(), isA<SyntheticAccelSource>());
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      }
    });

    test('default source on Android/iOS is the real sensors_plus source', () {
      for (final p in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = p;
        try {
          final s = defaultAccelSource();
          expect(s, isA<SensorsPlusAccelSource>());
          expect(s.isLive, isTrue);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      }
    });
  });

  group('missed check-in hook (FakeScheduler time)', () {
    test(
      'lapse -> soft prompt -> grace -> missed, default tier is digest',
      () async {
        final fake = FakeScheduler(0);
        final a = PhoneSensorAdapter(
          source: SyntheticAccelSource(),
          scheduler: fake,
        );
        a.checkIn.expectBy(10000);
        expect(a.checkIn.state, CheckInState.waiting);
        await fake.advance(9999);
        expect(a.checkIn.state, CheckInState.waiting);
        await fake.advance(1);
        expect(a.checkIn.state, CheckInState.softPrompt);
        expect(a.softPromptShown, isTrue);
        expect(a.triggers, isEmpty);
        await fake.advance(a.config.checkInPromptGraceMs);
        expect(a.checkIn.state, CheckInState.missed);
        final t = a.triggers.single;
        expect(t.type, 'missed_checkin');
        expect(t.tier, TriggerTier.digest);
        expect(t.feedsEngine, isFalse);
        // A fake clock is never labelled live.
        expect(t.freshness, 'simulated');
      },
    );

    test('wearer policy missedCheckInEscalates -> cascade tier', () async {
      final fake = FakeScheduler(0);
      final a = PhoneSensorAdapter(
        source: SyntheticAccelSource(),
        scheduler: fake,
        config: const PhoneSensorConfig(missedCheckInEscalates: true),
      );
      a.checkIn.expectBy(1000);
      await fake.advance(1000 + a.config.checkInPromptGraceMs);
      expect(a.triggers.single.tier, TriggerTier.cascade);
      expect(a.triggers.single.feedsEngine, isTrue);
    });

    test('checking in before the due time cancels it', () async {
      final fake = FakeScheduler(0);
      final a = PhoneSensorAdapter(
        source: SyntheticAccelSource(),
        scheduler: fake,
      );
      a.checkIn.expectBy(10000);
      expect(a.checkIn.checkIn(), isTrue);
      await fake.advance(10000 + a.config.checkInPromptGraceMs + 1);
      expect(a.triggers, isEmpty);
      expect(a.checkIn.state, CheckInState.idle);
    });

    test('checking in during the soft prompt cancels it', () async {
      final fake = FakeScheduler(0);
      final a = PhoneSensorAdapter(
        source: SyntheticAccelSource(),
        scheduler: fake,
      );
      a.checkIn.expectBy(1000);
      await fake.advance(1000);
      expect(a.checkIn.state, CheckInState.softPrompt);
      expect(a.checkIn.checkIn(), isTrue);
      await fake.advance(a.config.checkInPromptGraceMs + 1);
      expect(a.triggers, isEmpty);
    });

    test('daily schedule re-arms after a check-in', () async {
      final fake = FakeScheduler(
        DateTime(2026, 11, 21, 8, 0).millisecondsSinceEpoch,
      );
      final a = PhoneSensorAdapter(
        source: SyntheticAccelSource(),
        scheduler: fake,
      );
      a.checkIn.expectDaily(9 * 60);
      expect(
        a.checkIn.dueAt,
        DateTime(2026, 11, 21, 9, 0).millisecondsSinceEpoch,
      );
      await fake.advance(60 * 60 * 1000);
      expect(a.checkIn.state, CheckInState.softPrompt);
      a.checkIn.checkIn();
      expect(a.checkIn.state, CheckInState.waiting);
      expect(
        a.checkIn.dueAt,
        DateTime(2026, 11, 22, 9, 0).millisecondsSinceEpoch,
      );
    });
  });

  group('protections active on this phone', () {
    Protection p(List<Protection> l, String id) =>
        l.firstWhere((x) => x.id == id);

    test('no real sensor: fall + long-lie are NOT active, says so', () {
      final l = buildProtections(
        os: PhoneOs.other,
        sensorIsReal: false,
        samplesReceived: 0,
        checkInArmed: false,
      );
      expect(p(l, 'fall_detection').level, ProtectionLevel.inactive);
      expect(p(l, 'long_lie').level, ProtectionLevel.inactive);
      expect(p(l, 'check_in').level, ProtectionLevel.inactive);
      expect(p(l, 'fall_detection').summary, contains('NOT ACTIVE'));
    });

    test('synthetic samples never make a protection active', () {
      final l = buildProtections(
        os: PhoneOs.android,
        sensorIsReal: false,
        samplesReceived: 5000,
        checkInArmed: false,
      );
      expect(p(l, 'fall_detection').level, ProtectionLevel.inactive);
    });

    test('real sensor but no samples yet: not active yet', () {
      final l = buildProtections(
        os: PhoneOs.android,
        sensorIsReal: true,
        samplesReceived: 0,
        checkInArmed: false,
      );
      expect(p(l, 'fall_detection').level, ProtectionLevel.inactive);
      expect(p(l, 'fall_detection').summary, contains('Waiting'));
    });

    test('Android with samples: limited, service does not classify falls', () {
      final l = buildProtections(
        os: PhoneOs.android,
        sensorIsReal: true,
        samplesReceived: 10,
        checkInArmed: true,
      );
      final f = p(l, 'fall_detection');
      expect(f.level, ProtectionLevel.limited);
      expect(f.limits, contains('foreground service'));
      expect(f.limits, contains('does NOT classify falls'));
      expect(f.limits, contains('on the person'));
      expect(p(l, 'check_in').level, ProtectionLevel.limited);
      expect(p(l, 'long_lie').limits, contains('lower-confidence'));
      // Nothing reaches fully active in this build.
      expect(l.any((x) => x.level == ProtectionLevel.active), isFalse);
    });

    test('iOS with samples: limited, background limit stated', () {
      final l = buildProtections(
        os: PhoneOs.ios,
        sensorIsReal: true,
        samplesReceived: 10,
        checkInArmed: false,
      );
      final f = p(l, 'fall_detection');
      expect(f.level, ProtectionLevel.limited);
      expect(f.limits, contains('suspends apps in the background'));
      expect(f.limits, contains('no background'));
      expect(f.limits.toLowerCase(), contains('foreground'));
    });
  });

  group('trigger -> cancel window (same flow as the simulator)', () {
    late FakeScheduler fake;
    late ScaledScheduler scaled;
    late _MockAlarm alarm;
    late InteractiveRehearsal ctl;
    late SyntheticAccelSource src;
    late PhoneSensorAdapter adapter;

    setUp(() {
      fake = FakeScheduler(0);
      scaled = ScaledScheduler(inner: fake, scale: 1, startAt: 0);
      alarm = _MockAlarm();
      ctl = InteractiveRehearsal(
        scheduler: scaled,
        alarm: alarm,
        consent: ConsentStore()
          ..grant(ConsentRole.kin, ConsentDataClass.alerts),
      );
      src = SyntheticAccelSource();
      adapter = PhoneSensorAdapter(source: src, scheduler: FakeScheduler(0))
        ..start();
      adapter.onTrigger((t) {
        if (t.feedsEngine) ctl.startFromPhoneTrigger(t);
      });
    });

    tearDown(() {
      adapter.stop();
      ctl.dispose();
    });

    test(
      'detector fires -> cancel window, alarm + voice, labelled log',
      () async {
        expect(ctl.engine.state, States.idle);
        src.play(syntheticFallTrace());
        expect(ctl.engine.state, States.cancelWindow);
        expect(alarm.isSounding, isTrue);
        expect(alarm.calls, ['start', 'speak']);
        final e = ctl.log.entries.firstWhere(
          (e) => e.type == 'trigger_received',
        );
        expect(e.data['triggerType'], 'fall_pattern');
        final sig = (e.data['details'] as Map)['signal'] as Map;
        expect(sig['source'], 'synthetic');
        expect(sig['freshness'], 'simulated');
        // Canonical window unchanged.
        expect(ctl.engine.cancelWindowMs, 60000);
        expect(ctl.engine.cascadeAckTimeoutMs, 120000);
      },
    );

    test("wearer cancel wins: alarm stops, log verifies", () async {
      src.play(syntheticFallTrace());
      await fake.advance(20000);
      expect(ctl.imOk(), isTrue);
      expect(alarm.isSounding, isFalse);
      await fake.advance(600000);
      expect(ctl.engine.state, States.idle);
      expect(ctl.log.verify().ok, isTrue);
      expect(ctl.log.entries.map((e) => e.type), contains('wearer_cancelled'));
    });

    test(
      'untouched: one ordered pass, dispatch step DISABLED, log verifies',
      () async {
        src.play(syntheticFallTrace());
        await fake.advance(61000);
        expect(ctl.engine.state, States.cascade);
        await fake.advance(3 * 120000 + 1000);
        ctl.refresh();
        expect(ctl.finished, isTrue);
        expect(ctl.outcome, RehearsalOutcome.dispatchStepDisabled);
        expect(ctl.log.verify().ok, isTrue);
      },
    );

    test('a digest-tier trigger never reaches the engine', () async {
      final digest = PhoneTrigger(
        type: 'missed_checkin',
        observedAt: 0,
        source: 'check_in_scheduler',
        freshness: 'simulated',
        tier: TriggerTier.digest,
        details: const {},
      );
      expect(ctl.startFromPhoneTrigger(digest), isFalse);
      expect(ctl.engine.state, States.idle);
      expect(ctl.log.entries, isEmpty);
    });

    test('inactivity trigger opens the same window', () async {
      src.play(syntheticFlatTrace(ms: 20 * 60 * 1000));
      expect(ctl.engine.state, States.cancelWindow);
      final e = ctl.log.entries.firstWhere((e) => e.type == 'trigger_received');
      expect(e.data['triggerType'], 'inactivity');
    });
  });

  group('Phone protection screen', () {
    testWidgets('on this host: says NOT ACTIVE, shows SIMULATION label, '
        'settings visible, not-done note', (tester) async {
      tester.view.physicalSize = const Size(900, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final adapter = PhoneSensorAdapter(source: SyntheticAccelSource());
      addTearDown(adapter.stop);
      await tester.pumpWidget(
        MaterialApp(
          home: PhoneProtectionScreen(adapter: adapter, os: PhoneOs.other),
        ),
      );
      expect(find.textContaining('SYNTHETIC source'), findsOneWidget);
      expect(find.textContaining('NOT ACTIVE'), findsWidgets);
      expect(find.byKey(const Key('simulation-controls')), findsOneWidget);
      expect(
        find.textContaining('SIMULATION (not a real sensor)'),
        findsOneWidget,
      );
      expect(find.textContaining('impactThresholdG: 2.5'), findsOneWidget);
      expect(find.byKey(const Key('not-done-note')), findsOneWidget);
      // Dispose the periodic refresh timer cleanly.
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('synthetic fall control opens the cancel window screen with '
        'the trigger labelled synthetic', (tester) async {
      tester.view.physicalSize = const Size(900, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final adapter = PhoneSensorAdapter(source: SyntheticAccelSource());
      addTearDown(adapter.stop);
      await tester.pumpWidget(
        MaterialApp(
          home: PhoneProtectionScreen(adapter: adapter, os: PhoneOs.other),
        ),
      );
      await tester.tap(find.byKey(const Key('simulate-fall-trace')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('interactive-title')), findsOneWidget);
      expect(
        find.textContaining('SYNTHETIC accelerometer trace'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('rehearsal-im-ok')), findsOneWidget);
      // Label audit: no unlabelled row; the episode is labelled simulated
      // as a whole (everything after the trigger is simulated) and the
      // banner names the trigger's own source.
      expect(find.textContaining('UNLABELLED'), findsNothing);
      expect(find.textContaining('freshness: simulated'), findsWidgets);
      expect(find.textContaining('(source=synthetic, freshness=simulated)'),
          findsWidgets);
      // Cancel and dispose everything.
      await tester.tap(find.byKey(const Key('rehearsal-im-ok')));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
