import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market_example/main.dart';

void main() {
  testWidgets('offline market navigation preserves the host note', (
    tester,
  ) async {
    await tester.pumpWidget(const MarketExampleApp());
    const note = '保留这条测试备注';
    await tester.enterText(find.byType(TextField), note);

    await tester.tap(find.text('离线行情'));
    await tester.pumpAndSettle();
    expect(find.text('离线行情'), findsOneWidget);
    expect(find.text('EURUSD'), findsOneWidget);

    await tester.tap(find.text('EURUSD'));
    await tester.pumpAndSettle();
    expect(find.text('欧元 / 美元'), findsOneWidget);

    final minutes = find.widgetWithText(ChoiceChip, '5 分钟');
    final hours = find.widgetWithText(ChoiceChip, '1 小时');
    final days = find.widgetWithText(ChoiceChip, '日线');
    final openingPrice = find.textContaining(RegExp(r'^开 '));
    expect(tester.widget<ChoiceChip>(minutes).selected, isTrue);
    final fiveMinuteOpen = tester.widget<Text>(openingPrice).data;

    await tester.tap(hours);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(hours).selected, isTrue);
    expect(tester.widget<ChoiceChip>(minutes).selected, isFalse);
    final hourlyOpen = tester.widget<Text>(openingPrice).data;
    expect(hourlyOpen, isNot(fiveMinuteOpen));

    await tester.tap(days);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(days).selected, isTrue);
    expect(tester.widget<ChoiceChip>(hours).selected, isFalse);
    expect(tester.widget<Text>(openingPrice).data, isNot(hourlyOpen));
    expect(tester.widget<Text>(openingPrice).data, isNot(fiveMinuteOpen));

    await tester.tap(minutes);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(minutes).selected, isTrue);
    expect(tester.widget<Text>(openingPrice).data, fiveMinuteOpen);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('离线行情'), findsOneWidget);
    expect(find.text('EURUSD'), findsOneWidget);
    expect(find.text('日线'), findsNothing);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('行情联调'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      note,
    );
  });
}
