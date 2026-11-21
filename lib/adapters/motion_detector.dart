// Pure motion detector: hard-fall signature and inactivity / long-lie.
//
// No timers, no I/O, no clock: it is driven only by the timestamps on
// the samples it is fed, so it is deterministic. Thresholds come from
// [PhoneSensorConfig]. Detection and escalation only: no diagnosis.

import 'dart:math' as math;

import 'phone_sensor_config.dart';
import 'phone_sensors.dart' show AccelSample;

enum MotionEventType { fallPattern, inactivity }

class MotionEvent {
  const MotionEvent({
    required this.type,
    required this.observedAt,
    required this.details,
  });
  final MotionEventType type;

  /// Timestamp (ms) of the sample that completed the pattern.
  final int observedAt;
  final Map<String, Object> details;
}

double magnitudeG(AccelSample s) =>
    math.sqrt(s.x * s.x + s.y * s.y + s.z * s.z);

enum _FallPhase { watching, freeFall, armed, settling, still }

class MotionDetector {
  MotionDetector([this.config = const PhoneSensorConfig()]);

  final PhoneSensorConfig config;

  // Fall pipeline.
  _FallPhase _phase = _FallPhase.watching;
  int _freeFallStart = 0;
  int _freeFallEnd = 0;
  int _impactAt = 0;
  double _peakG = 0;
  double _minG = 0;

  // Inactivity.
  int? _lastMotionTs;
  bool _inactivityFired = false;

  int? _lastTs;

  /// Feed one sample; returns the events it completed (usually none).
  List<MotionEvent> feed(AccelSample s) {
    final out = <MotionEvent>[];
    final gap = _lastTs == null ? 0 : s.ts - _lastTs!;
    final mag = magnitudeG(s);

    _feedInactivity(s, mag, gap, out);
    _feedFall(s, mag, gap, out);
    _lastTs = s.ts;
    return out;
  }

  void _feedInactivity(
    AccelSample s,
    double mag,
    int gap,
    List<MotionEvent> out,
  ) {
    final moving = (mag - 1.0).abs() > config.motionToleranceG;
    if (_lastMotionTs == null || moving || gap > config.inactivityMaxGapMs) {
      // First sample, real motion, or a gap in which nothing was watched:
      // restart the stillness clock. Stillness is never assumed over a gap.
      _lastMotionTs = s.ts;
      _inactivityFired = false;
      return;
    }
    if (!_inactivityFired && s.ts - _lastMotionTs! >= config.inactivityMs) {
      _inactivityFired = true;
      out.add(
        MotionEvent(
          type: MotionEventType.inactivity,
          observedAt: s.ts,
          details: {
            'stillForMs': s.ts - _lastMotionTs!,
            'inactivityMs': config.inactivityMs,
            // The phone may simply have been set down.
            'confidence': 'low',
          },
        ),
      );
    }
  }

  void _resetFall() {
    _phase = _FallPhase.watching;
  }

  void _feedFall(AccelSample s, double mag, int gap, List<MotionEvent> out) {
    // Missing data breaks any pending candidate.
    if (_phase != _FallPhase.watching && gap > config.maxSampleGapMs) {
      _resetFall();
    }
    final freeFalling = mag < config.freeFallThresholdG;
    final impact = mag >= config.impactThresholdG;

    switch (_phase) {
      case _FallPhase.watching:
        if (freeFalling) {
          _phase = _FallPhase.freeFall;
          _freeFallStart = s.ts;
          _minG = mag;
        }
      case _FallPhase.freeFall:
        if (freeFalling) {
          _minG = math.min(_minG, mag);
        } else {
          if (s.ts - _freeFallStart >= config.freeFallMinMs) {
            _phase = _FallPhase.armed;
            _freeFallEnd = s.ts;
            _evalArmed(s, mag, impact);
          } else {
            _resetFall(); // too brief to be a fall
          }
        }
      case _FallPhase.armed:
        _evalArmed(s, mag, impact);
      case _FallPhase.settling:
        if (s.ts - _impactAt >= config.impactSettleMs) {
          _phase = _FallPhase.still;
          _stillSince = s.ts;
          _checkStill(s, mag, out);
        }
      case _FallPhase.still:
        _checkStill(s, mag, out);
    }
  }

  int _stillSince = 0;

  void _evalArmed(AccelSample s, double mag, bool impact) {
    if (s.ts - _freeFallEnd > config.impactWithinMsOfFreeFall) {
      _resetFall(); // no impact soon enough: not a fall signature
      return;
    }
    if (impact) {
      _phase = _FallPhase.settling;
      _impactAt = s.ts;
      _peakG = mag;
    }
  }

  void _checkStill(AccelSample s, double mag, List<MotionEvent> out) {
    if ((mag - 1.0).abs() > config.stillnessToleranceG) {
      _resetFall(); // the phone moved: the wearer is moving, no candidate
      return;
    }
    if (s.ts - _stillSince >= config.stillnessWindowMs) {
      out.add(
        MotionEvent(
          type: MotionEventType.fallPattern,
          observedAt: s.ts,
          details: {
            'peakG': double.parse(_peakG.toStringAsFixed(2)),
            'minG': double.parse(_minG.toStringAsFixed(2)),
            'freeFallMs': _freeFallEnd - _freeFallStart,
            'stillForMs': s.ts - _stillSince,
          },
        ),
      );
      _resetFall();
    }
  }
}
