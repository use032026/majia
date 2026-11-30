import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/s86_market.dart';

void main() {
  const source = OfflineMarketDataSource();

  test('each sample quote has aligned OHLC data for every period', () {
    expect(source.quotes, isNotEmpty);
    expect(
      source.quotes.map((quote) => quote.symbol).toSet(),
      hasLength(source.quotes.length),
    );
    expect(source.quotes.any((quote) => quote.change > 0), isTrue);
    expect(source.quotes.any((quote) => quote.change < 0), isTrue);
    expect(source.quotes.any((quote) => quote.change == 0), isTrue);

    for (final quote in source.quotes) {
      expect(quote.bid, lessThanOrEqualTo(quote.last));
      expect(quote.ask, greaterThanOrEqualTo(quote.last));
      for (final period in MarketPeriod.values) {
        final candles = source.candlesFor(quote.symbol, period);
        expect(candles, hasLength(24));
        expect(candles.last.close, quote.last);
        expect(candles.any((candle) => candle.close == candle.open), isTrue);
        for (var index = 0; index < candles.length; index++) {
          final candle = candles[index];
          expect(candle.time.isUtc, isTrue);
          expect(candle.low, lessThanOrEqualTo(candle.open));
          expect(candle.low, lessThanOrEqualTo(candle.close));
          expect(candle.high, greaterThanOrEqualTo(candle.open));
          expect(candle.high, greaterThanOrEqualTo(candle.close));
          if (index > 0) {
            final previous = candles[index - 1];
            expect(candle.time.difference(previous.time), period.interval);
            expect(candle.open, previous.close);
          }
        }
      }
    }
  });

  test('unknown symbols have no candles', () {
    expect(source.candlesFor('UNKNOWN', MarketPeriod.oneDay), isEmpty);
  });
}
