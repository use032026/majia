import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/src/chart/market_chart.dart';
import 'package:s86_market/src/guest/guest_market_controller.dart';
import 'package:s86_market/src/guest/guest_market_data.dart';
import 'package:s86_market/src/market_data.dart';

const _euro = GuestInstrument(symbol: 'EURUSD', name: 'Euro', priceDigits: 5);
const _gold = GuestInstrument(symbol: 'XAUUSD', name: 'Gold', priceDigits: 2);
const _news = GuestNewsArticle(id: 'headline', title: 'Market update');

Future<void> _settle() => Future<void>.delayed(Duration.zero);

MarketCandle _candle(double price) => MarketCandle(
  time: DateTime.utc(2026, 11, 30),
  open: price,
  high: price,
  low: price,
  close: price,
);

void main() {
  late _FakeApi api;
  late _FakeFeed feed;
  late _FakeWatchlist watchlist;
  late GuestMarketController controller;

  setUp(() {
    api = _FakeApi();
    feed = _FakeFeed();
    watchlist = _FakeWatchlist();
    controller = GuestMarketController(
      api: api,
      feed: feed,
      watchlist: watchlist,
    );
  });

  tearDown(() => controller.dispose());

  test(
    'background and news suspend quotes and resume only visible data',
    () async {
      final oldQuotes = Completer<Map<String, GuestQuote>>();
      final oldCandles = Completer<List<MarketCandle>>();
      expect(api.catalogRequests, isEmpty);
      controller.setActive(true);
      await _settle();
      expect(feed.demands, [
        [_euro.symbol, _gold.symbol],
      ]);

      api.quotes = (_) => oldQuotes.future;
      api.candles = (_, _) => oldCandles.future;
      controller.selectInstrument(_euro);
      expect(feed.demands.last, [_euro.symbol]);
      expect(controller.candlesStatus, GuestLoadStatus.loading);

      controller.setActive(false);
      expect(feed.demands.last, isEmpty);
      expect(controller.feedStatus, GuestFeedStatus.inactive);
      feed.emit(GuestFeedStatus.live, {
        _euro.symbol: GuestQuote(symbol: _euro.symbol, price: 3),
      });
      oldQuotes.complete({
        _euro.symbol: GuestQuote(symbol: _euro.symbol, price: 2),
      });
      oldCandles.complete([_candle(2)]);
      await _settle();
      expect(controller.quoteFor(_euro.symbol), isNull);
      expect(controller.candles, isEmpty);

      api.quotes = (_) async => {
        _euro.symbol: GuestQuote(symbol: _euro.symbol, price: 1),
      };
      api.candles = (_, _) async => [_candle(1)];
      controller.setActive(true);
      await _settle();
      expect(feed.demands.last, [_euro.symbol]);
      expect(api.catalogRequests, [null]);
      expect(controller.candles.single.close, 1);

      controller.setNewsVisible(true);
      await _settle();
      final sentQuotes = api.quoteRequests.length;
      final sentCandles = api.candleRequests.length;
      controller.setActive(false);
      controller.setActive(true);
      await _settle();
      expect(feed.demands.last, isEmpty);
      expect(api.quoteRequests, hasLength(sentQuotes));
      expect(api.candleRequests, hasLength(sentCandles));
      expect(api.newsRequests, 2);
      expect(controller.news, [_news]);

      final articleBeforeBackground = Completer<GuestNewsArticle>();
      api.article = (_) => articleBeforeBackground.future;
      final article = controller.loadNewsDetail(_news.id);
      controller.setActive(false);
      controller.setActive(true);
      articleBeforeBackground.complete(_news);
      expect(await article, _news);

      final detail = Completer<GuestNewsArticle>();
      api.article = (_) => detail.future;
      final pending = controller.loadNewsDetail(_news.id);
      final rejected = expectLater(pending, throwsStateError);
      controller.setNewsVisible(false);
      detail.complete(_news);
      await rejected;
      expect(feed.demands.last, [_euro.symbol]);
      expect(controller.quoteFor(_euro.symbol)?.price, 1);
    },
  );

  test('abandoned catalog pages cannot displace the current list', () async {
    final secondPage = Completer<GuestCatalogPage>();
    api.catalog = (cursor) => cursor == 'page-2'
        ? secondPage.future
        : Future.value(
            const GuestCatalogPage(instruments: [_euro], nextCursor: 'page-2'),
          );
    watchlist.persisted = [_gold];
    controller.setActive(true);
    await _settle();
    expect(controller.canGoNext, isTrue);

    final abandoned = controller.nextPage();
    await controller.refresh();
    expect(api.catalogRequests, [null, 'page-2']);
    controller.setFavoritesOnly(true);
    secondPage.complete(const GuestCatalogPage(instruments: [_gold]));
    await abandoned;
    expect(controller.instruments, [_gold]);
    expect(controller.canGoNext, isFalse);
    expect(feed.demands.last, [_gold.symbol]);

    controller.setFavoritesOnly(false);
    expect(controller.instruments, [_euro]);
    expect(controller.canGoPrevious, isFalse);
    await controller.nextPage();
    expect(controller.instruments, [_gold]);
    expect(controller.canGoPrevious, isTrue);
    await controller.previousPage();
    expect(controller.instruments, [_euro]);
    expect(api.catalogRequests, [null, 'page-2', 'page-2', null]);
  });

  test(
    'late history and old snapshots are ignored, recovery is batched',
    () async {
      final oldCandles = Completer<List<MarketCandle>>();
      final pendingSnapshot = Completer<Map<String, GuestQuote>>();
      controller.setActive(true);
      await _settle();
      api.quotes = (_) => pendingSnapshot.future;
      api.candles = (_, period) => period == MarketPeriod.fiveMinutes
          ? oldCandles.future
          : Future.value([_candle(2)]);
      controller.selectInstrument(_euro);
      controller.selectPeriod(MarketPeriod.oneDay);
      feed.emit(GuestFeedStatus.live, {
        _euro.symbol: GuestQuote(
          symbol: _euro.symbol,
          price: 2,
          version: BigInt.from(20),
        ),
        _gold.symbol: GuestQuote(symbol: _gold.symbol, price: 3000),
      });
      pendingSnapshot.complete({
        _euro.symbol: GuestQuote(
          symbol: _euro.symbol,
          price: 1,
          previousClose: 1.5,
          version: BigInt.from(10),
        ),
      });
      oldCandles.complete([_candle(1)]);
      await _settle();
      expect(controller.candles.single.close, 2);
      expect(controller.quoteFor(_euro.symbol)?.price, 2);
      expect(controller.quoteFor(_euro.symbol)?.previousClose, 1.5);
      expect(controller.quoteFor(_gold.symbol), isNull);

      final snapshots = api.quoteRequests.length;
      final histories = api.candleRequests.length;
      api.quotes = (_) async => throw TimeoutException('snapshot');
      api.candles = (_, _) async => throw TimeoutException('history');
      feed.emit(GuestFeedStatus.reconnecting);
      feed.emit(GuestFeedStatus.reconnecting);
      feed.emit(GuestFeedStatus.live);
      feed.emit(GuestFeedStatus.live);
      await _settle();
      expect(api.quoteRequests, hasLength(snapshots + 1));
      expect(api.candleRequests, hasLength(histories + 1));
      expect(controller.candlesStatus, GuestLoadStatus.unavailable);
      expect(controller.candles, isEmpty);
      expect(controller.quoteFor(_euro.symbol)?.price, 2);

      feed.emit(GuestFeedStatus.reconnecting);
      await controller.refresh();
      expect(feed.reconnectRequests, 1);
    },
  );

  test('only accepted current-connection prices are live per symbol', () async {
    DateTime at(int minute) => DateTime.utc(2026, 11, 30, 12, minute);
    GuestQuote euroPrice(double price, int minute, int sequence) => GuestQuote(
      symbol: _euro.symbol,
      price: price,
      timestamp: at(minute),
      version: BigInt.from(sequence),
    );

    api.quotes = (_) async => {
      _euro.symbol: euroPrice(1, 1, 100),
      _gold.symbol: GuestQuote(symbol: _gold.symbol, price: 3000),
    };
    controller.setActive(true);
    await _settle();
    feed.emit(
      GuestFeedStatus.live,
    ); // A successful or partial ACK has no prices.
    expect(controller.isLiveQuote(_euro.symbol), isFalse);
    expect(controller.isLiveQuote(_gold.symbol), isFalse);
    expect(controller.quoteFor(_gold.symbol)?.price, 3000);

    feed.emit(GuestFeedStatus.live, {_euro.symbol: euroPrice(1.1, 2, 101)});
    expect(controller.isLiveQuote(_euro.symbol), isTrue);
    expect(controller.isLiveQuote(_gold.symbol), isFalse);
    feed.emit(GuestFeedStatus.live, {_euro.symbol: euroPrice(1.2, 3, 100)});
    expect(controller.quoteFor(_euro.symbol)?.price, 1.1);

    feed.emit(GuestFeedStatus.reconnecting);
    expect(controller.isLiveQuote(_euro.symbol), isFalse);
    feed.emit(GuestFeedStatus.live, {_euro.symbol: euroPrice(1.2, 3, 1)});
    await _settle();
    expect(controller.quoteFor(_euro.symbol)?.price, 1.2);
    expect(controller.isLiveQuote(_euro.symbol), isTrue);

    api.quotes = (_) async => {_euro.symbol: euroPrice(1.3, 4, 102)};
    await controller.refresh();
    expect(controller.quoteFor(_euro.symbol)?.price, 1.3);
    expect(controller.isLiveQuote(_euro.symbol), isFalse);
    feed.emit(GuestFeedStatus.live, {_euro.symbol: euroPrice(1.4, 5, 2)});
    expect(controller.quoteFor(_euro.symbol)?.price, 1.4);
    expect(controller.isLiveQuote(_euro.symbol), isTrue);
    feed.emit(GuestFeedStatus.live, {
      _euro.symbol: GuestQuote(
        symbol: _euro.symbol,
        stale: true,
        timestamp: at(6),
        version: BigInt.from(3),
      ),
    });
    expect(controller.quoteFor(_euro.symbol)?.price, 1.4);
    expect(controller.isLiveQuote(_euro.symbol), isFalse);
  });

  test(
    'failed local writes preserve the accepted favorites and next save',
    () async {
      final firstSave = Completer<void>();
      watchlist.persisted = [_gold];
      watchlist.writer = (_) => watchlist.attempts.length == 1
          ? firstSave.future
          : Future<void>.value();
      controller.setActive(true);
      controller.setFavoritesOnly(true);
      await _settle();
      expect(controller.instruments, [_gold]);

      final rejected = expectLater(
        controller.toggleFavorite(_euro),
        throwsStateError,
      );
      final accepted = controller.toggleFavorite(_gold);
      await _settle();
      expect(controller.savingFavorite, isTrue);
      expect(controller.instruments, [_gold]);
      expect(watchlist.attempts, [
        [_gold, _euro],
      ]);
      firstSave.completeError(StateError('cannot persist'));
      await rejected;
      await accepted;
      expect(watchlist.attempts, [
        [_gold, _euro],
        <GuestInstrument>[],
      ]);
      expect(controller.savingFavorite, isFalse);
      expect(controller.isFavorite(_euro.symbol), isFalse);
      expect(controller.instruments, isEmpty);
      expect(watchlist.persisted, isEmpty);
      expect(feed.demands.last, isEmpty);
    },
  );
}

final class _FakeApi implements GuestMarketApi {
  final catalogRequests = <String?>[];
  final quoteRequests = <List<String>>[];
  final candleRequests = <(String, MarketPeriod)>[];
  int newsRequests = 0;
  Future<GuestCatalogPage> Function(String?) catalog = (_) async =>
      const GuestCatalogPage(instruments: [_euro, _gold]);
  Future<Map<String, GuestQuote>> Function(List<String>) quotes = (_) async =>
      {};
  Future<List<MarketCandle>> Function(String, MarketPeriod) candles =
      (_, _) async => [];
  Future<GuestNewsArticle> Function(String) article = (_) async => _news;

  @override
  Future<GuestCatalogPage> fetchCatalog({String? cursor}) {
    catalogRequests.add(cursor);
    return catalog(cursor);
  }

  @override
  Future<Map<String, GuestQuote>> fetchQuotes(List<String> symbols) {
    quoteRequests.add(List.of(symbols));
    return quotes(symbols);
  }

  @override
  Future<List<MarketCandle>> fetchCandles(String symbol, MarketPeriod period) {
    candleRequests.add((symbol, period));
    return candles(symbol, period);
  }

  @override
  Future<List<GuestNewsArticle>> fetchNews() async {
    newsRequests++;
    return [_news];
  }

  @override
  Future<GuestNewsArticle> fetchNewsDetail(String id) => article(id);

  @override
  void close() {}
}

final class _FakeFeed implements GuestQuoteFeed {
  final demands = <List<String>>[];
  final _updates = StreamController<GuestFeedUpdate>.broadcast(sync: true);
  int reconnectRequests = 0;

  @override
  Stream<GuestFeedUpdate> get updates => _updates.stream;

  @override
  void watch(List<String> symbols) => demands.add(List.of(symbols));

  @override
  void reconnect() => reconnectRequests++;

  void emit(
    GuestFeedStatus status, [
    Map<String, GuestQuote> quotes = const {},
  ]) {
    _updates.add(GuestFeedUpdate(status: status, quotes: quotes));
  }

  @override
  void dispose() => unawaited(_updates.close());
}

final class _FakeWatchlist implements GuestWatchlistStore {
  var persisted = <GuestInstrument>[];
  final attempts = <List<GuestInstrument>>[];
  Future<void> Function(List<GuestInstrument>) writer = (_) async {};

  @override
  Future<List<GuestInstrument>> load() async => List.of(persisted);

  @override
  Future<void> save(List<GuestInstrument> instruments) async {
    attempts.add(List.of(instruments));
    await writer(instruments);
    persisted = List.of(instruments);
  }
}
