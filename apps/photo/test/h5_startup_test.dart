import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jufu/h5_startup.dart';
import 'package:jufu/main.dart' as app;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('stmini_flutter/methods');
  const events = EventChannel('stmini_flutter/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  final delayedReplies = <String, Completer<void>>{};
  var failOpen = false;

  void mockPlugins({String? launchLanguage = 'zh'}) {
    calls.clear();
    delayedReplies.clear();
    failOpen = false;
    messenger.setMockMethodCallHandler(
      MethodChannel(events.name, events.codec),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call.method);
      final delayed = delayedReplies.remove(call.method);
      if (delayed != null) await delayed.future;
      if (call.method == 'openWeb' && failOpen) {
        throw PlatformException(code: 'no_presenting_controller');
      }
      if (call.method == 'getWebLaunchLanguage') return launchLanguage;
      return null;
    });
  }

  for (final method in ['initialize', 'openWeb']) {
    testWidgets('a missing $method reply releases startup and allows retry', (
      tester,
    ) async {
      mockPlugins();
      final lateReply = delayedReplies[method] = Completer<void>();
      await tester.pumpWidget(const JufuH5App());
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(tester.binding.sendFramesToEngine, isTrue);
      expect(find.text('重试'), findsOneWidget);
      expect(find.byType(app.JufuApp), findsNothing);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      final afterRetry = List<String>.of(calls);
      expect(afterRetry.last, 'openWeb');
      expect(afterRetry.where((name) => name == method), hasLength(2));
      lateReply.complete();
      await tester.pumpAndSettle();
      expect(calls, afterRetry);
      expect(find.text('重试'), findsNothing);
    });
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('main selects the configured root on $platform', (
      tester,
    ) async {
      mockPlugins();
      SharedPreferences.setMockInitialValues({'language_code': 'zh'});
      await app.main();
      await tester.pumpAndSettle();
      const requested = bool.fromEnvironment('JUFU_H5_STARTUP');
      if (platform == TargetPlatform.iOS && requested) {
        expect(find.byType(JufuH5App), findsOneWidget);
        expect(find.byType(app.JufuApp), findsNothing);
        expect(calls, ['initialize', 'openWeb']);
      } else {
        expect(find.byType(app.JufuApp), findsOneWidget);
        expect(find.byType(JufuH5App), findsNothing);
        await tester.pump(const Duration(milliseconds: 900));
        await tester.pumpAndSettle();
        expect(find.text('从一张照片开始'), findsOneWidget);
        expect(calls, isEmpty);
      }
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('a closed root waits for a manual retry and keeps H5 language', (
    tester,
  ) async {
    mockPlugins();
    await tester.pumpWidget(const JufuH5App());
    await tester.pumpAndSettle();
    await messenger.handlePlatformMessage(
      events.name,
      events.codec.encodeSuccessEnvelope({'name': 'web_closed'}),
      null,
    );
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    expect(find.byType(app.JufuApp), findsNothing);
    expect(calls, ['initialize', 'openWeb', 'getWebLaunchLanguage']);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsNothing);
    expect(calls.where((method) => method == 'openWeb'), hasLength(2));
  });

  testWidgets('a failed presentation allows retry without opening B', (
    tester,
  ) async {
    tester.platformDispatcher.localeTestValue = const Locale('en');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    mockPlugins(launchLanguage: null);
    failOpen = true;
    await tester.pumpWidget(const JufuH5App());
    await tester.pumpAndSettle();
    expect(find.byType(app.JufuApp), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    failOpen = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(calls, ['initialize', 'openWeb', 'getWebLaunchLanguage', 'openWeb']);
    expect(find.text('Retry'), findsNothing);
  });
}
