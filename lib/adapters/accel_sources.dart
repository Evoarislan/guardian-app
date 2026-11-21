// Accelerometer sources behind one injectable interface.
//
//  - [SensorsPlusAccelSource]: the real phone accelerometer through the
//    sensors_plus package (Android / iOS only). The ONLY source whose
//    samples are labelled source 'phone_sensor' / freshness 'live'.
//  - [SyntheticAccelSource]: a labelled SYNTHETIC source. Samples carry
//    source 'synthetic' (freshness 'simulated'). Tests and the on-screen
//    "simulate a fall trace" control use it. It never imitates a live
//    sensor: [isLive] is false and every sample says 'synthetic'.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'phone_sensors.dart' show AccelSample;

const String phoneSensorSource = 'phone_sensor';
const String syntheticSource = 'synthetic';

abstract class AccelSource {
  /// Samples in g (1 g = 9.80665 m/s^2), gravity included.
  Stream<AccelSample> get samples;

  /// True only for a real device sensor.
  bool get isLive;

  /// Plain-language description for the UI.
  String get description;
}

const double _gravity = 9.80665;

class SensorsPlusAccelSource implements AccelSource {
  SensorsPlusAccelSource({
    this.samplingPeriod = const Duration(milliseconds: 20),
  });

  /// ~50 Hz target. The OS decides the real rate; it is not guaranteed.
  final Duration samplingPeriod;

  @override
  bool get isLive => true;

  @override
  String get description =>
      'Phone accelerometer via sensors_plus (live sensor; requested rate '
      '~${1000 ~/ samplingPeriod.inMilliseconds} Hz, the OS may deliver '
      'less)';

  @override
  Stream<AccelSample> get samples =>
      accelerometerEventStream(samplingPeriod: samplingPeriod).map(
        (e) => AccelSample(
          x: e.x / _gravity,
          y: e.y / _gravity,
          z: e.z / _gravity,
          ts: e.timestamp.millisecondsSinceEpoch,
          source: phoneSensorSource,
        ),
      );
}

class SyntheticAccelSource implements AccelSource {
  SyntheticAccelSource({
    this.reason = 'no real accelerometer on this platform',
  });

  final String reason;
  final StreamController<AccelSample> _c =
      StreamController<AccelSample>.broadcast(sync: true);

  @override
  bool get isLive => false;

  @override
  String get description =>
      'SYNTHETIC source ($reason). No real sensor is being read.';

  @override
  Stream<AccelSample> get samples => _c.stream;

  /// Push a labelled synthetic trace through, synchronously, in order.
  void play(List<AccelSample> trace) {
    for (final s in trace) {
      if (s.source != syntheticSource) {
        throw ArgumentError(
          'SyntheticAccelSource only plays samples labelled "synthetic", '
          'got "${s.source}"',
        );
      }
      _c.add(s);
    }
  }

  Future<void> close() => _c.close();
}

/// The real sensor on Android/iOS; otherwise a labelled synthetic source.
/// Never called from tests with a platform that would touch a channel.
AccelSource defaultAccelSource() {
  if (kIsWeb) return SyntheticAccelSource(reason: 'web build');
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
    case TargetPlatform.iOS:
      return SensorsPlusAccelSource();
    default:
      return SyntheticAccelSource(
        reason: 'this is not an Android or iOS phone',
      );
  }
}

// --- SYNTHETIC traces (every sample labelled 'synthetic') -------------
//
// These are hand-built shapes, NOT recordings of a person or a phone.
// They exist to drive the detector in tests and in the labelled on-screen
// simulation. A pass on a synthetic trace says nothing about how the
// detector behaves on a real phone.

const int _stepMs = 20; // 50 Hz

AccelSample _s(double mag, int ts) =>
    AccelSample(x: 0.0, y: mag, z: 0.0, ts: ts, source: syntheticSource);

double _noise(int i, double amp) => amp * math.sin(i * 1.7);

List<AccelSample> _rest(int startTs, int ms, {double noise = 0.01}) => [
  for (var t = 0, i = 0; t < ms; t += _stepMs, i++)
    _s(1.0 + _noise(i, noise), startTs + t),
];

/// SYNTHETIC: rest, free-fall (0.1 g, 300 ms), impact (4.0 g peak), then
/// stillness. The shape the fall detector is meant to catch.
List<AccelSample> syntheticFallTrace({int startTs = 0, double peakG = 4.0}) {
  final out = <AccelSample>[];
  var t = startTs;
  out.addAll(_rest(t, 2000));
  t += 2000;
  for (var i = 0; i < 15; i++) {
    out.add(_s(0.1, t));
    t += _stepMs;
  }
  for (final g in [peakG, peakG * 0.7, peakG * 0.45, 1.6, 1.2]) {
    out.add(_s(g, t));
    t += _stepMs;
  }
  out.addAll(_rest(t, 5000, noise: 0.02));
  return out;
}

/// SYNTHETIC: free-fall and impact, then the phone is picked up and
/// moved (not still). Must NOT fire.
List<AccelSample> syntheticFallThenMovementTrace({int startTs = 0}) {
  final out = <AccelSample>[];
  var t = startTs;
  out.addAll(_rest(t, 1000));
  t += 1000;
  for (var i = 0; i < 15; i++) {
    out.add(_s(0.1, t));
    t += _stepMs;
  }
  for (final g in [4.0, 2.8, 1.8, 1.2]) {
    out.add(_s(g, t));
    t += _stepMs;
  }
  // Moving about for 6 s: magnitude swings 0.6-1.4 g.
  for (var i = 0; i < 300; i++) {
    out.add(_s(1.0 + 0.4 * math.sin(i * 0.4), t));
    t += _stepMs;
  }
  return out;
}

/// SYNTHETIC: a hard impact with NO free-fall phase (sitting down hard),
/// then stillness. Must NOT fire as a fall.
List<AccelSample> syntheticImpactWithoutFreeFallTrace({int startTs = 0}) {
  final out = <AccelSample>[];
  var t = startTs;
  out.addAll(_rest(t, 2000));
  t += 2000;
  for (final g in [2.9, 1.9, 1.3]) {
    out.add(_s(g, t));
    t += _stepMs;
  }
  out.addAll(_rest(t, 5000));
  return out;
}

/// SYNTHETIC: free-fall then a SOFT landing (1.8 g, under the impact
/// threshold), then stillness (phone dropped onto a cushion). Must NOT
/// fire.
List<AccelSample> syntheticSoftLandingTrace({int startTs = 0}) {
  final out = <AccelSample>[];
  var t = startTs;
  out.addAll(_rest(t, 1000));
  t += 1000;
  for (var i = 0; i < 15; i++) {
    out.add(_s(0.1, t));
    t += _stepMs;
  }
  for (final g in [1.8, 1.3]) {
    out.add(_s(g, t));
    t += _stepMs;
  }
  out.addAll(_rest(t, 5000));
  return out;
}

/// SYNTHETIC: ordinary walking for [ms] ms: magnitude swings 0.6-1.4 g
/// at ~2 Hz. Must not trigger anything.
List<AccelSample> syntheticWalkingTrace({int startTs = 0, int ms = 30000}) => [
  for (var t = 0; t < ms; t += _stepMs)
    _s(1.0 + 0.4 * math.sin(2 * math.pi * 2.0 * t / 1000), startTs + t),
];

/// SYNTHETIC: a flat, motionless phone for [ms] ms, sampled every
/// [sampleMs] ms (default 1 s so a 20-minute trace stays small).
List<AccelSample> syntheticFlatTrace({
  int startTs = 0,
  required int ms,
  int sampleMs = 1000,
}) => [
  for (var t = 0, i = 0; t <= ms; t += sampleMs, i++)
    _s(1.0 + _noise(i, 0.01), startTs + t),
];
