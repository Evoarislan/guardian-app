// A Scheduler that runs episode time faster than real time.
//
// The engine keeps its canonical durations (60 s cancel window, 120 s
// per-contact ack timeout) in EPISODE time. This decorator maps episode
// time onto an inner scheduler: a timer for N episode-ms fires after
// N / scale real ms on the inner scheduler, and now() reports episode
// time (start + real elapsed * scale). The engine and its log therefore
// see unshortened windows; only the wall-clock wait is compressed.
//
// No I/O. The inner scheduler is injected (RealScheduler in the app,
// FakeScheduler in tests).

import 'dart:async';

import '../engine/scheduler.dart';

/// Default rehearsal scale: 1 real second = 10 episode seconds.
const int defaultRehearsalScale = 10;

class ScaledScheduler implements Scheduler {
  ScaledScheduler({
    Scheduler? inner,
    this.scale = defaultRehearsalScale,
    int? startAt,
  }) : inner = inner ?? RealScheduler() {
    if (scale <= 0) {
      throw ArgumentError.value(scale, 'scale', 'must be greater than zero');
    }
    _realStart = this.inner.now();
    _episodeStart = startAt ?? _realStart;
  }

  final Scheduler inner;
  /// Episode seconds per real second.
  final int scale;
  late final int _realStart;
  late final int _episodeStart;
  final Set<Object> _live = {};
  void Function()? onFire;

  @override
  int now() => _episodeStart + (inner.now() - _realStart) * scale;
  int get episodeElapsedMs => now() - _episodeStart;
  int get realElapsedMs => inner.now() - _realStart;

  /// Real milliseconds the inner scheduler waits for [episodeMs].
  int realMsFor(int episodeMs) {
    if (episodeMs < 0) {
      throw ArgumentError.value(episodeMs, 'episodeMs', 'must not be negative');
    }
    if (episodeMs == 0) return 0;
    final rounded = (episodeMs / scale).round();
    return rounded == 0 ? 1 : rounded;
  }

  @override
  Object setTimeout(void Function() fn, int ms) {
    late final Object id;
    id = inner.setTimeout(() {
      _live.remove(id);
      fn();
      final notify = onFire;
      if (notify != null) Timer.run(notify);
    }, realMsFor(ms));
    _live.add(id);
    return id;
  }

  @override
  void clearTimeout(Object id) {
    _live.remove(id);
    inner.clearTimeout(id);
  }

  void shutdown() {
    onFire = null;
    for (final id in List.of(_live)) {
      inner.clearTimeout(id);
    }
    _live.clear();
  }
}
