import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/link.dart' show LinkDelegate;
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:cocfx/main.dart';
import 'package:cocfx/store.dart';
import 'package:cocfx/entry.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('cocfx_ui');
    db = Store(Directory('${dir.path}/current'));
  });
  tearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });
  Future<void> start(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(const CoCFX());
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final f = find.text(label);
    if (f.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        f,
        240,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await t.ensureVisible(f.first);
    await t.pumpAndSettle();
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  Future<void> setup(WidgetTester t) async {
    await start(t);
    await tap(t, 'Set up your first checkpoint');
    final fields = find.byType(TextField);
    await t.enterText(fields.at(2), '0');
    await t.enterText(fields.at(3), '5');
    await tap(t, 'Save');
    expect(db.settings['onboarded'], true);
    expect(find.text('Fridge 1'), findsOneWidget);
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }

  testWidgets('privacy links follow the active app language at every entry', (
    t,
  ) async {
    final original = UrlLauncherPlatform.instance;
    final browser = _Browser();
    UrlLauncherPlatform.instance = browser;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    t.binding.platformDispatcher.localesTestValue = const [Locale('zh', 'TW')];
    addTearDown(t.binding.platformDispatcher.clearLocalesTestValue);
    await start(t);
    expect(browser.urls, isEmpty);
    await tap(t, '隐私政策');
    expect(browser.urls.single, 'https://cocfx.com/privacy.html?lang=zh');
    expect(db.settings['onboarded'], isNot(true));
    await tap(t, '跳过');
    await tap(t, '设置');
    db.configure({'language': 'en'});
    await t.pumpAndSettle();
    await tap(t, 'Privacy policy');
    expect(browser.urls.last, 'https://cocfx.com/privacy.html?lang=en');
    await tap(t, 'Help, privacy & about');
    await tap(t, 'Privacy policy');
    expect(browser.urls.last, 'https://cocfx.com/privacy.html?lang=en');
    expect(browser.urls, hasLength(3));
    await unmount(t);
  });

  testWidgets('privacy link remains available if a browser cannot launch', (
    t,
  ) async {
    final original = UrlLauncherPlatform.instance;
    final browser = _Browser()..available = false;
    UrlLauncherPlatform.instance = browser;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    String? copied;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await start(t);
    await tap(t, 'Privacy policy');
    expect(find.text('https://cocfx.com/privacy.html?lang=en'), findsOneWidget);
    await tap(t, 'Copy link');
    expect(copied, 'https://cocfx.com/privacy.html?lang=en');
    expect(find.byType(AlertDialog), findsNothing);
    browser.fail = true;
    db.configure({'language': 'zh'});
    await t.pumpAndSettle();
    await tap(t, '隐私政策');
    expect(find.text('https://cocfx.com/privacy.html?lang=zh'), findsOneWidget);
    await tap(t, '关闭');
    expect(find.text('跳过'), findsOneWidget);
    await unmount(t);
  });

  testWidgets(
    'skip survives process restart, replay dismisses, settings follow system',
    (t) async {
      expect(resolveLanguage(const Locale('zh', 'TW')).scriptCode, 'Hans');
      expect(resolveLanguage(const Locale('fr')).languageCode, 'en');
      await start(t);
      expect(db.settings.containsKey('language'), isFalse);
      expect(db.settings.containsKey('theme'), isFalse);
      await tap(t, 'Skip');
      await unmount(t);
      final root = db.root;
      db.dispose();
      db = Store(root);
      await start(t);
      expect(find.text('Skip'), findsNothing);
      await tap(t, 'Settings');
      await tap(t, 'Replay introduction');
      await tap(t, 'Back to settings');
      expect(db.settings['onboarded'], true);
      db.configure({'theme': 'dark', 'language': 'zh'});
      await t.pumpAndSettle();
      expect(find.text('设置'), findsWidgets);
      db.configure({'theme': null, 'language': null});
      await t.pumpAndSettle();
      expect(find.text('Settings'), findsWidgets);
      await unmount(t);
    },
  );
  testWidgets(
    'normal signed keypad, persistence after relaunch, undo and re-entry',
    (t) async {
      await setup(t);
      await tap(t, 'Fridge 1');
      await tap(t, '±');
      await tap(t, '2');
      await tap(t, '.');
      await tap(t, '8');
      expect(find.text('-2.8 °C'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await unmount(t);
      final root = db.root;
      db.dispose();
      db = Store(root);
      await start(t);
      await tap(t, 'Fridge 1');
      expect(find.text('Draft restored'), findsOneWidget);
      await tap(t, '±');
      await tap(t, 'Save reading');
      expect(find.byType(EntryPage), findsNothing);
      final today = DateTime.now();
      expect(db.records(today, today).single['value'], 2.8);
      await tap(t, 'Undo');
      expect(db.records(today, today), isEmpty);
      await unmount(t);
    },
  );
  testWidgets(
    'out-of-range original, defer, require action, resolve and preserve recheck',
    (t) async {
      await setup(t);
      await tap(t, 'Fridge 1');
      await tap(t, '8');
      await tap(t, 'Confirm & follow up');
      await tap(t, 'Save for later');
      expect(db.pending().length, 1);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      await tap(t, 'Fridge 1');
      await tap(t, 'Resolve');
      expect(db.pending().length, 1);
      await tap(t, 'Adjust equipment');
      await t.enterText(find.byType(TextField).at(1), '3.5');
      await tap(t, 'Resolve');
      final r = db.records(DateTime.now(), DateTime.now()).single;
      expect(r['value'], 8.0);
      expect(r['rechecks'].single['value'], 3.5);
      expect(db.pending(), isEmpty);
      expect(r['actions'].length, 1);
      await unmount(t);
    },
  );
  testWidgets('unsubmitted manual draft retains the original unit', (t) async {
    await setup(t);
    await t.tap(find.byTooltip('Quick log'));
    await t.pumpAndSettle();
    await tap(t, '4');
    await t.pageBack();
    await t.pumpAndSettle();
    db.put('point', {...db.points.single, 'unit': 'F'});
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Quick log'));
    await t.pumpAndSettle();
    expect(find.text('4 °C'), findsOneWidget);
    await tap(t, 'Save reading');
    expect(db.records(DateTime.now(), DateTime.now()).single['value'], 4);
    await unmount(t);
  });

  testWidgets(
    'resuming a scheduled draft after disabling and changing units retains the C reading',
    (t) async {
      await setup(t);
      await tap(t, 'Fridge 1');
      await tap(t, '4');
      await t.pageBack();
      await t.pumpAndSettle();
      db.put('point', {...db.points.single, 'enabled': false, 'unit': 'F'});
      db.put('point', {...db.points.single, 'enabled': true});
      await t.pumpAndSettle();
      await tap(t, 'Fridge 1');
      expect(find.text('4 °C'), findsOneWidget);
      await tap(t, 'Save reading');
      final r = db.records(DateTime.now(), DateTime.now()).single;
      expect(r['value'], 4);
      expect(r['point']['unit'], 'C');
      expect(find.text('4.0 °C'), findsOneWidget);
      await unmount(t);
    },
  );
  testWidgets(
    'missed tasks require actual measurement or a reason, no synthetic records',
    (t) async {
      await setup(t);
      final now = DateTime.now(),
          task = db.tasks(DateTime.now(), DateTime.now()).single;
      db.put('task', {...task, 'start': epoch - 120000, 'end': epoch - 60000});
      await t.pumpAndSettle();
      await tap(t, 'Fridge 1');
      await tap(t, 'Mark unavailable');
      await t.enterText(find.byType(EditableText), 'Offline');
      await tap(t, 'Save');
      expect(db.records(now, now), isEmpty);
      expect(db.tasks(now, now).single['unavailable'], 'Offline');
      await tap(t, 'Fridge 1');
      await tap(t, 'Reopen');
      await tap(t, 'Fridge 1');
      await tap(t, 'Add a late reading');
      await tap(t, '4');
      await tap(t, 'Save reading');
      expect(db.records(now, now), isEmpty);
      await tap(t, 'Set actual time');
      await tap(t, 'Done');
      await tap(t, 'Save reading');
      final r = db.forTask(task['id'])!;
      expect(r['late'], true);
      expect(r['entered'], greaterThan(r['measured']));
      await unmount(t);
    },
  );

  testWidgets('failed first-run write stays recoverable on a compact screen', (
    t,
  ) async {
    final root = db.root;
    db.dispose();
    db = _WriteFailure(root);
    await start(t);
    t.view.physicalSize = const Size(320, 568);
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpAndSettle();
    await tap(t, 'Skip');
    expect(db.settings.containsKey('onboarded'), false);
    expect(find.textContaining('Check free space'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    final setup = find.text('Set up your first checkpoint');
    await t.ensureVisible(setup);
    expect(t.getBottomLeft(setup).dy, lessThan(568));
    await unmount(t);
  });
}

class _Browser extends UrlLauncherPlatform {
  final urls = <String>[];
  bool available = true;
  bool fail = false;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    expect(options.mode, PreferredLaunchMode.externalApplication);
    urls.add(url);
    if (fail) throw PlatformException(code: 'unavailable');
    return available;
  }
}

class _WriteFailure extends Store {
  _WriteFailure(super.root);
  @override
  void configure(J changes) => throw const FileSystemException('test only');
}
