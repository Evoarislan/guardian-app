import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guardian_app/adapters/android_monitoring_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('org.guardian.guardian_app/monitoring');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  group('AndroidMonitoringService', () {
    test('is supported on Android and unsupported on iOS', () {
      expect(AndroidMonitoringService.isSupported, isTrue);

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(AndroidMonitoringService.isSupported, isFalse);
    });

    test('start invokes the native start method', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });

      await AndroidMonitoringService.start();

      expect(calls, hasLength(1));
      expect(calls.single.method, 'start');
    });

    test('stop invokes the native stop method', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });

      await AndroidMonitoringService.stop();

      expect(calls, hasLength(1));
      expect(calls.single.method, 'stop');
    });

    test('start rejects unsupported platforms without calling native code',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      var nativeCallCount = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        nativeCallCount++;
        return true;
      });

      await expectLater(
        AndroidMonitoringService.start(),
        throwsA(isA<UnsupportedError>()),
      );
      expect(nativeCallCount, 0);
    });

    test('stop rejects unsupported platforms without calling native code',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      var nativeCallCount = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        nativeCallCount++;
        return true;
      });

      await expectLater(
        AndroidMonitoringService.stop(),
        throwsA(isA<UnsupportedError>()),
      );
      expect(nativeCallCount, 0);
    });

    test('native platform errors are propagated to the caller', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(
          code: 'service_unavailable',
          message: 'Foreground service could not be started.',
        );
      });

      await expectLater(
        AndroidMonitoringService.start(),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'service_unavailable',
          ),
        ),
      );
    });
  });
}
