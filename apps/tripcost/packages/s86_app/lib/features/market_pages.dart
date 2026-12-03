import 'dart:async';
import 'dart:math' as math;
import 'chart/advanced_market_chart.dart';
import 'configured_page.dart'
    show
        ConfiguredCard,
        ConfiguredNav,
        ConfiguredNavAction,
        configuredNavigationActionRouter,
        configuredNavigationButtons,
        configuredNavigationHeight,
        configuredNavigationStyle,
        configuredNavigationSubActions,
        openConfiguredItem;
import 'trade_pages.dart' show PositionsPage;
import 'market_contract_sheet.dart';
import 'market_tick_history.dart';
export 'chart/advanced_market_chart.dart' show NativeMarketChart;
export 'chart/chart_models.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../core/gts2_trade_session.dart';
import '../core/mt5_market_session.dart';
import '../widgets/s86_widgets.dart';

const _quoteBase = '/violet/quotepush/quote';

String _marketContextIdentity(AppState state) {
  final mt5 = state.platform == 'MT5'
      ? '${state.api.languageHeader}:${state.marketWebSocketUrl}'
      : '';
  return '${identityHashCode(state)}:${state.api.apiBaseUrl}:${state.api.userId}:${state.platform}:${state.api.sessionGeneration}:${state.api.accessLineGeneration}:${state.account['id']}:${state.account['type']}:$mt5';
}

/// 列表和首页卡共用同一批量订阅实现，每个可见组件只建立一个连接。
mixin _RealtimeMarketQuotes<T extends StatefulWidget> on State<T> {
  Gts2TradeSession? _quoteSession;
  Mt5MarketSession? _mt5;
  List<Map<String, dynamic>> get quoteRows;
  set quoteRows(List<Map<String, dynamic>> value);
  Iterable<Map<String, dynamic>> get subscribedQuoteRows => quoteRows;
  bool get quoteRouteActive => ModalRoute.isCurrentOf(context) ?? true;
  bool get realtimeUnavailable => _quoteSession?.error != null;
  bool get noVisibleQuoteSymbols =>
      _quoteSession?.quoteSubscriptionErrorCode == 'NO_VISIBLE_SYMBOLS';
  Map<String, dynamic> displayGtsQuoteRow(Map<String, dynamic> row) =>
      noVisibleQuoteSymbols ||
          _quoteSession?.quoteSubscriptionRejected(textValue(row['symbol'])) ==
              true
      ? _withoutGtsQuote(row)
      : row;

  Gts2TradeSession createQuoteSession(AppState state) =>
      Gts2TradeSession(state);

  void pauseQuotesForReload() => _quoteSession?.close();

  void stopWatchingQuoteRows() {
    _quoteSession?.close();
    _mt5?.unwatch(this);
    _mt5 = null;
  }

  void disposeQuoteSession() {
    _mt5?.unwatch(this);
    _mt5 = null;
    final session = _quoteSession;
    _quoteSession = null;
    session?.removeListener(_quotesChanged);
    session?.dispose();
  }

  bool updateQuoteRoute() {
    if (quoteRouteActive) return true;
    stopWatchingQuoteRows();
    return false;
  }

  void watchQuoteRows() {
    if (!mounted || !quoteRouteActive) return;
    final state = AppScope.of(context);
    final symbols = subscribedQuoteRows
        .map((row) => textValue(row['symbol']))
        .where((symbol) => symbol.isNotEmpty)
        .toList();
    if (state.platform == 'MT5' && symbols.isNotEmpty) {
      if (!identical(_mt5, state.mt5Market)) disposeQuoteSession();
      _mt5 = state.mt5Market..watchList(this, _mt5QuotesChanged);
      return;
    }
    if (state.platform != 'GTS2' || symbols.isEmpty) {
      stopWatchingQuoteRows();
      return;
    }
    if (_mt5 != null) disposeQuoteSession();
    _quoteSession ??= createQuoteSession(state)..addListener(_quotesChanged);
    unawaited(
      _quoteSession!.watchSymbols(symbols).catchError((Object _) {
        if (mounted && quoteRouteActive) setState(() {});
      }),
    );
  }

  void _mt5QuotesChanged(List<Map<String, dynamic>> values) {
    if (!mounted || !quoteRouteActive) return;
    final quotes = {for (final row in values) row['symbol']: row};
    var changed = false;
    final rows = quoteRows.map((row) {
      final quote = quotes[row['symbol']];
      if (quote == null) return row;
      final merged = _mergeMt5ListQuote(row, quote);
      changed |= !identical(merged, row);
      return merged;
    }).toList();
    if (changed) setState(() => quoteRows = rows);
  }

  void _quotesChanged() {
    if (!mounted || !quoteRouteActive) return;
    final quotes = _quoteSession!.quotes;
    setState(() {
      quoteRows = quoteRows.map((row) {
        final display = displayGtsQuoteRow(row);
        if (!identical(display, row)) return display;
        final quote = quotes[textValue(row['symbol'])];
        if (quote == null) return row;
        final unavailable = quote['priceMode'] == 'unavailable';
        return <String, dynamic>{
          ...row,
          'price': unavailable ? null : quote['price'] ?? row['price'],
          'close': unavailable ? null : quote['price'] ?? row['close'],
          'bid': unavailable ? null : quote['bid'] ?? row['bid'],
          'ask': unavailable ? null : quote['ask'] ?? row['ask'],
          'spread': unavailable ? null : quote['spread'] ?? row['spread'],
          'timestamp': quote['time'],
          'pre_close': quote['prevClose'] ?? row['pre_close'],
          'change_rate': unavailable
              ? null
              : quote['changeRate'] ?? row['change_rate'],
          'change': unavailable ? null : quote['change'] ?? row['change'],
          'priceMode': quote['priceMode'],
          'price_mode': quote['priceMode'],
          'quoteStatus': quote['quoteStatus'],
          'quote_status': quote['quoteStatus'],
          'staleAt': quote['staleAt'],
        };
      }).toList();
    });
  }

  @override
  void dispose() {
    disposeQuoteSession();
    super.dispose();
  }
}

int? _mt5QuoteSeconds(dynamic value) {
  final number = marketNumber(value);
  if (number == null || !number.isFinite || number <= 0) return null;
  return number >= 1000000000000 ? number ~/ 1000 : number.toInt();
}

Map<String, dynamic> _mergeMt5ListQuote(
  Map<String, dynamic> row,
  Map<String, dynamic> quote,
) {
  final tick = _mt5QuoteSeconds(quote['timestamp']);
  final previous = _mt5QuoteSeconds(row['timestamp']);
  if (tick != null && previous != null && tick < previous) return row;
  final price = textValue(quote['price']).isEmpty
      ? quote['close']
      : quote['price'];
  final points = [...asMaps(row['points'])];
  if (tick != null && price != null && marketNumber(price)?.isFinite == true) {
    final tail = _mt5QuoteSeconds(points.lastOrNull?['timestamp']);
    final point = {'timestamp': quote['timestamp'], 'price': price};
    if (tail != null && tail ~/ 60 == tick ~/ 60) {
      points[points.length - 1] = point;
    } else if (tail == null || tick > tail) {
      points.add(point);
      if (points.length > 24) points.removeRange(0, points.length - 24);
    }
  }
  return {
    ...row,
    if (price != null) ...{'price': price, 'close': price},
    for (final key in ['bid', 'ask', 'spread', 'change_rate', 'timestamp'])
      if (quote[key] != null) key: quote[key],
    'points': points,
  };
}

double? marketNumber(dynamic value) => double.tryParse('$value');
String marketValue(dynamic value) =>
    value == null || '$value'.isEmpty ? '--' : '$value';
Color marketTone(BuildContext context, num value) {
  final greenUp = AppScope.of(context).greenUp;
  return (value >= 0) == greenUp
      ? const Color(0xff009e4a)
      : const Color(0xffea394c);
}

String _category(dynamic value) =>
    const {
      '1': 'Forex',
      '2': 'Commodities',
      '3': 'Stock',
      '4': 'Crypto',
      '5': 'Index',
      '6': 'Metals',
      '7': 'USStock',
      '8': 'HKStock',
    }['$value'] ??
    textValue(value);
String _gtsCategory(String value) => value == 'Index'
    ? 'Index'
    : value.isEmpty
    ? 'all'
    : value.toLowerCase();

/// 对应 H5 useCategoryTabs：配置组 ID、当前语言标题和 GTS2 固定顺序只解析一次。
List<Map<String, String>> marketCategoryTabs(
  BuildContext context,
  Map<String, dynamic> payload, {
  bool configuredFirst = false,
}) {
  final app = AppScope.of(context);
  final defaults = <Map<String, String>>[
    {'value': 'Commodities', 'label': app.t('goods')},
    {'value': 'Index', 'label': app.t('index_number')},
    {'value': 'Forex', 'label': app.t('foreign_exchange')},
    {'value': 'Crypto', 'label': app.t('encryption')},
  ];
  if (app.platform == 'GTS2' && !configuredFirst) return defaults;
  final items = asMaps(payload['items']);
  if (items.isEmpty) return defaults;
  String normalize(String language) =>
      language.replaceAll('_', '-').toLowerCase();
  final languages = {normalize(app.locale), normalize(app.api.languageHeader)};
  final tabs = <Map<String, String>>[];
  for (final item in items) {
    final value = _category(
      item['symbol_group'] ?? item['id'] ?? item['value'],
    );
    final translated = asMaps(item['title_i18n'])
        .where((text) => languages.contains(normalize(textValue(text['lang']))))
        .firstOrNull;
    final label = textValue(
      translated?['value'],
      textValue(
        defaults.where((tab) => tab['value'] == value).firstOrNull?['label'],
        textValue(item['title'] ?? item['name'] ?? item['label']),
      ),
    );
    if (value.isNotEmpty && label.isNotEmpty) {
      tabs.add({'value': value, 'label': label});
    }
  }
  return tabs;
}

class MarketCategoryTabs extends StatelessWidget {
  const MarketCategoryTabs({
    super.key,
    required this.payload,
    required this.value,
    required this.onChanged,
  });
  final Map<String, dynamic> payload;
  final String value;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final tabs = marketCategoryTabs(context, payload);
    final selected = tabs.any((tab) => tab['value'] == value)
        ? value
        : tabs.firstOrNull?['value'];
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          for (final tab in tabs)
            Padding(
              padding: const EdgeInsets.only(right: 20),
              child: Semantics(
                selected: tab['value'] == selected,
                button: true,
                child: InkWell(
                  onTap: () => onChanged(tab['value']!),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: selected == tab['value']
                              ? Theme.of(context).colorScheme.primary
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Text(
                      tab['label']!,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: selected == tab['value']
                            ? FontWeight.w500
                            : FontWeight.w400,
                        color: selected == tab['value']
                            ? null
                            : configuredColor(context, 'var(--color-text-2)'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Map<String, dynamic> _gtsQuote(Map<String, dynamic> raw) {
  final meta = asMap(raw['meta']);
  final quote = raw.containsKey('snapshot') ? asMap(raw['snapshot']) : raw;
  final data = <String, dynamic>{...meta, ...quote};
  final daily =
      asMaps(asMap(data['klines'])['D1']).lastOrNull ?? <String, dynamic>{};
  final row = <String, dynamic>{
    ...data,
    'symbol': data['symbol'],
    'name': data['name'],
    'display_name': data['displayName'] ?? data['display_name'],
    'source': 'gts2',
    'trade_status': data['tradeStatus'] ?? data['trade_status'],
    'bid': data['bid'],
    'ask': data['ask'],
    'close': data['price'],
    'change_rate': data['changeRate'],
    'is_watch_list': data['isWatchList'] ?? data['is_watch_list'] ?? false,
    'open': data['open'] ?? daily['o'],
    'high': data['high'] ?? daily['h'],
    'low': data['low'] ?? daily['l'],
    'prev_close': data['prevClose'],
    'pre_close': data['prevClose'],
    'change': data['change'],
    'timestamp': data['time'],
  };
  return _gtsQuoteUnavailable(row) ? _withoutGtsQuote(row) : row;
}

bool _gtsQuoteUnavailable(Map<String, dynamic> row) =>
    row['priceMode'] == 'unavailable' || row['price_mode'] == 'unavailable';

Map<String, dynamic> _withoutGtsQuote(Map<String, dynamic> row) => {
  ...row,
  for (final key in [
    'open',
    'high',
    'low',
    'close',
    'bid',
    'ask',
    'spread',
    'price',
    'change',
    'change_rate',
    'changeRate',
    'prev_close',
    'pre_close',
    'prevClose',
    'points',
    'timestamp',
    'time',
    'staleAt',
    'version',
  ])
    key: null,
  'priceMode': 'unavailable',
  'price_mode': 'unavailable',
  'quoteStatus': 'unavailable',
  'quote_status': 'unavailable',
};

bool _gtsRealtimeQuoteEligible(Map<String, dynamic> row) {
  final topics = row['topics'];
  return topics is! List || topics.contains('gts2.quote');
}

/// 两个行情平台按源协议请求；缺失报价保持为空，不能回退到其他平台。
Future<List<Map<String, dynamic>>> loadMarketItems(
  BuildContext context, {
  String kind = 'category',
  String category = '',
  String keyword = '',
  int limit = 100,
  String sortOrder = 'OrderDefault',
  String symbols = '',
  bool Function()? isCurrent,
  bool visibleInCurrentAccount = false,
}) async => (await _loadMarketPage(
  context,
  kind: kind,
  category: category,
  keyword: keyword,
  limit: limit,
  sortOrder: sortOrder,
  symbols: symbols,
  isCurrent: isCurrent,
  visibleInCurrentAccount: visibleInCurrentAccount,
)).items;

typedef _MarketPageToken = ({int offset, String? cursor});

class _MarketPage {
  const _MarketPage(this.items, {this.next, this.noVisibleSymbols = false});

  final List<Map<String, dynamic>> items;
  final _MarketPageToken? next;
  final bool noVisibleSymbols;
}

const _marketPageSize = 20;

Future<Map<String, dynamic>> _loadGts2MetadataPage(
  AppState state, {
  required String category,
  required int limit,
  String? cursor,
  Iterable<String>? symbols,
}) async => asMap(
  await state.api.get(
    '$_quoteBase/symbols',
    query: {
      'platform': 'gts2',
      'category': _gtsCategory(category),
      'limit': limit,
      'cursor': ?cursor,
      if (symbols != null) 'symbols': symbols.join(','),
    },
  ),
);

Future<Map<String, dynamic>> _loadGts2Snapshots(
  AppState state,
  Iterable<String> symbols, {
  int? limit,
}) async => asMap(
  await state.api.get(
    '$_quoteBase/snapshot',
    query: {
      'symbols': symbols.join(','),
      'accountMode': state.loggedIn ? 'current' : 'reference',
      'include': 'points',
      'pointsLimit': 24,
      'limit': ?limit,
    },
  ),
);

bool _gtsVisibilityRejected(String? code) => const {
  'SYMBOL_NOT_VISIBLE',
  'SYMBOL_NOT_FOUND',
  'NOT_FOUND',
}.contains(code);

Map<String, String> _gtsQuoteRejections(Map<String, dynamic> response) => {
  for (final row in asMaps(response['rejected']))
    textValue(row['symbol']): textValue(row['code']).trim().toUpperCase(),
};

List<Map<String, dynamic>> _mergeGts2DirectoryQuotes(
  Map<String, Map<String, dynamic>> directory,
  Iterable<Map<String, dynamic>> rows,
  Map<String, String> rejected, {
  required bool checkVisibility,
}) {
  final snapshots = <String, Map<String, dynamic>>{};
  for (final row in rows) {
    final metadata = asMap(row['meta']);
    final snapshot = row.containsKey('meta') ? asMap(row['snapshot']) : row;
    final quotedSymbol = textValue(snapshot['symbol']);
    final symbol = quotedSymbol.isEmpty
        ? textValue(metadata['symbol'])
        : quotedSymbol;
    if (!directory.containsKey(symbol)) continue;
    snapshots[symbol] = {...metadata, ...snapshot};
  }
  return [
    for (final entry in directory.entries)
      if (!checkVisibility || !_gtsVisibilityRejected(rejected[entry.key]))
        _mergeGts2DirectoryRow(
          entry.value,
          rejected.containsKey(entry.key)
              ? {'priceMode': 'unavailable'}
              : snapshots[entry.key] ?? const {},
        ),
  ];
}

Map<String, dynamic> _mergeGts2DirectoryRow(
  Map<String, dynamic> meta,
  Map<String, dynamic> snapshot,
) {
  final row = _gtsQuote({'meta': meta, 'snapshot': snapshot});
  row['symbol'] = meta['symbol'];
  for (final (field, value) in [
    ('name', meta['name']),
    ('display_name', meta['displayName'] ?? meta['display_name']),
    ('alias', meta['alias']),
  ]) {
    if (textValue(row[field]).isEmpty && value != null) row[field] = value;
  }
  return row;
}

Future<List<Map<String, dynamic>>> _loadClassicGts2Watchlist(
  AppState state,
  Map<String, dynamic> response,
  bool Function()? isCurrent,
) async {
  final rejected = _gtsQuoteRejections(response);
  final items = <String, Map<String, dynamic>>{};
  for (final raw in asMaps(response['items'])) {
    final row = _gtsQuote(raw);
    final symbol = textValue(row['symbol']);
    if (symbol.isEmpty || _gtsVisibilityRejected(rejected[symbol])) continue;
    items[symbol] = rejected.containsKey(symbol) ? _withoutGtsQuote(row) : row;
  }
  final recoverable = [
    for (final entry in rejected.entries)
      if (entry.key.isNotEmpty &&
          !items.containsKey(entry.key) &&
          !_gtsVisibilityRejected(entry.value))
        entry.key,
  ];
  if (recoverable.isEmpty || isCurrent?.call() == false) {
    return items.values.toList();
  }
  final metadata = await _loadGts2MetadataPage(
    state,
    category: 'all',
    symbols: recoverable,
    limit: recoverable.length,
  );
  if (isCurrent?.call() == false) return [];
  for (final meta in asMaps(metadata['symbols'])) {
    final symbol = textValue(meta['symbol']);
    if (!recoverable.contains(symbol)) continue;
    items[symbol] = _mergeGts2DirectoryRow(meta, {
      'priceMode': 'unavailable',
      'isWatchList': true,
    });
  }
  return items.values.toList();
}

Future<List<Map<String, dynamic>>> _loadGts2SearchCatalog(
  AppState state,
  bool Function() isCurrent,
) async {
  final symbols = <String, Map<String, dynamic>>{};
  final cursors = <String>{};
  String? cursor;
  do {
    final data = await _loadGts2MetadataPage(
      state,
      category: 'all',
      limit: 1000,
      cursor: cursor,
    );
    if (!isCurrent()) return [];
    final rows = asMaps(data['symbols']).indexed.map((entry) {
      final (index, row) = entry;
      return (index: index, row: row, sort: marketNumber(row['sort']));
    }).toList();
    // 目录页提供完整排序值时沿用其顺序。同序和排序值缺失时保留服务端次序。
    if (rows.every((entry) => entry.sort?.isFinite == true)) {
      rows.sort((a, b) {
        final order = a.sort!.compareTo(b.sort!);
        return order == 0 ? a.index.compareTo(b.index) : order;
      });
    }
    for (final entry in rows) {
      final symbol = textValue(entry.row['symbol']);
      if (symbol.isNotEmpty) symbols[symbol] = entry.row;
    }
    final next = data['nextCursor'];
    cursor = next is String && next.isNotEmpty ? next : null;
    if (cursor != null && !cursors.add(cursor)) {
      throw StateError(state.t('gts2_market_load_failed'));
    }
  } while (cursor != null);
  return symbols.values.toList();
}

Future<_MarketPage> _searchGts2Catalog(
  AppState state,
  List<Map<String, dynamic>> catalog, {
  required String keyword,
  required int offset,
  required bool Function() isCurrent,
}) async {
  final term = keyword.toLowerCase();
  final matches = catalog
      .where(
        (row) => [
          row['symbol'],
          row['name'],
          row['displayName'] ?? row['display_name'],
        ].any((value) => textValue(value).toLowerCase().contains(term)),
      )
      .toList();
  final requested = matches
      .skip(offset)
      .take(_marketPageSize)
      .map((row) => textValue(row['symbol']))
      .toList();
  if (requested.isEmpty) return const _MarketPage([]);
  final metadata = await _loadGts2MetadataPage(
    state,
    category: 'all',
    symbols: requested,
    limit: requested.length,
  );
  if (!isCurrent()) return const _MarketPage([]);
  final confirmed = {
    for (final row in asMaps(metadata['symbols']))
      textValue(row['symbol']): row,
  };
  final directory = {
    for (final symbol in requested) symbol: ?confirmed[symbol],
  };
  final nextOffset = offset + requested.length;
  final _MarketPageToken? next = nextOffset < matches.length
      ? (offset: nextOffset, cursor: null)
      : null;
  if (directory.isEmpty) return _MarketPage(const [], next: next);
  final data = await _loadGts2Snapshots(
    state,
    directory.keys,
    limit: directory.length,
  );
  if (!isCurrent()) return const _MarketPage([]);
  final rejected = _gtsQuoteRejections(data);
  return _MarketPage(
    _mergeGts2DirectoryQuotes(
      directory,
      asMaps(data['items']),
      rejected,
      checkVisibility: true,
    ),
    next: next,
  );
}

List<Map<String, dynamic>> _mergeMarketPageRows(
  List<Map<String, dynamic>> current,
  List<Map<String, dynamic>> incoming,
) {
  final rows = {for (final item in current) textValue(item['symbol']): item};
  for (final item in incoming) {
    final symbol = textValue(item['symbol']);
    if (symbol.isEmpty) continue;
    final prior = rows[symbol];
    if (prior == null) {
      rows[symbol] = item;
    } else {
      // 保留已有条目身份及用户已经修改的自选状态。
      final selected = prior['is_watch_list'];
      prior.addAll(item);
      if (selected != null) prior['is_watch_list'] = selected;
    }
  }
  return rows.values.toList();
}

Future<_MarketPage> _loadMarketPage(
  BuildContext context, {
  required String kind,
  String category = '',
  required String keyword,
  required int limit,
  required String sortOrder,
  String symbols = '',
  _MarketPageToken? page,
  bool Function()? isCurrent,
  bool visibleInCurrentAccount = false,
}) async {
  final state = AppScope.of(context);
  final platform = state.platform;
  final cursor = page?.cursor;
  if (platform.isEmpty) throw StateError('服务尚未返回交易平台，请重试初始化');
  if (platform == 'GTS2') {
    _MarketPageToken? continuation(Map<String, dynamic> response) {
      final next = response['nextCursor'];
      return page != null && next is String && next.isNotEmpty
          ? (offset: 0, cursor: next)
          : null;
    }

    final common = <String, dynamic>{
      'platform': 'gts2',
      'accountMode': state.loggedIn ? 'current' : 'reference',
      'include': 'points',
      'pointsLimit': 24,
      'limit': limit,
      'cursor': ?cursor,
    };
    if (page != null || category.isNotEmpty) {
      common['category'] = _gtsCategory(category);
    }
    if (keyword.isNotEmpty) common['keyword'] = keyword;
    if (kind == 'optional' ||
        kind == 'hot' ||
        kind == 'recommend' ||
        keyword.isNotEmpty) {
      final suffix = kind == 'optional'
          ? 'watchlist'
          : kind == 'hot'
          ? 'hot-symbols'
          : 'watchable-symbols';
      final response = asMap(
        await state.api.get('$_quoteBase/$suffix', query: common),
      );
      return _MarketPage(
        kind == 'optional' && visibleInCurrentAccount
            ? await _loadClassicGts2Watchlist(state, response, isCurrent)
            : asMaps(response['items']).map(_gtsQuote).toList(),
        next: continuation(response),
      );
    }
    final metadata = await _loadGts2MetadataPage(
      state,
      category: category,
      limit: limit,
      cursor: cursor,
    );
    final directory = <String, Map<String, dynamic>>{};
    for (final row in asMaps(metadata['symbols'])) {
      final symbol = textValue(row['symbol']);
      if (symbol.isNotEmpty) directory[symbol] = row;
    }
    final symbols = directory.keys.toList();
    final snapshots = <Map<String, dynamic>>[];
    final rejected = <String, String>{};
    for (var start = 0; start < symbols.length; start += 40) {
      if (isCurrent?.call() == false) {
        return const _MarketPage([]);
      }
      final response = await _loadGts2Snapshots(
        state,
        symbols.skip(start).take(40),
        limit: page == null ? null : limit,
      );
      snapshots.addAll(asMaps(response['items']));
      if (visibleInCurrentAccount) {
        rejected.addAll(_gtsQuoteRejections(response));
      }
    }
    final items = _mergeGts2DirectoryQuotes(
      directory,
      snapshots,
      rejected,
      checkVisibility: visibleInCurrentAccount,
    );
    if (visibleInCurrentAccount) {
      final order = {for (final (index, item) in items.indexed) item: index};
      items.sort((left, right) {
        final a = marketNumber(directory[left['symbol']]?['sort']);
        final b = marketNumber(directory[right['symbol']]?['sort']);
        final comparison = a?.isFinite == true && b?.isFinite == true
            ? a!.compareTo(b!)
            : 0;
        return comparison == 0
            ? order[left]!.compareTo(order[right]!)
            : comparison;
      });
    }
    return _MarketPage(
      items,
      next: continuation(metadata),
      noVisibleSymbols: directory.isNotEmpty && items.isEmpty,
    );
  }
  final path = keyword.isNotEmpty
      ? 'search_symbol'
      : switch (kind) {
          'optional' => 'get_symbol_watch_list',
          'hot' => 'get_hot_symbol',
          'recommend' => 'get_watch_symbol',
          _ => 'get_symbols_data',
        };
  final hotPage = page != null && kind == 'hot';
  final response = asMap(
    await state.api.get(
      '/violet/marketdata/$path',
      query: {
        'platform': 'MT5',
        if (page == null || keyword.isEmpty) 'need_points': true,
        if (!hotPage) ...{
          'limit': limit,
          'sort_order': sortOrder,
          if (page != null) 'offset': page.offset,
        },
        if (category.isNotEmpty) 'symbol_group': category,
        if (keyword.isNotEmpty) 'keyword': keyword,
        if (symbols.isNotEmpty) 'symbols': symbols,
      },
    ),
  );
  final raw = response['symbols'];
  final items = asMaps(raw);
  final received = raw is List ? raw.length : 0;
  final nextOffset = (page?.offset ?? 0) + received;
  final count = marketNumber(response['count']);
  return _MarketPage(
    items,
    next:
        page != null &&
            !hotPage &&
            received > 0 &&
            count != null &&
            count.isFinite &&
            nextOffset < count
        ? (offset: nextOffset, cursor: null)
        : null,
  );
}

Future<void> toggleMarketFavorite(
  BuildContext context,
  Map<String, dynamic> item,
) async {
  final state = AppScope.of(context);
  if (!state.loggedIn) {
    await openLink(context, '/mine/login');
    return;
  }
  final symbol = textValue(item['symbol']);
  if (symbol.isEmpty) return;
  final owner = _marketContextIdentity(state);
  final key = (state, state.api.sessionGeneration, symbol);
  final pending = _marketWatchlistWrites[key];
  if (pending != null) {
    final selected = await pending;
    if (selected != null && _marketContextIdentity(state) == owner) {
      item['is_watch_list'] = selected;
    }
    return;
  }
  await _writeMarketWatchlist(
    state,
    [symbol],
    selected: item['is_watch_list'] != true,
    onAccepted: (selected) => item['is_watch_list'] = selected,
  );
}

final _marketWatchlistWrites = <(AppState, int, String), Future<bool?>>{};

Future<void> _writeMarketWatchlist(
  AppState state,
  List<String> symbols, {
  required bool selected,
  void Function(bool selected)? onAccepted,
}) async {
  final owner = _marketContextIdentity(state);
  final generation = state.api.sessionGeneration;
  final keys = {for (final symbol in symbols) (state, generation, symbol)};
  if (keys.any(_marketWatchlistWrites.containsKey)) {
    throw StateError('自选正在更新，请稍后重试');
  }
  final result = Completer<bool?>();
  for (final key in keys) {
    _marketWatchlistWrites[key] = result.future;
  }
  try {
    if (state.platform == 'GTS2') {
      final body = <String, dynamic>{'platform': 'gts2', 'symbols': symbols};
      if (selected) {
        await state.api.post('$_quoteBase/watchlist', body);
      } else {
        await state.api.delete('$_quoteBase/watchlist', body: body);
      }
    } else if (state.platform == 'MT5') {
      await state.api.post(
        '/violet/marketdata/${selected ? 'add' : 'delete'}_symbol_watch_list',
        {'platform': 'MT5', 'symbol_name': symbols},
      );
    } else {
      throw StateError('交易平台尚未确认');
    }
    if (_marketContextIdentity(state) == owner) {
      onAccepted?.call(selected);
      result.complete(selected);
      state.marketWatchlistChanged();
    }
  } finally {
    for (final key in keys) {
      _marketWatchlistWrites.remove(key);
    }
    if (!result.isCompleted) result.complete(null);
  }
}

/// 推荐卡与既有自选卡共用源批量添加协议，选择草稿不进入请求。
Future<void> _addMarketWatchlist(AppState app, List<String> symbols) =>
    _writeMarketWatchlist(app, symbols, selected: true);

void _openMarketItem(
  BuildContext context,
  Map<String, dynamic> item, {
  bool modern = false,
}) {
  AppScope.of(context).selectMarketSymbol(item);
  openLink(
    context,
    modern ? '/market2/detail' : '/market/detail',
    params: {'symbol': item['symbol']},
  );
}

class MarketQuoteRow extends StatelessWidget {
  const MarketQuoteRow({
    super.key,
    required this.item,
    this.spread = false,
    this.favorite = false,
    this.onFavorite,
    this.rank,
    this.modern = true,
    this.variant = '',
    this.onTap,
    this.showLine = true,
    this.rankingInset = 16,
  });
  final Map<String, dynamic> item;
  final bool spread, favorite;
  final int? rank;
  final double rankingInset;
  final bool modern;
  final String variant;
  final VoidCallback? onTap;
  final bool showLine;
  final VoidCallback? onFavorite;
  @override
  Widget build(BuildContext context) {
    final symbol = textValue(item['symbol']);
    if (variant == 'categorymarket_2' ||
        variant == 'categorymarket_3' ||
        variant == 'selfmarket_3') {
      return _ConfiguredMarketQuote(
        item: item,
        style: variant,
        onTap: onTap ?? () => _openMarketItem(context, item),
      );
    }
    if (!modern) {
      return _ClassicMarketQuote(
        item: item,
        spread: spread,
        showLine: showLine,
        rank: rank,
        favorite: favorite,
        onFavorite: onFavorite,
        onTap: onTap ?? () => _openMarketItem(context, item),
      );
    }
    if (rank != null || favorite) {
      return _Market2SymbolQuote(
        item: item,
        rank: rank,
        favorite: favorite,
        onFavorite: onFavorite,
        onTap: onTap ?? () => _openMarketItem(context, item, modern: true),
        horizontalInset: rankingInset,
      );
    }
    final state = AppScope.of(context);
    final chinese = state.locale == 'zh-CN' || state.locale == 'zh-TW';
    final code = textValue(item['name'], symbol);
    final auxiliary = textValue(
      chinese ? item['alias'] : item['display_name'] ?? item['displayName'],
    );
    final noGtsAlias =
        item['source'] == 'gts2' && textValue(item['alias']).isEmpty;
    final hasName =
        !noGtsAlias &&
        auxiliary.isNotEmpty &&
        auxiliary != code &&
        auxiliary != symbol;
    final name = noGtsAlias
        ? symbol
        : hasName
        ? auxiliary
        : code;
    final secondary = hasName ? code : '';
    final available =
        item['price_mode'] != 'unavailable' &&
        item['priceMode'] != 'unavailable';
    final rate = available
        ? marketNumber(textValue(item['change_rate']).replaceAll('%', ''))
        : null;
    final tone = rate == null || rate == 0
        ? configuredColor(context, 'var(--color-text-3)')
        : marketTone(context, rate);
    final changeText = rate == null
        ? '--'
        : '${rate > 0 ? '+' : ''}${rate.toStringAsFixed(2)}%';
    String price(dynamic raw) {
      if (!available || raw == null || '$raw'.isEmpty) return '--';
      final number = marketNumber(raw);
      if (number == null) return '$raw';
      final fraction = '$raw'.contains('.') ? '$raw'.split('.').last.length : 0;
      return NumberFormat(
        '#,##0${fraction > 0 ? '.${'0' * fraction}' : ''}',
        'en_US',
      ).format(number);
    }

    final bid = item['bid'] ?? item['close'] ?? item['price'];
    final ask = item['ask'] ?? item['close'] ?? item['price'];
    String spreadValue() {
      if (!available) return '--';
      if (marketNumber(item['spread']) != null) return '${item['spread']}';
      final b = marketNumber(bid), a = marketNumber(ask);
      if (b == null || a == null) return '--';
      final digits = int.tryParse('${item['digits']}') ?? 0;
      return ((a - b) * math.pow(10, digits.clamp(0, 16))).round().toString();
    }

    return InkWell(
      onTap: onTap ?? () => _openMarketItem(context, item, modern: true),
      child: Container(
        height: spread ? 76 : 64,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: configuredColor(context, 'var(--color-bg)'),
          gradient: spread || rate == null || rate == 0
              ? null
              : LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Colors.transparent,
                    configuredColor(
                      context,
                      (rate > 0) == state.greenUp
                          ? 'var(--color-success-soft)'
                          : 'var(--color-danger-soft)',
                    ),
                  ],
                  stops: const [.42, 1],
                ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name.isEmpty ? symbol : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  if (secondary.isNotEmpty)
                    Text(
                      secondary,
                      maxLines: 1,
                      style: TextStyle(
                        color: Theme.of(context).disabledColor,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            if (spread)
              SizedBox(
                width: 208,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Row(
                      children: [
                        for (final key in ['bid', 'ask'])
                          Expanded(
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              height: 34,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: tone,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                price(key == 'bid' ? bid : ask),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        spreadValue(),
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              SizedBox(
                width: 86,
                child: Text(
                  price(bid),
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 72,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tone,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  changeText,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 搜索排行与添加自选沿源 SymbolRow，普通行情列仍由 ListItem 渲染。
class _Market2SymbolQuote extends StatelessWidget {
  const _Market2SymbolQuote({
    required this.item,
    this.rank,
    required this.favorite,
    required this.horizontalInset,
    this.onFavorite,
    this.onTap,
  });
  final Map<String, dynamic> item;
  final int? rank;
  final bool favorite;
  final double horizontalInset;
  final VoidCallback? onFavorite, onTap;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final symbol = textValue(item['symbol'], '--');
    final code = textValue(item['name']).isEmpty
        ? symbol
        : textValue(item['name']);
    String normalized(dynamic value) {
      final text = textValue(value).trim();
      return text == '--' ? '' : text;
    }

    final alias = normalized(item['alias']);
    final display = normalized(item['display_name'] ?? item['displayName']);
    final candidates = item['source'] == 'gts2'
        ? (app.locale == 'zh-CN' || app.locale == 'zh-TW'
              ? [alias, display]
              : [display])
        : (app.locale == 'zh-CN' ? [alias] : <String>[]);
    final auxiliary =
        candidates
            .where(
              (value) => value.isNotEmpty && value != code && value != symbol,
            )
            .firstOrNull ??
        '';
    final available =
        item['price_mode'] != 'unavailable' &&
        item['priceMode'] != 'unavailable';
    final rate = available
        ? marketNumber(textValue(item['change_rate']).replaceAll('%', ''))
        : null;
    final muted = configuredColor(context, 'var(--color-text-3)');
    return InkWell(
      key: ValueKey('market2-symbol-row-$symbol'),
      onTap:
          onTap ??
          () =>
              openLink(context, '/market2/detail', params: {'symbol': symbol}),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: horizontalInset),
        child: SizedBox(
          height: 61.5385,
          child: Row(
            children: [
              SizedBox(
                width: 30.7692,
                child: favorite
                    ? IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 26.9231),
                        alignment: Alignment.centerLeft,
                        onPressed: onFavorite,
                        tooltip: app.t('optional'),
                        iconSize: 19.2308,
                        icon: Icon(
                          item['is_watch_list'] == true
                              ? Icons.star
                              : Icons.star_border,
                          color: item['is_watch_list'] == true
                              ? Theme.of(context).colorScheme.primary
                              : muted,
                        ),
                      )
                    : Text(
                        '$rank',
                        style: TextStyle(
                          fontSize: 15.3846,
                          height: 19.2308 / 15.3846,
                          fontWeight: FontWeight.w500,
                          color: switch (rank) {
                            1 => const Color(0xffea394c),
                            2 => const Color(0xffff7418),
                            3 => const Color(0xffffc21a),
                            _ => muted,
                          },
                        ),
                      ),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      code,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.4615,
                        height: 19.2308 / 13.4615,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (auxiliary.isNotEmpty)
                      Text(
                        auxiliary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5385,
                          height: 17.3077 / 11.5385,
                          color: muted,
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(
                width: 92.3077,
                child: Text(
                  available ? marketValue(item['bid']) : '--',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontSize: 13.4615,
                    height: 19.2308 / 13.4615,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              SizedBox(
                width: 69.2308,
                child: Text(
                  rate == null
                      ? '--'
                      : '${rate > 0 ? '+' : ''}${rate.toStringAsFixed(2)}%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 13.4615,
                    height: 19.2308 / 13.4615,
                    fontWeight: FontWeight.w500,
                    color: rate == null || rate == 0
                        ? muted
                        : marketTone(context, rate),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClassicMarketQuote extends StatelessWidget {
  const _ClassicMarketQuote({
    required this.item,
    this.spread = false,
    this.showLine = true,
    this.rank,
    this.favorite = false,
    this.onFavorite,
    this.onTap,
  });
  final Map<String, dynamic> item;
  final bool spread, showLine, favorite;
  final int? rank;
  final VoidCallback? onFavorite, onTap;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final name = textValue(item['name'], textValue(item['symbol']));
    final alias = textValue(
      app.locale.startsWith('zh')
          ? item['alias']
          : item['display_name'] ?? item['displayName'],
    );
    final rate = marketNumber(
      textValue(item['change_rate']).replaceAll('%', ''),
    );
    final color = rate == null || rate == 0
        ? configuredColor(context, 'var(--color-text-3)')
        : marketTone(context, rate);
    final available =
        item['priceMode'] != 'unavailable' &&
        item['price_mode'] != 'unavailable';
    String value(dynamic raw) => available ? marketValue(raw) : '--';
    final points = item['points'] is List
        ? (item['points'] as List)
              .map(
                (point) => marketNumber(point is Map ? point['price'] : point),
              )
              .whereType<double>()
              .where((point) => point.isFinite)
              .toList()
        : <double>[];
    return InkWell(
      onTap:
          onTap ??
          () => openLink(
            context,
            '/market/detail',
            params: {'symbol': item['symbol']},
          ),
      child: Container(
        key: const ValueKey('market-classic-quote'),
        height: rank == null ? 64 : 42,
        padding: EdgeInsets.symmetric(horizontal: rank == null ? 14 : 12),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).dividerColor,
              width: .5,
            ),
          ),
        ),
        child: Row(
          children: [
            if (rank != null)
              SizedBox(
                width: 26,
                child: Text(
                  '$rank',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: rank == 1
                        ? const Color(0xffffa24a)
                        : rank == 2
                        ? const Color(0xffa9afb8)
                        : rank == 3
                        ? const Color(0xffbb956f)
                        : null,
                  ),
                ),
              ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: rank == null ? 15 : 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (alias.isNotEmpty && alias != name)
                    Text(
                      alias,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: configuredColor(context, 'var(--color-text-3)'),
                      ),
                    ),
                ],
              ),
            ),
            if (showLine && rank == null && !favorite)
              SizedBox(
                width: spread ? 35 : 50,
                height: 28,
                child: CustomPaint(
                  key: const ValueKey('market-trend-line'),
                  painter: _QuoteTrendPainter(points, color),
                ),
              ),
            const SizedBox(width: 8),
            if (spread) ...[
              for (final key in ['ask', 'spread', 'bid'])
                SizedBox(
                  width: key == 'spread' ? 30 : 64,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value(item[key]),
                      style: TextStyle(
                        fontSize: key == 'spread' ? 11 : 14,
                        color: key == 'spread'
                            ? configuredColor(context, 'var(--color-text-2)')
                            : color,
                      ),
                    ),
                  ),
                ),
            ] else ...[
              SizedBox(
                width: rank == null ? 72 : 98,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value(item['bid'] ?? item['price'] ?? item['close']),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: rank == null ? 68 : 70,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: rank == null ? color : null,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  !available || rate == null
                      ? '--'
                      : '${rate > 0 ? '+' : ''}${textValue(item['change_rate']).replaceAll('%', '')}%',
                  style: TextStyle(
                    fontSize: rank == null ? 13 : 14,
                    fontWeight: FontWeight.w500,
                    color: rank == null ? Colors.white : color,
                  ),
                ),
              ),
            ],
            if (favorite)
              SizedBox(
                width: 32,
                child: IconButton(
                  onPressed: onFavorite,
                  padding: EdgeInsets.zero,
                  iconSize: 20,
                  icon: Icon(
                    item['is_watch_list'] == true
                        ? Icons.star
                        : Icons.star_border,
                    color: item['is_watch_list'] == true
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _QuoteTrendPainter extends CustomPainter {
  const _QuoteTrendPainter(this.points, this.color);
  final List<double> points;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final min = points.reduce(math.min), max = points.reduce(math.max);
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x =
          size.width / 28 +
          i * (size.width - size.width / 14) / (points.length - 1);
      final y = min == max
          ? size.height / 2
          : size.height -
                4 -
                (points[i] - min) / (max - min) * (size.height - 8);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      Path.from(path)
        ..lineTo(size.width - size.width / 28, size.height - 4)
        ..lineTo(size.width / 28, size.height - 4)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .15), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = .75,
    );
  }

  @override
  bool shouldRepaint(covariant _QuoteTrendPainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.color != color;
}

class _ConfiguredMarketQuote extends StatelessWidget {
  const _ConfiguredMarketQuote({
    required this.item,
    required this.style,
    this.onTap,
  });
  final Map<String, dynamic> item;
  final String style;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final name = textValue(item['name'], textValue(item['symbol']));
    final alias = textValue(item['alias']);
    final icon = textValue(item['icon'] ?? item['currency_base_icon']);
    final overlay = textValue(item['currency_profit_icon']);
    final available =
        item['price_mode'] != 'unavailable' &&
        item['priceMode'] != 'unavailable';
    final rate = available
        ? marketNumber(textValue(item['change_rate']).replaceAll('%', ''))
        : null;
    final solid = style == 'categorymarket_2';
    final color = rate == null
        ? Theme.of(context).disabledColor
        : rate >= 0
        ? const Color(0xff00c2b8)
        : const Color(0xffff5177);
    final price = available
        ? marketValue(item['bid'] ?? item['price'] ?? item['close'])
        : '--';
    var hash = 0;
    for (final code in name.codeUnits) {
      hash = code + ((hash << 5) - hash);
    }
    const palette = [
      Color(0xfff4a261),
      Color(0xffe76f51),
      Color(0xff2a9d8f),
      Color(0xff264653),
      Color(0xffe9c46a),
      Color(0xffd4a373),
      Color(0xff00c2b8),
      Color(0xffff5177),
    ];
    final iconColor = palette[hash.abs() % palette.length];
    if (style == 'selfmarket_3') {
      return InkWell(
        onTap: onTap,
        child: Padding(
          key: const ValueKey('market-quote-selfmarket_3'),
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipOval(
                child: icon.isNotEmpty
                    ? S86Image(icon, width: 36, height: 36)
                    : Container(
                        width: 36,
                        height: 36,
                        color: iconColor.withValues(alpha: .1),
                        alignment: Alignment.center,
                        child: Text(
                          name.isEmpty ? '?' : name[0].toUpperCase(),
                          style: TextStyle(
                            color: iconColor,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (alias.isNotEmpty)
                      Text(
                        alias,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: configuredColor(
                            context,
                            'var(--color-text-3)',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 85,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '\$$price',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: .1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        rate == null ? '--' : '${rate >= 0 ? '+' : ''}$rate%',
                        style: TextStyle(fontSize: 12, color: color),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return InkWell(
      onTap:
          onTap ??
          () => openLink(
            context,
            '/market/detail',
            params: {'symbol': item['symbol']},
          ),
      child: Padding(
        key: ValueKey('market-quote-$style'),
        padding: EdgeInsets.symmetric(
          horizontal: 14,
          vertical: solid ? 10 : 12,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 32,
              height: 32,
              child: Stack(
                children: [
                  ClipOval(
                    child: icon.isNotEmpty
                        ? S86Image(icon, width: 32, height: 32)
                        : Container(
                            width: 32,
                            height: 32,
                            color: iconColor,
                            alignment: Alignment.center,
                            child: Text(
                              name.isEmpty ? '?' : name[0].toUpperCase(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                  ),
                  if (overlay.isNotEmpty)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: ClipOval(
                        child: S86Image(overlay, width: 16, height: 16),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: RichText(
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  children: [
                    TextSpan(
                      text: name.split('/').first,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (alias.isNotEmpty)
                      TextSpan(
                        text: ' / $alias',
                        style: TextStyle(
                          fontSize: 12,
                          color: configuredColor(
                            context,
                            'var(--color-text-3)',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              flex: 0,
              child: Text(
                price,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Container(
              width: solid ? 64 : 68,
              height: solid ? 32 : 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: solid ? color : color.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(solid ? 6 : 4),
              ),
              child: Text(
                rate == null ? '--' : '${rate >= 0 ? '+' : ''}$rate%',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: solid ? Colors.white : color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MarketPage extends StatefulWidget {
  const MarketPage({
    super.key,
    this.page,
    this.modern = true,
    this.initialTabIndex,
    this.onSelectSymbol,
  });
  final Map<String, dynamic>? page;
  final bool modern;
  final int? initialTabIndex;
  final ValueChanged<String>? onSelectSymbol;
  @override
  State<MarketPage> createState() => _MarketPageState();
}

class _MarketPageState extends State<MarketPage>
    with _RealtimeMarketQuotes<MarketPage> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _consumedCursors = <String>{};
  _MarketPageToken? _next;
  String _categoryValue = 'optional',
      _sort = 'default',
      _filter = 'all',
      _marketStatus = 'all',
      _identity = '';
  List<Map<String, dynamic>> _items = [];
  bool _loading = true, _spread = true, _recommend = false;
  bool _styleTouched = false, _recommendAdding = false;
  bool _loadingMore = false, _pageError = false;
  int _classicTab = 0, _recommendPage = 0;
  String? _error;
  int _generation = 0, _watchlistRevision = 0;
  @override
  void initState() {
    super.initState();
    if (widget.modern) {
      _scroll.addListener(_maybeLoadMore);
      _restoreStyle();
    } else {
      _classicTab = widget.initialTabIndex ?? 0;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _restoreStyle() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final spread = prefs.getString('s86.market2.listStyle') != 'standard';
      if (mounted && !_styleTouched) setState(() => _spread = spread);
    } catch (_) {
      // 与源禁用存储时一致，保持默认点差模式。
    }
  }

  @override
  void didUpdateWidget(covariant MarketPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.modern &&
        widget.initialTabIndex != null &&
        oldWidget.initialTabIndex != widget.initialTabIndex) {
      _classicTab = widget.initialTabIndex!;
      _categoryValue = 'optional';
    }
    if (widget.modern &&
        oldWidget.page.toString() != widget.page.toString() &&
        !_tabs().any((tab) => tab['value'] == _categoryValue)) {
      _categoryValue = 'optional';
      // 沿原请求代次使旧分类的在途结果失效。
      _load();
    }
  }

  @override
  List<Map<String, dynamic>> get quoteRows => _items;
  @override
  set quoteRows(List<Map<String, dynamic>> value) => _items = value;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!updateQuoteRoute()) return;
    final s = AppScope.of(context);
    final identity = '${_marketContextIdentity(s)}:${s.loggedIn}';
    if (_identity.isEmpty &&
        widget.initialTabIndex == null &&
        textValue(asMap(ModalRoute.of(context)?.settings.arguments)['tab']) ==
            'market') {
      _classicTab = 1;
      _categoryValue = _tabs().skip(1).firstOrNull?['value'] ?? 'Commodities';
    }
    if (_identity != identity ||
        widget.modern &&
            _categoryValue == 'optional' &&
            _watchlistRevision != s.marketWatchlistRevision) {
      _identity = identity;
      _recommendAdding = false;
      _load();
    } else if (_items.isNotEmpty) {
      watchQuoteRows();
    }
  }

  void _maybeLoadMore() {
    if (!mounted ||
        !quoteRouteActive ||
        _pageError ||
        !_scroll.hasClients ||
        !_scroll.position.hasContentDimensions ||
        _scroll.position.extentAfter > 80) {
      return;
    }
    unawaited(_load(more: true));
  }

  Future<void> _load({bool more = false}) async {
    if (!mounted) return;
    if (more && (_next == null || _loading || _loadingMore)) return;
    final generation = more ? _generation : ++_generation;
    if (!widget.modern) {
      setState(() {
        _loading = false;
        _error = null;
        _items = [];
      });
      return;
    }
    final state = AppScope.of(context);
    final identity = '${_marketContextIdentity(state)}:${state.loggedIn}';
    if (more && identity != _identity) return;
    final optional = _categoryValue == 'optional';
    if (!more && optional) _watchlistRevision = state.marketWatchlistRevision;
    final page = more ? _next! : (offset: 0, cursor: null);
    bool current() =>
        mounted &&
        generation == _generation &&
        identical(AppScope.of(context), state) &&
        identity == '${_marketContextIdentity(state)}:${state.loggedIn}';
    setState(() {
      _pageError = false;
      _loadingMore = more;
      if (!more) {
        _loading = true;
        _error = null;
        _next = null;
        _items = [];
        _recommend = false;
        _recommendAdding = false;
        _consumedCursors.clear();
      }
    });
    try {
      var recommend = optional && !state.loggedIn;
      var items = <Map<String, dynamic>>[];
      _MarketPageToken? next;
      if (!recommend) {
        final result = await _loadMarketPage(
          context,
          kind: optional ? 'optional' : 'category',
          category: optional
              ? (_filter == 'all' ? '' : _filter)
              : _categoryValue,
          keyword: '',
          limit: _marketPageSize,
          sortOrder: switch (_sort) {
            'change-asc' => 'OrderAsce',
            'change-desc' => 'OrderDesce',
            _ => 'OrderDefault',
          },
          page: page,
          isCurrent: current,
        );
        if (!current()) return;
        items = result.items;
        next = result.next;
        final cursor = next?.cursor;
        if (cursor != null &&
            (cursor == page.cursor || _consumedCursors.contains(cursor))) {
          throw StateError(state.t('gts2_market_load_failed'));
        }
      }
      if (optional && _items.isEmpty && items.isEmpty && next == null) {
        if (!mounted || !current()) return;
        recommend = true;
        items = await loadMarketItems(context, kind: 'recommend');
      }
      if (!current()) return;
      if (!recommend && quoteRouteActive && items.isNotEmpty) {
        state.selectMarketSymbol(items.first, onlyIfUnset: true);
      }
      setState(() {
        _items = recommend
            ? _balancedRecommendations(items)
            : _mergeMarketPageRows(_items, items);
        _recommend = recommend;
        if (recommend) _recommendPage = 0;
        _next = next;
        if (page.cursor case final cursor?) _consumedCursors.add(cursor);
        _loading = false;
        _loadingMore = false;
      });
      watchQuoteRows();
      if (_next != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (current()) _maybeLoadMore();
        });
      }
    } catch (e) {
      if (current()) {
        setState(() {
          if (more) {
            _pageError = true;
            _loadingMore = false;
          } else {
            _error = '$e';
            _loading = false;
          }
        });
      }
    }
  }

  List<Map<String, dynamic>> _balancedRecommendations(
    List<Map<String, dynamic>> items,
  ) {
    const types = ['Forex', 'Commodities', 'Index', 'Stock', 'Crypto', 'Other'];
    final grouped = {for (final type in types) type: <Map<String, dynamic>>[]};
    for (final item in items) {
      var type = textValue(item['symbol_group']);
      if (item['source'] == 'gts2') {
        type =
            const {
              'forex': 'Forex',
              'commodities': 'Commodities',
              'stock': 'Index',
              'index': 'Index',
              'indices': 'Index',
              'crypto': 'Crypto',
            }[type.toLowerCase()] ??
            'Other';
      } else if (type.contains('Stock')) {
        type = 'Stock';
      }
      grouped[grouped.containsKey(type) ? type : 'Other']!.add({
        ...item,
        'selected': true,
      });
    }
    final result = <Map<String, dynamic>>[];
    final longest = grouped.values.fold<int>(
      0,
      (n, group) => math.max(n, group.length),
    );
    for (var index = 0; index < longest; index += 2) {
      for (final type in types) {
        result.addAll(grouped[type]!.skip(index).take(2));
      }
    }
    return result;
  }

  List<Map<String, dynamic>> get _recommendationItems =>
      _items.skip(_recommendPage * 8).take(8).toList();

  Future<void> _addRecommendations() async {
    if (_recommendAdding) return;
    final app = AppScope.of(context);
    if (!app.loggedIn) {
      await openLink(context, '/mine/login');
      return;
    }
    final selected = _recommendationItems
        .where((item) => item['selected'] == true)
        .map((item) => textValue(item['symbol']))
        .where((symbol) => symbol.isNotEmpty)
        .toList();
    if (selected.isEmpty) {
      showMessage(context, app.t('add_stock_null_tips'));
      return;
    }
    final generation = _generation, owner = _marketContextIdentity(app);
    bool owned() =>
        mounted &&
        identical(AppScope.of(context), app) &&
        _marketContextIdentity(app) == owner &&
        generation == _generation;
    bool current() => owned() && quoteRouteActive;
    if (!current()) return;
    setState(() => _recommendAdding = true);
    try {
      await _addMarketWatchlist(app, selected);
      if (!mounted || !current()) return;
      showMessage(context, app.t('add_success'));
      setState(() => _recommendAdding = false);
      await _load();
    } catch (error) {
      if (mounted && current()) showMessage(context, '$error');
    } finally {
      if (owned()) setState(() => _recommendAdding = false);
    }
  }

  Widget _recommendationSurface() {
    final app = AppScope.of(context), items = _recommendationItems;
    final muted = configuredColor(context, 'var(--color-text-3)');
    return ListView(
      key: const ValueKey('market2-recommendations'),
      padding: const EdgeInsets.fromLTRB(16, 19, 16, 27),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                app.t('custom_recommendations'),
                style: const TextStyle(
                  fontSize: 15.3846,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            TextButton.icon(
              key: const ValueKey('market2-recommend-refresh'),
              onPressed: _recommendAdding
                  ? null
                  : () {
                      if (_items.length <= 8) {
                        showMessage(context, app.t('no_more'));
                      } else {
                        setState(
                          () => _recommendPage =
                              (_recommendPage + 1) % ((_items.length + 7) ~/ 8),
                        );
                      }
                    },
              icon: const S86Image(
                'assets/images/market2/refresh.svg',
                width: 15,
                height: 15,
              ),
              label: Text(
                app.t('refresh'),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: 13.4615),
        LayoutBuilder(
          builder: (context, bounds) => Wrap(
            spacing: 7.6923,
            runSpacing: 15.3846,
            children: [
              for (final item in items)
                SizedBox(
                  width: (bounds.maxWidth - 7.6923) / 2,
                  height: 61.5385,
                  child: InkWell(
                    key: ValueKey('market2-recommend-${item['symbol']}'),
                    borderRadius: BorderRadius.circular(11.5385),
                    onTap: _recommendAdding
                        ? null
                        : () => setState(
                            () => item['selected'] = item['selected'] != true,
                          ),
                    child: Container(
                      padding: const EdgeInsets.all(11.5385),
                      decoration: BoxDecoration(
                        color: configuredColor(context, 'var(--color-bg-card)'),
                        borderRadius: BorderRadius.circular(11.5385),
                      ),
                      child: Builder(
                        builder: (context) {
                          final name = textValue(item['name']).isEmpty
                              ? textValue(item['symbol'], '--')
                              : textValue(item['name']);
                          final primary = name.contains('/')
                              ? name.split('/').first
                              : name;
                          final alias = textValue(item['alias']);
                          final secondary = name.contains('/')
                              ? '/${name.split('/').skip(1).join('/')}'
                              : alias.isEmpty
                              ? ''
                              : alias.startsWith('/')
                              ? alias
                              : '/$alias';
                          final rate = marketNumber(
                            textValue(item['change_rate']).replaceAll('%', ''),
                          );
                          return Row(
                            children: [
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            primary,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.4615,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                        if (secondary.isNotEmpty)
                                          Flexible(
                                            child: Text(
                                              secondary,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5385,
                                                color: muted,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    Text(
                                      rate == null
                                          ? '--'
                                          : '${rate > 0 ? '+' : ''}${rate.toStringAsFixed(2)}%',
                                      style: TextStyle(
                                        fontSize: 11.5385,
                                        color: rate == null || rate == 0
                                            ? muted
                                            : marketTone(context, rate),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 7.6923),
                              Icon(
                                item['selected'] == true
                                    ? Icons.check_circle
                                    : Icons.circle_outlined,
                                size: 17.3077,
                                color: item['selected'] == true
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).dividerColor,
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(child: Text(app.t('noData'))),
          ),
        if (items.isNotEmpty) ...[
          const SizedBox(height: 24),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const ValueKey('market2-recommend-add'),
              onPressed: _recommendAdding ? null : _addRecommendations,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text(app.t('Market2.one_click_add')),
            ),
          ),
        ],
        TextButton.icon(
          key: const ValueKey('market2-recommend-manual'),
          onPressed: _recommendAdding
              ? null
              : () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const MarketSearchPage(addWatchlist: true),
                  ),
                ),
          icon: const Icon(Icons.add, size: 16),
          label: Text(app.t('Market2.manual_add')),
        ),
      ],
    );
  }

  List<Map<String, String>> _tabs() {
    final app = AppScope.of(context);
    final cards = [
      ...asMaps(widget.page?['cards'] ?? widget.page?['card_items']),
      ...asMaps(asMap(widget.page?['nav'])['tabs']).expand((tab) {
        final page = asMap(tab['page']);
        return asMaps(page['cards'] ?? page['card_items']);
      }),
    ];
    final category = cards
        .where((card) => textValue(card['style']).startsWith('category_'))
        .firstOrNull;
    final payload = asMap(category?['payloadObj'] ?? category?['payload']);
    var configured = asMaps(payload['items']).isEmpty
        ? <Map<String, String>>[]
        : marketCategoryTabs(context, payload, configuredFirst: widget.modern);
    if (configured.isEmpty && widget.modern) {
      configured = asMaps(asMap(widget.page?['nav'])['tabs'])
          .skip(1)
          .map((tab) {
            final page = asMap(tab['page']);
            final raw =
                tab['symbol_group'] ??
                page['symbol_group'] ??
                asMaps(page['cards'] ?? page['card_items'])
                    .map(
                      (card) => asMap(
                        card['payloadObj'] ?? card['payload'],
                      )['symbol_group'],
                    )
                    .where((value) => value != null && value != '')
                    .firstOrNull;
            return {
              'value': raw == null ? '' : _category(raw),
              'label': textValue(tab['title']),
            };
          })
          .where((tab) => tab['value']!.isNotEmpty && tab['label']!.isNotEmpty)
          .toList();
    }
    if (configured.isEmpty) configured = marketCategoryTabs(context, {});
    return [
      {'value': 'optional', 'label': app.t('optional')},
      ...configured,
    ];
  }

  Widget _classicNavigation(
    BuildContext context,
    Map<String, dynamic> nav,
    List<Map<String, dynamic>> tabs,
    int selected, {
    required bool isDefault,
  }) {
    final style = configuredNavigationStyle(nav);
    if (!isDefault && !style.startsWith('tab_nav_')) {
      return style.startsWith('nav_')
          ? ConfiguredNav(nav: nav)
          : const SizedBox.shrink();
    }
    final tabButtons = configuredNavigationButtons(tabs[selected]['buttons']);
    final buttons = isDefault
        ? [
            {'router': '/market/edit'},
            {'router': '/market/search'},
          ]
        : tabButtons.isNotEmpty
        ? tabButtons
        : configuredNavigationButtons(nav['buttons']);
    int directIndex(String router) => buttons.indexWhere(
      (button) =>
          configuredNavigationActionRouter(button) == router &&
          configuredNavigationSubActions(button).isEmpty,
    );
    final editIndex = directIndex('/market/edit');
    if (selected != 0) {
      buttons.removeWhere(
        (button) =>
            configuredNavigationActionRouter(button) == '/market/edit' &&
            configuredNavigationSubActions(button).isEmpty,
      );
    } else if (editIndex >= 0) {
      final searchIndex = directIndex('/market/search');
      if (searchIndex >= 0 && searchIndex < editIndex) {
        buttons.insert(searchIndex, buttons.removeAt(editIndex));
      }
    }
    return Container(
      height: configuredNavigationHeight(context),
      color: configuredBackgroundColor(
        context,
        isDefault ? null : nav['bg_color'],
        Theme.of(context).scaffoldBackgroundColor,
        false,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: tabs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) => InkWell(
                onTap: () => setState(() {
                  _classicTab = index;
                  _categoryValue = 'optional';
                }),
                child: Container(
                  constraints: const BoxConstraints(minWidth: 52),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    textValue(tabs[index]['title']),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: index == selected
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: configuredColor(
                        context,
                        index == selected
                            ? 'var(--color-text)'
                            : 'var(--color-text-2)',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          for (final (index, button) in buttons.indexed) ...[
            if (isDefault && index != 0) const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44),
              child: ConfiguredNavAction(item: button, tabNavigation: true),
            ),
          ],
        ],
      ),
    );
  }

  Widget _classicPage(BuildContext context) {
    final app = AppScope.of(context);
    final page = asMap(configurationForCurrentCustomer(context, widget.page));
    final nav = asMap(page['nav']);
    final configuredTabs = asMaps(nav['tabs']);
    final isDefault = configuredTabs.isEmpty;
    final tabs = isDefault
        ? <Map<String, dynamic>>[
            {
              'title': app.t('optional'),
              'page': {
                'cards': [
                  {'style': 'selfmarket_1', 'payload': {}},
                ],
              },
            },
            {
              'title': app.t('market'),
              'page': {
                'cards': [
                  {'style': 'category_1', 'payload': {}},
                  {'style': 'categorymarket_1', 'payload': {}},
                ],
              },
            },
          ]
        : configuredTabs;
    final selected = _classicTab.clamp(0, tabs.length - 1);
    final cards = asMaps(
      asMap(tabs[selected]['page'] ?? tabs[selected]['pageConfig'])['cards'],
    );
    final categoryCard = cards
        .where((card) => configuredCardStyle(card).startsWith('category_'))
        .firstOrNull;
    final categoryPayload = asMap(configuredCardPayload(categoryCard ?? {}));
    final categories = categoryCard == null
        ? <Map<String, String>>[]
        : marketCategoryTabs(context, categoryPayload);
    final category = categories.any((tab) => tab['value'] == _categoryValue)
        ? _categoryValue
        : categories.firstOrNull?['value'] ?? '';
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _classicNavigation(
            context,
            nav,
            tabs,
            selected,
            isDefault: isDefault,
          ),
          if (categoryCard != null)
            MarketCategoryTabs(
              payload: categoryPayload,
              value: category,
              onChanged: (value) => setState(() => _categoryValue = value),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async => setState(() => _generation++),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  for (var index = 0; index < cards.length; index++)
                    if (configuredCardStyle(
                          cards[index],
                        ).startsWith('selfmarket') ||
                        configuredCardStyle(
                          cards[index],
                        ).startsWith('categorymarket') ||
                        configuredCardStyle(
                          cards[index],
                        ).startsWith('hotmarket'))
                      MarketCardSection(
                        key: ValueKey(
                          '$_generation-$selected-$category-$index',
                        ),
                        style: configuredCardStyle(cards[index]),
                        payload: {
                          ...asMap(configuredCardPayload(cards[index])),
                          if (configuredCardStyle(
                            cards[index],
                          ).startsWith('categorymarket'))
                            'symbol_group': category,
                        },
                        title: textValue(cards[index]['title']),
                        onSelectSymbol: widget.onSelectSymbol,
                      )
                    else if (!configuredCardStyle(
                      cards[index],
                    ).startsWith('category_'))
                      ConfiguredCard(card: cards[index]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Map<String, String> get _sortChoices {
    final s = AppScope.of(context);
    return {
      'default': s.t('Market2.sort_default'),
      'change-desc': s.t('Market2.sort_chg_desc'),
      'change-asc': s.t('Market2.sort_chg_asc'),
      'price-desc': s.t('Market2.sort_price_desc'),
      'price-asc': s.t('Market2.sort_price_asc'),
    };
  }

  Future<void> _chooseFilter() async {
    final s = AppScope.of(context);
    var category = _filter, status = _marketStatus;
    final result =
        await showModalBottomSheet<({String category, String status})>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          constraints: const BoxConstraints(maxWidth: 600),
          builder: (sheetContext) => StatefulBuilder(
            builder: (sheetContext, update) => SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .8,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                      child: Text(
                        s.t('Market2.filter'),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.t('Market2.category'),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final tab in [
                                  {'value': 'all', 'label': s.t('Market2.all')},
                                  ...marketCategoryTabs(context, {}),
                                ])
                                  ChoiceChip(
                                    showCheckmark: false,
                                    side: BorderSide.none,
                                    backgroundColor:
                                        (Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? const Color(0xff1a1b20)
                                        : const Color(0xfff5f6f8)),
                                    selectedColor:
                                        (Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? const Color(0xff1a1b20)
                                        : const Color(0xfff5f6f8)),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    key: ValueKey(
                                      'market-filter-${tab['value']}',
                                    ),
                                    label: SizedBox(
                                      width: 58,
                                      child: Text(
                                        tab['label']!,
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                      ),
                                    ),
                                    selected: category == tab['value'],
                                    labelStyle: TextStyle(
                                      color: category == tab['value']
                                          ? Theme.of(
                                              context,
                                            ).colorScheme.primary
                                          : Theme.of(
                                              context,
                                            ).colorScheme.onSurface,
                                    ),
                                    onSelected: (_) =>
                                        update(() => category = tab['value']!),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 24),
                            Text(
                              s.t('Market2.market_status'),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              children: [
                                for (final entry in {
                                  'all': s.t('Market2.all'),
                                  'open': s.t('Market2.market_open'),
                                }.entries)
                                  ChoiceChip(
                                    showCheckmark: false,
                                    side: BorderSide.none,
                                    backgroundColor:
                                        (Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? const Color(0xff1a1b20)
                                        : const Color(0xfff5f6f8)),
                                    selectedColor:
                                        (Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? const Color(0xff1a1b20)
                                        : const Color(0xfff5f6f8)),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    key: ValueKey('market-status-${entry.key}'),
                                    label: SizedBox(
                                      width: 58,
                                      child: Text(
                                        entry.value,
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                      ),
                                    ),
                                    selected: status == entry.key,
                                    labelStyle: TextStyle(
                                      color: status == entry.key
                                          ? Theme.of(
                                              context,
                                            ).colorScheme.primary
                                          : Theme.of(
                                              context,
                                            ).colorScheme.onSurface,
                                    ),
                                    onSelected: (_) =>
                                        update(() => status = entry.key),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 24),
                          ],
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 48),
                                side: BorderSide.none,
                                backgroundColor: configuredColor(
                                  context,
                                  'var(--color-bg-2)',
                                ),
                                foregroundColor: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: () => Navigator.pop(sheetContext),
                              child: Text(s.t('cancel')),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: () => Navigator.pop(sheetContext, (
                                category: category,
                                status: status,
                              )),
                              child: Text(s.t('complete')),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    if (mounted &&
        result != null &&
        (result.category != _filter || result.status != _marketStatus)) {
      setState(() {
        _filter = result.category;
        _marketStatus = result.status;
      });
      _load();
    }
  }

  Future<void> _chooseStyle() async {
    final s = AppScope.of(context);
    var spread = _spread;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: configuredColor(context, 'var(--color-popup-bg)'),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, update) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .85,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    s.t('Market2.switch_list_style'),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            for (final value in [true, false]) ...[
                              if (!value) const SizedBox(width: 16),
                              Expanded(
                                child: Semantics(
                                  selected: spread == value,
                                  button: true,
                                  child: InkWell(
                                    key: ValueKey(
                                      value
                                          ? 'market-style-spread'
                                          : 'market-style-standard',
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => update(() => spread = value),
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: spread == value
                                              ? Theme.of(
                                                  context,
                                                ).colorScheme.primary
                                              : Theme.of(context).dividerColor,
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  '${value ? 'A' : 'B'} · ${s.t(value ? 'Market2.list_style_spread' : 'Market2.list_style_standard')}',
                                                  maxLines: 2,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w500,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ),
                                              if (spread == value)
                                                Icon(
                                                  Icons.check_circle,
                                                  size: 17,
                                                  color: Theme.of(
                                                    context,
                                                  ).colorScheme.primary,
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 16),
                                          S86Image(
                                            'assets/images/market2/list-style-${value ? 'spread' : 'standard'}-preview.svg',
                                            height: 120,
                                            fit: BoxFit.contain,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 20),
                        Text(
                          'A：${s.t('Market2.list_style_spread_desc')}',
                          style: TextStyle(
                            color: Theme.of(context).disabledColor,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'B：${s.t('Market2.list_style_standard_desc')}',
                          style: TextStyle(
                            color: Theme.of(context).disabledColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            side: BorderSide.none,
                            backgroundColor: configuredColor(
                              context,
                              'var(--color-bg-2)',
                            ),
                            foregroundColor: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () => Navigator.pop(sheetContext),
                          child: Text(s.t('cancel')),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () => Navigator.pop(sheetContext, spread),
                          child: Text(s.t('confirm')),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && result != null) {
      _styleTouched = true;
      setState(() => _spread = result);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          's86.market2.listStyle',
          result ? 'spread' : 'standard',
        );
      } catch (_) {
        // 源存储失败仍保留本页已经确认的UI选择。
      }
    }
  }

  void _toggleChangeSort() {
    setState(() {
      _sort = _sort == 'change-asc'
          ? 'change-desc'
          : _sort == 'change-desc'
          ? 'default'
          : 'change-asc';
    });
    _load();
  }

  Widget _changeHeading(String label, Color muted) => InkWell(
    key: const ValueKey('market-change-sort'),
    onTap: _toggleChangeSort,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        SizedBox.square(
          dimension: 14,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.translate(
                offset: const Offset(0, -3),
                child: Icon(
                  Icons.arrow_drop_up,
                  size: 14,
                  color: _sort == 'change-asc'
                      ? configuredColor(context, 'var(--color-theme)')
                      : muted,
                ),
              ),
              Transform.translate(
                offset: const Offset(0, 3),
                child: Icon(
                  Icons.arrow_drop_down,
                  size: 14,
                  color: _sort == 'change-desc'
                      ? configuredColor(context, 'var(--color-theme)')
                      : muted,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Future<void> _chooseSort() async {
    final choices = _sortChoices;
    final app = AppScope.of(context);
    var draft = _sort;
    final value = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: configuredColor(context, 'var(--color-popup-bg)'),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, update) => SafeArea(
          top: false,
          child: SizedBox(
            height: math.min(480, MediaQuery.sizeOf(sheet).height * .82),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    margin: const EdgeInsets.fromLTRB(0, 12, 0, 16),
                    decoration: BoxDecoration(
                      color: Theme.of(sheet).dividerColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text(
                    app.t('Market2.sort_by'),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      for (final entry in choices.entries)
                        InkWell(
                          key: ValueKey('market-sort-${entry.key}'),
                          onTap: () => update(() => draft = entry.key),
                          child: SizedBox(
                            height: 48,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      entry.value,
                                      style: TextStyle(
                                        fontSize: 15,
                                        color: entry.key == draft
                                            ? Theme.of(
                                                sheet,
                                              ).colorScheme.primary
                                            : configuredColor(
                                                sheet,
                                                'var(--color-text)',
                                              ),
                                      ),
                                    ),
                                  ),
                                  if (entry.key == draft)
                                    Icon(
                                      Icons.check_circle,
                                      color: Theme.of(
                                        sheet,
                                      ).colorScheme.primary,
                                      size: 20,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  color: Theme.of(sheet).dividerColor,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          key: const ValueKey('market-sort-cancel'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            backgroundColor: configuredColor(
                              sheet,
                              'var(--color-bg-2)',
                            ),
                            foregroundColor: configuredColor(
                              sheet,
                              'var(--color-text-2)',
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () => Navigator.pop(sheet),
                          child: Text(app.t('cancel')),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('market-sort-complete'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () => Navigator.pop(sheet, draft),
                          child: Text(app.t('complete')),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (value != null && mounted && value != _sort) {
      setState(() => _sort = value);
      _load();
    }
  }

  Widget _marketTool({
    required String key,
    required String icon,
    required String label,
    required VoidCallback onPressed,
  }) => Flexible(
    flex: key == 'market-sort-options' ? 3 : 2,
    child: TextButton.icon(
      key: ValueKey(key),
      style: TextButton.styleFrom(
        foregroundColor: configuredColor(context, 'var(--color-text-2)'),
        backgroundColor: configuredColor(context, 'var(--color-bg-2)'),
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        iconAlignment: IconAlignment.start,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: S86Image(
        'assets/images/market2/$icon.svg',
        width: 14,
        height: 14,
        color: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xffb8b8b8)
            : null,
      ),
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12),
      ),
      onPressed: onPressed,
    ),
  );

  Widget _market2List(AppState app, List<Map<String, dynamic>> items) {
    final footer = [
      if (items.isEmpty && _next == null)
        Padding(
          padding: const EdgeInsets.only(top: 90),
          child: EmptyView(message: app.t('noData')),
        ),
      if (_loadingMore) const _MarketPageProgress(),
      if (_pageError)
        Center(
          child: TextButton(
            key: const ValueKey('market2-page-retry'),
            onPressed: () => _load(more: true),
            child: Text(app.t('retry')),
          ),
        ),
      if (_categoryValue == 'optional' && _items.isNotEmpty)
        TextButton.icon(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const MarketSearchPage(addWatchlist: true),
            ),
          ),
          icon: const Icon(Icons.add, size: 18),
          label: Text(app.t('Market2.manual_add')),
        ),
    ];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        key: const ValueKey('market2-list-scroll'),
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: items.length + footer.length,
        itemBuilder: (context, index) {
          if (index >= items.length) return footer[index - items.length];
          final item = items[index];
          final symbol = textValue(item['symbol']);
          return MarketQuoteRow(
            key: ValueKey(symbol),
            item: item,
            onTap: widget.onSelectSymbol == null
                ? null
                : () {
                    app.selectMarketSymbol(item);
                    widget.onSelectSymbol!(symbol);
                  },
            spread: _spread,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.modern) return _classicPage(context);
    final s = AppScope.of(context), theme = Theme.of(context);
    final primary = configuredColor(context, 'var(--color-text)');
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    final dark = theme.brightness == Brightness.dark;
    final activityUrl = textValue(
      asMap(s.schema['h5_config'])['activity_center_url'],
    );
    var items = List<Map<String, dynamic>>.from(_items);
    if (!_recommend && _filter != 'all' && _categoryValue == 'optional') {
      items = items
          .where(
            (e) =>
                textValue(e['symbol_group'] ?? e['category']).toLowerCase() ==
                _filter.toLowerCase(),
          )
          .toList();
    }
    if (!_recommend &&
        _marketStatus == 'open' &&
        _categoryValue == 'optional') {
      items = items.where((item) {
        final session = asMap(item['session']);
        final changeAt = marketNumber(session['changeAt']);
        final sessionValid =
            changeAt == null ||
            DateTime.now().millisecondsSinceEpoch < changeAt;
        if (sessionValid && session['status'] == 'closed') return false;
        final status = textValue(
          item['trade_status'] ?? item['tradeStatus'],
        ).trim().toLowerCase();
        return status.isEmpty ||
            [
              'open',
              'opened',
              'trading',
              'tradable',
              'close_only',
            ].contains(status);
      }).toList();
    }
    if (!_recommend && _sort != 'default') {
      final indexed = items.indexed.toList();
      double? sortValue(Map<String, dynamic> item) {
        if (item['price_mode'] == 'unavailable' ||
            item['priceMode'] == 'unavailable') {
          return null;
        }
        final raw = _sort.startsWith('price')
            ? item['bid'] ?? item['close'] ?? item['price']
            : item['change_rate'];
        return marketNumber(
          textValue(raw).replaceAll('%', '').replaceAll(',', ''),
        );
      }

      indexed.sort((a, b) {
        final av = sortValue(a.$2), bv = sortValue(b.$2);
        if (av == null && bv == null) return a.$1.compareTo(b.$1);
        if (av == null) return 1;
        if (bv == null) return -1;
        final order = _sort.endsWith('desc')
            ? bv.compareTo(av)
            : av.compareTo(bv);
        return order == 0 ? a.$1.compareTo(b.$1) : order;
      });
      items = indexed.map((entry) => entry.$2).toList();
    }
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          if (realtimeUnavailable)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                s.t('network_error_title'),
                style: TextStyle(fontSize: 12, color: theme.disabledColor),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(15.38, 11.54, 9.62, 11.54),
            child: Row(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .34,
                  ),
                  child: Text(
                    textValue(
                      asMap(widget.page?['nav'])['title'],
                      s.t('market'),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 19.23,
                      fontWeight: FontWeight.w600,
                      letterSpacing: .48,
                    ),
                  ),
                ),
                const SizedBox(width: 15.38),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(25),
                    onTap: () =>
                        Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                MarketSearchPage(modern: widget.modern),
                          ),
                        ).then((_) {
                          if (mounted) _load();
                        }),
                    child: Container(
                      height: 34.6154,
                      padding: const EdgeInsets.symmetric(horizontal: 17.3),
                      decoration: BoxDecoration(
                        color: configuredColor(context, 'var(--color-bg-card)'),
                        borderRadius: BorderRadius.circular(25),
                      ),
                      child: Row(
                        spacing: 3.85,
                        children: [
                          S86Image(
                            'assets/images/market2/search.svg',
                            width: 15.38,
                            height: 15.38,
                            color: dark ? const Color(0xffa6a6a6) : null,
                          ),
                          Expanded(
                            child: Text(
                              s.t('Market2.search_placeholder'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: secondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 15.38),
                IconButton(
                  tooltip: s.t('activity_center'),
                  style: IconButton.styleFrom(
                    backgroundColor: configuredColor(
                      context,
                      'var(--color-bg-card)',
                    ),
                    disabledBackgroundColor: configuredColor(
                      context,
                      'var(--color-bg-card)',
                    ),
                    fixedSize: const Size.square(34.6154),
                    minimumSize: const Size.square(34.6154),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: activityUrl.isEmpty
                      ? null
                      : () => openConfiguredItem(context, {
                          'router': '/web',
                          'link': activityUrl,
                        }),
                  icon: S86Image(
                    'assets/images/market2/activity-center.svg',
                    width: 17.3077,
                    height: 17.3077,
                    color: theme.brightness == Brightness.dark
                        ? Colors.white
                        : null,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 38.46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 15.38),
              children: [
                for (final tab in _tabs())
                  Padding(
                    padding: const EdgeInsets.only(right: 21.15),
                    child: InkWell(
                      onTap: () {
                        final value = tab['value']!;
                        if (value == _categoryValue) return;
                        setState(() => _categoryValue = value);
                        _load();
                      },
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Text(
                            tab['label']!,
                            style: TextStyle(
                              fontSize: 15.38,
                              fontWeight: _categoryValue == tab['value']
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: _categoryValue == tab['value']
                                  ? primary
                                  : muted,
                            ),
                          ),
                          if (_categoryValue == tab['value'])
                            Positioned(
                              bottom: 0,
                              width: 23.08,
                              height: 1.92,
                              child: DecoratedBox(
                                key: const ValueKey('market2-active-tab-line'),
                                decoration: BoxDecoration(
                                  color: primary,
                                  borderRadius: BorderRadius.circular(1.92),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Divider(
            height: .5,
            thickness: .5,
            color: configuredColor(context, 'var(--color-border)'),
          ),
          if (!_recommend) ...[
            SizedBox(
              height: 60,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  spacing: 8,
                  children: [
                    _marketTool(
                      key: 'market-sort-options',
                      icon: 'sort',
                      label:
                          '${s.t('Market2.sort_prefix')}${_sortChoices[_sort]}',
                      onPressed: _chooseSort,
                    ),
                    if (_categoryValue == 'optional')
                      _marketTool(
                        key: 'market-filter-options',
                        icon: 'filter',
                        label: s.t('Market2.filter'),
                        onPressed: _chooseFilter,
                      ),
                    const Spacer(),
                    SizedBox.square(
                      dimension: 32,
                      child: PopupMenuButton<String>(
                        tooltip: s.t('Market2.settings'),
                        padding: EdgeInsets.zero,
                        position: PopupMenuPosition.under,
                        offset: const Offset(0, 2),
                        constraints: const BoxConstraints.tightFor(width: 184),
                        menuPadding: const EdgeInsets.symmetric(vertical: 6),
                        color: configuredColor(context, 'var(--color-bg)'),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        icon: S86Image(
                          'assets/images/market2/settings.svg',
                          width: 20,
                          height: 20,
                          color: dark ? const Color(0xffb8b8b8) : null,
                        ),
                        onSelected: (value) {
                          if (value == 'style') _chooseStyle();
                          if (value == 'edit') {
                            Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => MarketWatchlistEditor(
                                  modern: widget.modern,
                                ),
                              ),
                            ).then((_) {
                              if (mounted) _load();
                            });
                          }
                        },
                        itemBuilder: (_) => [
                          for (final (value, icon, label) in [
                            ('edit', 'edit', s.t('Market2.edit_optional')),
                            (
                              'style',
                              'list-style',
                              s.t('Market2.switch_list_style'),
                            ),
                          ])
                            PopupMenuItem(
                              value: value,
                              height: 36,
                              child: Row(
                                spacing: 10,
                                children: [
                                  S86Image(
                                    'assets/images/market2/$icon.svg',
                                    width: 16,
                                    height: 16,
                                    color: dark ? Colors.white : null,
                                  ),
                                  Expanded(
                                    child: Text(
                                      label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: _spread ? 40.38 : 42,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: _spread ? 15.38 : 16),
                child: DefaultTextStyle(
                  style: theme.textTheme.bodyMedium!.copyWith(
                    fontSize: _spread ? 11.54 : 12,
                    color: _spread ? secondary : muted,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  child: Row(
                    spacing: _spread ? 7.69 : 12,
                    children: [
                      Expanded(
                        child: _spread
                            ? Align(
                                alignment: Alignment.centerLeft,
                                child: _changeHeading(
                                  s.t('Market2.symbol_chg'),
                                  muted,
                                ),
                              )
                            : Text(s.t('Market2.symbol')),
                      ),
                      if (_spread)
                        SizedBox(
                          width: 200,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  s.t('Market2.selling_rate'),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              Text(
                                s.t('Market2.spread'),
                                style: const TextStyle(fontSize: 9.62),
                              ),
                              Expanded(
                                child: Text(
                                  s.t('Market2.buying_rate'),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          ),
                        )
                      else ...[
                        SizedBox(
                          width: 86,
                          child: Text(
                            s.t('Market2.latest_price'),
                            textAlign: TextAlign.end,
                          ),
                        ),
                        SizedBox(
                          width: 72,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: _changeHeading(s.t('Market2.chg'), muted),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
          Expanded(
            child: _loading
                ? _Market2LoadingRows(spread: _spread)
                : _error != null
                ? ErrorView(message: _error!, onRetry: _load)
                : _recommend
                ? _recommendationSurface()
                : _market2List(s, items),
          ),
        ],
      ),
    );
  }
}

class _MarketPageProgress extends StatelessWidget {
  const _MarketPageProgress();

  @override
  Widget build(BuildContext context) => const SizedBox(
    height: 35,
    child: Center(
      child: SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

class _ClassicMarketToolbar extends StatelessWidget {
  const _ClassicMarketToolbar({
    required this.spread,
    required this.showLine,
    required this.sort,
    required this.toggleSpread,
    required this.toggleTrend,
    required this.toggleSort,
    this.keyPrefix = 'market-classic',
  });
  final bool spread, showLine;
  final int sort;
  final VoidCallback toggleSpread, toggleTrend, toggleSort;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          IconButton(
            key: ValueKey('$keyPrefix-mode'),
            onPressed: toggleSpread,
            icon: Icon(
              spread ? Icons.view_list_outlined : Icons.grid_view,
              size: 22,
            ),
          ),
          IconButton(
            key: ValueKey('$keyPrefix-trend'),
            onPressed: toggleTrend,
            icon: Icon(
              Icons.show_chart,
              size: 24,
              color: showLine ? null : Theme.of(context).disabledColor,
            ),
          ),
          if (spread)
            Expanded(
              child: Text(
                '${app.t('buying_rate')}  ${app.t('spread')}  ${app.t('selling_rate')}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: const TextStyle(fontSize: 12),
              ),
            )
          else ...[
            const Spacer(),
            Text(app.t('price'), style: const TextStyle(fontSize: 12)),
            TextButton.icon(
              key: ValueKey('$keyPrefix-sort'),
              onPressed: toggleSort,
              icon: Icon(
                sort == 0
                    ? Icons.unfold_more
                    : sort == 1
                    ? Icons.arrow_upward
                    : Icons.arrow_downward,
                size: 14,
              ),
              label: Text(app.t('chg'), style: const TextStyle(fontSize: 12)),
            ),
          ],
        ],
      ),
    );
  }
}

class MarketSearchPage extends StatefulWidget {
  const MarketSearchPage({
    super.key,
    this.addWatchlist = false,
    this.modern = true,
    this.onSelectSymbol,
    this.onSelectMarketItem,
    this.quoteSessionFactory,
  });
  final bool addWatchlist, modern;
  final ValueChanged<String>? onSelectSymbol;
  final ValueChanged<Map<String, dynamic>>? onSelectMarketItem;
  final Gts2TradeSession Function(AppState)? quoteSessionFactory;
  @override
  State<MarketSearchPage> createState() => _MarketSearchPageState();
}

class _MarketSearchPageState extends State<MarketSearchPage>
    with _RealtimeMarketQuotes<MarketSearchPage> {
  final _controller = TextEditingController();
  final _scroll = ScrollController(keepScrollOffset: false);
  final _consumedCursors = <String>{};
  String _ranking = 'hot',
      _rankingSort = 'default',
      _identity = '',
      _pickerCategory = 'Commodities';
  List<Map<String, dynamic>> _items = [];
  bool _loading = false;
  bool _routeActive = true;
  bool _pickerSpread = false, _pickerShowLine = true;
  String? _error;
  int _generation = 0;
  Timer? _searchDebounce;
  _MarketPageToken? _next;
  (String, Future<List<Map<String, dynamic>>>)? _catalog;
  bool get _isPicker =>
      widget.onSelectSymbol != null || widget.onSelectMarketItem != null;
  bool get _paginated =>
      _isPicker ||
      (widget.modern && widget.addWatchlist) ||
      (_controller.text.trim().isNotEmpty &&
          (AppScope.of(context).platform == 'GTS2' ||
              (widget.modern && AppScope.of(context).platform == 'MT5')));

  String _searchIdentity(AppState state) =>
      '${_marketContextIdentity(state)}:${state.loggedIn}:${state.api.languageHeader}';

  @override
  List<Map<String, dynamic>> get quoteRows => _items;

  @override
  set quoteRows(List<Map<String, dynamic>> value) => _items = value;

  @override
  Iterable<Map<String, dynamic>> get subscribedQuoteRows {
    final rows = _displayedRows();
    return AppScope.of(context).platform == 'GTS2' && _directoryQuoteSearch
        ? rows.where(_gtsRealtimeQuoteEligible)
        : rows;
  }

  bool get _directoryQuoteSearch =>
      !widget.modern || _controller.text.trim().isNotEmpty;

  @override
  Gts2TradeSession createQuoteSession(AppState state) =>
      widget.quoteSessionFactory?.call(state) ??
      Gts2TradeSession(
        state,
        resumeQuotesOnIdentityChange: false,
        allowPartialQuoteSubscriptions: true,
      );

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasActive = _routeActive;
    _routeActive = ModalRoute.isCurrentOf(context) ?? true;
    if (!_routeActive) {
      if (wasActive) {
        ++_generation;
        _searchDebounce?.cancel();
        _catalog = null;
        stopWatchingQuoteRows();
      }
      return;
    }
    final state = AppScope.of(context);
    final identity = _searchIdentity(state);
    if (_identity != identity || (!wasActive && (_paginated || _loading))) {
      if (_identity != identity) disposeQuoteSession();
      if (_catalog?.$1 != identity) _catalog = null;
      _identity = identity;
      if (!(_searchDebounce?.isActive ?? false)) _search();
    } else if (!wasActive) {
      watchQuoteRows();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (!mounted ||
        !_scroll.hasClients ||
        !_scroll.position.hasContentDimensions ||
        _scroll.position.extentAfter > 80 ||
        _error != null) {
      return;
    }
    _search(more: true);
  }

  void _inputChanged() {
    _searchDebounce?.cancel();
    if (_isPicker && _controller.text.trim().isEmpty) {
      _rankingSort = 'default';
      _pickerSpread = false;
      _pickerShowLine = true;
    }
    if (!widget.modern || _controller.text.trim().isEmpty) {
      _search();
      return;
    }
    ++_generation;
    pauseQuotesForReload();
    setState(() {
      _items = [];
      _next = null;
      _loading = true;
      _error = null;
    });
    _searchDebounce = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<List<Map<String, dynamic>>> _catalogFor(
    AppState owner,
    String identity,
  ) async {
    if (_catalog case (final key, final pending) when key == identity) {
      return pending;
    }
    // 同一页面的并发输入共用目录；目录读取失败或账户变化后允许重新读取。
    late final Future<List<Map<String, dynamic>>> pending;
    pending = _loadGts2SearchCatalog(
      owner,
      () =>
          mounted &&
          identical(_catalog?.$2, pending) &&
          identical(owner, AppScope.of(context)) &&
          identity == _searchIdentity(owner) &&
          (ModalRoute.isCurrentOf(context) ?? true),
    );
    _catalog = (identity, pending);
    try {
      return await pending;
    } catch (_) {
      if (identical(_catalog?.$2, pending)) _catalog = null;
      rethrow;
    }
  }

  Future<void> _search({bool more = false}) async {
    final paginated = _paginated;
    if (!_routeActive || !(ModalRoute.isCurrentOf(context) ?? true)) {
      return;
    }
    final owner = AppScope.of(context);
    final identity = _searchIdentity(owner);
    if (more && (_next == null || _loading || identity != _identity)) return;
    _searchDebounce?.cancel();
    final generation = more ? _generation : ++_generation;
    final page = !paginated
        ? null
        : more
        ? _next
        : (offset: 0, cursor: null);
    final keyword = _controller.text.trim();
    bool current() =>
        mounted &&
        generation == _generation &&
        identical(owner, AppScope.of(context)) &&
        identity == _searchIdentity(owner) &&
        (ModalRoute.isCurrentOf(context) ?? true);

    if (!more) pauseQuotesForReload();
    setState(() {
      if (!more && paginated) {
        _items = [];
        _next = null;
        _consumedCursors.clear();
      }
      _loading = true;
      _error = null;
    });
    if (!more && _scroll.hasClients) _scroll.jumpTo(0);
    try {
      final _MarketPage result;
      if (owner.platform == 'GTS2' && keyword.isNotEmpty) {
        final catalog = await _catalogFor(owner, identity);
        if (!current()) return;
        result = await _searchGts2Catalog(
          owner,
          catalog,
          keyword: keyword,
          offset: page!.offset,
          isCurrent: current,
        );
      } else {
        result = await _loadMarketPage(
          context,
          kind: _isPicker && keyword.isEmpty
              ? 'category'
              : keyword.isNotEmpty
              ? 'recommend'
              : _ranking == 'hot'
              ? 'hot'
              : 'category',
          category: _isPicker && keyword.isEmpty ? _pickerCategory : '',
          keyword: keyword,
          limit: paginated ? _marketPageSize : 100,
          sortOrder: switch ((keyword, _rankingSort)) {
            ('', 'change-desc') => 'OrderDesce',
            ('', 'change-asc') => 'OrderAsce',
            _ => 'OrderDefault',
          },
          page: page,
          isCurrent: paginated ? current : null,
        );
      }
      if (!current()) return;
      final cursor = page?.cursor, next = result.next?.cursor;
      if (next != null && (next == cursor || _consumedCursors.contains(next))) {
        throw StateError(owner.t('gts2_market_load_failed'));
      }
      setState(() {
        if (paginated) {
          _items = _mergeMarketPageRows(_items, result.items);
          if (cursor != null) _consumedCursors.add(cursor);
          _next = result.next;
        } else {
          _items = result.items;
        }
        _loading = false;
      });
      watchQuoteRows();
      if (_next != null) {
        // 内容未填满视口或空中间页时，布局完成后接着请求下一页。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (current()) _maybeLoadMore();
        });
      }
    } catch (e) {
      if (current()) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Map<String, dynamic>? _searchBanner() {
    final state = AppScope.of(context);
    for (final pageCode in ['page-market', 'page-home', 'page-mine']) {
      final tab = state.tabs
          .where(
            (tab) => textValue(tab['page_code'] ?? tab['pageCode']) == pageCode,
          )
          .firstOrNull;
      final cards = asMaps(asMap(tab?['page'])['cards']);
      for (final card in cards) {
        final style = textValue(card['style']).isNotEmpty
            ? textValue(card['style'])
            : textValue(card['card_style']);
        if (style.startsWith('textimgbanner_')) {
          return textValue(card['style']).isEmpty
              ? {...card, 'style': style}
              : card;
        }
      }
    }
    return null;
  }

  void _selectRanking(String ranking) {
    setState(() {
      _ranking = ranking;
      _rankingSort = ranking == 'rise'
          ? 'change-desc'
          : ranking == 'fall'
          ? 'change-asc'
          : 'default';
    });
    _search();
  }

  Widget _rankingHeading(String field, String title) => InkWell(
    key: ValueKey('market-ranking-sort-$field'),
    onTap: () {
      setState(() {
        _rankingSort = _rankingSort == '$field-asc'
            ? '$field-desc'
            : _rankingSort == '$field-desc'
            ? 'default'
            : '$field-asc';
      });
      _search();
    },
    child: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      spacing: 1.9231,
      children: [
        Flexible(
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        SizedBox.square(
          dimension: 12,
          child: Stack(
            alignment: Alignment.center,
            children: [
              for (final (direction, icon, offset) in [
                ('asc', Icons.arrow_drop_up, -3.0),
                ('desc', Icons.arrow_drop_down, 3.0),
              ])
                Transform.translate(
                  offset: Offset(0, offset),
                  child: Icon(
                    icon,
                    size: 14,
                    color: configuredColor(
                      context,
                      _rankingSort == '$field-$direction'
                          ? 'var(--color-theme)'
                          : 'var(--color-text-3)',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _searchHeader(AppState app, {required bool add}) {
    final modern = widget.modern;
    final submit = modern && !add;
    final filledAdd = add && _controller.text.trim().isNotEmpty;
    final muted = configuredColor(context, 'var(--color-text-3)');
    final shape = OutlineInputBorder(
      borderRadius: BorderRadius.circular(modern ? 19.2308 : 22),
      borderSide: BorderSide.none,
    );
    final input = SizedBox(
      height: modern ? 34.6154 : 44,
      child: TextField(
        key: const ValueKey('market-search-input'),
        controller: _controller,
        textInputAction: TextInputAction.search,
        textAlignVertical: TextAlignVertical.center,
        onChanged: (_) => _inputChanged(),
        onSubmitted: submit ? (_) => _search() : null,
        style: TextStyle(
          fontSize: modern ? 12.5 : 14,
          color: modern ? muted : null,
        ),
        decoration: InputDecoration(
          filled: true,
          fillColor: configuredColor(
            context,
            modern ? 'var(--color-bg-2)' : 'var(--color-bg-card)',
          ),
          contentPadding: EdgeInsets.symmetric(
            horizontal: filledAdd
                ? 15.3846
                : modern
                ? 11.5385
                : 12,
          ),
          border: shape,
          enabledBorder: shape,
          focusedBorder: shape,
          prefixIconConstraints: BoxConstraints.tightFor(
            width: modern ? 28 : 36,
          ),
          prefixIcon: filledAdd
              ? null
              : Icon(Icons.search, size: modern ? 12.5 : 18, color: muted),
          hintText: app.t(
            modern ? 'Market2.search_input_placeholder' : 'search_stock_group',
          ),
          hintStyle: TextStyle(
            fontSize: modern ? 12.5 : 14,
            color: configuredColor(context, 'var(--color-text-2)'),
          ),
          suffixIconConstraints: BoxConstraints.tightFor(
            width: modern ? 34.6154 : 44,
          ),
          suffixIcon: filledAdd || _controller.text.isEmpty
              ? null
              : IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: app.t('clear'),
                  onPressed: () {
                    _controller.clear();
                    _inputChanged();
                  },
                  icon: Icon(Icons.cancel, size: 16, color: muted),
                ),
        ),
      ),
    );
    if (!submit) {
      return Padding(
        padding: add
            ? const EdgeInsets.symmetric(horizontal: 15.3846, vertical: 5.7692)
            : const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: input,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 15.3846,
        vertical: 9.6154,
      ),
      child: Row(
        spacing: 7.6923,
        children: [
          SizedBox(
            width: 26.9231,
            height: 34.6154,
            child: IconButton(
              padding: EdgeInsets.zero,
              alignment: Alignment.centerLeft,
              tooltip: app.t('back'),
              onPressed: () => Navigator.maybePop(context),
              icon: Icon(
                Icons.arrow_back,
                size: 19.2308,
                color: configuredColor(context, 'var(--color-text)'),
              ),
            ),
          ),
          Expanded(child: input),
          TextButton(
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              foregroundColor: configuredColor(context, 'var(--color-text)'),
              minimumSize: const Size(0, 34.6154),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(fontSize: 13.4615),
            ),
            onPressed: _search,
            child: Text(app.t('search')),
          ),
        ],
      ),
    );
  }

  Widget _searchEmpty(AppState app) {
    final muted = configuredColor(context, 'var(--color-text-3)');
    if (widget.modern) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 46.1538, 16, 0),
        child: Text(
          app.t('noData'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.4615, color: muted),
        ),
      );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        16,
        (MediaQuery.sizeOf(context).height * .245).clamp(40, 207).toDouble(),
        16,
        40,
      ),
      child: Column(
        children: [
          S86Image(
            'assets/images/market/search_empty${dark ? '_dark' : ''}.png',
            width: 112,
            height: 112,
          ),
          const SizedBox(height: 20),
          Text(
            app.t('no_record'),
            style: TextStyle(fontSize: 12, color: muted),
          ),
        ],
      ),
    );
  }

  Widget? _paginationFooter(AppState app) {
    if (_loading) return const _MarketPageProgress();
    if (_error != null) {
      return Center(
        child: TextButton(
          key: ValueKey(
            _isPicker
                ? 'market-picker-page-retry'
                : widget.addWatchlist
                ? 'market-add-page-retry'
                : 'market-search-page-retry',
          ),
          onPressed: () => _search(more: true),
          child: Text(app.t('retry')),
        ),
      );
    }
    if (_next != null || _items.isEmpty) return null;
    if (_isPicker) {
      return _controller.text.trim().isEmpty
          ? Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                app.t('market_no_more'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: configuredColor(context, 'var(--color-text-3)'),
                ),
              ),
            )
          : null;
    }
    if (!widget.addWatchlist) return null;
    final border = configuredColor(context, 'var(--color-border)');
    return SizedBox(
      key: const ValueKey('market-add-page-end'),
      height: 34.6154,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 11.5385,
        children: [
          Container(width: 48.0769, height: .9615, color: border),
          Flexible(
            child: Text(
              app.t('Market2.list_end'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5385,
                height: 15.3846 / 11.5385,
                color: configuredColor(context, 'var(--color-text-3)'),
              ),
            ),
          ),
          Container(width: 48.0769, height: .9615, color: border),
        ],
      ),
    );
  }

  Widget _searchResults(
    AppState app,
    List<Map<String, dynamic>> items, {
    required bool discovery,
  }) {
    if (!_paginated || (items.isEmpty && _next == null)) {
      if (_loading) {
        return (_searchDebounce?.isActive ?? false)
            ? const SizedBox.shrink()
            : const LoadingView();
      }
      if (_error != null) return ErrorView(message: _error!, onRetry: _search);
      if (items.isEmpty) return _searchEmpty(app);
    }
    final footer = _paginated ? _paginationFooter(app) : null;
    return ListView.builder(
      key: _isPicker ? const ValueKey('market-picker-scroll') : null,
      controller: _paginated ? _scroll : null,
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: items.length + (footer == null ? 0 : 1),
      itemBuilder: (_, index) {
        if (index == items.length) return footer!;
        final item = _directoryQuoteSearch
            ? displayGtsQuoteRow(items[index])
            : items[index];
        return MarketQuoteRow(
          key: _paginated ? ValueKey(textValue(item['symbol'])) : null,
          item: item,
          modern: widget.modern,
          rankingInset: widget.addWatchlist ? 13.4615 : 15.3846,
          spread: _isPicker && _controller.text.trim().isEmpty && _pickerSpread,
          showLine:
              !_isPicker ||
              _controller.text.trim().isNotEmpty ||
              _pickerShowLine,
          rank: widget.modern && discovery && !widget.addWatchlist
              ? index + 1
              : null,
          onTap: _isPicker
              ? () {
                  if (_identity != _searchIdentity(app)) return;
                  if (widget.onSelectSymbol != null) {
                    app.selectMarketSymbol(item);
                  }
                  widget.onSelectMarketItem?.call(item);
                  widget.onSelectSymbol?.call(textValue(item['symbol']));
                }
              : null,
          favorite: !_isPicker && (!widget.modern || widget.addWatchlist),
          onFavorite: () async {
            try {
              await toggleMarketFavorite(context, item);
              if (mounted) setState(() {});
            } catch (e) {
              if (mounted) showMessage(context, '$e');
            }
          },
        );
      },
    );
  }

  List<Map<String, dynamic>> _displayedRows() {
    if (_controller.text.trim().isNotEmpty) return _items;
    var items = _items;
    if (_rankingSort != 'default') {
      final indexed = items.indexed.toList();
      double? value(Map<String, dynamic> item) =>
          item['priceMode'] == 'unavailable' ||
              item['price_mode'] == 'unavailable'
          ? null
          : marketNumber(
              textValue(
                _rankingSort.startsWith('price')
                    ? item['bid'] ?? item['close'] ?? item['price']
                    : item['change_rate'],
              ).replaceAll(',', '').replaceAll('%', ''),
            );
      indexed.sort((a, b) {
        final av = value(a.$2), bv = value(b.$2);
        if (av == null && bv == null) return a.$1.compareTo(b.$1);
        if (av == null) return 1;
        if (bv == null) return -1;
        final result = _rankingSort.endsWith('desc')
            ? bv.compareTo(av)
            : av.compareTo(bv);
        return result == 0 ? a.$1.compareTo(b.$1) : result;
      });
      items = indexed.map((e) => e.$2).toList();
    }
    if (!_isPicker && widget.modern && !widget.addWatchlist) {
      items = items.take(10).toList();
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context), theme = Theme.of(context);
    final discovery = _controller.text.trim().isEmpty;
    final add = widget.modern && widget.addWatchlist;
    if (_isPicker) {
      return SafeArea(
        top: false,
        child: Column(
          children: [
            _searchHeader(s, add: false),
            if (discovery)
              MarketCategoryTabs(
                payload: const {},
                value: _pickerCategory,
                onChanged: (category) {
                  if (_pickerCategory == category) return;
                  _pickerCategory = category;
                  _search();
                },
              ),
            if (discovery)
              _ClassicMarketToolbar(
                keyPrefix: 'market-picker',
                spread: _pickerSpread,
                showLine: _pickerShowLine,
                sort: switch (_rankingSort) {
                  'change-asc' => 1,
                  'change-desc' => 2,
                  _ => 0,
                },
                toggleSpread: () =>
                    setState(() => _pickerSpread = !_pickerSpread),
                toggleTrend: () =>
                    setState(() => _pickerShowLine = !_pickerShowLine),
                toggleSort: () {
                  _rankingSort = switch (_rankingSort) {
                    'default' => 'change-asc',
                    'change-asc' => 'change-desc',
                    _ => 'default',
                  };
                  _search();
                },
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _search,
                child: _searchResults(s, _displayedRows(), discovery: false),
              ),
            ),
          ],
        ),
      );
    }
    final muted = configuredColor(context, 'var(--color-text-3)');
    final banner = widget.modern && discovery && !add ? _searchBanner() : null;
    final items = _displayedRows();
    return Scaffold(
      key: ValueKey('market-search-${widget.modern ? 'modern' : 'classic'}'),
      appBar: widget.modern && !add
          ? null
          : AppBar(
              title: Text(
                s.t(add ? 'Market2.add_watchlist' : 'search'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: add ? 19.2308 : 18,
                  height: add ? 26.9231 / 19.2308 : null,
                  fontWeight: FontWeight.w600,
                ),
              ),
              centerTitle: add ? true : null,
              toolbarHeight: add ? 57.6923 : 54,
            ),
      body: SafeArea(
        top: widget.modern && !add,
        child: Column(
          children: [
            _searchHeader(s, add: add),
            if (banner != null)
              Padding(
                padding: const EdgeInsets.only(top: 11.5385),
                child: ConfiguredCard(
                  key: const ValueKey('market-search-configured-banner'),
                  card: banner,
                ),
              ),
            if (discovery && !widget.modern)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    s.t('hot'),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            if (discovery && widget.modern) ...[
              Padding(
                padding: EdgeInsets.fromLTRB(
                  add ? 12.5 : 15.3846,
                  add ? 0 : 11.5385,
                  15.3846,
                  0,
                ),
                child: SizedBox(
                  height: 46.1538,
                  child: Row(
                    spacing: 23.0769,
                    children: [
                      for (final entry in {
                        'hot': s.t('Market2.hot_rank'),
                        'rise': s.t('Market2.rise_rank'),
                        'fall': s.t('Market2.fall_rank'),
                      }.entries)
                        Flexible(
                          child: SizedBox(
                            width: 61.5385,
                            child: InkWell(
                              key: ValueKey('market-ranking-${entry.key}'),
                              onTap: () => _selectRanking(entry.key),
                              child: Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 9.6154),
                                    child: Text(
                                      entry.value,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15.3846,
                                        height: 23.0769 / 15.3846,
                                        fontWeight: FontWeight.w500,
                                        color: _ranking == entry.key
                                            ? theme.colorScheme.onSurface
                                            : muted,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    height: 1.9231,
                                    width: 34.6154,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(
                                        .9615,
                                      ),
                                      color: _ranking == entry.key
                                          ? theme.colorScheme.onSurface
                                          : Colors.transparent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: add ? 13.4615 : 15.3846,
                ),
                child: DefaultTextStyle(
                  style: theme.textTheme.bodySmall!.copyWith(
                    fontSize: 11.5385,
                    height: 15.3846 / 11.5385,
                    color: muted,
                  ),
                  child: SizedBox(
                    height: 34.6154,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 30.7692,
                          child: Text(s.t('Market2.rank')),
                        ),
                        Expanded(child: Text(s.t('Market2.symbol'))),
                        SizedBox(
                          width: 92.3077,
                          child: _rankingHeading(
                            'price',
                            s.t('last_price_title'),
                          ),
                        ),
                        SizedBox(
                          width: 69.2308,
                          child: _rankingHeading('change', s.t('chg')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            if (widget.modern && !discovery) const SizedBox(height: 3.8462),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _search,
                child: _searchResults(s, items, discovery: discovery),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MarketWatchlistEditor extends StatefulWidget {
  const MarketWatchlistEditor({super.key, this.modern = true});
  final bool modern;
  @override
  State<MarketWatchlistEditor> createState() => _MarketWatchlistEditorState();
}

class _MarketWatchlistEditorState extends State<MarketWatchlistEditor> {
  List<Map<String, dynamic>>? _items;
  String? _error, _identity;
  int _generation = 0;
  bool _saving = false;
  final _selected = <String>{};
  String _owner() {
    final app = AppScope.of(context);
    return _marketContextIdentity(app);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_identity != _owner()) {
      _identity = _owner();
      _saving = false;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    _selected.clear();
    if (!AppScope.of(context).loggedIn) {
      setState(() => _items = []);
      return;
    }
    setState(() {
      _items = null;
      _error = null;
    });
    try {
      final items = await loadMarketItems(context, kind: 'optional');
      if (mounted && generation == _generation) setState(() => _items = items);
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = '$error');
      }
    }
  }

  Future<void> _write({bool remove = false}) async {
    if (_saving ||
        _items == null ||
        remove && _selected.isEmpty ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final app = AppScope.of(context), owner = _owner();
    if (!app.loggedIn || !['MT5', 'GTS2'].contains(app.platform)) return;
    final symbols = remove
        ? _selected.toList()
        : _items!.map((item) => textValue(item['symbol'])).toList();
    setState(() => _saving = true);
    try {
      if (remove) {
        await _writeMarketWatchlist(app, symbols, selected: false);
      } else {
        await app.api.post(
          app.platform == 'GTS2'
              ? '$_quoteBase/watchlist/sort'
              : '/violet/marketdata/sort_symbol_watch_list',
          app.platform == 'GTS2'
              ? {'platform': 'gts2', 'symbols': symbols}
              : {'platform': 'MT5', 'symbol_name': symbols},
        );
        if (owner == _marketContextIdentity(app)) app.marketWatchlistChanged();
      }
      if (!mounted || owner != _owner()) return;
      if (remove) {
        setState(() {
          _items!.removeWhere(
            (item) => symbols.contains(textValue(item['symbol'])),
          );
          _selected.clear();
        });
      } else {
        if (ModalRoute.isCurrentOf(context) != false) {
          Navigator.maybePop(context);
        }
      }
    } catch (error) {
      if (mounted && owner == _owner()) showMessage(context, '$error');
    } finally {
      if (mounted && owner == _owner()) setState(() => _saving = false);
    }
  }

  void _select(String symbol) {
    setState(() {
      if (!_selected.add(symbol)) _selected.remove(symbol);
    });
  }

  Widget _selectionMark(BuildContext context, bool selected) {
    final brand = configuredColor(context, 'var(--color-theme)');
    final modern = widget.modern;
    final size = modern ? 22.0 : 16.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: selected ? brand : Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(
          width: modern ? 1.5 : 2,
          color: selected
              ? brand
              : configuredColor(
                  context,
                  modern ? 'var(--color-border)' : 'var(--color-text-3)',
                ),
        ),
      ),
      child: selected
          ? Icon(Icons.check, color: Colors.white, size: modern ? 14 : 10)
          : null,
    );
  }

  Widget _symbolLabel(AppState app, Map<String, dynamic> item) {
    final modern = widget.modern;
    String normalize(dynamic value) {
      final text = value is String ? value.trim() : '';
      return text == '--' ? '' : text;
    }

    final symbol = normalize(item['symbol']);
    final sourceName = normalize(item['name']);
    final code = modern && sourceName.isNotEmpty ? sourceName : symbol;
    final alias = normalize(item['alias']);
    final display = normalize(item['display_name'] ?? item['displayName']);
    final chinese = app.locale == 'zh-CN' || app.locale == 'zh-TW';
    final gts2 = item['source'] == 'gts2';
    final candidates = !modern
        ? (app.locale == 'zh-CN' ? [alias] : const <String>[])
        : gts2 && alias.isEmpty
        ? const <String>[]
        : chinese
        ? [alias, if (gts2) display]
        : [display];
    final auxiliary = candidates
        .where((value) => value.isNotEmpty && value != code && value != symbol)
        .firstOrNull;
    final stableOnly = modern && gts2 && alias.isEmpty;
    final primary = stableOnly
        ? symbol
        : modern
        ? auxiliary ?? code
        : code;
    final secondary = modern
        ? (auxiliary == null ? null : code)
        : (app.locale == 'zh-CN' ? textValue(item['alias'], '--') : null);
    final icon = modern ? null : _classicSymbolIcon(item);
    return Row(
      spacing: 8,
      children: [
        ?icon,
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: modern ? 0 : 2,
            children: [
              Text(
                primary.isEmpty ? '--' : primary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: modern ? 16 : 14,
                  height: modern ? 22 / 16 : 20 / 14,
                  fontWeight: modern ? FontWeight.w600 : FontWeight.w700,
                ),
              ),
              if (secondary != null && secondary.isNotEmpty)
                Text(
                  secondary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: modern ? 18 / 12 : 16 / 12,
                    color: configuredColor(
                      context,
                      modern ? 'var(--color-text-3)' : 'var(--color-text-2)',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget? _classicSymbolIcon(Map<String, dynamic> item) {
    Widget image(String source, double size) => ClipOval(
      child: S86Image(source, width: size, height: size, fit: BoxFit.cover),
    );
    final group = _category(item['symbol_group'] ?? item['category']);
    if (group.toLowerCase() != 'forex') {
      final icon = textValue(item['icon']);
      return icon.isEmpty ? null : image(icon, 30);
    }
    final base = textValue(
      item['currency_base_icon'] ?? item['currencyBaseIcon'],
    );
    final profit = textValue(
      item['currency_profit_icon'] ?? item['currencyProfitIcon'],
    );
    return SizedBox(
      width: 30,
      height: 28,
      child: Stack(
        children: [
          if (base.isNotEmpty) image(base, 20),
          if (profit.isNotEmpty)
            Positioned(left: 14, top: 12, child: image(profit, 16)),
        ],
      ),
    );
  }

  Widget _columns(AppState app) {
    final modern = widget.modern;
    final action = modern ? 48.0 : 44.0;
    final muted = configuredColor(context, 'var(--color-text-3)');
    return SizedBox(
      height: modern ? 40 : 36,
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          start: modern ? 64 : 48,
          end: modern ? 20 : 16,
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(fontSize: modern ? 13 : 12, color: muted),
          child: Row(
            spacing: modern ? 0 : 8,
            children: [
              Expanded(
                child: Text(app.t(modern ? 'Market2.symbol' : 'product')),
              ),
              for (final key in ['top', 'drag'])
                SizedBox(
                  width: action,
                  child: Text(
                    app.t(modern ? 'Market2.$key' : key),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(AppState app, List<Map<String, dynamic>> list, int index) {
    final modern = widget.modern;
    final item = list[index];
    final symbol = textValue(item['symbol']);
    final selected = _selected.contains(symbol);
    final action = modern ? 48.0 : 44.0;
    final top = app.t(modern ? 'Market2.top' : 'top');
    final drag = app.t(modern ? 'Market2.drag' : 'drag');
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget icon(String name, IconData fallback) => modern
        ? S86Image(
            'assets/images/market2/$name.svg',
            width: 18,
            height: 18,
            color: dark ? const Color(0xffb8b8b8) : null,
          )
        : Icon(fallback, size: 16);
    return Container(
      key: ValueKey(symbol),
      height: modern ? 70 : 64,
      decoration: BoxDecoration(
        color: configuredColor(context, 'var(--color-bg)'),
        borderRadius: modern ? BorderRadius.circular(12) : null,
        border: modern
            ? null
            : Border(
                bottom: BorderSide(
                  color: configuredColor(context, 'var(--color-border)'),
                  width: .5,
                ),
              ),
      ),
      child: Row(
        spacing: modern ? 0 : 8,
        children: [
          SizedBox(
            width: modern ? 38 : 24,
            height: 44,
            child: Semantics(
              selected: selected,
              label: modern
                  ? app.t('Market2.select_symbol', args: {'symbol': symbol})
                  : symbol,
              button: true,
              child: InkWell(
                key: ValueKey('market-edit-select-$symbol'),
                onTap: _saving ? null : () => _select(symbol),
                child: Align(
                  alignment: modern
                      ? AlignmentDirectional.centerStart
                      : Alignment.center,
                  child: _selectionMark(context, selected),
                ),
              ),
            ),
          ),
          Expanded(child: _symbolLabel(app, item)),
          SizedBox.square(
            dimension: action,
            child: IconButton(
              key: ValueKey('market-edit-top-$symbol'),
              padding: EdgeInsets.zero,
              tooltip: top,
              onPressed: _saving
                  ? null
                  : () {
                      if (index > 0) {
                        setState(() => list.insert(0, list.removeAt(index)));
                      }
                    },
              icon: icon('pin', Icons.vertical_align_top),
            ),
          ),
          ReorderableDragStartListener(
            key: ValueKey('market-edit-drag-$symbol'),
            index: index,
            enabled: !_saving,
            child: Tooltip(
              message: drag,
              child: SizedBox.square(
                dimension: action,
                child: Center(child: icon('drag', Icons.menu)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer(AppState app, List<Map<String, dynamic>> list) {
    final modern = widget.modern;
    final all = list.isNotEmpty && _selected.length == list.length;
    final canRemove = !_saving && _selected.isNotEmpty;
    final foreground = modern
        ? configuredColor(context, 'var(--color-theme)')
        : configuredColor(context, 'var(--color-on-theme)');
    final background = configuredColor(
      context,
      modern ? 'var(--color-bg-2)' : 'var(--color-danger)',
    );
    return Container(
      key: const ValueKey('market-edit-footer'),
      decoration: BoxDecoration(
        color: configuredColor(context, 'var(--color-bg)'),
        border: Border(
          top: BorderSide(
            color: configuredColor(context, 'var(--color-border)'),
            width: modern ? 1 : .5,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Container(
          constraints: BoxConstraints(minHeight: modern ? 107 : 65.5),
          padding: modern
              ? const EdgeInsets.fromLTRB(20, 28, 20, 18)
              : const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            crossAxisAlignment: modern
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  heightFactor: 1,
                  child: Semantics(
                    selected: all,
                    button: true,
                    child: InkWell(
                      key: const ValueKey('market-edit-select-all'),
                      onTap: _saving || list.isEmpty
                          ? null
                          : () => setState(() {
                              _selected.clear();
                              if (!all) {
                                _selected.addAll(
                                  list.map((item) => textValue(item['symbol'])),
                                );
                              }
                            }),
                      child: SizedBox(
                        height: modern ? 40 : 44,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8,
                          children: [
                            _selectionMark(context, all),
                            Flexible(
                              child: Text(
                                app.t('select_all'),
                                style: TextStyle(fontSize: modern ? 16 : 14),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              TextButton(
                key: const ValueKey('market-edit-remove'),
                onPressed: canRemove ? () => _write(remove: true) : null,
                style: TextButton.styleFrom(
                  foregroundColor: foreground,
                  disabledForegroundColor: configuredColor(
                    context,
                    'var(--color-text-3)',
                  ),
                  backgroundColor: background,
                  disabledBackgroundColor: background,
                  minimumSize: Size(modern ? 96 : 84, modern ? 40 : 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(modern ? 10 : 6),
                  ),
                  textStyle: TextStyle(fontSize: modern ? 16 : 14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    if (!modern) const Icon(Icons.delete_outline, size: 16),
                    Text(app.t(modern ? 'Market2.remove' : 'remove')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), list = _items ?? [];
    final modern = widget.modern;
    final background = configuredColor(context, 'var(--color-bg)');
    return Scaffold(
      key: ValueKey('market-edit-${modern ? 'modern' : 'classic'}'),
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        centerTitle: true,
        toolbarHeight: modern ? 64 : 44,
        title: Text(
          app.t(modern ? 'Market2.edit_optional' : 'edit_options'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: modern ? 20 : 18,
            fontWeight: FontWeight.w600,
          ),
        ),
        actions: [
          TextButton(
            onPressed: _items == null || _saving || !app.loggedIn
                ? null
                : _write,
            style: TextButton.styleFrom(
              textStyle: TextStyle(
                fontSize: modern ? 16 : 14,
                fontWeight: modern ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            child: Text(app.t('complete')),
          ),
        ],
      ),
      body: !app.loggedIn
          ? Center(
              child: TextButton(
                onPressed: () => openLink(context, '/mine/login'),
                child: Text(app.t('login')),
              ),
            )
          : _error != null
          ? ErrorView(message: _error!, onRetry: _load)
          : Column(
              children: [
                _columns(app),
                Expanded(
                  child: _items == null
                      ? modern
                            ? const _Market2LoadingRows()
                            : const LoadingView()
                      : list.isEmpty
                      ? modern
                            ? Padding(
                                padding: const EdgeInsets.only(top: 80),
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: Text(
                                    app.t('noData'),
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: configuredColor(
                                        context,
                                        'var(--color-text-3)',
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink()
                      : ReorderableListView.builder(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            modern ? 0 : 10,
                            16,
                            0,
                          ),
                          buildDefaultDragHandles: false,
                          itemCount: list.length,
                          onReorder: (oldIndex, newIndex) {
                            if (_saving) return;
                            setState(() {
                              if (newIndex > oldIndex) newIndex--;
                              list.insert(newIndex, list.removeAt(oldIndex));
                            });
                          },
                          itemBuilder: (_, index) => _row(app, list, index),
                        ),
                ),
              ],
            ),
      bottomNavigationBar: app.loggedIn ? _footer(app, list) : null,
    );
  }
}

class _Market2LoadingRows extends StatelessWidget {
  const _Market2LoadingRows({this.spread = false});
  final bool spread;

  @override
  Widget build(BuildContext context) {
    final shade = configuredColor(context, 'var(--color-bg-2)');
    Widget bar(double height, {double? width}) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: shade,
        borderRadius: BorderRadius.circular(4),
      ),
    );
    return ExcludeSemantics(
      child: ListView(
        key: const ValueKey('market2-loading-rows'),
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          for (final width in [
            88.0,
            116.0,
            72.0,
            104.0,
            80.0,
            96.0,
            76.0,
            112.0,
          ])
            SizedBox(
              height: spread ? 73.08 : 64,
              child: Row(
                spacing: spread ? 7.69 : 16,
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        bar(12, width: width),
                        bar(10, width: 52),
                      ],
                    ),
                  ),
                  if (spread) ...[
                    bar(32.69, width: 96.15),
                    bar(32.69, width: 96.15),
                  ] else ...[
                    bar(12, width: 58),
                    bar(30, width: 72),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class MarketCardSection extends StatefulWidget {
  const MarketCardSection({
    super.key,
    required this.style,
    this.payload,
    this.title,
    this.onSelectSymbol,
    this.quoteSessionFactory,
  });
  final String style;
  final Map<String, dynamic>? payload;
  final String? title;
  final ValueChanged<String>? onSelectSymbol;
  final Gts2TradeSession Function(AppState)? quoteSessionFactory;
  @override
  State<MarketCardSection> createState() => _MarketCardSectionState();
}

class _MarketCardSectionState extends State<MarketCardSection>
    with _RealtimeMarketQuotes<MarketCardSection> {
  List<Map<String, dynamic>>? _items;
  String? _error, _identity;
  int _generation = 0, _page = 0, _sort = 0, _watchlistRevision = 0;
  bool _recommend = false, _adding = false, _showLine = true, _spread = false;
  bool _directoryHasNoVisibleSymbols = false;
  final _selected = <String>{};
  bool get _generic => widget.style.startsWith('market_');
  int get _genericLimit =>
      int.tryParse(textValue(widget.payload?['limit'])) ??
      (widget.style == 'market_7' ? 6 : 4);
  bool get _self => widget.style.startsWith('selfmarket');
  bool get _optional => _self || widget.payload?['isOptional'] == true;
  bool get _hot => widget.style.startsWith('hotmarket');
  int get _pageSize => widget.style == 'selfmarket_2' ? 8 : 6;
  @override
  List<Map<String, dynamic>> get quoteRows => _items ?? [];
  @override
  set quoteRows(List<Map<String, dynamic>> value) => _items = value;
  @override
  Iterable<Map<String, dynamic>> get subscribedQuoteRows =>
      !_generic && AppScope.of(context).platform == 'GTS2'
      ? quoteRows.where(_gtsRealtimeQuoteEligible)
      : quoteRows;

  @override
  Gts2TradeSession createQuoteSession(AppState state) =>
      widget.quoteSessionFactory?.call(state) ??
      Gts2TradeSession(
        state,
        resumeQuotesOnIdentityChange: _generic,
        allowPartialQuoteSubscriptions: !_generic,
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!updateQuoteRoute()) return;
    final app = AppScope.of(context);
    final identity =
        '${_marketContextIdentity(app)}:${app.loggedIn}:${app.locale}';
    if (identity != _identity ||
        _optional && _watchlistRevision != app.marketWatchlistRevision) {
      if (!_generic && identity != _identity) disposeQuoteSession();
      _identity = identity;
      _load();
    } else if (_items?.isNotEmpty ?? false) {
      watchQuoteRows();
    }
  }

  @override
  void didUpdateWidget(covariant MarketCardSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.style != widget.style ||
        oldWidget.payload.toString() != widget.payload.toString()) {
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    if (!_generic && AppScope.of(context).platform == 'GTS2') {
      pauseQuotesForReload();
    }
    setState(() {
      _error = null;
      _items = null;
      _directoryHasNoVisibleSymbols = false;
      _selected.clear();
      _page = 0;
    });
    try {
      final state = AppScope.of(context);
      final contextOwner = _marketContextIdentity(state);
      bool current() =>
          mounted &&
          generation == _generation &&
          identical(AppScope.of(context), state) &&
          contextOwner == _marketContextIdentity(state);
      if (_optional) _watchlistRevision = state.marketWatchlistRevision;
      var recommend = _self && !state.loggedIn;
      final payload = widget.payload ?? {};
      final configuredKind = payload['isHot'] == true
          ? 'hot'
          : payload['isOptional'] == true
          ? 'optional'
          : textValue(payload['symbols']).isEmpty &&
                textValue(payload['keyword']).isEmpty &&
                textValue(payload['symbol_group']).isEmpty &&
                !payload.containsKey('isHot') &&
                !payload.containsKey('isOptional')
          ? 'hot'
          : 'category';
      final result = await _loadMarketPage(
        context,
        kind: _generic
            ? configuredKind
            : _self
            ? (recommend ? 'recommend' : 'optional')
            : _hot
            ? 'hot'
            : 'category',
        category: _category(widget.payload?['symbol_group']),
        keyword: textValue(payload['keyword']),
        sortOrder: 'OrderDefault',
        symbols: textValue(payload['symbols']),
        limit: _generic
            ? _genericLimit
            : int.tryParse(
                    textValue(
                      widget.payload?['count'] ?? widget.payload?['limit'],
                    ),
                  ) ??
                  100,
        isCurrent: current,
        visibleInCurrentAccount: !_generic,
      );
      if (!mounted || !current()) return;
      var items = result.items;
      if (_generic) {
        items = items.take(_genericLimit > 0 ? _genericLimit : 0).toList();
      }
      if (_self && items.isEmpty && !recommend) {
        recommend = true;
        items = await loadMarketItems(context, kind: 'recommend', limit: 100);
      }
      if (!current()) return;
      if (!_generic &&
          !_hot &&
          !recommend &&
          quoteRouteActive &&
          contextOwner == _marketContextIdentity(state) &&
          items.isNotEmpty) {
        state.selectMarketSymbol(items.first, onlyIfUnset: true);
      }
      setState(() {
        _items = items;
        _directoryHasNoVisibleSymbols = result.noVisibleSymbols;
        _recommend = recommend;
        if (recommend) {
          _selected.addAll(items.map((item) => textValue(item['symbol'])));
        }
      });
      watchQuoteRows();
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = '$error');
      }
    }
  }

  void _nextRecommendations() {
    if ((_items?.length ?? 0) <= _pageSize) {
      showMessage(context, AppScope.of(context).t('no_more'));
      return;
    }
    setState(
      () =>
          _page = (_page + 1) % ((_items!.length + _pageSize - 1) ~/ _pageSize),
    );
  }

  Future<void> _addSelected() async {
    if (_adding) return;
    final app = AppScope.of(context);
    if (!app.loggedIn) {
      await openLink(context, '/mine/login');
      return;
    }
    if (_selected.isEmpty) {
      showMessage(context, app.t('add_stock_null_tips'));
      return;
    }
    final generation = _generation;
    setState(() => _adding = true);
    try {
      await _addMarketWatchlist(app, _selected.toList());
      if (mounted && generation == _generation) {
        showMessage(context, app.t('add_success'));
        await _load();
      }
    } catch (error) {
      if (mounted && generation == _generation) showMessage(context, '$error');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Widget _recommendationCard(Map<String, dynamic> item, VoidCallback toggle) {
    final rich = widget.style == 'selfmarket_1';
    final rate = marketNumber(item['change_rate']);
    final selected = _selected.contains(item['symbol']);
    return InkWell(
      key: ValueKey('${widget.style}-${item['symbol']}'),
      onTap: _adding ? null : toggle,
      child: Container(
        constraints: BoxConstraints(minHeight: rich ? 108 : 64),
        padding: EdgeInsets.fromLTRB(14, rich ? 24 : 14, 14, 14),
        decoration: BoxDecoration(
          color: configuredColor(context, 'var(--color-bg-card)'),
          borderRadius: BorderRadius.circular(rich ? 10 : 12),
        ),
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.only(right: rich ? 12 : 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        textValue(item['name'], textValue(item['symbol'])),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        textValue(item['alias']),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: configuredColor(
                            context,
                            'var(--color-text-3)',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (rich) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Text(
                        marketValue(item['ask']),
                        style: const TextStyle(fontSize: 13),
                      ),
                      Text(
                        rate == null
                            ? '--'
                            : '${rate > 0 ? '+' : ''}${item['change_rate']}%',
                        style: TextStyle(
                          fontSize: 11,
                          color: rate == null
                              ? null
                              : marketTone(context, rate),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
            Positioned(
              right: 0,
              top: 0,
              child: Icon(
                rich
                    ? selected
                          ? Icons.check_circle
                          : Icons.circle_outlined
                    : selected
                    ? Icons.check_box
                    : Icons.check_box_outline_blank,
                size: rich ? 20 : 18,
                color: rich && selected
                    ? Theme.of(context).colorScheme.primary
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _recommendations(List<Map<String, dynamic>> items) {
    final app = AppScope.of(context);
    void toggle(Map<String, dynamic> item) => setState(() {
      final symbol = textValue(item['symbol']);
      if (!_selected.add(symbol)) _selected.remove(symbol);
    });
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  app.t('custom_recommendations'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _adding ? null : _nextRecommendations,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(
                  app.t('refresh'),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ),
        if (widget.style != 'selfmarket_3')
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: LayoutBuilder(
              builder: (context, constraints) => Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final item in items)
                    SizedBox(
                      width: (constraints.maxWidth - 10) / 2,
                      child: _recommendationCard(item, () => toggle(item)),
                    ),
                ],
              ),
            ),
          )
        else
          for (final item in items)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 22,
                    child: Checkbox(
                      shape: const CircleBorder(),
                      value: _selected.contains(item['symbol']),
                      onChanged: _adding ? null : (_) => toggle(item),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(context).dividerColor,
                          width: .5,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: _ConfiguredMarketQuote(
                        item: item,
                        style: 'selfmarket_3',
                        onTap: _adding ? null : () => toggle(item),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        if (items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: OutlinedButton(
              key: const ValueKey('market-card-add-selected'),
              style: OutlinedButton.styleFrom(
                foregroundColor: widget.style == 'selfmarket_3'
                    ? const Color(0xfff68d04)
                    : Theme.of(context).scaffoldBackgroundColor,
                backgroundColor: widget.style == 'selfmarket_3'
                    ? Colors.transparent
                    : Theme.of(context).colorScheme.onSurface,
                side: widget.style == 'selfmarket_3'
                    ? const BorderSide(color: Color(0xfff68d04))
                    : BorderSide.none,
                minimumSize: Size(
                  widget.style == 'selfmarket_3' ? 250 : 152,
                  42,
                ),
                shape: const StadiumBorder(),
              ),
              onPressed: _adding ? null : _addSelected,
              child: Text(app.t('one_touch_add_optional')),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    var items = List<Map<String, dynamic>>.from(_items ?? []);
    if (_generic) {
      return Column(
        key: ValueKey('market-card-${widget.style}'),
        children: [
          if (_error != null)
            ErrorView(message: _error!, onRetry: _load)
          else if (_items == null)
            const SizedBox(height: 100, child: LoadingView())
          else
            _MarketRecommendationLayout(
              style: widget.style,
              items: items,
              title: app.t(
                RegExp(r'^market_[2-7]$').hasMatch(widget.style)
                    ? 'quote_recommendation'
                    : 'market_recommendation',
              ),
              payload: widget.payload ?? {},
              onSelectSymbol: widget.onSelectSymbol,
            ),
        ],
      );
    }
    final noVisible = app.platform == 'GTS2' && noVisibleQuoteSymbols;
    if (app.platform == 'GTS2') {
      items = items.map(displayGtsQuoteRow).toList();
    }
    final showNoVisible =
        _items?.isEmpty == true && (noVisible || _directoryHasNoVisibleSymbols);
    if (_sort != 0) {
      items.sort((a, b) {
        final first = marketNumber(a['change_rate']),
            second = marketNumber(b['change_rate']);
        if (first == null) return second == null ? 0 : 1;
        if (second == null) return -1;
        return (_sort == 1 ? 1 : -1) * first.compareTo(second);
      });
    }
    if (_recommend) {
      items = items.skip(_page * _pageSize).take(_pageSize).toList();
    }
    if (_hot) items = items.take(5).toList();
    return Column(
      key: ValueKey('market-card-${widget.style}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showNoVisible)
          ErrorView(message: app.t('gts2_no_visible_symbols'), onRetry: _load)
        else if (realtimeUnavailable && !noVisible)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              app.t('network_error_title'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (_hot)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    app.t('HotMarket.title'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (_hot)
                  IconButton(
                    onPressed: () =>
                        openLink(context, '/market', params: {'tab': 'market'}),
                    icon: const Icon(Icons.chevron_right, size: 20),
                  ),
              ],
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
              ],
            ),
          )
        else if (_items == null)
          const SizedBox(height: 100, child: LoadingView())
        else if (_items!.isEmpty) ...[
          if (!showNoVisible) const SizedBox(height: 140, child: EmptyView()),
        ] else if (_recommend)
          _recommendations(items)
        else ...[
          if (!_hot && widget.style != 'categorymarket_3')
            _ClassicMarketToolbar(
              spread: _spread,
              showLine: _showLine,
              sort: _sort,
              toggleSpread: () => setState(() => _spread = !_spread),
              toggleTrend: () => setState(() => _showLine = !_showLine),
              toggleSort: () => setState(() => _sort = (_sort + 1) % 3),
            ),
          if (_hot || widget.style == 'categorymarket_3')
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  if (_hot)
                    SizedBox(
                      width: 28,
                      child: Text(
                        app.t('HotMarket.rank'),
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  Expanded(
                    child: TextButton(
                      onPressed: _hot
                          ? null
                          : () => setState(() => _sort = (_sort + 1) % 3),
                      child: Text(
                        app.t(_hot ? 'HotMarket.product' : 'market_name'),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  for (final title in [
                    _hot ? 'HotMarket.latestPrice' : 'price',
                    _hot ? 'HotMarket.changeRate' : '24H',
                  ])
                    SizedBox(
                      width: 80,
                      child: TextButton(
                        onPressed: _hot
                            ? null
                            : () => setState(() => _sort = (_sort + 1) % 3),
                        child: Text(
                          title == '24H' ? title : app.t(title),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          for (var index = 0; index < items.length; index++)
            MarketQuoteRow(
              item: items[index],
              modern: false,
              variant: widget.style,
              spread: _spread,
              showLine: _showLine,
              onTap: widget.onSelectSymbol == null
                  ? null
                  : () {
                      app.selectMarketSymbol(items[index]);
                      widget.onSelectSymbol!(textValue(items[index]['symbol']));
                    },
              rank: _hot ? index + 1 : null,
            ),
        ],
      ],
    );
  }
}

/// MarketAdapter 九种配置卡只变更排版，共用父组件的行情列表与订阅。
class _MarketRecommendationLayout extends StatelessWidget {
  const _MarketRecommendationLayout({
    required this.style,
    required this.items,
    required this.title,
    required this.payload,
    this.onSelectSymbol,
  });
  final String style, title;
  final List<Map<String, dynamic>> items;
  final Map<String, dynamic> payload;
  final ValueChanged<String>? onSelectSymbol;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), theme = Theme.of(context);
    final variant = int.tryParse(style.split('_').last) ?? 1;
    Color tone(Map<String, dynamic> item) {
      final value = marketNumber(item['change_rate']);
      return value == null || value == 0 || !value.isFinite
          ? configuredColor(context, 'var(--color-text-3)')
          : marketTone(context, value);
    }

    String rate(Map<String, dynamic> item) {
      final value = marketNumber(item['change_rate']);
      return value == null ||
              !value.isFinite ||
              item['price_mode'] == 'unavailable'
          ? '--'
          : '${value > 0 ? '+' : ''}${item['change_rate']}%';
    }

    String price(Map<String, dynamic> item) =>
        item['price_mode'] == 'unavailable' ? '--' : marketValue(item['bid']);
    Widget icon(Map<String, dynamic> item, double size) {
      final primary = textValue(item['icon'] ?? item['currency_base_icon']);
      Widget image(String source, double width) => source.isEmpty
          ? Container(
              width: width,
              height: width,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: configuredColor(context, 'var(--color-bg-card)'),
              ),
            )
          : ClipOval(
              child: S86Image(
                source,
                width: width,
                height: width,
                fit: BoxFit.cover,
              ),
            );
      return SizedBox(
        width: size,
        height: size,
        child: Stack(
          children: [
            image(primary, size),
            if (_category(item['symbol_group']) == 'Forex' &&
                textValue(item['currency_profit_icon']).isNotEmpty)
              Positioned(
                bottom: 0,
                right: 0,
                child: image(
                  textValue(item['currency_profit_icon']),
                  size * .45,
                ),
              ),
          ],
        ),
      );
    }

    Widget names(
      Map<String, dynamic> item, {
      double font = 16,
      bool withIcon = true,
    }) => Row(
      children: [
        if (withIcon) ...[
          icon(item, variant == 4 ? 28 : 24),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                textValue(item['name'], textValue(item['symbol'])),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: font,
                  fontWeight: FontWeight.w600,
                  height: 1.1,
                ),
              ),
              if (app.locale == 'zh-CN' && textValue(item['alias']).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    textValue(item['alias']),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      color: configuredColor(context, 'var(--color-text-3)'),
                      height: 1.1,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    Widget change(Map<String, dynamic> item, {bool pill = false}) => Container(
      padding: pill
          ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4)
          : EdgeInsets.zero,
      decoration: BoxDecoration(
        color: pill ? tone(item).withValues(alpha: .1) : null,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Text(
        rate(item),
        maxLines: 1,
        style: TextStyle(fontSize: 12, color: tone(item), height: 1),
      ),
    );
    Widget chart(Map<String, dynamic> item, double height) {
      final points = asMaps(item['points'])
          .map((point) => marketNumber(point['price']))
          .whereType<double>()
          .where((n) => n.isFinite)
          .toList();
      return SizedBox(
        height: height,
        width: double.infinity,
        child: points.isEmpty
            ? const SizedBox.shrink()
            : CustomPaint(painter: _QuoteTrendPainter(points, tone(item))),
      );
    }

    Widget tap(Map<String, dynamic> item, Widget child) => InkWell(
      key: ValueKey('$style-${item['symbol']}'),
      onTap: () {
        final symbol = textValue(item['symbol']);
        if (onSelectSymbol != null) {
          onSelectSymbol!(symbol);
        } else {
          openLink(context, '/market/detail', params: {'symbol': symbol});
        }
      },
      child: child,
    );
    Widget tile(
      Map<String, dynamic> item, {
      double? height,
      bool drawChart = true,
      bool compact = false,
    }) => tap(
      item,
      Container(
        height: height,
        decoration: BoxDecoration(
          color: configuredColor(
            context,
            variant == 2 ? 'var(--color-bg-card)' : 'var(--color-bg-card-2)',
          ),
          borderRadius: BorderRadius.circular(variant >= 6 ? 12 : 8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (variant == 6)
                    Align(
                      alignment: Alignment.centerRight,
                      child: change(item),
                    ),
                  names(
                    item,
                    font: compact
                        ? 12
                        : variant == 6
                        ? 14
                        : 16,
                    withIcon: !compact,
                  ),
                  SizedBox(height: compact ? 6 : 15),
                  Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '\$${price(item)}',
                            style: TextStyle(
                              fontSize: compact ? 15 : 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      if (variant != 6 && !compact) ...[
                        const SizedBox(width: 5),
                        change(item, pill: true),
                      ],
                    ],
                  ),
                  if (compact) ...[const SizedBox(height: 4), change(item)],
                ],
              ),
            ),
            if (drawChart)
              Expanded(
                child: chart(
                  item,
                  compact
                      ? 48
                      : variant == 2
                      ? 97
                      : 80,
                ),
              ),
          ],
        ),
      ),
    );
    Widget row(Map<String, dynamic> item) => tap(
      item,
      Container(
        padding: EdgeInsets.all(variant == 5 || variant == 6 ? 16 : 0),
        constraints: BoxConstraints(minHeight: variant == 9 ? 80 : 72),
        decoration: BoxDecoration(
          color: variant == 5 || variant == 6
              ? configuredColor(context, 'var(--color-bg-card-2)')
              : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            if (variant == 4)
              Expanded(child: names(item))
            else ...[
              icon(item, 40),
              const SizedBox(width: 12),
              Expanded(child: names(item, withIcon: false)),
            ],
            if (variant == 4)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: SizedBox(
                  width: MediaQuery.sizeOf(context).width < 350 ? 60 : 80,
                  child: chart(item, 28),
                ),
              ),
            const SizedBox(width: 8),
            SizedBox(
              width: variant == 9 ? 72 : 85,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${variant == 9 ? '' : '\$'}${price(item)}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  variant == 9
                      ? Text(
                          '≈ \$${price(item)}',
                          style: TextStyle(
                            fontSize: 10,
                            color: theme.disabledColor,
                          ),
                        )
                      : change(item, pill: variant == 5),
                ],
              ),
            ),
            if (variant == 9) ...[
              const SizedBox(width: 10),
              change(item, pill: true),
            ],
          ],
        ),
      ),
    );
    Widget body;
    if (variant == 2) {
      body = SizedBox(
        height: 205,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (_, index) =>
              SizedBox(width: 180, child: tile(items[index], height: 205)),
        ),
      );
    } else if (variant == 3) {
      body = items.isEmpty
          ? const SizedBox.shrink()
          : SizedBox(
              height: 210,
              child: Row(
                children: [
                  Expanded(child: tile(items.first, height: 210)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      children: [
                        for (final item in items.skip(1).take(2)) ...[
                          Expanded(child: tile(item, drawChart: false)),
                          if (item == items[1]) const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
    } else if (variant == 6) {
      body = Column(
        children: [
          SizedBox(
            height: 200,
            child: Row(
              children: [
                for (final (index, item) in items.take(2).indexed) ...[
                  if (index > 0) const SizedBox(width: 10),
                  Expanded(child: tile(item, height: 200)),
                ],
              ],
            ),
          ),
          for (final item in items.skip(2)) ...[
            const SizedBox(height: 12),
            row(item),
          ],
        ],
      );
    } else if (variant == 7) {
      body = LayoutBuilder(
        builder: (context, bounds) => Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in items)
              SizedBox(
                width: (bounds.maxWidth - 16) / 3,
                height: 148,
                child: tile(item, height: 148, compact: true),
              ),
          ],
        ),
      );
    } else if (variant == 8) {
      body = SizedBox(
        height: 108,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (context, index) {
            final item = items[index];
            return SizedBox(
              width: ((MediaQuery.sizeOf(context).width - 48) / 2.5).clamp(
                120,
                180,
              ),
              child: tap(
                item,
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: configuredColor(context, 'var(--color-bg-card-2)'),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              textValue(
                                item['name'],
                                textValue(item['symbol']),
                              ).split('/').first,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1,
                                color: theme.disabledColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          change(item),
                        ],
                      ),
                      const SizedBox(height: 10),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          price(item),
                          style: const TextStyle(
                            fontSize: 20,
                            height: 1,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '≈ \$${price(item)}',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1,
                            color: theme.disabledColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    } else if (variant == 1) {
      body = Column(
        children: [
          for (final item in items)
            MarketQuoteRow(
              item: item,
              modern: false,
              showLine: payload['showLine'] != false,
              spread: payload['mode'] == 'spreadMode',
              onTap: () => onSelectSymbol != null
                  ? onSelectSymbol!(textValue(item['symbol']))
                  : openLink(
                      context,
                      '/market/detail',
                      params: {'symbol': item['symbol']},
                    ),
            ),
        ],
      );
    } else {
      body = Column(
        children: [
          for (final (index, item) in items.indexed) ...[
            if (index > 0 && variant == 5) const SizedBox(height: 12),
            row(item),
          ],
        ],
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
        variant == 8 ? 0 : 12,
        variant == 8 ? 2 : 12,
        variant == 8 ? 0 : 12,
        variant == 8 ? 2 : 20,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (variant != 8)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        openLink(context, '/market', params: {'tab': 'market'}),
                    child: Text(
                      app.t('Market.more'),
                      style: TextStyle(
                        fontSize: 12,
                        color: configuredColor(context, 'var(--color-text-2)'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          body,
        ],
      ),
    );
  }
}

class MarketDetailPage extends StatefulWidget {
  const MarketDetailPage({
    super.key,
    required this.symbol,
    this.liveSessionFactory,
    this.modern = true,
  }) : quoteOnly = false,
       liveEnabled = true,
       onQuoteSession = null;
  const MarketDetailPage.quote({
    super.key,
    required this.symbol,
    this.liveSessionFactory,
    this.modern = true,
    this.liveEnabled = true,
    this.onQuoteSession,
  }) : quoteOnly = true;
  final String symbol;
  final Gts2TradeSession Function(AppState)? liveSessionFactory;
  final bool modern, quoteOnly, liveEnabled;
  final ValueChanged<Gts2TradeSession>? onQuoteSession;
  @override
  State<MarketDetailPage> createState() => _MarketDetailPageState();
}

class _MarketDetailPageState extends State<MarketDetailPage>
    with WidgetsBindingObserver {
  static const _klinePageSize = 300;
  Map<String, dynamic> _info = {}, _contract = {};
  List<MarketBar> _bars = [];
  String _period = 'TICK', _identity = '';
  bool _loading = true;
  String? _error;
  int _generation = 0;
  Gts2TradeSession? _live;
  Mt5MarketSession? _mt5;
  Stopwatch? _mt5ViewClock, _mt5GapClock;
  bool _mt5ReadingGap = false;
  bool _historyFinished = false;
  Object? _historyRequest;
  int _timezone = 8;
  int _liveRevision = -1;
  String? _liveError, _baselineError;
  bool _routeWasActive = true, _chartPopupActive = false;
  Future<dynamic>? _gts2ContractRequest;
  Timer? _gts2SessionTimer;
  ({double boundary, int remainingMs, Stopwatch elapsed})? _gts2SessionDeadline;
  double? _expiredGts2SessionBoundary;
  bool _wasBackgrounded = false;
  bool get _chartRouteActive =>
      (ModalRoute.isCurrentOf(context) ?? true) || _chartPopupActive;
  String get _wirePeriod =>
      const {
        'TICK': 'M1',
        '1MIN': 'M1',
        '5MIN': 'M5',
        '15MIN': 'M15',
        '30MIN': 'M30',
        '1H': 'H1',
        '2H': 'H2',
        '4H': 'H4',
        '1D': 'D1',
        '1W': 'W1',
        '1MO': 'MN1',
      }[_period] ??
      'M1';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasBackgrounded = true;
      if (!widget.quoteOnly) _liveRevision = -1;
      _gts2SessionTimer?.cancel();
      _gts2SessionTimer = null;
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      if (widget.quoteOnly ||
          !_chartRouteActive ||
          AppScope.of(context).platform != 'GTS2') {
        return;
      }
      final deadline = _gts2SessionDeadline;
      if (deadline != null &&
          deadline.elapsed.elapsedMilliseconds >= deadline.remainingMs) {
        _expireGts2Session(deadline.boundary);
      } else {
        _scheduleGts2SessionRefresh();
      }
      unawaited(_refreshGts2Contract());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_chartRouteActive) {
      _routeWasActive = false;
      _generation++;
      _liveRevision = -1;
      _resetGts2ContractRead();
      _live?.close();
      _stopMt5();
      return;
    }
    final routeResumed = !_routeWasActive;
    _routeWasActive = true;
    final s = AppScope.of(context);
    final identity = _marketContextIdentity(s);
    if (_identity != identity) {
      _identity = identity;
      _contract = {};
      _resetGts2ContractRead();
      _live?.removeListener(_liveChanged);
      _live?.dispose();
      _live = null;
      _stopMt5();
      _liveRevision = -1;
      _baselineError = null;
      _liveError = null;
      _load();
    } else if (routeResumed) {
      _load();
    } else if (_live != null && _info.isNotEmpty) {
      unawaited(_attachLive());
    }
  }

  @override
  void didUpdateWidget(covariant MarketDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.symbol != widget.symbol ||
        oldWidget.quoteOnly != widget.quoteOnly ||
        oldWidget.liveEnabled != widget.liveEnabled) {
      if (oldWidget.symbol != widget.symbol ||
          oldWidget.quoteOnly != widget.quoteOnly) {
        _contract = {};
        _resetGts2ContractRead();
      }
      _live?.removeListener(_liveChanged);
      _live?.dispose();
      _live = null;
      _stopMt5();
      _liveRevision = -1;
      _load();
    }
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    _resetGts2ContractRead();
    _live?.removeListener(_liveChanged);
    _live?.dispose();
    _stopMt5();
    super.dispose();
  }

  void _stopMt5() {
    _mt5?.unwatch(this);
    _mt5 = null;
    _mt5ViewClock = null;
    _mt5GapClock = null;
    _mt5ReadingGap = false;
  }

  void _attachMt5(AppState state) {
    if (!widget.liveEnabled || !_chartRouteActive) return;
    if (_mt5 != null && !identical(_mt5, state.mt5Market)) _stopMt5();
    _mt5ViewClock = Stopwatch()..start();
    final generation = _generation;
    _mt5 = state.mt5Market
      ..watchDetail(this, widget.symbol, _period, (type, quote) {
        if (!mounted || generation != _generation || !_chartRouteActive) {
          return;
        }
        if (type == 'SEND_SYMBOL_TICK_STAT') {
          _updateMt5Bar(quote);
        } else {
          final update = _mt5QuoteSeconds(
            quote['update_time'] ?? quote['timestamp'],
          );
          final previous = _mt5QuoteSeconds(
            _info['update_time'] ?? _info['timestamp'],
          );
          if (update != null && previous != null && update < previous) return;
          setState(() {
            _info = {
              ..._info,
              for (final key in [
                'price',
                'close',
                'bid',
                'ask',
                'spread',
                'price_spread',
                'pre_close',
                'open',
                'high',
                'low',
                'change_rate',
                'change',
                'update_time',
                'timestamp',
              ])
                if (quote[key] != null) key: quote[key],
            };
          });
        }
      });
  }

  String get _mt5Chart => _period == 'TICK' ? '1MIN' : _period;

  String _normalizeMt5Period(dynamic raw) {
    final value = textValue(raw).toUpperCase();
    return const {
          'TICK': '1MIN',
          'M1': '1MIN',
          'M5': '5MIN',
          'M15': '15MIN',
          'M30': '30MIN',
          'H1': '1H',
          'H2': '2H',
          'H4': '4H',
          'D1': '1D',
          'W1': '1W',
          'MN1': '1MO',
        }[value] ??
        value;
  }

  MarketBar? _mt5Bar(Map<String, dynamic> quote) {
    final timestamp = _mt5QuoteSeconds(quote['timestamp']);
    if (timestamp == null) return null;
    final bar = MarketBar.fromMap({...quote, 'timestamp': timestamp});
    if (bar == null ||
        bar.high < math.max(bar.open, bar.close) ||
        bar.low > math.min(bar.open, bar.close)) {
      return null;
    }
    return bar;
  }

  void _updateMt5Bar(Map<String, dynamic> quote) {
    final period = _normalizeMt5Period(quote['chart'] ?? quote['period']);
    if (period.isNotEmpty && period != _mt5Chart) return;
    // 老服务端不一定携带周期，切周期后的短暂窗口避开旧视图晚到的数据。
    if (period.isEmpty && (_mt5ViewClock?.elapsedMilliseconds ?? 0) < 1500) {
      return;
    }
    final bar = _mt5Bar(quote);
    if (bar == null) return;
    final last = _bars.lastOrNull;
    if (last != null && bar.time < last.time) return;
    if (last?.time == bar.time) {
      setState(() => _bars = [..._bars.take(_bars.length - 1), bar]);
      return;
    }
    const seconds = {
      '1MIN': 60,
      '5MIN': 300,
      '15MIN': 900,
      '30MIN': 1800,
      '1H': 3600,
      '2H': 7200,
      '4H': 14400,
      '1D': 86400,
      '1W': 604800,
    };
    if (last == null
        ? period.isNotEmpty
        : (bar.time - last.time == seconds[_mt5Chart] ||
              (_mt5Chart == '1MO' && period.isNotEmpty))) {
      setState(() => _bars = [..._bars, bar]);
      return;
    }
    unawaited(_refreshMt5KlineGap());
  }

  Future<void> _refreshMt5KlineGap() async {
    if (_mt5ReadingGap || (_mt5GapClock?.elapsedMilliseconds ?? 3000) < 3000) {
      return;
    }
    _mt5ReadingGap = true;
    final clock = _mt5GapClock = Stopwatch()..start();
    final state = AppScope.of(context), generation = _generation;
    final originalTail = _bars.lastOrNull;
    try {
      final raw = await state.api.get(
        '/violet/marketdata/get_tick_stats',
        query: _mt5KlineQuery(widget.symbol, _mt5Chart),
      );
      if (!mounted ||
          generation != _generation ||
          !_chartRouteActive ||
          !identical(_mt5GapClock, clock)) {
        return;
      }
      final merged = {
        for (final bar in _bars) bar.time: bar,
        for (final bar in _mt5Baseline(raw)) bar.time: bar,
      };
      final currentTail = _bars.lastOrNull;
      if (currentTail != null && !identical(currentTail, originalTail)) {
        merged[currentTail.time] = currentTail;
      }
      setState(
        () =>
            _bars = merged.values.toList()
              ..sort((a, b) => a.time.compareTo(b.time)),
      );
    } catch (_) {
      // 保留现有图表，下一次有效推送可以重新请求基线。
    } finally {
      if (identical(_mt5GapClock, clock)) _mt5ReadingGap = false;
    }
  }

  List<MarketBar> _mt5Baseline(dynamic raw) => asMaps(
    asMap(raw)['tick_stats'],
  ).map(_mt5Bar).whereType<MarketBar>().toList();

  Map<String, dynamic> _mt5KlineQuery(
    String symbol,
    String chart, {
    int? end,
  }) => {
    'symbol': symbol,
    'platform': 'MT5',
    'chart': chart,
    'count': _klinePageSize,
    'end_time': end ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
  };

  Future<void> _loadOlderBars() async {
    if (_loading ||
        _historyFinished ||
        _historyRequest != null ||
        _bars.isEmpty ||
        !_chartRouteActive) {
      return;
    }
    final state = AppScope.of(context);
    final generation = _generation, symbol = widget.symbol;
    final gts = state.platform == 'GTS2', period = _wirePeriod;
    final before = _bars.first.time;
    final request = _historyRequest = Object();
    bool isCurrent() =>
        mounted &&
        generation == _generation &&
        identical(request, _historyRequest) &&
        _chartRouteActive;
    try {
      final result = await state.api.get(
        gts ? '$_quoteBase/klines' : '/violet/marketdata/get_tick_stats',
        query: gts
            ? {
                'symbol': symbol,
                'period': period,
                'limit': _klinePageSize,
                'end': before - 1,
              }
            : _mt5KlineQuery(symbol, _mt5Chart, end: before),
      );
      if (!isCurrent()) return;
      final page = gts
          ? parseGts2KlineBaseline(
              asMap(result),
              symbol: symbol,
              period: period,
            )
          : _mt5Baseline(result);
      final byTime = {
        for (final bar in page)
          if (bar.time < before) bar.time: bar,
        for (final bar in _bars) bar.time: bar,
      };
      setState(() {
        _historyFinished =
            byTime.length == _bars.length ||
            _lastKlinePage(result, page, gts: gts);
        _bars = byTime.values.toList()
          ..sort((a, b) => a.time.compareTo(b.time));
      });
    } catch (_) {
      if (mounted && isCurrent()) {
        showMessage(context, state.t('request_error'));
      }
    } finally {
      if (identical(request, _historyRequest)) _historyRequest = null;
    }
  }

  bool _lastKlinePage(dynamic raw, List<MarketBar> bars, {required bool gts}) {
    if (gts) return bars.length < _klinePageSize;
    final values = asMap(raw)['tick_stats'];
    return values is! List || values.length < _klinePageSize;
  }

  Future<void> _attachLive() async {
    if (!mounted ||
        !widget.liveEnabled ||
        !_chartRouteActive ||
        AppScope.of(context).platform != 'GTS2') {
      return;
    }
    _live ??=
        (widget.liveSessionFactory?.call(AppScope.of(context)) ??
              Gts2TradeSession(AppScope.of(context)))
          ..addListener(_liveChanged);
    final listener = widget.onQuoteSession;
    if (listener != null) {
      final live = _live!, owner = _identity, symbol = widget.symbol;
      // 子图拥有会话；父订单只在当前页面借用它的显示报价。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            owner == _identity &&
            symbol == widget.symbol &&
            identical(live, _live) &&
            _chartRouteActive) {
          listener(live);
        }
      });
    }
    final generation = _generation;
    try {
      await _live!.watchKline(symbol: widget.symbol, period: _wirePeriod);
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _liveError = '$error');
      }
    }
  }

  void _liveChanged() {
    if (!mounted || !_chartRouteActive) {
      return;
    }
    final live = _live!;
    if (live.klineReady && live.connectionRevision != _liveRevision) {
      final reconnecting = _liveRevision >= 0;
      _liveRevision = live.connectionRevision;
      final revision = _liveRevision;
      // 初次 ACK 和每次重连后重新建立 HTTP 基线，覆盖离线期间已经结束的蜡烛。
      scheduleMicrotask(() {
        if (mounted &&
            _chartRouteActive &&
            _live?.connectionRevision == revision) {
          if (reconnecting) unawaited(_refreshGts2Contract());
          unawaited(
            _load(
              connectLive: false,
              preserveDisplay: true,
              refreshContract: false,
            ),
          );
        }
      });
    }
    setState(() {
      _liveError = live.error;
      _info = _mergeLiveQuote(_info);
      if (live.klineReady && live.klinePeriod == _wirePeriod) {
        _bars = mergeLiveMarketBars(_bars, live.klines);
      }
    });
  }

  Map<String, dynamic> _mergeLiveQuote(Map<String, dynamic> baseline) {
    final quote = _live?.tick;
    if (quote == null ||
        quote['symbol'] != widget.symbol ||
        _live?.ready != true) {
      return baseline;
    }
    final unavailable = quote['priceMode'] == 'unavailable';
    return {
      ...baseline,
      ...quote,
      'price': unavailable ? null : quote['price'] ?? baseline['price'],
      'close': unavailable ? null : quote['price'] ?? baseline['close'],
      'bid': unavailable ? null : quote['bid'],
      'ask': unavailable ? null : quote['ask'],
      'timestamp': quote['time'],
      'pre_close': quote['prevClose'] ?? baseline['pre_close'],
      'change_rate': unavailable
          ? null
          : quote['changeRate'] ?? baseline['change_rate'],
      'change': unavailable ? null : quote['change'] ?? baseline['change'],
    };
  }

  Future<void> _loadMt5Contract(
    AppState state,
    String symbol,
    bool Function() current,
  ) async {
    try {
      final detail = asMap(
        await state.api.get(
          '/violet/marketdata/get_symbol_detail',
          query: {'symbol': symbol, 'platform': 'MT5'},
        ),
      );
      if (current()) {
        setState(() => _contract = detail);
      }
    } on Exception {
      // Market data can still be viewed. The order form verifies its own contract.
    }
  }

  void _resetGts2ContractRead() {
    _gts2ContractRequest = null;
    _gts2SessionTimer?.cancel();
    _gts2SessionTimer = null;
    _gts2SessionDeadline = null;
    _expiredGts2SessionBoundary = null;
    _contract = {..._contract}..remove('session');
  }

  Future<void> _loadGts2Contract(AppState app, String symbol) async {
    final pending = _gts2ContractRequest;
    if (pending != null) {
      await pending;
      return;
    }
    final owner = _marketContextIdentity(app);
    final request = app.api.get(
      '$_quoteBase/symbol/detail',
      query: {'symbol': symbol},
    );
    _gts2ContractRequest = request;
    try {
      final response = asMap(await request);
      if (!mounted ||
          !identical(_gts2ContractRequest, request) ||
          !_chartRouteActive ||
          widget.symbol != symbol ||
          owner != _marketContextIdentity(AppScope.of(context))) {
        return;
      }
      final detail = asMap(response['view']);
      final returnedSymbol = textValue(detail['symbol']);
      if (returnedSymbol.isNotEmpty && returnedSymbol != symbol) return;
      if (widget.quoteOnly) {
        setState(() => _contract = detail);
        return;
      }

      final session = asMap(detail['session']);
      final status = textValue(session['status']).trim().toLowerCase();
      final changeAt = marketNumber(session['changeAt']);
      final serverTime = marketNumber(response['serverTime']);
      final boundary = changeAt != null && changeAt.isFinite && changeAt > 0
          ? changeAt
          : null;
      final observedAt =
          serverTime != null && serverTime.isFinite && serverTime > 0
          ? serverTime
          : null;
      final expired = _expiredGts2SessionBoundary;
      final stale =
          expired != null &&
          (boundary != null && boundary <= expired ||
              observedAt != null && observedAt < expired);
      final knownStatus = status == 'open' || status == 'closed';
      final deadline =
          knownStatus && boundary != null && observedAt != null && !stale
          ? (
              boundary: boundary,
              remainingMs: (boundary - observedAt).ceil(),
              elapsed: Stopwatch()..start(),
            )
          : null;
      // Only the account's detail response can assert a session status.
      final current =
          knownStatus &&
          !stale &&
          (boundary == null || (deadline != null && deadline.remainingMs > 0));
      setState(() {
        _contract = {...detail}..remove('session');
        if (current) _contract['session'] = {...session, 'status': status};
        _gts2SessionDeadline = deadline;
      });
      _scheduleGts2SessionRefresh();
    } finally {
      if (identical(_gts2ContractRequest, request)) _gts2ContractRequest = null;
    }
  }

  void _expireGts2Session(double boundary) {
    _gts2SessionTimer?.cancel();
    _gts2SessionTimer = null;
    setState(() {
      _expiredGts2SessionBoundary = boundary;
      _gts2SessionDeadline = null;
      _contract = {..._contract}..remove('session');
    });
  }

  void _scheduleGts2SessionRefresh() {
    _gts2SessionTimer?.cancel();
    _gts2SessionTimer = null;
    final deadline = _gts2SessionDeadline;
    if (deadline == null || _wasBackgrounded) return;
    final delay = math.max(
      0,
      deadline.remainingMs - deadline.elapsed.elapsedMilliseconds,
    );
    _gts2SessionTimer = Timer(Duration(milliseconds: delay), () {
      if (!mounted ||
          _gts2SessionDeadline != deadline ||
          !_chartRouteActive ||
          _identity != _marketContextIdentity(AppScope.of(context))) {
        return;
      }
      _expireGts2Session(deadline.boundary);
      unawaited(_refreshGts2Contract());
    });
  }

  Future<void> _refreshGts2Contract() async {
    final app = AppScope.of(context);
    if (app.platform != 'GTS2' || _identity != _marketContextIdentity(app)) {
      return;
    }
    try {
      await _loadGts2Contract(app, widget.symbol);
    } catch (_) {
      // Keep the chart visible. Returning to the page or explicitly refreshing
      // can recover a failed detail read without restoring an expired session.
    }
  }

  Future<void> _load({
    bool connectLive = true,
    bool preserveDisplay = false,
    bool refreshContract = true,
  }) async {
    final generation = ++_generation;
    _mt5GapClock = null;
    _mt5ReadingGap = false;
    _historyRequest = null;
    final requestedSymbol = widget.symbol, requestedPeriod = _wirePeriod;
    final s = AppScope.of(context);
    final requestOwner = _marketContextIdentity(s);
    bool current() =>
        mounted &&
        generation == _generation &&
        identical(AppScope.of(context), s) &&
        requestOwner == _marketContextIdentity(s);
    setState(() {
      _error = null;
      if (!preserveDisplay) {
        _loading = true;
        _historyFinished = false;
        _info = {};
        _bars = [];
      }
    });
    try {
      if (widget.symbol.isEmpty) throw StateError('未提供品种');
      if (s.platform.isEmpty) throw StateError('交易平台尚未确认');
      final gts = s.platform == 'GTS2';
      final period = _mt5Chart;
      if (!gts) unawaited(_loadMt5Contract(s, requestedSymbol, current));
      final results = await Future.wait<dynamic>([
        s.api.get(
          gts
              ? '$_quoteBase/snapshot'
              : '/violet/marketdata/get_symbol_kline_data',
          query: gts
              ? {
                  'symbols': widget.symbol,
                  'accountMode': s.loggedIn ? 'current' : 'reference',
                  'include': 'klines',
                  'periods': 'D1',
                  'barsLimit': 1,
                }
              : {'symbol': widget.symbol, 'platform': 'MT5'},
        ),
        s.api.get(
          gts ? '$_quoteBase/klines' : '/violet/marketdata/get_tick_stats',
          query: gts
              ? {
                  'symbol': requestedSymbol,
                  'period': requestedPeriod,
                  'limit': _klinePageSize,
                }
              : _mt5KlineQuery(widget.symbol, period),
        ),
        if (gts && (refreshContract || _contract.isEmpty))
          _loadGts2Contract(s, requestedSymbol),
      ]);
      final timezone =
          (await SharedPreferences.getInstance()).getInt('s86.timezone') ?? 8;
      if (!current()) return;
      final raw = asMap(results[0]);
      final quote = gts
          ? (asMaps(raw['items']).isEmpty
                ? <String, dynamic>{}
                : _gtsQuote(asMaps(raw['items']).first))
          : asMap(raw['symbol_info']);
      final bars =
          gts
                ? parseGts2KlineBaseline(
                    asMap(results[1]),
                    symbol: requestedSymbol,
                    period: requestedPeriod,
                  )
                : _mt5Baseline(results[1])
            ..sort((a, b) => a.time.compareTo(b.time));
      if (!widget.quoteOnly && quote.isNotEmpty) {
        s.rememberMarketDetailSymbol(requestedSymbol);
        if (textValue(quote['symbol']) == requestedSymbol) {
          s.selectMarketSymbol(quote);
        }
      }
      setState(() {
        _baselineError = null;
        _timezone = timezone;
        _info = _mergeLiveQuote(quote);
        if (preserveDisplay) {
          final combined = {
            for (final bar in _bars) bar.time: bar,
            for (final bar in bars) bar.time: bar,
          };
          bars
            ..clear()
            ..addAll(combined.values)
            ..sort((a, b) => a.time.compareTo(b.time));
        } else {
          _historyFinished = _lastKlinePage(results[1], bars, gts: gts);
        }
        _bars =
            gts &&
                _live?.klineReady == true &&
                _live?.klinePeriod == _wirePeriod
            ? mergeLiveMarketBars(bars, _live!.klines)
            : bars;
        _loading = false;
      });
      if (gts && connectLive) await _attachLive();
      if (!gts && connectLive) _attachMt5(s);
    } catch (e) {
      if (current()) {
        setState(() {
          if (preserveDisplay) {
            _baselineError = '$e';
          } else {
            _error = '$e';
          }
          _loading = false;
        });
      }
    }
  }

  bool get _tradeClosed {
    if (AppScope.of(context).platform != 'GTS2') {
      final sessions = asMaps(_contract['sessions_trades_since_sunday']);
      if (sessions.isEmpty) return false;
      final now = DateTime.now().toUtc();
      final weekly =
          (now.weekday % 7) * 86400 +
          now.hour * 3600 +
          now.minute * 60 +
          now.second;
      return !sessions.any((session) {
        var start = marketNumber(session['time_start']),
            end = marketNumber(session['time_end']);
        if (start == null || end == null || !start.isFinite || !end.isFinite) {
          return false;
        }
        if (start % 100 == 99) start += 1;
        if (end % 100 == 99) end += 1;
        return weekly >= start && weekly <= end;
      });
    }
    final deadline = _gts2SessionDeadline;
    final current =
        deadline == null ||
        deadline.elapsed.elapsedMilliseconds < deadline.remainingMs;
    return _contract['tradeStatus'] != 'tradable' ||
        (current && asMap(_contract['session'])['status'] == 'closed');
  }

  Future<void> _chooseDetailSymbol() async {
    final symbol = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheet) => SizedBox(
        height: MediaQuery.sizeOf(sheet).height * .85,
        child: MarketPage(
          modern: widget.modern,
          onSelectSymbol: (symbol) => Navigator.pop(sheet, symbol),
        ),
      ),
    );
    if (!mounted || symbol == null || symbol == widget.symbol) return;
    final original = asMap(ModalRoute.of(context)?.settings.arguments);
    await Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        settings: RouteSettings(
          name: widget.modern ? '/market2/detail' : '/market/detail',
          arguments: {
            'symbol': symbol,
            if (original['source'] is String) 'source': original['source'],
            if (_sourceTradeRoute != null)
              'sourceTradeRouteName': _sourceTradeRoute,
          },
        ),
        builder: (_) => MarketDetailPage(
          symbol: symbol,
          modern: widget.modern,
          liveSessionFactory: widget.liveSessionFactory,
        ),
      ),
    );
  }

  String? get _sourceTradeRoute {
    final settings = ModalRoute.of(context)?.settings;
    final args = asMap(settings?.arguments);
    final raw = textValue(
      args['sourceTradeRouteName'] ??
          Uri.tryParse(
            settings?.name ?? '',
          )?.queryParameters['sourceTradeRouteName'],
    );
    final route = raw.startsWith('/') ? raw : '/$raw';
    return const {
          '/trade',
          '/trade1',
          '/trade2',
          '/trade3',
          '/positionmanager',
          '/positionmanager2',
          '/market/detail',
          '/market2/detail',
        }.contains(route)
        ? route
        : null;
  }

  void _loginFromDetail() {
    final navigator = Navigator.of(context);
    final detail = ModalRoute.of(context);
    navigator.pushNamed(
      '/mine/login',
      arguments: {
        'onAuthenticated': () {
          if (navigator.mounted && detail?.isActive == true) navigator.pop();
        },
      },
    );
  }

  void _openTrade(int direction) {
    final app = AppScope.of(context);
    if (_tradeClosed) {
      showMessage(context, app.t('market_closed'));
      return;
    }
    if (app.platform == 'GTS2' && !app.loggedIn) {
      _loginFromDetail();
      return;
    }
    openLink(
      context,
      widget.modern ? '/transaction2' : '/transaction',
      params: {
        'symbol': widget.symbol,
        'direction': direction == 0 ? 'buy' : 'sell',
        'sourceTradeRouteName':
            _sourceTradeRoute ??
            (widget.modern ? '/market2/detail' : '/market/detail'),
      },
    );
  }

  Widget _detailFooter() {
    final app = AppScope.of(context);
    final terminal =
        app.user['mt5_terminal_customer'] == true ||
        '${app.account['trading_channel']}' == '2';
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PositionsPage(
            key: ValueKey('detail-positions-${widget.symbol}'),
            compactBar: true,
            embedded: true,
            symbol: widget.symbol,
            modern: widget.modern,
            sessionFactory: widget.liveSessionFactory,
          ),
          if (!terminal)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Row(
                    children: [
                      for (final direction in [1, 0])
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: direction == 1 ? 5 : 0,
                              left: direction == 0 ? 5 : 0,
                            ),
                            child: Opacity(
                              opacity: _tradeClosed ? .4 : 1,
                              child: FilledButton(
                                key: ValueKey('market-detail-trade-$direction'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: marketTone(
                                    context,
                                    direction == 0 ? 1 : -1,
                                  ),
                                  minimumSize: const Size(0, 48),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                onPressed: _loading
                                    ? null
                                    : () => _openTrade(direction),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      app.t(
                                        direction == 0
                                            ? 'long_position'
                                            : 'short_position',
                                      ),
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    Text(
                                      marketValue(
                                        _info[direction == 0 ? 'ask' : 'bid'],
                                      ),
                                      style: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  IgnorePointer(
                    child: Container(
                      key: const ValueKey('market-detail-spread'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        border: Border.all(
                          color: Theme.of(context).dividerColor,
                          width: .5,
                        ),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        marketValue(_info['spread'] ?? _info['price_spread']),
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context), theme = Theme.of(context);
    final price = _info['price'] ?? _info['close'];
    final rate = textValue(_info['change_rate']).replaceAll('%', '');
    final numericPrice = marketNumber(price),
        previous = marketNumber(_info['pre_close']);
    Color benchmark(dynamic raw) {
      final value = marketNumber(raw);
      return value == null ||
              previous == null ||
              !value.isFinite ||
              !previous.isFinite ||
              value == previous
          ? theme.colorScheme.onSurface
          : marketTone(context, value - previous);
    }

    final tone = benchmark(price);
    final delta = s.platform == 'GTS2'
        ? marketNumber(_info['change'])
        : numericPrice == null || previous == null
        ? null
        : numericPrice - previous;
    final digits = int.tryParse(textValue(_info['digits'])) ?? 3;
    final amount = formatChartQuoteChange(
      // 经典仓位QuoteChart未传source，沿用其摘要组件的MT5默认格式。
      gts2: s.platform == 'GTS2' && !(widget.quoteOnly && !widget.modern),
      change: _info['change'],
      price: price,
      previous: _info['pre_close'],
      digits: digits,
    );
    final change = marketNumber(rate);
    final changeText =
        '$amount（${change == null || !change.isFinite ? '--' : '${change > 0 ? '+' : ''}$rate%'}）';
    final code = textValue(_info['name'] ?? _contract['name'], widget.symbol);
    final auxiliary = textValue(
      s.locale.startsWith('zh')
          ? _info['alias'] ?? _contract['alias']
          : _info['display_name'] ?? _contract['displayName'],
    );
    final hasAlias =
        auxiliary.isNotEmpty && auxiliary != widget.symbol && auxiliary != code;
    final noGtsAlias =
        s.platform == 'GTS2' &&
        textValue(_info['alias'] ?? _contract['alias']).isEmpty;
    final name = widget.modern && hasAlias && !noGtsAlias
        ? auxiliary
        : noGtsAlias
        ? widget.symbol
        : code;
    final chartDelta =
        widget.quoteOnly && numericPrice != null && previous != null
        ? numericPrice - previous
        : delta ?? 0;
    final stackQuoteStats =
        !widget.quoteOnly && MediaQuery.textScalerOf(context).scale(12) > 15;
    final klineUnavailable =
        !widget.quoteOnly &&
        _live?.klinePeriodUnavailable == true &&
        _live?.klinePeriod == _wirePeriod;
    final quoteBody = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
          child: Flex(
            direction: stackQuoteStats ? Axis.vertical : Axis.horizontal,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: stackQuoteStats ? 8 : 0,
            children: [
              Flexible(
                flex: stackQuoteStats ? 0 : 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        marketValue(price),
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          color: tone,
                        ),
                      ),
                    ),
                    Text(
                      changeText,
                      style: TextStyle(color: tone, fontSize: 14),
                    ),
                    Text(
                      _timeLabel(
                        _info['update_time'] ?? _info['timestamp'],
                        offsetHours: _timezone,
                        modern: widget.modern,
                      ),
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.disabledColor,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: stackQuoteStats ? double.infinity : 165,
                child: Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    for (final entry in {
                      'open': 'market_open_full',
                      'high': 'market_high_full',
                      'pre_close': 'market_prev_full',
                      'low': 'market_low_full',
                    }.entries)
                      SizedBox(
                        width: stackQuoteStats ? 104 : 72,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.t(entry.value),
                              style: TextStyle(
                                fontSize: 11,
                                color: theme.disabledColor,
                              ),
                            ),
                            Text(
                              marketValue(
                                _info[entry.key] ??
                                    (entry.key == 'pre_close'
                                        ? _info['prev_close']
                                        : null),
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                color: entry.key == 'pre_close'
                                    ? theme.colorScheme.onSurface
                                    : benchmark(_info[entry.key]),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        NativeMarketChart(
          bars: _bars,
          symbol: widget.symbol,
          period: _period,
          loading: _loading,
          quote: _info,
          priceChange: chartDelta.isFinite ? chartDelta.toDouble() : 0,
          symbolName: code,
          plotStatus: klineUnavailable
              ? s.t('gts2_kline_period_unavailable')
              : null,
          onPopupActive: (value) => _chartPopupActive = value,
          onHistoryBoundary: _historyFinished || klineUnavailable
              ? null
              : _loadOlderBars,
          onTickHistory: widget.quoteOnly
              ? null
              : () => openMarketTickHistory(
                  context,
                  widget.symbol,
                  symbolInfo: {..._contract, ..._info},
                ),
          onPeriod: (value) {
            setState(() => _period = value);
            _load(refreshContract: false);
          },
          digits:
              int.tryParse(textValue(_info['digits'] ?? _contract['digits'])) ??
              3,
        ),
        if (_liveError != null || _baselineError != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              s.locale.startsWith('zh')
                  ? '实时数据暂不可用，请下拉刷新。'
                  : 'Live data is unavailable. Pull down to refresh.',
              style: TextStyle(fontSize: 12, color: theme.disabledColor),
            ),
          ),
      ],
    );
    if (widget.quoteOnly) {
      return Padding(
        padding: EdgeInsets.only(bottom: widget.modern ? 0 : 8),
        child: ColoredBox(
          color: configuredColor(context, 'var(--color-bg-card-2)'),
          child: IndexedStack(
            index: _loading
                ? 0
                : _error != null
                ? 1
                : 2,
            children: [
              SizedBox(
                height: 160,
                child: TickerMode(
                  enabled: _loading,
                  child: const LoadingView(),
                ),
              ),
              SizedBox(
                height: 160,
                child: _error == null
                    ? const SizedBox.shrink()
                    : ErrorView(message: _error!, onRetry: _load),
              ),
              quoteBody,
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: widget.modern ? 54 : 76,
        titleSpacing: 0,
        title: InkWell(
          key: const ValueKey('market-detail-symbol-switch'),
          onTap: _chooseDetailSymbol,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 18),
                ),
              ),
              const Icon(Icons.keyboard_arrow_down, size: 16),
            ],
          ),
        ),
        actions: [
          if (widget.modern)
            IconButton(
              key: const ValueKey('market-detail-theme'),
              tooltip: s.t(
                theme.brightness == Brightness.dark
                    ? 'app_theme_light'
                    : 'app_theme_dark',
              ),
              onPressed: () => s.setTheme(
                theme.brightness == Brightness.dark
                    ? ThemeMode.light
                    : ThemeMode.dark,
              ),
              icon: const S86Image(
                'assets/images/market2/detail_theme.svg',
                width: 20,
                height: 20,
              ),
            ),
          IconButton(
            tooltip: s.t('contract_attributes'),
            icon: widget.modern
                ? S86Image(
                    'assets/images/market2/detail_attributes.svg',
                    width: 22,
                    height: 22,
                    color: theme.brightness == Brightness.dark
                        ? const Color(0xffc7c7c7)
                        : null,
                  )
                : const Icon(Icons.article_outlined, size: 22),
            key: const ValueKey('market-detail-contract'),
            onPressed: s.loggedIn && _contract.isEmpty
                ? null
                : () {
                    if (!s.loggedIn) {
                      _loginFromDetail();
                      return;
                    }
                    showMarketContractSheet(
                      context,
                      symbol: widget.symbol,
                      detail: _contract,
                      modern: widget.modern,
                    );
                  },
          ),
          IconButton(
            tooltip: s.t('optional'),
            onPressed: _loading
                ? null
                : () async {
                    final symbol = widget.symbol;
                    final owner = _marketContextIdentity(s);
                    bool current() =>
                        mounted &&
                        identical(AppScope.of(context), s) &&
                        owner == _marketContextIdentity(s) &&
                        symbol == widget.symbol;
                    final item = {
                      'symbol': symbol,
                      'is_watch_list': _info['is_watch_list'] ?? false,
                    };
                    try {
                      await toggleMarketFavorite(context, item);
                      if (current()) {
                        setState(
                          () => _info['is_watch_list'] = item['is_watch_list'],
                        );
                      }
                    } catch (e) {
                      if (context.mounted && current()) {
                        showMessage(context, '$e');
                      }
                    }
                  },
            icon: widget.modern
                ? S86Image(
                    _info['is_watch_list'] == true
                        ? 'assets/images/market2/detail_favorite_active.svg'
                        : 'assets/images/market2/detail_favorite_inactive.svg',
                    width: 22,
                    height: 22,
                  )
                : Icon(
                    _info['is_watch_list'] == true
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                  ),
          ),
        ],
      ),
      bottomNavigationBar: _detailFooter(),
      body: IndexedStack(
        index: _loading
            ? 0
            : _error != null
            ? 1
            : 2,
        children: [
          TickerMode(enabled: _loading, child: const LoadingView()),
          _error != null
              ? ErrorView(message: _error!, onRetry: _load)
              : const SizedBox.shrink(),
          RefreshIndicator(
            onRefresh: _load,
            child: ListView(children: [quoteBody]),
          ),
        ],
      ),
    );
  }
}

String _timeLabel(dynamic raw, {int offsetHours = 8, bool modern = true}) {
  final n = marketNumber(raw);
  if (n == null || n <= 0) return '--';
  final d = DateTime.fromMillisecondsSinceEpoch(
    (n < 1000000000000 ? n * 1000 : n).toInt(),
    isUtc: true,
  ).add(Duration(hours: offsetHours));
  String p(int v) => v.toString().padLeft(2, '0');
  return '${p(d.month)}${modern ? '/' : '-'}${p(d.day)} ${p(d.hour)}:${p(d.minute)}:${p(d.second)}';
}

/// HTTP 提供历史基线；当前已确认订阅的实时条目覆盖同一时间点。
List<MarketBar> mergeLiveMarketBars(
  List<MarketBar> baseline,
  List<Map<String, dynamic>> updates,
) {
  final byTime = {for (final bar in baseline) bar.time: bar};
  for (final item in updates) {
    final bar = MarketBar.fromMap(item, gts: true);
    if (bar == null) continue;
    final current = byTime[bar.time];
    if (current?.version != null &&
        current!.version! > BigInt.zero &&
        (bar.version == null || bar.version! < current.version!)) {
      continue;
    }
    byTime[bar.time] = bar;
  }
  return byTime.values.toList()..sort((a, b) => a.time.compareTo(b.time));
}

List<MarketBar> parseGts2KlineBaseline(
  Map<String, dynamic> response, {
  required String symbol,
  required String period,
}) {
  if (response['symbol'] != symbol || response['period'] != period) {
    throw StateError('K线响应的品种或周期不匹配，请重试');
  }
  return asMaps(response['klines'])
      .map((bar) => MarketBar.fromMap(bar, gts: true))
      .whereType<MarketBar>()
      .toList()
    ..sort((a, b) => a.time.compareTo(b.time));
}
