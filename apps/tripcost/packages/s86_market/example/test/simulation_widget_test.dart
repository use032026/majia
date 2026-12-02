import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/s86_market.dart';
import 'package:s86_market_example/main.dart';
import 'package:s86_market_example/simulation_session.dart';

void main() {
  testWidgets('standalone host runs both local trading account lifecycles', (
    tester,
  ) async {
    final session = SimulationExampleSession(_MemoryFixtureStore());
    await tester.pumpWidget(MarketExampleApp(createSimulation: () => session));
    await tester.enterText(find.byType(TextField), '宿主备注');
    await tester.tap(find.text('模拟交易'));
    await tester.pumpAndSettle();

    for (final account in S86SimAccount.values) {
      final platform = find.text(account.platform);
      await tester.scrollUntilVisible(platform, -240);
      await _tap(tester, platform);
      expect(session.controller.account, account);
      expect(session.controller.portfolio.positions, isEmpty);
      expect(session.controller.portfolio.pending, isEmpty);

      await _tap(tester, find.text('新建挂单'));
      await _tap(tester, find.text('提交模拟操作'));
      final pending = session.controller.portfolio.pending.single;
      expect(session.controller.portfolio.positions, isEmpty);

      await _tap(tester, find.byTooltip('操作 ${pending.id}'));
      await _tap(tester, find.text('修改挂单'));
      await tester.enterText(
        find.byWidgetPredicate(
          (widget) =>
              widget is TextField && widget.decoration?.labelText == '挂单价格',
        ),
        '1.07900',
      );
      await _tap(tester, find.text('提交模拟操作'));
      expect(session.controller.portfolio.pending.single.price, '1.07900');

      await _tap(tester, find.byTooltip('操作 ${pending.id}'));
      await _tap(tester, find.text('撤单'));
      await _tap(tester, find.text('提交模拟操作'));
      expect(session.controller.portfolio.pending, isEmpty);
      expect(
        session.controller.portfolio.history.any((row) => row.id == pending.id),
        isTrue,
      );

      await _tap(tester, find.text('市价下单'));
      await _tap(tester, find.text('提交模拟操作'));
      final position = session.controller.portfolio.positions.single;
      await _tap(tester, find.byTooltip('操作 ${position.id}'));
      await _tap(tester, find.text('平仓'));
      await _tap(tester, find.text('提交模拟操作'));
      expect(session.controller.portfolio.positions, isEmpty);
      expect(
        session.controller.operation?.result.outcome,
        S86SimOutcome.confirmed,
      );
    }

    await _tap(tester, find.byType(BackButton));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '宿主备注',
    );
  });

  testWidgets('the host holds a timed-out order until read-only confirmation', (
    tester,
  ) async {
    final session = SimulationExampleSession(_MemoryFixtureStore());
    await tester.pumpWidget(MarketExampleApp(createSimulation: () => session));
    await _tap(tester, find.text('模拟交易'));
    await _tap(tester, find.text('模拟确认超时'));
    await _tap(tester, find.text('市价下单'));
    await _tap(tester, find.text('提交模拟操作'));

    expect(session.controller.operation?.result.unresolved, isTrue);
    final write = find.widgetWithText(FilledButton, '市价下单');
    expect(tester.widget<FilledButton>(write).onPressed, isNull);
    await _tap(tester, find.text('查询结果'));
    expect(
      session.controller.operation?.result.outcome,
      S86SimOutcome.confirmed,
    );
    expect(session.controller.portfolio.positions, hasLength(1));
  });
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

class _MemoryFixtureStore implements S86SimStateStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;
}
