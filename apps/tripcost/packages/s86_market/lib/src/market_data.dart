import 'package:s86_market/src/chart/market_chart.dart';

enum MarketPeriod {
  fiveMinutes('5 分钟', Duration(minutes: 5)),
  oneHour('1 小时', Duration(hours: 1)),
  oneDay('日线', Duration(days: 1));

  const MarketPeriod(this.label, this.interval);

  final String label;
  final Duration interval;
}

final class MarketQuote {
  const MarketQuote({
    required this.symbol,
    required this.name,
    required this.priceDigits,
    required this.last,
    required this.previousClose,
    required this.bid,
    required this.ask,
  }) : assert(priceDigits >= 0 && priceDigits <= 20),
       assert(previousClose > 0);

  final String symbol;
  final String name;
  final int priceDigits;
  final double last;
  final double previousClose;
  final double bid;
  final double ask;

  double get change => last - previousClose;
  double get changePercent => change / previousClose * 100;

  String formatPrice(double value) => value.toStringAsFixed(priceDigits);
}

abstract interface class MarketDataSource {
  List<MarketQuote> get quotes;

  /// If a candle time appears more than once, the chart takes the last valid one.
  List<MarketCandle> candlesFor(String symbol, MarketPeriod period);
}

/// Fixed synthetic quotes and OHLC samples for an entirely local preview.
final class OfflineMarketDataSource implements MarketDataSource {
  const OfflineMarketDataSource();

  static final _sampleTime = DateTime.utc(2026, 11, 27);
  static const _offsets = <double>[
    -0.68,
    -0.40,
    -0.56,
    -0.28,
    -0.15,
    -0.38,
    -0.38,
    -0.57,
    -0.70,
    -0.41,
    -0.14,
    0.02,
    -0.22,
    -0.08,
    0.16,
    0.28,
    0.39,
    0.20,
    0.06,
    -0.06,
    0.04,
    0.26,
    0.15,
    0,
  ];

  @override
  List<MarketQuote> get quotes => _quotes;

  @override
  List<MarketCandle> candlesFor(String symbol, MarketPeriod period) {
    final index = _quotes.indexWhere((quote) => quote.symbol == symbol);
    if (index < 0) return const [];

    final quote = _quotes[index];
    final scale = switch (period) {
      MarketPeriod.fiveMinutes => 0.001,
      MarketPeriod.oneHour => 0.004,
      MarketPeriod.oneDay => 0.014,
    };
    final unit = quote.last * scale * (quote.change < 0 ? -1 : 1);
    double closeAt(int i) => quote.last + _offsets[i] * unit;

    return List<MarketCandle>.unmodifiable(
      List.generate(_offsets.length, (i) {
        final close = closeAt(i);
        final open = i == 0 ? close - unit * 0.10 : closeAt(i - 1);
        final wick = unit.abs() * (0.09 + (i % 4) * 0.025);
        final rises = close >= open;
        return MarketCandle(
          time: _sampleTime.subtract(
            period.interval * (_offsets.length - 1 - i),
          ),
          open: open,
          high: (rises ? close : open) + wick,
          low: (rises ? open : close) - wick * 0.8,
          close: close,
        );
      }),
    );
  }
}

const _quotes = <MarketQuote>[
  MarketQuote(
    symbol: 'EURUSD',
    name: '欧元 / 美元',
    priceDigits: 5,
    last: 1.08427,
    previousClose: 1.08063,
    bid: 1.08425,
    ask: 1.08429,
  ),
  MarketQuote(
    symbol: 'USDJPY',
    name: '美元 / 日元',
    priceDigits: 3,
    last: 153.408,
    previousClose: 154.072,
    bid: 153.403,
    ask: 153.413,
  ),
  MarketQuote(
    symbol: 'GBPUSD',
    name: '英镑 / 美元',
    priceDigits: 5,
    last: 1.27185,
    previousClose: 1.26883,
    bid: 1.27181,
    ask: 1.27189,
  ),
  MarketQuote(
    symbol: 'XAUUSD',
    name: '黄金 / 美元',
    priceDigits: 2,
    last: 2658.42,
    previousClose: 2640.57,
    bid: 2658.39,
    ask: 2658.45,
  ),
  MarketQuote(
    symbol: 'AUDUSD',
    name: '澳元 / 美元',
    priceDigits: 5,
    last: 0.65329,
    previousClose: 0.65581,
    bid: 0.65327,
    ask: 0.65331,
  ),
  MarketQuote(
    symbol: 'USDCAD',
    name: '美元 / 加元',
    priceDigits: 5,
    last: 1.39473,
    previousClose: 1.39473,
    bid: 1.39471,
    ask: 1.39475,
  ),
];
