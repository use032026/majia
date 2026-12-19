import 'package:diafx/app.dart';
import 'package:diafx/domain/diary_entry.dart';
import 'package:diafx/state/diary_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'support/fake_repository.dart';

class _Browser extends UrlLauncherPlatform {
  final requests = <(String, PreferredLaunchMode)>[];
  bool available = true;
  PlatformException? error;

  @override
  Null get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    requests.add((url, options.mode));
    if (error case final failure?) throw failure;
    return available;
  }
}

void main() {
  const en = 'https://www.diafx1.com/privacy.html?lang=en';
  const zh = 'https://www.diafx1.com/privacy.html?lang=zh';
  const external = PreferredLaunchMode.externalApplication;
  late _Browser browser;

  setUp(() {
    final original = UrlLauncherPlatform.instance;
    browser = _Browser();
    UrlLauncherPlatform.instance = browser;
    addTearDown(() => UrlLauncherPlatform.instance = original);
  });

  Future<FakeDiaryRepository> start(WidgetTester tester) async {
    final repository = FakeDiaryRepository(
      initial: const DiarySnapshot.empty(),
    );
    final controller = DiaryController(repository);
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(DiafxApp(controller: controller));
    await tester.pumpAndSettle();
    return repository;
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('policy follows system language and settings overrides', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final repository = await start(tester);
    expect(browser.requests, isEmpty);
    await tap(tester, find.text('隐私政策'));
    expect(browser.requests, [(zh, external)]);
    expect(repository.saveCount, 0);
    expect(find.text('写下此刻'), findsOneWidget);

    await tap(tester, find.text('跳过'));
    await tap(tester, find.byIcon(Icons.tune_rounded));
    await tap(tester, find.text('English'));
    expect(browser.requests, hasLength(1));
    await tap(tester, find.text('Privacy Policy'));
    await tap(tester, find.text('简体中文'));
    await tap(tester, find.text('隐私政策'));
    expect(browser.requests, [(zh, external), (en, external), (zh, external)]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('declined and failed launches show the matching selectable URL', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await start(tester);
    browser.available = false;
    await tap(tester, find.text('Privacy Policy'));
    expect(tester.widget<SelectableText>(find.byType(SelectableText)).data, en);
    await tap(tester, find.text('Dismiss'));
    await tap(tester, find.text('Skip'));
    await tap(tester, find.byIcon(Icons.tune_rounded));
    await tap(tester, find.text('简体中文'));
    browser.error = PlatformException(code: 'launch_failed');
    await tap(tester, find.text('隐私政策'));
    expect(tester.widget<SelectableText>(find.byType(SelectableText)).data, zh);
    await tap(tester, find.text('知道了'));
    expect(browser.requests, [(en, external), (zh, external)]);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
