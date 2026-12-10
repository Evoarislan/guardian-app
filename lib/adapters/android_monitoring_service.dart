import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Controls Guardian's Android foreground sensor-service foundation.
///
/// This service currently keeps a native accelerometer subscription alive;
/// it does NOT classify falls, run check-ins, or initiate SOS escalation.
class AndroidMonitoringService {
  AndroidMonitoringService._();

  static const MethodChannel _channel =
      MethodChannel('org.guardian.guardian_app/monitoring');

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> start() async {
    if (!isSupported) {
      throw UnsupportedError(
        'The foreground sensor-service foundation is Android-only.',
      );
    }
    await _channel.invokeMethod<bool>('start');
  }

  static Future<void> stop() async {
    if (!isSupported) {
      throw UnsupportedError(
        'The foreground sensor-service foundation is Android-only.',
      );
    }
    await _channel.invokeMethod<bool>('stop');
  }
}
