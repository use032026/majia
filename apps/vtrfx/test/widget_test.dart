import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frame_ferry/main.dart';
import 'package:frame_ferry/media.dart';
import 'package:frame_ferry/preferences.dart';

class FakeNative extends Native {
  @override
  Future<Source?> pick(String op) async =>
      op == 'pickVideo' ? Source("${'录屏' * 35}.mp4", '/fixture.mp4') : null;
  @override
  Future<Fields> inspect(String path) async => {
    'codec': 'HEVC',
    'width': 1170,
    'height': 2532,
    'duration': 168.530,
    'bytes': 179200000,
    'pixel': 'yuvj420p',
    'audio': 'AAC 2ch',
  };
}

class FakeStore extends TempStore {
  FakeStore({this.empty = false}) : super(Directory('/unused'));
  final bool empty;
  @override
  Future<List<Source>> pending() async => [
    if (!empty) Source('fixture.mp4', '/fixture.mp4'),
  ];
}

class MultiTrackNative extends FakeNative {
  @override
  Future<Fields> inspectTrack(String path, int index) async => {
    ...await inspect(path),
    'hdr': true,
    'audioIndex': index,
    'audioTracks': [
      {'index': 0, 'label': 'eng · AAC 2ch', 'bitrate': 128000},
      {'index': 1, 'label': 'zho · AAC 2ch', 'bitrate': 96000},
    ],
  };
}

class FakePrefs extends Preferences {
  FakePrefs() : super(File('/unused'));
  bool fail = false;
  @override
  Future<void> change({String? locale, ThemeMode? mode, bool? seen}) async {
    if (fail) throw const FileSystemException();
    ready = seen ?? ready;
    appearance = mode ?? appearance;
    if (locale != null) language = locale == 'system' ? null : locale;
    notifyListeners();
  }
}

void main() {
  testWidgets('home waits for a selection and can share the chosen file', (
    tester,
  ) async {
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Native.channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'pickFile':
          return {'path': '/fixture.mp4'};
        case 'inspect':
          return FakeNative().inspect(call.arguments['path'] as String);
        case 'share':
          expect(call.arguments['path'], '/fixture.mp4');
          return true;
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(Native.channel, null));
    final prefs = FakePrefs()
      ..ready = true
      ..language = 'en';
    await tester.pumpWidget(
      FerryApp(
        prefs: prefs,
        store: FakeStore(empty: true),
        native: const Native(),
      ),
    );
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.text('From another app'), findsNothing);
    for (final id in ['photos', 'batch', 'files', 'link']) {
      expect(find.byKey(Key(id)), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('files')));
    await tester.pumpAndSettle();
    final share = find.text('Share original');
    await tester.ensureVisible(share);
    await tester.pumpAndSettle();
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(calls, ['pickFile', 'inspect', 'share']);
  });

  testWidgets(
    'enhanced input dialogs cancel and reopen, selected track, size, tone mapping and back',
    (tester) async {
      tester.view.physicalSize = const Size(340, 600);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final prefs = FakePrefs()
        ..ready = true
        ..language = 'en';
      await tester.pumpWidget(
        FerryApp(prefs: prefs, store: FakeStore(), native: MultiTrackNative()),
      );
      await tester.pumpAndSettle();
      Finder key(String id) => find.byKey(Key(id));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap(key('batch'));
      expect(key('pickBatch'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(key('photos'));
      await tap(key('audioTracks'));
      await tap(find.text('Cancel'));
      await tap(key('audioTracks'));
      await tap(key('track1'));
      expect(find.textContaining('zho'), findsOneWidget);
      await tap(key('compress'));
      expect(tester.widget<FilledButton>(key('start')).onPressed, isNull);
      await tap(key('toneMap'));
      await tap(key('target'));
      await tester.enterText(key('sizeEntry'), 'bad');
      await tap(key('sizeOK'));
      expect(key('sizeEntry'), findsOneWidget);
      await tap(find.text('Cancel'));
      await tap(key('target'));
      await tester.enterText(key('sizeEntry'), '0.1');
      await tap(key('sizeOK'));
      expect(tester.widget<FilledButton>(key('start')).onPressed, isNull);
      await tap(key('target'));
      await tester.enterText(key('sizeEntry'), '57.35');
      await tap(key('sizeOK'));
      expect(find.text('57.35 MB'), findsOneWidget);
      expect(tester.widget<FilledButton>(key('start')).onPressed, isNotNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('batch'), findsOneWidget);
    },
  );
  test('small size changes are not rounded to zero', () {
    expect(fileSize(36), '36 B');
    expect(fileSize(57350000), '57.35 MB');
    expect(fileSize(null), '—');
  });
  test('settings use system defaults, replay survives restart and reset removes overrides', () async {
    final dir = await Directory.systemTemp.createTemp('ff-prefs');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/prefs');
    final prefs = Preferences(file);
    await prefs.load();
    expect(prefs.ready, false);
    expect(prefs.language, isNull);
    expect(prefs.appearance, ThemeMode.system);
    await prefs.change(seen: true, mode: ThemeMode.dark, locale: 'zh');
    final next = Preferences(file);
    await next.load();
    expect(next.ready, true);
    expect(next.language, 'zh');
    expect(next.appearance, ThemeMode.dark);
    await next.change(mode: ThemeMode.system, locale: 'system');
    expect(await file.readAsString(), '{"seen":true}');
    expect(Preferences.match(const Locale('zh', 'HK')).scriptCode, 'Hans');
    expect(Preferences.match(const Locale('fr')).languageCode, 'en');
  });
  test(
    'accept only direct HTTPS playlist addresses; never use query as label',
    () {
      expect(
        Source.link('https://media.example/a.m3u8?t=1').name,
        'media.example',
      );
      for (final raw in [
        'http://x/a.m3u8',
        'https:x/a.m3u8',
        'https://user:p@example.com/a.m3u8',
        'https://x/index.html',
      ]) {
        expect(() => Source.link(raw), throwsFormatException);
      }
    },
  );
  test(
    'ignore partial tasks, keep originals and links outside work directories',
    () async {
      final root = await Directory.systemTemp.createTemp('ff-store');
      addTearDown(() => root.delete(recursive: true));
      final store = TempStore(root);
      final out = await store.destination('one.mp4');
      final original = File('${root.path}/private.mp4');
      await original.writeAsString('original');
      await File(out).writeAsString('ready');
      await File('$out.pending.mp4').writeAsString('partial');
      await Link('${store.exports.path}/link').create(original.path);
      expect((await store.pending()).single.location, out);
      const id = '6CE67D6F-8E32-441E-9FD8-E741F0070E9A';
      final stage = await Directory('${store.exports.path}/.stage-$id')
          .create();
      final interrupted = await Directory('${store.imports.path}/.$id')
          .create(recursive: true);
      await store.pruneInterrupted();
      expect(await interrupted.exists(), isFalse);
      expect(await stage.exists(), isFalse);
      expect(await File('$out.pending.mp4').exists(), isFalse);
      expect(await File(out).exists(), isTrue);
      await store.clean();
      expect(await original.readAsString(), 'original');
      expect(await File(out).exists(), false);
    },
  );
  for (final locale in ['zh', 'en']) {
    testWidgets(
      '$locale onboarding, preference replay, alert dismiss, reopen and small-screen end',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(bottom: 24);
        tester.view.viewPadding = const FakeViewPadding(bottom: 24);
        tester.platformDispatcher.localeTestValue = Locale(locale);
        tester.platformDispatcher.localesTestValue = [Locale(locale)];
        tester.platformDispatcher.textScaleFactorTestValue = 1.25;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final prefs = FakePrefs();
        final app = FerryApp(
          prefs: prefs,
          store: FakeStore(),
          native: FakeNative(),
        );
        await tester.pumpWidget(app);
        await tester.pumpAndSettle();
        Finder key(String name) => find.byKey(Key(name));
        Future<void> hit(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          await tester.tap(f);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        prefs.fail = true;
        await hit(key('skip'));
        expect(key('begin'), findsOneWidget);
        prefs.fail = false;
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await hit(key(locale == 'en' ? 'begin' : 'skip'));
        expect(prefs.ready, isTrue);
        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
          'VTRFX',
        );
        expect(find.text('VTRFX'), findsOneWidget);
        await hit(key('settings'));
        await hit(key('darkTheme'));
        await hit(key('replay'));
        await hit(key('begin'));
        expect(key('replay'), findsOneWidget);
        await hit(key('back'));
        for (var i = 0; i < 2; i++) {
          await hit(key('link'));
          await tester.enterText(key('input'), 'http://invalid');
          await hit(find.text(locale == 'en' ? 'Next' : '下一步'));
          expect(key('input'), findsOneWidget);
          await hit(find.text(locale == 'en' ? 'Cancel' : '取消'));
        }
        await hit(key('photos'));
        await hit(key('compress'));
        await hit(key('small'));
        await tester.ensureVisible(key('start'));
        await tester.pumpAndSettle();
        expect(tester.getBottomRight(key('start')).dy, lessThanOrEqualTo(544));
        await hit(key('back'));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(app);
        await tester.pumpAndSettle();
        expect(key('photos'), findsOneWidget);
      },
    );
  }
}
