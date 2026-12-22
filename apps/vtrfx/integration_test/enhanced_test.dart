// Run on a dedicated device via tools/check_enhanced.py. Synthetic media only.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:frame_ferry/main.dart' as app;
import 'package:frame_ferry/media.dart';
import 'package:frame_ferry/jobs.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    '1.1 real batch, audio, size, HDR controls and both playlist formats',
    (tester) async {
      const api = Native();
      final root = Directory((await api.call<String>('root'))!);
      final store = TempStore(root);
      final check = await Directory('${root.path}/Checks11')
          .create(recursive: true);
      Future<void> sync(String event, String reply) async {
        final flag = File('${check.path}/$reply');
        if (await flag.exists()) await flag.delete();
        final request = File('${check.path}/$event');
        await request.writeAsString('go');
        for (var i = 0; i < 200 && !await flag.exists(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        expect(await flag.exists(), isTrue, reason: reply);
        await request.delete();
      }

      await sync('ready', 'seeded');
      final h = File('${store.imports.path}/cases/sdr-dual.mp4');
      expect(await h.exists(), isTrue);
      // Simulate two newly selected videos, then run the actual queue UI and codecs.
      final list = BatchStore(store);
      Source file(String s) => Source(s, '${store.imports.path}/cases/$s');
      await list.save([
        BatchItem(file('sdr-dual.mp4')),
        BatchItem(file('short.mp4')),
      ]);
      Finder key(String name) => find.byKey(Key(name));
      Future<void> until(Finder target) async {
        for (var i = 0; i < 350; i++) {
          await tester.pump(const Duration(milliseconds: 120));
          if (target.evaluate().isNotEmpty) return;
          if (key('retry').evaluate().isNotEmpty ||
              key('retry0').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(
          target,
          findsWidgets,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((w) => w.data)
              .join(' '),
        );
      }

      Future<void> tap(Finder target) async {
        await until(target);
        await tester.ensureVisible(target.first);
        await tester.pump(const Duration(milliseconds: 370));
        await tester.tap(target.first);
        await tester.pump(const Duration(milliseconds: 460));
      }

      Future<void> hit(String name) => tap(key(name));
      Future<void> shot(String title) async {
        await tester.pump(const Duration(milliseconds: 350));
        final png = await binding.takeScreenshot(title);
        await File('${check.path}/$title.png').writeAsBytes(png);
        expect(tester.takeException(), isNull);
        debugPrint('Captured $title');
      }

      await app.main();
      await tester.pump(const Duration(seconds: 1));
      if (Platform.isAndroid) {
        await binding.convertFlutterSurfaceToImage();
        await tester.pump();
      }
      if (key('skip').evaluate().isNotEmpty) {
        await shot('intro');
        await hit('skip');
      }
      await until(find.text('sdr-dual.mp4'));
      await hit('settings');
      await hit('zh');
      await hit('back');
      await until(find.text('sdr-dual.mp4'));
      await shot('home');
      await hit('batch');
      await shot('queue');
      await hit('job0');
      await hit('audioTracks');
      await shot('audio');
      await hit('track1');
      await hit('compress');
      await hit('target');
      await tester.enterText(key('sizeEntry'), '0.30');
      await shot('size');
      await hit('sizeOK');
      await tester.ensureVisible(key('start'));
      await shot('options');
      await hit('start');
      await hit('runBatch');
      await until(key('saveBatch'));
      await shot('completed');
      final jobs = await list.load();
      expect(jobs.length, 2);
      expect(jobs.first.recipe.audioIndex, 1);
      expect(jobs.first.recipe.targetBytes, 300000);
      for (final job in jobs) {
        expect(job.output, isNotNull, reason: job.error);
        final info = await api.inspect(job.output!);
        expect(tracksOf(info).length, 1);
        debugPrint('Verified queue output $info');
      }
      await hit('job0');
      await until(key('save'));
      await shot('target-result');
      await hit('home');
      await hit('back');
      await until(find.text('hlg-dual.mp4'));
      await tap(find.text('hlg-dual.mp4'));
      await hit('compress');
      await until(key('toneMap'));
      await hit('toneMap');
      await tester.ensureVisible(key('start'));
      await shot('hdr');
      if (Platform.isIOS) {
        await hit('start');
        await until(key('save'));
        await shot('mapped');
        await hit('home');
      } else {
        await hit('back');
      }
      await until(key('all'));
      await hit('all');
      final master = find.text('master.m3u8');
      for (var i = 0; i < 6 && master.evaluate().isEmpty; i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -230));
        await tester.pumpAndSettle();
      }
      await tap(master.last);
      await hit('start');
      await until(key('save'));
      await shot('ts');
      await hit('back');
      await hit('quality');
      await tap(find.textContaining('370').last);
      await hit('start');
      await until(key('save'));
      await shot('fmp4');
      for (final f in await store.exports.list().toList()) {
        if (f is! File || !f.path.endsWith('.mp4')) continue;
        final info = await api.inspect(f.path);
        debugPrint('Verified ${f.uri.pathSegments.last} $info');
        if (f.path.contains('hlg-dual-H264')) expect(info['hdr'], false);
      }
      await sync('finished', 'saved');
    },
  );
}
