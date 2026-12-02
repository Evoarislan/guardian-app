// Session 6: the two new home destinations, and the 120 px floor on the
// two big buttons on a SMALL phone (360x640), where the home screen has to
// scroll rather than shrink them.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guardian_app/main.dart';
import 'package:guardian_app/screens/home_screen.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final size in const [Size(360, 640), Size(411, 891), Size(320, 568)]) {
    testWidgets('big buttons stay >= 120px at ${size.width}x${size.height}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const GuardianApp());
      expect(bigButtonMinHeight, 120);
      for (final k in ['im-ok-button', 'need-help-button']) {
        expect(
          tester.getSize(find.byKey(Key(k))).height,
          greaterThanOrEqualTo(120),
          reason: k,
        );
      }
      expect(find.byKey(const Key('phone-protection-button')), findsOneWidget);
      expect(find.byKey(const Key('vitals-button')), findsOneWidget);
    });
  }

  testWidgets('home reaches Phone protection and Vitals; neither fakes data', (
    tester,
  ) async {
    // flutter_test reports Android; set a non-phone host so the screens
    // pick their labelled non-phone sources and never touch a plugin.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const GuardianApp());

    await tester.tap(find.byKey(const Key('phone-protection-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('protection-title')), findsOneWidget);
    expect(find.textContaining('NOT ACTIVE'), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('vitals-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vitals-title')), findsOneWidget);
    expect(find.byKey(const Key('vitals-unavailable')), findsOneWidget);
    expect(find.textContaining(' bpm'), findsNothing);
  });
  testWidgets('home SOS enters the manual-SOS escalation engine', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const GuardianApp());

    await tester.tap(find.byKey(const Key('need-help-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('interactive-title')), findsOneWidget);
    expect(find.textContaining('WEARER-INITIATED SOS, SIMULATED'), findsOneWidget);
    expect(find.text('Engine state: CANCEL_WINDOW'), findsOneWidget);
    expect(find.byKey(const Key('rehearsal-im-ok')), findsOneWidget);

    await tester.tap(find.byKey(const Key('rehearsal-im-ok')));
    await tester.pump();
    expect(find.byKey(const Key('rehearsal-outcome')), findsOneWidget);
    expect(find.textContaining('wearer_cancelled'), findsOneWidget);
    expect(find.textContaining('dispatcher was never invoked'), findsOneWidget);
  });

}
