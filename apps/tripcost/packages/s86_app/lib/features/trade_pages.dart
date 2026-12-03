import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../core/api_client.dart';
import '../core/api_connection_error_stub.dart'
    if (dart.library.io) '../core/api_connection_error_io.dart';
import '../core/gts2_trade_session.dart';
import '../core/gts2_write_confirmation.dart';
import '../core/mt5_market_session.dart';
import '../core/pending_trade_store.dart';
import '../core/terminal_entry_rules.dart';
import '../widgets/mt5_terminal_access_card.dart';
import '../widgets/s86_widgets.dart';
import 'market_pages.dart';
import 'manual_follow.dart';
import 'funding_kyc.dart';
import 'configured_page.dart' show showConfiguredMarginRiskSheet;
import 'trade_edit_sheet.dart';
import 'trade_expiry_picker.dart';
import 'order_detail_sheet.dart';
import 'share_poster.dart' show showTradeSharePoster, tradePosterDirection;

part 'position_v3_account.dart';
part 'position_v3_card.dart';
part 'position_v3_summary.dart';
part 'position_v3_page.dart';

// 仅用于页面存活期间的异步归属；对象标识不进入交易持久记录的键。
String _tradeContextIdentity(AppState state) =>
    '${identityHashCode(state)}:${state.api.apiBaseUrl}:${state.api.userId}:${state.platform}:${state.api.sessionGeneration}:${state.account['id']}:${state.account['type']}';

bool _isNewTradeQuote(Map<String, dynamic> incoming, Map<String, dynamic> old) {
  final current = marketNumber(
    incoming['timestamp'] ?? incoming['update_time'],
  );
  final previous = marketNumber(old['timestamp'] ?? old['update_time']);
  double seconds(double value) => value >= 1e12 ? value / 1000 : value;
  return current == null ||
      previous == null ||
      seconds(current) >= seconds(previous);
}

Map<String, dynamic> _tradeQuoteFields(Map<String, dynamic> quote) => {
  for (final key in [
    'bid',
    'ask',
    'spread',
    'timestamp',
    'update_time',
    'price',
    'digits',
    'currency_base',
    'currency_profit',
    'currency_margin',
    'contract_size',
  ])
    if (quote[key] != null) key: quote[key],
};

/// An MT5 price is usable only while its own live observation is fresh.
class _Mt5PositionQuotes {
  _Mt5PositionQuotes(this.onExpire);

  static const lifetime = Duration(seconds: 25);
  final VoidCallback onExpire;
  final _clock = Stopwatch()..start();
  final _quotes = <String, ({int received, Map<String, dynamic> fields})>{};
  Timer? _expiry;

  Map<String, dynamic>? freshFor(String symbol) {
    final entry = _quotes[symbol];
    return entry != null &&
            _clock.elapsedMilliseconds - entry.received <
                lifetime.inMilliseconds
        ? entry.fields
        : null;
  }

  Map<String, Map<String, dynamic>> get fresh => {
    for (final entry in _quotes.entries)
      if (_clock.elapsedMilliseconds - entry.value.received <
          lifetime.inMilliseconds)
        entry.key: entry.value.fields,
  };

  bool apply(List<Map<String, dynamic>> rows) {
    var changed = false;
    final now = _clock.elapsedMilliseconds;
    for (final row in rows) {
      final symbol = textValue(row['symbol']);
      final previous = _quotes[symbol]?.fields;
      if (symbol.isEmpty ||
          (previous != null && !_isNewTradeQuote(row, previous)) ||
          _R.parse(row['bid'])?.positive != true ||
          _R.parse(row['ask'])?.positive != true) {
        continue;
      }
      _quotes[symbol] = (
        received: now,
        fields: {...?previous, ..._tradeQuoteFields(row)},
      );
      changed = true;
    }
    if (changed) _scheduleExpiry();
    return changed;
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    if (_quotes.isEmpty) return;
    final deadline = _quotes.values
        .map((entry) => entry.received + lifetime.inMilliseconds)
        .reduce(math.min);
    _expiry = Timer(
      Duration(
        milliseconds: math.max(0, deadline - _clock.elapsedMilliseconds),
      ),
      () {
        final now = _clock.elapsedMilliseconds;
        _quotes.removeWhere(
          (_, entry) => now - entry.received >= lifetime.inMilliseconds,
        );
        onExpire();
        _scheduleExpiry();
      },
    );
  }

  void clear() {
    _expiry?.cancel();
    _quotes.clear();
  }
}

/// Return a complete account-scoped list or leave the server summary in use.
Future<List<Map<String, dynamic>>?> _readPositionPages(
  AppState app,
  bool Function() current,
) async {
  final id = app.account['id'], type = app.account['type'];
  if (id == null || type == null) return null;
  final positions = <Map<String, dynamic>>[], identities = <String>{};
  const limit = 100;
  for (var offset = 0; offset < 10000;) {
    if (!current()) return null;
    final data = asMap(
      await app.api.get(
        '/violet/api/transaction/orders/position/list',
        query: {
          'account_id': id,
          'account_type': type,
          'offset': offset,
          'limit': limit,
        },
      ),
    );
    if (!current() || data['orders'] is! List) return null;
    final rows = asMaps(data['orders']);
    if (rows.length != (data['orders'] as List).length ||
        rows.any((row) {
          final key = textValue(row['position_id']);
          return key.isEmpty || !identities.add(key);
        })) {
      return null;
    }
    positions.addAll(rows);
    offset += rows.length;
    final count = int.tryParse(textValue(data['count']));
    if (count != null && offset == count) return positions;
    if (rows.length < limit) return count == null ? positions : null;
  }
  return null;
}

/// Mirrors the H5 account brief: equity includes swap, and free margin is
/// equity less used margin. Any missing position fact leaves the API snapshot.
Map<String, dynamic> mt5LiveAccountMetrics(
  Map<String, dynamic> account,
  List<Map<String, dynamic>> positions,
  Map<String, Map<String, dynamic>> quotes,
) {
  final balance = _R.parse(account['balance']);
  if (balance == null || positions.isEmpty) return account;
  var total = _R.zero;
  final ids = <String>{};
  final fx = quotes.values.toList();
  for (final order in positions) {
    final id = textValue(order['position_id']);
    final quote = quotes[textValue(order['symbol'])];
    final direction = tradePosterDirection(order['direction']);
    if (id.isEmpty ||
        !ids.add(id) ||
        quote == null ||
        direction == null ||
        order['quote_frozen'] == true) {
      return account;
    }
    final profit = _livePositionPnl(
      order,
      quote,
      direction,
      open: orderDetailPrice(order, 'open_price', fallbackSide: 'left'),
      close: quote[direction == 0 ? 'bid' : 'ask'],
      fx: fx,
      allowSnapshotFx: false,
    );
    final swapRaw =
        order['swap'] ??
        order['overnight_interest'] ??
        order['overnightInterest'];
    final swap = swapRaw == null || swapRaw == '' ? _R.zero : _R.parse(swapRaw);
    if (profit == null || swap == null) return account;
    total = total.plus(profit).plus(swap);
  }
  final equity = balance.plus(total), used = _R.parse(account['margin_used']);
  return {
    ...account,
    'equity': equity.fixed(2),
    'float_profit': total.fixed(2),
    if (used != null) 'margin_free': equity.minus(used).fixed(2),
    'margin_level': used?.positive == true
        ? equity.div(used!).times(_R(BigInt.from(100))).fixed(2)
        : null,
  };
}

_R? _livePositionPnl(
  Map<String, dynamic> order,
  Map<String, dynamic> quote,
  int direction, {
  required Object? open,
  required Object? close,
  required List<Map<String, dynamic>> fx,
  _R? gts2Conversion,
  bool gts2 = false,
  bool allowSnapshotFx = true,
}) {
  final opening = _R.parse(open), closing = _R.parse(close);
  final lots = _R.parse(order['lots'])?.abs();
  final contract = _R.parse(
    order['contract_size'] ?? order['contractSize'] ?? quote['contract_size'],
  );
  if (opening?.positive != true ||
      closing?.positive != true ||
      lots?.positive != true ||
      contract?.positive != true) {
    return null;
  }
  final currency = _positionProfitCurrency({...quote, ...order});
  final conversion = gts2
      ? gts2Conversion
      : _mt5FxRate(fx, currency, 'USD', direction) ??
            (allowSnapshotFx ? _R.parse(order['profitForUSD']) : null);
  if (conversion?.positive != true) return null;
  final difference = direction == 0
      ? closing!.minus(opening!)
      : opening!.minus(closing!);
  return difference.times(lots!).times(contract!).times(conversion!);
}

/// Supplies live MT5 display metrics to the current trading-account view.
class Mt5AccountMetricsScope extends StatefulWidget {
  const Mt5AccountMetricsScope({
    super.key,
    this.enabled = true,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  static Map<String, dynamic>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Mt5MetricsView>()?.metrics;

  @override
  State<Mt5AccountMetricsScope> createState() => _Mt5AccountMetricsScopeState();
}

class _Mt5MetricsView extends InheritedWidget {
  const _Mt5MetricsView(this.metrics, {required super.child});
  final Map<String, dynamic>? metrics;

  @override
  bool updateShouldNotify(_Mt5MetricsView oldWidget) =>
      metrics != oldWidget.metrics;
}

class _Mt5AccountMetricsScopeState extends State<Mt5AccountMetricsScope> {
  late final _quotes = _Mt5PositionQuotes(_update);
  Mt5MarketSession? _session;
  StreamSubscription<Map<String, dynamic>>? _private;
  List<Map<String, dynamic>> _positions = [];
  String? _owner;
  int _readVersion = 0;
  Timer? _debounce;

  void _update() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncScope();
  }

  @override
  void didUpdateWidget(Mt5AccountMetricsScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) _syncScope();
  }

  void _syncScope() {
    final app = AppScope.of(context);
    final current =
        widget.enabled &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        app.platform == 'MT5' &&
        app.loggedIn &&
        app.account.isNotEmpty &&
        !app.api.accountCalibrationPending &&
        !isTerminalCustomer(app.user, app.account);
    final owner = current ? _tradeContextIdentity(app) : null;
    if (owner == _owner) return;
    _detach();
    _owner = owner;
    if (owner == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _owner != owner || _tradeContextIdentity(app) != owner) {
        return;
      }
      _session = app.mt5Market;
      _private = app.mt5Market.privateFrames.listen((frame) {
        if (!mounted ||
            _owner != owner ||
            !app.matchesMt5PrivateFrame(frame) ||
            frame['type'] == 'ACCOUNT_CHANGE') {
          return;
        }
        if (frame['type'] == 'RESYNC_REQUIRED') _quotes.clear();
        _positions = [];
        _update();
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 300), () {
          unawaited(_read(app, owner));
        });
      });
      app.mt5Market.watchTransaction(this, '', (rows) {
        if (mounted && _owner == owner && _quotes.apply(rows)) _update();
      });
      unawaited(_read(app, owner));
    });
  }

  Future<void> _read(AppState app, String owner) async {
    final revision = ++_readVersion;
    bool current() =>
        mounted &&
        _owner == owner &&
        revision == _readVersion &&
        _tradeContextIdentity(app) == owner;
    try {
      final positions = await _readPositionPages(app, current);
      if (current()) setState(() => _positions = positions ?? []);
    } catch (_) {
      if (current()) setState(() => _positions = []);
    }
  }

  void _detach() {
    _readVersion++;
    _debounce?.cancel();
    _session?.unwatch(this);
    _session = null;
    final listener = _private;
    _private = null;
    if (listener != null) unawaited(listener.cancel());
    _quotes.clear();
    _positions = [];
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final metrics = _owner == null
        ? null
        : mt5LiveAccountMetrics(app.account, _positions, _quotes.fresh);
    return _Mt5MetricsView(metrics, child: widget.child);
  }
}

bool _matchesGts2Pending(
  Map<String, dynamic> row,
  Map<String, dynamic> expected,
) {
  bool equals(Object? a, Object? b) {
    final left = _R.parse(a), right = _R.parse(b);
    return left != null && right != null && left.compareTo(right) == 0;
  }

  return row['symbol'] == expected['symbol'] &&
      equals(row['direction'], expected['direction']) &&
      equals(row['initial_lots'] ?? row['lots'], expected['lots']) &&
      equals(row['pending_price'] ?? row['open_price'], expected['price']) &&
      equals(row['expire_time'], expected['expire_time']) &&
      ['take_profit', 'stop_loss'].every(
        (field) => equals(row[field] == '' ? '0' : row[field], expected[field]),
      );
}

Future<Gts2WriteOutcome?> _readGts2Deal(
  AppState state,
  Map<String, dynamic> response, {
  required bool direct,
}) async {
  final id = textValue(response['order_id']);
  if (!RegExp(r'^[1-9]\d*$').hasMatch(id)) return null;
  final rawTime = marketNumber(response['current_time']) ?? 0;
  final deal = asMap(
    await state.api.get(
      '/violet/api/transaction/orders/deal',
      query: {
        'order_id': id,
        'from_time': (rawTime >= 1e12 ? rawTime / 1000 : rawTime).floor(),
        if (direct) 'direct': 1,
      },
    ),
  );
  final info = asMap(deal['order_info']);
  if (info['order_id'] != null && textValue(info['order_id']) != id) {
    return null;
  }
  if (isConfirmedGts2Deal(deal, expectedOrderId: id)) {
    return Gts2WriteOutcome(true, info);
  }
  final status = textValue(info['order_status']).trim().toLowerCase();
  return const {
        'rejected',
        'stp_rejected',
        'stp_failed',
        'cancelled',
        'canceled',
        'deleted',
        'expired',
      }.contains(status)
      ? Gts2WriteOutcome(false, info, status: status)
      : null;
}

Future<Gts2WriteOutcome?> _readGts2Pending(
  AppState state,
  String id,
  Map<String, dynamic> expected,
  bool Function() current,
) async {
  for (final history in [false, true]) {
    var offset = 0;
    final pages = <String>{};
    while (current() && offset < 10000) {
      final params = <String, dynamic>{
        'account_id': state.account['id'],
        'account_type': state.account['type'],
        'offset': offset,
        'limit': 100,
      };
      final data = asMap(
        await (history
            ? state.api.post(
                '/violet/api/transaction/orders/pending/history/list',
                params,
              )
            : state.api.get(
                '/violet/api/transaction/orders/pending/list',
                query: params,
              )),
      );
      if (!current()) return null;
      final rows = asMaps(data['orders'] ?? data['pendings'] ?? data['list']);
      final row = rows
          .where(
            (row) => textValue(row['order_id'] ?? row['order_number']) == id,
          )
          .firstOrNull;
      if (row != null) {
        final status = textValue(row['status']);
        if (const {'2', '3', '4'}.contains(status)) {
          return Gts2WriteOutcome(false, row);
        }
        if (!history &&
            (status.isEmpty || status == '0') &&
            _matchesGts2Pending(row, expected)) {
          return Gts2WriteOutcome(true, row);
        }
        break;
      }
      offset += rows.length;
      final count = int.tryParse(textValue(data['count']));
      if (rows.length < 100 ||
          count != null && offset >= count ||
          !pages.add(rows.map((row) => row['order_id']).join(','))) {
        break;
      }
    }
  }
  return null;
}

bool _isTradeAccountCurrent(AppState app, Map<String, dynamic> account) =>
    account['is_current'] == true ||
    (textValue(account['id']) == textValue(app.account['id']) &&
        textValue(account['type']) == textValue(app.account['type']) &&
        textValue(account['platform']) == textValue(app.account['platform']));

String _tradeAccountLabel(AppState app, Map<String, dynamic> account) {
  final label = textValue(account['label']);
  if (label.isNotEmpty) return label;
  return app.t(switch (textValue(account['type'])) {
    '1' => 'simulation_account',
    '2' => 'binary_option_account',
    '3' => 'trader_account',
    _ => 'real_account',
  });
}

final _pendingTrades = PendingTradeStore();

String _tradeAccountKey(BuildContext context) {
  return _tradeAccountKeyFor(AppScope.of(context));
}

String _tradeAccountKeyFor(AppState app) =>
    '${app.runtime.apiBaseUrl}|${app.api.userId}|${app.platform}|${app.account['id']}|${app.account['type']}';

Future<Gts2WriteOutcome?> _readGts2WriteRound(
  AppState app,
  Map<String, dynamic> request,
  Map<String, dynamic> response,
  bool Function() current, {
  required bool direct,
  Gts2WriteConfirmation? collector,
}) async {
  final id = textValue(response['order_id']);
  if (!RegExp(r'^[1-9]\d*$').hasMatch(id)) return null;
  final pending =
      request.containsKey('pending_type') && request['_action'] != 'closeOut';
  Future<Gts2WriteOutcome?> read({required bool forceDirect}) => pending
      ? _readGts2Pending(app, id, request, current)
      : _readGts2Deal(app, response, direct: forceDirect);
  final result = collector == null
      ? await read(forceDirect: direct)
      : await collector.race(
          () => collector.resolve(
            orderId: id,
            closePositionId: request['_action'] == 'closeOut'
                ? request['position_id']
                : null,
            pending: pending,
            pendingMatches: (row) => _matchesGts2Pending(row, request),
          ),
          () => read(forceDirect: direct),
        );
  if (result?.needsRejectMessage == true && current()) {
    try {
      final localized = await read(
        forceDirect: false,
      ).timeout(const Duration(seconds: 2));
      if (localized?.success == false && localized?.message != null) {
        return localized;
      }
    } on ApiException catch (error) {
      if (error.sessionExpired) rethrow;
    } catch (_) {
      // The rejection itself has already been confirmed.
    }
  }
  return result;
}

Future<Gts2WriteOutcome?> _awaitStoredOutcome(
  AppState app,
  Map<String, dynamic> request,
  Map<String, dynamic> initial,
  bool Function() current, {
  required String action,
  bool restored = false,
  Gts2WriteConfirmation? collector,
}) async {
  if (initial.isEmpty) return null;
  if (app.platform == 'MT5' && action == 'pending') {
    return Gts2WriteOutcome(true, initial);
  }
  final window = Duration(
    seconds: switch (action) {
      'batchClose' => 120,
      'closeOut' => 20,
      _ => 30,
    },
  );
  final clock = Stopwatch()..start();
  var response = initial;
  var status = textValue(response['status'] ?? response['order_status']);
  for (
    var round = 0;
    round < 15 && current() && clock.elapsed < window;
    round++
  ) {
    Future<Gts2WriteOutcome?> read() async {
      if (app.platform == 'GTS2') {
        return _readGts2WriteRound(
          app,
          request,
          response,
          current,
          direct: round > 0,
          collector: collector,
        );
      }
      if (status == '0' && response['trader_id'] != null) {
        response = asMap(
          await app.api.get(
            '/violet/api/transaction/orders/status',
            query: {
              'id': response['trader_id'],
              if (request['position_id'] != null)
                'position_id': request['position_id'],
            },
          ),
        );
        if (!current()) return null;
        status = textValue(response['status']);
      }
      if (status == '2') {
        return Gts2WriteOutcome(false, {
          ...response,
          'business_error_msg':
              response['business_error_msg'] ?? response['description'],
        });
      }
      final order = response['order_id'];
      if (order == null) return null;
      final data = asMap(
        await app.api.get(
          '/violet/api/transaction/orders/deal',
          query: {
            'order_id': order,
            'from_time': initial['current_time'] ?? 0,
            if (round > 0) 'direct': 1,
          },
        ),
      );
      return data['success'] == true
          ? Gts2WriteOutcome(true, asMap(data['order_info']))
          : null;
    }

    if (app.platform == 'GTS2' &&
        !RegExp(r'^[1-9]\d*$').hasMatch(textValue(initial['order_id']))) {
      return null;
    }
    try {
      final outcome = await read().timeout(window - clock.elapsed);
      if (outcome != null || !current()) return outcome;
    } on TimeoutException {
      return null;
    } on ApiException catch (error) {
      if (error.sessionExpired) return null;
    }
    if (restored) return null;
    final wait = Duration(seconds: action == 'batchClose' ? 8 : 1);
    if (clock.elapsed + wait >= window) break;
    await Future<void>.delayed(wait);
  }
  return null;
}

typedef _TradeNotice = ({
  String state,
  String action,
  Map<String, dynamic> request,
  String? detail,
  Map<String, dynamic>? result,
});

/// Hosts trade results above the navigator and restores the current account's
/// saved GTS2 confirmation using read-only reconciliation.
class TradeResultScope extends StatefulWidget {
  const TradeResultScope({
    super.key,
    required this.navigatorKey,
    required this.currentRoute,
    this.previousRoute,
    this.restorePending = true,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Route<dynamic>? Function() currentRoute;
  final Route<dynamic>? Function(Route<dynamic>)? previousRoute;
  final bool restorePending;
  final Widget child;

  static _TradeResultScopeState? _of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_TradeResultHost>()?.owner;

  @override
  State<TradeResultScope> createState() => _TradeResultScopeState();
}

class _TradeResultHost extends InheritedWidget {
  const _TradeResultHost(this.owner, {required super.child});
  final _TradeResultScopeState owner;

  @override
  bool updateShouldNotify(_TradeResultHost oldWidget) => false;
}

class _TradeResultScopeState extends State<TradeResultScope> {
  final _running = <String, ({String identity, Object ticket})>{};
  Timer? _dismiss;
  _TradeNotice? _notice;
  String? _identity;

  bool _owns(AppState app, String identity) =>
      mounted &&
      app.loggedIn &&
      app.api.isCustomer &&
      !app.api.accountCalibrationPending &&
      textValue(app.account['id']).isNotEmpty &&
      textValue(app.account['id']) ==
          textValue(app.session['transaction_account']) &&
      textValue(app.account['type']) ==
          textValue(app.session['transaction_account_type']) &&
      _tradeContextIdentity(app) == identity;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final identity =
        app.initializing ||
            app.startupError != null ||
            !app.loggedIn ||
            app.account.isEmpty ||
            app.api.accountCalibrationPending
        ? null
        : _tradeContextIdentity(app);
    if (identity == _identity) return;
    _identity = identity;
    _dismiss?.cancel();
    _notice = null;
    if (identity == null || app.platform != 'GTS2' || !widget.restorePending) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_owns(app, identity) || _identity != identity) return;
      final key = _tradeAccountKeyFor(app);
      final release = _pendingTrades.retain(key);
      try {
        await _pendingTrades.load(key);
        if (!_owns(app, identity) || _identity != identity) return;
        final record = _pendingTrades.records[key];
        if (record != null) {
          unawaited(reconcile(app, identity, key, record, restored: true));
        }
      } catch (_) {
        return;
      } finally {
        release();
      }
    });
  }

  void notice(
    AppState app,
    String identity,
    String state,
    String action,
    Map<String, dynamic> request, {
    String? detail,
    Map<String, dynamic>? result,
  }) {
    if (!_owns(app, identity)) return;
    _dismiss?.cancel();
    setState(
      () => _notice = (
        state: state,
        action: action,
        request: request,
        detail: detail,
        result: result,
      ),
    );
    if (state != 'pending') {
      _dismiss = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _notice = null);
      });
    }
  }

  void returnAfter(
    AppState app,
    String identity,
    Route<dynamic>? origin,
    String style,
    String action,
    String symbol,
  ) {
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null ||
        origin == null ||
        !_owns(app, identity) ||
        !origin.isCurrent ||
        widget.currentRoute() != origin) {
      return;
    }
    if (style == 'transaction' || style == 'transaction2') {
      final detail = style == 'transaction2'
          ? '/market2/detail'
          : '/market/detail';
      final previous = widget.previousRoute?.call(origin);
      final path = Uri.tryParse(previous?.settings.name ?? '')?.path;
      final previousArgs = asMap(previous?.settings.arguments);
      final previousSymbol =
          previousArgs['symbol'] ??
          Uri.tryParse(
            previous?.settings.name ?? '',
          )?.queryParameters['symbol'];
      if (path == detail && textValue(previousSymbol) == symbol) {
        navigator.pop();
      } else if (origin.isFirst) {
        unawaited(navigator.pushNamed(detail, arguments: {'symbol': symbol}));
      } else {
        unawaited(
          navigator.pushReplacementNamed(detail, arguments: {'symbol': symbol}),
        );
      }
      return;
    }
    final tab = action == 'pending' || action == 'editPending'
        ? 'pendingOrder'
        : 'handleStash';
    final source = Uri.tryParse(origin.settings.name ?? '')?.path ?? '';
    String? entry(String candidate) {
      final path = candidate.startsWith('/') ? candidate : '/$candidate';
      if (path == '/positionmanager2' ||
          path.startsWith('/positionmanager2/')) {
        return '/positionmanager2';
      }
      if (path == '/positionmanager' || path.startsWith('/positionmanager/')) {
        return '/positionmanager';
      }
      return const {'/trade', '/trade1', '/trade2', '/trade3'}.contains(path)
          ? path
          : null;
    }

    final previousSource = textValue(
      asMap(origin.settings.arguments)['sourceTradeRouteName'],
    );
    final selected = app.tabIndex >= 0 && app.tabIndex < app.tabs.length
        ? entry(configuredTabPath(app.tabs[app.tabIndex]))
        : null;
    final target =
        entry(previousSource) ??
        entry(source) ??
        (origin.isFirst ? selected : null) ??
        entry(style);
    if (target == null) return;
    final index = app.tabs.indexWhere(
      (item) => configuredTabPath(item) == target,
    );
    if (index >= 0) {
      app.selectTab(index, pageTab: positionManagerTabs.indexOf(tab));
      navigator.popUntil((route) => route.isFirst);
    } else if (source != target || tab == 'pendingOrder') {
      unawaited(
        navigator.pushReplacementNamed(target, arguments: {'tab': tab}),
      );
    }
  }

  Future<void> reconcile(
    AppState app,
    String identity,
    String key,
    Map<String, dynamic> record, {
    bool restored = false,
    Gts2WriteConfirmation? collector,
    Gts2TradeSession? session,
    void Function(bool confirmed)? afterResult,
  }) async {
    final owner = (identity: identity, ticket: Object());
    final created = record['created_at'];
    final operationId = PendingTradeStore.operationId(record);
    if (!_owns(app, identity) ||
        _running[key]?.identity == identity ||
        operationId == null ||
        PendingTradeStore.operationId(_pendingTrades.records[key]) !=
            operationId) {
      collector?.close();
      session?.dispose();
      return;
    }
    _running[key] = owner;
    final releasePending = _pendingTrades.retain(key);
    bool current() =>
        _owns(app, identity) &&
        _running[key] == owner &&
        PendingTradeStore.operationId(_pendingTrades.records[key]) ==
            operationId;
    final request = asMap(record['request']);
    final response = asMap(record['response']);
    final action = textValue(
      request['_action'],
      request.containsKey('pending_type') ? 'pending' : 'open',
    );
    final supported = const {
      'open',
      'pending',
      'closeOut',
      'batchClose',
    }.contains(action);
    final age =
        DateTime.now().millisecondsSinceEpoch -
        (int.tryParse(textValue(created)) ?? 0);
    final probeOnce =
        restored &&
        age >=
            switch (action) {
              'batchClose' => 120000,
              'closeOut' => 20000,
              _ => 30000,
            };
    try {
      if (!supported || request.isEmpty) return;
      notice(app, identity, 'pending', action, request);
      if (action == 'batchClose') {
        await _reconcileBatch(
          app,
          identity,
          key,
          operationId,
          record,
          current,
          collector,
          probeOnce,
        );
        return;
      }
      final outcome = await _awaitStoredOutcome(
        app,
        request,
        response,
        current,
        collector: collector,
        restored: probeOnce,
        action: action,
      );
      if (!current()) return;
      if (outcome == null) {
        notice(app, identity, 'unknown', action, request);
        afterResult?.call(false);
        return;
      }
      if (!await _pendingTrades.clear(key, operationId, expected: record)) {
        if (current()) notice(app, identity, 'unknown', action, request);
        return;
      }
      if (!_owns(app, identity) || _running[key] != owner) return;
      notice(
        app,
        identity,
        outcome.success ? 'success' : 'fail',
        action,
        request,
        detail: outcome.message,
        result: outcome.data,
      );
      afterResult?.call(outcome.success);
      if (outcome.success) unawaited(app.refreshUser().catchError((_) {}));
    } catch (_) {
      if (current()) {
        notice(app, identity, 'unknown', action, request);
        afterResult?.call(false);
      }
    } finally {
      releasePending();
      if (_running[key] == owner) _running.remove(key);
      collector?.close();
      session?.dispose();
    }
  }

  Future<void> _reconcileBatch(
    AppState app,
    String identity,
    String key,
    String operationId,
    Map<String, dynamic> record,
    bool Function() current,
    Gts2WriteConfirmation? collector,
    bool restored,
  ) async {
    final request = asMap(record['request']);
    final items = asMaps(record['items']);
    final savedRows = asMaps(asMap(record['response'])['positions']);
    // The process may have stopped after storing the HTTP receipt but before
    // projecting its per-position references. Only unique matches are usable.
    for (var index = 0; index < items.length; index++) {
      if (items[index]['state'] != 'sending') continue;
      final item = items[index], params = asMap(item['request']);
      final positionId = textValue(params['position_id']);
      if (positionId.isEmpty) continue;
      final matches = savedRows
          .where((row) => textValue(row['position_id']) == positionId)
          .toList();
      if (matches.length != 1) continue;
      final row = matches.single;
      final code = int.tryParse(textValue(asMap(row['status'])['code']));
      if (code == null) continue;
      if (code == 0 || code == 150000) {
        if (!RegExp(r'^[1-9]\d*$').hasMatch(textValue(row['order_id']))) {
          continue;
        }
        items[index] = {...item, 'state': 'accepted', 'response': row};
      } else {
        items[index] = {...item, 'state': 'failed', 'response': row};
      }
    }
    if (items.isEmpty) {
      return notice(app, identity, 'unknown', 'batchClose', request);
    }
    if (!current()) return;
    var durable = record;
    Future<void> persist(Map<String, dynamic> snapshot) async {
      if (!current()) return;
      durable = await _pendingTrades.save(
        key,
        operationId,
        snapshot,
        expected: durable,
      );
    }

    if (restored && savedRows.isNotEmpty) {
      await persist({...record, 'items': List.of(items)});
    }
    Future<void> writes = Future.value();
    await Future.wait([
      for (var index = 0; index < items.length; index++)
        if (items[index]['state'] == 'accepted')
          () async {
            final item = items[index];
            final nextRequest = {
              ...asMap(item['request']),
              '_action': 'closeOut',
            };
            final outcome = await _awaitStoredOutcome(
              app,
              nextRequest,
              asMap(item['response']),
              current,
              collector: collector,
              restored: restored,
              action: 'batchClose',
            );
            if (outcome == null || !current()) return;
            items[index] = {
              ...item,
              'state': outcome.success ? 'confirmed' : 'failed',
              if (outcome.success)
                'deal': {'success': true, 'order_info': outcome.data},
              if (outcome.message != null) 'message': outcome.message,
            };
            final snapshot = {...record, 'items': List.of(items)};
            writes = writes.then((_) => persist(snapshot));
            await writes;
          }(),
    ]);
    await writes;
    if (!current()) return;
    final confirmed = items
        .where((item) => item['state'] == 'confirmed')
        .length;
    final failed = items.where((item) => item['state'] == 'failed').length;
    final unknown = items.length - confirmed - failed;
    if (unknown == 0 &&
        !await _pendingTrades.clear(key, operationId, expected: durable)) {
      if (current()) notice(app, identity, 'unknown', 'batchClose', request);
      return;
    }
    if (!_owns(app, identity)) return;
    notice(
      app,
      identity,
      unknown > 0
          ? 'unknown'
          : failed > 0
          ? 'fail'
          : 'success',
      'batchClose',
      request,
      detail: '$confirmed / ${items.length}',
    );
    if (confirmed > 0) unawaited(app.refreshUser().catchError((_) {}));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), current = _notice;
    return _TradeResultHost(
      this,
      child: Stack(
        children: [
          widget.child,
          if (current != null)
            Positioned(
              top: MediaQuery.paddingOf(context).top + 8,
              left: 14,
              right: 14,
              child: _TradeResultBanner(
                app: app,
                notice: current,
                onClose: () {
                  _dismiss?.cancel();
                  setState(() => _notice = null);
                },
              ),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _dismiss?.cancel();
    _running.clear();
    super.dispose();
  }
}

class _TradeResultBanner extends StatelessWidget {
  const _TradeResultBanner({
    required this.app,
    required this.notice,
    required this.onClose,
  });
  final AppState app;
  final _TradeNotice notice;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final title = switch (notice.state) {
      'pending' => app.t('trade_result.order_submitting'),
      'unknown' => app.t('order'),
      'fail' => app.t('trade_result.order_failed'),
      _ => switch (notice.action) {
        'closeOut' || 'batchClose' => app.t('close_success'),
        'pending' ||
        'editPending' => '${app.t('_pending_orders')}${app.t('success')}',
        'open' => app.t('trade_result.open_success'),
        _ => app.t('success'),
      },
    };
    final symbol = textValue(notice.request['symbol']);
    final result = notice.result ?? const <String, dynamic>{};
    final direction = tradePosterDirection(notice.request['direction']);
    final lots = textValue(result['lots'] ?? notice.request['lots'], '--');
    final detail =
        notice.detail ??
        switch (notice.state) {
          'pending' => app.t('trade_result.waiting_deal'),
          'unknown' => app.t('gts2_order_result_unknown'),
          'fail' => app.t('system_busy'),
          _ when notice.action == 'open' => app.t(
            'trade_result.open_detail',
            args: {
              'direction': direction == 0
                  ? app.t('long_position')
                  : app.t('short_position'),
              'lots': lots,
              'unit': app.t('hand'),
              'price': textValue(
                result['open_price'] ?? result['price'] ?? result['deal_price'],
                '--',
              ),
            },
          ),
          _ when notice.action == 'closeOut' => app.t(
            'trade_result.close_detail',
            args: {
              'lots': lots,
              'unit': app.t('hand'),
              'profit': textValue(result['profit'], '--'),
            },
          ),
          _ => app.t('success'),
        };
    final icon = switch (notice.state) {
      'success' => Icons.check_circle_outline,
      'fail' => Icons.error_outline,
      _ => Icons.schedule,
    };
    return Semantics(
      liveRegion: true,
      child: Material(
        key: const ValueKey('trade-result-banner'),
        elevation: 8,
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            children: [
              Icon(
                icon,
                color: notice.state == 'fail' ? colors.error : colors.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleSmall),
                    if (symbol.isNotEmpty) Text(symbol),
                    Text(detail, maxLines: 4, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              IconButton(onPressed: onClose, icon: const Icon(Icons.close)),
            ],
          ),
        ),
      ),
    );
  }
}

class TradePage extends StatefulWidget {
  const TradePage({
    super.key,
    this.symbol,
    this.initialDirection,
    this.manualFollow,
    this.sessionFactory,
    this.style = 'transaction2',
  });
  final String? symbol;
  final int? initialDirection;
  final ManualFollowDraft? manualFollow;
  final Gts2TradeSession Function(AppState)? sessionFactory;
  final String style;
  @override
  State<TradePage> createState() => _TradePageState();
}

class _TradePageState extends State<TradePage>
    with RouteAware, WidgetsBindingObserver {
  final _lots = TextEditingController(),
      _tp = TextEditingController(),
      _sl = TextEditingController(),
      _deviation = TextEditingController(),
      _price = TextEditingController();
  Map<String, dynamic> _info = {},
      _contract = {},
      _verification = {},
      _level = {};
  List<Map<String, dynamic>> _permissions = [];
  List<Map<String, dynamic>> _positions = [], _fxQuotes = [];
  bool _positionsLoaded = false, _routeCurrent = false;
  bool _tradeBackgrounded = false,
      _tradeRefreshQueued = false,
      _verificationRefreshPending = false,
      _restoreDeviationOnReturn = false;
  int _deviationRevision = 0, _verificationRequest = 0;
  ({int revision, Future<void> result})? _runningVerification;
  bool _routeInitialized = false, _directionChosen = false;
  RouteObserver<PageRoute<dynamic>>? _pageObserver;
  PageRoute<dynamic>? _observedPage;
  ManualFollowDraft? _manualFollow;
  bool _followVolumePending = false;
  bool _canLead = false, _signalProvider = false;
  Gts2TradeSession? _gts2;
  Mt5MarketSession? _mt5Trade;
  SharedPreferences? _lotsPreferences;
  String _symbol = '', _identity = '';
  String _tradeKey = '';
  VoidCallback? _releasePendingTrade;
  int _direction = 0, _mode = 0, _generation = 0;
  bool _loading = true,
      _submitting = false,
      _switchingAccount = false,
      _useTp = false,
      _useSl = false,
      _unresolved = false;
  String? _error, _result;
  Map<String, dynamic>? _pendingRequest;
  DateTime? _expiryDate;
  String _expiryPreset = 'week';
  int _timezone = 8;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _tradeBackgrounded =
        binding.lifecycleState == AppLifecycleState.hidden ||
        binding.lifecycleState == AppLifecycleState.paused;
    binding.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (!_tradeBackgrounded) _verificationRequest++;
      _tradeBackgrounded = true;
    } else if (state == AppLifecycleState.resumed && _tradeBackgrounded) {
      _tradeBackgrounded = false;
      _verificationRefreshPending = true;
      _queueTradeRefresh();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final observer = AppScope.pageRoutesOf(context);
    final route = ModalRoute.of(context);
    if (observer != _pageObserver || route != _observedPage) {
      _pageObserver?.unsubscribe(this);
      _pageObserver = observer;
      _observedPage = route is PageRoute<dynamic> ? route : null;
      if (_observedPage != null) observer?.subscribe(this, _observedPage!);
    }
    final identity = _tradeContextIdentity(state);
    final routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final returning = routeCurrent && !_routeCurrent;
    _routeCurrent = routeCurrent;
    if (!routeCurrent || identity != _identity) {
      _releasePendingTrade?.call();
      _releasePendingTrade = null;
    }
    if (routeCurrent && state.loggedIn && _releasePendingTrade == null) {
      _releasePendingTrade = _pendingTrades.retain(_tradeAccountKeyFor(state));
    }
    if (_identity == identity) {
      if (returning) {
        _watchMt5Trade(state);
        _queueTradeRefresh();
      }
      return;
    }
    _identity = identity;
    _verificationRequest++;
    _verificationRefreshPending = false;
    _restoreDeviationOnReturn = false;
    _tradeKey = _tradeAccountKey(context);
    _gts2?.removeListener(_tickChanged);
    _gts2?.dispose();
    _gts2 = null;
    _stopMt5Trade();
    _positions = [];
    _positionsLoaded = false;
    _verification = _level = {};
    _permissions = [];
    final args = asMap(ModalRoute.of(context)?.settings.arguments);
    final firstRouteLoad = !_routeInitialized;
    if (firstRouteLoad) {
      _routeInitialized = true;
      _manualFollow = widget.manualFollow;
      _symbol =
          _manualFollow?.symbol ?? widget.symbol ?? textValue(args['symbol']);
      final direction =
          _manualFollow?.direction ??
          (switch (widget.initialDirection) {
            0 => 0,
            1 => 1,
            _ => switch (args['direction']) {
              0 || 'buy' => 0,
              1 || 'sell' => 1,
              _ => null,
            },
          });
      if (direction != null) {
        _direction = direction;
        _directionChosen = true;
      }
    }
    if (!_directionChosen) {
      _direction = !_tradeSurface && state.platform == 'GTS2'
          ? -1
          : args['direction'] == '1'
          ? 1
          : 0;
    }
    _info = {};
    _submitting = false;
    _expiryDate = null;
    _expiryPreset = 'week';
    _resetSymbolInputs();
    final draft = _manualFollow;
    if (firstRouteLoad &&
        draft != null &&
        draft.belongsTo(state, '/${widget.style}')) {
      _lots.text = draft.lots ?? '';
      _followVolumePending = state.platform == 'GTS2';
      _tp.text = draft.takeProfit ?? '';
      _sl.text = draft.stopLoss ?? '';
      _useTp = draft.takeProfit != null;
      _useSl = draft.stopLoss != null;
    }
    _result = null;
    _pendingRequest = null;
    _unresolved = false;
    _load();
  }

  void _resetSymbolInputs() {
    _lots.clear();
    _tp.clear();
    _sl.clear();
    _price.clear();
    _deviation.clear();
    _useTp = _useSl = false;
    _followVolumePending = false;
    _canLead = _signalProvider = false;
    _deviationRevision++;
  }

  Future<void> _restoreDeviation() async {
    if (_symbol.isEmpty) return;
    final app = AppScope.of(context),
        identity = _identity,
        symbol = _symbol,
        revision = _deviationRevision,
        platform = AppScope.of(context).platform;
    try {
      final value = await readTradeDeviationPreference(platform, symbol);
      if (mounted &&
          identity == _identity &&
          symbol == _symbol &&
          revision == _deviationRevision &&
          app.platform == platform) {
        setState(() => _deviation.text = value == null ? '' : '$value');
      }
    } catch (_) {
      if (mounted && identity == _identity) showMessage(context, '最大偏移偏好未能读取');
    }
  }

  void _deviationChanged(String value) {
    _deviationRevision++;
    final platform = AppScope.of(context).platform, symbol = _symbol;
    unawaited(
      saveTradeDeviationPreference(platform, symbol, value).catchError((
        Object _,
      ) {
        if (mounted) showMessage(context, '最大偏移未能保存');
      }),
    );
  }

  Widget _maxDeviationField(AppState app) {
    final points = parseTradeDeviationPoints(_deviation.text) ?? 0;
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final delta in [-1, 1])
          SizedBox(
            width: 32,
            child: IconButton(
              key: ValueKey(
                'trade-max-deviation-${delta < 0 ? 'minus' : 'plus'}',
              ),
              padding: EdgeInsets.zero,
              iconSize: 18,
              onPressed:
                  _submitting ||
                      (delta < 0 && points == 0) ||
                      (delta > 0 &&
                          parseTradeDeviationPoints('${points + 1}') == null)
                  ? null
                  : () {
                      final value = points + delta;
                      final text = value == 0 ? '' : '$value';
                      setState(() => _deviation.text = text);
                      _deviationChanged(text);
                    },
              icon: Icon(delta < 0 ? Icons.remove : Icons.add),
            ),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const ValueKey('trade-max-deviation'),
          controller: _deviation,
          enabled: !_submitting,
          onChanged: (value) {
            _deviationChanged(value);
            setState(() {});
          },
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText:
                '${app.t('max_deviation')}（${app.t('max_deviation_unit')}）',
            hintText: app.t('max_deviation_placeholder'),
            suffixIcon: controls,
            filled: true,
            fillColor: configuredColor(context, 'var(--color-bg-2)'),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          app.t('max_deviation_hint'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageObserver?.unsubscribe(this);
    _releasePendingTrade?.call();
    _stopMt5Trade();
    _gts2?.removeListener(_tickChanged);
    _gts2?.dispose();
    for (final controller in [_lots, _tp, _sl, _deviation, _price]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  void didPushNext() {
    _verificationRequest++;
    _stopMt5Trade();
    if (_manualFollow == null) return;
    // Leaving the trading route releases its copy-only prefill. Temporary
    // dialog and bottom-sheet routes do not deactivate a PageRoute observer.
    setState(() {
      _manualFollow = null;
      _mode = 0;
      _resetSymbolInputs();
      final app = AppScope.of(context);
      _lots.text = _defaultLots(_info, app.platform, _lastLots(app));
    });
  }

  @override
  void didPopNext() {
    _restoreDeviationOnReturn = true;
    _verificationRefreshPending = true;
    _queueTradeRefresh();
  }

  @override
  void didPop() {
    _verificationRequest++;
  }

  bool get _canRefreshTrade =>
      !_tradeBackgrounded && (_observedPage?.isCurrent ?? _routeCurrent);

  void _queueTradeRefresh() {
    if (_tradeRefreshQueued ||
        _tradeBackgrounded ||
        !(_verificationRefreshPending || _restoreDeviationOnReturn)) {
      return;
    }
    _tradeRefreshQueued = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _tradeRefreshQueued = false;
      if (!mounted || !_canRefreshTrade) return;
      if (_restoreDeviationOnReturn) {
        _restoreDeviationOnReturn = false;
        unawaited(_restoreDeviation());
      }
      if (_verificationRefreshPending) unawaited(_refreshTradeVerification());
    });
    binding.ensureVisualUpdate();
  }

  void _stopMt5Trade() {
    _mt5Trade?.unwatch(this);
    _mt5Trade = null;
  }

  void _watchMt5Trade(AppState state) {
    if (state.platform != 'MT5' || !_routeCurrent || _symbol.isEmpty) {
      return;
    }
    final identity = _identity, symbol = _symbol;
    _mt5Trade = state.mt5Market
      ..watchTransaction(this, symbol, (rows) {
        if (!mounted || identity != _identity || symbol != _symbol) return;
        final quote = rows.where((row) => row['symbol'] == symbol).firstOrNull;
        if (quote != null && _isNewTradeQuote(quote, _info)) {
          setState(() {
            _info = {..._info, ..._tradeQuoteFields(quote)};
          });
        }
      });
  }

  String? _lastLotsKey(AppState app) {
    final userId = app.api.userId;
    if (widget.style != 'transaction2' ||
        !app.loggedIn ||
        userId.isEmpty ||
        userId == 'anonymous' ||
        app.platform.isEmpty ||
        _symbol.isEmpty ||
        _tradeContextIdentity(app) != _identity) {
      return null;
    }
    final scope = jsonEncode([
      app.runtime.packageName,
      app.runtime.apiBaseUrl,
      userId,
      app.platform,
      _symbol,
    ]);
    return 's86.trade.last-lots.${base64Url.encode(utf8.encode(scope))}';
  }

  String _lastLots(AppState app) {
    final key = _lastLotsKey(app);
    return key == null ? '' : _lotsPreferences?.getString(key) ?? '';
  }

  void _rememberLots(String value) {
    final app = AppScope.of(context);
    final key = _lastLotsKey(app), preferences = _lotsPreferences;
    if (key == null ||
        preferences == null ||
        !validTradeVolume(
          value,
          _info['min_lot'],
          _volumeMaximum,
          _info['step_lot'],
        )) {
      return;
    }
    unawaited(
      preferences.setString(key, value.trim()).catchError((Object _) => false),
    );
  }

  String _defaultLots(
    Map<String, dynamic> data,
    String platform,
    String remembered,
  ) {
    if (widget.style == 'transaction2') {
      if (platform == 'GTS2') return initialGts2FollowLots(remembered, data);
      if (validTradeVolume(
        remembered,
        data['min_lot'],
        data['max_lot'],
        data['step_lot'],
      )) {
        return remembered;
      }
    }
    final lots = data['lots_list'];
    return marketValue(
      lots is List && lots.length > 1 ? lots[1] : data['min_lot'],
    ).replaceAll('--', '');
  }

  void _tickChanged() {
    if (!mounted) return;
    final tick = _gts2?.tick;
    setState(() {
      if (tick != null && tick['symbol'] == _symbol) {
        _info = {..._info, ...tick};
      }
    });
  }

  Future<void> _loadPositionBaseline() async {
    final state = AppScope.of(context), identity = _identity;
    bool current() =>
        mounted &&
        identity == _identity &&
        identity == _tradeContextIdentity(state);
    final positions = await _readPositionPages(state, current);
    if (!current()) return;
    _positions = positions ?? [];
    _positionsLoaded = positions != null;
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final state = AppScope.of(context);
      if (state.loggedIn) {
        try {
          await _pendingTrades.load(_tradeKey);
        } catch (_) {
          // Quotes remain available; the reservation still gates writes.
        }
      }
      final preferences = await SharedPreferences.getInstance();
      if (!mounted || generation != _generation) return;
      _lotsPreferences = preferences;
      _timezone = preferences.getInt('s86.timezone') ?? 8;
      _expiryDate ??= pendingTradeDefaultDate(
        DateTime.now().millisecondsSinceEpoch,
        _timezone,
      );
      _restorePendingTrade(_pendingTrades.records[_tradeKey]);
      if (_symbol.isEmpty) {
        final items = await loadMarketItems(context, kind: 'hot');
        if (!mounted || generation != _generation) return;
        if (items.isEmpty) throw StateError('暂无可交易品种');
        _symbol = textValue(items.first['symbol']);
      }
      await _restoreDeviation();
      if (!mounted || generation != _generation) return;
      final info = await _readInfo();
      if (!mounted || generation != _generation) return;
      final data = info[0], contract = info[1];
      final remembered = _lastLots(state);
      if (_followVolumePending) {
        _followVolumePending = false;
        _lots.text = initialGts2FollowLots(
          _lots.text.isEmpty ? remembered : _lots.text,
          data,
        );
      } else if (_lots.text.isEmpty) {
        _lots.text = _defaultLots(data, state.platform, remembered);
      }
      setState(() {
        _info = data;
        _contract = contract;
        _loading = false;
      });
      _watchMt5Trade(state);
      if (state.loggedIn) {
        final verificationRequest = ++_verificationRequest;
        final results = await Future.wait([
          readFundingVerification(state),
          state.api.get('/violet/api/user/get/verification_config'),
          state.api.get('/violet/api/user/check/pending_adjust_user_level'),
          _readSignalEligibility(state, data),
        ]);
        if (!mounted || generation != _generation) return;
        final rawPermissions = results[1];
        setState(() {
          if (verificationRequest == _verificationRequest) {
            _verification = asMap(results[0]);
          }
          _permissions = asMaps(
            rawPermissions is List
                ? rawPermissions
                : asMap(rawPermissions)['permissions'] ??
                      asMap(rawPermissions)['verification_config'],
          );
          _level = asMap(results[2]);
          _canLead = results[3] == true;
        });
        if (state.platform == 'GTS2') {
          await _loadPositionBaseline();
          if (!mounted || generation != _generation) return;
          final marginCurrency = textValue(
            _contract['marginCurrency'] ??
                asMap(_contract['margin'])['currency'],
          ).toUpperCase();
          if (marginCurrency !=
              textValue(state.account['currency']).toUpperCase()) {
            _fxQuotes = await loadMarketItems(context, category: 'Forex');
          }
          if (!mounted || generation != _generation) return;
          _gts2 ??=
              (widget.sessionFactory?.call(state) ?? Gts2TradeSession(state))
                ..addListener(_tickChanged);
          _gts2!.quoteTimeoutSeconds = marketNumber(
            asMap(_contract['trading'])['quoteTimeout'],
          );
          await _gts2!.connect(symbol: _symbol);
          if (mounted && generation == _generation) {
            await _loadPositionBaseline();
          }
          if (mounted && generation == _generation) _tickChanged();
        }
      }
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<bool> _readSignalEligibility(
    AppState state,
    Map<String, dynamic> info,
  ) async {
    final platform = state.platform;
    final account = state.account;
    final id = textValue(account['id']);
    if (!state.loggedIn ||
        id.isEmpty ||
        state.user['mt5_terminal_customer'] == true ||
        textValue(account['trading_channel']) == '2' ||
        platform == 'GTS2' && textValue(account['type']) != '0' ||
        platform == 'MT5' &&
            info['can_signal_provider'] != true &&
            textValue(info['can_signal_provider']) != '1' ||
        !const {'GTS2', 'MT5'}.contains(platform)) {
      return false;
    }
    try {
      final binding = asMap(
        await state.api.get('/violet/api/copytrading/is_signal_provider'),
      );
      final boundPlatform = textValue(binding['sp_platform']).toUpperCase();
      final boundAccount = textValue(binding['sp_account_id']).trim();
      if (platform == 'GTS2') {
        return binding['is_signal_provider'] == true &&
            boundPlatform == platform &&
            boundAccount == id;
      }
      return boundPlatform.isEmpty ||
          boundPlatform == platform &&
              (boundAccount.isEmpty || boundAccount == id);
    } catch (_) {
      // 旧 MT5 租户仍按 market-data 的带单资格展示。
      return platform == 'MT5';
    }
  }

  Future<List<Map<String, dynamic>>> _readInfo() async {
    final state = AppScope.of(context);
    if (state.platform.isEmpty) throw StateError('交易平台尚未确认');
    if (state.platform == 'GTS2') {
      final data = await Future.wait([
        state.api.get(
          '/violet/quotepush/quote/symbol/detail',
          query: {'symbol': _symbol},
        ),
        state.api.get(
          '/violet/quotepush/quote/snapshot',
          query: {
            'symbols': _symbol,
            'accountMode': state.loggedIn ? 'current' : 'reference',
          },
        ),
      ]);
      final envelope = asMap(data[0]);
      final detail = <String, dynamic>{
        ...asMap(envelope['view']),
        'serverTime': envelope['serverTime'],
      };
      if (detail['symbol'] != _symbol) throw StateError('品种规则响应不匹配');
      final quotes = asMaps(asMap(data[1])['items']);
      final q = quotes.isEmpty ? <String, dynamic>{} : quotes.first;
      final volume = asMap(detail['volume']);
      return [
        {
          ...detail,
          ...q,
          'symbol': _symbol,
          'min_lot': volume['min'],
          'max_lot': volume['max'],
          'step_lot': volume['step'],
          'lots_list': volume['list'],
          'bid': q['priceMode'] == 'unavailable' ? null : q['bid'],
          'ask': q['priceMode'] == 'unavailable' ? null : q['ask'],
        },
        detail,
      ];
    }
    final data = await Future.wait([
      state.api.get(
        '/violet/marketdata/symbols/${Uri.encodeComponent(_symbol)}',
      ),
      state.api.get(
        '/violet/marketdata/get_symbol_detail',
        query: {'symbol': _symbol, 'platform': 'MT5'},
      ),
    ]);
    final info = asMap(data[0]);
    final currency = textValue(info['currency_margin']).toUpperCase();
    final accountCurrency = textValue(
      state.account['currency'],
      'USD',
    ).toUpperCase();
    if (currency.isNotEmpty &&
        (currency != 'USD' || accountCurrency != 'USD')) {
      final fx = asMap(
        await state.api.get(
          '/violet/marketdata/get_symbols_data',
          query: {'platform': 'MT5', 'need_points': false, 'limit': 1000},
        ),
      );
      _fxQuotes = asMaps(fx['symbols']);
    }
    return [info, asMap(data[1])];
  }

  double? _margin(Map<String, dynamic> info) {
    final account = AppScope.of(context).account;
    if (AppScope.of(context).platform == 'GTS2') {
      return calculateGts2MarginPreview(
        detail: _contract,
        quote: info,
        positions: _positions,
        positionsLoaded: _positionsLoaded,
        direction: _direction,
        lots: _lots.text,
        accountCurrency: textValue(account['currency']),
        fxQuotes: _fxQuotes,
        nowMs: _gts2?.nowMs ?? 0,
        pendingPrice: _mode == 0 ? null : _price.text,
      );
    }
    return calculateMt5MarginPreview(
      info: info,
      account: account,
      direction: _direction,
      mode: _mode,
      lots: _lots.text,
      fxQuotes: _fxQuotes,
    );
  }

  String? _blockedReason(Map<String, dynamic> info) {
    final state = AppScope.of(context);
    if (!state.loggedIn) return state.t('please_pre_login');
    if (state.user['mt5_terminal_customer'] == true ||
        '${state.account['trading_channel']}' == '2') {
      return '此账户须在 MetaTrader 5 终端交易';
    }
    if (state.account.isEmpty) return '当前账户尚未同步，请刷新账户';
    if (_direction < 0) return state.t('gts2_direction_invalid');
    if (state.platform == 'GTS2') {
      final reason = validateGts2TradeGate(
        detail: _contract,
        quote: info,
        account: state.account,
        nowMs: _gts2?.nowMs ?? 0,
        ready: _gts2?.canTrade ?? false,
        direction: _direction,
      );
      if (reason != null) return state.t(reason);
    }
    if (state.platform != 'MT5' && state.platform != 'GTS2') return '交易平台尚未确认';
    if (_unresolved) return '上一笔请求结果待确认，请先查询成交结果';
    final access = _tradeAccessIssue(state);
    if (access != null) return access.message;
    if (info.isEmpty) return '品种交易规则未加载';
    final margin = _margin(info);
    if (margin == null) return '保证金规则、同品种持仓或换算行情尚不完整，请刷新';
    final available = marketNumber(
      state.platform == 'GTS2'
          ? asMap(_gts2?.metrics)['margin_free']
          : state.account['margin_free'],
    );
    if (available == null) return '可用保证金尚未同步';
    if (margin > available) return state.t('insufficient_balance');
    final sessions = asMaps(_contract['sessions_trades_since_sunday']);
    if (sessions.isNotEmpty) {
      final now = DateTime.now().toUtc();
      final time =
          (now.weekday % 7) * 86400 +
          now.hour * 3600 +
          now.minute * 60 +
          now.second;
      bool opened = false;
      for (final range in sessions) {
        var start = marketNumber(range['time_start']),
            end = marketNumber(range['time_end']);
        if (start == null || end == null) continue;
        if (start % 100 == 99) start++;
        if (end % 100 == 99) end++;
        if (time >= start && time <= end) opened = true;
      }
      if (!opened) return state.t('market_closed');
    }
    return null;
  }

  ({String kind, String message})? _tradeAccessIssue(AppState app) {
    if (!app.loggedIn || app.account.isEmpty) return null;
    if (app.account['is_active'] != true) {
      return (kind: 'activation', message: app.t('account_not_activated'));
    }
    if (textValue(app.account['type']) != '0') return null;
    final gate = asMap(asMap(_verification['trading'])['entry']);
    if (gate.isNotEmpty && gate['allowed'] != true) {
      return (kind: 'kyc', message: textValue(gate['message'], '当前账户未获得开仓权限'));
    }
    final direction = _level['adjust_direction'] == 'UP' ? 'up' : 'down';
    final blocked =
        _level['pending_level_id'] != null &&
        _permissions.any(
          (permission) =>
              permission['permission'] == 'level_${direction}_before_open' &&
              permission['allowed'] != true,
        );
    return blocked ? (kind: 'level', message: '账户等级调整中，暂不可开仓') : null;
  }

  Future<void> _refreshTradeVerification() async {
    final app = AppScope.of(context), identity = _identity;
    if (!_canRefreshTrade) return;
    _verificationRefreshPending = false;
    if (!app.loggedIn) return;
    final running = _runningVerification;
    if (running != null && running.revision == _verificationRequest) {
      return running.result;
    }
    final request = ++_verificationRequest;

    Future<void> read() async {
      try {
        final result = await readFundingVerification(app);
        if (mounted &&
            request == _verificationRequest &&
            identity == _identity &&
            identity == _tradeContextIdentity(app) &&
            !_tradeBackgrounded) {
          setState(() => _verification = result);
        }
      } catch (_) {
        // 保留页面最后一次确认的门禁。
      }
    }

    final result = read();
    _runningVerification = (revision: request, result: result);
    try {
      await result;
    } finally {
      if (_runningVerification?.revision == request) {
        _runningVerification = null;
      }
    }
  }

  Future<void> _showTradeAccess(String kind) async {
    if (_submitting) return;
    final app = AppScope.of(context), identity = _identity;
    bool current() =>
        mounted &&
        identity == _identity &&
        identity == _tradeContextIdentity(app) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    setState(() => _submitting = true);
    try {
      if (kind == 'kyc') {
        const request = <String, dynamic>{'operation': 'TRADING'};
        final view = await prepareFundingKyc(app, request);
        if (!mounted || !current()) return;
        _verificationRequest++;
        setState(() => _verification = {..._verification, 'trading': view});
        final allowed = await showFundingKycGuidance(
          context,
          view,
          request: request,
          offerContinue: true,
        );
        if (mounted && current()) {
          if (allowed) {
            showMessage(context, app.t('fundingKyc.readyToContinue'));
          }
          await _refreshTradeVerification();
        }
      } else if (kind == 'activation') {
        final deposit = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(app.t('account_not_activated')),
            content: Text(app.t('recharge_now_to_receive')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(app.t('explore_app')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(app.t('recharge_now')),
              ),
            ],
          ),
        );
        if (mounted && current() && deposit == true) {
          await openLink(context, '/mine/wallet/diposit');
        }
      } else {
        await showDialog<void>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(app.t('no_permission')),
            content: Text(_tradeAccessIssue(app)?.message ?? ''),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(app.t('confirm')),
              ),
            ],
          ),
        );
      }
    } catch (error) {
      if (mounted && current()) showMessage(context, '$error');
    } finally {
      if (mounted && identity == _identity) setState(() => _submitting = false);
    }
  }

  DateTime get _expiryCalendarDate =>
      _expiryDate ??
      pendingTradeDefaultDate(DateTime.now().millisecondsSinceEpoch, _timezone);

  int _expiryClockMs(String platform) {
    final serverClock = platform == 'GTS2' ? _gts2?.nowMs ?? 0 : 0;
    return serverClock > 0
        ? serverClock
        : DateTime.now().millisecondsSinceEpoch;
  }

  int _expiryMsAt(String platform, int nowMs) => platform == 'GTS2'
      ? tradePendingExpiry(
              _expiryPreset,
              nowMs: nowMs,
              offsetHours: _timezone,
            ) *
            1000
      : pendingTradeDateEndMs(_expiryCalendarDate, _timezone);

  Future<void> _pickTradeExpiry() async {
    final app = AppScope.of(context), owner = _identity;
    final generation = app.api.sessionGeneration;
    bool current() =>
        mounted &&
        identical(AppScope.of(context), app) &&
        owner == _identity &&
        generation == app.api.sessionGeneration &&
        _mode != 0 &&
        !_submitting;
    if (app.platform == 'GTS2') {
      final preset = await showPendingTradePreset(context, _expiryPreset);
      if (preset != null && current()) setState(() => _expiryPreset = preset);
    } else {
      final date = await showPendingTradeCalendar(
        context,
        initialDate: _expiryCalendarDate,
        currentYear: pendingTradeCalendarDate(
          _expiryClockMs(app.platform),
          _timezone,
        ).year,
      );
      if (date != null && current()) setState(() => _expiryDate = date);
    }
  }

  String? _validate(
    Map<String, dynamic> info, {
    required int nowMs,
    required int expiryMs,
  }) {
    if (_signalProvider &&
        (!_useTp || !_useSl || _tp.text.isEmpty || _sl.text.isEmpty)) {
      return AppScope.of(context).t('take_profit_and_stop_loss');
    }
    final signalMax = marketNumber(
      asMap(info['signal_provider_take_profit_stop_loss_ratio'])['max_lots'],
    );
    final lots = marketNumber(_lots.text);
    if (_signalProvider &&
        signalMax != null &&
        signalMax > 0 &&
        lots != null &&
        lots > signalMax) {
      return AppScope.of(context).t('out_of_range');
    }
    if (!validTradeVolume(
      _lots.text,
      info['min_lot'],
      info['max_lot'],
      info['step_lot'],
    )) {
      return '手数须符合最小值、最大值和步长要求';
    }
    final bid = marketNumber(info['bid']), ask = marketNumber(info['ask']);
    if (bid == null || ask == null || bid <= 0 || ask <= 0) {
      return '服务尚未提供有效买卖报价';
    }
    if (_mode == 0 &&
        _deviation.text.isNotEmpty &&
        parseTradeDeviationPoints(_deviation.text) == null) {
      return '最大偏移须为 1～1000000 的整数';
    }
    if (AppScope.of(context).platform == 'GTS2') {
      return validateGts2OrderPrices(
        detail: _contract,
        quote: info,
        direction: _direction,
        mode: _mode,
        pendingPrice: _price.text,
        takeProfit: _useTp ? _tp.text : null,
        stopLoss: _useSl ? _sl.text : null,
        expiryMs: expiryMs,
        nowMs: nowMs,
      );
    }
    final signalBands = _signalProvider ? _mt5SignalStops(info) : null;
    if (signalBands != null) {
      bool inside(String value, TradeEditBand band) {
        final price = marketNumber(value);
        return price != null &&
            price.isFinite &&
            _decimalScale(value) <= band.digits &&
            price >= band.min &&
            price <= band.max;
      }

      if (!inside(_tp.text, signalBands.tp) ||
          !inside(_sl.text, signalBands.sl)) {
        return AppScope.of(context).t('out_of_range');
      }
    }
    final priceError = validateMt5OrderPrices(
      info: info,
      direction: _direction,
      mode: _mode,
      pendingPrice: _price.text,
      takeProfit: _useTp && signalBands == null ? _tp.text : null,
      stopLoss: _useSl && signalBands == null ? _sl.text : null,
      expiryMs: expiryMs,
      nowMs: nowMs,
    );
    if (priceError != null) return priceError;
    return null;
  }

  void _restorePendingTrade(Map<String, dynamic>? record) {
    if (record == null) {
      if (_unresolved) {
        _unresolved = false;
        _pendingRequest = null;
        _result = null;
      }
      return;
    }
    _unresolved = true;
    _pendingRequest = asMap(record['request']);
    _result = '此账户有一笔结果待确认的请求，请先查询结果或查看仓位，勿重复提交。';
  }

  Future<void> _submit() async {
    final state = AppScope.of(context);
    if (_switchingAccount) return;
    if (!state.loggedIn) {
      await openLink(context, '/mine/login');
      return;
    }
    if (_submitting || _direction < 0) return;
    setState(() => _submitting = true);
    final identity = _identity,
        sessionGeneration = state.api.sessionGeneration,
        operationKey = _tradeKey;
    final draft = _manualFollow;
    final signalProvider = _signalProvider && draft == null;
    final resultHost = TradeResultScope._of(context);
    final origin = ModalRoute.of(context), style = widget.style;
    final created = DateTime.now().millisecondsSinceEpoch;
    var writeStarted = false;
    String? operationId;
    Map<String, dynamic>? submittedRequest;
    Gts2WriteConfirmation? confirmation;
    String? copyError;
    void checkCopy() {
      if (draft == null) return;
      final reason = !identical(_manualFollow, draft)
          ? 'copy_trading_manual_mismatch'
          : draft.blocked(
              state: state,
              path: '/${widget.style}',
              symbol: _symbol,
              direction: _direction,
              mode: _mode,
              now: DateTime.now().millisecondsSinceEpoch,
            );
      if (reason != null) {
        copyError = state.t(reason);
        throw StateError(copyError!);
      }
    }

    final releasePending = _pendingTrades.retain(operationKey);
    try {
      checkCopy();
      final fresh = await _readInfo();
      if (!mounted ||
          identity != _identity ||
          sessionGeneration != state.api.sessionGeneration) {
        return;
      }
      setState(() {
        _info = fresh[0];
        _contract = fresh[1];
      });
      if (state.platform == 'GTS2') {
        await _loadPositionBaseline();
        final tick = await _gts2!.waitForFreshQuote();
        if (!mounted ||
            identity != _identity ||
            sessionGeneration != state.api.sessionGeneration) {
          return;
        }
        setState(() => _info = {..._info, ...tick});
      }
      final openingClock = _expiryClockMs(state.platform);
      final error =
          _blockedReason(_info) ??
          _validate(
            _info,
            nowMs: openingClock,
            expiryMs: _expiryMsAt(state.platform, openingClock),
          );
      if (error != null) throw StateError(error);
      checkCopy();
      final displayPrice = _mode == 0
          ? marketValue(_info[_direction == 0 ? 'ask' : 'bid'])
          : _price.text.trim();
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(state.t('confirm')),
          content: Text(
            [
              if (draft != null)
                state.t(
                  'copy_trading_manual_banner',
                  args: {
                    'name': draft.signal.providerName.isEmpty
                        ? '--'
                        : draft.signal.providerName,
                  },
                ),
              '${state.t(_direction == 0 ? 'long_position' : 'short_position')} $_symbol',
              '${state.t('lots')}: ${_lots.text}',
              '${state.t('price')}: $displayPrice',
              '${state.t('account')}: ${state.account['id']}',
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(state.t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(state.t('confirm')),
            ),
          ],
        ),
      );
      if (confirmed != true ||
          !mounted ||
          identity != _identity ||
          sessionGeneration != state.api.sessionGeneration) {
        return;
      }
      if (state.platform == 'MT5') {
        final finalInfo = await _readInfo();
        if (!mounted ||
            identity != _identity ||
            sessionGeneration != state.api.sessionGeneration) {
          return;
        }
        setState(() {
          _info = finalInfo[0];
          _contract = finalInfo[1];
        });
      }
      if (signalProvider) {
        final stillEligible = await _readSignalEligibility(state, _info);
        if (!mounted ||
            identity != _identity ||
            identity != _tradeContextIdentity(state)) {
          return;
        }
        if (!stillEligible) {
          setState(() => _canLead = _signalProvider = false);
          throw StateError(state.t('no_permission'));
        }
      }
      final submissionClock = _expiryClockMs(state.platform);
      checkCopy();
      final expiryMs = _expiryMsAt(state.platform, submissionClock);
      final finalGate =
          _blockedReason(_info) ??
          _validate(_info, nowMs: submissionClock, expiryMs: expiryMs);
      if (finalGate != null) throw StateError(finalGate);
      final digits = int.tryParse(textValue(_info['digits']));
      if (digits == null || digits < 0 || digits > 12) {
        throw StateError('报价精度尚未确认');
      }
      final latestPrice = marketNumber(_info[_direction == 0 ? 'ask' : 'bid']);
      if (latestPrice == null || latestPrice <= 0) throw StateError('最新报价不可用');
      final params = <String, dynamic>{
        'symbol': _symbol,
        'direction': _direction,
        'lots': _lots.text.trim(),
        'is_signal_provider': signalProvider ? 1 : 0,
        if (draft != null) 'copy_trading': draft.copyTrading,
        'price': _mode == 0
            ? latestPrice.toStringAsFixed(digits)
            : _price.text.trim(),
        if (_mode > 0) 'pending_type': _mode == 1 ? 0 : 1,
        if (_mode > 0) 'expire_time': expiryMs ~/ 1000,
        if (_useTp || _mode > 0) 'take_profit': _useTp ? _tp.text.trim() : '0',
        if (_useSl || _mode > 0) 'stop_loss': _useSl ? _sl.text.trim() : '0',
        if (_mode == 0 && _deviation.text.isNotEmpty)
          'max_deviation_points': parseTradeDeviationPoints(_deviation.text),
      };
      operationId = await _pendingTrades.reserve(operationKey, {
        'request': params,
        'created_at': created,
      });
      if (operationId == null) {
        if (mounted && identity == _identity) {
          setState(
            () => _restorePendingTrade(_pendingTrades.records[operationKey]),
          );
        }
        return;
      }
      _pendingRequest = params;
      if (!mounted ||
          identity != _identity ||
          origin?.isCurrent == false ||
          sessionGeneration != state.api.sessionGeneration) {
        await _pendingTrades.clear(operationKey, operationId);
        return;
      }
      // Persistence can take long enough for the manual follow window to end.
      try {
        checkCopy();
      } catch (_) {
        await _pendingTrades.clear(operationKey, operationId);
        rethrow;
      }
      setState(() => _unresolved = true);
      if (state.platform == 'GTS2' && _gts2 != null) {
        confirmation = Gts2WriteConfirmation(_gts2!.events);
      }
      submittedRequest = params;
      writeStarted = true;
      final result = asMap(
        await state.api.post(
          '/violet/api/transaction/orders/${_mode == 0 ? 'position' : 'pending'}',
          params,
        ),
      );
      if (draft != null) {
        draft.accepted();
        if (mounted &&
            identity == _identity &&
            identical(draft, _manualFollow)) {
          setState(() => _manualFollow = null);
        }
      }
      // 服务已受理的订单号必须先按发起账户保留，页面退出不能丢失查询凭据。
      final record = <String, dynamic>{
        'request': params,
        'response': result,
        'created_at': created,
        'operation_id': operationId,
      };
      await _pendingTrades.save(operationKey, operationId, record);
      if (resultHost != null) {
        final action = params.containsKey('pending_type') ? 'pending' : 'open';
        final symbol = textValue(params['symbol']);
        final departing =
            origin?.isCurrent == true &&
            origin?.isFirst == false &&
            const {'transaction', 'transaction2'}.contains(style);
        Gts2TradeSession? detached;
        if (departing && mounted && identity == _identity && _gts2 != null) {
          detached = _gts2!..removeListener(_tickChanged);
          _gts2 = null;
        }
        if (mounted && identity == _identity) {
          setState(() {
            _result = null;
          });
        }
        final owned = confirmation;
        confirmation = null;
        final task = resultHost.reconcile(
          state,
          identity,
          operationKey,
          record,
          collector: owned,
          session: detached,
          afterResult: (confirmed) {
            if (!mounted ||
                identity != _identity ||
                identity != _tradeContextIdentity(state)) {
              return;
            }
            setState(() {
              _unresolved = !confirmed;
              _result = confirmed ? null : state.t('gts2_order_result_unknown');
            });
          },
        );
        resultHost.returnAfter(state, identity, origin, style, action, symbol);
        await task;
        return;
      }
      if (!mounted || identity != _identity) return;
      setState(() {
        _unresolved = true;
      });
      await _confirmResult(identity, confirmation: confirmation);
    } catch (e) {
      if (resultHost != null &&
          writeStarted &&
          submittedRequest != null &&
          identity == _tradeContextIdentity(state)) {
        final request = submittedRequest;
        final action = request.containsKey('pending_type') ? 'pending' : 'open';
        final rejected =
            e is ApiException &&
            !e.outcomeUnknown &&
            !e.sessionExpired &&
            (e.code ?? 0) > 0 &&
            e.code != 150000;
        final kyc =
            e is ApiException && asMap(e.data)['operation'] == 'TRADING';
        if (!kyc) {
          resultHost.notice(
            state,
            identity,
            rejected ? 'fail' : 'unknown',
            action,
            request,
            detail: rejected ? '$e' : null,
          );
        }
        if (rejected && operationId != null) {
          await _pendingTrades.clear(operationKey, operationId);
        }
        if (!kyc) {
          resultHost.returnAfter(
            state,
            identity,
            origin,
            style,
            action,
            textValue(request['symbol']),
          );
          if (mounted && identity == _identity) {
            setState(() {
              _unresolved = !rejected;
              _result = rejected ? null : state.t('gts2_order_result_unknown');
            });
          }
          return;
        }
      }
      if (mounted && identity == _identity) {
        if (e is ApiException &&
            !e.outcomeUnknown &&
            const {
              140014,
              140008,
              140013,
              20019,
              20094,
              110014,
            }.contains(e.code)) {
          final view = asMap(e.data);
          if (view['operation'] == 'TRADING' && view['entry'] is Map) {
            if (operationId != null) {
              await _pendingTrades.clear(operationKey, operationId);
            }
            if (!mounted || identity != _tradeContextIdentity(state)) return;
            _verificationRequest++;
            setState(() {
              _unresolved = false;
              _result = null;
              _verification = {..._verification, 'trading': view};
            });
            await showFundingKycGuidance(
              context,
              view,
              request: const {'operation': 'TRADING'},
              offerContinue: true,
            );
            if (mounted && identity == _tradeContextIdentity(state)) {
              await _refreshTradeVerification();
            }
            return;
          }
        }
        if (copyError case final message?) showMessage(context, message);
        setState(() {
          if (e is ApiException &&
              !e.outcomeUnknown &&
              (e.code ?? 0) > 0 &&
              e.code != 150000) {
            _unresolved = false;
            if (operationId != null) {
              unawaited(_pendingTrades.clear(operationKey, operationId));
            }
          }
          _result = _unresolved ? '请求结果暂未确认，请查看仓位，勿重复下单。\n$e' : '$e';
        });
      }
    } finally {
      releasePending();
      confirmation?.close();
      if (mounted && identity == _identity) setState(() => _submitting = false);
    }
  }

  Future<void> _confirmResult(
    String identity, {
    Gts2WriteConfirmation? confirmation,
  }) async {
    final state = AppScope.of(context), operationKey = _tradeKey;
    final host = TradeResultScope._of(context);
    final operationId = PendingTradeStore.operationId(
      _pendingTrades.records[operationKey],
    );
    await _pendingTrades.load(operationKey);
    bool current() =>
        mounted &&
        identity == _identity &&
        identity == _tradeContextIdentity(state);
    if (!current()) return;
    final record = _pendingTrades.records[operationKey];
    if (record == null ||
        operationId == null ||
        PendingTradeStore.operationId(record) != operationId) {
      setState(() => _restorePendingTrade(record));
      return;
    }
    final initial = asMap(record['response']);
    final request = asMap(record['request']);
    Future<bool> clearConfirmed() async {
      final cleared = await _pendingTrades.clear(
        operationKey,
        operationId,
        expected: record,
      );
      if (!current()) return false;
      if (!cleared) {
        setState(
          () => _restorePendingTrade(_pendingTrades.records[operationKey]),
        );
      }
      return cleared;
    }

    if (host != null &&
        confirmation == null &&
        !request.containsKey('_action') &&
        initial.isNotEmpty) {
      await host.reconcile(
        state,
        identity,
        operationKey,
        record,
        afterResult: (confirmed) {
          if (!mounted || identity != _identity) return;
          setState(() {
            _unresolved = !confirmed;
            _result = confirmed ? null : state.t('gts2_order_result_unknown');
          });
        },
      );
      return;
    }
    if ([
      'updateTpsl',
      'editPending',
      'cancelPending',
      'batchClose',
      'batchCancel',
    ].contains(request['_action'])) {
      if (!mounted) return;
      await openLink(context, '/positionmanager2');
      return;
    }
    if (initial.isEmpty) {
      setState(() => _restorePendingTrade(record));
      return;
    }
    if (state.platform == 'GTS2') {
      final collector =
          confirmation ??
          (_gts2 == null ? null : Gts2WriteConfirmation(_gts2!.events));
      try {
        await _confirmGts2Result(initial, identity, clearConfirmed, collector);
      } finally {
        if (confirmation == null) collector?.close();
      }
      return;
    }
    if (request.containsKey('pending_type')) {
      // MT5 源协议挂单 code=0 即命令成功，不查询尚未触发的成交。
      if (await clearConfirmed()) {
        setState(() {
          _unresolved = false;
          _result =
              '${state.t('pending_orders')}${state.t('success')}\n${state.t('order_number')}: ${initial['order_id'] ?? '--'}';
        });
      }
      return;
    }
    var result = Map<String, dynamic>.from(initial),
        status = textValue(initial['status']);
    if (status == '2') {
      if (!await clearConfirmed()) return;
      setState(() {
        _result = textValue(
          initial['business_error_msg'] ?? initial['description'],
          '交易被拒绝',
        );
        _unresolved = false;
      });
      return;
    }
    for (var attempt = 0; attempt < 15; attempt++) {
      if (!mounted || identity != _identity) return;
      if (status == '0' && result['trader_id'] != null) {
        result = asMap(
          await state.api.get(
            '/violet/api/transaction/orders/status',
            query: {
              'id': textValue(result['trader_id']),
              if (request['_action'] == 'closeOut')
                'position_id': request['position_id'],
            },
          ),
        );
        status = textValue(result['status']);
        if (status == '2') {
          if (!await clearConfirmed()) return;
          setState(() {
            _result = textValue(
              result['business_error_msg'] ?? result['description'],
              '交易被拒绝',
            );
            _unresolved = false;
          });
          return;
        }
      }
      if (status == '1' && result['order_id'] != null) {
        final deal = asMap(
          await state.api.get(
            '/violet/api/transaction/orders/deal',
            query: {
              'order_id': result['order_id'],
              'from_time': initial['current_time'] ?? 0,
              if (attempt > 0) 'direct': 1,
            },
          ),
        );
        if (deal['success'] == true) {
          if (!await clearConfirmed()) return;
          setState(() {
            _result =
                '${state.t(request['_action'] == 'closeOut' ? 'close_success' : 'trade_result.open_success')}\n${state.t('order_number')}: ${result['order_id']}\n${marketValue(asMap(deal['order_info'])['price'] ?? asMap(deal['order_info'])['open_price'])}';
            _unresolved = false;
          });
          await state.refreshUser();
          return;
        }
      }
      if (!['0', '1'].contains(status)) break;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (mounted && identity == _identity) {
      setState(() => _result = '请求已受理，成交结果暂未确认。请查询结果或查看仓位，勿重复下单。');
    }
  }

  Future<void> _confirmGts2Result(
    Map<String, dynamic> initial,
    String identity,
    Future<bool> Function() clearConfirmed,
    Gts2WriteConfirmation? confirmation,
  ) async {
    final state = AppScope.of(context);
    final request = _pendingRequest ?? const <String, dynamic>{};
    final id = textValue(initial['order_id']);
    final pending = request.containsKey('pending_type');
    bool current() =>
        mounted &&
        identity == _identity &&
        identity == _tradeContextIdentity(state);
    if (!RegExp(r'^[1-9]\d*$').hasMatch(id)) {
      if (current()) {
        setState(() => _result = '请求结果尚未确认，未取得可查询的订单号。请查看仓位，勿重复下单。');
      }
      return;
    }
    for (var round = 0; round < 15 && current(); round++) {
      Future<Gts2WriteOutcome?> read() async {
        try {
          return await _readGts2WriteRound(
            state,
            request,
            initial,
            current,
            direct: round > 0,
            collector: confirmation,
          );
        } catch (error) {
          if (error is ApiException && error.sessionExpired) rethrow;
          return null;
        }
      }

      final result = await read();
      if (!current()) return;
      if (result == null) {
        if (round < 14) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        continue;
      }
      if (!await clearConfirmed()) return;
      setState(() {
        _result = result.success
            ? pending
                  ? '挂单已确认\n${state.t('order_number')}: $id'
                  : '${state.t(request['_action'] == 'closeOut' ? 'close_success' : 'trade_result.open_success')}\n${state.t('order_number')}: $id\n${marketValue(result.data['open_price'] ?? result.data['price'] ?? asMap(result.data['price_pair'])['left'])}'
            : result.message ?? (pending ? '挂单已取消、过期或被拒绝' : '交易未成交');
        _unresolved = false;
      });
      if (result.success && !pending) {
        await state.refreshUser().catchError((_) {});
        if (current()) await _loadPositionBaseline();
      }
      return;
    }
    if (current()) {
      setState(
        () => _result = pending
            ? '挂单 $id 的服务端状态尚未确认，请查询结果或查看挂单列表，勿重复提交。'
            : '订单 $id 已受理，成交结果尚未确认。请继续查询或查看仓位，勿重复下单。',
      );
    }
  }

  bool get _tradeSurface => widget.style.startsWith('trade');
  bool get _roundedTrade => widget.style == 'trade1';

  Color _directionColor(int direction) {
    if (widget.style == 'trade1' || widget.style == 'trade3') {
      return direction == 0
          ? const Color(0xffff5177)
          : Color(widget.style == 'trade1' ? 0xff00c9a7 : 0xff00c2b8);
    }
    return marketTone(context, direction == 0 ? 1 : -1);
  }

  Widget _directionSelector() {
    final app = AppScope.of(context);
    final directions = _tradeSurface ? [0, 1] : [1, 0];
    final background = configuredColor(context, 'var(--color-bg-card)');
    final radius = _roundedTrade
        ? 100.0
        : widget.style == 'trade3'
        ? 4.0
        : 8.0;
    final minHeight = _tradeSurface ? 56.0 : 58.0;
    final quoteStyle = TextStyle(
      fontSize: _roundedTrade ? 17 : 16,
      fontWeight: FontWeight.w600,
    );
    const badgeStyle = TextStyle(fontSize: 11);
    const directionStyle = TextStyle(fontSize: 12);
    String label(int direction) =>
        app.t(direction == 0 ? 'long_position' : 'short_position');
    String quote(int direction) =>
        marketValue(_info[direction == 0 ? 'ask' : 'bid']);
    final spread = marketValue(_info['price_spread'] ?? _info['spread']);

    double textWidth(String value, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(
          text: value,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        maxLines: 1,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    Widget card(int direction) {
      final selected = _direction == direction;
      return Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          key: ValueKey('trade-direction-$direction'),
          borderRadius: BorderRadius.circular(radius),
          onTap: _submitting
              ? null
              : () => setState(() {
                  final changed = _direction != direction;
                  _direction = direction;
                  _directionChosen = true;
                  if (changed) _setPendingDefault();
                }),
          child: Container(
            constraints: BoxConstraints(minHeight: minHeight),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? _directionColor(direction) : background,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label(direction),
                    textAlign: TextAlign.center,
                    style: directionStyle.copyWith(
                      color: selected
                          ? Colors.white
                          : configuredColor(context, 'var(--color-text-3)'),
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      quote(direction),
                      maxLines: 1,
                      style: quoteStyle.copyWith(
                        color: selected ? Colors.white : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final badge = IgnorePointer(
      child: Container(
        key: const ValueKey('trade-direction-spread'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          border: Border.all(color: Theme.of(context).dividerColor),
          borderRadius: BorderRadius.circular(_roundedTrade ? 20 : 6),
        ),
        child: Text(spread, style: badgeStyle),
      ),
    );

    return LayoutBuilder(
      key: ValueKey('trade-directions-${widget.style}'),
      builder: (context, limits) {
        final numberWidth = directions
            .map((direction) => textWidth(quote(direction), quoteStyle))
            .reduce(math.max);
        final labelWidth = directions
            .map((direction) => textWidth(label(direction), directionStyle))
            .reduce(math.max);
        final contentWidth = math.max(numberWidth, labelWidth);
        const separation = 8.0;
        final cardWidth = (limits.maxWidth - separation) / 2;
        if (contentWidth + 8 > cardWidth) {
          return Column(
            spacing: 4,
            children: [card(directions.first), badge, card(directions.last)],
          );
        }
        final sideBySide = IntrinsicHeight(
          child: Row(
            spacing: separation,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final direction in directions)
                Expanded(child: card(direction)),
            ],
          ),
        );
        final badgeWidth = textWidth(spread, badgeStyle) + 18;
        if (contentWidth + badgeWidth > cardWidth) {
          return Column(spacing: 4, children: [sideBySide, badge]);
        }
        return Stack(
          alignment: Alignment.center,
          children: [sideBySide, badge],
        );
      },
    );
  }

  Future<void> _chooseOrderType() async {
    if (_submitting) return;
    final app = AppScope.of(context), identity = _identity;
    final confirmedDraft = widget.style == 'transaction2';
    var draft = _mode;
    final modes = [
      'market_price_order',
      'limit_price_order',
      'stop_loss_other_order',
    ];
    final descriptions = [
      'market_order_tip_desc',
      'limit_order_tip_desc',
      'stop_order_tip_desc',
    ];
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, update) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height - 24,
            ),
            child: SizedBox(
              height: confirmedDraft ? 480 : 380,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
                    child: Text(
                      app.t('delegate_type'),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          for (var i = 0; i < modes.length; i++)
                            ListTile(
                              key: ValueKey('trade-order-type-$i'),
                              title: Text(
                                app.t(modes[i]),
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              subtitle: Text(
                                app.t(descriptions[i]),
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: draft == i
                                  ? Icon(
                                      confirmedDraft
                                          ? Icons.check_circle
                                          : Icons.check,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.primary,
                                      size: 20,
                                    )
                                  : null,
                              onTap: () => confirmedDraft
                                  ? update(() => draft = i)
                                  : Navigator.pop(sheet, i),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (confirmedDraft)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextButton(
                              style: TextButton.styleFrom(
                                backgroundColor: configuredColor(
                                  context,
                                  'var(--color-bg-2)',
                                ),
                                foregroundColor: Theme.of(
                                  context,
                                ).colorScheme.onSurface,
                                minimumSize: const Size(0, 48),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: () => Navigator.pop(sheet),
                              child: Text(app.t('cancel')),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              key: const ValueKey('trade-order-type-confirm'),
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
      ),
    );
    if (selected != null &&
        selected != _mode &&
        mounted &&
        identity == _identity &&
        !_submitting) {
      setState(() {
        if (_mode == 0 && selected != 0) _expiryPreset = 'week';
        _mode = selected;
        _setPendingDefault();
      });
    }
  }

  Widget _typeSelector() {
    final app = AppScope.of(context);
    final types = [
      'market_price_order',
      'limit_price_order',
      'stop_loss_other_order',
    ];
    return Material(
      color: configuredColor(context, 'var(--color-bg-card)'),
      borderRadius: BorderRadius.circular(_roundedTrade ? 100 : 8),
      child: InkWell(
        key: const ValueKey('trade-order-type'),
        onTap: _submitting ? null : _chooseOrderType,
        borderRadius: BorderRadius.circular(_roundedTrade ? 100 : 8),
        child: SizedBox(
          height: 42,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                if (!_tradeSurface) ...[
                  Text(
                    app.t('type'),
                    style: TextStyle(
                      fontSize: 12,
                      color: configuredColor(context, 'var(--color-text-2)'),
                    ),
                  ),
                  const Spacer(),
                ],
                Text(
                  app.t(types[_mode]),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (_tradeSurface) const Spacer() else const SizedBox(width: 8),
                const Icon(Icons.keyboard_arrow_down, size: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _stepInput(
    TextEditingController controller,
    dynamic rawStep,
    int sign, {
    double? min,
    double? max,
  }) {
    if (_submitting) return;
    if (identical(controller, _lots) && widget.style == 'transaction2') {
      final stride = _R.parse(rawStep);
      if (stride == null || !stride.positive) return;
      final value = _R.parse(controller.text) ?? _R.zero;
      final next = sign > 0 ? value.plus(stride) : value.minus(stride);
      final text = next.fixed(
        math.max(
          _decimalScale(rawStep, maxDigits: 18),
          _decimalScale(_info['min_lot'], maxDigits: 18),
        ),
      );
      if (!validTradeVolume(text, _info['min_lot'], _volumeMaximum, rawStep)) {
        return;
      }
      setState(() => controller.text = text);
      _rememberLots(text);
      return;
    }
    final step = marketNumber(rawStep);
    if (step == null || step <= 0) return;
    final value = marketNumber(controller.text) ?? 0;
    final next = value + sign * step;
    if ((min != null && next < min) || (max != null && next > max)) return;
    setState(
      () => controller.text = next.toStringAsFixed(_decimalScale(rawStep)),
    );
  }

  Object? get _volumeMaximum {
    final regular = _info['max_lot'];
    if (widget.style != 'transaction2' ||
        !_signalProvider ||
        AppScope.of(context).platform != 'MT5') {
      return regular;
    }
    final rawSignalMax = asMap(
      _info['signal_provider_take_profit_stop_loss_ratio'],
    )['max_lots'];
    final signalMax = _R.parse(rawSignalMax), regularMax = _R.parse(regular);
    if (signalMax == null || !signalMax.positive) return regular;
    return regularMax != null && regularMax.compareTo(signalMax) <= 0
        ? regular
        : rawSignalMax;
  }

  Widget _stepper(
    TextEditingController controller,
    String label,
    dynamic step, {
    bool lots = false,
    TradeEditBand? band,
  }) {
    final modern = widget.style == 'transaction2';
    final minimum = lots ? marketNumber(_info['min_lot']) : band?.min ?? 0.0;
    final maximum = lots ? marketNumber(_volumeMaximum) : band?.max;
    final value = marketNumber(controller.text);
    final invalid =
        lots &&
        value != null &&
        !validTradeVolume(
          controller.text,
          _info['min_lot'],
          _volumeMaximum,
          _info['step_lot'],
        );
    Widget action(int sign) => SizedBox(
      width: 30,
      height: 40,
      child: IconButton(
        key: ValueKey(
          'trade-${lots ? 'lots' : label}-${sign > 0 ? 'plus' : 'minus'}',
        ),
        padding: EdgeInsets.zero,
        iconSize: 18,
        onPressed:
            _submitting ||
                marketNumber(step) == null ||
                (sign < 0 &&
                    value != null &&
                    minimum != null &&
                    value <= minimum) ||
                (sign > 0 &&
                    value != null &&
                    maximum != null &&
                    value >= maximum)
            ? null
            : () => _stepInput(
                controller,
                step,
                sign,
                min: minimum,
                max: maximum,
              ),
        icon: Icon(
          sign > 0 ? Icons.add_circle_outline : Icons.remove_circle_outline,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!modern)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
        Container(
          key: lots ? ValueKey('trade-quantity-${widget.style}') : null,
          height: 45,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: configuredColor(context, 'var(--color-bg-2)'),
            borderRadius: BorderRadius.circular(_roundedTrade ? 24 : 8),
            border: invalid
                ? Border.all(color: Theme.of(context).colorScheme.error)
                : null,
          ),
          child: Row(
            children: [
              if (modern)
                SizedBox(
                  width: 88,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      color: configuredColor(context, 'var(--color-text-2)'),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (!modern) action(-1),
              Expanded(
                child: TextField(
                  key: ValueKey(
                    identical(controller, _lots)
                        ? 'trade-lots-input'
                        : identical(controller, _price)
                        ? 'trade-price-input'
                        : identical(controller, _tp)
                        ? 'trade-tp-input'
                        : 'trade-sl-input',
                  ),
                  controller: controller,
                  enabled: !_submitting,
                  textAlign: modern ? TextAlign.left : TextAlign.center,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (value) {
                    if (lots) _rememberLots(value);
                    setState(() {});
                  },
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    hintText: lots
                        ? modern
                              ? '${AppScope.of(context).t('please_input')} $label'
                              : label
                        : AppScope.of(context).t('no_setting'),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    isDense: true,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              if (modern) action(-1),
              action(1),
            ],
          ),
        ),
        if (invalid)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${AppScope.of(context).t('step_check')} $step',
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 11,
              ),
            ),
          ),
      ],
    );
  }

  TradeEditPreview _orderPreview() {
    final app = AppScope.of(context);
    return buildPositionEditPreview(
      platform: app.platform,
      order: {
        'direction': _direction,
        'pending_type': _mode,
        'open_price': _info[_direction == 0 ? 'ask' : 'bid'],
        'lots': _lots.text,
      },
      detail: {..._contract, ..._info},
      quote: _info,
      pending: _mode != 0,
      pendingPrice: _price.text,
      takeProfit: _useTp ? _tp.text : null,
      stopLoss: _useSl ? _sl.text : null,
      accountCurrency: textValue(app.account['currency']),
      fxQuotes: _fxQuotes,
      nowMs: _expiryClockMs(app.platform),
    );
  }

  void _setPendingDefault() {
    if (widget.style != 'transaction2') return;
    _price.text = _mode == 0 ? '' : _orderPreview().pending?.suggested ?? '';
  }

  void _toggleOrderStop(bool takeProfit, bool enabled) {
    setState(() {
      if (takeProfit) {
        _useTp = enabled;
      } else {
        _useSl = enabled;
      }
      if (widget.style != 'transaction2') return;
      final input = takeProfit ? _tp : _sl;
      if (!enabled) {
        input.clear();
      } else if ((marketNumber(input.text) ?? 0) <= 0) {
        final preview = _orderPreview();
        final band = takeProfit ? preview.takeProfit : preview.stopLoss;
        input.text = band?.suggested ?? '';
      }
    });
  }

  String? _priceStep(TradeEditBand? band) {
    final unit = _info['point'] ?? _info['pips'];
    if (unit != null) return '$unit';
    final digits = band?.digits;
    if (digits == null) return null;
    return digits == 0 ? '1' : '0.${'0' * (digits - 1)}1';
  }

  Widget _quantitySelector() {
    final app = AppScope.of(context);
    final values = _info['lots_list'] is List
        ? _info['lots_list'] as List
        : const [];
    final inline = widget.style == 'trade2';
    var label = app.t('lots');
    final category = textValue(
      _info['symbol_group'] ?? _info['category'],
    ).trim().toLowerCase();
    if (widget.style == 'transaction2' &&
        (category == 'crypto' || category == '4')) {
      final name = textValue(_info['name'], _symbol);
      final base = textValue(
        _info['currency_base'] ?? _info['baseCurrency'],
      ).trim();
      final unit = base.isNotEmpty
          ? base
          : name.replaceFirst(RegExp(r'(USDT|USD)$', caseSensitive: false), '');
      label = unit.isEmpty ? app.t('count') : '${app.t('count')}($unit)';
    }
    final range =
        '${marketValue(_info['min_lot'])} - ${marketValue(_volumeMaximum)}';
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (inline)
          Row(
            children: [
              Text(app.t('count'), style: const TextStyle(fontSize: 14)),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  range,
                  style: TextStyle(
                    fontSize: 11,
                    color: configuredColor(context, 'var(--color-text-3)'),
                  ),
                ),
              ),
              SizedBox(
                width: 80,
                child: TextField(
                  key: const ValueKey('trade-quantity-trade2'),
                  controller: _lots,
                  enabled: !_submitting,
                  textAlign: TextAlign.right,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                  ),
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              Text(app.t('lots'), style: const TextStyle(fontSize: 14)),
            ],
          )
        else
          _stepper(_lots, label, _info['step_lot'], lots: true),
        if (!inline)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              range,
              textAlign: _roundedTrade ? TextAlign.right : TextAlign.left,
              style: TextStyle(
                fontSize: 11,
                color: configuredColor(context, 'var(--color-text-3)'),
              ),
            ),
          ),
        if (values.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                for (var index = 0; index < values.length; index++)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: index == values.length - 1 ? 0 : 8,
                      ),
                      child: InkWell(
                        key: ValueKey('trade-lots-preset-${values[index]}'),
                        onTap: _submitting
                            ? null
                            : () {
                                final value = '${values[index]}';
                                setState(() => _lots.text = value);
                                _rememberLots(value);
                              },
                        child: _roundedTrade
                            ? Column(
                                children: [
                                  Container(
                                    height: 18,
                                    width: 18,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color:
                                          marketNumber(_lots.text) ==
                                              marketNumber(values[index])
                                          ? const Color(0xff1d1e21)
                                          : configuredColor(
                                              context,
                                              'var(--color-bg-card)',
                                            ),
                                      border: Border.all(
                                        color:
                                            marketNumber(_lots.text) ==
                                                marketNumber(values[index])
                                            ? const Color(0xffe6e6e6)
                                            : const Color(0xffd9d9d9),
                                        width:
                                            marketNumber(_lots.text) ==
                                                marketNumber(values[index])
                                            ? 4
                                            : 5,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${values[index]}',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ],
                              )
                            : Container(
                                height: 30,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: configuredColor(
                                    context,
                                    'var(--color-bg-card)',
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                  border:
                                      marketNumber(_lots.text) ==
                                          marketNumber(values[index])
                                      ? Border.all(
                                          color:
                                              widget.style == 'trade2' ||
                                                  widget.style == 'trade3'
                                              ? const Color(0xfff68d04)
                                              : Theme.of(
                                                  context,
                                                ).colorScheme.primary,
                                        )
                                      : null,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '${values[index]}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color:
                                          marketNumber(_lots.text) ==
                                              marketNumber(values[index])
                                          ? (widget.style == 'trade2' ||
                                                    widget.style == 'trade3'
                                                ? const Color(0xfff68d04)
                                                : Theme.of(
                                                    context,
                                                  ).colorScheme.primary)
                                          : configuredColor(
                                              context,
                                              'var(--color-text-2)',
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
    return inline
        ? Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: configuredColor(context, 'var(--color-bg-card)'),
              borderRadius: BorderRadius.circular(6),
            ),
            child: body,
          )
        : body;
  }

  Future<void> _showTradeExplanation(bool margin) async {
    final app = AppScope.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                app.t(margin ? 'margin_level' : 'take_profit_and_stop_loss'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 20),
              for (final key
                  in margin
                      ? [
                          'margin_level_tips',
                          'margin_level_answer_second',
                          'margin_level_answer_third',
                        ]
                      : [
                          'take_profit_and_stop_loss_tip_1',
                          'take_profit_and_stop_loss_tip_2',
                        ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    app.t(key),
                    style: const TextStyle(fontSize: 14, height: 1.5),
                  ),
                ),
              FilledButton(
                onPressed: () => Navigator.pop(sheet),
                child: Text(app.t('i_know')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  ({TradeEditBand tp, TradeEditBand sl})? _mt5SignalStops(
    Map<String, dynamic> info,
  ) {
    final ratios = asMap(info['signal_provider_take_profit_stop_loss_ratio']);
    final tpRatio = _R.parse(ratios['take_profit_ratio']);
    final slRatio = _R.parse(ratios['stop_loss_ratio']);
    final bid = _R.parse(info['bid']), ask = _R.parse(info['ask']);
    final point = _R.parse(info['point']), pips = _R.parse(info['pips']);
    final digits = int.tryParse(textValue(info['digits']));
    if (tpRatio == null ||
        slRatio == null ||
        bid == null ||
        ask == null ||
        point == null ||
        !point.positive ||
        pips == null ||
        digits == null ||
        digits < 0 ||
        digits > 12) {
      return null;
    }
    final pending = _mode == 0 ? null : _R.parse(_price.text);
    final bidBase = pending?.positive == true ? pending! : bid;
    final askBase = pending?.positive == true ? pending! : ask;
    final lowerMin = bidBase.minus(pips).minus(point.times(slRatio)).max(point);
    final lowerMax = bidBase.minus(pips).max(point).minus(point);
    TradeEditBand range(_R low, _R high) => (
      text: '${low.fixed(digits)} – ${high.fixed(digits)}',
      suggested: low.fixed(digits),
      min: low.toDouble(),
      max: high.toDouble(),
      digits: digits,
    );
    if (_direction == 0) {
      return (
        tp: range(
          askBase.plus(pips).plus(point),
          askBase.plus(pips).plus(point.times(tpRatio)),
        ),
        sl: range(lowerMin, lowerMax),
      );
    }
    return (
      tp: range(lowerMin, lowerMax),
      sl: range(
        bidBase.plus(pips).plus(point),
        askBase.plus(pips).plus(point.times(slRatio)),
      ),
    );
  }

  void _toggleSignalProvider(bool enabled) {
    setState(() {
      _signalProvider = enabled;
      if (!enabled) return;
      _useTp = _useSl = true;
      final app = AppScope.of(context);
      final signalBands = app.platform == 'MT5' ? _mt5SignalStops(_info) : null;
      final preview = buildPositionEditPreview(
        platform: app.platform,
        order: {'direction': _direction, 'pending_type': _mode},
        detail: {..._contract, ..._info},
        quote: _info,
        pending: _mode != 0,
        pendingPrice: _price.text,
        takeProfit: null,
        stopLoss: null,
        accountCurrency: textValue(app.account['currency']),
        fxQuotes: _fxQuotes,
        nowMs: _expiryClockMs(app.platform),
      );
      if (_tp.text.isEmpty || _tp.text == '0') {
        _tp.text =
            signalBands?.tp.suggested ?? preview.takeProfit?.suggested ?? '';
      }
      if (_sl.text.isEmpty || _sl.text == '0') {
        _sl.text =
            signalBands?.sl.suggested ?? preview.stopLoss?.suggested ?? '';
      }
    });
  }

  Widget _tpslSelector(TradeEditPreview? preview) {
    final app = AppScope.of(context);
    final signalBands = _signalProvider && app.platform == 'MT5'
        ? _mt5SignalStops(_info)
        : null;
    final body = Column(
      children: [
        if (!_tradeSurface)
          Row(
            children: [
              Expanded(
                child: Text(
                  app.t('position_manager.pm_set_tpsl_title'),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              IconButton(
                key: const ValueKey('trade-tpsl-explanation'),
                onPressed: () => _showTradeExplanation(false),
                icon: const Icon(Icons.help_outline, size: 16),
              ),
            ],
          ),
        if (_canLead && _manualFollow == null)
          SwitchListTile(
            key: const ValueKey('trade-signal-provider'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _signalProvider,
            onChanged: _submitting ? null : _toggleSignalProvider,
            title: Text(app.t('bring_single')),
          ),
        for (final tp in [true, false]) ...[
          Row(
            children: [
              if (_tradeSurface)
                SizedBox(
                  width: 28,
                  height: 36,
                  child: Checkbox(
                    value: tp ? _useTp : _useSl,
                    onChanged: _submitting || _signalProvider
                        ? null
                        : (value) => _toggleOrderStop(tp, value ?? false),
                  ),
                )
              else
                SizedBox(
                  width: 38,
                  height: 36,
                  child: Transform.scale(
                    scale: .65,
                    child: Switch(
                      value: tp ? _useTp : _useSl,
                      onChanged: _submitting || _signalProvider
                          ? null
                          : (value) => _toggleOrderStop(tp, value),
                    ),
                  ),
                ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${app.t(tp ? 'take_profit' : 'stop_loss')} (${tp ? 'TP' : 'SL'})',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              if (_tradeSurface)
                IconButton(
                  onPressed: () => _showTradeExplanation(false),
                  icon: const Icon(Icons.help_outline, size: 14),
                ),
            ],
          ),
          if (tp ? _useTp : _useSl) ...[
            _stepper(
              tp ? _tp : _sl,
              app.t(tp ? 'take_profit' : 'stop_loss'),
              _priceStep(tp ? preview?.takeProfit : preview?.stopLoss),
              band: signalBands == null
                  ? (tp ? preview?.takeProfit : preview?.stopLoss)
                  : null,
            ),
            if (preview != null) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    '${app.t('reference_exchange_range')} ${(tp ? (signalBands?.tp ?? preview.takeProfit) : (signalBands?.sl ?? preview.stopLoss))?.text ?? '--'}',
                    key: ValueKey(tp ? 'trade-tp-range' : 'trade-sl-range'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(
                    '${app.t('position_manager.pm_estimated_pnl')} ${(tp ? preview.takeProfitPnl : preview.stopLossPnl) ?? '--'}',
                    key: ValueKey(tp ? 'trade-tp-pnl' : 'trade-sl-pnl'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ],
          ],
          if (signalBands != null && preview == null)
            Text(
              (tp ? signalBands.tp : signalBands.sl).text,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ],
    );
    return widget.style == 'trade2' || widget.style == 'trade3'
        ? Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: configuredColor(context, 'var(--color-bg-card)'),
              borderRadius: BorderRadius.circular(6),
            ),
            child: body,
          )
        : body;
  }

  Widget _accountPreview(double? margin) {
    final app = AppScope.of(context);
    final facts = app.platform == 'GTS2'
        ? asMap(_gts2?.metrics)
        : Mt5AccountMetricsScope.of(context) ?? app.account;
    Widget row(
      String key,
      String value, {
      bool deposit = false,
      bool explain = false,
    }) => Row(
      children: [
        Text(
          app.t(key),
          style: TextStyle(
            fontSize: 12,
            color: configuredColor(context, 'var(--color-text-2)'),
          ),
        ),
        const Spacer(),
        Text(app.loggedIn ? value : '--', style: const TextStyle(fontSize: 14)),
        if (deposit && app.loggedIn)
          SizedBox(
            height: 28,
            width: 28,
            child: IconButton(
              padding: EdgeInsets.zero,
              onPressed: () => openLink(context, '/mine/wallet/diposit'),
              icon: Icon(
                Icons.add_circle,
                size: 16,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        if (explain)
          SizedBox(
            height: 28,
            width: 28,
            child: IconButton(
              key: const ValueKey('trade-margin-explanation'),
              padding: EdgeInsets.zero,
              onPressed: () => _showTradeExplanation(true),
              icon: const Icon(Icons.info_outline, size: 14),
            ),
          ),
      ],
    );
    return Column(
      children: [
        row('free_margin', marketValue(facts['margin_free']), deposit: true),
        const SizedBox(height: 8),
        row('margin_deposit', margin?.toStringAsFixed(2) ?? '--'),
        const SizedBox(height: 8),
        row('margin_level', marketValue(facts['margin_level']), explain: true),
      ],
    );
  }

  Widget _submitControl(String? blocked) {
    final app = AppScope.of(context);
    final access = _tradeAccessIssue(app);
    final guideAccess = blocked != null && blocked == access?.message;
    return FilledButton(
      key: ValueKey('trade-submit-${widget.style}'),
      style: FilledButton.styleFrom(
        backgroundColor: _directionColor(_direction),
        minimumSize: const Size(double.infinity, 48),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            _roundedTrade
                ? 24
                : widget.style == 'trade3'
                ? 4
                : 8,
          ),
        ),
      ),
      onPressed:
          _loading ||
              _submitting ||
              _switchingAccount ||
              _unresolved ||
              (app.loggedIn && blocked != null && !guideAccess)
          ? null
          : guideAccess
          ? () => _showTradeAccess(access!.kind)
          : _submit,
      child: _submitting
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(
              app.loggedIn
                  ? app.t(switch (_direction) {
                      0 => 'long_position',
                      1 => 'short_position',
                      _ => 'direction',
                    })
                  : app.t('please_pre_login'),
            ),
    );
  }

  Future<void> _chooseSymbol() async {
    if (_submitting || _switchingAccount) return;
    final identity = _identity;
    final symbol = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      clipBehavior: Clip.antiAlias,
      backgroundColor: configuredColor(context, 'var(--color-bg)'),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .8,
        child: MarketSearchPage(
          modern: false,
          onSelectSymbol: (symbol) => Navigator.pop(sheet, symbol),
        ),
      ),
    );
    if (!mounted ||
        !context.mounted ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        identity != _tradeContextIdentity(AppScope.of(context)) ||
        symbol == null ||
        symbol.isEmpty ||
        symbol == _symbol ||
        _submitting ||
        _switchingAccount) {
      return;
    }
    _gts2?.close();
    _stopMt5Trade();
    _symbol = symbol;
    _info = {};
    _contract = {};
    _fxQuotes = [];
    _resetSymbolInputs();
    await _load();
  }

  Future<void> _chooseAccount() async {
    if (_submitting || _switchingAccount) return;
    final app = AppScope.of(context);
    if (!app.loggedIn) {
      await openLink(context, '/mine/login');
      return;
    }
    final identity = _identity;
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: configuredColor(context, 'var(--color-bg-card)'),
      builder: (sheet) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * .8,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      app.t('account_switching'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(sheet);
                      openLink(context, '/mine/account');
                    },
                    child: Text(app.t('manage')),
                  ),
                ],
              ),
              for (final account in app.accounts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    tileColor: configuredColor(sheet, 'var(--color-bg)'),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    leading: S86Image(
                      'assets/images/profile/account_${switch (textValue(account['type'])) {
                        '0' || '4' => '0',
                        '1' => '1.native',
                        _ => '3.native',
                      }}.svg',
                      width: 32,
                      height: 32,
                    ),
                    title: Text(
                      '${_tradeAccountLabel(app, account)} (${account['id']})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Icon(
                      _isTradeAccountCurrent(app, account)
                          ? Icons.check_circle
                          : Icons.circle_outlined,
                      color: _isTradeAccountCurrent(app, account)
                          ? Theme.of(sheet).colorScheme.primary
                          : Theme.of(sheet).disabledColor,
                      size: 18,
                    ),
                    onTap: () => Navigator.pop(
                      sheet,
                      _isTradeAccountCurrent(app, account) ? null : account,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null ||
        !mounted ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        identity != _tradeContextIdentity(AppScope.of(context)) ||
        _submitting ||
        _switchingAccount) {
      return;
    }
    setState(() => _switchingAccount = true);
    try {
      await app.switchAccount(selected);
    } catch (error) {
      if (mounted && (ModalRoute.isCurrentOf(context) ?? true)) {
        showMessage(context, '$error');
      }
    } finally {
      if (mounted) setState(() => _switchingAccount = false);
    }
  }

  Future<void> _openChart() async {
    if (_symbol.isEmpty || _submitting || _switchingAccount) return;
    final current = ModalRoute.of(context);
    final args = asMap(current?.settings.arguments);
    final source = textValue(args['sourceTradeRouteName']);
    final detailSource = RegExp(r'^/?market2?/detail/?$');
    final chart = widget.style == 'transaction2'
        ? '/market2/detail'
        : '/market/detail';
    if (!_tradeSurface && detailSource.hasMatch(source)) {
      final previousRoute = TradeResultScope._of(context)?.widget.previousRoute;
      if (current != null &&
          previousRoute != null &&
          !detailSource.hasMatch(previousRoute(current)?.settings.name ?? '')) {
        await Navigator.of(context).pushReplacementNamed<void, void>(
          chart,
          arguments: {'symbol': _symbol},
        );
        return;
      }
      if (await Navigator.maybePop(context)) return;
      if (!mounted) return;
    }
    await openLink(
      context,
      chart,
      params: {
        'symbol': _symbol,
        if (_tradeSurface ||
            RegExp(r'^/?(?:trade[1-3]?|positionmanager2?)/?$').hasMatch(source))
          'sourceTradeRouteName': _tradeSurface ? widget.style : source,
      },
    );
  }

  PreferredSizeWidget _tradeHeader(AppState app, ThemeData theme) {
    final modern = widget.style == 'transaction2';
    final iconHeader = widget.style == 'trade2';
    final dark = theme.brightness == Brightness.dark;
    final busy = _submitting || _switchingAccount;
    final name = textValue(_info['name']).trim();
    final code = name.isEmpty || name == '--' ? _symbol : name;
    final heading = Text(
      code.isEmpty ? app.t('menus.trade') : code,
      style: TextStyle(
        fontSize: _tradeSurface ? (iconHeader ? 16 : 18) : 20,
        fontWeight: FontWeight.w700,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final detail = IconButton(
      key: const ValueKey('trade-chart'),
      tooltip: app.t('chart'),
      onPressed: busy || _symbol.isEmpty ? null : _openChart,
      icon: S86Image(
        'assets/images/trade/product_detail${dark ? '_dark' : ''}.native.svg',
        width: 24,
        height: 24,
      ),
    );
    final group = textValue(_info['symbol_group'] ?? _info['category']);
    final forex = group.toLowerCase() == 'forex';
    final icon = forex
        ? textValue(_info['currency_base_icon'] ?? _info['currencyBaseIcon'])
        : textValue(_info['icon']);
    final badge = forex
        ? textValue(
            _info['currency_profit_icon'] ?? _info['currencyProfitIcon'],
          )
        : '';
    final size = iconHeader ? 34.0 : 24.0;
    final symbolIcon = SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipOval(
            child: S86Image(icon, width: size, height: size, fit: BoxFit.cover),
          ),
          if (badge.isNotEmpty)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                padding: const EdgeInsets.all(1),
                decoration: BoxDecoration(
                  color: const Color(0xffffd93d),
                  shape: BoxShape.circle,
                  border: Border.all(color: theme.scaffoldBackgroundColor),
                ),
                child: ClipOval(
                  child: S86Image(
                    badge,
                    width: iconHeader ? 10 : 7,
                    height: iconHeader ? 10 : 7,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (_tradeSurface) {
      return AppBar(
        automaticallyImplyLeading: false,
        title: InkWell(
          key: const ValueKey('trade-symbol-picker'),
          onTap: busy ? null : _chooseSymbol,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              if (iconHeader) symbolIcon,
              Flexible(child: heading),
              if (!iconHeader)
                SizedBox(
                  height: 18,
                  child: VerticalDivider(
                    width: 1,
                    color: configuredColor(context, 'var(--color-border)'),
                  ),
                ),
              S86Image(
                iconHeader
                    ? 'assets/images/common/dropdown_arrow.native.svg'
                    : 'assets/images/market/change${dark ? '_dark' : ''}.native.svg',
                width: iconHeader ? 14 : 24,
                height: iconHeader ? 14 : 24,
              ),
            ],
          ),
        ),
        actions: [
          detail,
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton(
              key: const ValueKey('trade-account-switch'),
              onPressed: busy ? null : _chooseAccount,
              style: TextButton.styleFrom(
                backgroundColor: configuredColor(
                  context,
                  'var(--color-bg-card)',
                ),
                foregroundColor: configuredColor(context, 'var(--color-text)'),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 120),
                    child: Text(
                      app.loggedIn
                          ? _tradeAccountLabel(app, app.account)
                          : app.t('please_login_account'),
                      style: const TextStyle(fontSize: 12),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (app.loggedIn)
                    S86Image(
                      'assets/images/common/rank${dark ? '_dark' : ''}.native.svg',
                      width: 10,
                      height: 10,
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    final chinese = app.locale == 'zh-CN' || app.locale == 'zh-TW';
    final alias =
        [
              if (chinese) textValue(_info['alias']).trim(),
              if (app.platform == 'GTS2')
                textValue(_info['display_name'] ?? _info['displayName']).trim(),
            ]
            .where(
              (value) =>
                  value.isNotEmpty &&
                  value != '--' &&
                  value != code &&
                  value != _symbol,
            )
            .firstOrNull;
    final auxiliary = alias == null
        ? null
        : Text(
            alias,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              color: configuredColor(
                context,
                modern ? 'var(--color-text-2)' : 'var(--color-text-3)',
              ),
            ),
          );
    final scaler = MediaQuery.textScalerOf(context);
    final symbolHeaderHeight =
        (modern ? 60.0 : 50.0) +
        1.5 *
            (math.max(0.0, scaler.scale(20) - 20) +
                (modern && auxiliary != null
                    ? math.max(0.0, scaler.scale(14) - 14)
                    : 0.0));
    return AppBar(
      backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
      bottom: PreferredSize(
        preferredSize: Size.fromHeight(symbolHeaderHeight),
        child: SizedBox(
          height: symbolHeaderHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              spacing: 6,
              children: [
                symbolIcon,
                Expanded(
                  child: modern
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [heading, ?auxiliary],
                        )
                      : Row(
                          spacing: 6,
                          children: [
                            Flexible(child: heading),
                            if (auxiliary != null) Flexible(child: auxiliary),
                          ],
                        ),
                ),
                detail,
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context),
        theme = Theme.of(context),
        blocked = _blockedReason(_info);
    final route = ModalRoute.of(context);
    final namedTab = textValue(asMap(route?.settings.arguments)['tab']);
    final embeddedTab = route?.isFirst == true ? s.requestedPageTabIndex : null;
    final embeddedKind = positionManagerTabs.contains(namedTab)
        ? namedTab
        : embeddedTab != null &&
              embeddedTab >= 0 &&
              embeddedTab < positionManagerTabs.length
        ? positionManagerTabs[embeddedTab]
        : 'handleStash';
    final margin = _margin(_info);
    final preview =
        widget.style == 'transaction2' && (_mode != 0 || _useTp || _useSl)
        ? _orderPreview()
        : null;
    return Scaffold(
      appBar: _tradeHeader(s, theme),
      bottomNavigationBar: _tradeSurface
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _submitControl(blocked),
              ),
            ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const LoadingView()
            : _error != null
            ? ErrorView(message: _error!, onRetry: _load)
            : ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  _manualFollow == null ? 16 : 8,
                  16,
                  16,
                ),
                children: [
                  if (_manualFollow case final draft?) ...[
                    ManualFollowBanner(
                      draft: draft,
                      active: draft.belongsTo(s, '/${widget.style}'),
                      onCancel: _submitting
                          ? null
                          : () => setState(() => _manualFollow = null),
                    ),
                    const SizedBox(height: 8),
                  ],
                  _directionSelector(),
                  const SizedBox(height: 17),
                  _typeSelector(),
                  if (_mode != 0) ...[
                    const SizedBox(height: 16),
                    _stepper(
                      _price,
                      s.t(_mode == 1 ? 'limit_price' : 'stop_loss_price'),
                      _priceStep(preview?.pending),
                      band: preview?.pending,
                    ),
                    if (preview != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          preview.pending?.text ?? '--',
                          key: const ValueKey('trade-pending-price-range'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],

                  const SizedBox(height: 12),
                  _quantitySelector(),
                  const SizedBox(height: 16),
                  if (widget.style == 'transaction' || _tradeSurface) ...[
                    _accountPreview(margin),
                    const SizedBox(height: 12),
                  ],
                  _tpslSelector(preview),
                  if (_mode != 0) ...[
                    SizedBox(height: widget.style == 'transaction2' ? 4 : 12),
                    PendingTradeExpiryField(
                      key: const ValueKey('trade-new-expiry'),
                      value: s.platform == 'GTS2'
                          ? s.t(pendingTradePresetLabel(_expiryPreset))
                          : pendingTradeDateLabel(_expiryCalendarDate),
                      preset: s.platform == 'GTS2',
                      onOpen: _submitting ? null : _pickTradeExpiry,
                    ),
                  ],
                  if (_mode == 0) ...[
                    const SizedBox(height: 12),
                    _maxDeviationField(s),
                  ],
                  if (widget.style == 'transaction2') ...[
                    const SizedBox(height: 16),
                    _accountPreview(margin),
                  ],
                  if (_tradeSurface) ...[
                    const SizedBox(height: 16),
                    _submitControl(blocked),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 520,
                      child: PositionsPage(
                        embedded: true,
                        modern: false,
                        initialKind: embeddedKind,
                        pageTabToken: route?.isFirst == true
                            ? s.requestedPageTabToken
                            : null,
                      ),
                    ),
                  ],
                  if (blocked != null &&
                      s.loggedIn &&
                      !(_direction < 0 &&
                          blocked == s.t('gts2_direction_invalid')))
                    Container(
                      margin: const EdgeInsets.only(top: 20),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        blocked,
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (_result != null)
                    Container(
                      margin: const EdgeInsets.only(top: 20),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        border: Border.all(color: theme.dividerColor),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_result!),
                          if (_unresolved)
                            TextButton(
                              onPressed: _submitting
                                  ? null
                                  : () async {
                                      setState(() => _submitting = true);
                                      try {
                                        await _confirmResult(_identity);
                                      } catch (e) {
                                        if (context.mounted) {
                                          showMessage(context, '$e');
                                        }
                                      } finally {
                                        if (mounted) {
                                          setState(() => _submitting = false);
                                        }
                                      }
                                    },
                              child: const Text('查询成交结果'),
                            ),
                          TextButton(
                            onPressed: () =>
                                openLink(context, '/positionmanager2'),
                            child: Text(s.t('positions')),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

int _decimalScale(dynamic value, {int maxDigits = 12}) {
  final text = '$value';
  final dot = text.indexOf('.');
  return dot < 0 ? 0 : math.min(maxDigits, text.length - dot - 1);
}

bool isConfirmedGts2Deal(
  Map<String, dynamic> data, {
  required String expectedOrderId,
}) {
  final info = asMap(data['order_info']);
  final actual = textValue(info['order_id']);
  return RegExp(r'^[1-9]\d*$').hasMatch(expectedOrderId) &&
      (actual.isEmpty || actual == expectedOrderId) &&
      data['success'] == true &&
      info['order_status'] == 'filled' &&
      RegExp(r'^[1-9]\d*$').hasMatch(textValue(info['deal_id']));
}

/// 手数用整数缩放校验，避免二进制浮点把合法步长误判。
bool validTradeVolume(
  String raw,
  dynamic minimum,
  dynamic maximum,
  dynamic step,
) {
  final v = _R.parse(raw), min = _R.parse(minimum), stride = _R.parse(step);
  final hasMax = maximum != null && textValue(maximum).isNotEmpty;
  final max = hasMax ? _R.parse(maximum) : null;
  if (v == null ||
      !v.positive ||
      min == null ||
      !min.positive ||
      stride == null ||
      !stride.positive ||
      hasMax && (max == null || !max.positive)) {
    return false;
  }
  if (v.compareTo(min) < 0 || max != null && v.compareTo(max) > 0) return false;
  final steps = v.minus(min).div(stride);
  return steps.n % steps.d == BigInt.zero;
}

/// GTS2 rejects off-grid suggestions and takes the first valid configured lot.
String initialGts2FollowLots(String suggested, Map<String, dynamic> rules) {
  final lots = rules['lots_list'];
  for (final candidate in [
    suggested,
    if (lots is List) ...lots,
    rules['min_lot'],
  ]) {
    final value = textValue(candidate);
    if (validTradeVolume(
      value,
      rules['min_lot'],
      rules['max_lot'],
      rules['step_lot'],
    )) {
      return value;
    }
  }
  return '';
}

/// 旧交易模块的续接页只消费已有订单上下文，不凭链接重建交易或重放写入。
class TradeContinuationPage extends StatelessWidget {
  const TradeContinuationPage({
    super.key,
    required this.path,
    this.arguments = const {},
  });
  final String path;
  final Map<String, dynamic> arguments;

  @override
  Widget build(BuildContext context) {
    if (path.endsWith('/accountDetails')) {
      final kind = switch ('${arguments['selType']}') {
        '1' => 'pendingOrder',
        '2' => 'history',
        _ => 'handleStash',
      };
      return Scaffold(body: PositionsPage(modern: false, initialKind: kind));
    }
    if (path.endsWith('/orderDetails')) {
      final order = asMap(arguments['order'] ?? arguments['detail']);
      if (order.isNotEmpty) {
        return Scaffold(
          body: PositionsPage(
            modern: false,
            legacyTradeDetail: true,
            initialKind: textValue(arguments['type'], 'handleStash'),
            detailOrder: order,
          ),
        );
      }
    }
    return _TradeContinuationGuard(popResult: path.endsWith('/openResult'));
  }
}

class _TradeContinuationGuard extends StatefulWidget {
  const _TradeContinuationGuard({required this.popResult});
  final bool popResult;
  @override
  State<_TradeContinuationGuard> createState() =>
      _TradeContinuationGuardState();
}

class _TradeContinuationGuardState extends State<_TradeContinuationGuard> {
  @override
  void initState() {
    super.initState();
    if (widget.popResult) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: AppScope.of(context).t('order_number'),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const EmptyView(),
          TextButton(
            onPressed: () => Navigator.of(context).pushReplacement(
              MaterialPageRoute(
                builder: (_) =>
                    const Scaffold(body: PositionsPage(modern: false)),
              ),
            ),
            child: Text(AppScope.of(context).t('positions')),
          ),
        ],
      ),
    ),
  );
}

class PositionsPage extends StatefulWidget {
  const PositionsPage({
    super.key,
    this.sessionFactory,
    this.modern = true,
    this.embedded = false,
    this.compactBar = false,
    this.symbol,
    this.initialKind = 'handleStash',
    this.pageTabToken,
    this.detailOrder,
    this.legacyTradeDetail = false,
    this.onBatchModeChanged,
  });

  /// 连接边界可注入受控传输，业务页面默认复用正式 GTS2 会话。
  final Gts2TradeSession Function(AppState)? sessionFactory;
  final bool modern, embedded, compactBar;
  final String? symbol;
  final String initialKind;
  final Object? pageTabToken;
  final Map<String, dynamic>? detailOrder;
  final bool legacyTradeDetail;
  final ValueChanged<bool>? onBatchModeChanged;
  @override
  State<PositionsPage> createState() => _PositionsPageState();
}

class _PositionsPageState extends State<PositionsPage>
    with WidgetsBindingObserver {
  Gts2TradeSession? _realtime;
  String? _realtimeSymbols;
  int _realtimeGeneration = 0;
  bool _backgrounded = false, _realtimeDeferred = false;
  Mt5MarketSession? _mt5Positions;
  StreamSubscription<Map<String, dynamic>>? _mt5Private;
  late final _mt5Quotes = _Mt5PositionQuotes(() {
    if (mounted) setState(() {});
  });
  List<Map<String, dynamic>> _mt5MetricPositions = [];
  StreamSubscription<Map<String, dynamic>>? _events;
  Timer? _refreshDebounce;
  bool _writing = false, _batchMode = false, _batchClose = true;
  bool _switchingAccount = false;
  bool _routeWasCurrent = false, _historySheetActive = false;
  String? _positionEditorOwner;
  OverlayEntry? _positionEditorLoading;
  bool _positionRefreshQueued = false;
  VoidCallback? _stopPositionEditorWatch;
  final _selectedIds = <String>{};
  final OverlayPortalController _detailOverlay = OverlayPortalController();
  String? _actionMessage, _operationOutcome;
  List<Map<String, dynamic>> _operationItems = [];
  String _tab = 'handleStash', _identity = '';
  VoidCallback? _releasePendingTrade;
  List<Map<String, dynamic>> _items = [];
  Map<String, Map<String, dynamic>> _positionDetails = {};
  Set<String> _loadingPositionDetails = {};
  bool _loading = true, _expanded = false, _visible = true;
  bool _loadingMore = false, _moreFailed = false;
  final _orderScroll = ScrollController();
  final _positionV3OverviewKey = GlobalKey();
  final _positionV3TabScroll = ScrollController();
  final _positionV3ScrollOffsets = <String, double>{};
  double? _positionV3PendingScrollOffset;
  double _positionV3SwipeDelta = 0;
  String _positionV3FilterCustomer = '';
  bool? _reportedBatchMode;
  DateTime? _ordersUpdatedAt;
  _PositionV3OrderSummary? _positionV3OrderSummary, _positionV3PendingSummary;
  int? _positionV3HoldingsCount;
  int _positionV3BadgeGeneration = 0, _positionV3HoldingsVersion = 0;
  Future<void>? _positionV3HoldingsRead, _positionV3PendingRead;
  bool _positionV3HoldingsQueued = false, _positionV3PendingQueued = false;
  int _positionV3SummaryRevision = 0;
  bool _positionV3CalibrationPending = false;
  int? _positionV3TotalCount;
  int? _nextOrderOffset;
  Future<({int months, DateTime earliest})>? _historyWindow;
  bool _detailVisible = false;
  String? _error;
  int _generation = 0;
  int _privateRevision = -1, _displayTimezone = 8;
  final _historyFilters = <String, Map<String, dynamic>>{};
  final _loadedTabCounts = <String, int>{};
  final _tabKeys = <String, GlobalKey>{};
  String _scrolledTab = '';
  final _tabs = const {
    'handleStash': 'positions',
    'pendingOrder': 'pending_orders',
    'todayDeal': 'position_manager.today_deals',
    'history': 'position_manager.history_orders',
    'historyPending': 'position_manager.history_pending_orders',
  };

  bool get _positionV3UsesLayout =>
      widget.modern && !widget.embedded && !widget.compactBar;

  bool get _positionV3UsesSummary =>
      _positionV3UsesLayout &&
      widget.symbol == null &&
      !widget.legacyTradeDetail &&
      !_detailVisible;

  _PositionV3OrderSummary? get _positionV3CurrentSummary =>
      _tab == 'pendingOrder'
      ? _positionV3PendingSummary
      : _positionV3OrderSummary;

  void _resetPositionV3BadgeReads({required bool clearCounts}) {
    _positionV3BadgeGeneration++;
    _positionV3HoldingsRead = null;
    _positionV3PendingRead = null;
    _positionV3HoldingsQueued = false;
    _positionV3PendingQueued = false;
    if (clearCounts) {
      _positionV3HoldingsCount = null;
      _positionV3PendingSummary = null;
    }
  }

  bool _ownsPositionV3BadgeReads(AppState app, int generation, int line) =>
      mounted &&
      _routeWasCurrent &&
      !_backgrounded &&
      _positionV3UsesSummary &&
      app.loggedIn &&
      !app.api.accountCalibrationPending &&
      !_switchingAccount &&
      generation == _positionV3BadgeGeneration &&
      _identity == _tradeContextIdentity(app) &&
      line == app.api.accessLineGeneration;

  void _reportPositionV3BatchMode(bool enabled) {
    final callback = widget.onBatchModeChanged;
    if (callback == null || _reportedBatchMode == enabled) return;
    _reportedBatchMode = enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _reportedBatchMode == enabled) {
        widget.onBatchModeChanged?.call(enabled);
      }
    });
  }

  void _setPositionV3Batch(bool enabled) {
    if (_writing) return;
    setState(() {
      _batchMode = enabled;
      _selectedIds.clear();
    });
  }

  void _setPositionV3Selection(Iterable<String> ids) {
    if (_writing) return;
    setState(
      () => _selectedIds
        ..clear()
        ..addAll(ids.where((id) => id.isNotEmpty)),
    );
  }

  void _togglePositionV3Selection(Map<String, dynamic> item) {
    final id = _selectionId(item);
    if (_writing || id.isEmpty) return;
    setState(() {
      if (!_selectedIds.remove(id)) _selectedIds.add(id);
    });
  }

  void _selectPositionV3Tab(String kind) {
    if (_writing || _tab == kind) return;
    if (_orderScroll.hasClients) {
      final offset = _orderScroll.offset;
      _positionV3ScrollOffsets[_tab] = offset;
      _positionV3PendingScrollOffset =
          _positionV3ScrollOffsets[kind] ??
          math.min(offset, _positionV3OverviewHeight);
    }
    setState(() {
      _tab = kind;
      _batchMode = false;
      _selectedIds.clear();
    });
    unawaited(_load());
  }

  void _selectPositionHistoryPreset(String key) {
    if (_positionV3UsesLayout) _positionV3ScrollToTabs();
    setState(() {
      _historyFilters[_tab] = _historyPreset(
        key,
        _historyFilters[_tab] ?? const {'key': 'all'},
      );
    });
    unawaited(_load());
  }

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    final lifecycle = binding.lifecycleState;
    _backgrounded = lifecycle != null && lifecycle != AppLifecycleState.resumed;
    binding.addObserver(this);
    _orderScroll.addListener(_loadNextOrderPage);
    _tab = _tabs.containsKey(widget.initialKind)
        ? widget.initialKind
        : 'handleStash';
    _detailVisible = widget.detailOrder?.isNotEmpty == true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final backgrounded = state != AppLifecycleState.resumed;
    if (backgrounded == _backgrounded) return;
    _backgrounded = backgrounded;
    if (backgrounded) {
      _realtimeGeneration++;
      _resetPositionV3BadgeReads(clearCounts: false);
      if (_routeWasCurrent && (_realtime == null || _positionV3UsesSummary)) {
        _realtimeDeferred = true;
      }
    } else if (_realtimeDeferred && _routeWasCurrent) {
      _realtimeDeferred = false;
      _refreshPositionPage();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final identity = _tradeContextIdentity(state);
    final calibrationPending = state.api.accountCalibrationPending;
    final calibrationChanged =
        _positionV3UsesSummary &&
        _positionV3CalibrationPending != calibrationPending;
    _positionV3CalibrationPending = calibrationPending;
    if (calibrationChanged && calibrationPending) {
      _positionV3SummaryRevision++;
      _positionV3OrderSummary = null;
      _resetPositionV3BadgeReads(clearCounts: true);
    }
    final routeCurrent =
        _historySheetActive ||
        _positionEditorOwner == identity ||
        (ModalRoute.isCurrentOf(context) ?? true);
    if (!routeCurrent) {
      _releasePendingTrade?.call();
      _releasePendingTrade = null;
      if (_positionEditorLoading != null) {
        _hidePositionEditorLoading();
        _writing = false;
      }
      _stopMt5Positions();
      _routeWasCurrent = false;
      _resetPositionV3BadgeReads(clearCounts: false);
      _generation++;
      _realtimeGeneration++;
      _positionV3SummaryRevision++;
      _realtimeDeferred = false;
      _hideDetailOverlay();
      _refreshDebounce?.cancel();
      _events?.cancel();
      _events = null;
      _realtime?.removeListener(_metricsChanged);
      _realtime?.dispose();
      _realtime = null;
      _realtimeSymbols = null;
      _privateRevision = -1;
      return;
    }

    final identityChanged = identity != _identity;
    final resumed = !_routeWasCurrent;
    final refreshPreferences = resumed || identityChanged;
    _routeWasCurrent = routeCurrent;
    if (identityChanged) {
      _releasePendingTrade?.call();
      _releasePendingTrade = null;
    }
    if (state.loggedIn && _releasePendingTrade == null) {
      _releasePendingTrade = _pendingTrades.retain(_tradeAccountKeyFor(state));
    }
    if (identity != _identity) {
      _hidePositionEditorLoading();
      _stopMt5Positions();
      _identity = identity;
      _resetPositionV3BadgeReads(clearCounts: true);
      _positionDetails = {};
      _loadingPositionDetails = {};
      _hideDetailOverlay();
      _writing = false;
      _batchMode = false;
      _selectedIds.clear();
      final customer = state.loggedIn
          ? '${state.api.apiBaseUrl}:${state.api.userId}'
          : '';
      if (!_positionV3UsesLayout || customer != _positionV3FilterCustomer) {
        _historyFilters.clear();
        _historyWindow = null;
      }
      _positionV3FilterCustomer = customer;
      _positionV3ScrollOffsets.clear();
      _positionV3PendingScrollOffset = 0;
      _restorePositionV3Scroll();
      _loadedTabCounts.clear();
      _actionMessage = null;
      _operationOutcome = null;
      _operationItems = [];
      _events?.cancel();
      _events = null;
      _realtime?.removeListener(_metricsChanged);
      _realtime?.dispose();
      _realtime = null;
      _realtimeSymbols = null;
      _privateRevision = -1;
      _refreshDebounce?.cancel();
      _load();
    }
    if (!identityChanged &&
        (resumed || calibrationChanged && !calibrationPending)) {
      _refreshPositionPage();
    }
    if (refreshPreferences) unawaited(_refreshClosePreferences());
  }

  Future<void> _refreshClosePreferences() async {
    final identity = _identity;
    final preferences = await SharedPreferences.getInstance();
    if (!mounted ||
        identity != _identity ||
        !(ModalRoute.isCurrentOf(context) ?? true)) {
      return;
    }
    final enabled = preferences.getBool('s86.batchClose') ?? true;
    final timezone = preferences.getInt('s86.timezone') ?? 8;
    if (_displayTimezone == timezone &&
        _batchClose == enabled &&
        (enabled || !_batchMode || _tab != 'handleStash')) {
      return;
    }
    setState(() {
      _batchClose = enabled;
      _displayTimezone = timezone;
      if (!enabled && _tab == 'handleStash') {
        _batchMode = false;
        _selectedIds.clear();
      }
    });
  }

  @override
  void didUpdateWidget(covariant PositionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final requested =
        oldWidget.initialKind != widget.initialKind ||
        oldWidget.pageTabToken != widget.pageTabToken;
    if (oldWidget.symbol != widget.symbol ||
        requested && _tab != widget.initialKind) {
      if (_positionV3UsesLayout &&
          requested &&
          _tabs.containsKey(widget.initialKind) &&
          oldWidget.symbol == widget.symbol) {
        _selectPositionV3Tab(widget.initialKind);
        return;
      }
      if (_positionEditorLoading != null) {
        _hidePositionEditorLoading();
        _writing = false;
      }
      _hideDetailOverlay();
      _tab = requested && _tabs.containsKey(widget.initialKind)
          ? widget.initialKind
          : 'handleStash';
      _selectedIds.clear();
      _batchMode = false;
      if (!requested || _routeWasCurrent) _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _releasePendingTrade?.call();
    _hidePositionEditorLoading();
    _stopPositionEditorWatch?.call();
    _stopMt5Positions();
    _orderScroll.dispose();
    _positionV3TabScroll.dispose();
    _events?.cancel();
    _refreshDebounce?.cancel();
    _realtime?.removeListener(_metricsChanged);
    _realtime?.dispose();
    super.dispose();
  }

  void _metricsChanged() {
    if (!mounted) return;
    final session = _realtime;
    if (session?.ready == true &&
        session!.connectionRevision != _privateRevision) {
      _privateRevision = session.connectionRevision;
      final identity = _identity;
      _refreshDebounce?.cancel();
      // 首次订阅与重连确认后补拉 REST，收敛连接建立期间可能漏掉的私有变化。
      _refreshDebounce = Timer(Duration.zero, () {
        if (mounted &&
            _routeWasCurrent &&
            !_backgrounded &&
            identity == _identity &&
            session == _realtime &&
            session.ready) {
          _refreshPositionPage();
        }
      });
    }
    setState(() {});
  }

  Future<void> _startRealtime(AppState state, int generation) async {
    final identity = _identity;
    bool current() =>
        mounted &&
        generation == _realtimeGeneration &&
        _routeWasCurrent &&
        !_backgrounded &&
        identity == _identity &&
        identity == _tradeContextIdentity(state);
    if (!_detailVisible && state.loggedIn && state.platform == 'MT5') {
      _startMt5Positions(state, identity);
      return;
    }
    if (_detailVisible || state.platform != 'GTS2' || !state.loggedIn) {
      return;
    }
    if (_backgrounded) {
      _realtimeDeferred = true;
      return;
    }
    if (!current() ||
        _realtime != null &&
            !const {'handleStash', 'pendingOrder'}.contains(_tab)) {
      return;
    }
    final symbols = _items
        .map((e) => textValue(e['symbol']))
        .where((symbol) => symbol.isNotEmpty)
        .toSet()
        .toList();
    if (symbols.isEmpty) {
      if (_realtime != null) return;
      final List<Map<String, dynamic>> fallback;
      try {
        fallback = await loadMarketItems(context, kind: 'hot', limit: 1);
      } catch (_) {
        if (current()) rethrow;
        return;
      }
      if (!current() || fallback.isEmpty) return;
      final symbol = textValue(fallback.first['symbol']);
      if (symbol.isEmpty) return;
      symbols.add(symbol);
    }
    await _connectPositionSymbols(state, identity, symbols, current);
  }

  Future<void> _connectPositionSymbols(
    AppState state,
    String identity,
    List<String> symbols,
    bool Function() current,
  ) async {
    if (!current()) return;
    final symbolKey = (List<String>.of(symbols)..sort()).join(',');
    if (_realtime?.ready == true && _realtimeSymbols == symbolKey) return;
    _realtimeSymbols = symbolKey;
    if (_realtime == null) {
      final session =
          (widget.sessionFactory?.call(state) ?? Gts2TradeSession(state))
            ..addListener(_metricsChanged);
      _realtime = session;
      bool ownsEvents() =>
          mounted &&
          _routeWasCurrent &&
          !_backgrounded &&
          identity == _identity &&
          identity == _tradeContextIdentity(state) &&
          identical(_realtime, session);
      _events = session.events.listen((event) {
        if (!ownsEvents()) return;
        _refreshDebounce?.cancel();
        _refreshDebounce = Timer(const Duration(milliseconds: 250), () {
          if (ownsEvents()) _refreshPositionPage(afterTradeEvent: true);
        });
      });
    }
    final session = _realtime!;
    try {
      if (symbols.length == 1) {
        await session.connect(symbol: symbols.single);
      } else {
        await session.connectSymbols(symbols);
      }
    } catch (e) {
      if (current() &&
          identical(_realtime, session) &&
          _realtimeSymbols == symbolKey) {
        setState(() => _error = '$e');
      }
    }
  }

  void _stopMt5Positions() {
    _mt5Positions?.unwatch(this);
    _mt5Positions = null;
    final private = _mt5Private;
    _mt5Private = null;
    if (private != null) unawaited(private.cancel());
    _mt5Quotes.clear();
    _mt5MetricPositions = [];
  }

  void _startMt5Positions(AppState app, String identity) {
    if (_mt5Positions != null) return;
    _mt5Positions = app.mt5Market;
    _mt5Private = app.mt5Market.privateFrames.listen((frame) {
      if (!mounted ||
          identity != _identity ||
          !app.matchesMt5PrivateFrame(frame) ||
          frame['type'] == 'ACCOUNT_CHANGE') {
        return;
      }
      setState(() {
        if (frame['type'] == 'RESYNC_REQUIRED') _mt5Quotes.clear();
        _mt5MetricPositions = [];
      });
      _refreshDebounce?.cancel();
      _refreshDebounce = Timer(const Duration(milliseconds: 300), () {
        if (mounted && identity == _identity && _mt5Positions != null) {
          _refreshPositionPage(afterTradeEvent: true);
        }
      });
    });
    app.mt5Market.watchTransaction(this, widget.symbol ?? '', (rows) {
      if (!mounted || identity != _identity) return;
      if (_mt5Quotes.apply(rows)) setState(() {});
    });
  }

  void _loadNextOrderPage() {
    if (_nextOrderOffset == null ||
        _loading ||
        _loadingMore ||
        _moreFailed ||
        !_orderScroll.hasClients ||
        !_orderScroll.position.hasContentDimensions ||
        _orderScroll.position.extentAfter > 1) {
      return;
    }
    unawaited(_load(more: true));
  }

  void _refreshPositionPage({bool afterTradeEvent = false}) {
    if (_positionEditorOwner == _identity) {
      _positionRefreshQueued = true;
      return;
    }
    unawaited(
      _load(
        keepSnapshot: _positionV3UsesLayout,
        summaryAfterList: afterTradeEvent,
        refreshTabCounts: true,
      ),
    );
  }

  Future<void> _refreshPositionV3Summary(
    AppState state,
    int revision,
    String tab,
    Map<String, dynamic> filter,
  ) async {
    final accountId = int.tryParse(textValue(state.account['id']));
    final accountType = int.tryParse(textValue(state.account['type']));
    if (accountId == null || accountId <= 0 || accountType == null) return;
    final identity = _identity;
    final line = state.api.accessLineGeneration;
    bool current() =>
        mounted &&
        _routeWasCurrent &&
        _positionV3UsesSummary &&
        state.loggedIn &&
        !_switchingAccount &&
        !state.api.accountCalibrationPending &&
        revision == _positionV3SummaryRevision &&
        tab == _tab &&
        identity == _tradeContextIdentity(state) &&
        line == state.api.accessLineGeneration;
    if (!current()) return;

    final summary = await _readPositionV3Summary(
      state,
      accountId,
      accountType,
      tab,
      filter,
    );
    if (current()) setState(() => _positionV3OrderSummary = summary);
  }

  Future<_PositionV3OrderSummary?> _readPositionV3Summary(
    AppState state,
    int accountId,
    int accountType,
    String tab,
    Map<String, dynamic> filter,
  ) async {
    try {
      final data = asMap(
        await state.api.post('/violet/api/transaction/orders/summary', {
          'account_id': accountId,
          'account_type': accountType,
          'tab': switch (tab) {
            'pendingOrder' => 'pending',
            'todayDeal' => 'today_deal',
            'history' => 'history_order',
            'historyPending' => 'history_pending',
            _ => 'position',
          },
          ...filter,
        }),
      );
      return _PositionV3OrderSummary.parse(data);
    } on ApiException {
      // The active summary can fall back to rows, but the badge stays unknown.
      return null;
    }
  }

  void _refreshPositionV3PendingBadge(AppState app, {required bool force}) {
    final generation = _positionV3BadgeGeneration;
    final line = app.api.accessLineGeneration;
    if (!_ownsPositionV3BadgeReads(app, generation, line)) return;
    if (_positionV3PendingRead != null) {
      _positionV3PendingQueued |= force;
      return;
    }
    if (!force && _positionV3PendingSummary != null) return;
    final accountId = int.tryParse(textValue(app.account['id']));
    final accountType = int.tryParse(textValue(app.account['type']));
    if (accountId == null || accountId <= 0 || accountType == null) return;
    final request =
        _readPositionV3Summary(
          app,
          accountId,
          accountType,
          'pendingOrder',
          const {},
        ).then((summary) {
          if (_ownsPositionV3BadgeReads(app, generation, line) &&
              !_positionV3PendingQueued) {
            setState(() => _positionV3PendingSummary = summary);
          }
        });
    _positionV3PendingRead = request;
    unawaited(
      request.whenComplete(() {
        if (!identical(_positionV3PendingRead, request)) return;
        _positionV3PendingRead = null;
        if (_positionV3PendingQueued) {
          _positionV3PendingQueued = false;
          _refreshPositionV3PendingBadge(app, force: true);
        }
      }),
    );
  }

  void _refreshPositionV3HoldingsBadge(AppState app, {required bool force}) {
    final generation = _positionV3BadgeGeneration;
    final line = app.api.accessLineGeneration;
    bool current() => _ownsPositionV3BadgeReads(app, generation, line);
    if (!current()) return;
    if (_positionV3HoldingsRead != null) {
      _positionV3HoldingsQueued |= force;
      return;
    }
    if (!force && _positionV3HoldingsCount != null) return;
    final version = ++_positionV3HoldingsVersion;
    final request = _readPositionPages(app, current)
        .then((rows) => rows, onError: (Object _) => null)
        .then((rows) {
          if (!current() ||
              version != _positionV3HoldingsVersion ||
              _positionV3HoldingsQueued) {
            return;
          }
          setState(() {
            _positionV3HoldingsCount = rows?.length;
            if (app.platform == 'MT5' &&
                !isTerminalCustomer(app.user, app.account)) {
              _mt5MetricPositions = rows ?? [];
            }
          });
        });
    _positionV3HoldingsRead = request;
    unawaited(
      request.whenComplete(() {
        if (!identical(_positionV3HoldingsRead, request)) return;
        _positionV3HoldingsRead = null;
        if (_positionV3HoldingsQueued) {
          _positionV3HoldingsQueued = false;
          if (_tab != 'handleStash' || _positionV3HoldingsCount == null) {
            _refreshPositionV3HoldingsBadge(app, force: true);
          }
        }
      }),
    );
  }

  Future<bool> _load({
    bool more = false,
    bool keepSnapshot = false,
    bool completePositions = false,
    bool summaryAfterList = false,
    bool refreshTabCounts = false,
  }) async {
    if (more &&
        (_nextOrderOffset == null ||
            _loading ||
            _loadingMore ||
            ModalRoute.isCurrentOf(context) == false)) {
      return false;
    }
    final state = AppScope.of(context), generation = ++_generation;
    final realtimeGeneration = more
        ? _realtimeGeneration
        : ++_realtimeGeneration;
    final owner = _identity;
    bool current() =>
        mounted &&
        generation == _generation &&
        owner == _tradeContextIdentity(state);
    final tab = _tab, offset = more ? _nextOrderOffset! : 0;
    final history = tab == 'history' || tab == 'historyPending';
    final snapshot = tab == 'handleStash';
    final hasBadges = _positionV3UsesSummary && !more;
    final badgeGeneration = _positionV3BadgeGeneration;
    final badgeLine = state.api.accessLineGeneration;
    // Summary requests are independent of pagination, which changes _generation.
    final summaryRevision = more ? null : ++_positionV3SummaryRevision;
    final deferSummary =
        summaryAfterList && (tab == 'pendingOrder' || tab == 'historyPending');
    final keepRows =
        keepSnapshot && snapshot && !more && _ordersUpdatedAt != null;
    if (!state.loggedIn) {
      setState(() {
        _loading = false;
        _loadingMore = false;
        _moreFailed = false;
        _nextOrderOffset = null;
        _items = [];
        _positionV3OrderSummary = null;
      });
      return false;
    }
    if (history) {
      _historyWindow ??= _readPositionHistoryWindow(state);
    }
    setState(() {
      _loading = !more && !keepRows;
      _loadingMore = more;
      _moreFailed = false;
      _error = null;
      if (summaryRevision != null && (!keepRows || deferSummary)) {
        _positionV3OrderSummary = null;
      }
      if (hasBadges && refreshTabCounts) {
        _positionV3HoldingsCount = null;
        _positionV3PendingSummary = null;
      }
      if (!more && !keepRows) {
        _items = [];
        _nextOrderOffset = null;
        _ordersUpdatedAt = null;
        _positionV3TotalCount = null;
      }
    });
    try {
      try {
        await _pendingTrades.load(_tradeAccountKey(context));
      } catch (_) {
        // Keep holdings visible even if the trade guard storage is blocked.
      }
      if (state.account.isEmpty) await state.refreshUser();
      if (!current()) return false;
      final filter = history
          ? _historyFilters[tab] ?? const <String, dynamic>{}
          : const <String, dynamic>{};
      final filterQuery = <String, dynamic>{
        for (final entry in filter.entries)
          if (entry.key != 'key' &&
              !(entry.key == 'status' &&
                  tab == 'history' &&
                  state.platform == 'GTS2') &&
              entry.value != null &&
              !(entry.value is List && (entry.value as List).isEmpty))
            entry.key: entry.value,
      };
      final params = <String, dynamic>{
        if (!snapshot) ...{'offset': offset, 'limit': 10},
        'account_id': state.account['id'],
        'account_type': state.account['type'],
        if (widget.symbol != null) 'symbol': widget.symbol,
        ...filterQuery,
      };
      void refreshSummary() {
        if (summaryRevision == null || !_positionV3UsesSummary) return;
        if (tab == 'pendingOrder') {
          _refreshPositionV3PendingBadge(state, force: refreshTabCounts);
          return;
        }
        unawaited(
          _refreshPositionV3Summary(state, summaryRevision, tab, filterQuery),
        );
      }

      if (hasBadges) {
        if (tab != 'pendingOrder') {
          _refreshPositionV3PendingBadge(state, force: refreshTabCounts);
        }
        if (!snapshot) {
          _refreshPositionV3HoldingsBadge(state, force: refreshTabCounts);
        }
      }
      if (!deferSummary) refreshSummary();
      final path = switch (tab) {
        'pendingOrder' => '/violet/api/transaction/orders/pending/list',
        'todayDeal' => '/violet/api/transaction/orders/deal/today',
        'history' => '/violet/api/transaction/orders/history/list',
        'historyPending' =>
          '/violet/api/transaction/orders/pending/history/list',
        _ => '/violet/api/transaction/orders/position/list',
      };
      final Map<String, dynamic> data;
      if (snapshot && completePositions) {
        final rows = await _readPositionPages(state, current);
        if (!current()) return false;
        if (rows == null) throw StateError('持仓快照不完整');
        data = {'orders': rows, 'count': rows.length};
      } else {
        data = asMap(
          await (history
              ? state.api.post(path, params)
              : state.api.get(path, query: params)),
        );
      }
      if (!current()) return false;
      final rawItems =
          data['orders'] ?? data['deals'] ?? data['pendings'] ?? data['list'];
      final count = int.tryParse(textValue(data['count'])) ?? 0;
      final rawLength = rawItems is List ? rawItems.length : 0;
      final fullPositionSnapshot =
          snapshot &&
          widget.symbol == null &&
          rawItems is List &&
          asMaps(rawItems).length == rawLength &&
          int.tryParse(textValue(data['count'])) == rawLength;
      final fullMt5Snapshot = state.platform == 'MT5' && fullPositionSnapshot;
      final nextOffset = offset + rawLength;
      final items = asMaps(rawItems)
          .where(
            (item) => widget.symbol == null || item['symbol'] == widget.symbol,
          )
          .toList();
      if (keepRows &&
          (rawItems is! List ||
              asMaps(rawItems).length != rawLength ||
              (data['count'] != null && rawLength != count))) {
        throw StateError('持仓快照不完整');
      }
      if (hasBadges &&
          snapshot &&
          _ownsPositionV3BadgeReads(state, badgeGeneration, badgeLine)) {
        final ids = items.map((item) => textValue(item['position_id'])).toSet();
        if (fullPositionSnapshot &&
            ids.length == items.length &&
            !ids.contains('')) {
          _positionV3HoldingsVersion++;
          _positionV3HoldingsQueued = false;
          _positionV3HoldingsCount = items.length;
        } else {
          _refreshPositionV3HoldingsBadge(state, force: refreshTabCounts);
        }
      }
      if (snapshot && state.platform == 'GTS2' && rawItems is List) {
        _loadPositionDetails(state, owner, items);
      }
      setState(() {
        _items = [if (more) ..._items, ...items];
        if (_detailVisible && snapshot && completePositions) {
          final original = widget.detailOrder!;
          _detailVisible = items.any(
            (row) =>
                textValue(row['position_id']) ==
                    textValue(original['position_id']) &&
                row['symbol'] == original['symbol'],
          );
        }
        if (_positionV3UsesLayout && rawItems is List) {
          _ordersUpdatedAt = DateTime.now().toUtc();
          final total = int.tryParse(textValue(data['count']));
          _positionV3TotalCount =
              !snapshot &&
                  widget.symbol == null &&
                  total != null &&
                  total >= _items.length
              ? total
              : _items.length;
        }
        if (fullMt5Snapshot) _mt5MetricPositions = items;
        if (snapshot || tab == 'pendingOrder') {
          if (rawItems is List) {
            _loadedTabCounts[tab] = _items.length;
          } else {
            _loadedTabCounts.remove(tab);
          }
        }
        _selectedIds.removeWhere(
          (id) => !_items.any((item) => _selectionId(item) == id),
        );
        _nextOrderOffset = !snapshot && rawLength > 0 && nextOffset < count
            ? nextOffset
            : null;
        _loading = false;
        _loadingMore = false;
      });
      _restorePositionV3Scroll();
      if (deferSummary) refreshSummary();
      if (!more &&
          !_positionV3UsesSummary &&
          state.platform == 'MT5' &&
          !fullMt5Snapshot &&
          widget.symbol == null &&
          _mt5MetricPositions.isEmpty &&
          !isTerminalCustomer(state.user, state.account)) {
        unawaited(_readMt5MetricPositions(state, generation));
      }
      if (_nextOrderOffset != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && generation == _generation) _loadNextOrderPage();
        });
      }
      if (!more) await _startRealtime(state, realtimeGeneration);
      return true;
    } catch (e) {
      if (hasBadges && tab == 'pendingOrder' && deferSummary && current()) {
        _refreshPositionV3PendingBadge(state, force: refreshTabCounts);
      }
      if (mounted && generation == _generation) {
        setState(() {
          if (hasBadges && snapshot && !keepRows) {
            _positionV3HoldingsCount = null;
          }
          if (more) {
            _moreFailed = true;
          } else if (!keepRows) {
            _error = '$e';
          }
          _loading = false;
          _loadingMore = false;
        });
      }
      return false;
    }
  }

  Future<void> _readMt5MetricPositions(AppState app, int generation) async {
    bool current() =>
        mounted &&
        generation == _generation &&
        _tradeContextIdentity(app) == _identity;
    try {
      final rows = await _readPositionPages(app, current);
      if (current()) setState(() => _mt5MetricPositions = rows ?? []);
    } catch (_) {
      if (current()) setState(() => _mt5MetricPositions = []);
    }
  }

  void _loadPositionDetails(
    AppState app,
    String owner,
    List<Map<String, dynamic>> positions,
  ) {
    final pending = _loadingPositionDetails;
    for (final row in positions) {
      final symbol = textValue(row['symbol']).trim();
      if (symbol.isEmpty ||
          _positionDetails.containsKey(symbol) ||
          !pending.add(symbol)) {
        continue;
      }
      unawaited(() async {
        try {
          final response = asMap(
            await app.api.get(
              '/violet/quotepush/quote/symbol/detail',
              query: {'symbol': symbol},
            ),
          );
          final detail = asMap(response['view']);
          if (mounted &&
              owner == _identity &&
              owner == _tradeContextIdentity(app) &&
              detail['symbol'] == symbol) {
            setState(() => _positionDetails[symbol] = detail);
          }
        } on ApiException {
          return;
        } finally {
          pending.remove(symbol);
        }
      }());
    }
  }

  Widget? _orderListFooter(AppState state) {
    if (_loadingMore) {
      return const SizedBox(
        height: 44,
        child: Center(
          child: SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_moreFailed) {
      return TextButton(
        key: const ValueKey('position-order-page-retry'),
        onPressed: () => _load(more: true),
        child: Text(state.t('retry')),
      );
    }
    if (_nextOrderOffset != null) return null;
    final end = _items.isEmpty ? '' : state.t('no_more');
    Widget label(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      child: Text(
        text,
        key: const ValueKey('position-order-list-finished'),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12,
          color: configuredColor(
            context,
            _positionV3UsesLayout
                ? 'var(--color-text-3)'
                : 'var(--color-border)',
          ),
        ),
      ),
    );
    if (_tab != 'history' && _tab != 'historyPending') {
      return end.isEmpty ? null : label(end);
    }
    return FutureBuilder<({int months, DateTime earliest})>(
      key: ObjectKey(_historyWindow),
      future: _historyWindow,
      builder: (_, snapshot) {
        final hint = state.t(
          'history_window_hint',
          args: {'months': snapshot.data?.months ?? 3},
        );
        final separator = end.isEmpty
            ? ''
            : state.t('history_window_separator');
        return label('$end$separator$hint');
      },
    );
  }

  Future<void> _chooseHistoryFilter() async {
    final tab = _tab, identity = _identity;
    final state = AppScope.of(context);
    _historySheetActive = true;
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      constraints: const BoxConstraints(maxWidth: 600),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _PositionHistoryFilterSheet(
        initial: _historyFilters[tab] ?? const {'key': 'all'},
        pending: tab == 'historyPending',
        showStatus: tab == 'historyPending' || state.platform != 'GTS2',
        historyWindow: _historyWindow ??= _readPositionHistoryWindow(state),
      ),
    );
    _historySheetActive = false;
    if (!mounted || result == null || tab != _tab || identity != _identity) {
      return;
    }
    if (_positionV3UsesLayout) _positionV3ScrollToTabs();
    setState(() => _historyFilters[tab] = result);
    await _load();
  }

  Widget _historyFilterBar() {
    final state = AppScope.of(context), theme = Theme.of(context);
    final filter = _historyFilters[_tab] ?? const {'key': 'all'};
    final presets = {
      'all': state.t('all'),
      'today': state.t('position_manager.pm_filter_today'),
      'last7': state.t('last_7_days'),
      'last1month': state.t('past_month'),
    };
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  for (final entry in presets.entries)
                    TextButton(
                      key: ValueKey('history-range-${entry.key}'),
                      style: TextButton.styleFrom(
                        foregroundColor: filter['key'] == entry.key
                            ? theme.colorScheme.primary
                            : theme.disabledColor,
                      ),
                      onPressed: () => _selectPositionHistoryPreset(entry.key),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            entry.value,
                            style: const TextStyle(fontSize: 13),
                          ),
                          const SizedBox(height: 3),
                          Container(
                            height: 2,
                            width: 18,
                            color: filter['key'] == entry.key
                                ? theme.colorScheme.primary
                                : Colors.transparent,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('history-filter-options'),
            tooltip: state.t('filtering'),
            onPressed: _chooseHistoryFilter,
            color: filter.length > 1 || filter['key'] != 'all'
                ? theme.colorScheme.primary
                : theme.disabledColor,
            icon: const Icon(Icons.tune, size: 20),
          ),
        ],
      ),
    );
  }

  Future<void> _switchAccount() async {
    if (_switchingAccount) return;
    final messenger = ScaffoldMessenger.of(context);
    final state = AppScope.of(context);
    final identity = _tradeContextIdentity(state);
    final choices = state.accounts
        .where((a) => num.tryParse(textValue(a['type'])) != 3)
        .toList();
    var refresh = false;
    _switchingAccount = true;
    try {
      final account = await _showPositionAccountChoices(state, choices);
      if (account == null ||
          !mounted ||
          !(ModalRoute.of(context)?.isCurrent ?? true) ||
          identity != _tradeContextIdentity(AppScope.of(context)) ||
          !state.loggedIn ||
          _isTradeAccountCurrent(state, account)) {
        return;
      }
      refresh = true;
      setState(() {
        _loading = true;
        _positionV3SummaryRevision++;
        _positionV3OrderSummary = null;
        _resetPositionV3BadgeReads(clearCounts: true);
      });
      try {
        await state.switchAccount(account);
      } catch (error) {
        if (_operationCurrent(identity)) {
          messenger.showSnackBar(SnackBar(content: Text('$error')));
        }
      }
    } finally {
      _switchingAccount = false;
      if (refresh &&
          mounted &&
          identical(AppScope.of(context), state) &&
          (ModalRoute.of(context)?.isCurrent ?? true)) {
        unawaited(_load());
      }
    }
  }

  String _positionAccountNetWorth(AppState app, Map<String, dynamic> account) {
    final equity = textValue(account['equity']);
    final amount = equity.isEmpty
        ? (marketNumber(account['balance']) ?? 0) +
              (marketNumber(account['float_profit']) ?? 0)
        : marketNumber(equity);
    final currency = textValue(account['currency']);
    final prefix = currency.isEmpty || currency == 'USD' ? r'$' : '$currency ';
    final value = amount?.isFinite == true
        ? '$prefix${NumberFormat('#,##0.00', 'en_US').format(amount)}'
        : '--';
    return '${app.t('net_worth')}${widget.modern ? '：' : ': '}$value';
  }

  Future<Map<String, dynamic>?> _showPositionAccountChoices(
    AppState app,
    List<Map<String, dynamic>> choices,
  ) => showGeneralDialog<Map<String, dynamic>>(
    context: context,
    barrierDismissible: true,
    barrierLabel: app.t('cancel'),
    barrierColor: widget.modern
        ? const Color(0x8f111318)
        : configuredColor(context, 'var(--color-popup-overlay)'),
    pageBuilder: (dialogContext, _, _) {
      final modern = widget.modern;
      final brand = configuredColor(dialogContext, 'var(--color-theme)');
      final ordered = modern
          ? [
              ...choices.where((a) => '${a['type']}' != '1'),
              ...choices.where((a) => '${a['type']}' == '1'),
            ]
          : choices;
      void close() {
        if (ModalRoute.of(dialogContext)?.isCurrent == true) {
          Navigator.pop(dialogContext);
        }
      }

      return Align(
        alignment: Alignment.topCenter,
        child: Material(
          color: configuredColor(
            dialogContext,
            modern ? 'var(--color-bg-card-2)' : 'var(--color-bg)',
          ),
          borderRadius: BorderRadius.vertical(
            bottom: Radius.circular(modern ? 18 : 12),
          ),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            bottom: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _positionAccountHeader(
                  dialogContext,
                  app,
                  expanded: true,
                  onToggle: close,
                  onDeposit: modern
                      ? () {
                          if (ModalRoute.of(dialogContext)?.isCurrent != true) {
                            return;
                          }
                          close();
                          openLink(context, '/mine/wallet/diposit');
                        }
                      : null,
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: modern
                        ? const EdgeInsets.fromLTRB(15.38, 15, 15.38, 11)
                        : const EdgeInsets.all(16),
                    children: [
                      for (final (index, account) in ordered.indexed) ...[
                        if (index > 0) SizedBox(height: modern ? 8 : 12),
                        _positionAccountChoice(
                          dialogContext,
                          app,
                          account,
                          brand,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _positionAccountChoice(
    BuildContext context,
    AppState app,
    Map<String, dynamic> account,
    Color brand,
  ) {
    final modern = widget.modern;
    final current = _isTradeAccountCurrent(app, account);
    final textColor = modern && current
        ? brand
        : configuredColor(context, 'var(--color-text)');
    final radius = BorderRadius.circular(modern ? 8 : 12);
    return Semantics(
      selected: current,
      button: true,
      child: InkWell(
        onTap: () {
          if (ModalRoute.of(context)?.isCurrent == true) {
            Navigator.pop(context, current ? null : account);
          }
        },
        borderRadius: radius,
        child: Ink(
          padding: modern
              ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
              : const EdgeInsets.fromLTRB(22, 18, 20, 18),
          decoration: BoxDecoration(
            color: current
                ? brand.withValues(alpha: .1)
                : configuredColor(context, 'var(--color-bg-card)'),
            borderRadius: radius,
            border: modern
                ? Border.all(color: current ? brand : Colors.transparent)
                : null,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: modern ? 32 : 21),
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Text(
                    _tradeAccountLabel(app, account),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 14,
                      height: 20 / 14,
                      fontWeight: modern ? FontWeight.w400 : FontWeight.w500,
                    ),
                  ),
                ),
                Flexible(
                  child: Text(
                    _positionAccountNetWorth(app, account),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: modern
                          ? textColor
                          : configuredColor(context, 'var(--color-text-2)'),
                      fontSize: 14,
                      height: 20 / 14,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _positionAccountHeader(
    BuildContext context,
    AppState app, {
    bool expanded = false,
    required VoidCallback onToggle,
    VoidCallback? onDeposit,
  }) {
    final modern = widget.modern;
    final v3 = _positionV3UsesLayout;
    final name = textValue(app.account['label']);
    final id = textValue(app.account['id']);
    final label = v3 && id.isNotEmpty
        ? _tradeAccountLabel(app, app.account)
        : name.isNotEmpty
        ? name
        : app.t('account');
    final brand = configuredColor(context, 'var(--color-theme)');
    return Container(
      constraints: BoxConstraints(
        minHeight: v3
            ? 56
            : modern
            ? 55.77
            : 0,
      ),
      padding: modern
          ? EdgeInsets.symmetric(horizontal: v3 ? 16 : 15.38)
          : EdgeInsets.fromLTRB(expanded ? 16 : 14, 14, expanded ? 16 : 14, 0),
      decoration: modern
          ? BoxDecoration(
              color: expanded
                  ? null
                  : v3
                  ? _positionV3Colors(context).page
                  : configuredColor(context, 'var(--color-bg-2)'),
              border: Border(
                bottom: BorderSide(
                  width: .5,
                  color: configuredColor(context, 'var(--color-border)'),
                ),
              ),
            )
          : null,
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: InkWell(
              onTap: onToggle,
              child: Row(
                spacing: v3
                    ? 6
                    : modern
                    ? 12
                    : 4,
                children: [
                  Flexible(
                    child: Text(
                      id.isEmpty ? label : '$label${modern ? '' : ' '}($id)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: modern && !v3 ? 20 : 18,
                        fontWeight: modern && !v3
                            ? FontWeight.w700
                            : FontWeight.w500,
                        height: modern && !v3 ? 1.6 : 1.2,
                      ),
                    ),
                  ),
                  if (modern)
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: v3 ? 16 : 20,
                    )
                  else
                    RotatedBox(
                      quarterTurns: expanded ? 2 : 0,
                      child: S86Image(
                        'assets/images/positionmanager/position_chevron${Theme.of(context).brightness == Brightness.dark ? '_dark' : ''}.svg',
                        width: 18,
                        height: 18,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (onDeposit != null)
            Semantics(
              button: true,
              child: Material(
                color: brand,
                borderRadius: BorderRadius.circular(4),
                child: InkWell(
                  onTap: onDeposit,
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    constraints: BoxConstraints(
                      minWidth: 68,
                      minHeight: v3 ? 32 : 28,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    alignment: Alignment.center,
                    child: Text(
                      app.t('charge'),
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool _operationCurrent(String identity, {Route<dynamic>? editor}) {
    if (!mounted || identity != _identity) return false;
    final route = ModalRoute.of(context);
    final isCurrent = editor == null
        ? (route?.isCurrent ?? true)
        : editor.isCurrent && (route?.isActive ?? true);
    if (!isCurrent) return false;
    final app = AppScope.of(context);
    return identity == _tradeContextIdentity(app);
  }

  Future<List<Map<String, dynamic>>> _allOrders({
    required bool pending,
    bool history = false,
  }) async {
    final app = AppScope.of(context), rows = <Map<String, dynamic>>[];
    final owner = _tradeContextIdentity(app);
    final accountId = app.account['id'], accountType = app.account['type'];
    var offset = 0;
    final pages = <String>{};
    while (true) {
      final query = <String, dynamic>{
        'account_id': accountId,
        'account_type': accountType,
        'offset': offset,
        'limit': 100,
      };
      final path = pending
          ? '/violet/api/transaction/orders/pending/${history ? 'history/' : ''}list'
          : '/violet/api/transaction/orders/position/list';
      final data = asMap(
        await (history
            ? app.api.post(path, query)
            : app.api.get(path, query: query)),
      );
      if (!mounted || owner != _tradeContextIdentity(app)) return [];
      final batch = asMaps(data['orders'] ?? data['pendings'] ?? data['list']);
      if (batch.isEmpty) break;
      final page = batch
          .map((e) => '${e['position_id'] ?? e['order_id'] ?? e['order_no']}')
          .join(',');
      if (!pages.add(page)) throw StateError('订单分页未前进，请刷新后重试');
      rows.addAll(batch);
      offset += batch.length;
      final count = int.tryParse(textValue(data['count']));
      if (batch.length < 100 || count != null && offset >= count) break;
    }
    return rows;
  }

  void Function() _watchEditedPosition(
    AppState app,
    String owner,
    Route<dynamic> route,
    Map<String, dynamic> position, {
    Stream<Map<String, dynamic>>? edits,
    ValueChanged<Object?>? onLots,
    VoidCallback? onClosed,
    bool Function()? canDismiss,
  }) {
    final id = textValue(position['position_id']);
    var reading = false, stopped = false;
    bool current() =>
        !stopped &&
        mounted &&
        route.isActive &&
        owner == _tradeContextIdentity(app);
    Future<void> verify() async {
      if (!current() || id.isEmpty || reading) return;
      reading = true;
      try {
        final rows = await _readPositionPages(app, current);
        if (!mounted || !current() || rows == null) return;
        final row = rows
            .where(
              (row) =>
                  textValue(row['position_id']) == id &&
                  row['symbol'] == position['symbol'],
            )
            .firstOrNull;
        if (row != null) {
          onLots?.call(row['lots']);
          return;
        }
        onClosed?.call();
        if (canDismiss?.call() == false) return;
        stopped = true;
        route.navigator?.removeRoute(route);
        showMessage(context, app.t('position_manager.pm_closed_notice'));
      } on ApiException {
        return;
      } finally {
        reading = false;
      }
    }

    void identityChanged() {
      if (current() || stopped) return;
      stopped = true;
      if (route.isActive) route.navigator?.removeRoute(route);
    }

    app.addListener(identityChanged);
    final timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(verify()),
    );
    final events =
        (edits ??
                (app.platform == 'GTS2'
                    ? _realtime?.events
                    : app.mt5Market.privateFrames))
            ?.listen((_) => unawaited(verify()));
    unawaited(verify());
    return () {
      stopped = true;
      app.removeListener(identityChanged);
      timer.cancel();
      unawaited(events?.cancel());
    };
  }

  Future<void> _positionAction(
    Map<String, dynamic> selected, {
    required bool cancel,
    bool allowQuickClose = true,
  }) => _executePositionOperation(cancel ? 'cancelPending' : 'closeOut', [
    selected,
  ], allowQuickClose: allowQuickClose);

  Future<List<Map<String, dynamic>>>? _loadPositionEditFx(
    AppState app,
    Map<String, dynamic> detail,
    String accountCurrency,
  ) {
    final profit = _positionProfitCurrency(detail);
    if (profit.isEmpty) return null;
    if (app.platform == 'GTS2') {
      if (accountCurrency.isEmpty || profit == accountCurrency) return null;
      return loadMarketItems(context, category: 'Forex');
    }
    final margin = textValue(detail['currency_margin']).toUpperCase();
    if (margin.isEmpty || profit == 'USD' && margin == 'USD') return null;
    return app.api
        .get(
          '/violet/marketdata/get_symbols_data',
          query: {'platform': 'MT5', 'need_points': false, 'limit': 1000},
        )
        .then((data) => asMaps(asMap(data)['symbols']));
  }

  OverlayEntry _showPositionEditorLoading(String label) {
    final scrim = configuredColor(context, 'var(--color-popup-overlay)');
    final background = configuredColor(context, 'var(--color-popup-bg)');
    final entry = OverlayEntry(
      builder: (context) => Stack(
        key: const ValueKey('position-tpsl-opening'),
        fit: StackFit.expand,
        children: [
          ModalBarrier(color: scrim, dismissible: false),
          Center(
            child: Semantics(
              container: true,
              liveRegion: true,
              child: Material(
                color: background,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const ExcludeSemantics(
                        child: SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(label),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(entry);
    return entry;
  }

  void _hidePositionEditorLoading() {
    final entry = _positionEditorLoading;
    _positionEditorLoading = null;
    entry?.remove();
    entry?.dispose();
  }

  Future<void> _executePositionOperation(
    String action,
    List<Map<String, dynamic>> selected, {
    bool batch = false,
    bool allowQuickClose = false,
    bool requireBatchEntryPreference = true,
    VoidCallback? onSuccess,
  }) async {
    if (_writing || selected.isEmpty) return;
    final app = AppScope.of(context),
        identity = _identity,
        key = _tradeAccountKey(context);
    final resultHost = TradeResultScope._of(context);
    final origin = ModalRoute.of(context);
    final nativeTpsl = _positionV3UsesLayout && action == 'updateTpsl';
    final nativeBatchClose =
        _positionV3UsesLayout && batch && action == 'closeOut';
    final nativePending = _positionV3UsesLayout && !batch;
    final openedTab = _tab, openedSymbol = widget.symbol;
    OverlayEntry? opening;
    Route<dynamic>? editRoute;
    bool ownsOpening() =>
        opening == null || identical(opening, _positionEditorLoading);
    void finishOpening() {
      if (opening == null) return;
      setState(_hidePositionEditorLoading);
      opening = null;
    }

    bool current() =>
        ownsOpening() &&
        (!nativeTpsl || (_tab == openedTab && widget.symbol == openedSymbol)) &&
        _operationCurrent(identity, editor: editRoute);
    final style = widget.modern ? 'positionmanager2' : 'positionmanager';
    if (!app.loggedIn || !['GTS2', 'MT5'].contains(app.platform)) return;
    final cancelWithoutRealtime =
        app.platform == 'GTS2' && action == 'cancelPending';
    final cancelClocks = <String, (int, Stopwatch)>{};
    int cancellationTime(String symbol) {
      final clock = cancelClocks[symbol];
      return clock == null ? 0 : clock.$1 + clock.$2.elapsedMilliseconds;
    }

    if (app.user['mt5_terminal_customer'] == true ||
        '${app.account['trading_channel']}' == '2') {
      showMessage(context, '此账户须在 MetaTrader 5 终端交易');
      return;
    }
    setState(() {
      _writing = true;
      _actionMessage = null;
      _operationOutcome = null;
      _operationItems = [];
    });
    Gts2TradeSession? session;
    Gts2WriteConfirmation? confirmation;
    var writeStarted = false, writeInFlight = false;
    var succeeded = false, showBatchResult = false;
    String? operationId;
    Future<String?> reportFailure(Object error, {bool inline = false}) async {
      // 确定的业务拒绝可以结束单笔；批量已完成项目与网络未知事实必须保留。
      final id = operationId;
      if (id != null && !writeStarted) await _pendingTrades.clear(key, id);
      if (id != null &&
          writeInFlight &&
          error is ApiException &&
          !error.sessionExpired &&
          !error.outcomeUnknown &&
          (error.code ?? 0) > 0 &&
          error.code != 150000) {
        final existing = _pendingTrades.records[key];
        if (asMap(existing?['request'])['_action'] == 'batchCancel') {
          final items = asMaps(existing?['items']);
          for (var i = 0; i < items.length; i++) {
            if (items[i]['state'] == 'sending') {
              items[i] = {
                ...items[i],
                'state': 'failed',
                'message': error.message,
              };
            }
          }
          if (existing != null &&
              PendingTradeStore.operationId(existing) == id) {
            await _pendingTrades.save(key, id, {...existing, 'items': items});
          }
          if (current()) {
            await _reconcilePositionRecord(key, identity, expectedId: id);
          }
        } else {
          await _pendingTrades.clear(key, id);
        }
      }
      final unresolved =
          writeStarted && _pendingTrades.records.containsKey(key);
      if (inline && current()) {
        if (!unresolved) {
          return switch (error) {
            ApiException(:final message) => message,
            StateError(:final message) => message,
            _ => app.t('request_error'),
          };
        }
        final refreshed = await _load(
          keepSnapshot: true,
          completePositions: true,
        );
        final record = _pendingTrades.records[key];
        final request = asMap(record?['request']);
        if (id != null &&
            refreshed &&
            current() &&
            PendingTradeStore.operationId(record) == id &&
            _items.any((row) => doesTradeCommandMatch(action, row, request)) &&
            await _pendingTrades.clear(key, id, expected: record)) {
          if (mounted && current()) {
            succeeded = true;
            showMessage(context, app.t('updateSuccess'));
          }
          return null;
        }
      }
      if (mounted && identity == _identity) {
        setState(
          () => _actionMessage = unresolved
              ? '请求结果待确认，后续项目未继续提交，请查询结果，勿重复操作。\n$error'
              : '$error',
        );
        if (nativeBatchClose && !unresolved) return null;
        if (resultHost != null && writeStarted) {
          final saved = asMap(_pendingTrades.records[key]?['request']);
          resultHost.notice(
            app,
            identity,
            _pendingTrades.records.containsKey(key) ? 'unknown' : 'fail',
            action,
            saved.isEmpty ? selected.first : saved,
            detail: _actionMessage,
          );
        } else {
          showMessage(context, _actionMessage!);
        }
      }
      return null;
    }

    final releasePending = _pendingTrades.retain(key);
    try {
      if (nativeTpsl) {
        opening = _positionEditorLoading = _showPositionEditorLoading(
          app.t('loading'),
        );
      }
      var quickClose = false;
      if (action == 'closeOut') {
        final preferences = await SharedPreferences.getInstance();
        // 从持久层恢复执行偏好，避免平台写失败后消费旧版偏好组件已更新的缓存。
        await preferences.reload();
        if (!current()) return;
        final batchEnabled = preferences.getBool('s86.batchClose') ?? true;
        if (batch && requireBatchEntryPreference && !batchEnabled) {
          setState(() {
            _batchClose = false;
            _batchMode = false;
            _selectedIds.clear();
          });
          return;
        }
        quickClose =
            !batch &&
            allowQuickClose &&
            (preferences.getBool('s86.simpleClose') ?? true);
      }
      await _pendingTrades.load(key);
      if (nativeTpsl && !current()) return;
      if (_pendingTrades.records.containsKey(key)) {
        throw StateError('上一笔交易结果待确认，请先查询结果');
      }
      final pending = action == 'editPending' || action == 'cancelPending';
      final currentRows = await _allOrders(pending: pending);
      if (!current()) return;
      String idOf(Map<String, dynamic> row) => textValue(
        pending
            ? row['order_id'] ?? row['order_number'] ?? row['order_no']
            : row['position_id'],
      );
      final targets = <Map<String, dynamic>>[];
      final seen = <String>{};
      for (final item in selected) {
        final id = idOf(item);
        final current = currentRows
            .where((row) => idOf(row) == id && row['symbol'] == item['symbol'])
            .firstOrNull;
        if (current == null || !seen.add(id)) {
          throw StateError('所选订单已变化，请刷新后重试');
        }
        targets.add({...item, ...current});
      }
      final symbols = targets
          .map((e) => textValue(e['symbol']))
          .toSet()
          .toList();
      if (symbols.any((symbol) => symbol.isEmpty)) throw StateError('订单缺少交易品种');
      final rules = <String, Map<String, dynamic>>{},
          quotes = <String, Map<String, dynamic>>{};
      for (final symbol in symbols) {
        final data = asMap(
          await app.api.get(
            app.platform == 'GTS2'
                ? '/violet/quotepush/quote/symbol/detail'
                : '/violet/marketdata/symbols/${Uri.encodeComponent(symbol)}',
            query: app.platform == 'GTS2' ? {'symbol': symbol} : null,
          ),
        );
        if (!current()) return;
        if (cancelWithoutRealtime) {
          final time = marketNumber(data['serverTime']);
          if (time != null && time > 0) {
            cancelClocks[symbol] = (
              (time < 1e12 ? time * 1000 : time).round(),
              Stopwatch()..start(),
            );
          }
        }
        final detail = app.platform == 'GTS2' ? asMap(data['view']) : data;
        if (textValue(detail['symbol']) != symbol) {
          throw StateError('交易规则品种不匹配');
        }
        if (app.platform == 'MT5') {
          final contract = asMap(
            await app.api.get(
              '/violet/marketdata/get_symbol_detail',
              query: {'symbol': symbol, 'platform': 'MT5'},
            ),
          );
          rules[symbol] = {...contract, ...detail};
        } else {
          rules[symbol] = detail;
        }
        if (app.platform == 'MT5') quotes[symbol] = data;
      }
      if (!current()) return;
      if (app.platform == 'GTS2' && !cancelWithoutRealtime) {
        session = widget.sessionFactory?.call(app) ?? Gts2TradeSession(app);
        await session.connectSymbols(symbols);
        for (final symbol in symbols) {
          session.quoteTimeoutSeconds = marketNumber(
            asMap(rules[symbol]?['trading'])['quoteTimeout'],
          );
          quotes[symbol] = await session.waitForFreshQuote(symbol: symbol);
        }
      }
      if (!current()) return;
      var values = <String, dynamic>{};
      if (quickClose) {
        final target = targets.single;
        final deviation = await readTradeDeviationPreference(
          app.platform,
          textValue(target['symbol']),
        );
        if (!current()) return;
        values = {
          'lots': textValue(target['lots']).replaceFirst(RegExp(r'^-'), ''),
        };
        if (deviation != null) values['max_deviation_points'] = deviation;
      }
      Future<void> submit(Map<String, dynamic> values) async {
        final expiryMs = action == 'editPending'
            ? (values['expire_time'] as int) * 1000
            : 0;
        // 确认弹层期间持仓与报价仍可变化；再次读权威订单，不沿用过期可平手数。
        final latestRows = nativeTpsl
            ? await _readPositionPages(app, current)
            : await _allOrders(pending: pending);
        if (!current()) return;
        if (latestRows == null) throw StateError('持仓未确认，请稍后重试');
        final requests = <Map<String, dynamic>>[];
        for (var index = 0; index < targets.length; index++) {
          final old = targets[index];
          final current = latestRows
              .where(
                (row) =>
                    idOf(row) == idOf(old) && row['symbol'] == old['symbol'],
              )
              .firstOrNull;
          if (current == null ||
              textValue(current['direction']) != textValue(old['direction'])) {
            throw StateError('所选订单已变化，请刷新后重试');
          }
          final target = {...old, ...current};
          targets[index] = target;
          final symbol = textValue(target['symbol']), detail = rules[symbol]!;
          Map<String, dynamic> quote;
          if (cancelWithoutRealtime) {
            quote = const {};
          } else if (app.platform == 'GTS2') {
            final live = session!;
            live.quoteTimeoutSeconds = marketNumber(
              asMap(detail['trading'])['quoteTimeout'],
            );
            quote = await live.waitForFreshQuote(symbol: symbol);
          } else {
            quote = asMap(
              await app.api.get(
                '/violet/marketdata/symbols/${Uri.encodeComponent(symbol)}',
              ),
            );
            rules[symbol] = {...detail, ...quote};
          }
          quotes[symbol] = quote;
          final direction = int.tryParse(textValue(target['direction']));
          if (direction != 0 && direction != 1) throw StateError('订单方向无效');
          if (app.platform == 'GTS2') {
            final error = validateGts2TradeGate(
              detail: detail,
              quote: quote,
              account: app.account,
              nowMs: cancelWithoutRealtime
                  ? cancellationTime(symbol)
                  : session!.nowMs,
              ready: session?.ready ?? false,
              direction: direction!,
              action: action,
            );
            if (error != null) throw StateError(app.t(error));
          } else {
            final error = validateMt5PositionGate(
              account: app.account,
              info: {...detail, ...quote},
            );
            if (error != null) throw StateError(error);
          }
          final input = batch
              ? <String, dynamic>{
                  'lots': textValue(target['lots']).replaceFirst('-', ''),
                }
              : values;
          if (action == 'closeOut') {
            final volume = asMap(detail['volume']);
            if (!validPositionCloseVolume(
              textValue(input['lots']),
              target['lots'],
              volume['min'] ?? detail['min_lot'] ?? target['min_lots'],
              volume['step'] ?? detail['step_lot'] ?? target['step_lot'],
            )) {
              throw StateError('平仓手数须符合当前可平手数、最小值和步长，输入不会自动截位');
            }
          }
          if (action == 'updateTpsl' || action == 'editPending') {
            final mode = action == 'editPending'
                ? resolvePendingMode(target)
                : 0;
            if (mode == null) throw StateError('挂单类型尚未确认');
            final tp = input['use_tp'] == true
                ? textValue(input['take_profit'])
                : null;
            final sl = input['use_sl'] == true
                ? textValue(input['stop_loss'])
                : null;
            final error = app.platform == 'GTS2'
                ? validateGts2OrderPrices(
                    detail: detail,
                    quote: quote,
                    direction: direction!,
                    mode: mode,
                    pendingPrice: textValue(input['price']),
                    takeProfit: tp,
                    stopLoss: sl,
                    expiryMs: expiryMs,
                    nowMs: session!.nowMs,
                  )
                : validateMt5OrderPrices(
                    info: {...detail, ...quote},
                    direction: direction!,
                    mode: mode,
                    pendingPrice: textValue(input['price']),
                    takeProfit: tp,
                    stopLoss: sl,
                    expiryMs: expiryMs,
                    nowMs: DateTime.now().millisecondsSinceEpoch,
                  );
            if (error != null) throw StateError(app.t(error));
          }
          final params = buildPositionCommand(
            action: action,
            order: target,
            values: input,
          );
          if (action == 'closeOut' && !batch) {
            final digits = int.tryParse(textValue(detail['digits']));
            final price = marketNumber(quote[direction == 0 ? 'bid' : 'ask']);
            if (digits == null ||
                digits < 0 ||
                digits > 12 ||
                price == null ||
                price <= 0) {
              throw StateError('平仓报价未确认');
            }
            params['price'] = price.toStringAsFixed(digits);
            if (input['max_deviation_points'] != null) {
              params['max_deviation_points'] = input['max_deviation_points'];
            }
          }
          requests.add(params);
        }
        if (!current()) return;
        final title = action == 'closeOut'
            ? (batch ? '批量平仓' : '平仓确认')
            : action == 'cancelPending'
            ? (batch ? '批量撤单' : '撤销挂单')
            : action == 'editPending'
            ? '修改挂单'
            : '修改止盈止损';
        if (action != 'closeOut' && !nativeTpsl && !nativePending) {
          if (!mounted) return;
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(title),
              content: Text(
                '账户 ${app.account['id']}\n${requests.map((r) => '${r['symbol'] ?? targets.single['symbol']} #${r['position_id'] ?? r['order_id']}${r['lots'] != null ? ' · ${r['lots']} 手' : ''}').join('\n')}',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: Text(app.t('cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: Text(app.t('confirm')),
                ),
              ],
            ),
          );
          if (confirmed != true || !current()) return;
        }
        // 提交前重查每个品种的时效/休市门禁；快捷与表单路径共用同一校验。
        final finalRows = nativeTpsl
            ? latestRows
            : await _allOrders(pending: pending);
        if (!current()) return;
        for (final target in targets) {
          final symbol = textValue(target['symbol']), detail = rules[symbol]!;
          final finalOrder = finalRows
              .where(
                (row) =>
                    idOf(row) == idOf(target) &&
                    row['symbol'] == symbol &&
                    textValue(row['direction']) ==
                        textValue(target['direction']),
              )
              .firstOrNull;
          if (finalOrder == null) throw StateError('订单在确认期间已变化，请刷新后重试');
          final params = requests.firstWhere(
            (r) =>
                textValue(r[pending ? 'order_id' : 'position_id']) ==
                idOf(target),
          );
          if (action == 'closeOut') {
            final volume = asMap(detail['volume']);
            if (!validPositionCloseVolume(
              textValue(params['lots']),
              finalOrder['lots'],
              volume['min'] ?? detail['min_lot'] ?? finalOrder['min_lots'],
              volume['step'] ?? detail['step_lot'] ?? finalOrder['step_lot'],
            )) {
              throw StateError('确认期间可平手数已变化');
            }
          }
          Map<String, dynamic> finalQuote;
          if (cancelWithoutRealtime) {
            finalQuote = const {};
          } else if (app.platform == 'GTS2') {
            final live = session!;
            live.quoteTimeoutSeconds = marketNumber(
              asMap(detail['trading'])['quoteTimeout'],
            );
            final quote = await live.waitForFreshQuote(symbol: symbol);
            finalQuote = quote;
            final gate = validateGts2TradeGate(
              detail: detail,
              quote: quote,
              account: app.account,
              nowMs: live.nowMs,
              ready: live.ready,
              direction: int.parse(textValue(target['direction'])),
              action: action,
            );
            if (gate != null) throw StateError(app.t(gate));
            if (action == 'closeOut' && !batch) {
              final digits = int.parse(textValue(detail['digits']));
              requests.single['price'] = marketNumber(
                quote[textValue(target['direction']) == '0' ? 'bid' : 'ask'],
              )!.toStringAsFixed(digits);
            }
          } else {
            finalQuote = asMap(
              await app.api.get(
                '/violet/marketdata/symbols/${Uri.encodeComponent(symbol)}',
              ),
            );
            final gate = validateMt5PositionGate(
              account: app.account,
              info: {...detail, ...finalQuote},
            );
            if (gate != null) throw StateError(gate);
            if (action == 'closeOut' && !batch) {
              final digits = int.tryParse(
                textValue(finalQuote['digits'] ?? detail['digits']),
              );
              final price = marketNumber(
                finalQuote[textValue(target['direction']) == '0'
                    ? 'bid'
                    : 'ask'],
              );
              if (digits == null ||
                  digits < 0 ||
                  digits > 12 ||
                  price == null ||
                  price <= 0) {
                throw StateError('平仓报价未确认');
              }
              requests.single['price'] = price.toStringAsFixed(digits);
            }
          }
          if (action == 'editPending' || action == 'updateTpsl') {
            final direction = int.parse(textValue(target['direction']));
            final mode = action == 'editPending'
                ? resolvePendingMode(target)!
                : 0;
            final error = app.platform == 'GTS2'
                ? validateGts2OrderPrices(
                    detail: detail,
                    quote: finalQuote,
                    direction: direction,
                    mode: mode,
                    pendingPrice: textValue(values['price']),
                    takeProfit: values['use_tp'] == true
                        ? textValue(values['take_profit'])
                        : null,
                    stopLoss: values['use_sl'] == true
                        ? textValue(values['stop_loss'])
                        : null,
                    expiryMs: expiryMs,
                    nowMs: session!.nowMs,
                  )
                : validateMt5OrderPrices(
                    info: {...detail, ...finalQuote},
                    direction: direction,
                    mode: mode,
                    pendingPrice: textValue(values['price']),
                    takeProfit: values['use_tp'] == true
                        ? textValue(values['take_profit'])
                        : null,
                    stopLoss: values['use_sl'] == true
                        ? textValue(values['stop_loss'])
                        : null,
                    expiryMs: expiryMs,
                    nowMs: DateTime.now().millisecondsSinceEpoch,
                  );
            if (error != null) throw StateError(app.t(error));
          }
        }
        if (!current()) return;
        final operation = batch
            ? (action == 'closeOut' ? 'batchClose' : 'batchCancel')
            : action;
        void ensureWriteAllowed() {
          if (!current()) {
            throw const ApiException('账户或页面已改变，未继续发送交易', -2);
          }
          for (final target in targets) {
            final symbol = textValue(target['symbol']);
            if (app.platform != 'GTS2') {
              final gate = validateMt5PositionGate(
                account: app.account,
                info: {...rules[symbol]!, ...?quotes[symbol]},
              );
              if (gate != null) throw StateError(gate);
              continue;
            }
            final currentQuote =
                session?.quotes[symbol] ?? const <String, dynamic>{};
            final gate = validateGts2TradeGate(
              detail: rules[symbol]!,
              quote: currentQuote,
              account: app.account,
              nowMs: cancelWithoutRealtime
                  ? cancellationTime(symbol)
                  : session!.nowMs,
              ready: session?.canTrade ?? false,
              direction: int.parse(textValue(target['direction'])),
              action: action,
            );
            if (gate != null) throw StateError(app.t(gate));
            if (action == 'editPending' || action == 'updateTpsl') {
              final error = validateGts2OrderPrices(
                detail: rules[symbol]!,
                quote: currentQuote,
                direction: int.parse(textValue(target['direction'])),
                mode: action == 'editPending' ? resolvePendingMode(target)! : 0,
                pendingPrice: textValue(values['price']),
                takeProfit: values['use_tp'] == true
                    ? textValue(values['take_profit'])
                    : null,
                stopLoss: values['use_sl'] == true
                    ? textValue(values['stop_loss'])
                    : null,
                expiryMs: expiryMs,
                nowMs: session!.nowMs,
              );
              if (error != null) throw StateError(app.t(error));
            }
          }
        }

        final request = <String, dynamic>{
          '_action': operation,
          if (batch) 'positions': requests else ...requests.single,
        };
        var record = <String, dynamic>{
          'request': request,
          'orders': targets,
          'created_at': DateTime.now().millisecondsSinceEpoch,
          'items': [
            for (final params in requests)
              {'request': params, 'state': 'unsent'},
          ],
        };
        final id = await _pendingTrades.reserve(key, record);
        if (id == null) throw StateError('此账户有交易正在处理');
        operationId = id;
        record = {...record, 'operation_id': id};
        if (!current()) {
          await _pendingTrades.clear(key, id);
          return;
        }
        if (operation == 'batchCancel') {
          final items = asMaps(record['items']);
          for (var index = 0; index < items.length; index++) {
            if (!current()) break;
            ensureWriteAllowed();
            items[index] = {...items[index], 'state': 'sending'};
            record = {...record, 'items': items};
            await _pendingTrades.save(key, id, record);
            if (!current()) {
              items[index]['state'] = 'unsent';
              await _pendingTrades.save(key, id, {...record, 'items': items});
              break;
            }
            try {
              ensureWriteAllowed();
            } catch (_) {
              items[index]['state'] = 'unsent';
              await _pendingTrades.save(key, id, {...record, 'items': items});
              rethrow;
            }
            writeStarted = true;
            writeInFlight = true;
            final response = asMap(
              await app.api.post(
                '/violet/api/transaction/orders/delete',
                requests[index],
              ),
            );
            writeInFlight = false;
            items[index] = {
              ...items[index],
              'state': 'confirmed',
              'response': response,
              'message': '撤单成功',
            };
            record = {...record, 'items': items};
            await _pendingTrades.save(key, id, record);
          }
        } else {
          record = {
            ...record,
            'items': [
              for (final item in asMaps(record['items']))
                {...item, 'state': 'sending'},
            ],
          };
          await _pendingTrades.save(key, id, record);
          if (!current()) {
            await _pendingTrades.clear(key, id);
            return;
          }
          ensureWriteAllowed();
          final live = session;
          if (action == 'closeOut' && live != null) {
            confirmation = Gts2WriteConfirmation(live.events);
          }
          writeStarted = true;
          writeInFlight = true;
          final path = switch (action) {
            'closeOut' =>
              '/violet/api/transaction/orders/positions/close${batch ? '/batch' : ''}',
            'editPending' => '/violet/api/transaction/orders/pending/update',
            'updateTpsl' => '/violet/api/transaction/orders/position/update',
            _ => '/violet/api/transaction/orders/delete',
          };
          final response = asMap(
            await app.api.post(
              path,
              batch ? {'positions': requests} : requests.single,
            ),
          );
          writeInFlight = false;
          record = {...record, 'response': response};
          await _pendingTrades.save(key, id, record);
          if (action != 'closeOut') {
            record = {
              ...record,
              'items': [
                for (final item in asMaps(record['items']))
                  {...item, 'state': 'confirmed', 'message': '$title成功'},
              ],
            };
          } else if (batch) {
            final accepted = validateBatchCloseResponse(
              requests,
              response,
              platform: app.platform,
            );
            showBatchResult =
                nativeBatchClose &&
                !accepted.every(
                  (row) => asMap(row['status'])['code'] == 200162,
                );
            record = {
              ...record,
              'items': [
                for (final params in requests)
                  _closeResponseItem(
                    params,
                    accepted.firstWhere(
                      (row) =>
                          textValue(row['position_id']) ==
                          textValue(params['position_id']),
                    ),
                    batch: true,
                  ),
              ],
            };
          } else {
            record = {
              ...record,
              'items': [_closeResponseItem(requests.single, response)],
            };
          }
          await _pendingTrades.save(key, id, record);
        }
        if (nativeTpsl) {
          await _pendingTrades.clear(key, id);
          if (!current()) return;
          final sent = requests.single;
          final position = sent['position_id'];
          final previous = latestRows.firstWhere(
            (row) => idOf(row) == position,
          );
          bool stillPrevious() {
            final row = _items
                .where((row) => idOf(row) == position)
                .firstOrNull;
            if (row == null || doesTradeCommandMatch(action, row, sent)) {
              return false;
            }
            return const ['take_profit', 'stop_loss'].every((field) {
              final before = _R.parse(previous[field]);
              final after = _R.parse(row[field]);
              return before != null && after != null
                  ? before.compareTo(after) == 0
                  : textValue(previous[field]) == textValue(row[field]);
            });
          }

          var refreshed = await _load(
            keepSnapshot: true,
            completePositions: true,
          );
          if (refreshed && current() && stillPrevious()) {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            if (!current()) return;
            refreshed = await _load(
              keepSnapshot: true,
              completePositions: true,
            );
          }
          if (mounted && current()) {
            succeeded = refreshed;
            showMessage(
              context,
              !refreshed
                  ? '止盈止损已保存，持仓刷新失败，请下拉重试'
                  : stillPrevious()
                  ? '止盈止损已保存，持仓尚未同步，请稍后刷新'
                  : _items.any(
                      (row) => textValue(row['position_id']) == position,
                    )
                  ? app.t('updateSuccess')
                  : app.t('position_manager.pm_closed_notice'),
            );
          }
          return;
        }
        if (resultHost != null &&
            action == 'closeOut' &&
            !batch &&
            identity == _tradeContextIdentity(app)) {
          final ownedCollector = confirmation, ownedSession = session;
          confirmation = null;
          session = null;
          final task = resultHost.reconcile(
            app,
            identity,
            key,
            record,
            collector: ownedCollector,
            session: ownedSession,
            afterResult: onSuccess == null
                ? null
                : (value) => succeeded = value,
          );
          if (onSuccess == null) {
            resultHost.returnAfter(
              app,
              identity,
              origin,
              style,
              action,
              textValue(request['symbol']),
            );
          }
          await task;
        } else if (current()) {
          await _reconcilePositionRecord(
            key,
            identity,
            confirmation: confirmation,
            expectedId: id,
          );
          if (current()) {
            final stillPending = _pendingTrades.records.containsKey(key);
            succeeded = !stillPending && _operationOutcome == 'success';
            if (resultHost != null &&
                !showBatchResult &&
                (!nativeBatchClose || stillPending)) {
              resultHost.notice(
                app,
                identity,
                stillPending ? 'unknown' : _operationOutcome ?? 'success',
                operation,
                request,
                detail: _actionMessage,
              );
              if (onSuccess == null &&
                  !stillPending &&
                  action == 'editPending') {
                resultHost.returnAfter(
                  app,
                  identity,
                  origin,
                  style,
                  action,
                  textValue(request['symbol']),
                );
              }
            }
          }
        }
      }

      if (nativePending && action == 'cancelPending') {
        if (!mounted || !await _confirmPositionV3Cancel(targets.single)) return;
        if (!current()) return;
      }
      if (!batch && action != 'cancelPending' && !quickClose) {
        if (!mounted) return;
        final target = targets.single,
            detail = rules[textValue(target['symbol'])]!;
        final volume = asMap(detail['volume']);
        final editing = action != 'closeOut';
        final symbol = textValue(target['symbol']);
        final platform = app.platform;
        final accountCurrency = textValue(
          app.account['currency'],
        ).toUpperCase();
        final liveSession = session;
        final fx = editing
            ? _loadPositionEditFx(
                app,
                detail,
                accountCurrency,
              )?.onError<Object>((_, _) => const <Map<String, dynamic>>[])
            : null;
        void Function()? stopWatching;
        final editedLots = nativeTpsl ? ValueNotifier(target['lots']) : null;
        var editorDisposed = false;
        void finishWatching() {
          if (editorDisposed) return;
          editorDisposed = true;
          stopWatching?.call();
          editedLots?.dispose();
          if (identical(_stopPositionEditorWatch, finishWatching)) {
            _stopPositionEditorWatch = null;
          }
        }

        if (action == 'updateTpsl') _stopPositionEditorWatch = finishWatching;
        if (nativeTpsl) {
          finishOpening();
          _positionEditorOwner = identity;
          _positionRefreshQueued = false;
        }
        final edited = await showModalBottomSheet<Map<String, dynamic>>(
          context: context,
          isScrollControlled: true,
          isDismissible: !nativeTpsl,
          enableDrag: !nativeTpsl,
          showDragHandle: !editing,
          barrierColor: editing
              ? configuredColor(context, 'var(--color-popup-overlay)')
              : null,
          backgroundColor: editing
              ? configuredColor(context, 'var(--color-popup-bg)')
              : Theme.of(context).scaffoldBackgroundColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(editing && widget.modern ? 24 : 20),
            ),
          ),
          builder: (sheetContext) {
            final route = ModalRoute.of(sheetContext);
            if (nativeTpsl) editRoute = route;
            if (action == 'updateTpsl' &&
                route != null &&
                stopWatching == null) {
              stopWatching = _watchEditedPosition(
                app,
                identity,
                route,
                target,
                edits: nativeTpsl ? liveSession?.events : null,
                onLots: editedLots == null
                    ? null
                    : (lots) {
                        if (_R.parse(lots)?.abs().positive == true) {
                          editedLots.value = lots;
                        }
                      },
                onClosed: nativeTpsl
                    ? () => _positionRefreshQueued = true
                    : null,
                canDismiss: nativeTpsl ? () => !writeInFlight : null,
              );
            }
            TradeEditSheet sheet(
              Map<String, dynamic> order, [
              List<Map<String, dynamic>> fx = const [],
            ]) => TradeEditSheet(
              action: action,
              order: order,
              quote: quotes[symbol] ?? const {},
              modern: widget.modern,
              onSubmit: nativeTpsl
                  ? (draft) async {
                      if (!current()) return null;
                      writeStarted = writeInFlight = false;
                      operationId = null;
                      try {
                        await submit(draft);
                        return null;
                      } catch (error) {
                        return await reportFailure(error, inline: true);
                      }
                    }
                  : null,
              nowMs: () =>
                  liveSession?.nowMs ?? DateTime.now().millisecondsSinceEpoch,
              info: {
                ...detail,
                'step_lot': volume['step'] ?? detail['step_lot'],
              },
              quoteChanges: editing ? liveSession : null,
              readLiveQuote: editing
                  ? () {
                      if (!mounted || identity != _tradeContextIdentity(app)) {
                        return null;
                      }
                      if (liveSession == null) return quotes[symbol];
                      return liveSession.symbol == symbol
                          ? liveSession.freshDisplayTick
                          : null;
                    }
                  : null,
              buildPreview: editing
                  ? (quote, price, tp, sl) => buildPositionEditPreview(
                      platform: platform,
                      order: order,
                      detail: detail,
                      quote: quote,
                      pending: pending,
                      pendingPrice: price,
                      takeProfit: tp,
                      stopLoss: sl,
                      accountCurrency: accountCurrency,
                      fxQuotes: fx,
                      nowMs:
                          liveSession?.nowMs ??
                          DateTime.now().millisecondsSinceEpoch,
                    )
                  : null,
            );
            return editing
                ? FutureBuilder<List<Map<String, dynamic>>>(
                    future: fx,
                    builder: (_, snapshot) {
                      final conversions = snapshot.data ?? const [];
                      return editedLots == null
                          ? sheet(target, conversions)
                          : ValueListenableBuilder(
                              valueListenable: editedLots,
                              builder: (_, lots, _) =>
                                  sheet({...target, 'lots': lots}, conversions),
                            );
                    },
                  )
                : sheet(target);
          },
        ).whenComplete(finishWatching);
        if (nativeTpsl || edited == null || !current()) return;
        values = edited;
      }
      await submit(values);
    } catch (error) {
      if (ownsOpening()) {
        if (opening == null) {
          await reportFailure(error);
        } else {
          final showFailure = current();
          finishOpening();
          if (mounted && showFailure) {
            final message = switch (error) {
              _
                  when error is ApiConnectionException ||
                      error is TimeoutException ||
                      error is WebSocketChannelException ||
                      isIoConnectionError(error) =>
                app.t('network_connection_failed_retry'),
              ApiException(:final message) => message,
              StateError(:final message) => message,
              _ => app.t('please_try_again_later'),
            };
            showMessage(context, message);
          }
        }
      }
    } finally {
      releasePending();
      final ownsOperation = ownsOpening();
      final batchResult = showBatchResult ? List.of(_operationItems) : null;
      final queuedRefresh =
          ownsOperation &&
          nativeTpsl &&
          _positionEditorOwner == identity &&
          _positionRefreshQueued;
      if (ownsOperation && nativeTpsl && _positionEditorOwner == identity) {
        _positionEditorOwner = null;
        _positionRefreshQueued = false;
      }
      confirmation?.close();
      session?.dispose();
      if (ownsOperation && mounted && identity == _identity) {
        setState(() {
          if (opening != null) _hidePositionEditorLoading();
          _writing = false;
          if (!nativeBatchClose ||
              showBatchResult ||
              _pendingTrades.records.containsKey(key)) {
            _batchMode = false;
            _selectedIds.clear();
          }
        });
        if (!nativeTpsl || queuedRefresh) {
          await _load(
            keepSnapshot: nativeTpsl || nativeBatchClose,
            completePositions: nativeTpsl,
            refreshTabCounts: writeStarted || queuedRefresh,
            summaryAfterList:
                writeStarted &&
                (action == 'editPending' || action == 'cancelPending'),
          );
        }
        if (_operationCurrent(identity)) {
          if (succeeded) onSuccess?.call();
          if (batchResult?.isNotEmpty == true) {
            _showPositionV3BatchResult(batchResult!);
          }
        }
      }
    }
  }

  Map<String, dynamic> _closeResponseItem(
    Map<String, dynamic> request,
    Map<String, dynamic> response, {
    bool batch = false,
  }) {
    final status = asMap(response['status']);
    final code = batch ? status['code'] : 0;
    return {
      'request': request,
      'response': response,
      'state': code == 0 || code == 150000 ? 'accepted' : 'failed',
      if (code != 0 && code != 150000)
        'message': textValue(status['message'], '平仓未受理'),
    };
  }

  Future<Map<String, dynamic>> _queryCloseItem(
    Map<String, dynamic> item,
    int round, {
    Gts2WriteConfirmation? confirmation,
  }) async {
    final app = AppScope.of(context), request = asMap(item['request']);
    var response = asMap(item['response']);
    if (app.platform == 'GTS2') {
      final owner = _identity;
      final result = await _readGts2WriteRound(
        app,
        {...request, '_action': 'closeOut'},
        response,
        () => _operationCurrent(owner),
        direct: round > 0,
        collector: confirmation,
      );
      if (result == null) return item;
      return {
        ...item,
        'state': result.success ? 'confirmed' : 'failed',
        if (result.success)
          'deal': {'success': true, 'order_info': result.data},
        'message': result.success ? '平仓已成交' : result.message ?? '平仓未成交',
      };
    }
    if (app.platform == 'MT5') {
      var status = textValue(response['order_status'] ?? response['status']);
      if (response['status'] is Map) {
        status = response['order_id'] != null ? '1' : '0';
      }
      if (status == '0' && response['trader_id'] != null) {
        response = asMap(
          await app.api.get(
            '/violet/api/transaction/orders/status',
            query: {
              'id': response['trader_id'],
              'position_id': request['position_id'],
            },
          ),
        );
        status = textValue(response['status']);
      }
      if (status == '2') {
        return {
          ...item,
          'response': response,
          'state': 'failed',
          'message': textValue(
            response['business_error_msg'] ?? response['description'],
            '平仓未成交',
          ),
        };
      }
      if (status != '1' && response['order_id'] == null) {
        return {...item, 'response': response};
      }
    }
    final id = textValue(response['order_id']);
    if (!RegExp(r'^[1-9]\d*$').hasMatch(id)) {
      return {...item, 'message': '缺少可查询订单号，结果待确认'};
    }
    final rawTime = marketNumber(response['current_time']) ?? 0;
    final deal = asMap(
      await app.api.get(
        '/violet/api/transaction/orders/deal',
        query: {
          'order_id': id,
          'from_time': (rawTime >= 1e12 ? rawTime / 1000 : rawTime).floor(),
          if (round > 0) 'direct': 1,
        },
      ),
    );
    final info = asMap(deal['order_info']);
    if (info['order_id'] != null && textValue(info['order_id']) != id) {
      throw StateError('成交回查订单号不匹配');
    }
    if (deal['success'] == true) {
      return {
        ...item,
        'response': response,
        'state': 'confirmed',
        'deal': deal,
        'message': '平仓已成交',
      };
    }
    final status = textValue(info['order_status']);
    if ([
      'rejected',
      'stp_rejected',
      'stp_failed',
      'cancelled',
      'canceled',
      'deleted',
      'expired',
    ].contains(status)) {
      return {
        ...item,
        'response': response,
        'state': 'failed',
        'message': textValue(
          info['status_message'] ?? info['reject_message'],
          '平仓未成交',
        ),
      };
    }
    return {...item, 'response': response};
  }

  Future<void> _resumePositionOperation() async {
    if (_writing) return;
    final key = _tradeAccountKey(context), identity = _identity;
    final app = AppScope.of(context);
    final resultHost = TradeResultScope._of(context);
    setState(() => _writing = true);
    final session = _realtime;
    final confirmation = session == null
        ? null
        : Gts2WriteConfirmation(session.events);
    try {
      await _pendingTrades.load(key);
      if (!mounted || identity != _identity) return;
      final record = _pendingTrades.records[key];
      final request = asMap(record?['request']);
      final action = textValue(request['_action']);
      if (resultHost != null &&
          record != null &&
          const {'', 'closeOut', 'batchClose'}.contains(action)) {
        await resultHost.reconcile(
          app,
          identity,
          key,
          record,
          collector: confirmation,
        );
      } else {
        await _reconcilePositionRecord(
          key,
          identity,
          confirmation: confirmation,
        );
      }
    } catch (error) {
      if (mounted && identity == _identity) {
        setState(() => _actionMessage = '结果仍待核对：$error');
      }
    } finally {
      confirmation?.close();
      if (mounted && identity == _identity) {
        setState(() => _writing = false);
        await _load(
          keepSnapshot: _positionV3UsesLayout,
          summaryAfterList: true,
          refreshTabCounts: true,
        );
      }
    }
  }

  Future<void> _reconcilePositionRecord(
    String key,
    String identity, {
    Gts2WriteConfirmation? confirmation,
    String? expectedId,
  }) async {
    final app = AppScope.of(context);
    var record = _pendingTrades.records[key];
    final id = PendingTradeStore.operationId(record);
    if (record == null ||
        id == null ||
        (expectedId != null && expectedId != id)) {
      return;
    }
    var durable = record;
    bool current() =>
        _operationCurrent(identity) &&
        PendingTradeStore.operationId(_pendingTrades.records[key]) == id;
    final request = asMap(record['request']),
        action = textValue(request['_action']);
    if (action.isEmpty || request.containsKey('pending_type')) {
      if (current()) {
        await openLink(
          context,
          '/transaction2',
          params: {'symbol': request['symbol']},
        );
      }
      return;
    }
    var items = asMaps(record['items']);
    if (action == 'closeOut' &&
        (items.isEmpty ||
            items.any((item) => item['state'] == 'sending') &&
                record['response'] is Map)) {
      items = [_closeResponseItem(request, asMap(record['response']))];
    }
    if (items.isNotEmpty &&
        items.every(
          (item) => ['confirmed', 'failed', 'unsent'].contains(item['state']),
        )) {
      final cleared = await _pendingTrades.clear(key, id, expected: durable);
      if (cleared && _operationCurrent(identity)) {
        _publishOperationItems(items);
        await app.refreshUser().catchError((_) {});
      }
      return;
    }
    if ([
      'updateTpsl',
      'editPending',
      'cancelPending',
      'batchCancel',
    ].contains(action)) {
      final pending = action != 'updateTpsl';
      final active = await _allOrders(pending: pending);
      final history = pending
          ? await _allOrders(pending: true, history: true)
          : <Map<String, dynamic>>[];
      if (!current()) return;
      if (items.isEmpty) {
        items = [
          {'request': request, 'state': 'sending'},
        ];
      }
      for (var i = 0; i < items.length; i++) {
        if (['confirmed', 'failed', 'unsent'].contains(items[i]['state'])) {
          continue;
        }
        final params = asMap(items[i]['request']);
        final command = action == 'batchCancel' ? 'cancelPending' : action;
        final id = textValue(params[pending ? 'order_id' : 'position_id']);
        final row = active
            .where(
              (row) =>
                  textValue(
                    pending
                        ? row['order_id'] ?? row['order_no']
                        : row['position_id'],
                  ) ==
                  id,
            )
            .firstOrNull;
        if (row != null && doesTradeCommandMatch(command, row, params)) {
          items[i] = {
            ...items[i],
            'state': 'confirmed',
            'message': '当前订单已符合修改值',
          };
        } else if (command == 'cancelPending' && row == null) {
          final closed = history
              .where(
                (row) => textValue(row['order_id'] ?? row['order_no']) == id,
              )
              .firstOrNull;
          final status = textValue(
            closed?['order_status'] ?? closed?['status'],
          ).toLowerCase();
          if (['cancelled', 'canceled', 'deleted'].contains(status)) {
            items[i] = {
              ...items[i],
              'state': 'confirmed',
              'message': '已回查确认撤单',
            };
          } else if (['filled', 'expired', 'rejected'].contains(status)) {
            items[i] = {
              ...items[i],
              'state': 'failed',
              'message': '订单已$status，请查看历史记录',
            };
          }
        }
      }
      record = {...record, 'items': items};
      durable = await _pendingTrades.save(key, id, record, expected: durable);
    } else if (action == 'closeOut' || action == 'batchClose') {
      if ((items.isEmpty || items.any((item) => item['state'] == 'sending')) &&
          action == 'batchClose' &&
          record['response'] is Map) {
        final requests = asMaps(request['positions']);
        final rows = validateBatchCloseResponse(
          requests,
          asMap(record['response']),
          platform: app.platform,
        );
        items = [
          for (final params in requests)
            _closeResponseItem(
              params,
              rows.firstWhere(
                (row) =>
                    textValue(row['position_id']) ==
                    textValue(params['position_id']),
              ),
              batch: true,
            ),
        ];
      }
      final wait = Duration(seconds: action == 'batchClose' ? 8 : 1);
      final budget = Duration(seconds: action == 'batchClose' ? 120 : 20);
      final watch = Stopwatch()..start();
      Future<void> persisted = Future.value();
      Future<void> reconcileItem(int i) async {
        for (var round = 0; round < 15 && current(); round++) {
          if (items[i]['state'] != 'accepted') return;
          final remaining = budget - watch.elapsed;
          if (remaining <= Duration.zero) return;
          late final Map<String, dynamic> next;
          try {
            next = await _queryCloseItem(
              items[i],
              round,
              confirmation: confirmation,
            ).timeout(remaining);
          } catch (error) {
            if (error is ApiException && error.sessionExpired) rethrow;
            if (error is TimeoutException) return;
            if (!current()) return;
            items[i] = {...items[i], 'message': '$error'};
            if (round < 14) await Future<void>.delayed(wait);
            continue;
          }
          if (!current()) return;
          items[i] = next;
          final snapshot = record = {...record!, 'items': List.of(items)};
          persisted = persisted.then((_) async {
            durable = await _pendingTrades.save(
              key,
              id,
              snapshot,
              expected: durable,
            );
          });
          _publishOperationItems(items);
          await persisted;
          if (round < 14 && next['state'] == 'accepted') {
            await Future<void>.delayed(wait);
          }
        }
      }

      await Future.wait([
        for (var i = 0; i < items.length; i++) reconcileItem(i),
      ]);
      await persisted;
      if (!current()) return;
    }
    final terminal =
        items.isNotEmpty &&
        items.every(
          (item) => ['confirmed', 'failed', 'unsent'].contains(item['state']),
        );
    final cleared =
        terminal && await _pendingTrades.clear(key, id, expected: durable);
    if (_operationCurrent(identity)) {
      _publishOperationItems(items, unknown: !cleared);
      if (cleared) await app.refreshUser().catchError((_) {});
    }
  }

  void _publishOperationItems(
    List<Map<String, dynamic>> items, {
    bool unknown = false,
  }) {
    if (!mounted) return;
    setState(() {
      _operationItems = List.of(items);
      _operationOutcome = unknown
          ? 'unknown'
          : items.any((item) => item['state'] == 'failed')
          ? 'fail'
          : 'success';
      _actionMessage = [
        for (final item in items)
          '#${asMap(item['request'])['position_id'] ?? asMap(item['request'])['order_id']} · ${textValue(item['message'], item['state'] == 'unsent'
              ? '未提交'
              : item['state'] == 'confirmed'
              ? '操作成功'
              : item['state'] == 'failed'
              ? '操作失败'
              : '结果待确认')}',
        if (unknown) '未确认项目仍保留交易保护，请查询结果，勿重复提交。',
      ].join('\n');
    });
  }

  String _selectionId(Map<String, dynamic> item) => textValue(
    _tab == 'pendingOrder'
        ? item['order_id'] ?? item['order_number'] ?? item['order_no']
        : item['position_id'],
  );

  Future<void> _batchAction() async {
    final targets = _items
        .where((item) => _selectedIds.contains(_selectionId(item)))
        .toList();
    await _executePositionOperation(
      _tab == 'pendingOrder' ? 'cancelPending' : 'closeOut',
      targets,
      batch: true,
    );
  }

  void _showOrder(Map<String, dynamic> item) {
    final kind = _tab;
    if (_positionV3UsesLayout) {
      unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => PositionsPage(
              initialKind: kind,
              detailOrder: item,
              sessionFactory: widget.sessionFactory,
            ),
          ),
        ),
      );
      return;
    }
    if (widget.compactBar) _closeDetailOverlay();
    showS86OrderDetails(
      context,
      order: item,
      kind: kind,
      modern: widget.modern,
      onClose: _writing || kind != 'handleStash'
          ? null
          : () => _positionAction(item, cancel: false),
      onPartialClose: _writing || kind != 'handleStash'
          ? null
          : () => _positionAction(item, cancel: false, allowQuickClose: false),
      onCancel: _writing || kind != 'pendingOrder'
          ? null
          : () => _positionAction(item, cancel: true),
      onModify: _writing || !['handleStash', 'pendingOrder'].contains(kind)
          ? null
          : () => _executePositionOperation(
              kind == 'handleStash' ? 'updateTpsl' : 'editPending',
              [item],
            ),
    );
  }

  void _hideDetailOverlay() {
    if (_detailOverlay.isShowing) _detailOverlay.hide();
  }

  void _closeDetailOverlay() {
    setState(() => _hideDetailOverlay());
    if (_tab != 'handleStash') {
      setState(() {
        _tab = 'handleStash';
        _batchMode = false;
        _selectedIds.clear();
      });
      _load();
    }
  }

  Future<void> _closeSymbolPositions() async {
    if (_writing || _loading || _tab != 'handleStash' || _items.isEmpty) return;
    final targets = List<Map<String, dynamic>>.from(_items);
    final owner = _identity;
    final app = AppScope.of(context);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (!mounted || !_operationCurrent(owner)) return;
      if (!(prefs.getBool('s86.simpleClose') ?? true)) {
        final confirmed = await showModalBottomSheet<bool>(
          context: context,
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          builder: (sheet) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    app.t('market_close_all_positions'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '${widget.symbol} · ${targets.length} ${app.t('market_trade_count_unit')}',
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () => Navigator.pop(sheet, false),
                          child: Text(app.t('cancel')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.pop(sheet, true),
                          child: Text(app.t('confirm')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        if (confirmed != true || !_operationCurrent(owner)) return;
      }
      // 合约详情的全部平仓入口独立于“显示批量选择”偏好，执行仍复用同一校验器。
      await _executePositionOperation(
        'closeOut',
        targets,
        batch: true,
        requireBatchEntryPreference: false,
      );
    } catch (error) {
      if (mounted && owner == _identity) showMessage(context, '$error');
    }
  }

  Widget _detailPositionBar(BuildContext context) {
    final app = AppScope.of(context);
    if (!app.loggedIn) return const SizedBox.shrink();
    final facts = _tab == 'handleStash' && !_loading && _error == null;
    double? total(String key) =>
        _items.any((item) => marketNumber(item[key]) == null)
        ? null
        : _items.fold<double>(0, (sum, item) => sum + marketNumber(item[key])!);
    final lots = facts ? total('lots') : null;
    double? netProfit(Map<String, dynamic> item) {
      final profit = marketNumber(item['profit']);
      final rawInterest =
          item['swap'] ??
          item['overnight_interest'] ??
          item['overnightInterest'];
      final interest = rawInterest == null || rawInterest == ''
          ? 0.0
          : marketNumber(rawInterest);
      return profit == null || interest == null ? null : profit + interest;
    }

    final pnls = _items.map(netProfit).toList();
    final pnl = facts && !pnls.contains(null)
        ? pnls.fold<double>(0, (sum, item) => sum + item!)
        : null;
    return PopScope(
      canPop: !_detailOverlay.isShowing,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _closeDetailOverlay();
      },
      child: OverlayPortal(
        controller: _detailOverlay,
        overlayChildBuilder: (context) => Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: _closeDetailOverlay,
                child: const ColoredBox(color: Colors.black54),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Material(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  height: MediaQuery.sizeOf(context).height * .78,
                  child: SafeArea(
                    top: false,
                    child: Column(
                      children: [
                        ListTile(
                          title: Text(
                            widget.symbol ?? app.t('positions'),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          trailing: IconButton(
                            onPressed: _closeDetailOverlay,
                            icon: const Icon(Icons.close),
                          ),
                        ),
                        if (_tab == 'handleStash' &&
                            _items.isNotEmpty &&
                            app.user['mt5_terminal_customer'] != true &&
                            '${app.account['trading_channel']}' != '2')
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                key: const ValueKey(
                                  'market-close-all-positions',
                                ),
                                onPressed: _writing
                                    ? null
                                    : _closeSymbolPositions,
                                child: Text(
                                  app.t('market_close_all_positions'),
                                ),
                              ),
                            ),
                          ),
                        Expanded(child: _positionContent(context)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        child: InkWell(
          key: const ValueKey('market-detail-position-bar'),
          onTap: () => setState(() => _detailOverlay.show()),
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: Theme.of(context).dividerColor,
                  width: .5,
                ),
              ),
            ),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    app.t(
                      widget.modern
                          ? 'Market2.position_bar_count'
                          : 'market_positions_count',
                      args: {'count': facts ? _items.length : '--'},
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${app.t('market_total_lots')} ${lots?.toStringAsFixed(2) ?? '--'}${app.t('hand')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                Flexible(
                  child: Text(
                    '${app.t('total_profit_and_loss')} ${pnl == null ? '--' : '${pnl > 0 ? '+' : ''}${pnl.toStringAsFixed(2)}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: pnl == null || pnl == 0
                          ? null
                          : marketTone(context, pnl),
                    ),
                  ),
                ),
                const Icon(Icons.keyboard_arrow_up, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _positionEditorLoading == null,
    child: _buildPositionPage(context),
  );

  Widget _buildPositionPage(BuildContext context) {
    if (_detailVisible) {
      final original = widget.detailOrder!;
      String id(Map<String, dynamic> row) =>
          textValue(row[_tab == 'pendingOrder' ? 'order_id' : 'position_id']);
      final order =
          _items
              .where(
                (item) =>
                    id(item) == id(original) &&
                    item['symbol'] == original['symbol'],
              )
              .firstOrNull ??
          original;
      Future<void> operate(String action) async {
        final owner = _identity, tradeKey = _tradeAccountKey(context);
        if (_positionV3UsesLayout) {
          await _executePositionOperation(
            action,
            [order],
            allowQuickClose: action == 'closeOut',
            onSuccess: () {
              if (!_operationCurrent(owner)) return;
              final navigator = Navigator.of(context);
              if (navigator.canPop()) {
                navigator.pop();
              } else {
                setState(() => _detailVisible = false);
              }
            },
          );
          return;
        }
        if (action == 'closeOut' || action == 'cancelPending') {
          await _positionAction(
            order,
            cancel: action == 'cancelPending',
            allowQuickClose: !widget.legacyTradeDetail,
          );
          // 取消/拒绝保持详情；仅权威列表已移除目标且没有未知结果时返回原列表。
          if (mounted &&
              _operationCurrent(owner) &&
              !_loading &&
              _error == null &&
              !_pendingTrades.records.containsKey(tradeKey) &&
              !_items.any(
                (item) =>
                    id(item) == id(original) &&
                    item['symbol'] == original['symbol'],
              )) {
            setState(() => _detailVisible = false);
          }
        } else {
          await _executePositionOperation(action, [order]);
        }
      }

      return S86OrderDetailsPage(
        order: order,
        kind: _tab,
        modern: widget.modern,
        legacyTrade: widget.legacyTradeDetail,
        popBeforeAction: false,
        quoteSessionFactory: widget.sessionFactory,
        onClose: _writing || _tab != 'handleStash'
            ? null
            : () => unawaited(operate('closeOut')),
        onCancel: _writing || _tab != 'pendingOrder'
            ? null
            : () => unawaited(operate('cancelPending')),
        onModify: _writing
            ? null
            : _tab == 'handleStash'
            ? () => unawaited(operate('updateTpsl'))
            : _tab == 'pendingOrder'
            ? () => unawaited(operate('editPending'))
            : null,
      );
    }
    return widget.compactBar
        ? _detailPositionBar(context)
        : _positionContent(context);
  }

  Widget _classicAccountMetrics(Map<String, dynamic> account) {
    final app = AppScope.of(context);
    String display(dynamic raw, {bool signed = false, bool percent = false}) {
      final value = marketNumber(
        textValue(raw).replaceAll(',', '').replaceAll('%', ''),
      );
      if (!_visible) return '****';
      if (value == null || !value.isFinite || percent && value == 0) {
        return '--';
      }
      return '${signed && value > 0 ? '+' : ''}${value.toStringAsFixed(2)}${percent ? '%' : ''}';
    }

    final fields = <(String, dynamic, bool)>[
      (
        'position_manager.account_net_value',
        account['equity'] ?? account['net_value'],
        false,
      ),
      ('balance', account['balance'], false),
      (
        'floating_profit_loss',
        account['float_profit'] ??
            account['profit'] ??
            account['floating_profit'],
        true,
      ),
      ('free_margin', account['margin_free'], false),
      ('used_margin', account['margin_used'] ?? account['margin'], false),
      ('margin_level', account['margin_level'], false),
    ];
    return Container(
      key: const ValueKey('position-classic-account-metrics'),
      margin: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 15),
      decoration: BoxDecoration(
        color: configuredColor(context, 'var(--color-bg-card-2)'),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Stack(
        children: [
          LayoutBuilder(
            builder: (context, bounds) => Wrap(
              spacing: 28,
              runSpacing: 13,
              children: [
                for (final field in fields)
                  SizedBox(
                    width: (bounds.maxWidth - 56) / 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                app.t(field.$1),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: configuredColor(
                                    context,
                                    'var(--color-text-2)',
                                  ),
                                ),
                              ),
                            ),
                            if (field.$1 == 'margin_level')
                              InkWell(
                                key: const ValueKey(
                                  'position-classic-margin-info',
                                ),
                                onTap: () => showConfiguredMarginRiskSheet(
                                  context,
                                  metrics: account,
                                  metricsListenable: _realtime,
                                  readMetrics: () => app.platform == 'GTS2'
                                      ? (_realtime?.metrics ?? {})
                                      : app.account,
                                ),
                                child: const Padding(
                                  padding: EdgeInsets.only(left: 2),
                                  child: Icon(Icons.info_outline, size: 12),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          display(
                            field.$2,
                            signed: field.$3,
                            percent: field.$1 == 'margin_level',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color:
                                _visible &&
                                    field.$3 &&
                                    marketNumber(field.$2) != null &&
                                    marketNumber(field.$2) != 0
                                ? marketTone(context, marketNumber(field.$2)!)
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            top: -8,
            right: -8,
            child: IconButton(
              key: const ValueKey('position-classic-hide-amounts'),
              tooltip: app.t('balance'),
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _visible = !_visible),
              icon: Icon(
                _visible
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 16,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _positionTabs() {
    final app = AppScope.of(context), theme = Theme.of(context);
    final scroll = app.locale == 'en-US' || app.locale == 'vi-VN';
    final entries = (widget.compactBar ? _tabs.entries.take(2) : _tabs.entries)
        .toList();
    Widget tab(MapEntry<String, String> entry) {
      final active = entry.key == _tab;
      return SizedBox(
        key: _tabKeys.putIfAbsent(entry.key, GlobalKey.new),
        height: 32,
        child: TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            minimumSize: const Size(0, 32),
            backgroundColor: active
                ? configuredColor(context, 'var(--color-bg-card-2)')
                : Colors.transparent,
            foregroundColor: active
                ? (widget.modern
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.primary)
                : configuredColor(context, 'var(--color-text-3)'),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(widget.modern ? 8 : 6),
            ),
          ),
          onPressed: _writing
              ? null
              : () {
                  setState(() {
                    _tab = entry.key;
                    _batchMode = false;
                    _selectedIds.clear();
                  });
                  _load();
                },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  app.t(entry.value),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: widget.modern ? 13 : 12,
                    fontWeight: widget.modern
                        ? FontWeight.w600
                        : active
                        ? FontWeight.w500
                        : FontWeight.w400,
                  ),
                ),
              ),
              if (!widget.modern &&
                  ['handleStash', 'pendingOrder'].contains(entry.key)) ...[
                const SizedBox(width: 2),
                Container(
                  key: ValueKey('position-tab-count-${entry.key}'),
                  width: 14,
                  height: 14,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active
                        ? theme.colorScheme.primary
                        : configuredColor(
                            context,
                            theme.brightness == Brightness.dark
                                ? 'var(--color-bg-card-2)'
                                : 'var(--color-bg-card)',
                          ),
                    border: active
                        ? null
                        : Border.all(color: theme.dividerColor, width: .5),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${_loadedTabCounts[entry.key] ?? 0}',
                      style: TextStyle(
                        fontSize: active ? 11 : 10,
                        color: active
                            ? Colors.white
                            : configuredColor(context, 'var(--color-text-3)'),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (!scroll) {
      _scrolledTab = '';
    } else if (_scrolledTab != '${app.locale}:$_tab') {
      _scrolledTab = '${app.locale}:$_tab';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _tabKeys[_tab]?.currentContext;
        if (mounted && target != null) {
          Scrollable.ensureVisible(
            target,
            alignment: .5,
            duration: Duration.zero,
          );
        }
      });
    }
    return Container(
      key: const ValueKey('position-source-tabs'),
      height: widget.modern ? (_expanded ? 57.7 : 52) : 44,
      margin: widget.modern
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(14, 16, 14, 0),
      alignment: Alignment.topCenter,
      padding: widget.modern
          ? EdgeInsets.fromLTRB(16, _expanded ? 9.62 : 8, 16, 0)
          : const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: widget.modern
            ? configuredColor(context, 'var(--color-bg-2)')
            : theme.colorScheme.primary.withValues(alpha: .04),
        borderRadius: BorderRadius.circular(widget.modern ? 0 : 8),
      ),
      child: scroll
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 64),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: tab(entry),
                        ),
                      ),
                    ),
                ],
              ),
            )
          : Row(
              children: [
                for (var i = 0; i < entries.length; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(child: tab(entries[i])),
                ],
              ],
            ),
    );
  }

  List<Widget> _positionMessages(BuildContext context) => [
    if (_actionMessage != null)
      Padding(
        padding: const EdgeInsets.all(12),
        child: Text(_actionMessage!, style: const TextStyle(fontSize: 12)),
      ),
    if (_pendingTrades.records.containsKey(_tradeAccountKey(context)))
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                '此账户有结果待确认的交易，保护状态会在重启后保留。',
                style: TextStyle(fontSize: 12),
              ),
            ),
            TextButton(
              onPressed: _writing ? null : _resumePositionOperation,
              child: const Text('查询结果'),
            ),
          ],
        ),
      ),
  ];

  Widget _positionContent(BuildContext context) {
    final state = AppScope.of(context), theme = Theme.of(context);
    if (!state.loggedIn) {
      _reportPositionV3BatchMode(false);
      return _PositionsGuest(modern: widget.modern);
    }
    final liveMetrics = _realtime?.metrics;
    final mt5Metrics =
        state.platform == 'MT5' &&
            !isTerminalCustomer(state.user, state.account)
        ? Mt5AccountMetricsScope.of(context) ??
              mt5LiveAccountMetrics(
                state.account,
                _mt5MetricPositions,
                _mt5Quotes.fresh,
              )
        : state.account;
    final account = <String, dynamic>{
      ...mt5Metrics,
      if (state.platform == 'GTS2') ...{
        ...?(liveMetrics),
        'balance': liveMetrics?['balance'],
        'equity': liveMetrics?['equity'],
        'margin_free': liveMetrics?['margin_free'],
        'margin_used': liveMetrics?['margin_used'],
        'margin_level': liveMetrics?['margin_level'],
        'float_profit': liveMetrics?['float_profit'],
        'profit': liveMetrics?['float_profit'],
        'floating_profit': liveMetrics?['float_profit'],
      },
    };
    if (_positionV3UsesLayout) {
      _reportPositionV3BatchMode(_batchMode);
      return _positionV3Page(
        state,
        account,
        onToggleVisibility: () => setState(() => _visible = !_visible),
        onToggleExpanded: () => setState(() => _expanded = !_expanded),
      );
    }
    final content = SafeArea(
      bottom: false,
      child: Column(
        children: [
          ..._positionMessages(context),
          if (!widget.embedded && !widget.compactBar) ...[
            _positionAccountHeader(
              context,
              state,
              onToggle: _switchAccount,
              onDeposit: widget.modern
                  ? () => openLink(context, '/mine/wallet/diposit')
                  : null,
            ),
            _classicAccountMetrics(account),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 38,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontFamily: 'packages/s86_app/SourceHanSansCN',
                          ),
                        ),
                        onPressed: () =>
                            openLink(context, '/mine/wallet/diposit'),
                        child: Text(state.t('charge')),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SizedBox(
                      height: 38,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          foregroundColor: Theme.of(
                            context,
                          ).colorScheme.primary,
                          backgroundColor: configuredColor(
                            context,
                            'var(--color-bg-card-2)',
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontFamily: 'packages/s86_app/SourceHanSansCN',
                          ),
                        ),
                        onPressed: () => openLink(context, '/market'),
                        child: Text(state.t('position_manager.place_order')),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          _positionTabs(),
          if (_tab == 'history' || _tab == 'historyPending')
            _historyFilterBar(),
          if (_tab == 'handleStash' &&
              _batchClose &&
              _items.isNotEmpty &&
              !isTerminalCustomer(state.user, state.account))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  if (_batchMode) ...[
                    Checkbox(
                      value:
                          _items.isNotEmpty &&
                          _selectedIds.length == _items.length,
                      onChanged: _writing
                          ? null
                          : (checked) => setState(() {
                              _selectedIds.clear();
                              if (checked == true) {
                                _selectedIds.addAll(_items.map(_selectionId));
                              }
                            }),
                    ),
                    const Text('全选已加载项目'),
                    const Spacer(),
                    TextButton(
                      onPressed: _writing || _selectedIds.isEmpty
                          ? null
                          : _batchAction,
                      child: Text(
                        '${_tab == 'pendingOrder' ? '撤销' : '平仓'}(${_selectedIds.length})',
                      ),
                    ),
                  ] else
                    const Spacer(),
                  TextButton(
                    onPressed: _writing
                        ? null
                        : () => setState(() {
                            _batchMode = !_batchMode;
                            _selectedIds.clear();
                          }),
                    child: Text(_batchMode ? state.t('cancel') : '批量选择'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const LoadingView()
                : _error != null
                ? ErrorView(message: _error!, onRetry: _load)
                : RefreshIndicator(
                    onRefresh: () async {
                      await state.refreshUser();
                      await _load();
                    },
                    child: _items.isEmpty && _nextOrderOffset == null
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              SizedBox(height: widget.modern ? 86.54 : 48),
                              Center(
                                child: widget.modern
                                    ? SizedBox(
                                        width: 153.85,
                                        height: 153.85,
                                        child: Center(
                                          child: ClipRect(
                                            child: SizedBox(
                                              width: 140.38,
                                              height: 121.15,
                                              child: Stack(
                                                clipBehavior: Clip.none,
                                                children: [
                                                  Positioned(
                                                    top: -56.2,
                                                    left: -27.9,
                                                    width: 179.16,
                                                    height: 268.16,
                                                    child: const S86Image(
                                                      'assets/images/positionmanager2/empty_positions.png',
                                                      fit: BoxFit.fill,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      )
                                    : S86Image(
                                        theme.brightness == Brightness.dark
                                            ? 'assets/images/trade/empty_dark.png'
                                            : 'assets/images/trade/empty.native.svg',
                                        width: 108,
                                        height: 108,
                                      ),
                              ),
                              SizedBox(height: widget.modern ? 9.62 : 16),
                              Text(
                                state.t(
                                      widget.modern
                                          ? 'position_manager.pm2_empty_${switch (_tab) {
                                              'pendingOrder' => 'pending',
                                              'todayDeal' => 'today_deals',
                                              'history' => 'history_orders',
                                              'historyPending' => 'history_pending',
                                              _ => 'positions',
                                            }}'
                                          : 'not_yet',
                                    ) +
                                    (widget.modern
                                        ? ''
                                        : state.t(switch (_tab) {
                                            'pendingOrder' => '_pending_orders',
                                            'todayDeal' =>
                                              'position_manager._today_deals',
                                            'history' =>
                                              'position_manager._history_orders',
                                            'historyPending' =>
                                              'position_manager._history_pending_orders',
                                            _ => '_positions',
                                          })),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: widget.modern ? 15.38 : 14,
                                  color: configuredColor(
                                    context,
                                    'var(--color-text-2)',
                                  ),
                                ),
                              ),
                              if (widget.modern) ...[
                                const SizedBox(height: 7.69),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 23,
                                  ),
                                  child: Text(
                                    state.t(
                                      'position_manager.pm2_empty_${switch (_tab) {
                                        'pendingOrder' => 'pending',
                                        'todayDeal' => 'today_deals',
                                        'history' => 'history_orders',
                                        'historyPending' => 'history_pending',
                                        _ => 'positions',
                                      }}_desc',
                                    ),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: configuredColor(
                                        context,
                                        'var(--color-text-3)',
                                      ),
                                    ),
                                  ),
                                ),
                                if (state.user['mt5_terminal_customer'] !=
                                        true &&
                                    '${state.account['trading_channel']}' !=
                                        '2')
                                  Center(
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        top: 23.08,
                                      ),
                                      child: SizedBox(
                                        width: 192.31,
                                        height: 40.38,
                                        child: FilledButton(
                                          style: FilledButton.styleFrom(
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            textStyle: const TextStyle(
                                              fontSize: 13.46,
                                            ),
                                          ),
                                          onPressed: () =>
                                              openLink(context, '/market2'),
                                          child: Text(
                                            state.t(
                                              'position_manager.pm2_empty_trade',
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                              ?_orderListFooter(state),
                            ],
                          )
                        : ListView(
                            controller: _orderScroll,
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              ..._items.map(
                                (item) => _batchMode
                                    ? Row(
                                        children: [
                                          Checkbox(
                                            value: _selectedIds.contains(
                                              _selectionId(item),
                                            ),
                                            onChanged: _writing
                                                ? null
                                                : (checked) => setState(() {
                                                    if (checked == true) {
                                                      _selectedIds.add(
                                                        _selectionId(item),
                                                      );
                                                    } else {
                                                      _selectedIds.remove(
                                                        _selectionId(item),
                                                      );
                                                    }
                                                  }),
                                          ),
                                          Expanded(
                                            child: _positionCard(context, item),
                                          ),
                                        ],
                                      )
                                    : _positionCard(context, item),
                              ),
                              ?_orderListFooter(state),
                            ],
                          ),
                  ),
          ),
        ],
      ),
    );
    if (widget.modern || widget.embedded || widget.compactBar) return content;
    return Material(
      color: configuredColor(context, 'var(--color-bg-2)'),
      child: Stack(
        children: [
          if (theme.brightness == Brightness.light)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 260,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xffe3f0ff), Color(0xfff4f5f5)],
                  ),
                ),
              ),
            ),
          content,
        ],
      ),
    );
  }

  Widget _positionCard(BuildContext context, Map<String, dynamic> item) {
    final app = AppScope.of(context), theme = Theme.of(context);
    final active = _tab == 'handleStash',
        pending = _tab == 'pendingOrder',
        historyPending = _tab == 'historyPending';
    final terminal =
        app.user['mt5_terminal_customer'] == true ||
        '${app.account['trading_channel']}' == '2';
    final direction = tradePosterDirection(item['direction']);
    final tone = direction == null
        ? configuredColor(context, 'var(--color-text-3)')
        : marketTone(context, direction == 0 ? 1 : -1);
    final (:left, :right, :profit) = _positionRowPrices(app, item);
    String signed() => profit == null || !profit.isFinite
        ? '--'
        : '${profit > 0 ? '+' : ''}${profit.toStringAsFixed(2)}';
    final status = app.t(switch (orderDetailPendingStatus(item)) {
      2 => 'position_manager.pm_user_cancelled',
      3 => 'position_manager.pm_expired',
      4 => 'position_manager.pm_rejected',
      5 => 'already_transacted',
      _ => '--',
    });
    final rawTime = marketNumber(
      historyPending
          ? item['updated_time'] ?? item['created_time']
          : _tab == 'history' || (_positionV3UsesLayout && _tab == 'todayDeal')
          ? item['close_time'] ?? item['open_time'] ?? item['created_time']
          : item['open_time'] ?? item['created_time'],
    );
    var time = '--';
    if (rawTime != null && rawTime.isFinite && rawTime > 0) {
      final date = DateTime.fromMillisecondsSinceEpoch(
        (rawTime < 1e12 ? rawTime * 1000 : rawTime).round(),
        isUtc: true,
      ).add(Duration(hours: _displayTimezone));
      time = DateFormat(
        _positionV3UsesLayout
            ? 'MM/dd HH:mm'
            : widget.modern && (pending || historyPending || _tab == 'history')
            ? 'yyyy.MM.dd HH:mm'
            : 'yyyy-MM-dd HH:mm:ss',
      ).format(date);
    }
    if (_positionV3UsesLayout) {
      return _positionV3Card(
        context,
        item,
        left: left,
        right: right,
        time: time,
        direction: direction,
        profit: profit,
        status: status,
        terminal: terminal,
        onToggleSelection: _batchMode && !_writing
            ? () => _togglePositionV3Selection(item)
            : null,
      );
    }
    void share() =>
        showTradeSharePoster(context, order: item, modern: widget.modern);
    Widget icon(
      String asset,
      String tooltip,
      VoidCallback? callback, {
      Key? key,
    }) => SizedBox(
      width: 22,
      height: 22,
      child: IconButton(
        key: key,
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
        onPressed: callback,
        icon: S86Image(
          'assets/images/${widget.modern ? 'positionmanager2' : 'positionmanager'}/$asset',
          width: 22,
          height: 22,
          color: widget.modern && theme.brightness == Brightness.dark
              ? Colors.white
              : null,
        ),
      ),
    );
    Widget badge() => Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        direction == null
            ? '--'
            : app.t(direction == 0 ? 'long_position' : 'short_position'),
        style: TextStyle(fontSize: 10, color: tone),
      ),
    );
    final canShare = !pending && !historyPending && !widget.compactBar;
    return InkWell(
      onTap: () => _showOrder(item),
      child: Container(
        key: ValueKey(
          'position-card-${widget.modern ? 'modern' : 'classic'}-$_tab-${item['position_id'] ?? item['order_id']}',
        ),
        margin: widget.modern
            ? EdgeInsets.zero
            : const EdgeInsets.fromLTRB(14, 6, 14, 6),
        padding: EdgeInsets.fromLTRB(
          widget.modern ? 15.38 : 12,
          12,
          widget.modern ? 15.38 : 12,
          widget.modern ? 13 : 6,
        ),
        decoration: BoxDecoration(
          color: configuredColor(context, 'var(--color-bg-card-2)'),
          borderRadius: BorderRadius.circular(widget.modern ? 0 : 8),
          border: widget.modern
              ? Border(bottom: BorderSide(color: theme.dividerColor, width: .5))
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    key: ValueKey('position-symbol-${item['symbol']}'),
                    onTap: () => openLink(
                      context,
                      widget.modern ? '/market2/detail' : '/market/detail',
                      params: {
                        'symbol': item['symbol'],
                        'sourceTradeRouteName': widget.modern
                            ? 'positionmanager2'
                            : 'positionmanager',
                      },
                    ),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            textValue(item['symbol'], '--'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: widget.modern ? 17.31 : 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right, size: 14),
                        if (!widget.modern) ...[
                          const SizedBox(width: 4),
                          badge(),
                        ],
                      ],
                    ),
                  ),
                ),
                if (!terminal && (active || pending)) ...[
                  if (!widget.modern)
                    icon(
                      'position_icon_close_new.svg',
                      app.t(pending ? 'cancel_order' : 'close_a_position'),
                      _writing
                          ? null
                          : () => _positionAction(item, cancel: pending),
                      key: ValueKey('position-close-${item['position_id']}'),
                    ),
                  const SizedBox(width: 12),
                  icon(
                    'position_icon_tpsl_new.svg',
                    app.t('take_profit_and_stop_loss'),
                    widget.modern || _writing
                        ? null
                        : () => _executePositionOperation(
                            pending ? 'editPending' : 'updateTpsl',
                            [item],
                          ),
                    key: !widget.modern
                        ? ValueKey('position-tpsl-${item['position_id']}')
                        : null,
                  ),
                ],
                if (!widget.modern && canShare) ...[
                  const SizedBox(width: 12),
                  icon(
                    'position_icon_share_new.svg',
                    app.t('share'),
                    share,
                    key: ValueKey(
                      'position-share-${item['position_id'] ?? item['order_id']}',
                    ),
                  ),
                ],
              ],
            ),
            if (widget.modern) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  badge(),
                  if (app.locale.startsWith('zh') &&
                      textValue(item['symbol_alias']).isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        textValue(item['symbol_alias']),
                        style: TextStyle(
                          fontSize: 11.54,
                          color: configuredColor(
                            context,
                            'var(--color-text-3)',
                          ),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ],
              ),
            ] else
              Divider(height: 20, color: theme.dividerColor),
            SizedBox(height: widget.modern ? 16 : 2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${orderDetailLots(historyPending && app.platform == 'GTS2' ? item['initial_lots'] : item['lots'], item['step_lot'])}${app.t('hand')}',
                        style: TextStyle(
                          fontSize: widget.modern ? 17.31 : 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${marketValue(left)} → ${marketValue(right)}',
                        style: TextStyle(
                          fontSize: widget.modern ? 11.54 : 12,
                          color: configuredColor(
                            context,
                            'var(--color-text-3)',
                          ),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (historyPending)
                        Text(status, style: const TextStyle(fontSize: 14))
                      else if (!pending)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Flexible(
                              child: Text(
                                signed(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: widget.modern ? 19.23 : 18,
                                  fontWeight: FontWeight.w600,
                                  color: profit == null || profit == 0
                                      ? null
                                      : marketTone(context, profit),
                                ),
                              ),
                            ),
                            if (widget.modern && canShare) ...[
                              const SizedBox(width: 8),
                              icon(
                                'position_icon_share_new.svg',
                                app.t('share'),
                                share,
                                key: ValueKey(
                                  'position-share-${item['position_id'] ?? item['order_id']}',
                                ),
                              ),
                            ],
                          ],
                        ),
                      const SizedBox(height: 4),
                      Text(
                        time,
                        style: TextStyle(
                          fontSize: widget.modern ? 10.58 : 10,
                          color: configuredColor(
                            context,
                            'var(--color-text-3)',
                          ),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (!widget.modern) ...[
              Divider(height: 20, color: theme.dividerColor),
              if (_tab == 'history' || historyPending)
                Text(
                  historyPending
                      ? status
                      : app.t('position_manager.pm_position_closed'),
                  style: TextStyle(
                    fontSize: 12,
                    color: configuredColor(context, 'var(--color-text-3)'),
                  ),
                )
              else
                Row(
                  children: [
                    for (final field in ['take_profit', 'stop_loss'])
                      Expanded(
                        child: Text(
                          '${app.t(field)} ${marketValue(item[field])}',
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
                      ),
                  ],
                ),
            ],
            if (widget.modern && !terminal && (active || pending)) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: ValueKey('position-tpsl-${item['position_id']}'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: theme.colorScheme.onSurface,
                        backgroundColor: configuredColor(
                          context,
                          'var(--color-bg-card)',
                        ),
                        side: BorderSide.none,
                        minimumSize: const Size(0, 38),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: _writing
                          ? null
                          : () => _executePositionOperation(
                              pending ? 'editPending' : 'updateTpsl',
                              [item],
                            ),
                      child: Text(
                        app.t(
                          pending
                              ? 'position_manager.pm_modify_pending'
                              : 'position_manager.pm_set_tpsl_title',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      key: ValueKey('position-close-${item['position_id']}'),
                      style: FilledButton.styleFrom(
                        foregroundColor: theme.colorScheme.onSurface,
                        backgroundColor: configuredColor(
                          context,
                          'var(--color-bg-card)',
                        ),
                        minimumSize: const Size(0, 38),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: _writing
                          ? null
                          : () => _positionAction(item, cancel: pending),
                      child: Text(
                        app.t(pending ? 'cancel_order' : 'close_a_position'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  ({dynamic left, dynamic right, double? profit}) _positionRowPrices(
    AppState app,
    Map<String, dynamic> item,
  ) {
    final active = _tab == 'handleStash';
    final pending = _tab == 'pendingOrder';
    final historyPending = _tab == 'historyPending';
    final terminal =
        app.user['mt5_terminal_customer'] == true ||
        '${app.account['trading_channel']}' == '2';
    final direction = tradePosterDirection(item['direction']);
    final left = orderDetailPrice(
      item,
      pending || historyPending ? 'pending_price' : 'open_price',
      fallbackSide: 'left',
    );
    final fallbackPrice = orderDetailPrice(
      item,
      _tab == 'history' || _tab == 'todayDeal'
          ? 'close_price'
          : 'current_price',
      fallbackSide: 'right',
    );
    final symbol = textValue(item['symbol']);
    final liveQuote =
        !terminal &&
            (active || pending) &&
            item['quote_frozen'] != true &&
            direction != null
        ? app.platform == 'MT5'
              ? _mt5Quotes.freshFor(symbol)
              : _realtime?.isQuoteFreshFor(symbol) == true
              ? _realtime?.quotes[symbol]
              : null
        : null;
    final livePrice = liveQuote?[direction == 0 ? 'bid' : 'ask'];
    final right = _R.parse(livePrice)?.positive == true
        ? livePrice
        : fallbackPrice;
    final liveProfit = active && liveQuote != null && direction != null
        ? _positionLiveProfit(
            app,
            {...?_positionDetails[symbol], ...item},
            liveQuote,
            direction,
            left,
            right,
          )
        : null;
    final profit = liveProfit ?? marketNumber(item['profit'] ?? item['pnl']);
    return (left: left, right: right, profit: profit);
  }

  double? _positionRowProfit(AppState app, Map<String, dynamic> item) =>
      _positionRowPrices(app, item).profit;

  double? _positionLiveProfit(
    AppState app,
    Map<String, dynamic> order,
    Map<String, dynamic> quote,
    int direction,
    Object? open,
    Object? close,
  ) {
    final gts2 = app.platform == 'GTS2';
    final currency = _positionProfitCurrency({...quote, ...order});
    final target = textValue(app.account['currency']).toUpperCase();
    final conversion = !gts2
        ? null
        : _gts2FxRate(
                quotes: _realtime?.quotes.values.toList() ?? [],
                from: currency,
                to: target,
                direction: direction,
                timeout: marketNumber(quote['quoteTimeout']),
                nowMs: _realtime?.nowMs ?? 0,
              ) ??
              _R.parse(order['profitCurrencyToAccount']);
    return _livePositionPnl(
      order,
      quote,
      direction,
      open: open,
      close: close,
      fx: _mt5Quotes.fresh.values.toList(),
      gts2: gts2,
      gts2Conversion: conversion,
    )?.toDouble();
  }
}

/// 沿用 H5 的自然日范围，筛选草稿在点击完成后才传给既有历史查询。
Map<String, dynamic> _historyPreset(String key, Map<String, dynamic> source) {
  final result = <String, dynamic>{...source, 'key': key}
    ..remove('create_time_start')
    ..remove('create_time_end');
  if (key == 'all' || key == 'custom') return result;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final start = switch (key) {
    'today' => today,
    'last3days' => today.subtract(const Duration(days: 2)),
    'last7' => today.subtract(const Duration(days: 6)),
    'last1month' => today.subtract(const Duration(days: 29)),
    _ => DateTime(now.year, now.month - 3, now.day),
  };
  return {
    ...result,
    'create_time_start': start.millisecondsSinceEpoch ~/ 1000,
    'create_time_end': now.millisecondsSinceEpoch ~/ 1000,
  };
}

Future<({int months, DateTime earliest})> _readPositionHistoryWindow(
  AppState state,
) async {
  try {
    final window = asMap(
      await state.api.get('/violet/api/transaction/history/window'),
    );
    final months = int.tryParse(textValue(window['months']));
    final earliest = int.tryParse(textValue(window['earliest_time']));
    if (months != null && months > 0 && earliest != null && earliest > 0) {
      return (
        months: months,
        earliest: DateTime.fromMillisecondsSinceEpoch(earliest * 1000),
      );
    }
  } catch (_) {
    // 时间窗不可用时沿用源项目默认三个月。
  }
  final now = DateTime.now().toUtc();
  return (
    months: 3,
    earliest: DateTime.utc(now.year, now.month - 3, now.day).toLocal(),
  );
}

class _PositionHistoryFilterSheet extends StatefulWidget {
  const _PositionHistoryFilterSheet({
    required this.initial,
    required this.pending,
    required this.showStatus,
    required this.historyWindow,
  });
  final Map<String, dynamic> initial;
  final Future<({int months, DateTime earliest})> historyWindow;
  final bool pending, showStatus;
  @override
  State<_PositionHistoryFilterSheet> createState() =>
      _PositionHistoryFilterSheetState();
}

class _PositionHistoryFilterSheetState
    extends State<_PositionHistoryFilterSheet> {
  late Map<String, dynamic> _draft;
  List<String> _symbols = [];
  int _months = 3;
  late DateTime _earliest;
  String? _error, _owner;
  bool _loading = true;
  @override
  void initState() {
    super.initState();
    _draft = {
      ...widget.initial,
      'symbols': List<String>.from(widget.initial['symbols'] ?? const []),
    };
    final now = DateTime.now().toUtc();
    _earliest = DateTime.utc(now.year, now.month - 3, now.day).toLocal();
  }

  String _identity(AppState state) => _tradeContextIdentity(state);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_owner == null) {
      _owner = _identity(AppScope.of(context));
      _loadOptions();
    }
  }

  Future<void> _loadOptions() async {
    final state = AppScope.of(context), owner = _owner;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = asMap(
        await state.api.get(
          '/violet/api/transaction/symbols/used',
          query: {'used_type': 2},
        ),
      );
      if (!mounted || owner != _identity(state)) return;
      _symbols = (data['symbols'] is List ? data['symbols'] as List : const [])
          .map((e) => '$e')
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
      final window = await widget.historyWindow;
      if (!mounted || owner != _identity(state)) return;
      _months = window.months;
      _earliest = window.earliest;
    } catch (e) {
      if (mounted && owner == _identity(state)) _error = '$e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final last = DateTime(now.year, now.month, now.day);
    final earliest = DateTime(_earliest.year, _earliest.month, _earliest.day);
    final first = earliest.isAfter(last) ? last : earliest;
    DateTime date(dynamic seconds) => seconds is num
        ? DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000)
        : last;
    final initialStart = date(_draft['create_time_start']),
        initialEnd = date(_draft['create_time_end']);
    final range = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: DateTimeRange(
        start: initialStart.isBefore(first)
            ? first
            : initialStart.isAfter(last)
            ? last
            : initialStart,
        end: initialEnd.isBefore(first)
            ? first
            : initialEnd.isAfter(last)
            ? last
            : initialEnd,
      ),
    );
    if (!mounted || range == null) return;
    setState(() {
      _draft = {
        ..._draft,
        'key': 'custom',
        'create_time_start':
            DateTime(
              range.start.year,
              range.start.month,
              range.start.day,
            ).millisecondsSinceEpoch ~/
            1000,
        'create_time_end':
            DateTime(
                  range.end.year,
                  range.end.month,
                  range.end.day + 1,
                ).millisecondsSinceEpoch ~/
                1000 -
            1,
      };
    });
  }

  Widget _options(String title, String field, Map<dynamic, String> options) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in options.entries)
                SizedBox(
                  width:
                      (MediaQuery.sizeOf(context).width.clamp(0, 600) - 56) / 3,
                  child: ChoiceChip(
                    showCheckmark: false,
                    side: BorderSide.none,
                    backgroundColor: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerLow,
                    selectedColor: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    key: ValueKey('history-$field-${entry.key}'),
                    label: SizedBox(
                      width: double.infinity,
                      child: Text(
                        entry.value,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    labelStyle: TextStyle(
                      fontSize: 13,
                      color: _draft[field] == entry.key
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    selected: _draft[field] == entry.key,
                    onSelected: (_) => setState(() {
                      if (entry.key == null) {
                        _draft.remove(field);
                      } else {
                        _draft[field] = entry.key;
                      }
                    }),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      );
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context), theme = Theme.of(context);
    final current = _owner == _identity(state);
    final selected = List<String>.from(_draft['symbols'] ?? const []);
    String date(dynamic raw) => raw is num
        ? DateTime.fromMillisecondsSinceEpoch(
            raw.toInt() * 1000,
          ).toString().substring(0, 10)
        : '--';
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .82,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      state.t('filtering'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!current) const Text('账户已切换，请关闭后重新筛选。'),
                    Text(
                      state.t('time'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        side: BorderSide.none,
                        backgroundColor: theme.colorScheme.surfaceContainerLow,
                        foregroundColor: theme.colorScheme.onSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      key: const ValueKey('history-custom-dates'),
                      onPressed: current ? _pickRange : null,
                      icon: const Icon(Icons.date_range, size: 18),
                      label: Text(
                        '${date(_draft['create_time_start'])} — ${date(_draft['create_time_end'])}',
                        maxLines: 2,
                      ),
                    ),
                    Text(
                      state.t('history_window_hint', args: {'months': _months}),
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.disabledColor,
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in {
                          'all': state.t('all'),
                          'last3days': state.t('in_past_three_days'),
                          'last7': state.t('in_past_seven_days'),
                          'last1month': state.t('past_month'),
                          'last3month': state.t('in_the_past_three_months'),
                        }.entries)
                          SizedBox(
                            width:
                                (MediaQuery.sizeOf(
                                      context,
                                    ).width.clamp(0, 600) -
                                    56) /
                                3,
                            child: ChoiceChip(
                              showCheckmark: false,
                              side: BorderSide.none,
                              backgroundColor: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerLow,
                              selectedColor: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerLow,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              key: ValueKey('history-draft-${entry.key}'),
                              label: SizedBox(
                                width: double.infinity,
                                child: Text(
                                  entry.value,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              labelStyle: TextStyle(
                                color: _draft['key'] == entry.key
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                              selected: _draft['key'] == entry.key,
                              onSelected: (_) => setState(
                                () =>
                                    _draft = _historyPreset(entry.key, _draft),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    if (widget.showStatus)
                      _options(
                        state.t('order_status'),
                        'status',
                        widget.pending
                            ? {
                                null: state.t('all'),
                                2: state.t('cancel'),
                                3: state.t('position_manager.pm_expired'),
                                4: state.t('position_manager.pm_rejected'),
                                5: state.t('position_manager.pm_filled_count'),
                              }
                            : {
                                null: state.t('all'),
                                1: state.t('already_transacted'),
                                2: state.t('revoked'),
                              },
                      ),
                    _options(state.t('direction'), 'direction', {
                      null: state.t('all'),
                      0: state.t('long_position'),
                      1: state.t('short_position'),
                    }),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            state.t('product'),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _symbols.isEmpty
                              ? null
                              : () => setState(
                                  () => _draft['symbols'] =
                                      _symbols.every(selected.contains)
                                      ? <String>[]
                                      : [..._symbols],
                                ),
                          child: Text(state.t('select_all')),
                        ),
                      ],
                    ),
                    if (_loading) const LinearProgressIndicator(),
                    if (_error != null)
                      ErrorView(message: _error!, onRetry: _loadOptions),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final symbol in _symbols)
                          SizedBox(
                            width:
                                (MediaQuery.sizeOf(
                                      context,
                                    ).width.clamp(0, 600) -
                                    56) /
                                3,
                            child: FilterChip(
                              key: ValueKey('history-symbol-$symbol'),
                              label: Text(symbol),
                              selected: selected.contains(symbol),
                              onSelected: (value) => setState(() {
                                if (value) {
                                  selected.add(symbol);
                                } else {
                                  selected.remove(symbol);
                                }
                                _draft['symbols'] = selected;
                              }),
                            ),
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
                        backgroundColor: theme.colorScheme.surfaceContainerLow,
                        foregroundColor: theme.colorScheme.onSurfaceVariant,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () => setState(
                        () => _draft = {'key': 'all', 'symbols': <String>[]},
                      ),
                      child: Text(state.t('reset')),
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
                      onPressed: !current
                          ? null
                          : () {
                              final result = <String, dynamic>{..._draft};
                              if (!widget.showStatus) result.remove('status');
                              Navigator.pop(context, result);
                            },
                      child: Text(state.t('complete')),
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
}

class _PositionsGuest extends StatelessWidget {
  const _PositionsGuest({required this.modern});
  final bool modern;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context),
        exact =
            modern && ['zh-CN', 'en-US'].contains(AppScope.of(context).locale);
    String copy(String name) =>
        app.t('position_manager.${exact ? 'pm2_guest' : 'guest'}_$name');
    final benefits = modern
        ? [
            ('global', copy('global_market')),
            ('realtime', copy('realtime_data')),
            ('safe', exact ? copy('account_safe') : copy('safe_reliable')),
            ('service', exact ? copy('service') : app.t('online_custom')),
          ]
        : [
            ('realtime', copy('realtime_data')),
            ('global', copy('global_market')),
            ('safe', copy('safe_reliable')),
          ];
    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, bounds) => SingleChildScrollView(
          child: SizedBox(
            height: math.max(bounds.maxHeight, modern ? 680 : 740),
            child: Stack(
              children: [
                Positioned(
                  top: modern ? 12 : 64,
                  right: modern ? 16 : 22,
                  child: IconButton(
                    key: const ValueKey('positions-guest-service'),
                    onPressed: () => openLink(context, '/mine/service'),
                    icon: const S86Image(
                      'assets/images/profile/service.svg',
                      width: 24,
                      height: 24,
                    ),
                  ),
                ),
                Positioned(
                  top: modern ? 96.15 : 143,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: SizedBox(
                      width: modern ? 240.38 : 250,
                      height: modern ? 226.92 : 217,
                      child: ClipRect(
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned(
                              top: modern ? -55 : -92.8,
                              left: modern ? -12.5 : -28,
                              width: modern ? 260.57 : 285,
                              height: modern ? 391.18 : 426.77,
                              child: S86Image(
                                'assets/images/${modern ? 'positionmanager2' : 'positionmanager'}/guest_hero.png',
                                fit: BoxFit.fill,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: modern ? 349.04 : 404,
                  left: 24,
                  right: 24,
                  child: Text(
                    '${copy('title_first')}\n${copy('title_second')}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: modern ? 26.92 : 28,
                      fontWeight: modern ? FontWeight.w800 : FontWeight.w700,
                      height: modern ? 30.77 / 26.92 : 34 / 28,
                    ),
                  ),
                ),
                Positioned(
                  top: modern ? 424.04 : 488,
                  left: 24,
                  right: 24,
                  child: Text(
                    copy('desc'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: modern ? 15.38 : 16,
                      color: configuredColor(context, 'var(--color-text-3)'),
                      height: 1.4,
                    ),
                  ),
                ),
                Positioned(
                  top: modern ? 475.96 : 539,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: SizedBox(
                      width: modern ? 307.69 : 258,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (final benefit in benefits)
                            SizedBox(
                              width: modern ? 64 : 68,
                              child: Column(
                                children: [
                                  modern
                                      ? S86Image(
                                          'assets/images/positionmanager2/benefit_${benefit.$1}.svg',
                                          width: 38.46,
                                          height: 38.46,
                                        )
                                      : Container(
                                          width: 40,
                                          height: 40,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: configuredColor(
                                              context,
                                              'var(--color-bg-card)',
                                            ),
                                            border: Border.all(
                                              color: Theme.of(
                                                context,
                                              ).dividerColor,
                                              width: .5,
                                            ),
                                          ),
                                          child: Icon(switch (benefit.$1) {
                                            'realtime' =>
                                              Icons.candlestick_chart,
                                            'global' => Icons.currency_exchange,
                                            _ => Icons.shield_outlined,
                                          }, size: 24),
                                        ),
                                  const SizedBox(height: 12),
                                  Text(
                                    benefit.$2,
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: modern ? 13.46 : 14,
                                      color: configuredColor(
                                        context,
                                        'var(--color-text-2)',
                                      ),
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
                Positioned(
                  top: modern ? 597.12 : 657,
                  left: modern ? 24 : 35,
                  right: modern ? 24 : 35,
                  child: Center(
                    child: SizedBox(
                      width: modern ? 307.69 : 320,
                      height: 46,
                      child: FilledButton(
                        key: const ValueKey('positions-guest-login'),
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              modern ? 8 : 12,
                            ),
                          ),
                          textStyle: TextStyle(
                            fontSize: modern ? 14.42 : 16,
                            fontFamily: 'packages/s86_app/SourceHanSansCN',
                          ),
                        ),
                        onPressed: () => openLink(context, '/mine/login'),
                        child: Text(
                          modern
                              ? '${app.t('register')}/${app.t('login')}'
                              : '${app.t('login')}/${app.t('register')}',
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// MT5 沿用当前 H5 的六种计算模式及方向/委托类型系数表。
/// 非 USD 保证金币种必须有真实换算报价，不把缺失汇率补成 1。
double? calculateMt5MarginPreview({
  required Map<String, dynamic> info,
  required Map<String, dynamic> account,
  required int direction,
  required int mode,
  required String lots,
  required List<Map<String, dynamic>> fxQuotes,
}) {
  if (![0, 1].contains(direction) || ![0, 1, 2].contains(mode)) return null;
  final volume = _R.parse(lots), initial = _R.parse(info['margin_initial']);
  final contract = initial?.positive == true
      ? initial
      : _R.parse(info['contract_size']);
  final keys = direction == 0
      ? [
          'margin_initial_buy',
          'margin_initial_sell',
          'margin_initial_buy_limit',
        ]
      : [
          'margin_initial_sell_limit',
          'margin_initial_buy_stop',
          'margin_initial_sell_stop',
        ];
  final rawRatio = info[keys[mode]], parsedRatio = _R.parse(rawRatio);
  final ratio = rawRatio == null || parsedRatio?.isZero == true
      ? _R.one
      : parsedRatio;
  final leverage = _R.parse(account['leverage']);
  final price = _R.parse(info[direction == 0 ? 'ask' : 'bid']);
  final calc = int.tryParse(textValue(info['calc_mode']));
  final rate = _mt5FxRate(
    fxQuotes,
    textValue(info['currency_margin']),
    textValue(account['currency'], 'USD'),
    direction,
  );
  if (volume?.positive != true ||
      contract?.positive != true ||
      ratio?.positive != true ||
      rate == null ||
      calc == null ||
      calc < 0 ||
      calc > 5) {
    return null;
  }
  var amount = volume!.times(contract!).times(ratio!);
  if ([1, 2, 3, 4].contains(calc)) {
    if (price?.positive != true) return null;
    amount = amount.times(price!);
  }
  if (calc == 0 || calc == 4) {
    if (leverage?.positive != true) return null;
    amount = amount.div(leverage!);
  }
  final result = amount.times(rate).toDouble();
  return result.isFinite ? result : null;
}

_R? _mt5FxRate(
  List<Map<String, dynamic>> quotes,
  String from,
  String to,
  int direction,
) {
  from = from.toUpperCase();
  to = to.toUpperCase();
  if (from.isEmpty || to.isEmpty) return null;
  if (from == to) return _R.one;
  _R? toUsd(String currency) {
    if (currency == 'USD') return _R.one;
    for (final quote in quotes) {
      final base = textValue(quote['currency_base']).toUpperCase();
      final profit = textValue(quote['currency_profit']).toUpperCase();
      final side = _R.parse(quote[direction == 0 ? 'bid' : 'ask']);
      if (side?.positive != true) continue;
      if (base == currency && profit == 'USD') return side;
      if (base == 'USD' && profit == currency) return _R.one.div(side!);
    }
    return null;
  }

  final source = toUsd(from), target = toUsd(to);
  return source != null && target != null ? source.div(target) : null;
}

String _positionProfitCurrency(Map<String, dynamic> detail) => textValue(
  detail['profitCurrency'] ?? detail['currency_profit'],
).toUpperCase();

_R? _gts2FxRate({
  required List<Map<String, dynamic>> quotes,
  required String from,
  required String to,
  required int direction,
  required num? timeout,
  required int nowMs,
}) {
  if (from.isEmpty || to.isEmpty) return null;
  if (from == to) return _R.one;
  if (timeout == null || timeout < 0) return null;
  final valid = quotes.where((q) {
    final raw = marketNumber(q['time'] ?? q['timestamp']);
    if (raw == null || q['priceMode'] == 'unavailable') return false;
    final time = raw < 1e12 ? raw * 1000 : raw;
    return nowMs >= time && nowMs - time <= timeout * 1000;
  }).toList();
  _R? hop(String a, String b) {
    _R? rate(String first, String second) {
      for (final q in valid) {
        final base = textValue(
          q['baseCurrency'] ?? q['currency_base'],
        ).toUpperCase();
        if (base != first || _positionProfitCurrency(q) != second) continue;
        final price = _R.parse(q[direction == 0 ? 'bid' : 'ask']);
        if (price?.positive == true) return price;
      }
      return null;
    }

    final direct = rate(a, b);
    if (direct != null) return direct;
    final inverse = rate(b, a);
    return inverse == null ? null : _R.one.div(inverse);
  }

  final direct = hop(from, to);
  if (direct != null || from == 'USD' || to == 'USD') return direct;
  final first = hop(from, 'USD'), second = hop('USD', to);
  return first != null && second != null ? first.times(second) : null;
}

TradeEditPreview buildPositionEditPreview({
  required String platform,
  required Map<String, dynamic> order,
  required Map<String, dynamic> detail,
  required Map<String, dynamic> quote,
  required bool pending,
  required String pendingPrice,
  required String? takeProfit,
  required String? stopLoss,
  required String accountCurrency,
  required List<Map<String, dynamic>> fxQuotes,
  required int nowMs,
}) {
  const unavailable = (
    pending: null,
    takeProfit: null,
    stopLoss: null,
    takeProfitPnl: null,
    stopLossPnl: null,
  );
  final direction = int.tryParse(textValue(order['direction']));
  if (quote.isEmpty || direction == null || ![0, 1].contains(direction)) {
    return unavailable;
  }
  final gts2 = platform == 'GTS2', buy = direction == 0;
  final bidRaw = quote['bid'] ?? quote['bid_price'];
  final askRaw = quote['ask'] ?? quote['ask_price'];
  final bid = _R.parse(bidRaw), ask = _R.parse(askRaw);
  final digits = int.tryParse(textValue(detail['digits']));
  final mode = pending ? resolvePendingMode(order) : null;
  final typed = _R.parse(
    pendingPrice.isEmpty
        ? order['pending_price'] ?? order['price']
        : pendingPrice,
  );
  final trading = asMap(detail['trading']);
  final stopLevel = _R.parse(trading['stopLevel']);
  final maxStopLevel = _R.parse(trading['maxStopLevel']);
  final pips = _R.parse(detail['pips']);
  TradeEditBand? pendingBand, takeProfitBand, stopLossBand;
  if (bid != null &&
      bid.positive &&
      ask != null &&
      ask.positive &&
      digits != null &&
      digits >= 0 &&
      digits <= 12) {
    final scale = gts2
        ? digits
        : math.max(
            digits,
            math.max(
              _decimalScale(textValue(bidRaw)),
              _decimalScale(textValue(askRaw)),
            ),
          );
    final unit = _R(BigInt.one, BigInt.from(10).pow(scale));
    final point = gts2 ? unit : _R.parse(detail['point']);
    final minimum = gts2 ? stopLevel?.max(_R.one).times(unit) ?? _R.zero : pips;
    final maximum = gts2 && maxStopLevel?.positive == true
        ? maxStopLevel!.times(unit)
        : null;
    final validGts2Rules =
        (trading['stopLevel'] == null || stopLevel?.nonNegative == true) &&
        (trading['maxStopLevel'] == null ||
            maxStopLevel?.nonNegative == true) &&
        (stopLevel != null || maximum != null);
    if (scale <= 12 &&
        point != null &&
        point.positive &&
        minimum != null &&
        minimum.nonNegative &&
        (!gts2 || validGts2Rules) &&
        (maximum == null || maximum.compareTo(minimum) >= 0)) {
      final ceiling = _R(BigInt.from(100000000)).minus(unit);
      ({TradeEditBand band, _R min, _R max, _R suggested})? range(
        _R peg,
        bool above, {
        bool strict = false,
      }) {
        final near = above ? peg.plus(minimum) : peg.minus(minimum);
        final offset = strict ? point : _R.zero;
        final low = above
            ? near.plus(offset).max(point)
            : maximum == null
            ? point
            : peg.minus(maximum).max(point);
        final high = above
            ? maximum == null
                  ? ceiling
                  : peg.plus(maximum).min(ceiling)
            : near.minus(offset).min(ceiling);
        if (low.compareTo(high) > 0) return null;
        final suggested = above ? low : high;
        final text = maximum != null
            ? '${low.fixed(scale)} - ${high.fixed(scale)}'
            : strict
            ? '${above ? '>' : '<'}${near.fixed(scale)}'
            : '${above ? '≥' : '≤'}${suggested.fixed(scale)}';
        return (
          band: (
            text: text,
            suggested: suggested.fixed(scale),
            min: low.toDouble(),
            max: high.toDouble(),
            digits: scale,
          ),
          min: low,
          max: high,
          suggested: suggested,
        );
      }

      final entryBand = mode == null
          ? null
          : range(buy ? ask : bid, buy == (mode == 2));
      pendingBand = entryBand?.band;
      final pendingPeg = typed?.positive == true ? typed : entryBand?.suggested;
      final peg = !gts2 && pendingPeg != null && entryBand != null
          ? pendingPeg.max(entryBand.min).min(entryBand.max)
          : pendingPeg;
      final closeSide = buy ? bid : ask;
      final tpPeg = pending
          ? peg
          : gts2
          ? (buy ? ask : bid)
          : closeSide;
      final slPeg = pending ? peg : closeSide;
      takeProfitBand = tpPeg == null
          ? null
          : range(tpPeg, buy, strict: !gts2)?.band;
      stopLossBand = slPeg == null
          ? null
          : range(slPeg, !buy, strict: !gts2)?.band;
    }
  }

  final open = pending
      ? typed
      : _R.parse(
          order['open_price'] ??
              order['deal_price'] ??
              asMap(order['price_pair'])['left'],
        );
  final lots = _R.parse(order['lots'])?.abs();
  final contract = _R.parse(
    order['contract_size'] ?? detail['contractSize'] ?? detail['contract_size'],
  );
  _R? positiveRate(dynamic raw) {
    final rate = _R.parse(raw);
    return rate?.positive == true ? rate : null;
  }

  final profitCurrency = _positionProfitCurrency(detail);
  final marginCurrency = textValue(detail['currency_margin']).toUpperCase();
  final profitRate = gts2
      ? _gts2FxRate(
              quotes: fxQuotes,
              from: profitCurrency,
              to: accountCurrency.toUpperCase(),
              direction: direction,
              timeout: marketNumber(trading['quoteTimeout']),
              nowMs: nowMs,
            ) ??
            positiveRate(
              detail['profitCurrencyToAccount'] ??
                  order['profitCurrencyToAccount'],
            )
      : _mt5FxRate(fxQuotes, profitCurrency, 'USD', direction) ??
            positiveRate(detail['profitForUSD'] ?? order['profitForUSD']);
  final marginKey = buy ? 'currencySellPrice' : 'currencyBuyPrice';
  final marginRate = gts2
      ? _R.one
      : _mt5FxRate(fxQuotes, marginCurrency, 'USD', 1 - direction) ??
            positiveRate(detail[marginKey] ?? order[marginKey]);

  String? pnl(String? raw, {required bool stop}) {
    final price = _R.parse(raw);
    if (price == null ||
        !price.positive ||
        open == null ||
        !open.positive ||
        lots == null ||
        !lots.positive ||
        contract == null ||
        !contract.positive ||
        profitRate == null ||
        marginRate == null) {
      return null;
    }
    final difference = buy ? price.minus(open) : open.minus(price);
    final base = difference.times(lots).times(contract).times(profitRate);
    final result = stop ? base.div(marginRate) : base.times(marginRate);
    final text = result.fixed(2);
    return result.positive && text != '0.00' ? '+$text' : text;
  }

  return (
    pending: pendingBand,
    takeProfit: takeProfitBand,
    stopLoss: stopLossBand,
    takeProfitPnl: pnl(takeProfit, stop: false),
    stopLossPnl: pnl(stopLoss, stop: true),
  );
}

/// MT5 委托价为闭区间；TP/SL 在 PiPs 理论边界外再留一个 Point。
String? validateMt5OrderPrices({
  required Map<String, dynamic> info,
  required int direction,
  required int mode,
  required String pendingPrice,
  String? takeProfit,
  String? stopLoss,
  required int expiryMs,
  required int nowMs,
}) {
  if (![0, 1].contains(direction) || ![0, 1, 2, 3].contains(mode)) {
    return '交易方向或订单类型无效';
  }
  if ((mode == 0 || mode == 3) && takeProfit == null && stopLoss == null) {
    return null;
  }
  final bid = _R.parse(info['bid'] ?? info['bid_price']);
  final ask = _R.parse(info['ask'] ?? info['ask_price']);
  final point = _R.parse(info['point']), pips = _R.parse(info['pips']);
  final digits = int.tryParse(textValue(info['digits']));
  if (bid?.positive != true ||
      ask?.positive != true ||
      point?.positive != true ||
      pips?.nonNegative != true ||
      digits == null ||
      digits < 0 ||
      digits > 12) {
    return '交易距离规则或报价不完整';
  }
  final scale = math.max(
    digits,
    math.max(
      _decimalScale(textValue(info['bid'] ?? info['bid_price'])),
      _decimalScale(textValue(info['ask'] ?? info['ask_price'])),
    ),
  );
  final maximum = _R(
    BigInt.from(100000000),
  ).minus(_R(BigInt.one, BigInt.from(10).pow(scale)));
  _R? price(String raw) {
    final value = _R.parse(raw);
    return value?.positive == true &&
            value!.compareTo(point!) >= 0 &&
            value.compareTo(maximum) <= 0 &&
            _decimalScale(raw) <= scale
        ? value
        : null;
  }

  _R? pending;
  if (mode == 1 || mode == 2) {
    if (expiryMs <= nowMs) return '请选择未来的挂单有效期';
    pending = price(pendingPrice);
    if (pending == null) return '请输入符合报价精度的委托价';
    final reference = direction == 0 ? ask! : bid!;
    final distance = direction == 0
        ? (mode == 1 ? reference.minus(pending) : pending.minus(reference))
        : (mode == 1 ? pending.minus(reference) : reference.minus(pending));
    if (distance.compareTo(pips!) < 0) return '委托价未满足最新报价的距离要求';
  }
  final peg = pending ?? (direction == 0 ? bid! : ask!);
  final minimum = pips!.plus(point!);
  if (takeProfit != null) {
    final value = price(takeProfit);
    if (value == null) return '止盈价精度不正确';
    final distance = direction == 0 ? value.minus(peg) : peg.minus(value);
    if (distance.compareTo(minimum) < 0) return '止盈价格未满足最新报价的距离要求';
  }
  if (stopLoss != null) {
    final value = price(stopLoss);
    if (value == null) return '止损价精度不正确';
    final distance = direction == 0 ? peg.minus(value) : value.minus(peg);
    if (distance.compareTo(minimum) < 0) return '止损价格未满足最新报价的距离要求';
  }
  return null;
}

bool validPositionCloseVolume(
  String lots,
  dynamic total,
  dynamic minimum,
  dynamic step,
) {
  final requested = _R.parse(lots), available = _R.parse(total)?.abs();
  if (requested?.positive != true ||
      available?.positive != true ||
      requested!.compareTo(available!) > 0) {
    return false;
  }
  final min = _R.parse(minimum), stride = _R.parse(step);
  if (min?.positive != true ||
      stride?.positive != true ||
      requested.compareTo(min!) < 0) {
    return false;
  }
  final count = requested.minus(min).div(stride!);
  return count.n % count.d == BigInt.zero;
}

String? validateMt5PositionGate({
  required Map<String, dynamic> account,
  required Map<String, dynamic> info,
}) {
  if (account['is_active'] != true ||
      account['is_current'] == false ||
      textValue(account['status']).isNotEmpty &&
          textValue(account['status']) != '0') {
    return '当前账户不可交易，请刷新账户';
  }
  if (textValue(info['trade_mode']) == '0' || info['tradable'] == false) {
    return '当前品种不可交易';
  }
  final sessions = asMaps(info['sessions_trades_since_sunday']);
  if (sessions.isNotEmpty) {
    final now = DateTime.now().toUtc();
    final time =
        (now.weekday % 7) * 86400 +
        now.hour * 3600 +
        now.minute * 60 +
        now.second;
    final open = sessions.any((range) {
      var start = marketNumber(range['time_start']),
          end = marketNumber(range['time_end']);
      if (start == null || end == null) return false;
      if (start % 100 == 99) start++;
      if (end % 100 == 99) end++;
      return time >= start && time <= end;
    });
    if (!open) return '当前品种休市';
  }
  return null;
}

/// 未收到命令响应时只核对权威当前值；缺字段不能被解释成关闭值。
bool doesTradeCommandMatch(
  String action,
  Map<String, dynamic> current,
  Map<String, dynamic> request,
) {
  if (action != 'updateTpsl' && action != 'editPending') return false;
  final id = action == 'updateTpsl' ? 'position_id' : 'order_id';
  if (textValue(current[id] ?? current['order_no']) != textValue(request[id])) {
    return false;
  }
  bool same(dynamic actual, dynamic expected, {bool zero = false}) {
    if (actual == null) return false;
    if (zero && textValue(actual).isEmpty) return true;
    final a = _R.parse(actual), b = _R.parse(expected);
    return a != null && b != null && a.compareTo(b) == 0;
  }

  for (final field in ['take_profit', 'stop_loss']) {
    final expected = request[field] ?? '0';
    if (!same(
      current[field],
      expected,
      zero: _R.parse(expected)?.isZero == true,
    )) {
      return false;
    }
  }
  if (action == 'editPending') {
    if (!same(current['pending_price'] ?? current['price'], request['price'])) {
      return false;
    }
    final actual = marketNumber(
      current['expire_time'] ?? current['valid_time'],
    );
    if (actual == null) return false;
    if ((actual >= 1e12 ? actual / 1000 : actual).floor() !=
        request['expire_time']) {
      return false;
    }
  }
  return true;
}

int? resolvePendingMode(Map<String, dynamic> item) {
  final type = textValue(item['order_type']).toLowerCase();
  if (type == 'limit') return 1;
  if (type == 'stop') return 2;
  final action = int.tryParse(textValue(item['action']));
  if (action == 1 || action == 2) return action;
  final raw = int.tryParse(textValue(item['pending_type']));
  // 列表归一化模型为 1/2，兼容更早的 0=limit；写接口仍为 0/1。
  return raw == 0
      ? 1
      : raw == 1 || raw == 2
      ? raw
      : null;
}

Map<String, dynamic> buildPositionCommand({
  required String action,
  required Map<String, dynamic> order,
  required Map<String, dynamic> values,
}) {
  final pending = action == 'editPending' || action == 'cancelPending';
  final id = textValue(
    pending ? order['order_id'] ?? order['order_number'] : order['position_id'],
  );
  if (!RegExp(r'^[1-9]\d*$').hasMatch(id)) throw StateError('订单标识无效');
  final symbol = textValue(order['symbol']);
  if (symbol.isEmpty) throw StateError('订单缺少交易品种');
  return {
    if (action != 'updateTpsl') 'symbol': symbol,
    pending ? 'order_id' : 'position_id': id,
    if (action == 'closeOut') ...{
      'direction': int.parse(textValue(order['direction'])),
      'lots': textValue(values['lots']),
    },
    if (action == 'editPending') ...{
      'price': textValue(values['price']),
      'expire_time': values['expire_time'],
    },
    if (action == 'updateTpsl' || action == 'editPending') ...{
      'take_profit': values['use_tp'] == true
          ? textValue(values['take_profit'])
          : '0',
      'stop_loss': values['use_sl'] == true
          ? textValue(values['stop_loss'])
          : '0',
    },
  };
}

/// 批量回包必须完整一一对应；不能把缺项、重复项或缺订单号的受理当成功。
List<Map<String, dynamic>> validateBatchCloseResponse(
  List<Map<String, dynamic>> requests,
  Map<String, dynamic> response, {
  String platform = 'GTS2',
}) {
  final rows = asMaps(response['positions']);
  final expected = requests.map((e) => textValue(e['position_id'])).toSet();
  if (expected.length != requests.length || rows.length != requests.length) {
    throw StateError('批量响应项目不完整，结果待确认');
  }
  final seen = <String>{};
  for (final row in rows) {
    final id = textValue(row['position_id']);
    final code = asMap(row['status'])['code'];
    if (!expected.contains(id) ||
        !seen.add(id) ||
        code is! num ||
        !code.isFinite ||
        code != code.toInt() ||
        code == 0 &&
            !RegExp(r'^[1-9]\d*$').hasMatch(
              textValue(
                platform == 'GTS2'
                    ? row['order_id']
                    : row['order_id'] ?? row['trader_id'],
              ),
            )) {
      throw StateError('批量响应标识或状态不完整，结果待确认');
    }
  }
  return rows;
}

/// 与 GTS2 的 group 详情和实时方向报价共同校验；缺失契约字段时关闭交易。
String? validateGts2OrderPrices({
  required Map<String, dynamic> detail,
  required Map<String, dynamic> quote,
  required int direction,
  required int mode,
  required String pendingPrice,
  String? takeProfit,
  String? stopLoss,
  required int expiryMs,
  required int nowMs,
}) {
  if (direction != 0 && direction != 1) return 'gts2_direction_invalid';
  if (mode == 0 && takeProfit == null && stopLoss == null) return null;
  final digits = int.tryParse(textValue(detail['digits'])),
      trading = asMap(detail['trading']);
  if (digits == null || digits < 0 || digits > 12) return '报价精度未确认';
  final point = _R(BigInt.one, BigInt.from(10).pow(digits));
  final minRaw = trading['stopLevel'], maxRaw = trading['maxStopLevel'];
  final min = _R.parse(minRaw), max = _R.parse(maxRaw);
  if (minRaw != null && min == null ||
      maxRaw != null && max == null ||
      min != null && !min.nonNegative ||
      max != null && !max.nonNegative) {
    return '交易距离规则不完整';
  }
  final hasMin = minRaw != null, hasMax = max != null && max.positive;
  if (!hasMin && !hasMax) return '服务未提供交易距离范围';
  final minimum = hasMin ? min!.max(_R.one).times(point) : _R.zero;
  final maximum = hasMax ? max.times(point) : null;
  if (maximum != null && maximum.compareTo(minimum) < 0) return '交易距离规则冲突';
  final bid = _R.parse(quote['bid']), ask = _R.parse(quote['ask']);
  if (bid == null || ask == null || !bid.positive || !ask.positive) {
    return '服务尚未提供有效买卖报价';
  }
  _R? price(String raw) {
    final v = _R.parse(raw);
    return v != null && v.positive && _decimalScale(raw) <= digits ? v : null;
  }

  final pending = price(pendingPrice);
  if (mode > 0) {
    if (expiryMs <= nowMs) return '请选择未来的挂单有效期';
    if (pending == null) return '请输入符合报价精度的委托价';
    final reference = direction == 0 ? ask : bid;
    final distance = direction == 0
        ? (mode == 1 ? reference.minus(pending) : pending.minus(reference))
        : (mode == 1 ? pending.minus(reference) : reference.minus(pending));
    if (distance.compareTo(minimum) < 0 ||
        maximum != null && distance.compareTo(maximum) > 0) {
      return '委托价未满足当前行情的距离范围';
    }
  }
  final tpPeg = mode > 0
          ? pending!
          : direction == 0
          ? ask
          : bid,
      slPeg = mode > 0
          ? pending!
          : direction == 0
          ? bid
          : ask;
  if (takeProfit != null) {
    final v = price(takeProfit);
    if (v == null) return '止盈价精度不正确';
    final distance = direction == 0 ? v.minus(tpPeg) : tpPeg.minus(v);
    if (distance.compareTo(minimum) < 0 ||
        maximum != null && distance.compareTo(maximum) > 0) {
      return '止盈价未满足距离范围';
    }
  }
  if (stopLoss != null) {
    final v = price(stopLoss);
    if (v == null) return '止损价精度不正确';
    final distance = direction == 0 ? slPeg.minus(v) : v.minus(slPeg);
    if (distance.compareTo(minimum) < 0 ||
        maximum != null && distance.compareTo(maximum) > 0) {
      return '止损价未满足距离范围';
    }
  }
  return null;
}

String? validateGts2TradeGate({
  required Map<String, dynamic> detail,
  required Map<String, dynamic> quote,
  required Map<String, dynamic> account,
  required int nowMs,
  required bool ready,
  required int direction,
  String action = 'open',
}) {
  if (direction != 0 && direction != 1) return 'gts2_direction_invalid';
  if ((!ready && action != 'cancelPending') ||
      textValue(account['platform']).toUpperCase() != 'GTS2' ||
      '${account['status']}' != '0' ||
      account['is_active'] != true ||
      account['is_current'] != true) {
    return 'gts2_account_unavailable';
  }
  if (detail['scope'] != 'group' || nowMs <= 0) {
    return 'gts2_trading_rules_loading';
  }
  final permission = [
    detail['tradeStatus'],
    asMap(detail['group'])['tradable'],
    account['tradable'],
  ];
  if (permission.contains('disabled') ||
      !['tradable', 'close_only'].contains(detail['tradeStatus'])) {
    return 'gts2_symbol_not_tradable';
  }
  final opening = action == 'open' || action == 'pending';
  if (opening && permission.contains('close_only')) {
    return 'gts2_symbol_not_tradable';
  }
  final session = asMap(detail['session']),
      change = marketNumber(asMap(detail['session'])['changeAt']);
  final sessionValid = change == null || change <= 0 || nowMs < change;
  if (sessionValid && session['status'] == 'closed') return 'market_closed';
  if (!(sessionValid && session['status'] == 'open') &&
      !_gtsTradeTimeOpen(asMaps(detail['tradeTimes']), nowMs)) {
    return 'market_closed';
  }
  final forceClose = marketNumber(detail['forceCloseTime']);
  if (action != 'closeOut' &&
      action != 'cancelPending' &&
      forceClose != null &&
      forceClose > 0 &&
      nowMs >= forceClose) {
    return 'gts2_force_close_time_reached';
  }
  if (action == 'cancelPending') return null;
  if (quote['realtime_quote'] != true) return 'gts2_quote_unavailable';
  final status = quote['quoteStatus'] ?? quote['quote_status'];
  if (status == 'stale') return 'gts2_quote_expired';
  if (status == 'unavailable' ||
      quote['priceMode'] == 'unavailable' ||
      quote['price_mode'] == 'unavailable') {
    return 'gts2_quote_unavailable';
  }
  final rawTime = marketNumber(
    quote['timestamp'] ?? quote['time'] ?? detail['quoteTime'],
  );
  final time = rawTime == null
      ? null
      : rawTime < 1e12
      ? rawTime * 1000
      : rawTime;
  final stale = marketNumber(quote['staleAt'] ?? quote['stale_at']);
  final timeout = marketNumber(asMap(detail['trading'])['quoteTimeout']);
  final expired = stale != null && stale > 0
      ? nowMs > stale
      : time == null ||
            timeout == null ||
            timeout < 0 ||
            nowMs - time > timeout * 1000;
  if (expired && (status != 'live' || (stale ?? 0) > 0)) {
    return 'gts2_quote_expired';
  }
  final side = action == 'closeOut' ? 1 - direction : direction;
  if (marketNumber(quote[side == 0 ? 'ask' : 'bid']) == null ||
      (marketNumber(quote[side == 0 ? 'ask' : 'bid']) ?? 0) <= 0) {
    return 'gts2_quote_unavailable';
  }
  if (opening) {
    final margin = asMap(detail['margin']);
    final key = const {
      '1': 'normal',
      '2': 'special',
      '3': 'holiday',
    }['${margin['effectiveSet']}'];
    final until = marketNumber(margin['effectiveUntil']);
    if (margin['calculable'] != true ||
        key == null ||
        asMap(margin[key]).isEmpty ||
        (until != null && until > 0 && nowMs >= until)) {
      return 'gts2_margin_rules_loading';
    }
    if (asMap(detail['volume']).isEmpty || asMap(detail['trading']).isEmpty) {
      return 'gts2_trading_rules_loading';
    }
  }
  return null;
}

bool _gtsTradeTimeOpen(List<Map<String, dynamic>> ranges, int nowMs) {
  if (ranges.isEmpty) return false;
  final now = DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true);
  final current =
      (now.weekday % 7) * 86400 +
      now.hour * 3600 +
      now.minute * 60 +
      now.second;
  var matched = false;
  for (final range in ranges) {
    var start = marketNumber(range['time_start']),
        end = marketNumber(range['time_end']);
    if (start == null || end == null) {
      final day = marketNumber(range['dayOfWeek']),
          a = marketNumber(range['startTime']),
          b = marketNumber(range['endTime']);
      if (day == null ||
          day != day.round() ||
          day < 0 ||
          day > 6 ||
          a == null ||
          b == null ||
          a < 0 ||
          a > 86400 ||
          b < 0 ||
          b > 86400) {
        return false;
      }
      start = (day * 86400 + a) % 604800;
      final duration = b > a
          ? b - a
          : b == a
          ? 0
          : 86400 - a + b;
      end = start + duration;
      if (end > 604800) end -= 604800;
    }
    if (start < 0 || start >= 604800 || end < 0 || end > 604800) return false;
    if (start == end) continue;
    final contains =
        start == 0 && end == 604800 ||
        end > start && current >= start && current <= end ||
        end < start && (current >= start || current <= end);
    if (contains && range['nonTradable'] != true) matched = true;
  }
  return matched;
}

/// 精确有理数仅用于规则及保证金计算，服务端金额始终按原始字符串展示。
class _R implements Comparable<_R> {
  factory _R(BigInt numerator, [BigInt? denominator]) {
    final divisor = denominator ?? BigInt.one;
    if (divisor == BigInt.zero) throw StateError('零除数');
    final gcd = numerator.gcd(divisor);
    return _R._(numerator ~/ gcd, divisor ~/ gcd);
  }
  _R._(this.n, this.d);
  final BigInt n, d;
  static final zero = _R(BigInt.zero),
      one = _R(BigInt.one),
      hundred = _R(BigInt.from(100));
  static _R? parse(dynamic raw) {
    final text = textValue(raw).trim();
    if (!RegExp(r'^-?\d+(\.\d{1,18})?$').hasMatch(text)) return null;
    final negative = text.startsWith('-'),
        parts = (negative ? text.substring(1) : text).split('.');
    final scale = parts.length == 1 ? 0 : parts[1].length;
    final den = BigInt.from(10).pow(scale);
    final value =
        BigInt.parse(parts[0]) * den +
        (parts.length == 1 ? BigInt.zero : BigInt.parse(parts[1]));
    return _R(negative ? -value : value, den);
  }

  _R plus(_R v) => _R(n * v.d + v.n * d, d * v.d);
  _R minus(_R v) => _R(n * v.d - v.n * d, d * v.d);
  _R times(_R v) => _R(n * v.n, d * v.d);
  _R div(_R v) {
    if (v.n == BigInt.zero) throw StateError('零除数');
    return v.n < BigInt.zero ? _R(-n * v.d, -d * v.n) : _R(n * v.d, d * v.n);
  }

  _R abs() => _R(n.abs(), d);
  bool get positive => n > BigInt.zero;
  bool get nonNegative => n >= BigInt.zero;
  bool get isZero => n == BigInt.zero;
  _R min(_R v) => compareTo(v) <= 0 ? this : v;
  _R max(_R v) => compareTo(v) >= 0 ? this : v;
  @override
  int compareTo(_R other) => (n * other.d).compareTo(other.n * d);
  double toDouble() => n.toDouble() / d.toDouble();

  String fixed(int scale) {
    final scaled = n.abs() * BigInt.from(10).pow(scale);
    var rounded = scaled ~/ d;
    if (scaled.remainder(d) * BigInt.from(2) >= d) rounded += BigInt.one;
    final text = rounded.toString().padLeft(scale + 1, '0');
    final sign = n < BigInt.zero && rounded != BigInt.zero ? '-' : '';
    if (scale == 0) return '$sign$text';
    final split = text.length - scale;
    return '$sign${text.substring(0, split)}.${text.substring(split)}';
  }
}

class _Exposure {
  _R buy = _R.zero, sell = _R.zero, buyPrice = _R.zero, sellPrice = _R.zero;
  _Exposure copy() => _Exposure()
    ..buy = buy
    ..sell = sell
    ..buyPrice = buyPrice
    ..sellPrice = sellPrice;
}

/// 复用原项目固定、阶梯、百分比保证金及对锁敞口规则，缺项返回不可估算。
double? calculateGts2MarginPreview({
  required Map<String, dynamic> detail,
  required Map<String, dynamic> quote,
  required List<Map<String, dynamic>> positions,
  required bool positionsLoaded,
  required int direction,
  required String lots,
  required String accountCurrency,
  required List<Map<String, dynamic>> fxQuotes,
  required int nowMs,
  String? pendingPrice,
}) {
  if (direction != 0 && direction != 1) return null;
  try {
    final margin = asMap(detail['margin']), group = asMap(detail['group']);
    final key = const {
      '1': 'normal',
      '2': 'special',
      '3': 'holiday',
    }['${margin['effectiveSet']}'];
    final until = marketNumber(margin['effectiveUntil']);
    if (detail['scope'] != 'group' ||
        margin['calculable'] != true ||
        key == null ||
        !positionsLoaded ||
        nowMs <= 0 ||
        (until != null && until > 0 && nowMs >= until)) {
      return null;
    }
    final mode = int.tryParse(textValue(margin['mode'])),
        groupMode = int.tryParse(textValue(group['marginMode']));
    if (![0, 1, 2].contains(mode) || ![0, 1].contains(groupMode)) return null;
    final selected = asMap(margin[key]);
    if (selected.isEmpty) return null;
    final amount = _R.parse(lots);
    if (amount == null || !amount.positive) return null;
    final before = _Exposure();
    for (final row in positions.where(
      (e) => textValue(e['symbol']) == detail['symbol'],
    )) {
      final dir = int.tryParse(textValue(row['direction'])),
          volume = _R.parse(
            row['volume'] ?? row['lots'] ?? row['setLot'] ?? row['set_lot'],
          );
      final open = mode == 2
          ? _R.parse(
              row['openPrice'] ??
                  row['open_price'] ??
                  asMap(row['price_pair'])['left'],
            )
          : _R.zero;
      if (![0, 1].contains(dir) ||
          volume == null ||
          !volume.positive ||
          open == null ||
          (mode == 2 && !open.positive)) {
        return null;
      }
      if (dir == 0) {
        before.buy = before.buy.plus(volume);
        before.buyPrice = before.buyPrice.plus(volume.times(open));
      } else {
        before.sell = before.sell.plus(volume);
        before.sellPrice = before.sellPrice.plus(volume.times(open));
      }
    }
    final after = before.copy();
    final open = mode == 2
        ? _R.parse(pendingPrice ?? quote[direction == 0 ? 'ask' : 'bid'])
        : _R.zero;
    if (open == null || (mode == 2 && !open.positive)) return null;
    if (direction == 0) {
      after.buy = after.buy.plus(amount);
      after.buyPrice = after.buyPrice.plus(amount.times(open));
    } else {
      after.sell = after.sell.plus(amount);
      after.sellPrice = after.sellPrice.plus(amount.times(open));
    }
    _R? calculate(_Exposure exposure) {
      final rawHedge = _R.parse(selected['hedged']);
      final hedge =
          rawHedge != null &&
              rawHedge.nonNegative &&
              rawHedge.compareTo(_R.hundred) <= 0
          ? rawHedge.div(_R.hundred)
          : null;
      final locked = exposure.buy.min(exposure.sell), two = _R.parse('2')!;
      if (mode == 0 && groupMode == 0) {
        if (hedge == null) return null;
        final initial = _R.parse(selected['initial']);
        if (initial == null || !initial.nonNegative) return null;
        return exposure.buy
            .minus(exposure.sell)
            .abs()
            .plus(locked.times(two).times(hedge))
            .times(initial);
      }
      if (mode == 0 && groupMode == 1) {
        final tiers = asMaps(detail['symbolMargins']);
        if (tiers.isEmpty) {
          final initial = _R.parse(selected['initial']);
          return initial == null || !initial.nonNegative
              ? null
              : exposure == before
              ? _R.zero
              : amount.times(initial);
        }
        if (hedge == null) return null;
        _R cursor = _R.zero;
        final normalized = <List<_R>>[];
        for (final tier in tiers) {
          final min = _R.parse(tier['rangeMin']),
              max = _R.parse(tier['rangeMax']),
              initial = _R.parse(asMap(tier[key])['initial']);
          if (min == null ||
              max == null ||
              initial == null ||
              !min.nonNegative ||
              !max.positive ||
              !initial.nonNegative ||
              max.compareTo(min) <= 0 ||
              min.compareTo(cursor) != 0) {
            return null;
          }
          normalized.add([min, max, initial]);
          cursor = max;
        }
        _R? tierFunction(_R value) {
          var covered = _R.zero, total = _R.zero;
          for (final tier in normalized) {
            if (covered.compareTo(value) >= 0) break;
            final amount = value.min(tier[1]).minus(tier[0]);
            if (amount.positive) {
              total = total.plus(amount.times(tier[2]));
              covered = covered.plus(amount);
            }
          }
          return covered.compareTo(value) == 0 ? total : null;
        }

        final max = exposure.buy.max(exposure.sell);
        if (max.isZero) return _R.zero;
        final maxMargin = tierFunction(max);
        if (maxMargin == null) return null;
        final minMargin = locked.div(max).times(maxMargin);
        return maxMargin
            .minus(minMargin)
            .plus(minMargin.times(two).times(hedge));
      }
      final candidates = asMaps(detail['percentageMargins'])
          .where(
            (row) =>
                row['symbol'] == detail['symbol'] &&
                '${row['status']}' == '${detail['status']}',
          )
          .toList();
      if (candidates.length != 1) return null;
      final ratio = <String, dynamic>{
        ...candidates.single,
        ...asMap(candidates.single[key]),
      };
      final raw = textValue(ratio['initial']),
          digits = int.tryParse(textValue(ratio['digits'])),
          contract = _R.parse(detail['contractSize']),
          initial = _R.parse(raw),
          rawLocked = _R.parse(ratio['hedged']);
      if (digits == null ||
          digits < 0 ||
          digits > 12 ||
          _decimalScale(raw) > digits ||
          contract == null ||
          !contract.positive ||
          initial == null ||
          !initial.nonNegative ||
          rawLocked == null ||
          !rawLocked.nonNegative ||
          rawLocked.compareTo(_R.hundred) > 0) {
        return null;
      }
      final rate =
              (raw.contains('.')
                      ? initial
                      : initial.div(_R(BigInt.from(10).pow(digits))))
                  .div(_R.hundred),
          lockedRate = rawLocked.div(_R.hundred);
      final buy = contract
              .times(rate)
              .times(mode == 2 ? exposure.buyPrice : exposure.buy),
          sell = contract
              .times(rate)
              .times(mode == 2 ? exposure.sellPrice : exposure.sell);
      final lockedBuy = exposure.buy.positive
              ? buy.times(locked).div(exposure.buy)
              : _R.zero,
          lockedSell = exposure.sell.positive
              ? sell.times(locked).div(exposure.sell)
              : _R.zero;
      final covered = lockedBuy.plus(lockedSell).times(lockedRate);
      return exposure.buy.compareTo(exposure.sell) >= 0
          ? buy.minus(lockedBuy).plus(covered)
          : sell.minus(lockedSell).plus(covered);
    }

    final from = textValue(
          detail['marginCurrency'] ?? margin['currency'],
        ).toUpperCase(),
        to = accountCurrency.toUpperCase();
    final fx = _gts2FxRate(
      quotes: fxQuotes,
      from: from,
      to: to,
      direction: direction,
      timeout: marketNumber(asMap(detail['trading'])['quoteTimeout']),
      nowMs: nowMs,
    );
    final a = calculate(before), b = calculate(after);
    if (a == null || b == null || fx == null || !fx.positive) return null;
    final result = b.minus(a).times(fx).toDouble();
    return result.isFinite ? result : null;
  } catch (_) {
    return null;
  }
}
