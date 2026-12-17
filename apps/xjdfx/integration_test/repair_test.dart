import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:xjdfx/main.dart';
import 'package:xjdfx/media/render.dart';
import 'package:xjdfx/media/slip.dart';
import 'package:xjdfx/receipt.dart';
import 'package:xjdfx/model.dart';
import 'package:xjdfx/store.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Let the iOS scene report its initial accessibility state before Flutter
  // Test snapshots the count of outstanding semantics handles.
  setUpAll(() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    debugPrint(
      'Initial native semantics: ${binding.platformDispatcher.semanticsEnabled}',
    );
  });
  testWidgets('Intake, draft recovery, handover and document preview', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('repair-smoke');
    final store = Store.open(root);
    store.configure({'language': 'zh'});
    await tester.pumpWidget(Workshop(store: store));
    await tester.pumpAndSettle();
    Future<void> snap(String scene) async {
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final signal = File('${Directory.systemTemp.path}/xjdfx-preview-$scene');
      signal.createSync();
      debugPrint('XJDFX-PREVIEW $scene');
      for (int i = 0; i < 40 && signal.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (signal.existsSync()) signal.deleteSync();
    }

    Future<void> tap(Finder finder) async {
      final x = finder.last;
      if (x.hitTestable().evaluate().isEmpty) {
        await Scrollable.ensureVisible(tester.element(x), alignment: .45);
        await tester.pumpAndSettle();
      }
      await tester.tap(x);
      await tester.pumpAndSettle();
    }

    Future<void> text(String k, String v) async {
      final x = find.byKey(ValueKey(k));
      await Scrollable.ensureVisible(tester.element(x), alignment: .4);
      await tester.enterText(x, v);
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
    }

    await snap('onboarding');
    await tap(find.text('进入工作台'));
    await snap('desk-empty');
    await tap(find.byKey(const Key('new-ticket')));
    await tap(find.byKey(const Key('save-ticket')));
    await snap('intake-validation');
    await tap(find.text('手机'));
    await text('field-brand', 'Apple');
    await text('field-model', 'iPhone 15');
    await tap(find.text('碎屏'));
    await snap('intake');
    await tap(find.byIcon(Icons.close_rounded));
    expect(store.draft?.s('problem'), '碎屏');
    await snap('draft');
    await tap(find.text('继续填写草稿'));
    await text('field-customer', '林女士');
    await text('field-phone', '13800000001');
    await text('field-_estimate', '580.00');
    await text('field-_deposit', '100');
    await snap('fees-entry');
    await tap(find.byKey(const Key('save-ticket')));
    expect(store.draft, isNull);
    final ticket = store.find().single;
    expect(due(ticket), 48000);
    await snap('detail');
    await tap(find.text('开始检测'));
    await tap(find.text('费用'));
    await snap('costs');
    await tap(find.text('检测中'));
    await snap('status');
    await tap(find.text('已交付'));
    await text('ticket-warranty', '屏幕保修 90 天');
    await tap(find.text('确认交付'));
    await tap(find.text('确认'));
    expect(store.find().single.i('status'), 6);
    await tap(find.text('查看交付单'));
    await snap('receipt');
    for (final pdf in [true, false]) {
      final c = tester.element(find.byType(ReceiptPage));
      final lines = receiptLines(
        c,
        store.find().single,
        store.settings,
        kind: 2,
        issuedAt: now(),
      );
      final output = await SlipRenderer(
        directory: store.media,
        asPdf: pdf,
        progress: (_) {},
      ).render(lines);
      expect(output.length, greaterThan(1000));
      File('${Directory.systemTemp.path}/xjdfx-sample.${pdf ? 'pdf' : 'png'}')
          .writeAsBytesSync(output);
    }
    await tap(find.text('导出与打印'));
    await snap('export');
    await tap(find.text('取消'));
    await tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await snap('desk');
    await tap(find.text('记录'));
    await textSearch(tester, '林女士');
    expect(find.text('Apple iPhone 15'), findsWidgets);
    await snap('records');
    await tap(find.text('设置'));
    await snap('settings');
    store.configure({'theme': 'dark', 'language': 'en', 'font': 'large'});
    await snap('settings-en-dark');
    await tap(find.text('Desk'));
    await snap('desk-en-dark');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    store.close();
    root.deleteSync(recursive: true);
    debugPrint('XJDFX-FINISH');
  });
}

Future<void> textSearch(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pumpAndSettle();
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}
