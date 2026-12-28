// Isolated test entry point. Derived from integration_test/rounds_test.dart.
// Place a copy at integration_test/kit_test.dart in a disposable build tree.
import 'dart:io';

import 'package:cocfx/main.dart' as app;
import 'package:cocfx/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('CoCFX bilingual rounds', (t) async {
    final evidence = Directory(
      '${(await getApplicationSupportDirectory()).path}/RoundEvidence',
    )..createSync(recursive: true);
    for (final lang in ['en', 'zh']) {
      String l(String en, String zh) => lang == 'zh' ? zh : en;
      final temp = Directory.systemTemp.createTempSync('inspection');
      db = Store(Directory('${temp.path}/active'));
      db.configure({'language': lang, 'theme': 'light'});
      await t.pumpWidget(const app.CoCFX());
      await t.pumpAndSettle();
      if (Platform.isAndroid && lang == 'en') {
        await binding.convertFlutterSurfaceToImage();
        await t.pump();
      }
      Future<void> shot(String name) async {
        await t.pumpAndSettle();
        await t.pump(const Duration(milliseconds: 450));
        final bytes = await binding.takeScreenshot('$lang-$name');
        await File('${evidence.path}/$lang-$name.png')
            .writeAsBytes(bytes, flush: true);
        debugPrint('CoCFX screen $lang-$name');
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

      Future<void> clear() async {
        ScaffoldMessenger.of(t.element(find.byType(Scaffold).first))
            .clearSnackBars();
        await t.pumpAndSettle();
      }

      await tap(l('Set up your first checkpoint', '建立第一个检查点'));
      final fields = find.byType(TextField);
      final cafe = l('South Bank Café', '南岸咖啡');
      final fridge = l('Counter fridge', '吧台冷藏柜');
      final freezer = l('Kitchen freezer', '后厨冷冻柜');
      await t.enterText(fields.at(0), cafe);
      await t.enterText(fields.at(1), fridge);
      await t.enterText(fields.at(2), '0');
      await t.enterText(fields.at(3), '5');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      await shot('point');
      await tap(l('Save', '保存'));
      final J first = db.points.single;
      for (final (name, type, lo, hi) in [
        (freezer, 'freezer', -24, -12),
        (l('Hot drinks station', '热饮保温台'), 'hot', 60, 85),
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
      await tap(fridge);
      await tap('3');
      await tap('.');
      await tap('6');
      await shot('entry');
      await tap(l('Save reading', '保存记录'));
      expect(db.records(DateTime.now(), DateTime.now()).single['value'], 3.6);
      await clear();
      await tap(freezer);
      await tap('±');
      await tap('8');
      await tap(l('Confirm & follow up', '确认读数，处理异常'));
      await tap(l('Save for later', '先保存，稍后处理'));
      expect(db.pending().length, 1);
      await clear();
      await shot('pending');
      await tap(freezer);
      await tap(l('Adjust equipment', '调整设备'));
      await t.enterText(find.byType(TextField).at(1), '-16.2');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      await shot('follow');
      await tap(l('Resolve', '完成处理'));
      expect(db.pending(), isEmpty);
      await clear();
      await shot('logged');
      await tap(l('History', '历史'));
      await shot('history');
      await tap(l('Reports', '报告'));
      await shot('reports');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      db.dispose();
      temp.deleteSync(recursive: true);
    }
    await File('${evidence.path}/complete')
        .writeAsString('Both languages passed.');
  });
}
