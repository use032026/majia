import 'package:ddjfx/app_theme.dart';
import 'package:ddjfx/domain.dart';
import 'package:ddjfx/main.dart';
import 'package:ddjfx/notifications.dart';
import 'package:ddjfx/reports.dart';
import 'package:ddjfx/repository.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

void main() {
  test('brand red is consistent in both themes', () {
    final light = ddjfxTheme(Brightness.light);
    final dark = ddjfxTheme(Brightness.dark);
    expect(light.colorScheme.primary, const Color(0xffd92432));
    expect(dark.colorScheme.primary, const Color(0xffd92432));
    expect(dark.scaffoldBackgroundColor, const Color(0xff17191d));
    final focusedLabel = WidgetStateProperty.resolveAs(
      dark.inputDecorationTheme.floatingLabelStyle!,
      {WidgetState.focused},
    );
    expect(focusedLabel.color, const Color(0xffff8991));
  });

  testWidgets('system Chinese onboarding skip persists and replay can close', (
    tester,
  ) async {
    _device(tester, const [Locale('zh', 'CN')]);
    final repository = _MemoryRepository();
    await _launch(tester, repository);

    expect(find.text('查看端点的变化'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('onboarding-skip')));
    expect(find.text('网站端点检测'), findsOneWidget);
    expect(repository.preferences, {'onboarded': '1'});

    await _launch(tester, repository, instance: 'relaunch');
    expect(find.text('网站端点检测'), findsOneWidget);
    expect(find.byKey(const Key('onboarding-skip')), findsNothing);
    await _tap(tester, _navigation('设置'));
    await _tap(tester, find.text('重看首次引导'));
    expect(find.text('查看端点的变化'), findsOneWidget);
    expect(find.byKey(const Key('onboarding-skip')), findsNothing);

    await _tap(tester, find.byKey(const Key('onboarding-finish')));
    expect(find.text('重看首次引导'), findsOneWidget);
    expect(repository.preferenceWrites, ['onboarded']);
  });

  testWidgets('dark onboarding completes and persists with large text', (
    tester,
  ) async {
    _device(tester, const [Locale('en')], brightness: Brightness.dark);
    tester.view.physicalSize = const Size(375, 620);
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.textScaleFactorTestValue = 2;
    addTearDown(dispatcher.clearTextScaleFactorTestValue);
    final repository = _MemoryRepository();
    await _launch(tester, repository);

    final title = find.text('See what changed');
    expect(title, findsOneWidget);
    expect(_brightness(tester, 'See what changed'), Brightness.dark);
    expect(MediaQuery.textScalerOf(tester.element(title)).scale(14), 28);
    final finish = find.byKey(const Key('onboarding-finish'));
    await tester.scrollUntilVisible(
      finish,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(finish.hitTestable(), findsOneWidget);
    await _tap(tester, finish);
    expect(repository.preferences, {'onboarded': '1'});
    expect(_navigation('Check'), findsOneWidget);
    expect(finish, findsNothing);

    await _launch(tester, repository, instance: 'relaunch');
    expect(_navigation('Check'), findsOneWidget);
    expect(finish, findsNothing);
    final input = find.byKey(const Key('endpoint-input'));
    await tester.scrollUntilVisible(
      input,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(input.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'language and appearance overrides survive and can follow system',
    (tester) async {
      _device(tester, const [Locale('fr', 'FR')], brightness: Brightness.dark);
      final repository = _MemoryRepository(preferences: {'onboarded': '1'});
      await _launch(tester, repository);

      expect(find.text('Check a website endpoint'), findsOneWidget);
      expect(_brightness(tester, 'Check a website endpoint'), Brightness.dark);

      await _tap(tester, _navigation('Settings'));
      await _tap(tester, find.widgetWithText(ListTile, 'Language'));
      await _tap(tester, _sheetText('简体中文'));
      await _tap(tester, find.widgetWithText(ListTile, '外观'));
      await _tap(tester, _sheetText('浅色'));
      expect(repository.preferences['language'], 'zh');
      expect(repository.preferences['appearance'], 'light');

      await _launch(tester, repository, instance: 'relaunch');
      expect(find.text('网站端点检测'), findsOneWidget);
      expect(_brightness(tester, '网站端点检测'), Brightness.light);

      await _tap(tester, _navigation('设置'));
      await _tap(tester, find.widgetWithText(ListTile, '语言'));
      await _tap(tester, _sheetText('跟随系统'));
      expect(find.text('Language and appearance'), findsOneWidget);
      await _tap(tester, find.widgetWithText(ListTile, 'Appearance'));
      await _tap(tester, _sheetText('Follow system'));
      expect(repository.preferences, {'onboarded': '1'});
      expect(_brightness(tester, 'Language and appearance'), Brightness.dark);

      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.light;
      tester.binding.platformDispatcher.localesTestValue = [const Locale('zh')];
      await tester.pumpAndSettle();
      expect(find.text('语言与外观'), findsOneWidget);
      expect(_brightness(tester, '语言与外观'), Brightness.light);
    },
  );

  testWidgets('privacy policy opens the URL for the resolved app language', (
    tester,
  ) async {
    _device(tester, const [Locale('en')]);
    final launcher = _RecordingUrlLauncher();
    final previousLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);

    for (final (locale, preference, language, settings, title) in const [
      (Locale('en'), null, 'en', 'Settings', 'Privacy Policy'),
      (Locale('zh'), null, 'zh', '设置', '隐私政策'),
      (Locale('zh'), 'en', 'en', 'Settings', 'Privacy Policy'),
      (Locale('en'), 'zh', 'zh', '设置', '隐私政策'),
    ]) {
      tester.binding.platformDispatcher.localesTestValue = [locale];
      final repository = _MemoryRepository(
        preferences: {
          'onboarded': '1',
          if (preference != null) 'language': preference,
        },
      );
      await _launch(
        tester,
        repository,
        instance: '${locale.languageCode}-$language',
      );
      await _tap(tester, _navigation(settings));

      final entry = find.widgetWithText(ListTile, title);
      await _tap(tester, entry);
      expect(launcher.requests.last, (
        'https://ddjfx1.com/privacy.html?lang=$language',
        PreferredLaunchMode.externalApplication,
      ));
      expect(entry, findsOneWidget);
      expect(repository.preferenceWrites, isEmpty);
    }
    expect(launcher.requests, hasLength(4));
  });

  testWidgets('privacy policy shows a message if the browser cannot open', (
    tester,
  ) async {
    _device(tester, const [Locale('zh')]);
    final previousLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = _RecordingUrlLauncher(launches: false);
    addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);

    await _launch(tester, _MemoryRepository(preferences: {'onboarded': '1'}));
    await _tap(tester, _navigation('设置'));
    await _tap(tester, find.widgetWithText(ListTile, '隐私政策'));

    expect(find.text('无法打开隐私政策，请重试。'), findsOneWidget);
  });

  testWidgets('history search keeps matching checks together for comparison', (
    tester,
  ) async {
    _device(tester, const [Locale('en')]);
    final recent = _observedSnapshot();
    Snapshot copy(String id, String url) => Snapshot.fromJson({
      ...recent.toJson(),
      'id': id,
      'key': url,
      'url': url,
      'detectedAt': recent.detectedAt
          .subtract(const Duration(days: 1))
          .toIso8601String(),
    });
    final other = copy('other', 'https://example.com/status');
    final repository = _MemoryRepository(
      preferences: {'onboarded': '1'},
      snapshots: [recent, copy('previous', recent.url), other],
    );
    await _launch(tester, repository);
    await _tap(tester, _navigation('History'));
    final search = find.byKey(const Key('history-search'));
    Future<void> filter(String text) async {
      await tester.enterText(search, text);
      await tester.pumpAndSettle();
    }

    await filter('  EXAMPLE.com  ');
    expect(find.byType(Checkbox), findsNWidgets(3));
    await filter('/STATUS');
    expect(find.text(other.url), findsOneWidget);
    expect(find.text(recent.url), findsNothing);
    expect(find.byType(Checkbox), findsOneWidget);
    await filter('missing');
    expect(find.text('No matching checks.'), findsOneWidget);
    await _tap(tester, find.byTooltip('Clear search'));
    expect(find.byType(Checkbox), findsNWidgets(3));
    await _tap(tester, find.byType(Checkbox).first);
    await _tap(tester, find.byType(Checkbox).at(1));
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Compare'));
    expect(find.text('Earlier check'), findsWidgets);
    expect(find.text('Later check'), findsWidgets);
    expect(repository.preferenceWrites, isEmpty);
  });

  testWidgets('history matches decoded paths and tolerates invalid escapes', (
    tester,
  ) async {
    _device(tester, const [Locale('en')]);
    final encoded = Endpoint.parse('https://example.com/检查').url;
    const invalid = 'https://example.com/%FF';
    const truncated = 'https://example.com/bad%';
    final fixture = _observedSnapshot().toJson();
    final repository = _MemoryRepository(
      preferences: {'onboarded': '1'},
      snapshots: [
        for (final url in [encoded, invalid, truncated])
          Snapshot.fromJson({...fixture, 'id': url, 'key': url, 'url': url}),
      ],
    );
    await _launch(tester, repository);
    await _tap(tester, _navigation('History'));
    final search = find.byKey(const Key('history-search'));
    for (final query in ['/检查', Uri.encodeComponent('检查').toLowerCase()]) {
      await tester.enterText(search, query);
      await tester.pumpAndSettle();
      expect(find.text(encoded), findsOneWidget);
      expect(find.byType(Checkbox), findsOneWidget);
    }
    await tester.enterText(search, '%ff');
    await tester.pumpAndSettle();
    expect(find.text(invalid), findsOneWidget);
    await tester.enterText(search, 'bad%');
    await tester.pumpAndSettle();
    expect(find.text(truncated), findsOneWidget);
  });

  testWidgets(
    'history keeps comparison in reach and hides filtered selections',
    (tester) async {
      _device(tester, const [Locale('en')]);
      final first = _observedSnapshot();
      await _launch(
        tester,
        _MemoryRepository(
          preferences: {'onboarded': '1'},
          snapshots: [
            for (var index = 0; index < 20; index++)
              Snapshot.fromJson({
                ...first.toJson(),
                'id': 'check-$index',
                'detectedAt': first.detectedAt
                    .subtract(Duration(hours: index))
                    .toIso8601String(),
              }),
          ],
        ),
      );
      await _tap(tester, _navigation('History'));
      final checks = find.byType(Checkbox);
      final compare = find.widgetWithText(OutlinedButton, 'Compare');
      await _tap(tester, checks.first);
      expect(tester.widget<OutlinedButton>(compare).onPressed, isNull);
      await _tap(tester, checks.at(1));
      expect(checks.last.hitTestable(), findsNothing);
      expect(compare.hitTestable(), findsOneWidget);
      expect(tester.widget<OutlinedButton>(compare).onPressed, isNotNull);
      // The list may have recycled the search box while revealing the checks.
      final search = find.byKey(const Key('history-search'));
      await tester.scrollUntilVisible(
        search,
        -150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(search, 'other');
      await tester.pumpAndSettle();
      expect(compare, findsNothing);
      await _tap(tester, find.byTooltip('Clear search'));
      expect(compare.hitTestable(), findsOneWidget);
      await _tap(tester, find.byTooltip('Clear selection'));
      expect(compare, findsNothing);
      expect(tester.widgetList<Checkbox>(checks).any((c) => c.value!), isFalse);
    },
  );

  testWidgets(
    'history keeps the search and selection with a landscape keyboard',
    (tester) async {
      _device(tester, const [Locale('en')]);
      addTearDown(tester.view.resetViewInsets);
      final first = _observedSnapshot();
      await _launch(
        tester,
        _MemoryRepository(
          preferences: {'onboarded': '1'},
          snapshots: [_partialSnapshot(first), first],
        ),
      );
      await _tap(tester, _navigation('History'));
      final checks = find.byType(Checkbox);
      await _tap(tester, checks.first);
      await _tap(tester, checks.last);
      final search = find.byKey(const Key('history-search'));
      final compare = find.widgetWithText(OutlinedButton, 'Compare');
      await tester.enterText(search, 'example');
      await tester.pumpAndSettle();
      final field = tester.state<EditableTextState>(
        find.descendant(of: search, matching: find.byType(EditableText)),
      );
      expect(compare.hitTestable(), findsOneWidget);

      tester.view.physicalSize = const Size(568, 320);
      tester.view.viewInsets = const FakeViewPadding(bottom: 216);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(compare, findsNothing);
      expect(field.mounted, isTrue);
      expect(field.widget.focusNode.hasFocus, isTrue);
      expect(search.hitTestable(), findsOneWidget);

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, 'example');
      expect(compare.hitTestable(), findsOneWidget);
      expect(tester.widget<OutlinedButton>(compare).onPressed, isNotNull);
      expect(
        tester.widgetList<Checkbox>(checks).where((c) => c.value!),
        hasLength(2),
      );
    },
  );

  testWidgets('deleting a check clears a now unselectable comparison', (
    tester,
  ) async {
    _device(tester, const [Locale('zh')]);
    final first = _observedSnapshot();
    final repository = _MemoryRepository(
      preferences: {'onboarded': '1'},
      snapshots: [first, _partialSnapshot(first)],
    );
    await _launch(tester, repository);
    await _tap(tester, _navigation('历史'));
    final checks = find.byType(Checkbox);
    await _tap(tester, checks.first);
    await _tap(tester, checks.last);
    expect(find.byTooltip('取消选择'), findsOneWidget);
    await _tap(tester, find.byTooltip('删除').last);
    await _tap(tester, find.widgetWithText(CupertinoDialogAction, '删除'));
    expect((await repository.snapshots()).single.id, first.id);
    final survivor = tester.widget<Checkbox>(checks);
    expect(survivor.onChanged, isNull);
    expect(survivor.value, isFalse);
    expect(find.byTooltip('取消选择'), findsNothing);
  });

  testWidgets(
    'partial history separates unavailable fields from matching values',
    (tester) async {
      _device(tester, const [Locale('en')]);
      final before = _observedSnapshot();
      await _compareHistory(tester, before, _partialSnapshot(before));

      expect(
        find.text(
          'The comparable fields match. 7 fields could not be compared.',
        ),
        findsOneWidget,
      );
      expect(find.text('HTTP status · Unavailable'), findsNothing);
      await _tap(tester, find.text('Show unavailable fields'));
      expect(find.text('HTTP status · Unavailable'), findsOneWidget);
      expect(find.text('200'), findsOneWidget);
      expect(find.text('IPv4 · Unchanged'), findsNothing);
    },
  );

  testWidgets('comparison only counts observed differences in Chinese', (
    tester,
  ) async {
    _device(tester, const [Locale('zh')]);
    final before = _observedSnapshot();
    final after = Snapshot.fromJson({
      ..._partialSnapshot(before).toJson(),
      'ipv6': <String>[],
    });
    await _compareHistory(tester, before, after, chinese: true);
    expect(find.text('可比较的 2 项中有 1 项发生变化。另有 7 项不可比。'), findsOneWidget);
    expect(find.text('IPv6 · 移除'), findsOneWidget);
    expect(find.text('查看不可比字段'), findsOneWidget);
    expect(find.text('HTTP 状态码 · 不可比'), findsNothing);
  });

  testWidgets('a failed check without observations never reports a match', (
    tester,
  ) async {
    _device(tester, const [Locale('en')]);
    final before = Snapshot.fromJson({
      ..._observedSnapshot().toJson(),
      'ipv6': <String>[],
    });
    final after = Snapshot.fromJson({
      ..._partialSnapshot(before).toJson(),
      'status': 'failed',
      'dnsObserved': false,
      'ipv4': <String>[],
      'ipv6': <String>[],
    });
    await _compareHistory(tester, before, after);
    expect(find.text('No fields could be compared.'), findsOneWidget);
    expect(find.text('Show unavailable fields'), findsOneWidget);
    expect(find.text('Show unchanged fields'), findsNothing);
    await _tap(tester, find.text('Show unavailable fields'));
    expect(find.text('IPv6 · Unavailable'), findsOneWidget);
    // The first check completed DNS but returned no IPv6 address.
    expect(find.text('Absent'), findsOneWidget);
  });

  testWidgets('a failed copy can be retried without opening the share sheet', (
    tester,
  ) async {
    _device(tester, const [Locale('en')]);
    tester.view.physicalSize = const Size(320, 568);
    final snapshot = _observedSnapshot();
    final reports = _RecordingReportService();
    await _launch(
      tester,
      _MemoryRepository(preferences: {'onboarded': '1'}, snapshots: [snapshot]),
      reports: reports,
    );
    final writes = <String>[];
    _captureCopies(tester, (text) {
      writes.add(text);
      if (writes.length == 1) throw PlatformException(code: 'denied');
    });
    await _tap(tester, find.widgetWithText(ListTile, snapshot.url));
    final export = find.widgetWithText(OutlinedButton, 'Export report');
    await _tap(tester, export);
    expect(writes, isEmpty);
    await _tap(tester, _sheetText('Copy summary'));
    expect(find.text('Could not copy the summary. Try again.'), findsOneWidget);
    expect(find.text('Summary copied.'), findsNothing);
    await _tap(tester, export);
    await _tap(tester, _sheetText('Copy summary'));
    expect(find.text('Summary copied.'), findsOneWidget);
    expect(writes, hasLength(2));
    expect(writes.first, writes.last);
    expect(writes.last, contains('HTTP status 200'));
    expect(reports.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Chinese comparison copies the on-screen change summary', (
    tester,
  ) async {
    _device(tester, const [Locale('zh')]);
    final before = _observedSnapshot();
    final after = _partialSnapshot(before);
    await _compareHistory(tester, before, after, chinese: true);
    final writes = <String>[];
    _captureCopies(tester, writes.add);
    await _tap(tester, find.widgetWithText(FilledButton, '导出报告'));
    await _tap(tester, _sheetText('复制摘要'));
    expect(find.text('已复制摘要。'), findsOneWidget);
    final text = writes.single;
    expect(text, contains('较早快照'));
    expect(text, contains('较晚快照'));
    expect(text, contains('HTTP 状态码 200'));
    expect(text, contains('HTTP 状态码 未采集'));
    expect(text, contains('请求超时'));
    expect(text, contains('两次可比较的字段一致。另有 7 项不可比。'));
    expect(text, isNot(contains('192.0.2.33')));
    expect(text, isNot(contains('max-age')));
  });

  testWidgets(
    'dismissed export and reminder sheets reopen without side effects',
    (tester) async {
      _device(tester, const [Locale('en')]);
      final snapshot = _observedSnapshot();
      final repository = _MemoryRepository(
        preferences: {'onboarded': '1'},
        snapshots: [snapshot],
      );
      final reports = _RecordingReportService();
      final notifications = _RecordingReminderService();
      await _launch(
        tester,
        repository,
        reports: reports,
        notifications: notifications,
      );
      await _tap(tester, find.widgetWithText(ListTile, snapshot.url));

      final export = find.widgetWithText(OutlinedButton, 'Export report');
      await _tap(tester, export);
      expect(_sheetText('Share JSON'), findsOneWidget);
      await tester.tapAt(const Offset(14, 80));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoActionSheet), findsNothing);
      expect(reports.calls, isEmpty);

      await _tap(tester, export);
      await _tap(tester, _sheetText('Share JSON'));
      expect(reports.calls.single.id, snapshot.id);
      expect(reports.calls.single.pdf, isFalse);
      expect(reports.calls.single.origin, isNotNull);

      await _tap(tester, export);
      await _tap(tester, _sheetText('Share PDF'));
      expect(reports.calls, hasLength(2));
      expect(reports.calls.last.pdf, isTrue);

      final reminder = find.widgetWithText(
        OutlinedButton,
        'Set expiry reminder',
      );
      await tester.scrollUntilVisible(
        reminder,
        140,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await _tap(tester, reminder);
      expect(_sheetText('Set expiry reminder'), findsOneWidget);
      await _tap(tester, _sheetText('Cancel'));
      expect(notifications.calls, isEmpty);
      expect(repository.savedReminders, isEmpty);

      await _tap(tester, reminder);
      await _tap(tester, find.textContaining('7 days before'));
      expect(notifications.calls.single, repository.savedReminders.single.id);
      expect(repository.savedReminders.single.host, snapshot.host);
      expect(repository.savedReminders.single.leadDays, 7);
      expect(
        find.widgetWithText(OutlinedButton, 'Edit reminder'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}

void _captureCopies(WidgetTester tester, void Function(String) write) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      write(call.arguments['text'] as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

void _device(
  WidgetTester tester,
  List<Locale> locales, {
  Brightness brightness = Brightness.light,
}) {
  final dispatcher = tester.binding.platformDispatcher;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  dispatcher.localesTestValue = locales;
  dispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(dispatcher.clearLocalesTestValue);
  addTearDown(dispatcher.clearPlatformBrightnessTestValue);
}

Future<void> _launch(
  WidgetTester tester,
  _MemoryRepository repository, {
  String instance = 'launch',
  ReportService? reports,
  ReminderService? notifications,
}) async {
  await tester.pumpWidget(
    DdjfxApp(
      key: ValueKey(instance),
      repository: repository,
      reminderService: notifications,
      reportService: reports,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _compareHistory(
  WidgetTester tester,
  Snapshot before,
  Snapshot after, {
  bool chinese = false,
}) async {
  await _launch(
    tester,
    _MemoryRepository(
      preferences: {'onboarded': '1'},
      snapshots: [after, before],
    ),
  );
  await _tap(tester, _navigation(chinese ? '历史' : 'History'));
  await _tap(tester, find.byType(Checkbox).first);
  await _tap(tester, find.byType(Checkbox).last);
  await _tap(
    tester,
    find.widgetWithText(OutlinedButton, chinese ? '对比' : 'Compare'),
  );
}

Snapshot _partialSnapshot(Snapshot before) => Snapshot.fromJson({
  ...before.toJson(),
  'id': 'partial',
  'detectedAt': before.detectedAt
      .add(const Duration(minutes: 1))
      .toIso8601String(),
  'status': 'partial',
  'error': 'timeout',
  'statusCode': null,
  'durationMs': null,
  'finalUrl': null,
  'hops': [],
  'certificates': [],
  'headers': <String, dynamic>{},
});

Finder _navigation(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

Finder _sheetText(String label) => find.descendant(
  of: find.byType(CupertinoActionSheet),
  matching: find.text(label),
);

Brightness _brightness(WidgetTester tester, String label) =>
    Theme.of(tester.element(find.text(label))).brightness;

class _RecordingUrlLauncher extends UrlLauncherPlatform {
  _RecordingUrlLauncher({this.launches = true});

  final bool launches;
  final requests = <(String, PreferredLaunchMode)>[];

  @override
  Null get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    requests.add((url, options.mode));
    return launches;
  }
}

class _MemoryRepository extends LocalRepository {
  _MemoryRepository({
    Map<String, String>? preferences,
    List<Snapshot> snapshots = const [],
  }) : preferences = preferences ?? {},
       _snapshots = List.of(snapshots);

  final Map<String, String> preferences;
  final List<String> preferenceWrites = [];
  final List<Snapshot> _snapshots;
  final List<ReminderRecord> savedReminders = [];

  @override
  Future<String?> preference(String key) async => preferences[key];

  @override
  Future<void> setPreference(String key, String? value) async {
    preferenceWrites.add(key);
    if (value == null) {
      preferences.remove(key);
    } else {
      preferences[key] = value;
    }
  }

  @override
  Future<List<Snapshot>> snapshots() async => List.of(_snapshots);

  @override
  Future<void> deleteSnapshot(String id) async {
    _snapshots.removeWhere((item) => item.id == id);
  }

  @override
  Future<List<ReminderRecord>> reminders() async => List.of(savedReminders);

  @override
  Future<void> saveReminder(ReminderRecord reminder) async {
    savedReminders.add(reminder);
  }
}

class _RecordingReportService extends ReportService {
  final calls = <({String id, bool pdf, Rect? origin})>[];

  @override
  Future<void> share(
    List<Snapshot> snapshots, {
    required bool pdf,
    required bool chinese,
    List<SnapshotChange> changes = const [],
    Rect? origin,
  }) async {
    calls.add((id: snapshots.single.id, pdf: pdf, origin: origin));
  }
}

class _RecordingReminderService extends ReminderService {
  final calls = <int>[];

  @override
  Future<bool> schedule({
    required int id,
    required DateTime scheduledAt,
    required String title,
    required String body,
  }) async {
    calls.add(id);
    return true;
  }
}

Snapshot _observedSnapshot() {
  final now = DateTime.now().toUtc();
  const url = 'https://example.com/';
  const host = 'example.com';
  const headers = {
    'cache-control': ['max-age=300'],
  };
  return Snapshot(
    id: 'fixture',
    key: url,
    url: url,
    host: host,
    hasQuery: false,
    detectedAt: now,
    status: 'completed',
    error: null,
    statusCode: 200,
    durationMs: 95,
    finalUrl: url,
    ipv4: const ['192.0.2.33'],
    ipv6: const ['2001:db8::33'],
    dnsObserved: true,
    hops: const [
      Hop(
        url: url,
        statusCode: 200,
        durationMs: 95,
        location: null,
        headers: headers,
      ),
    ],
    certificates: [
      CertificateInfo(
        host: host,
        issuer: 'Example issuer',
        expiresAt: now.add(const Duration(days: 60)),
      ),
    ],
    headers: headers,
  );
}
