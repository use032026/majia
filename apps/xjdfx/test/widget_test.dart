import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoActionSheet;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:xjdfx/editor.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:xjdfx/home.dart';
import 'package:xjdfx/main.dart';
import 'package:xjdfx/model.dart';
import 'package:xjdfx/settings.dart';
import 'package:xjdfx/store.dart';
import 'package:xjdfx/ui.dart';
import 'package:xjdfx/welcome.dart';

void main() {
  late Directory root;
  late Store store;
  setUp(() {
    root = Directory.systemTemp.createTempSync('xjdfx_ui_');
    store = Store.open(root);
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> launch(WidgetTester tester, {bool reopen = false}) async {
    if (reopen) {
      await finish(tester);
      store.close();
      store = Store.open(root);
    }
    await tester.pumpWidget(Workshop(store: store));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    if (target.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(target), alignment: .48);
      await tester.pumpAndSettle();
    }
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> settings(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
  }

  Future<void> scrollTo(WidgetTester tester, String label) async {
    await tester.scrollUntilVisible(
      find.text(label),
      250,
      scrollable: find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Policy links follow the current app language on every screen', (
    tester,
  ) async {
    final platform = tester.platformDispatcher;
    platform.localesTestValue = const [Locale('zh', 'CN')];
    addTearDown(platform.clearLocalesTestValue);
    final messenger = tester.binding.defaultBinaryMessenger;
    final requests = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'openPrivacyPolicy') return false;
      requests.add(call.arguments);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await launch(tester);
    expect(requests, isEmpty);
    await press(tester, '隐私政策');
    expect(store.settings, isEmpty);
    await press(tester, '跳过');
    await settings(tester);
    await scrollTo(tester, '语言');
    await press(tester, '语言');
    await press(tester, 'English');
    await scrollTo(tester, 'Privacy policy');
    await press(tester, 'Privacy policy');
    await press(tester, 'Free use & privacy');
    await press(tester, 'Privacy policy');
    expect(requests, [
      {'url': 'https://xdjfx1.com/privacy.html?lang=zh'},
      {'url': 'https://xdjfx1.com/privacy.html?lang=en'},
      {'url': 'https://xdjfx1.com/privacy.html?lang=en'},
    ]);
    await finish(tester);
  });

  testWidgets(
    'A missing browser leaves a selectable link and onboarding intact',
    (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('de')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => false);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await launch(tester);
      await press(tester, 'Privacy policy');
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        'https://xdjfx1.com/privacy.html?lang=en',
      );
      await press(tester, 'Close');
      expect(find.byType(Welcome), findsOneWidget);
      expect(store.settings, isEmpty);
      await finish(tester);
    },
  );

  testWidgets('Clearing a ticket search keeps the desk filter and vice versa', (
    tester,
  ) async {
    store.configure({'onboarded': true, 'language': 'en'});
    final repair = store.save({'type': 'phone', 'problem': 'Screen repair'});
    store.save({...repair, 'status': 4});
    store.save({'type': 'phone', 'problem': 'Battery check'});
    await launch(tester);
    await tester.tap(find.text('Repairing').first);
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    await tester.enterText(field, 'screen');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.clear));
    await tester.pumpAndSettle();
    expect(find.text('Screen repair'), findsOneWidget);
    expect(find.text('Battery check'), findsNothing);
    await tester.enterText(field, 'battery');
    await tester.pumpAndSettle();
    expect(find.text('No matching records'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.filter_alt_off_outlined));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, 'battery');
    expect(find.text('Battery check'), findsOneWidget);
    expect(find.text('Screen repair'), findsNothing);
    await finish(tester);
  });

  testWidgets('Due today preserves search and status when switching scopes', (
    tester,
  ) async {
    // Keep all five cards mounted when the paged list is unfiltered.
    tester.view.physicalSize = const Size(800, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    store.configure({'onboarded': true, 'language': 'en'});
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    void repair(String problem, DateTime due, {bool archived = false}) {
      final row = store.save({
        'type': 'phone',
        'problem': problem,
        'expectedAt': due.toIso8601String(),
      });
      store.save({...row, 'status': 4, 'archived': archived});
    }

    repair('Screen today', today);
    repair('Screen next', tomorrow);
    repair('Screen archived', today, archived: true);
    repair('Screen late', today.subtract(const Duration(hours: 1)));
    store.save({
      'type': 'phone',
      'problem': 'Screen received',
      'expectedAt': today.toIso8601String(),
    });
    await launch(tester);
    await press(tester, 'Due today 2');
    expect(find.text('Screen next'), findsNothing);
    expect(find.text('Screen late'), findsNothing);
    expect(find.text('Screen archived'), findsNothing);
    expect(find.text('Screen today'), findsOneWidget);
    expect(find.textContaining('Overdue · '), findsWidgets);

    final field = find.byType(TextField);
    await tester.enterText(field, 'screen');
    await tester.pumpAndSettle();
    await press(tester, 'Status');
    await press(tester, 'Repairing');
    expect(find.text('Screen received'), findsNothing);
    await press(tester, 'Overdue');
    expect(find.text('Screen late'), findsOneWidget);
    expect(find.text('Screen received'), findsNothing);
    await press(tester, 'Archived');
    expect(find.text('Screen archived'), findsOneWidget);
    expect(find.text('Screen late'), findsNothing);
    await press(tester, 'Due today');
    expect(find.text('Screen today'), findsOneWidget);
    expect(find.text('Screen received'), findsNothing);
    expect(find.text('Screen archived'), findsNothing);
    await press(tester, 'Due today');
    expect(find.text('Screen next'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.filter_alt_off_outlined));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, 'screen');
    expect(find.text('Screen received'), findsOneWidget);
    await finish(tester);
  });

  testWidgets(
    'Due today and due sorting show the expected date on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      store.configure({'onboarded': true, 'language': 'zh', 'font': 'large'});
      final now = DateTime.now();
      final last = DateTime(
        now.year,
        now.month,
        now.day + 1,
      ).subtract(const Duration(microseconds: 1)).toIso8601String();
      store.save({'type': 'phone', 'problem': '屏幕闪烁', 'expectedAt': last});
      store.save({'type': 'phone', 'problem': '触控失灵'});
      await launch(tester);
      await press(tester, '今日到期 1');
      final due = '预计完成 · ${dateLabel(last, time: true)}';
      expect(find.text(due), findsOneWidget);
      expect(find.text('触控失灵'), findsNothing);
      await tester.tap(find.byIcon(Icons.filter_alt_off_outlined));
      await tester.pumpAndSettle();
      await press(tester, '最近更新');
      await press(tester, '预计完成');
      expect(find.text(due), findsOneWidget);
      await tester.ensureVisible(find.text('未设预计时间'));
      await tester.pumpAndSettle();
      expect(find.text('未设预计时间').hitTestable(), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets('Each records tab keeps its own search and empty-state action', (
    tester,
  ) async {
    store.configure({'onboarded': true, 'language': 'en'});
    store.save({'type': 'phone', 'problem': 'No power'});
    await launch(tester);
    await press(tester, 'Overdue 0');
    final field = find.byType(TextField);
    String query() => tester.widget<TextField>(field).controller!.text;
    await tester.enterText(field, 'power');
    await tester.pumpAndSettle();
    await press(tester, 'Clients');
    expect(query(), isEmpty);
    expect(find.text('Add record'), findsOneWidget);
    await tester.enterText(field, 'Alice');
    await tester.pumpAndSettle();
    await press(tester, 'Devices');
    expect(query(), isEmpty);
    await tester.enterText(field, 'tablet');
    await tester.pumpAndSettle();
    await press(tester, 'Clients');
    expect(query(), 'Alice');
    await press(tester, 'Clear search');
    expect(query(), isEmpty);
    await press(tester, 'Tickets');
    expect(query(), 'power');
    expect(find.text('No power'), findsNothing);
    await press(tester, 'Clear search and filters');
    expect(query(), isEmpty);
    expect(find.text('No power'), findsOneWidget);
    await press(tester, 'Devices');
    expect(query(), 'tablet');
    await finish(tester);
  });

  testWidgets('Locked scanner route does not mount a camera', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: AppPrivacy(locked: true, child: ScannerPage())),
    );
    expect(find.byType(MobileScanner, skipOffstage: false), findsNothing);
    await finish(tester);
  });

  testWidgets(
    'Disabling the lock after device authentication clears the overlay',
    (tester) async {
      store.configure({'onboarded': true, 'lock': true});
      await launch(tester);
      expect(find.text('Unlock XJDFX'), findsOneWidget);
      store.configure({'lock': false});
      await tester.pumpAndSettle();
      expect(find.byType(Home), findsOneWidget);
      expect(find.text('Unlock XJDFX'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'First-run write failure stays on the introduction and can retry',
    (tester) async {
      await launch(tester);
      // Simulate a failed settings write on this test's isolated database.
      final db = sqlite3.open('${root.path}/xjdfx.sqlite');
      try {
        db.execute("""
          CREATE TRIGGER fail_onboarding BEFORE INSERT ON meta
          WHEN NEW.key = 'settings'
          BEGIN SELECT RAISE(ABORT, 'write failed'); END;
        """);
        await press(tester, 'Get started');
        expect(find.byType(Welcome), findsOneWidget);
        expect(find.textContaining('Could not save'), findsOneWidget);
        expect(store.settings, isEmpty);
        db.execute('DROP TRIGGER fail_onboarding');
      } finally {
        db.dispose();
      }
      await press(tester, 'Get started');
      expect(store.settings.flag('onboarded'), isTrue);
      expect(find.byType(Home), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets('Skip survives restart, replay can be backed out and completed', (
    tester,
  ) async {
    await launch(tester);
    expect(store.settings, isEmpty);
    expect(find.byType(Welcome), findsOneWidget);
    await press(tester, 'Skip');
    expect(store.settings.flag('onboarded'), isTrue);
    await launch(tester, reopen: true);
    expect(find.byType(Home), findsOneWidget);
    expect(store.find(), isEmpty);
    await settings(tester);
    await scrollTo(tester, 'View introduction');
    await press(tester, 'View introduction');
    expect(find.byType(Welcome), findsOneWidget);
    expect(find.text('Skip'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    await press(tester, 'View introduction');
    await press(tester, 'Done');
    expect(store.settings.flag('onboarded'), isTrue);
    expect(find.byType(SettingsPage), findsOneWidget);
    await finish(tester);
  });

  testWidgets(
    'Completion on a compact dark display follows Chinese locale and large text',
    (tester) async {
      final platform = tester.platformDispatcher;
      platform.localesTestValue = const [
        Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
          countryCode: 'TW',
        ),
      ];
      platform.platformBrightnessTestValue = Brightness.dark;
      platform.textScaleFactorTestValue = 1.6;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(platform.clearLocalesTestValue);
      addTearDown(platform.clearTextScaleFactorTestValue);
      addTearDown(platform.clearPlatformBrightnessTestValue);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await launch(tester);
      final c = tester.element(find.byType(Welcome));
      expect(Localizations.localeOf(c).scriptCode, 'Hans');
      expect(Theme.of(c).brightness, Brightness.dark);
      expect(MediaQuery.textScalerOf(c).scale(10), 16);
      expect(find.text('进入工作台').hitTestable(), findsOneWidget);
      await press(tester, '进入工作台');
      await launch(tester, reopen: true);
      expect(find.byKey(const Key('new-ticket')).hitTestable(), findsOneWidget);
      expect(store.settings, {'onboarded': true});
      await finish(tester);
    },
  );

  testWidgets(
    'Unsupported languages fall back to English, overrides persist and can return to system',
    (tester) async {
      final platform = tester.platformDispatcher;
      platform.localesTestValue = const [Locale('de', 'DE')];
      platform.platformBrightnessTestValue = Brightness.light;
      addTearDown(platform.clearLocalesTestValue);
      addTearDown(platform.clearPlatformBrightnessTestValue);
      await launch(tester);
      expect(find.text('Get started'), findsOneWidget);
      await press(tester, 'Get started');
      await settings(tester);
      await scrollTo(tester, 'Appearance');
      await press(tester, 'Appearance');
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoActionSheet), findsNothing);
      expect(store.settings.containsKey('theme'), isFalse);
      await press(tester, 'Appearance');
      await press(tester, 'Dark');
      await press(tester, 'Language');
      await press(tester, '简体中文');
      expect(store.settings.s('theme'), 'dark');
      expect(store.settings.s('language'), 'zh');
      await launch(tester, reopen: true);
      expect(find.text('新建接机单'), findsOneWidget);
      expect(
        Theme.of(tester.element(find.byType(Home))).brightness,
        Brightness.dark,
      );
      await settings(tester);
      await scrollTo(tester, '外观');
      await press(tester, '外观');
      await press(tester, '跟随系统');
      await press(tester, '语言');
      await press(tester, '跟随系统');
      expect(store.settings, {'onboarded': true});
      expect(
        Theme.of(tester.element(find.byType(Home))).brightness,
        Brightness.light,
      );
      expect(find.text('Language'), findsOneWidget);
      platform.platformBrightnessTestValue = Brightness.dark;
      platform.localesTestValue = const [Locale('zh', 'CN')];
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(Home))).brightness,
        Brightness.dark,
      );
      expect(find.text('语言'), findsOneWidget);
      expect(store.settings, {'onboarded': true});
      await finish(tester);
    },
  );

  testWidgets(
    'Keyboard and prefix dialog cancel cleanly and reopen without stale input',
    (tester) async {
      store.configure({'onboarded': true});
      await launch(tester);
      await settings(tester);
      await press(tester, 'Ticket prefix');
      await tester.enterText(find.byType(TextFormField), 'unsaved');
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await press(tester, 'Cancel');
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(store.settings.containsKey('prefix'), isFalse);
      await press(tester, 'Ticket prefix');
      expect(find.text('unsaved'), findsNothing);
      await tester.enterText(find.byType(TextFormField), 'FIX-');
      await press(tester, 'Save');
      expect(store.settings.s('prefix'), 'FIX-');
      await finish(tester);
    },
  );

  testWidgets(
    'A system interruption preserves input but backgrounding locks the app',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'unlock',
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      store.configure({'onboarded': true, 'lock': true});
      await launch(tester);
      await press(tester, 'Unlock XJDFX');
      await settings(tester);
      await press(tester, 'Shop profile');
      await tester.enterText(find.byType(TextFormField).first, 'Repair desk');

      final transition = tester.binding.handleAppLifecycleStateChanged;
      transition(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.text('Repair desk'), findsOneWidget);
      transition(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('Repair desk'), findsOneWidget);
      expect(find.text('Unlock XJDFX'), findsNothing);

      transition(AppLifecycleState.inactive);
      transition(AppLifecycleState.hidden);
      transition(AppLifecycleState.paused);
      transition(AppLifecycleState.hidden);
      transition(AppLifecycleState.inactive);
      transition(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Unlock XJDFX'), findsOneWidget);
      expect(find.byType(ShopPage), findsNothing);
      expect(find.text('Repair desk'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'Delayed authentication from before background cannot unlock a new session',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final first = Completer<bool>();
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'unlock') return false;
        calls++;
        if (calls == 1) return first.future;
        return calls >= 3;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      store.configure({'onboarded': true, 'lock': true});
      await launch(tester);
      expect(find.byType(Home), findsNothing);
      await press(tester, 'Unlock XJDFX');
      expect(calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      first.complete(true);
      await tester.pumpAndSettle();
      expect(find.byType(Home), findsNothing);
      await press(tester, 'Unlock XJDFX');
      expect(calls, 2);
      expect(find.byType(Home), findsNothing);
      await press(tester, 'Unlock XJDFX');
      expect(find.byType(Home), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byType(Home), findsNothing);
      expect(find.text('Unlock XJDFX'), findsOneWidget);
      await finish(tester);
    },
  );
}
