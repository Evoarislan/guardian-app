import 'package:flutter_test/flutter_test.dart';
import 'package:guardian_app/engine/scheduler.dart';
import 'package:guardian_app/rehearsal/scaled_scheduler.dart';

void main() {
  test('rejects non-positive rehearsal scales in every build mode', () {
    expect(() => ScaledScheduler(inner: FakeScheduler(), scale: 0), throwsArgumentError);
    expect(() => ScaledScheduler(inner: FakeScheduler(), scale: -1), throwsArgumentError);
  });

  test('keeps positive episode timers from rounding down to zero', () {
    final scheduler = ScaledScheduler(inner: FakeScheduler(), scale: 10);
    expect(scheduler.realMsFor(0), 0);
    expect(scheduler.realMsFor(1), 1);
    expect(scheduler.realMsFor(4), 1);
    expect(scheduler.realMsFor(5), 1);
    expect(scheduler.realMsFor(100), 10);
    expect(() => scheduler.realMsFor(-1), throwsArgumentError);
  });
}
