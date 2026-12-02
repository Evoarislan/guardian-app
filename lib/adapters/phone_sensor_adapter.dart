// PhoneSensorAdapter: the real-time layer behind the phone-sensors
// contract (adapters/phone-sensors.js, lib/adapters/phone_sensors.dart).
//
//   AccelSource --> MotionDetector --> PhoneTrigger --> (consumer) engine
//   CheckInScheduler ---------------> PhoneTrigger ---^
//
// The adapter never talks to the escalation engine itself. It emits
// [PhoneTrigger]s; the consumer calls engine.trigger(trigger.type, ...)
// exactly as it does for the trace simulator. Detection and escalation
// only: no diagnosis, not a medical device.
//
// LABELS: a trigger's source/freshness are DERIVED from the source that
// produced it, never asserted by the caller. A real sensor yields
// source 'phone_sensor', freshness 'live'. The synthetic source yields
// source 'synthetic', freshness 'simulated'.
//
// Raw accelerometer samples are not stored by the adapter.

import 'dart:async';

import '../engine/scheduler.dart';
import 'accel_sources.dart';
import 'checkin_scheduler.dart';
import 'motion_detector.dart';
import 'phone_sensor_config.dart';
import 'phone_sensors.dart';

/// Which tier a trigger belongs to.
enum TriggerTier {
  /// Opens the cancel window (the normal escalation path).
  cascade,

  /// Lowest tier: a digest flag only. NOT passed to the engine.
  digest,
}

class PhoneTrigger {
  const PhoneTrigger({
    required this.type,
    required this.observedAt,
    required this.source,
    required this.freshness,
    required this.tier,
    required this.details,
  });

  /// An engine trigger type: fall_pattern | inactivity | missed_checkin.
  final String type;
  final int observedAt;
  final String source;
  final String freshness;
  final TriggerTier tier;
  final Map<String, Object> details;

  bool get isSimulated => freshness == 'simulated';

  /// True when the consumer should call engine.trigger().
  bool get feedsEngine => tier == TriggerTier.cascade;

  /// Same shape the simulator's Signal uses in trigger_received.details,
  /// so the log and timeline read it the same way.
  Map<String, dynamic> toSignalJson() => {
    'kind': 'phone_trigger',
    'value': {'type': type, ...details},
    'source': source,
    'freshness': freshness,
    'observedAt': observedAt,
    'tier': tier.name,
  };
}

class PhoneSensorAdapter implements PhoneSensors {
  PhoneSensorAdapter({
    required this.source,
    this.config = const PhoneSensorConfig(),
    Scheduler? scheduler,
  }) : scheduler = scheduler ?? RealScheduler(),
       detector = MotionDetector(config) {
    checkIn = CheckInScheduler(
      scheduler: this.scheduler,
      config: config,
      onSoftPrompt: (_) => softPromptShown = true,
      onMissed: _onMissedCheckIn,
    );
  }

  final AccelSource source;
  final PhoneSensorConfig config;
  final Scheduler scheduler;
  final MotionDetector detector;
  late final CheckInScheduler checkIn;

  StreamSubscription<AccelSample>? _sub;
  void Function(AccelSample)? _accelCb;
  void Function(Map<String, dynamic>)? _fallCb;
  void Function(PhoneTrigger)? _triggerCb;

  /// Every trigger emitted, in order (triggers are rare; the list is not capped).
  final List<PhoneTrigger> triggers = [];

  /// Samples received since start(). Honest "is the sensor delivering?"
  /// evidence: protections only count as live once this is above zero.
  int samplesReceived = 0;
  int? lastSampleTs;
  Object? lastError;
  bool sourceEnded = false;
  bool softPromptShown = false;
  bool get running => _sub != null;

  /// A check-in trigger is real only against the real clock.
  bool get _clockIsReal => scheduler is RealScheduler;

  @override
  void onAccelerometer(void Function(AccelSample) cb) => _accelCb = cb;

  @override
  void onFallPattern(void Function(Map<String, dynamic>) cb) => _fallCb = cb;

  /// All triggers (fall, inactivity, missed check-in), every tier.
  void onTrigger(void Function(PhoneTrigger) cb) => _triggerCb = cb;

  /// Start reading the source. Safe to call twice.
  void start() {
    if (_sub != null) return;
    sourceEnded = false;
    lastError = null;
    // A previous session's samples must not make a newly resumed stream
    // look healthy before it has delivered fresh data.
    samplesReceived = 0;
    lastSampleTs = null;
    late final StreamSubscription<AccelSample> subscription;
    subscription = source.samples.listen(
      _onSample,
      onError: (Object e) {
        // e.g. no sensor on this device. Recorded and shown, not hidden.
        lastError = e;
      },
      onDone: () {
        // A completed stream is no longer providing protection. Guard the
        // identity so a late completion from an old subscription cannot
        // clear a newer subscription after stop()/start().
        if (identical(_sub, subscription)) {
          _sub = null;
          sourceEnded = true;
        }
      },
      cancelOnError: false,
    );
    _sub = subscription;
  }

  @override
  void stop() {
    final subscription = _sub;
    _sub = null;
    subscription?.cancel();
    checkIn.cancel();
  }

  void _onSample(AccelSample s) {
    samplesReceived += 1;
    lastSampleTs = s.ts;
    _accelCb?.call(s);
    for (final e in detector.feed(s)) {
      _emit(_fromMotion(e));
    }
  }

  String get _sensorFreshness => source.isLive ? 'live' : 'simulated';
  String get _sensorSource =>
      source.isLive ? phoneSensorSource : syntheticSource;

  PhoneTrigger _fromMotion(MotionEvent e) => PhoneTrigger(
    type: e.type == MotionEventType.fallPattern ? 'fall_pattern' : 'inactivity',
    observedAt: e.observedAt,
    source: _sensorSource,
    freshness: _sensorFreshness,
    tier: TriggerTier.cascade,
    details: e.details,
  );

  void _onMissedCheckIn(int dueAt) {
    _emit(
      PhoneTrigger(
        type: 'missed_checkin',
        observedAt: scheduler.now(),
        source: 'check_in_scheduler',
        freshness: _clockIsReal ? 'live' : 'simulated',
        tier: config.missedCheckInEscalates
            ? TriggerTier.cascade
            : TriggerTier.digest,
        details: {'dueAt': dueAt, 'promptGraceMs': config.checkInPromptGraceMs},
      ),
    );
  }

  void _emit(PhoneTrigger t) {
    triggers.add(t);
    if (t.type == 'fall_pattern') {
      _fallCb?.call({
        'type': 'fall_pattern',
        'peakG': t.details['peakG'],
        'ts': t.observedAt,
        'source': t.source,
        'freshness': t.freshness,
      });
    }
    _triggerCb?.call(t);
  }
}
