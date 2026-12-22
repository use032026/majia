// Only run on a dedicated simulator seeded with the public, synthetic fixtures
// by tools/check_simulator.sh. This never touches the system media library.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:frame_ferry/main.dart' as app;
import 'package:frame_ferry/media.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('on-device video and HLS tasks through the real native channel', (
    tester,
  ) async {
    const api = Native();
    final root = Directory((await api.call<String>('root'))!);
    final store = TempStore(root);
    final evidence = await Directory('${root.path}/Checks')
        .create(recursive: true);
    final ready = File('${evidence.path}/ready');
    final seeded = File('${evidence.path}/seeded');
    for (final name in ['seeded', 'receive', 'sent', 'finished', 'saved']) {
      final flag = File('${evidence.path}/$name');
      if (await flag.exists()) await flag.delete();
    }
    await ready.writeAsString('waiting');
    for (var i = 0; i < 100 && !await seeded.exists(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    expect(
      await seeded.exists(),
      isTrue,
      reason: 'Use tools/check_simulator.sh with the dedicated simulator.',
    );
    await ready.delete();
    Finder key(String id) => find.byKey(Key(id));
    Future<void> until(Finder match) async {
      for (var i = 0; i < 350; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (match.evaluate().isNotEmpty) return;
        if (key('retry').evaluate().isNotEmpty) break;
      }
      expect(
        match,
        findsWidgets,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data)
            .join(', '),
      );
    }

    Future<void> tap(Finder f) async {
      await until(f);
      await tester.ensureVisible(f.first);
      await tester.pump(const Duration(milliseconds: 260));
      await tester.tap(f.first);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 400));
      final png = await binding.takeScreenshot(name);
      await File('${evidence.path}/$name.png').writeAsBytes(png);
      expect(tester.takeException(), isNull);
    }

    await app.main();
    await tester.pump(const Duration(seconds: 1));
    if (key('skip').evaluate().isNotEmpty) {
      await shot('onboarding');
      await tap(key('skip'));
    }
    await until(key('photos'));
    await shot('home');
    await tap(key('settings'));
    await tap(key('zh'));
    await tap(key('darkTheme'));
    await shot('theme');
    await tap(key('replay'));
    await tap(key('begin'));
    await tap(key('back'));
    await until(find.text('portrait-hevc.mp4'));
    await shot('recent');
    await tap(find.text('portrait-hevc.mp4'));
    await until(key('start'));
    await shot('inspect');
    await tap(key('start'));
    await until(key('save'));
    await shot('remux');
    await tap(key('back'));
    await tap(key('compress'));
    await tap(key('small'));
    await shot('options');
    await tap(key('start'));
    await until(key('save'));
    await shot('result');
    await tap(key('home'));
    await until(key('all'));
    await tap(key('settings'));
    await tap(key('lightTheme'));
    await tap(key('back'));
    await until(key('all'));
    await tap(key('all'));
    await tap(find.text('master.m3u8').last);
    await until(key('start'));
    await shot('playlist');
    await tap(key('start'));
    await until(key('save'));
    await shot('ts');
    await tap(key('back'));
    await tap(key('quality'));
    await shot('variants');
    await tap(find.textContaining('370').last);
    await until(key('start'));
    await tap(key('start'));
    await until(key('save'));
    await shot('fmp4');
    await tap(key('home'));
    await until(key('photos'));
    final out = await store.exports
        .list()
        .where((f) => f.path.endsWith('.mp4'))
        .toList();
    expect(out.length, greaterThanOrEqualTo(4));
    for (final file in out) {
      final data = await api.inspect(file.path);
      expect(data['duration'], greaterThan(0));
      debugPrint('Verified ${file.uri.pathSegments.last} $data');
    }
    await tap(key('settings'));
    await tap(key('system'));
    await tap(key('systemTheme'));
    await tap(key('back'));
    await shot('returning');
    Future<void> signal(String input, String output) async {
      await File('${evidence.path}/$input').writeAsString('go');
      final reply = File('${evidence.path}/$output');
      for (var i = 0; i < 100 && !await reply.exists(); i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(await reply.exists(), isTrue);
    }

    await tap(key('settings'));
    await signal('receive', 'sent');
    await tap(key('back'));
    await until(find.text('Incoming.mp4'));
    await until(key('start'));
    await shot('inbox');
    expect(await api.pick('inbox'), isNull);
    await signal('finished', 'saved');
  });
}
