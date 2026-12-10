// "Which protections are active on this phone": computed from facts,
// never assumed.
//
//  - A sensing protection counts only if the source is a REAL sensor AND
//    samples have actually arrived.
//  - Nothing in this build is "fully active": Android has a foreground
//    sensor-service foundation, but it does not classify falls or escalate.
//    iOS does not run sensors in the background. The copy says so per OS.

import 'package:flutter/foundation.dart';

enum PhoneOs { android, ios, other }

enum ProtectionLevel {
  /// Working as intended (nothing reaches this in the current build).
  active,

  /// Working only under stated limits.
  limited,

  /// Not protecting.
  inactive,
}

class Protection {
  const Protection({
    required this.id,
    required this.name,
    required this.level,
    required this.summary,
    required this.limits,
  });
  final String id;
  final String name;
  final ProtectionLevel level;
  final String summary;
  final String limits;
}

PhoneOs currentPhoneOs() {
  if (kIsWeb) return PhoneOs.other;
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      return PhoneOs.android;
    case TargetPlatform.iOS:
      return PhoneOs.ios;
    default:
      return PhoneOs.other;
  }
}

String osName(PhoneOs os) => switch (os) {
  PhoneOs.android => 'Android',
  PhoneOs.ios => 'iOS',
  PhoneOs.other => 'this device (not an Android or iOS phone)',
};

const String phoneOnPersonNote =
    'Works only while the phone is on the person (pocket or pouch).';

String _backgroundLimit(PhoneOs os) => switch (os) {
  PhoneOs.android =>
    'Android: an opt-in foreground service can keep a native accelerometer '
        'subscription alive while running, but it does NOT classify falls '
        'or trigger SOS. The in-app detector still stops when backgrounded; '
        'system and user restrictions may stop the service.',
  PhoneOs.ios =>
    'iOS: Apple suspends apps in the background, so this build senses only '
        'while Guardian is open in the foreground. There is no background '
        'fall detection on iOS; health-store data and check-ins carry more '
        'of the load there.',
  PhoneOs.other => '',
};

List<Protection> buildProtections({
  required PhoneOs os,
  required bool sensorIsReal,
  bool sensorRunning = true,
  required int samplesReceived,
  required bool checkInArmed,
}) {
  final String sensingSummary;
  final ProtectionLevel sensingLevel;
  final String sensingLimits;
  if (!sensorIsReal) {
    sensingLevel = ProtectionLevel.inactive;
    sensingSummary =
        'NOT ACTIVE. There is no real accelerometer on ${osName(os)}. A '
        'synthetic trace is a simulation, not protection.';
    sensingLimits = phoneOnPersonNote;
  } else if (!sensorRunning) {
    sensingLevel = ProtectionLevel.inactive;
    sensingSummary =
        'NOT ACTIVE. The real sensor is not currently being read. Open '
        'Phone protection while Guardian is active to resume monitoring.';
    sensingLimits = '$phoneOnPersonNote ${_backgroundLimit(os)}';
  } else if (samplesReceived == 0) {
    sensingLevel = ProtectionLevel.inactive;
    sensingSummary =
        'NOT ACTIVE YET. Waiting for the first accelerometer sample; it '
        'counts as active only once samples arrive.';
    sensingLimits = '$phoneOnPersonNote ${_backgroundLimit(os)}';
  } else {
    sensingLevel = ProtectionLevel.limited;
    sensingSummary =
        'LIMITED. Live accelerometer samples are arriving '
        '($samplesReceived so far), foreground only, and only while the '
        'Phone protection screen is open in this build.';
    sensingLimits = '$phoneOnPersonNote ${_backgroundLimit(os)}';
  }

  return [
    Protection(
      id: 'fall_detection',
      name: 'Fall detection',
      level: sensingLevel,
      summary: sensingSummary,
      limits: sensingLimits,
    ),
    Protection(
      id: 'long_lie',
      name: 'Long-lie / inactivity',
      level: sensingLevel,
      summary: sensingSummary,
      limits:
          '$sensingLimits A phone set down on a table looks the same as a '
          'long lie, so this is lower-confidence.',
    ),
    Protection(
      id: 'check_in',
      name: 'Missed check-in',
      level: checkInArmed ? ProtectionLevel.limited : ProtectionLevel.inactive,
      summary: checkInArmed
          ? 'LIMITED. A check-in is being watched by a timer inside the '
                'running app.'
          : 'NOT ACTIVE. No check-in time is set.',
      limits:
          'The timer lives in the running app only: it is not saved, does '
          'not run in the background, and there is no reminder '
          'notification in this build. A missed check-in is a digest flag '
          'by default, not an emergency escalation.',
    ),
  ];
}
