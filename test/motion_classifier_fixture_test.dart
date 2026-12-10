import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guardian_app/adapters/motion_detector.dart';
import 'package:guardian_app/adapters/phone_sensor_config.dart';
import 'package:guardian_app/adapters/phone_sensors.dart';

class _FixtureCase {
  _FixtureCase(this.name, this.config);

  final String name;
  final Map<String, int> config;
  final samples = <AccelSample>[];
  final expected = <_ExpectedEvent>[];
}

class _ExpectedEvent {
  _ExpectedEvent(this.type, this.timestamp, this.details);

  final String type;
  final int timestamp;
  final Map<String, String> details;
}

List<_FixtureCase> _readFixtures() {
  final lines = File('test/fixtures/motion_classifier_v1.tsv').readAsLinesSync();
  final cases = <_FixtureCase>[];
  _FixtureCase? current;

  for (final line in lines) {
    if (line.isEmpty || line.startsWith('#')) continue;
    final fields = line.split('|');
    switch (fields[0]) {
      case 'case':
        current = _FixtureCase(
          fields[1],
          {
            for (final entry in fields.skip(2))
              entry.split('=')[0]: int.parse(entry.split('=')[1]),
          },
        );
        cases.add(current);
      case 'sample':
        current!.samples.add(
          AccelSample(
            x: double.parse(fields[2]),
            y: double.parse(fields[3]),
            z: double.parse(fields[4]),
            ts: int.parse(fields[1]),
            source: 'synthetic',
          ),
        );
      case 'expect':
        current!.expected.add(
          _ExpectedEvent(
            fields[1],
            int.parse(fields[2]),
            {
              for (final entry in fields[3].split(';'))
                entry.split('=')[0]: entry.split('=')[1],
            },
          ),
        );
      default:
        throw FormatException('Unknown fixture record: $line');
    }
  }
  return cases;
}

void main() {
  test('Dart detector consumes the shared Android parity fixtures', () {
    final cases = _readFixtures();
    expect(cases, isNotEmpty);

    for (final fixture in cases) {
      final detector = MotionDetector(
        PhoneSensorConfig(
          inactivityMs: fixture.config['inactivityMs'] ?? 20 * 60 * 1000,
        ),
      );
      final actual = [
        for (final sample in fixture.samples) ...detector.feed(sample),
      ];

      expect(actual, hasLength(fixture.expected.length), reason: fixture.name);
      for (var i = 0; i < fixture.expected.length; i++) {
        final expected = fixture.expected[i];
        final observed = actual[i];
        expect(observed.type.name, expected.type == 'fall_pattern' ? 'fallPattern' : 'inactivity',
            reason: fixture.name);
        expect(observed.observedAt, expected.timestamp, reason: fixture.name);
        for (final entry in expected.details.entries) {
          expect(observed.details[entry.key].toString(), entry.value,
              reason: '${fixture.name}: ${entry.key}');
        }
      }
    }
  });
}
