import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart' show AppState;
import '../core/gts2_trade_session.dart';
import '../widgets/s86_widgets.dart';
import 'configured_card_support.dart' show configuredWebUrl;
import 'davmu_order_handoff.dart';
import 'share_poster.dart';
import 'market_pages.dart' show MarketDetailPage;

Future<void> showS86OrderDetails(
  BuildContext context, {
  required Map<String, dynamic> order,
  required String kind,
  bool modern = true,
  VoidCallback? onClose,
  VoidCallback? onModify,
  VoidCallback? onPartialClose,
  VoidCallback? onCancel,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => S86OrderDetailsPage(
      order: order,
      kind: kind,
      modern: modern,
      onClose: onClose ?? onPartialClose,
      onModify: onModify,
      onCancel: onCancel,
    ),
  ),
);

double? _num(dynamic raw) {
  if (raw == null || raw == '' || raw is bool) return null;
  final value = double.tryParse('$raw');
  return value != null && value.isFinite ? value : null;
}

dynamic _first(Iterable<dynamic> values) =>
    values.where((value) => value != null && value != '').firstOrNull;

dynamic orderDetailPrice(
  Map<String, dynamic> order,
  String type, {
  String? fallbackSide,
}) {
  final direct = order[type];
  if (_num(direct) != null) return direct;
  if (type == 'close_price' && _num(order['price']) != null) {
    return order['price'];
  }
  final pair = asMap(order['price_pair']);
  for (final side in ['left', 'right']) {
    if (pair['${side}_type'] == type && _num(pair[side]) != null) {
      return pair[side];
    }
  }
  return fallbackSide == null ? null : pair[fallbackSide];
}

int? orderDetailPendingStatus(Map<String, dynamic> order) {
  for (final key in ['status', 'order_status', 'state', 'deal_status']) {
    final raw = order[key];
    final value = _num(raw is Map ? raw['code'] : raw);
    if (value != null && value == value.roundToDouble()) return value.toInt();
  }
  return null;
}

int? orderDetailExpirySeconds(Map<String, dynamic> order) {
  for (final key in ['expire_time', 'valid_time']) {
    final value = _num(order[key]);
    if (value == null || value <= 0) continue;
    final seconds = value > 1000000000000 ? (value / 1000).floor() : value;
    if (seconds >= 1000000000) return seconds.floor();
  }
  return null;
}

String orderDetailLots(dynamic lots, dynamic step) {
  final number = _num(lots)?.abs();
  if (number == null) return '--';
  if (number == 0) return '0';
  int decimals(dynamic value) {
    var text = '$value';
    if (text.toLowerCase().contains('e')) {
      text = _num(value)!.toStringAsFixed(20).replaceAll(RegExp(r'\.?0+$'), '');
    } else if (value is num && text.endsWith('.0')) {
      text = text.substring(0, text.length - 2);
    }
    return text.contains('.') ? text.split('.').last.length : 0;
  }

  final precision = decimals(
    (_num(step) ?? 0) > 0 ? step : number,
  ).clamp(0, 20);
  if (decimals(number) <= precision) return number.toStringAsFixed(precision);
  // 仅为展示按步长精度截断；提交手数仍由交易表单使用原始精确值校验。
  var factor = 1.0;
  for (var i = 0; i < precision; i++) {
    factor *= 10;
  }
  return ((number * factor).floor() / factor).toStringAsFixed(precision);
}

/// 对齐 modern 五类订单详情；只读会话只为当前详情提供报价。
class S86OrderDetailsPage extends StatefulWidget {
  const S86OrderDetailsPage({
    super.key,
    required this.order,
    required this.kind,
    this.onClose,
    this.onModify,
    this.onCancel,
    this.enableLive = true,
    this.quoteSessionFactory,
    this.modern = true,
    this.popBeforeAction = true,
    this.legacyTrade = false,
  });
  final Map<String, dynamic> order;
  final String kind;
  final VoidCallback? onClose, onModify, onCancel;
  final bool enableLive;
  final Gts2TradeSession Function(AppState)? quoteSessionFactory;
  final bool modern;
  final bool popBeforeAction;
  final bool legacyTrade;
  @override
  State<S86OrderDetailsPage> createState() => _S86OrderDetailsPageState();
}

class _S86OrderDetailsPageState extends State<S86OrderDetailsPage> {
  String? _owner;
  Gts2TradeSession? _live, _quoteLive;
  int _timezone = 8;
  bool _leaving = false;
  bool get _pending =>
      widget.kind == 'pendingOrder' || widget.kind == 'historyPending';
  bool get _active =>
      widget.kind == 'handleStash' || widget.kind == 'pendingOrder';
  bool get _historicalPending => widget.kind == 'historyPending';
  String _identity() {
    final app = AppScope.of(context);
    return '${identityHashCode(app)}:${app.runtime.apiBaseUrl}:${app.api.userId}:${app.api.sessionGeneration}:${app.platform}:${app.account['id']}:${app.account['type']}';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final owner = _identity();
    if (_owner == null) {
      _owner = owner;
      SharedPreferences.getInstance().then((prefs) {
        if (mounted && _owner == _identity()) {
          setState(() => _timezone = prefs.getInt('s86.timezone') ?? 8);
        }
      });
      final app = AppScope.of(context);
      final symbol = textValue(widget.order['symbol']);
      if (widget.enableLive &&
          widget.legacyTrade &&
          _active &&
          app.loggedIn &&
          app.platform == 'GTS2' &&
          symbol.isNotEmpty) {
        _live = Gts2TradeSession(app)..addListener(_changed);
        unawaited(_live!.connect(symbol: symbol).catchError((_) {}));
      }
    } else if (_owner != owner) {
      _closeLive();
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _bindQuote(Gts2TradeSession live) {
    if (!mounted ||
        !widget.enableLive ||
        _owner != _identity() ||
        live.symbol != textValue(widget.order['symbol']) ||
        identical(live, _quoteLive) ||
        !(ModalRoute.isCurrentOf(context) ?? true)) {
      return;
    }
    _quoteLive?.removeListener(_quoteChanged);
    _quoteLive = live..addListener(_quoteChanged);
    setState(() {});
  }

  void _quoteChanged() {
    final live = _quoteLive;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(live, _quoteLive) &&
          live?.symbol == textValue(widget.order['symbol']) &&
          _owner == _identity() &&
          (ModalRoute.isCurrentOf(context) ?? true)) {
        setState(() {});
      }
    });
  }

  void _closeLive() {
    // 只解除父视图监听，子图独占只读会话的关闭和释放。
    _quoteLive?.removeListener(_quoteChanged);
    _quoteLive = null;
    _live?.removeListener(_changed);
    _live?.dispose();
    _live = null;
  }

  @override
  void dispose() {
    _closeLive();
    super.dispose();
  }

  Map<String, dynamic> get _order {
    final order = Map<String, dynamic>.from(widget.order);
    final live = _quoteLive;
    final quote = !widget.enableLive
        ? null
        : widget.legacyTrade
        ? (_live?.isQuoteFresh == true ? _live!.tick : null)
        : (live?.symbol == textValue(order['symbol'])
              ? live?.freshDisplayTick
              : null);
    if (_active && quote != null) {
      final direction = tradePosterDirection(order['direction']);
      order.addAll({
        'source': 'gts2',
        'bid': quote['bid'],
        'ask': quote['ask'],
        'bid_price': quote['bid'],
        'ask_price': quote['ask'],
      });
      if (direction != null) {
        order['current_price'] = _pending
            ? (direction == 0 ? quote['ask'] : quote['bid'])
            : (direction == 0 ? quote['bid'] : quote['ask']);
      }
    }
    return order;
  }

  String _amount(dynamic raw, {bool signed = false}) {
    final value = _num(raw);
    if (value == null) return '--';
    return '${signed && value > 0 ? '+' : ''}${NumberFormat('#,##0.00', 'en_US').format(value)}';
  }

  String _price(dynamic raw) => _num(raw) == null ? '--' : '$raw';
  String _time(dynamic raw) {
    final value = _num(raw);
    if (value == null || value <= 0) return '--';
    try {
      final ms = value < 1000000000000 ? value * 1000 : value;
      return DateFormat('yyyy-MM-dd HH:mm:ss').format(
        DateTime.fromMillisecondsSinceEpoch(
          ms.round(),
          isUtc: true,
        ).add(Duration(hours: _timezone)),
      );
    } catch (_) {
      return '--';
    }
  }

  String _t(String key) => AppScope.of(context).t(key);
  String _status(Map<String, dynamic> order) {
    if (_historicalPending) {
      return _t(switch (orderDetailPendingStatus(order)) {
        2 => 'position_manager.pm_user_cancelled',
        3 => 'position_manager.pm_expired',
        4 => 'position_manager.pm_rejected',
        5 => 'position_manager.pm_pending_filled',
        _ => '--',
      });
    }
    return _t(
      _pending
          ? 'position_manager.pm_pending_status'
          : widget.kind == 'handleStash'
          ? 'position_manager.pm_holding_status'
          : widget.kind == 'history'
          ? 'position_manager.pm_position_closed'
          : 'already_transacted',
    );
  }

  String _openMethod(Map<String, dynamic> order) {
    final type = textValue(order['order_type']).toLowerCase();
    if (widget.kind == 'handleStash' &&
        ['market', 'limit', 'stop'].contains(type)) {
      return _t(
        {
          'market': 'market_price',
          'limit': 'limit_price',
          'stop': 'stop_loss_other',
        }[type]!,
      );
    }
    dynamic action = order['open_type'];
    if (widget.kind == 'handleStash') {
      if (_num(order['pending_order_no']) == null ||
          _num(order['pending_order_no']) == 0) {
        return _t('market_price');
      }
      action = order['action'];
    } else if (widget.kind == 'todayDeal' &&
        _num(action) == null &&
        _num(order['type']) == 0) {
      action = order['action'];
    }
    return _t(switch (_num(action)?.toInt()) {
      0 => 'market_price',
      1 => 'limit_price',
      2 => 'stop_loss_other',
      3 when widget.kind == 'handleStash' => 'manual',
      4 when widget.kind == 'handleStash' => 'take_profit',
      5 when widget.kind == 'handleStash' => 'stop_loss',
      6 when widget.kind == 'handleStash' => 'system_forced_liquidation',
      _ => '--',
    });
  }

  void _act(VoidCallback callback) {
    if (_leaving || _owner != _identity()) return;
    if (!widget.popBeforeAction) {
      callback();
      return;
    }
    _leaving = true;
    Navigator.of(context).pop();
    callback();
  }

  Future<void> _copy(String id) async {
    if (id.isEmpty || _owner != _identity()) return;
    await Clipboard.setData(ClipboardData(text: '#$id'));
    if (mounted) showMessage(context, _t('clipboard_success'));
  }

  Widget _detailRow(
    String label,
    String value, {
    Color? valueColor,
    Widget? accessory,
  }) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 24),
    child: Row(
      children: [
        Flexible(
          child: Text(
            _t(label),
            style: TextStyle(
              fontSize: 14,
              height: 19 / 14,
              color: configuredColor(context, 'var(--color-text-2)'),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 15, height: 22 / 15, color: valueColor),
          ),
        ),
        if (accessory != null) ...[const SizedBox(width: 4), accessory],
      ],
    ),
  );

  Widget _detailSeparator({bool visible = true}) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 8),
    child: Divider(
      height: .5,
      thickness: .5,
      color: visible
          ? configuredColor(context, 'var(--color-border)')
          : Colors.transparent,
    ),
  );

  DavmuOrderHandoff? _followerOrder(Map<String, dynamic> order) =>
      DavmuOrderHandoff.forOrder(
        AppScope.of(context),
        order,
        historical: widget.legacyTrade ? widget.kind == 'history' : !_active,
      );

  void _openProviderLink(String label, DavmuOrderHandoff? handoff) {
    if (_leaving || _owner != _identity()) return;
    if (label == 'followe_user') {
      if (handoff == null) return;
      unawaited(
        openLink(
          context,
          '/webview',
          params: {'url': handoff.url.toString(), 'davmuOrder': handoff},
        ),
      );
    } else {
      unawaited(
        openLink(
          context,
          '/webview',
          params: {
            'url': configuredWebUrl(
              context,
              '/davmu/documentary/detail/profit?active=1',
              siteRoot: true,
            ),
          },
        ),
      );
    }
  }

  Widget _copyProviderDetails(Map<String, dynamic> order) {
    final provider = asMap(order['sp_info']);
    final handoff = _followerOrder(order);
    final rows = [
      ('copy_market', _t('bring_single')),
      ('followe_user', textValue(provider['follow_count'], '0')),
      ('share_profit', _amount(_first([provider['share_profit'], 0]))),
    ];
    return Container(
      key: const ValueKey('order-detail-copy-provider'),
      color: configuredColor(context, 'var(--color-bg-card-2)'),
      padding: EdgeInsets.fromLTRB(
        16,
        widget.modern && !_pending && _active ? 16 : 12,
        16,
        16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _t('position_manager.pm_copy_trading_info'),
            style: const TextStyle(
              fontSize: 15,
              height: 19 / 15,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 12),
          for (final (index, (label, value)) in rows.indexed) ...[
            if (label == 'share_profit' ||
                (label == 'followe_user' && handoff != null))
              InkWell(
                onTap: () => _openProviderLink(label, handoff),
                child: _detailRow(
                  label,
                  value,
                  accessory: Icon(
                    Icons.chevron_right,
                    size: 16,
                    color: configuredColor(context, 'var(--color-text-3)'),
                  ),
                ),
              )
            else
              _detailRow(label, value),
            if (index < rows.length - 1) _detailSeparator(),
          ],
        ],
      ),
    );
  }

  Widget _detailBadge(String label, Color? foreground, Color? background) =>
      Container(
        constraints: const BoxConstraints(minHeight: 16),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: 10,
              height: 1.2,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      );

  Widget _summaryPair(Widget first, Widget second) => LayoutBuilder(
    builder: (context, bounds) {
      final gap = bounds.maxWidth < 240 ? 16.0 : 57.0;
      final width = ((bounds.maxWidth - gap) / 2).clamp(0.0, 120.0);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          SizedBox(width: width, child: first),
          SizedBox(width: width, child: second),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (_owner != _identity()) {
      return PageFrame(
        title: _t('order_number'),
        child: const EmptyView(message: '账户已变化，请返回后重新打开订单。'),
      );
    }
    final order = _order;
    final direction = tradePosterDirection(order['direction']);
    final rise = configuredColor(context, 'var(--color-up)');
    final fall = configuredColor(context, 'var(--color-down)');
    final profit = _num(order['profit']) == null
        ? null
        : _active
        ? tradePosterProfit(order)
        : _num(order['profit']);
    final net = profit == null
        ? null
        : profit + (_num(order['overnight_interest']) ?? 0);
    final id = textValue(
      _first([
        order['order_id'],
        if (widget.kind == 'history' || widget.kind == 'todayDeal')
          order['position_id'],
        order['order_no'],
      ]),
    );
    final lots = _historicalPending && app.platform == 'GTS2'
        ? order['initial_lots']
        : order['lots'];
    final expired = orderDetailExpirySeconds(order);
    final todayDeal = widget.kind == 'todayDeal';
    final status = _status(order);
    final prices = <(String, dynamic)>[];
    if (_historicalPending) {
      final raw = orderDetailPendingStatus(order);
      prices.add((
        raw == 5
            ? 'open_price_title'
            : raw == 2
            ? 'position_manager.pm_cancel_price'
            : 'last_price_title',
        raw == 5
            ? order['open_price']
            : _first([
                if (raw != 2 || _num(order['cancel_price']) != 0)
                  order['cancel_price'],
                order['current_price'],
              ]),
      ));
      prices.add(('entrust_price', order['pending_price']));
      if (raw != 5) prices.add(prices.removeAt(0));
    } else {
      prices.add((
        _active
            ? 'last_price_title'
            : widget.kind == 'todayDeal'
            ? (_num(order['type']) == 0 ? 'transaction_price' : 'exit_price')
            : 'exit_price',
        _active
            ? orderDetailPrice(order, 'current_price', fallbackSide: 'right')
            : orderDetailPrice(order, 'close_price', fallbackSide: 'right'),
      ));
      prices.add((
        _pending ? 'entrust_price' : 'open_price_title',
        orderDetailPrice(
          order,
          _pending ? 'pending_price' : 'open_price',
          fallbackSide: 'left',
        ),
      ));
      if (widget.kind != 'history') {
        prices.addAll([
          ('take_profit', order['take_profit']),
          ('stop_loss', order['stop_loss']),
        ]);
      }
    }
    final rows = <(String, String, bool)>[
      (
        'position_manager.pm_trading_account',
        app.account['id'] == null
            ? '--'
            : '${textValue(app.account['label'], _t('${app.account['type']}' == '1' ? 'demo_account' : 'real_account'))}(${app.account['id']})',
        false,
      ),
      ('order_number', id.isEmpty ? '--' : '#$id', true),
      ('order_status', status, false),
      if (!_pending)
        ('position_manager.pm_open_method', _openMethod(order), false),
      if (widget.kind == 'handleStash' || todayDeal)
        (
          'position_manager.pm_source_pending',
          textValue(
            _first([order['source_order_no'], order['pending_order_no']]),
            '--',
          ),
          false,
        ),
      if (!_pending)
        (
          'overnight_interest_2',
          _amount(order['overnight_interest'], signed: true),
          false,
        ),
      (
        _pending || todayDeal
            ? 'position_manager.pm_entrust_time'
            : widget.kind == 'history'
            ? 'position_manager.pm_pending_filled_time'
            : 'open_time',
        _time(
          _pending
              ? order['created_time']
              : _first([order['open_time'], order['created_time']]),
        ),
        false,
      ),
      if (_pending)
        ('position_manager.pm_validity_time', _time(expired), false),
      if (widget.kind == 'history')
        (
          'close_time',
          _time(_first([order['close_time'], order['updated_time']])),
          false,
        ),
      if (_historicalPending &&
          [2, 5].contains(orderDetailPendingStatus(order)))
        (
          orderDetailPendingStatus(order) == 5
              ? 'open_time'
              : 'position_manager.pm_cancel_time',
          _time(order['updated_time']),
          false,
        ),
      if (_historicalPending)
        (
          'position_manager.pm_end_reason',
          _t(switch (orderDetailPendingStatus(order)) {
            2 => 'position_manager.pm_user_cancel_manual',
            3 => 'position_manager.pm_expired',
            4 => 'position_manager.pm_rejected',
            5 => 'position_manager.pm_pending_filled',
            _ => '--',
          }),
          false,
        ),
    ];
    final callback = widget.onClose ?? widget.onCancel;
    final terminal =
        app.user['mt5_terminal_customer'] == true ||
        _num(app.account['trading_channel']) == 2;
    if (widget.legacyTrade) {
      return _legacyDetails(order, direction, profit, net, id, terminal);
    }
    final theme = configuredColor(context, 'var(--color-theme)');
    final textColor = configuredColor(context, 'var(--color-text)');
    final cardColor = configuredColor(context, 'var(--color-bg-card-2)');
    final buttonSurface = configuredColor(context, 'var(--color-bg-card)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    final activeStatusColor = _pending ? const Color(0xfff1851b) : theme;
    final badgeColor = _active
        ? _pending
              ? const Color(0x1af1851b)
              : const Color(0x1a2d7aff)
        : textColor;
    final history = widget.kind == 'history' || _historicalPending;
    final current = _num(prices.first.$2);
    final trigger = _num(order['pending_price']);
    final comparison = current == null || trigger == null || direction == null
        ? null
        : direction == 0
        ? current - trigger
        : trigger - current;
    final priceChange = _pending
        ? !_historicalPending || orderDetailPendingStatus(order) == 5
              ? comparison
              : null
        : profit;
    final firstPriceColor = priceChange == null || priceChange == 0
        ? null
        : priceChange > 0
        ? rise
        : fall;
    final symbol = textValue(order['symbol'], '--');
    final alias = textValue(order['symbol_alias']);
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    const buttonText = TextStyle(
      fontFamily: 'packages/s86_app/SourceHanSansCN',
      fontSize: 16,
      fontWeight: FontWeight.w400,
    );
    final secondaryStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      foregroundColor: widget.modern ? theme : textColor,
      backgroundColor: buttonSurface,
      side: BorderSide.none,
      shape: buttonShape,
      textStyle: buttonText,
    );
    final primaryStyle = FilledButton.styleFrom(
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      backgroundColor: widget.modern ? buttonSurface : theme,
      foregroundColor: widget.modern ? theme : Colors.white,
      shape: buttonShape,
      textStyle: buttonText,
    );
    final buttons = <Widget>[
      if (!terminal && _active && widget.onModify != null)
        Expanded(
          child: OutlinedButton(
            style: secondaryStyle,
            onPressed: () => _act(widget.onModify!),
            child: Text(
              _t(
                _pending
                    ? 'position_manager.pm_modify_pending'
                    : 'take_profit_and_stop_loss',
              ),
            ),
          ),
        ),
      if (!terminal && _active && callback != null)
        Expanded(
          child: FilledButton(
            style: primaryStyle,
            onPressed: () => _act(callback),
            child: Text(_t(_pending ? 'cancel_order' : 'close_a_position')),
          ),
        ),
      if (!terminal && history)
        Expanded(
          child: OutlinedButton(
            style: secondaryStyle,
            onPressed: direction == null
                ? null
                : () => openLink(
                    context,
                    widget.modern ? '/transaction2' : '/transaction',
                    params: {
                      'symbol': order['symbol'],
                      'direction': direction == 0 ? 'buy' : 'sell',
                      'sourceTradeRouteName': widget.modern
                          ? 'positionmanager2'
                          : '/market/detail/',
                    },
                  ),
            child: Text(_t('position_manager.pm_order_again')),
          ),
        ),
      if (history)
        Expanded(
          child: FilledButton(
            style: primaryStyle,
            onPressed: id.isEmpty ? null : () => _copy(id),
            child: Text(_t('position_manager.pm_copy_order_number')),
          ),
        ),
    ];
    return Scaffold(
      key: ValueKey(
        'order-detail-${widget.modern ? 'modern' : 'classic'}-${widget.kind}',
      ),
      backgroundColor: configuredColor(context, 'var(--color-bg-2)'),
      appBar: AppBar(
        toolbarHeight: 54,
        backgroundColor: cardColor,
        titleSpacing: widget.modern ? 0 : null,
        centerTitle: !widget.modern,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: widget.modern
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            Text(
              symbol,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 20,
                height: 1,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (app.locale.startsWith('zh') &&
                alias.isNotEmpty &&
                alias != symbol)
              Text(
                alias,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  height: 1,
                  color: configuredColor(context, 'var(--color-text-2)'),
                ),
              ),
          ],
        ),
        actions: [
          if (widget.modern && !_pending && !_historicalPending)
            IconButton(
              tooltip: _t('share'),
              onPressed: () {
                if (_owner != _identity()) return;
                showTradeSharePoster(
                  context,
                  modern: widget.modern,
                  order: {
                    ...order,
                    'open_price': orderDetailPrice(
                      order,
                      'open_price',
                      fallbackSide: 'left',
                    ),
                    if (!_active)
                      'close_price': orderDetailPrice(
                        order,
                        'close_price',
                        fallbackSide: 'right',
                      ),
                  },
                );
              },
              icon: S86Image(
                'assets/images/positionmanager2/position_icon_share_new.svg',
                width: 20,
                height: 20,
                color: Theme.of(context).brightness == Brightness.dark
                    ? Colors.white
                    : null,
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.legacyTrade &&
                  ['handleStash', 'pendingOrder'].contains(widget.kind) &&
                  textValue(order['symbol']).isNotEmpty)
                MarketDetailPage.quote(
                  key: ValueKey('order-quote-${order['symbol']}'),
                  symbol: textValue(order['symbol']),
                  modern: widget.modern,
                  liveEnabled: widget.enableLive,
                  liveSessionFactory: widget.quoteSessionFactory,
                  onQuoteSession: _bindQuote,
                ),
              if (_active && widget.modern) const SizedBox(height: 8),
              Container(
                key: const ValueKey('order-detail-summary'),
                color: cardColor,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      children: [
                        _detailBadge(
                          direction == null
                              ? '--'
                              : _t(
                                  direction == 0
                                      ? 'long_position'
                                      : 'short_position',
                                ),
                          direction == null
                              ? muted
                              : direction == 0
                              ? rise
                              : fall,
                          direction == null
                              ? null
                              : configuredColor(
                                  context,
                                  (direction == 0) == app.greenUp
                                      ? 'var(--color-success-soft)'
                                      : 'var(--color-danger-soft)',
                                ),
                        ),
                        Text(
                          '${orderDetailLots(lots, order['step_lot'])}${_t('hand')}',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        _detailBadge(
                          status,
                          _active ? activeStatusColor : Colors.white,
                          badgeColor,
                        ),
                      ],
                    ),
                    if (!_pending || _historicalPending) ...[
                      const SizedBox(height: 12),
                      _summaryPair(
                        _metric(
                          _t(
                            _historicalPending
                                ? 'position_manager.pm_history_pending_status'
                                : 'floating_profit_loss',
                          ),
                          _historicalPending
                              ? status
                              : _amount(profit, signed: true),
                          labelColor: widget.modern && _active
                              ? textColor
                              : muted,
                          valueSize: _historicalPending ? 14 : 20,
                          color: _historicalPending
                              ? configuredColor(context, 'var(--color-text-2)')
                              : profit == null || profit == 0
                              ? null
                              : profit > 0
                              ? rise
                              : fall,
                        ),
                        _metric(
                          _t(
                            _historicalPending
                                ? 'position_manager.pm_process_result'
                                : 'net_profit_and_loss',
                          ),
                          _historicalPending
                              ? _t(switch (orderDetailPendingStatus(order)) {
                                  2 => 'revoked',
                                  3 || 4 => 'position_manager.pm_not_filled',
                                  5 => 'position_manager.pm_position_generated',
                                  _ => '--',
                                })
                              : _amount(net, signed: true),
                          labelColor: widget.modern && _active
                              ? textColor
                              : muted,
                          valueSize: _historicalPending ? 14 : 20,
                          color: _historicalPending
                              ? configuredColor(context, 'var(--color-text-2)')
                              : net == null || net == 0
                              ? null
                              : net > 0
                              ? rise
                              : fall,
                        ),
                      ),
                    ],
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        2,
                        12,
                        2,
                        _active && _pending ? 0 : 12,
                      ),
                      child: Divider(
                        height: .5,
                        thickness: .5,
                        color: configuredColor(context, 'var(--color-border)'),
                      ),
                    ),
                    if (history && !widget.modern)
                      _summaryPair(
                        _detailPrice(
                          prices.first,
                          muted,
                          history: history,
                          valueColor: firstPriceColor,
                        ),
                        _detailPrice(prices.last, muted, history: history),
                      )
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: widget.modern || !_active ? 14 : 0,
                        children: [
                          for (final (index, entry) in prices.indexed)
                            Expanded(
                              child: _detailPrice(
                                entry,
                                widget.modern && _active && !_pending
                                    ? textColor
                                    : muted,
                                history: history,
                                valueColor: index == 0 ? firstPriceColor : null,
                              ),
                            ),
                          if (widget.modern)
                            for (var index = prices.length; index < 4; index++)
                              const Expanded(child: SizedBox.shrink()),
                        ],
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Container(
                key: const ValueKey('order-detail-info'),
                color: cardColor,
                padding: EdgeInsets.fromLTRB(
                  16,
                  widget.modern && _active && !_pending ? 16 : 12,
                  16,
                  16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t('position_manager.pm_order_info'),
                      style: const TextStyle(
                        fontSize: 16,
                        height: 19 / 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    SizedBox(height: widget.modern ? 16 : 12),
                    for (final (index, (label, value, copy))
                        in rows.indexed) ...[
                      _detailRow(
                        label,
                        value,
                        valueColor: _active && label == 'order_status'
                            ? activeStatusColor
                            : null,
                        accessory: copy && id.isNotEmpty
                            ? InkWell(
                                onTap: () => _copy(id),
                                child: const Icon(
                                  Icons.copy_outlined,
                                  size: 12,
                                ),
                              )
                            : null,
                      ),
                      if (index < rows.length - 1)
                        _detailSeparator(visible: !widget.modern),
                    ],
                  ],
                ),
              ),
              if (!history &&
                  order['is_copy_order'] == true &&
                  order['is_origin_order'] == true) ...[
                const SizedBox(height: 8),
                _copyProviderDetails(order),
              ],
            ],
          ),
        ),
      ),
      bottomNavigationBar: buttons.isEmpty
          ? null
          : DecoratedBox(
              key: const ValueKey('order-detail-footer'),
              decoration: BoxDecoration(
                color: cardColor,
                border: Border(
                  top: BorderSide(
                    width: .5,
                    color: configuredColor(context, 'var(--color-border)'),
                  ),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Row(spacing: 20, children: buttons),
                ),
              ),
            ),
    );
  }

  Widget _legacyDetails(
    Map<String, dynamic> order,
    int? direction,
    double? profit,
    double? net,
    String id,
    bool terminal,
  ) {
    final close = widget.onClose ?? widget.onCancel;
    final sections = <List<(String, String)>>[
      [
        (
          'direction',
          direction == null
              ? '--'
              : _t(direction == 0 ? 'long_position' : 'short_position'),
        ),
        (
          'trading_volume',
          '${orderDetailLots(order['lots'], order['step_lot'])}${_t('hand')}',
        ),
      ],
      [
        (
          _pending ? 'entrust_price' : 'open_price_title',
          _price(
            orderDetailPrice(
              order,
              _pending ? 'pending_price' : 'open_price',
              fallbackSide: 'left',
            ),
          ),
        ),
        if (widget.kind == 'history')
          (
            'exit_price',
            _price(
              orderDetailPrice(order, 'close_price', fallbackSide: 'right'),
            ),
          ),
        (
          'stop_loss',
          (_num(order['stop_loss']) ?? 0) == 0
              ? _t('no_setting')
              : _price(order['stop_loss']),
        ),
        (
          'take_profit',
          (_num(order['take_profit']) ?? 0) == 0
              ? _t('no_setting')
              : _price(order['take_profit']),
        ),
      ],
      [
        ('order_number', id.isEmpty ? '--' : '#$id'),
        if (!_pending)
          (
            'overnight_interest_2',
            '${_amount(order['overnight_interest'])} USD',
          ),
        if (_pending) ('validity', _time(orderDetailExpirySeconds(order))),
        if (!_pending) ('open_time', _time(order['open_time'])),
        if (_pending)
          (
            'order_type',
            _t(
              _num(order['pending_type']) == 1
                  ? 'limit_price'
                  : 'stop_loss_other',
            ),
          ),
        if (_pending)
          ('position_manager.pm_entrust_time', _time(order['created_time'])),
        if (widget.kind == 'history')
          (
            'close_type',
            _t(switch (_num(order['close_type'])?.toInt()) {
              0 => 'manual',
              1 => 'take_profit',
              2 => 'stop_loss',
              3 => 'system_forced_liquidation',
              _ => '--',
            }),
          ),
        if (widget.kind == 'history')
          ('close_time', _time(order['close_time'])),
      ],
    ];
    final copy = asMap(order['follow_info']),
        provider = asMap(order['sp_info']);
    final isProvider =
        order['is_copy_order'] == true && order['is_origin_order'] == true;
    final handoff = isProvider ? _followerOrder(order) : null;
    if (order['is_copy_order'] == true) {
      sections.add(
        order['is_origin_order'] == true
            ? [
                (
                  'trader_account',
                  textValue(provider['signal_provider_name'], '--'),
                ),
                ('followe_user', textValue(provider['follow_count'], '0')),
                (
                  'share_profit',
                  '${_amount(provider['share_profit'] ?? 0)} USD',
                ),
              ]
            : [
                (
                  'copy_market',
                  _num(copy['follow_type']) == 1 ? '公域跟单' : '私域跟单',
                ),
                (
                  'trader_account',
                  textValue(copy['signal_provider_name'], '--'),
                ),
                if (widget.kind == 'history')
                  (
                    copy['is_profit'] == true
                        ? 'contribution_sharing'
                        : 'uncompensated_reason',
                    copy['is_profit'] == true
                        ? '${_amount(copy['share_profit'] ?? 0)} USD'
                        : copy['is_compensated'] == true
                        ? '${_amount(copy['compensation_amount'] ?? 0)} USD'
                        : textValue(copy['uncompensated_reason'], '--'),
                  ),
              ],
      );
    }
    Widget row(String key, String value) {
      final clickable =
          isProvider &&
          (key == 'share_profit' || (key == 'followe_user' && handoff != null));
      return InkWell(
        onTap: clickable ? () => _openProviderLink(key, handoff) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _t(key),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              Flexible(child: Text(value, textAlign: TextAlign.right)),
              if (clickable) const Icon(Icons.chevron_right, size: 16),
              if (key == 'order_number' && id.isNotEmpty)
                IconButton(
                  tooltip: _t('copy'),
                  onPressed: () => _copy(id),
                  icon: const Icon(Icons.copy_outlined, size: 14),
                ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      key: ValueKey('legacy-trade-detail-${widget.kind}'),
      backgroundColor: configuredColor(context, 'var(--color-bg-2)'),
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(Icons.close),
        ),
        title: Text(
          '${_t(widget.kind == 'handleStash'
              ? 'hold_a_position'
              : _pending
              ? 'pending_orders'
              : 'order')}${_t('details')}',
        ),
      ),
      body: ListView(
        children: [
          Container(
            color: configuredColor(context, 'var(--color-bg-card-2)'),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  textValue(order['symbol'], '--'),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (textValue(order['symbol_alias']).isNotEmpty)
                  Text(textValue(order['symbol_alias'])),
                if (!_pending) ...[
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: _metric(
                          '${_t('profit_and_loss')}(USD)',
                          _amount(profit, signed: true),
                        ),
                      ),
                      Expanded(
                        child: _metric(
                          '${_t('net_profit_and_loss')}(USD)',
                          _amount(net, signed: true),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          for (final section in sections) ...[
            const SizedBox(height: 8),
            Container(
              color: configuredColor(context, 'var(--color-bg-card-2)'),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                children: [
                  for (final field in section) row(field.$1, field.$2),
                ],
              ),
            ),
          ],
        ],
      ),
      bottomNavigationBar: !_active || terminal
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    if (widget.onModify != null)
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _act(widget.onModify!),
                          child: Text(_t('modify')),
                        ),
                      ),
                    const SizedBox(width: 12),
                    if (close != null)
                      Expanded(
                        child: FilledButton(
                          onPressed: () => _act(close),
                          child: Text(
                            _t(_pending ? 'cancel_order' : 'close_a_position'),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _detailPrice(
    (String, dynamic) entry,
    Color labelColor, {
    required bool history,
    Color? valueColor,
  }) => Padding(
    padding: EdgeInsets.symmetric(
      vertical: 4,
      horizontal: history && !widget.modern ? 0 : 6,
    ),
    child: _metric(
      _t(entry.$1),
      _price(entry.$2),
      labelColor: labelColor,
      color: valueColor,
      valueSize: _active ? 13 : 14,
      valueWeight: _active ? FontWeight.w400 : FontWeight.w500,
    ),
  );

  Widget _metric(
    String title,
    String value, {
    Color? color,
    Color? labelColor,
    double valueSize = 20,
    FontWeight valueWeight = FontWeight.w500,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(fontSize: 12, color: labelColor),
      ),
      const SizedBox(height: 4),
      Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: valueSize,
          fontWeight: valueWeight,
          color: color,
        ),
      ),
    ],
  );
}
