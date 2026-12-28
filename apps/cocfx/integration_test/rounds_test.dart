import 'dart:io';
import 'dart:isolate';

import 'package:cocfx/backup.dart';
import 'package:cocfx/entry.dart';
import 'package:flutter/services.dart';
import 'package:cocfx/main.dart' as app;
import 'package:cocfx/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

Future<void> _pack(Directory snapshot, Directory live, File zip) =>
    Isolate.run(() => packBackup(snapshot, live, zip));
Future<J> _unpack(File zip, Directory stage) =>
    Isolate.run(() => unpackBackup(zip, stage));
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'setup, quick checks, corrective action, reports and ZIP on mobile',
    (t) async {
      // Isolated fixtures. Never open or replace the product's database.
      final evidence = Directory(
        '${(await getApplicationSupportDirectory()).path}/RoundEvidence',
      )..createSync(recursive: true);
      // Match the application's private storage, with a fresh test-only root.
      // Android's Directory.systemTemp can refer to the runtime's code cache.
      final temp = evidence.parent.createTempSync('inspection-');
      addTearDown(() {
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });
      db = Store(Directory('${temp.path}/active'));
      db.configure({'language': 'zh', 'theme': 'light'});
      await t.pumpWidget(const app.CoCFX());
      await t.pumpAndSettle();
      if (Platform.isAndroid) {
        await binding.convertFlutterSurfaceToImage();
        await t.pump();
      }
      Future<void> shot(String name) async {
        await t.pumpAndSettle();
        await t.pump(const Duration(milliseconds: 300));
        final bytes = await binding.takeScreenshot(name);
        await File('${evidence.path}/$name.png').writeAsBytes(bytes);
        debugPrint('CoCFX screen $name');
      }

      Future<void> tap(String text) async {
        final f = find.text(text);
        if (f.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            f,
            220,
            scrollable: find.byType(Scrollable).first,
            maxScrolls: 12,
          );
        }
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      await shot('intro');
      await tap('建立第一个检查点');
      final fields = find.byType(TextField);
      await t.enterText(fields.at(0), '南岸咖啡');
      await t.enterText(fields.at(1), '吧台冷藏柜');
      await t.enterText(fields.at(2), '0');
      await t.enterText(fields.at(3), '5');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      await shot('point');
      await tap('保存');
      final J first = db.points.single;
      for (final (name, type, lo, hi) in [
        ('后厨冷冻柜', 'freezer', -24, -12),
        ('热饮保温台', 'hot', 60, 85),
      ]) {
        db.put('point', {
          ...first,
          'id': uid(),
          'name': name,
          'type': type,
          'low': lo,
          'high': hi,
        });
      }
      await shot('today');
      await tap('吧台冷藏柜');
      await tap('3');
      await tap('.');
      await tap('6');
      await shot('entry');
      await tap('保存记录');
      expect(db.records(DateTime.now(), DateTime.now()).single['value'], 3.6);
      await tap('后厨冷冻柜');
      await tap('±');
      await tap('8');
      await tap('确认读数，处理异常');
      await tap('先保存，稍后处理');
      expect(db.pending().length, 1);
      ScaffoldMessenger.of(t.element(find.byType(Scaffold).first))
          .clearSnackBars();
      await t.pumpAndSettle();
      await shot('pending');
      await tap('后厨冷冻柜');
      await tap('调整设备');
      await t.enterText(find.byType(TextField).at(1), '-16.2');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      await shot('follow');
      await tap('完成处理');
      expect(db.pending(), isEmpty);
      ScaffoldMessenger.of(t.element(find.byType(Scaffold).first))
          .clearSnackBars();
      await t.pumpAndSettle();
      await shot('logged');
      // Fixture uses the same worker and file layout as camera imports.
      final original = File('${temp.path}/fixture.png');
      original.writeAsBytesSync(
        (await rootBundle.load('assets/mark.png')).buffer.asUint8List(),
      );
      final filename = '${uid()}.jpg';
      await processPhoto(
        original.path,
        db.photo(filename).path,
        db.photo(filename, thumb: true).path,
      );
      if (Platform.isAndroid) {
        final cache = await (await getTemporaryDirectory()).createTemp(
          'picker-',
        );
        addTearDown(() => cache.delete(recursive: true));
        final copy = await original.copy('${cache.path}/picker.png');
        await discardPickerCopy(copy.path);
        expect(copy.existsSync(), isFalse);
        await discardPickerCopy(original.path);
        expect(original.existsSync(), isTrue);
      }
      final record = db.records(DateTime.now(), DateTime.now()).first;
      db.put('record', {
        ...record,
        'photos': [filename],
      });
      await tap('历史');
      await shot('history');
      await tap('报告');
      await shot('reports');
      await tap('照片（CSV 仅文件名）');
      for (final format in ['pdf', 'csv']) {
        await tap(format == 'pdf' ? '生成 PDF' : '导出 CSV');
        for (var i = 0; i < 100 && find.text('文件已生成').evaluate().isEmpty; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('文件已生成'), findsOneWidget);
        final out =
            Directory('${temp.path}/exports')
                    .listSync(recursive: true)
                    .singleWhere((e) => e.path.endsWith('.$format'))
                as File;
        await out.copy('${evidence.path}/sample.$format');
        await shot('export-$format');
        await t.tap(find.byType(BackButton).first);
        await t.pumpAndSettle();
      }
      await tap('设置');
      await shot('settings');
      await tap('重看引导');
      await tap('返回设置');
      await tap('今日');
      db.configure({'language': 'en', 'theme': 'dark'});
      await t.pumpAndSettle();
      await shot('dark');
      final snapshot = temp.createTempSync('snapshot'), live = db.root;
      db.snapshot(snapshot);
      final zip = File('${evidence.path}/sample.zip');
      await _pack(snapshot, live, zip);
      final stage = temp.createTempSync('import');
      final stats = await _unpack(zip, stage);
      expect(stats['photo'], 1);
      db.reset();
      db.replace(Directory('${stage.path}/verified'));
      expect(db.records(DateTime.now(), DateTime.now()).length, 2);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      db.dispose();
    },
  );
}
