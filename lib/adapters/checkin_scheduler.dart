// Missed check-in scheduler hook.
//
// The wearer (or a delegate) sets an expected check-in time. If the
// wearer does not check in by then, a SOFT PROMPT opens and waits
// [PhoneSensorConfig.checkInPromptGraceMs]; an unanswered soft prompt
// becomes a missed check-in (docs/ARCHITECTURE.md section 4). Pure Dart
// on the engine's [Scheduler], so it is deterministic under FakeScheduler.
//
// LIMITS (stated, not hidden): timers live in this process only. There is
// no persistence, no background execution and no local notification in
// this build, so a check-in is only watched while the app is running.

import '../engine/scheduler.dart';
import 'phone_sensor_config.dart';

enum CheckInState { idle, waiting, softPrompt, missed }

class CheckInScheduler {
  CheckInScheduler({
    required this.scheduler,
    required this.config,
    this.onSoftPrompt,
    this.onMissed,
  });

  final Scheduler scheduler;
  final PhoneSensorConfig config;

  /// Called when the check-in time passes without a check-in.
  void Function(int dueAt)? onSoftPrompt;

  /// Called when the soft prompt went unanswered for the grace period.
  void Function(int dueAt)? onMissed;

  CheckInState _state = CheckInState.idle;
  Object? _timer;
  int? _dueAt;
  int? _dailyMinutes;
  int? lastCheckInAt;

  CheckInState get state => _state;
  int? get dueAt => _dueAt;
  int? get dailyMinutesOfDay => _dailyMinutes;

  /// The next local clock time (ms since epoch) at [minutesOfDay] strictly
  /// after [nowMs].
  static int nextOccurrence(int nowMs, int minutesOfDay) {
    final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
    var d = DateTime(
      now.year,
      now.month,
      now.day,
      minutesOfDay ~/ 60,
      minutesOfDay % 60,
    );
    if (!d.isAfter(now)) {
      d = DateTime(
        now.year,
        now.month,
        now.day + 1,
        minutesOfDay ~/ 60,
        minutesOfDay % 60,
      );
    }
    return d.millisecondsSinceEpoch;
  }

  /// Watch for a check-in by [dueAtMs] (scheduler time).
  void expectBy(int dueAtMs) {
    _clear();
    _dueAt = dueAtMs;
    _state = CheckInState.waiting;
    final wait = dueAtMs - scheduler.now();
    _timer = scheduler.setTimeout(_softPrompt, wait < 0 ? 0 : wait);
  }

  /// Watch for a check-in every day at [minutesOfDay] (local time).
  void expectDaily(int minutesOfDay) {
    _dailyMinutes = minutesOfDay;
    expectBy(nextOccurrence(scheduler.now(), minutesOfDay));
  }

  void _softPrompt() {
    _timer = null;
    _state = CheckInState.softPrompt;
    final due = _dueAt!;
    onSoftPrompt?.call(due);
    _timer = scheduler.setTimeout(_missed, config.checkInPromptGraceMs);
  }

  void _missed() {
    _timer = null;
    _state = CheckInState.missed;
    final due = _dueAt!;
    onMissed?.call(due);
    _rearmDaily();
  }

  /// The wearer checked in ("I'm OK"). Returns true if a check-in was
  /// being watched (waiting or soft prompt).
  bool checkIn() {
    final active =
        _state == CheckInState.waiting || _state == CheckInState.softPrompt;
    if (!active) return false;
    lastCheckInAt = scheduler.now();
    _clear();
    _state = CheckInState.idle;
    _rearmDaily();
    return true;
  }

  void _rearmDaily() {
    final m = _dailyMinutes;
    if (m != null) expectBy(nextOccurrence(scheduler.now(), m));
  }

  void cancel() {
    _dailyMinutes = null;
    _clear();
    _state = CheckInState.idle;
    _dueAt = null;
  }

  void _clear() {
    final t = _timer;
    if (t != null) scheduler.clearTimeout(t);
    _timer = null;
  }
}
