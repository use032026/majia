import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pjrfx/app.dart';
import 'package:pjrfx/state/app_controller.dart';
import 'package:pjrfx/ui/screens/privacy_policy_screen.dart';

import 'test_support.dart';

const _urlLauncherChannel = MethodChannel('plugins.flutter.io/url_launcher');
final _privacyButton = find.byKey(const Key('privacy-policy'));
final _policy = find.byType(PrivacyPolicyScreen);

void main() {
  testWidgets('privacy opens the official site in the selected language', (
    tester,
  ) async {
    final launches = <Map<Object?, Object?>>[];
    _mockBrowserLaunch((call) async {
      launches.add(call.arguments as Map<Object?, Object?>);
      return true;
    });
    await _openSettings(tester);
    final semantics = tester.ensureSemantics();
    try {
      await tester.ensureVisible(_privacyButton);
      await tester.pumpAndSettle();
      expect(
        tester
            .getSemantics(_privacyButton)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
    } finally {
      semantics.dispose();
    }
    await _tapPrivacy(tester);
    expect(_policy, findsNothing);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    await _tapPrivacy(tester);
    expect(_policy, findsNothing);

    expect(launches.map((arguments) => arguments['url']), [
      'https://pgrfx1.com/privacy.html?lang=zh',
      'https://pgrfx1.com/privacy.html?lang=en',
    ]);
    for (final arguments in launches) {
      expect(arguments['useSafariVC'], isFalse);
      expect(arguments['useWebView'], isFalse);
      expect(arguments['universalLinksOnly'], isFalse);
    }
  });

  testWidgets('repeated taps show one readable policy if the browser refuses', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final result = Completer<bool>();
    var attempts = 0;
    _mockBrowserLaunch((_) {
      attempts++;
      return result.future;
    });
    await _openSettings(tester);
    await _tapPrivacy(tester);
    await _tapPrivacy(tester);
    expect(attempts, 1);

    result.complete(false);
    await tester.pumpAndSettle();
    expect(
      find.byType(PrivacyPolicyScreen, skipOffstage: false),
      findsOneWidget,
    );
    expect(find.text('隐私概览'), findsOneWidget);
    expect(find.text('2026 年 12 月 4 日生效'), findsOneWidget);
    expect(find.byType(SelectionArea), findsOneWidget);

    final contact = find.textContaining('juhuhu07@icloud.com');
    final policyScroll = find.descendant(
      of: _policy,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(contact, 250, scrollable: policyScroll);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(policyScroll).contains(tester.getCenter(contact)),
      isTrue,
    );
    expect(tester.takeException(), isNull);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_policy, findsNothing);
    expect(_privacyButton.hitTestable(), findsOneWidget);
  });

  testWidgets('a browser exception shows the English policy', (tester) async {
    _mockBrowserLaunch((_) async {
      throw PlatformException(code: 'browser-unavailable');
    });
    await _openSettings(tester, language: 'en');
    await _tapPrivacy(tester);

    expect(_policy, findsOneWidget);
    expect(find.text('Privacy overview'), findsOneWidget);
    expect(find.text('Effective December 4, 2026'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a late browser failure leaves the newly selected tab open', (
    tester,
  ) async {
    final result = Completer<bool>();
    _mockBrowserLaunch((_) => result.future);
    await _openSettings(tester);
    await _tapPrivacy(tester);

    await tester.tap(find.byIcon(Icons.history_outlined));
    await tester.pumpAndSettle();
    result.complete(false);
    await tester.pumpAndSettle();

    expect(_policy, findsNothing);
    expect(_privacyButton.hitTestable(), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

void _mockBrowserLaunch(Future<bool> Function(MethodCall call) launch) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_urlLauncherChannel, (call) {
    expect(call.method, 'launch');
    return launch(call);
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(_urlLauncherChannel, null),
  );
}

Future<void> _openSettings(
  WidgetTester tester, {
  String language = 'zh',
}) async {
  final controller = AppController(
    repository: FakeGoalRepository()..goal = sampleGoal(),
    now: () => DateTime(2026, 9, 29),
    defaultLocaleCode: language,
  );
  await controller.initialize();
  await tester.pumpWidget(PjrfxApp(controller: controller));
  await tester.pumpAndSettle();

  await tester.tap(find.byIcon(Icons.tune_outlined));
  await tester.pumpAndSettle();
}

Future<void> _tapPrivacy(WidgetTester tester) async {
  await tester.ensureVisible(_privacyButton);
  await tester.pumpAndSettle();
  await tester.tap(_privacyButton);
  await tester.pumpAndSettle();
}
