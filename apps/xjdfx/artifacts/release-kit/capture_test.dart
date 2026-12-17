// Run as integration_test/repair_test.dart in an isolated copy of XJDFX.
// The app reads synthetic repairs from a fresh, temporary instance of its own Store.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:xjdfx/main.dart' show Workshop;
import 'package:xjdfx/model.dart';
import 'package:xjdfx/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Future<void>.delayed(const Duration(seconds: 2));
  });
  for (final lang in ['en', 'zh']) {
    testWidgets('Repair tickets in $lang', (tester) async {
      final root = Directory.systemTemp.createTempSync('xjdfx-kit-');
      final store = Store.open(root);
      String l(String en, String zh) => lang == 'en' ? en : zh;
      store.configure({'language': lang, 'theme': 'light', 'onboarded': true});
      void ticket(
        String type,
        String model,
        String issue,
        String customer,
        int status,
        String item,
        int amount,
      ) {
        final row = store.save({
          'type': type,
          'model': model,
          'problem': issue,
          'customer': customer,
          'expectedAt': DateTime.now()
              .add(const Duration(days: 2))
              .toIso8601String(),
          'charges': [
            {'type': 'part', 'name': item, 'price': amount, 'quantity': 1},
            {
              'type': 'labor',
              'name': l('Installation', '安装工时'),
              'price': 6000,
              'quantity': 1,
            },
          ],
          'payments': [
            {'type': 'deposit', 'amount': 5000, 'paidAt': now()},
          ],
        });
        store.save({...row, 'status': status}, type: 'status');
      }

      ticket(
        'phone',
        l('Phone S', '手机 S'),
        l('Loose charging port', '充电口松动'),
        l('Jo', '小乔'),
        2,
        l('Charging port', '充电接口'),
        9800,
      );
      ticket(
        'tablet',
        l('Tablet Mini', '平板 Mini'),
        l('Cracked glass', '外屏破裂'),
        l('Ren', '小任'),
        3,
        l('Front glass', '外屏玻璃'),
        22000,
      );
      ticket(
        'computer',
        l('Notebook 14', '笔记本 14'),
        l('Sticky keys', '键盘按键卡顿'),
        l('Kai', '小凯'),
        5,
        l('Keyboard', '键盘'),
        18000,
      );
      final model = l('Phone Pro', '手机 Pro');
      ticket(
        'phone',
        model,
        l('Battery drains quickly', '电池耗电过快'),
        l('Lin', '小林'),
        4,
        l('Battery', '电池'),
        16000,
      );
      Future<void> snap(String scene) async {
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        final name = '$lang-$scene';
        final signal = File('${Directory.systemTemp.path}/xjdfx-preview-$name');
        signal.createSync();
        debugPrint('XJDFX-PREVIEW $name');
        for (int i = 0; i < 80 && signal.existsSync(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (signal.existsSync()) signal.deleteSync();
      }

      Future<void> tap(String label) async {
        final target = find.text(label).last;
        if (target.hitTestable().evaluate().isEmpty) {
          await Scrollable.ensureVisible(
            tester.element(target),
            alignment: .45,
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(Workshop(store: store));
      await snap('desk');
      await tap(model);
      await snap('detail');
      await tap(l('Costs', '费用'));
      await snap('costs');
      await tap(l('Preview quote', '预览报价单'));
      await snap('quote');
      await tap(l('Export or print', '导出与打印'));
      await snap('export');
      await tap(l('Cancel', '取消'));
      await tester.tap(find.byType(BackButton).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton).last);
      await tester.pumpAndSettle();
      await tap(l('Records', '记录'));
      store.configure({'theme': 'dark'});
      await snap('records');
      await tap(l('Settings', '设置'));
      await snap('settings');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      store.close();
      root.deleteSync(recursive: true);
      debugPrint('XJDFX-FINISH $lang');
    });
  }
}
