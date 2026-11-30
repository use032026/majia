import 'package:s86_market/src/chart/market_chart.dart';
import 'package:s86_market/src/market_data.dart';

final class GuestInstrument {
  const GuestInstrument({
    required this.symbol,
    required this.name,
    required this.priceDigits,
  }) : assert(priceDigits >= 0 && priceDigits <= 20);

  final String symbol;
  final String name;
  final int priceDigits;

  String formatPrice(double? price) =>
      price?.toStringAsFixed(priceDigits) ?? '—';
}

final class GuestCatalogPage {
  const GuestCatalogPage({required this.instruments, this.nextCursor});

  final List<GuestInstrument> instruments;
  final String? nextCursor;
}

final class GuestQuote {
  const GuestQuote({
    required this.symbol,
    this.timestamp,
    this.version,
    this.price,
    this.bid,
    this.ask,
    this.previousClose,
    this.changePercent,
    this.stale,
  });

  factory GuestQuote.fromJson(Map<String, Object?> json, {String? symbol}) {
    final status = '${json['qs'] ?? json['quoteStatus'] ?? ''}'.toLowerCase();
    final mode = '${json['pm'] ?? json['priceMode'] ?? ''}'.toLowerCase();
    final unavailable = status == 'unavailable' || mode == 'unavailable';
    final epoch = _number(json['t'] ?? json['time'] ?? json['timestamp']);
    final milliseconds = epoch == null || epoch >= 1e12 ? epoch : epoch * 1000;
    return GuestQuote(
      symbol: '${json['s'] ?? json['symbol'] ?? symbol ?? ''}'.trim(),
      timestamp:
          milliseconds != null &&
              milliseconds > 0 &&
              milliseconds <= 8640000000000000
          ? DateTime.fromMillisecondsSinceEpoch(
              milliseconds.toInt(),
              isUtc: true,
            )
          : null,
      version: BigInt.tryParse('${json['v'] ?? json['version'] ?? ''}'),
      price: unavailable ? null : _number(json['p'] ?? json['price']),
      bid: unavailable ? null : _number(json['b'] ?? json['bid']),
      ask: unavailable ? null : _number(json['a'] ?? json['ask']),
      previousClose: _number(json['pc'] ?? json['prevClose']),
      changePercent: _number(json['r'] ?? json['changeRate'], percent: true),
      stale: unavailable || status == 'stale'
          ? true
          : status == 'live'
          ? false
          : null,
    );
  }

  final String symbol;
  final DateTime? timestamp;
  final BigInt? version;
  final double? price;
  final double? bid;
  final double? ask;
  final double? previousClose;
  final double? changePercent;
  final bool? stale;

  double? get percentChange {
    final last = price;
    final close = previousClose;
    if (last == null || close == null || close == 0) return changePercent;
    return (last - close) / close * 100;
  }

  bool isOlderThan(GuestQuote current) {
    final time = timestamp;
    final currentTime = current.timestamp;
    final sequence = version;
    final currentSequence = current.version;
    final order = time == null || currentTime == null
        ? 0
        : time.compareTo(currentTime);
    return order < 0 ||
        (order == 0 &&
            sequence != null &&
            currentSequence != null &&
            sequence < currentSequence) ||
        (currentTime != null && time == null && sequence == null);
  }

  /// An older snapshot may fill missing fields but cannot roll a quote back.
  GuestQuote merge(GuestQuote incoming) {
    if (symbol != incoming.symbol) return this;
    if (incoming.isOlderThan(this)) {
      return GuestQuote(
        symbol: symbol,
        timestamp: timestamp,
        version: version,
        price: price,
        bid: bid,
        ask: ask,
        previousClose: previousClose ?? incoming.previousClose,
        changePercent: changePercent ?? incoming.changePercent,
        stale: stale,
      );
    }
    return GuestQuote(
      symbol: symbol,
      timestamp: incoming.timestamp ?? timestamp,
      version: incoming.version ?? version,
      price: incoming.price ?? price,
      bid: incoming.bid ?? bid,
      ask: incoming.ask ?? ask,
      previousClose: incoming.previousClose ?? previousClose,
      changePercent: incoming.changePercent ?? changePercent,
      stale: incoming.stale ?? stale,
    );
  }
}

double? _number(Object? value, {bool percent = false}) {
  if (value == null) return null;
  final text = value.toString().trim();
  final result = double.tryParse(
    percent && text.endsWith('%')
        ? text.substring(0, text.length - 1).trim()
        : text,
  );
  return result != null && result.isFinite ? result : null;
}

final class GuestNewsArticle {
  const GuestNewsArticle({
    required this.id,
    required this.title,
    this.summary = '',
    this.content = '',
    this.publishedAt,
  });

  final String id;
  final String title;
  final String summary;
  final String content;
  final DateTime? publishedAt;
}

enum GuestLoadStatus { idle, loading, ready, unavailable }

enum GuestFeedStatus { inactive, connecting, live, reconnecting }

final class GuestFeedUpdate {
  const GuestFeedUpdate({required this.status, this.quotes = const {}});

  final GuestFeedStatus status;
  final Map<String, GuestQuote> quotes;
}

abstract interface class GuestMarketApi {
  Future<GuestCatalogPage> fetchCatalog({String? cursor});
  Future<Map<String, GuestQuote>> fetchQuotes(List<String> symbols);
  Future<List<MarketCandle>> fetchCandles(String symbol, MarketPeriod period);
  Future<List<GuestNewsArticle>> fetchNews();
  Future<GuestNewsArticle> fetchNewsDetail(String id);
  void close();
}

abstract interface class GuestQuoteFeed {
  Stream<GuestFeedUpdate> get updates;
  void watch(List<String> symbols);
  void reconnect();
  void dispose();
}

abstract interface class GuestWatchlistStore {
  Future<List<GuestInstrument>> load();
  Future<void> save(List<GuestInstrument> instruments);
}
