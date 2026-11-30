import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/src/chart/market_chart.dart';

void main() {
  testWidgets('handles an empty series and excludes invalid OHLC', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host([
        MarketCandle(
          time: DateTime.utc(2026, 11, 30),
          open: 10,
          high: 9,
          low: 8,
          close: 10,
        ),
      ]),
    );

    expect(find.text('No candle data'), findsOneWidget);
    expect(_plot(), findsNothing);
  });

  testWidgets('tap and drag select chronological candles at quote precision', (
    tester,
  ) async {
    final earlier = MarketCandle(
      time: DateTime.utc(2026, 11, 30, 8),
      open: 2.11312,
      high: 2.12346,
      low: 2.11101,
      close: 2.12345,
    );
    final latest = MarketCandle(
      time: DateTime.utc(2026, 11, 30, 9),
      open: 2.2,
      high: 2.2,
      low: 2.2,
      close: 2.2,
    );
    await tester.pumpWidget(_host([latest, earlier], priceDigits: 5));
    expect(find.text('Close 2.20000'), findsOneWidget);
    final chartSemantics = find.bySemanticsLabel('Candlestick chart');
    final latestSemantics = tester
        .getSemantics(chartSemantics)
        .getSemanticsData();
    expect(latestSemantics.decreasedValue, contains('Close 2.12345'));

    final left = tester.getTopLeft(_plot()) + const Offset(24, 70);
    await tester.tapAt(left);
    await tester.pump();
    expect(find.text('2026-11-30 08:00 UTC'), findsOneWidget);
    expect(find.text('Close 2.12345'), findsOneWidget);
    final earlierSemantics = tester
        .getSemantics(chartSemantics)
        .getSemanticsData();
    expect(earlierSemantics.value, latestSemantics.decreasedValue);
    expect(earlierSemantics.increasedValue, latestSemantics.value);

    await tester.dragFrom(left, const Offset(178, 0));
    await tester.pump();
    expect(find.text('2026-11-30 09:00 UTC'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'uses the latest valid revision of a candle at the same instant',
    (tester) async {
      final time = DateTime.utc(2026, 11, 30, 8);
      final original = MarketCandle(
        time: time,
        open: 2,
        high: 3,
        low: 1,
        close: 2,
      );
      final revision = MarketCandle(
        time: time.toLocal(),
        open: 2,
        high: 4,
        low: 1,
        close: 3,
      );
      final invalid = MarketCandle(
        time: time,
        open: 2,
        high: 1,
        low: 1,
        close: 2,
      );
      final next = MarketCandle(
        time: time.add(const Duration(hours: 1)),
        open: 3,
        high: 5,
        low: 2,
        close: 4,
      );

      await tester.pumpWidget(_host([original, next, revision, invalid]));
      final chartSemantics = find.bySemanticsLabel('Candlestick chart');
      expect(
        tester.getSemantics(chartSemantics).getSemanticsData().decreasedValue,
        contains('Close 3.0000'),
      );

      await tester.tapAt(tester.getTopLeft(_plot()) + const Offset(24, 70));
      await tester.pump();
      expect(find.text('Close 3.0000'), findsOneWidget);
      expect(
        tester.getSemantics(chartSemantics).getSemanticsData().decreasedValue,
        isEmpty,
      );
    },
  );
}

Widget _host(List<MarketCandle> candles, {int priceDigits = 4}) => CupertinoApp(
  home: CupertinoPageScaffold(
    child: Center(
      child: SizedBox(
        width: 320,
        child: MarketChart(candles: candles, priceDigits: priceDigits),
      ),
    ),
  ),
);

Finder _plot() => find.descendant(
  of: find.byType(MarketChart),
  matching: find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.painter != null,
  ),
);
