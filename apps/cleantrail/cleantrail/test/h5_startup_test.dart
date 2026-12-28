import 'dart:async';

import 'package:cleantrail/h5_startup.dart';
import 'package:cleantrail/main.dart' as app;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('stmini_flutter/methods');
  const events = EventChannel('stmini_flutter/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  final delayedReplies = <String, Completer<void>>{};
  var failOpen = false;

  void mockPlugins() {
    calls.clear();
    delayedReplies.clear();
    failOpen = false;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => null,
    );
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
      if (call.method == 'getWebLaunchLanguage') return 'zh';
      return null;
    });
  }

  for (final method in ['initialize', 'openWeb']) {
    testWidgets('a missing $method reply releases startup and allows retry', (
      tester,
    ) async {
      mockPlugins();
      final lateReply = delayedReplies[method] = Completer<void>();
      await tester.pumpWidget(const AstfxH5App());
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(tester.binding.sendFramesToEngine, isTrue);
      expect(find.text('重试'), findsOneWidget);
      expect(find.byType(app.CleanTrailApp), findsNothing);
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
      await app.main();
      await tester.pumpAndSettle();
      const requested = bool.fromEnvironment('ASTFX_H5_STARTUP');
      if (platform == TargetPlatform.iOS && requested) {
        expect(find.byType(AstfxH5App), findsOneWidget);
        expect(find.byType(app.CleanTrailApp), findsNothing);
        expect(calls, ['initialize', 'openWeb']);
      } else {
        expect(find.byType(app.CleanTrailApp), findsOneWidget);
        expect(find.byType(AstfxH5App), findsNothing);
        expect(calls, isEmpty);
      }
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('a closed root waits for a manual retry and keeps H5 language', (
    tester,
  ) async {
    mockPlugins();
    await tester.pumpWidget(const AstfxH5App());
    await tester.pumpAndSettle();
    await messenger.handlePlatformMessage(
      events.name,
      events.codec.encodeSuccessEnvelope({'name': 'web_closed'}),
      null,
    );
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    expect(find.byType(app.CleanTrailApp), findsNothing);
    expect(calls, ['initialize', 'openWeb', 'getWebLaunchLanguage']);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsNothing);
    expect(calls.where((method) => method == 'openWeb'), hasLength(2));
  });

  testWidgets('a failed presentation allows retry without opening B', (
    tester,
  ) async {
    mockPlugins();
    failOpen = true;
    await tester.pumpWidget(const AstfxH5App());
    await tester.pumpAndSettle();
    expect(find.byType(app.CleanTrailApp), findsNothing);
    expect(find.text('重试'), findsOneWidget);
    failOpen = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(calls, ['initialize', 'openWeb', 'getWebLaunchLanguage', 'openWeb']);
    expect(find.text('重试'), findsNothing);
  });
}
