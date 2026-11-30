import 'dart:async';

import 'package:flutter/foundation.dart';

import '../chart/market_chart.dart';
import '../market_data.dart';
import 'guest_market_data.dart';

final class GuestMarketController extends ChangeNotifier {
  GuestMarketController({
    required GuestMarketApi api,
    required GuestQuoteFeed feed,
    required GuestWatchlistStore watchlist,
  }) : _api = api,
       _feed = feed,
       _watchlist = watchlist {
    _feedSubscription = _feed.updates.listen(_onFeedUpdate);
  }

  final GuestMarketApi _api;
  final GuestQuoteFeed _feed;
  final GuestWatchlistStore _watchlist;
  late final StreamSubscription<GuestFeedUpdate> _feedSubscription;

  bool _active = false;
  bool _disposed = false;
  bool _newsVisible = false;
  bool _favoritesOnly = false;
  GuestInstrument? _selected;
  MarketPeriod _period = MarketPeriod.fiveMinutes;

  GuestCatalogPage? _page;
  List<String?> _cursorTrail = const [null];
  List<String> _watchedSymbols = const [];
  final _quotes = <String, GuestQuote>{};
  final _lastPush = <String, GuestQuote>{};
  final _liveSymbols = <String>{};
  List<MarketCandle> _candles = const [];
  List<GuestNewsArticle> _news = const [];

  GuestFeedStatus _feedStatus = GuestFeedStatus.inactive;
  GuestLoadStatus _catalogStatus = GuestLoadStatus.idle;
  GuestLoadStatus _candlesStatus = GuestLoadStatus.idle;
  GuestLoadStatus _newsStatus = GuestLoadStatus.idle;

  int _catalogRequest = 0;
  int _quoteRequest = 0;
  int _candleRequest = 0;
  int _newsRequest = 0;
  int _newsDetailRequest = 0;
  bool _loadingQuotes = false;
  bool _recoveringFeed = false;

  Map<String, GuestInstrument> _favorites = const {};
  bool _favoritesLoaded = false;
  Future<void>? _favoriteLoad;
  Future<void> _favoriteSaveQueue = Future<void>.value();
  int _favoriteSaves = 0;

  List<GuestInstrument> get instruments => _favoritesOnly
      ? List.unmodifiable(_favorites.values)
      : _page?.instruments ?? const [];
  bool get favoritesOnly => _favoritesOnly;
  bool isFavorite(String symbol) => _favorites.containsKey(symbol);
  bool get savingFavorite => _favoriteSaves != 0;

  GuestQuote? quoteFor(String symbol) => _quotes[symbol];
  bool isLiveQuote(String symbol) => _liveSymbols.contains(symbol);
  GuestFeedStatus get feedStatus => _feedStatus;
  GuestLoadStatus get catalogStatus => _catalogStatus;
  GuestLoadStatus get candlesStatus => _candlesStatus;
  GuestLoadStatus get newsStatus => _newsStatus;

  bool get _marketVisible => _active && !_newsVisible;
  bool get _catalogVisible =>
      _marketVisible && !_favoritesOnly && _selected == null;
  bool get _canPage =>
      _catalogVisible && _catalogStatus != GuestLoadStatus.loading;
  bool get canGoNext {
    final cursor = _page?.nextCursor;
    return _canPage && cursor != null && !_cursorTrail.contains(cursor);
  }

  bool get canGoPrevious => _canPage && _cursorTrail.length > 1;

  MarketPeriod get period => _period;
  List<MarketCandle> get candles => _candles;
  List<GuestNewsArticle> get news => _news;

  void setActive(bool active) {
    if (_disposed || _active == active) return;
    _active = active;
    if (active) {
      _loadFavorites().ignore();
      unawaited(refresh());
    } else {
      _cancelCatalog();
      _cancelCandles();
      _cancelNews();
      _changeQuoteDemand(const []);
    }
    _notify();
  }

  Future<void> refresh() async {
    if (!_active) return;
    if (_newsVisible) {
      await _loadNews();
      return;
    }
    if (_feedStatus == GuestFeedStatus.reconnecting) _feed.reconnect();
    await Future.wait([
      _syncQuoteDemand(refresh: true),
      if (_selected != null) _loadCandles(),
      if (_catalogVisible) _loadCatalog(_cursorTrail),
      if (_favoritesOnly)
        _loadFavorites().then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        ),
    ]);
  }

  void setFavoritesOnly(bool enabled) {
    if (_disposed || _favoritesOnly == enabled) return;
    _favoritesOnly = enabled;
    if (enabled) {
      _cancelCatalog();
      _loadFavorites().ignore();
    } else {
      _ensureCatalog();
    }
    unawaited(_syncQuoteDemand());
    _notify();
  }

  Future<void> toggleFavorite(GuestInstrument instrument) {
    if (_disposed) return Future<void>.value();
    _favoriteSaves++;
    _notify();
    // A queued toggle derives its contents from the last successful save.
    final pending = _favoriteSaveQueue.then((_) async {
      if (_disposed) return;
      await _loadFavorites();
      if (_disposed) return;
      final next = Map<String, GuestInstrument>.of(_favorites);
      if (next.remove(instrument.symbol) == null) {
        next[instrument.symbol] = instrument;
      }
      await _watchlist.save(List.unmodifiable(next.values));
      if (_disposed) return;
      _favorites = next;
      unawaited(_syncQuoteDemand());
    });
    _favoriteSaveQueue = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return pending.whenComplete(() {
      _favoriteSaves--;
      _notify();
    });
  }

  Future<void> _loadFavorites() {
    if (_favoritesLoaded) return Future<void>.value();
    return _favoriteLoad ??= _readFavorites().whenComplete(() {
      _favoriteLoad = null;
    });
  }

  Future<void> _readFavorites() async {
    final saved = await _watchlist.load();
    if (_disposed) return;
    _favorites = {
      for (final instrument in saved) instrument.symbol: instrument,
    };
    _favoritesLoaded = true;
    unawaited(_syncQuoteDemand());
    _notify();
  }

  Future<void> nextPage() async {
    if (!canGoNext) return;
    await _loadCatalog([..._cursorTrail, _page!.nextCursor!]);
  }

  Future<void> previousPage() async {
    if (!canGoPrevious) return;
    await _loadCatalog(_cursorTrail.sublist(0, _cursorTrail.length - 1));
  }

  void _ensureCatalog() {
    if (_catalogVisible && _catalogStatus == GuestLoadStatus.idle) {
      unawaited(_loadCatalog(_cursorTrail));
    }
  }

  Future<void> _loadCatalog(List<String?> trail) async {
    if (_catalogStatus == GuestLoadStatus.loading) return;
    final request = ++_catalogRequest;
    _catalogStatus = GuestLoadStatus.loading;
    _notify();
    try {
      final page = await _api.fetchCatalog(cursor: trail.last);
      if (request != _catalogRequest) return;
      _page = GuestCatalogPage(
        instruments: List.unmodifiable(page.instruments),
        nextCursor: page.nextCursor,
      );
      _cursorTrail = trail;
      _catalogStatus = GuestLoadStatus.ready;
    } catch (_) {
      if (request != _catalogRequest) return;
      _catalogStatus = GuestLoadStatus.unavailable;
    }
    _notify();
    await _syncQuoteDemand();
  }

  void _cancelCatalog() {
    _catalogRequest++;
    if (_catalogStatus == GuestLoadStatus.loading) {
      _catalogStatus = _page == null
          ? GuestLoadStatus.idle
          : GuestLoadStatus.ready;
    }
  }

  void selectInstrument(GuestInstrument? instrument) {
    if (_disposed || _selected?.symbol == instrument?.symbol) return;
    _selected = instrument;
    _clearCandles();
    if (instrument == null) {
      _ensureCatalog();
    } else {
      _cancelCatalog();
      unawaited(_loadCandles());
    }
    unawaited(_syncQuoteDemand());
    _notify();
  }

  void selectPeriod(MarketPeriod period) {
    if (_disposed || _period == period) return;
    _period = period;
    _clearCandles();
    unawaited(_loadCandles());
    _notify();
  }

  Future<void> _loadCandles() async {
    final selected = _selected;
    if (!_marketVisible ||
        selected == null ||
        _candlesStatus == GuestLoadStatus.loading) {
      return;
    }
    final request = ++_candleRequest;
    _candlesStatus = GuestLoadStatus.loading;
    _notify();
    try {
      final candles = await _api.fetchCandles(selected.symbol, _period);
      if (request != _candleRequest) return;
      _candles = List.unmodifiable(candles);
      _candlesStatus = GuestLoadStatus.ready;
    } catch (_) {
      if (request != _candleRequest) return;
      _candles = const [];
      _candlesStatus = GuestLoadStatus.unavailable;
    }
    _notify();
  }

  void _clearCandles() {
    _candleRequest++;
    _candles = const [];
    _candlesStatus = GuestLoadStatus.idle;
  }

  void _cancelCandles() {
    _candleRequest++;
    if (_candlesStatus == GuestLoadStatus.loading) {
      _candlesStatus = _candles.isEmpty
          ? GuestLoadStatus.idle
          : GuestLoadStatus.ready;
    }
  }

  void setNewsVisible(bool visible) {
    if (_disposed || _newsVisible == visible) return;
    _newsVisible = visible;
    if (visible) {
      _cancelCatalog();
      _cancelCandles();
      _changeQuoteDemand(const []);
      if (_active) unawaited(_loadNews());
    } else {
      _cancelNews();
      _newsDetailRequest++;
      _ensureCatalog();
      unawaited(_loadCandles());
      unawaited(_syncQuoteDemand());
    }
    _notify();
  }

  Future<void> _loadNews() async {
    if (_newsStatus == GuestLoadStatus.loading) return;
    final request = ++_newsRequest;
    _newsStatus = GuestLoadStatus.loading;
    _notify();
    try {
      final articles = await _api.fetchNews();
      if (request != _newsRequest) return;
      _news = List.unmodifiable(articles);
      _newsStatus = GuestLoadStatus.ready;
    } catch (_) {
      if (request != _newsRequest) return;
      _newsStatus = GuestLoadStatus.unavailable;
    }
    _notify();
  }

  Future<GuestNewsArticle> loadNewsDetail(String id) async {
    if (!_active || !_newsVisible) throw StateError('资讯页面当前不可用');
    final request = ++_newsDetailRequest;
    final article = await _api.fetchNewsDetail(id);
    if (request != _newsDetailRequest) throw StateError('资讯页面已关闭');
    return article;
  }

  void _cancelNews() {
    _newsRequest++;
    if (_newsStatus == GuestLoadStatus.loading) {
      _newsStatus = _news.isEmpty
          ? GuestLoadStatus.idle
          : GuestLoadStatus.ready;
    }
  }

  Future<void> _syncQuoteDemand({bool refresh = false}) async {
    final selected = _selected;
    final symbols = !_marketVisible
        ? const <String>[]
        : selected != null
        ? [selected.symbol]
        : ({for (final instrument in instruments) instrument.symbol}.toList()
            ..sort());
    final changed = !listEquals(symbols, _watchedSymbols);
    if (changed) _changeQuoteDemand(symbols);
    if (symbols.isNotEmpty && (changed || refresh)) await _loadQuotes();
  }

  void _changeQuoteDemand(List<String> symbols) {
    if (listEquals(symbols, _watchedSymbols)) return;
    _quoteRequest++;
    _loadingQuotes = false;
    _recoveringFeed = false;
    _clearLiveQuotes();
    _watchedSymbols = List.unmodifiable(symbols);
    _feedStatus = symbols.isEmpty
        ? GuestFeedStatus.inactive
        : GuestFeedStatus.connecting;
    _feed.watch(_watchedSymbols);
    _notify();
  }

  Future<void> _loadQuotes() async {
    if (_watchedSymbols.isEmpty || _loadingQuotes) return;
    final request = ++_quoteRequest;
    _loadingQuotes = true;
    try {
      final quotes = await _api.fetchQuotes(_watchedSymbols);
      if (request != _quoteRequest) return;
      for (final quote in quotes.values) {
        final symbol = quote.symbol;
        if (!_watchedSymbols.contains(symbol)) continue;
        final current = _quotes[symbol];
        final merged = current?.merge(quote) ?? quote;
        final staleSnapshot =
            quote.stale == true &&
            (current == null || !quote.isOlderThan(current));
        if (merged.price != current?.price || staleSnapshot) {
          _liveSymbols.remove(symbol);
        }
        _quotes[symbol] = merged;
      }
      _notify();
    } catch (_) {
      // A snapshot failure must not erase a received price or stop the feed.
    } finally {
      if (request == _quoteRequest) _loadingQuotes = false;
    }
  }

  void _onFeedUpdate(GuestFeedUpdate update) {
    if (!_marketVisible || _watchedSymbols.isEmpty) return;
    _feedStatus = update.status;
    if (update.status == GuestFeedStatus.live) {
      _applyPushes(update.quotes.values);
    } else {
      _clearLiveQuotes();
    }
    if (update.status == GuestFeedStatus.reconnecting) _recoveringFeed = true;
    if (_recoveringFeed && update.status == GuestFeedStatus.live) {
      _recoveringFeed = false;
      unawaited(_loadQuotes());
      unawaited(_loadCandles());
    }
    _notify();
  }

  void _applyPushes(Iterable<GuestQuote> quotes) {
    for (final quote in quotes) {
      final symbol = quote.symbol;
      if (!_watchedSymbols.contains(symbol)) continue;
      final previousPush = _lastPush[symbol];
      final previousSequence = previousPush?.version;
      final sequence = quote.version;
      if (previousPush != null &&
          (quote.isOlderThan(previousPush) ||
              (previousSequence != null &&
                  sequence != null &&
                  sequence < previousSequence))) {
        continue;
      }
      _lastPush[symbol] = previousPush?.merge(quote) ?? quote;

      final current = _quotes[symbol];
      _quotes[symbol] = current?.merge(quote) ?? quote;
      if (current != null && quote.isOlderThan(current)) continue;
      if (quote.stale == true) {
        _liveSymbols.remove(symbol);
      } else if (quote.price?.isFinite == true) {
        _liveSymbols.add(symbol);
      }
    }
  }

  void _clearLiveQuotes() {
    _lastPush.clear();
    _liveSymbols.clear();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _active = false;
    _cancelCatalog();
    _cancelCandles();
    _cancelNews();
    _newsDetailRequest++;
    _quoteRequest++;
    _clearLiveQuotes();
    unawaited(_feedSubscription.cancel());
    _feed.dispose();
    _api.close();
    super.dispose();
  }
}
