import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/s86_market.dart';
import 'package:s86_market_example/main.dart';

const _eurusd = GuestInstrument(
  symbol: 'EURUSD',
  name: '欧元 / 美元',
  priceDigits: 5,
);
const _news = GuestNewsArticle(id: '1', title: '市场简报', content: '交易时段更新');

void main() {
  testWidgets(
    'guest routes retain favorites and close the quote feed on exit',
    (tester) async {
      final store = _TestWatchlist();
      final first = _TestFeed();
      final reopened = _TestFeed();
      final api = _TestApi();
      var opens = 0;
      await tester.pumpWidget(
        MarketExampleApp(
          createGuestMarket: () async {
            return GuestMarketController(
              api: api,
              feed: opens++ == 0 ? first : reopened,
              watchlist: store,
            );
          },
        ),
      );
      await tester.enterText(find.byType(TextField), '宿主备注');
      await tester.tap(find.text('游客行情'));
      await tester.pumpAndSettle();

      expect(find.text('EURUSD'), findsOneWidget);
      expect(first.symbols, ['EURUSD']);
      first.emit(
        const GuestFeedUpdate(
          status: GuestFeedStatus.live,
          quotes: {'EURUSD': GuestQuote(symbol: 'EURUSD', price: 1.31)},
        ),
      );
      await tester.pump();
      expect(find.text('1.31000'), findsOneWidget);
      await tester.tap(find.byTooltip('加入自选 EURUSD'));
      await tester.pumpAndSettle();
      expect(store.instruments.single.symbol, 'EURUSD');

      await tester.tap(find.text('EURUSD'));
      await tester.pumpAndSettle();
      expect(find.text('开 1.20000'), findsOneWidget);
      await tester.tap(find.text('日线'));
      await tester.pumpAndSettle();
      expect(find.text('开 1.10000'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('资讯'));
      await tester.pumpAndSettle();
      expect(first.symbols, isEmpty);
      await tester.tap(find.text(_news.title));
      await tester.pumpAndSettle();
      expect(find.text(_news.content), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(first.symbols, ['EURUSD']);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(first.symbols, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(first.symbols, ['EURUSD']);

      first.emit(const GuestFeedUpdate(status: GuestFeedStatus.reconnecting));
      await tester.pump();
      expect(find.text('最近报价'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(first.disposed, isTrue);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '宿主备注',
      );

      await tester.tap(find.text('游客行情'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本地自选'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('从自选移除 EURUSD'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('catalogue timeout is recoverable from the guest route', (
    tester,
  ) async {
    final api = _TestApi()..catalogueUnavailable = true;
    await tester.pumpWidget(
      MarketExampleApp(
        createGuestMarket: () async {
          return GuestMarketController(
            api: api,
            feed: _TestFeed(),
            watchlist: _TestWatchlist(),
          );
        },
      ),
    );
    await tester.tap(find.text('游客行情'));
    await tester.pumpAndSettle();
    expect(find.text('品种目录暂不可用'), findsOneWidget);
    expect(find.text('EURUSD'), findsNothing);

    api.catalogueUnavailable = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('EURUSD'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('行情联调'), findsOneWidget);
  });
}

class _TestApi implements GuestMarketApi {
  bool catalogueUnavailable = false;

  @override
  Future<GuestCatalogPage> fetchCatalog({String? cursor}) async {
    if (catalogueUnavailable) throw TimeoutException('fixture');
    return const GuestCatalogPage(instruments: [_eurusd]);
  }

  @override
  Future<Map<String, GuestQuote>> fetchQuotes(List<String> symbols) async =>
      const {};

  @override
  Future<List<MarketCandle>> fetchCandles(
    String symbol,
    MarketPeriod period,
  ) async => [
    MarketCandle(
      time: DateTime.utc(2026, 11, 27),
      open: period == MarketPeriod.oneDay ? 1.1 : 1.2,
      high: 1.32,
      low: 1.0,
      close: 1.3,
    ),
  ];

  @override
  Future<List<GuestNewsArticle>> fetchNews() async => const [_news];

  @override
  Future<GuestNewsArticle> fetchNewsDetail(String id) async => _news;

  @override
  void close() {}
}

class _TestFeed implements GuestQuoteFeed {
  final _events = StreamController<GuestFeedUpdate>.broadcast(sync: true);
  List<String> symbols = const [];
  bool disposed = false;

  @override
  Stream<GuestFeedUpdate> get updates => _events.stream;

  void emit(GuestFeedUpdate update) => _events.add(update);

  @override
  void watch(List<String> symbols) => this.symbols = symbols;

  @override
  void reconnect() {}

  @override
  void dispose() {
    disposed = true;
    unawaited(_events.close());
  }
}

class _TestWatchlist implements GuestWatchlistStore {
  List<GuestInstrument> instruments = const [];

  @override
  Future<List<GuestInstrument>> load() async => instruments;

  @override
  Future<void> save(List<GuestInstrument> instruments) async {
    this.instruments = instruments;
  }
}
