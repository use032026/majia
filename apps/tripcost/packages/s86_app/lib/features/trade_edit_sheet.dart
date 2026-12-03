import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_scope.dart';
import '../widgets/s86_widgets.dart';
import 'order_detail_sheet.dart' show orderDetailExpirySeconds, orderDetailLots;
import 'trade_expiry_picker.dart';

/// GTS2 挂单按用户时区的 05:00 划分交易日/周，结果始终为 UTC 秒。
int tradePendingExpiry(
  String preset, {
  required int nowMs,
  required int offsetHours,
}) {
  final trading = DateTime.fromMillisecondsSinceEpoch(
    nowMs,
    isUtc: true,
  ).add(Duration(hours: offsetHours - 5));
  var start = DateTime.utc(trading.year, trading.month, trading.day);
  var days = 1;
  if (preset == 'week') {
    start = start.subtract(Duration(days: trading.weekday - 1));
    days = 7;
  }
  return start
              .add(Duration(days: days, hours: 5 - offsetHours))
              .millisecondsSinceEpoch ~/
          1000 -
      1;
}

/// 对应 H5 utils/tradeMaxDeviation.ts：按数据源和品种记住正整数点数。
String tradeDeviationPreferenceKey(String platform, String symbol) =>
    'transaction:max-deviation:${platform.toLowerCase()}:${symbol.trim()}';

int? parseTradeDeviationPoints(String value) {
  final text = value.trim();
  if (!RegExp(r'^\d+$').hasMatch(text)) return null;
  final points = int.tryParse(text);
  return points != null && points > 0 && points <= 1000000 ? points : null;
}

Future<int?> readTradeDeviationPreference(
  String platform,
  String symbol,
) async {
  final prefs = await SharedPreferences.getInstance();
  return parseTradeDeviationPoints(
    textValue(prefs.get(tradeDeviationPreferenceKey(platform, symbol))),
  );
}

Future<void> saveTradeDeviationPreference(
  String platform,
  String symbol,
  String value,
) async {
  if (symbol.trim().isEmpty) return;
  final prefs = await SharedPreferences.getInstance();
  final key = tradeDeviationPreferenceKey(platform, symbol);
  final points = parseTradeDeviationPoints(value);
  final saved = points == null
      ? await prefs.remove(key)
      : await prefs.setString(key, '$points');
  if (!saved) throw StateError('最大偏移偏好保存失败');
}

/// 表单只收集用户输入；提交前由当前账户的真实规则与最新报价重新验证。
typedef TradeEditBand = ({
  String text,
  String suggested,
  double min,
  double max,
  int digits,
});
typedef TradeEditPreview = ({
  TradeEditBand? pending,
  TradeEditBand? takeProfit,
  TradeEditBand? stopLoss,
  String? takeProfitPnl,
  String? stopLossPnl,
});
typedef TradeEditPreviewBuilder =
    TradeEditPreview Function(
      Map<String, dynamic> quote,
      String pendingPrice,
      String? takeProfit,
      String? stopLoss,
    );

class TradeEditSheet extends StatefulWidget {
  const TradeEditSheet({
    super.key,
    required this.action,
    required this.order,
    required this.info,
    this.quote = const {},
    this.quoteChanges,
    this.readLiveQuote,
    this.buildPreview,
    this.modern = false,
    this.nowMs,
    this.onSubmit,
  });
  final String action;
  final Map<String, dynamic> order, info, quote;
  final Listenable? quoteChanges;
  final Map<String, dynamic>? Function()? readLiveQuote;
  final TradeEditPreviewBuilder? buildPreview;
  final bool modern;
  final int Function()? nowMs;

  /// Returns null to close the sheet, or a user-facing error to keep the draft.
  final Future<String?> Function(Map<String, dynamic> values)? onSubmit;
  @override
  State<TradeEditSheet> createState() => _TradeEditSheetState();
}

class _TradeEditSheetState extends State<TradeEditSheet> {
  late final TextEditingController _lots, _price, _tp, _sl, _deviation;
  late bool _useTp, _useSl;
  DateTime? _pickedExpiryDate;
  late final int _expiryOpenedAtMs;
  int _timezone = 8;
  String? _error;
  bool _simpleClose = true, _changingSimple = false, _savingForm = false;
  int _deviationRevision = 0;
  String? _deviationPlatform;
  bool get _close => widget.action == 'closeOut';
  bool get _pending => widget.action == 'editPending';
  Map<String, dynamic> get _currentQuote => widget.readLiveQuote == null
      ? widget.quote
      : widget.readLiveQuote!.call() ?? const {};
  TradeEditPreview? get _preview => widget.buildPreview?.call(
    _currentQuote,
    _price.text,
    _useTp ? _tp.text : null,
    _useSl ? _sl.text : null,
  );
  @override
  void initState() {
    super.initState();
    final order = widget.order;
    _lots = TextEditingController(
      text: textValue(order['lots']).replaceFirst(RegExp(r'^-'), ''),
    );
    _price = TextEditingController(
      text: textValue(
        order['pending_price'] ?? order['price'] ?? order['open_price'],
      ),
    );
    _tp = TextEditingController(text: textValue(order['take_profit']));
    _sl = TextEditingController(text: textValue(order['stop_loss']));
    _deviation = TextEditingController();
    _useTp = (double.tryParse(_tp.text) ?? 0) > 0;
    _useSl = (double.tryParse(_sl.text) ?? 0) > 0;
    final orderClock = widget.nowMs?.call() ?? 0;
    _expiryOpenedAtMs = orderClock > 0
        ? orderClock
        : DateTime.now().millisecondsSinceEpoch;
    final revision = _deviationRevision;
    SharedPreferences.getInstance().then((prefs) async {
      if (!mounted) return;
      final app = AppScope.of(context);
      final platform = _deviationPlatform ?? app.platform;
      setState(() {
        _timezone = prefs.getInt('s86.timezone') ?? 8;
        _simpleClose = prefs.getBool('s86.simpleClose') ?? true;
      });
      if (!_close) return;
      try {
        final remembered = await readTradeDeviationPreference(
          platform,
          textValue(widget.order['symbol']),
        );
        if (mounted && revision == _deviationRevision && remembered != null) {
          _deviation.text = '$remembered';
        }
      } catch (_) {
        if (mounted) showMessage(context, '最大偏移偏好未能读取');
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _deviationPlatform ??= AppScope.of(context).platform;
  }

  void _deviationChanged(String value) {
    _deviationRevision++;
    final platform = _deviationPlatform ?? AppScope.of(context).platform;
    unawaited(
      saveTradeDeviationPreference(
        platform,
        textValue(widget.order['symbol']),
        value,
      ).catchError((Object _) {
        if (mounted) showMessage(context, '最大偏移未能保存');
      }),
    );
  }

  @override
  void dispose() {
    for (final controller in [_lots, _price, _tp, _sl, _deviation]) {
      controller.dispose();
    }
    super.dispose();
  }

  DateTime get _expiryCalendarDate {
    final saved = orderDetailExpirySeconds(widget.order);
    return _pickedExpiryDate ??
        (saved == null
            ? pendingTradeDefaultDate(_expiryOpenedAtMs, _timezone)
            : pendingTradeCalendarDate(saved * 1000, _timezone));
  }

  Future<void> _pickExpiry() async {
    final app = AppScope.of(context);
    final generation = app.api.sessionGeneration;
    final day = await showPendingTradeCalendar(
      context,
      initialDate: _expiryCalendarDate,
      currentYear: pendingTradeCalendarDate(
        DateTime.now().millisecondsSinceEpoch,
        _timezone,
      ).year,
    );
    if (day != null &&
        mounted &&
        identical(AppScope.of(context), app) &&
        generation == app.api.sessionGeneration &&
        !_savingForm) {
      setState(() => _pickedExpiryDate = day);
    }
  }

  Widget _field(
    TextEditingController controller,
    String title, {
    String? hint,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      controller: controller,
      onChanged: identical(controller, _deviation) ? _deviationChanged : null,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: title,
        helperText: hint,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  double? _positivePrice(dynamic raw) {
    final value = double.tryParse(textValue(raw));
    return value != null && value.isFinite && value > 0 ? value : null;
  }

  Widget _editSummary() {
    final app = AppScope.of(context), order = widget.order;
    final modern = widget.modern;
    final direction = int.tryParse(textValue(order['direction']));
    final isLong = direction == 0, isShort = direction == 1;
    final symbol = textValue(order['symbol']);
    final alias = textValue(
      order['symbol_alias'] ?? widget.info['symbol_alias'],
    );
    final showAlias =
        (app.locale == 'zh-CN' || app.locale == 'zh-TW') &&
        alias.isNotEmpty &&
        alias != symbol;
    final lot = orderDetailLots(
      order['lots'],
      widget.info['step_lot'] ?? order['step_lot'],
    );
    final pair = asMap(order['price_pair']);
    final open = _pending
        ? order['pending_price'] ??
              order['price'] ??
              order['open_price'] ??
              pair['left']
        : order['open_price'] ?? pair['left'];
    final side = (_pending ? isLong : isShort) ? 'ask' : 'bid';
    final currentQuote = _currentQuote;
    final quote = currentQuote[side] ?? currentQuote['${side}_price'];
    final current = isLong || isShort
        ? quote ??
              (_pending || widget.readLiveQuote != null
                  ? null
                  : order['current_price'] ?? pair['right'])
        : null;
    final openNumber = _positivePrice(open),
        currentNumber = _positivePrice(current);
    final red = configuredColor(
      context,
      modern ? 'var(--color-danger)' : 'var(--color-up)',
    );
    final green = configuredColor(
      context,
      modern ? 'var(--color-success)' : 'var(--color-down)',
    );
    final primary = configuredColor(context, 'var(--color-text)');
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final directionColor = isLong
        ? red
        : isShort
        ? green
        : secondary;
    final tint = isLong == (modern || !app.greenUp)
        ? 'var(--color-danger-soft)'
        : 'var(--color-success-soft)';
    final difference =
        (isLong || isShort) && openNumber != null && currentNumber != null
        ? (currentNumber - openNumber) * (isLong ? 1 : -1)
        : 0.0;
    final split = !_pending || modern;
    return Container(
      key: const ValueKey('trade-edit-summary'),
      constraints: BoxConstraints(minHeight: modern ? 52 : 0),
      padding: modern
          ? const EdgeInsets.only(bottom: 12)
          : const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: modern ? null : configuredColor(context, 'var(--color-bg-card)'),
        borderRadius: modern ? null : BorderRadius.circular(12),
        border: modern
            ? Border(
                bottom: BorderSide(
                  color: configuredColor(context, 'var(--color-border)'),
                  width: .5,
                ),
              )
            : _pending
            ? Border.all(color: configuredColor(context, 'var(--color-border)'))
            : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Text.rich(
                  TextSpan(
                    text: symbol,
                    children: [
                      if (showAlias)
                        TextSpan(
                          text: '  $alias',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w400,
                            color: secondary,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: primary,
                  ),
                ),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      constraints: const BoxConstraints(minHeight: 16),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        color: isLong || isShort
                            ? configuredColor(context, tint)
                            : Colors.transparent,
                      ),
                      child: Text(
                        isLong
                            ? app.t('long_position')
                            : isShort
                            ? app.t('short_position')
                            : '--',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          color: directionColor,
                        ),
                      ),
                    ),
                    Text.rich(
                      TextSpan(
                        text: lot,
                        children: [
                          if (lot != '--')
                            TextSpan(
                              text: '  ${app.t('hand')}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                        ],
                      ),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: primary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 6,
              children: [
                Text(
                  split
                      ? "${app.t('open_price_title')}/${app.t('position_manager.pm_current_price')}"
                      : app.t('last_price_title'),
                  textAlign: TextAlign.end,
                  style: TextStyle(fontSize: 14, color: primary),
                ),
                Text.rich(
                  TextSpan(
                    children: [
                      if (split)
                        TextSpan(
                          text: '${openNumber == null ? '--' : open} → ',
                        ),
                      TextSpan(
                        text: currentNumber == null ? '--' : '$current',
                        style: TextStyle(
                          color: !split || difference == 0
                              ? secondary
                              : difference > 0
                              ? red
                              : green,
                        ),
                      ),
                    ],
                  ),
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: secondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _editPriceInput(
    TextEditingController controller,
    String label, {
    bool stepper = false,
    TradeEditBand? band,
  }) {
    final app = AppScope.of(context);
    final digits =
        band?.digits ?? int.tryParse(textValue(widget.info['digits']));
    final precision = digits != null && digits >= 0 && digits <= 12
        ? digits
        : null;
    final point =
        _positivePrice(widget.info['point']) ??
        (app.platform == 'GTS2' && precision != null
            ? double.parse('1e-$precision')
            : null);
    final muted = configuredColor(context, 'var(--color-text-3)');
    final largeText = _pending && widget.modern;
    final color = configuredColor(
      context,
      stepper && !largeText ? 'var(--color-text-2)' : 'var(--color-text)',
    );
    Widget stepButton(bool plus) {
      final current = _positivePrice(controller.text);
      final delta = point == null || precision == null || current == null
          ? null
          : current + (plus ? point : -point);
      final next =
          precision != null &&
              delta != null &&
              delta.isFinite &&
              delta > 0 &&
              delta < 1e21
          ? delta.toStringAsFixed(precision)
          : null;
      VoidCallback? change;
      final nextPrice = _positivePrice(next);
      if (next != null &&
          nextPrice != null &&
          next != controller.text &&
          (band == null ||
              (plus ? nextPrice <= band.max : nextPrice >= band.min))) {
        change = () => setState(() {
          controller.value = TextEditingValue(
            text: next,
            selection: TextSelection.collapsed(offset: next.length),
          );
        });
      }
      final enabled = change != null;
      return IconButton(
        key: ValueKey('trade-edit-$label-${plus ? 'plus' : 'minus'}'),
        tooltip: plus ? app.t('increase') : app.t('decrease'),
        iconSize: 12,
        padding: const EdgeInsets.all(6),
        constraints: const BoxConstraints.tightFor(width: 32, height: 32),
        onPressed: change,
        icon: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: muted.withValues(alpha: enabled ? 1 : .45),
            ),
          ),
          alignment: Alignment.center,
          child: Icon(
            plus ? Icons.add : Icons.remove,
            color: muted.withValues(alpha: enabled ? 1 : .45),
          ),
        ),
      );
    }

    return Container(
      key: ValueKey('trade-edit-input-$label'),
      height: 45,
      padding: EdgeInsets.symmetric(horizontal: stepper ? 6 : 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: configuredColor(
          context,
          widget.modern ? 'var(--color-bg-2)' : 'var(--color-bg-card)',
        ),
      ),
      child: Row(
        children: [
          if (stepper) stepButton(false),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: stepper || widget.buildPreview != null
                  ? (_) => setState(() {})
                  : null,
              textAlign: stepper || widget.modern
                  ? TextAlign.center
                  : TextAlign.start,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: TextStyle(
                color: color,
                fontSize: largeText
                    ? 16
                    : stepper
                    ? 12
                    : 14,
                fontWeight: !stepper && !widget.modern ? FontWeight.w500 : null,
              ),
              decoration: InputDecoration(
                hintText: stepper ? app.t('no_setting') : null,
                hintStyle: TextStyle(
                  color: configuredColor(context, 'var(--color-text-2)'),
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isCollapsed: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (stepper) stepButton(true),
        ],
      ),
    );
  }

  Widget _editToggle(
    String key,
    TextEditingController controller,
    bool on,
    ValueChanged<bool> changed,
    TradeEditBand? band,
    String? pnl,
  ) {
    final app = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: 8,
          children: [
            SizedBox(
              width: 34,
              height: 26,
              child: FittedBox(
                child: Switch(
                  key: ValueKey('trade-edit-switch-$key'),
                  value: on,
                  activeTrackColor: widget.modern && _pending
                      ? Theme.of(context).colorScheme.primary
                      : const Color(0xff59c36e),
                  onChanged: (value) => setState(() {
                    changed(value);
                    if (!value) {
                      controller.clear();
                    } else if (_positivePrice(controller.text) == null) {
                      controller.text = band?.suggested ?? '';
                    }
                  }),
                ),
              ),
            ),
            Expanded(
              child: Text(app.t(key), style: const TextStyle(fontSize: 14)),
            ),
          ],
        ),
        if (on) ...[
          const SizedBox(height: 12),
          _editPriceInput(controller, key, stepper: true, band: band),
          if (widget.buildPreview != null) _reference(key, band, pnl),
        ],
      ],
    );
  }

  Widget _reference(String key, TradeEditBand? band, String? pnl) {
    final app = AppScope.of(context);
    final muted = configuredColor(context, 'var(--color-text-2)');
    final value = double.tryParse(pnl ?? '') ?? 0;
    final tone = value == 0
        ? muted
        : configuredColor(
            context,
            value > 0
                ? (widget.modern ? 'var(--color-danger)' : 'var(--color-up)')
                : (widget.modern
                      ? 'var(--color-success)'
                      : 'var(--color-down)'),
          );
    final rangeSize = widget.modern && _pending ? 12.0 : 14.0;
    final amount = pnl == null || _pending
        ? pnl ?? '--'
        : pnl.replaceAllMapped(RegExp(r'\B(?=(?:\d{3})+\.)'), (_) => ',');
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: _pending
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * (_pending ? 1 : .6),
                ),
                child: Text.rich(
                  TextSpan(
                    text: '${app.t('reference_exchange_range')} ',
                    children: [
                      TextSpan(
                        text: band?.text ?? '--',
                        style: TextStyle(
                          color: configuredColor(context, 'var(--color-text)'),
                        ),
                      ),
                    ],
                  ),
                  key: ValueKey('trade-edit-reference-$key'),
                  style: TextStyle(
                    fontSize: rangeSize,
                    height: 19.5 / rangeSize,
                    color: muted,
                  ),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * .65),
              child: Text(
                '${app.t('position_manager.pm_estimated_pnl')} $amount',
                key: ValueKey('trade-edit-pnl-$key'),
                textAlign: TextAlign.end,
                style: TextStyle(fontSize: 12, height: 19.5 / 12, color: tone),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _orderEditor() {
    final app = AppScope.of(context), modern = widget.modern;
    final preview = _preview;
    final title = app.t(
      _pending
          ? 'position_manager.pm_modify_pending'
          : 'position_manager.pm_set_tpsl_title',
    );
    final muted = configuredColor(context, 'var(--color-text-2)');
    final border = configuredColor(context, 'var(--color-border)');
    final heading = Text(
      title,
      key: const ValueKey('trade-edit-title'),
      textAlign: modern ? TextAlign.start : TextAlign.center,
      style: TextStyle(
        fontSize: modern || !_pending ? 20 : 16,
        fontWeight: FontWeight.w500,
      ),
    );
    const buttonText = TextStyle(
      fontFamily: 'packages/s86_app/SourceHanSansCN',
      fontSize: 14,
      fontWeight: FontWeight.w400,
    );
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final targetHeight = _pending ? 523.0 : 534.0;
            final minHeight =
                modern &&
                    bounds.hasBoundedHeight &&
                    bounds.maxHeight > targetHeight
                ? targetHeight
                : 0.0;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: minHeight),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    modern ? 30 : 16,
                    16,
                    modern ? 25 : 24,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              if (!modern) const SizedBox(width: 32),
                              Expanded(child: heading),
                              IconButton(
                                onPressed: _savingForm
                                    ? null
                                    : () => Navigator.pop(context),
                                tooltip: app.t('close'),
                                constraints: const BoxConstraints.tightFor(
                                  width: 32,
                                  height: 32,
                                ),
                                padding: EdgeInsets.zero,
                                icon: Icon(
                                  Icons.close,
                                  size: modern ? 22 : 20,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: modern || !_pending ? 24 : 20),
                          _editSummary(),
                          SizedBox(height: modern ? 18 : 20),
                          if (_pending) ...[
                            Text(
                              app.t('entrust_price'),
                              style: const TextStyle(fontSize: 14),
                            ),
                            const SizedBox(height: 12),
                            _editPriceInput(
                              _price,
                              'entrust_price',
                              band: preview?.pending,
                            ),
                            const SizedBox(height: 18),
                          ],
                          _editToggle(
                            'take_profit',
                            _tp,
                            _useTp,
                            (v) => _useTp = v,
                            preview?.takeProfit,
                            preview?.takeProfitPnl,
                          ),
                          const SizedBox(height: 18),
                          _editToggle(
                            'stop_loss',
                            _sl,
                            _useSl,
                            (v) => _useSl = v,
                            preview?.stopLoss,
                            preview?.stopLossPnl,
                          ),
                          if (_pending) ...[
                            const SizedBox(height: 18),
                            _expiryField(),
                          ],
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(
                                _error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 16),
                          if (_pending && modern) ...[
                            Divider(height: .5, thickness: .5, color: border),
                            const SizedBox(height: 16),
                          ],
                          Row(
                            spacing: 20,
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  key: const ValueKey('trade-edit-cancel'),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 48),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    textStyle: buttonText,
                                    shape: buttonShape,
                                    foregroundColor: modern
                                        ? muted
                                        : configuredColor(
                                            context,
                                            'var(--color-text)',
                                          ),
                                    backgroundColor: configuredColor(
                                      context,
                                      modern
                                          ? 'var(--color-bg-2)'
                                          : 'var(--color-bg-card)',
                                    ),
                                    side: modern
                                        ? BorderSide.none
                                        : BorderSide(color: border),
                                  ),
                                  onPressed: _savingForm
                                      ? null
                                      : () => Navigator.pop(context),
                                  child: Text(app.t('cancel')),
                                ),
                              ),
                              Expanded(
                                child: FilledButton(
                                  key: const ValueKey('trade-edit-confirm'),
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(0, 48),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    textStyle: buttonText,
                                    shape: buttonShape,
                                  ),
                                  onPressed: _savingForm ? null : _confirm,
                                  child: _submitLabel(
                                    _pending
                                        ? 'position_manager.pm_confirm_modify'
                                        : 'position_manager.pm_confirm_set',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _expiryField() => PendingTradeExpiryField(
    key: const ValueKey('trade-edit-expiry'),
    value: pendingTradeDateLabel(_expiryCalendarDate),
    labelColor: widget.modern
        ? null
        : configuredColor(context, 'var(--color-text-2)'),
    valueWeight: widget.modern ? FontWeight.w400 : FontWeight.w500,
    onOpen: _savingForm ? null : _pickExpiry,
  );

  Future<void> _confirm() async {
    if (_savingForm || _changingSimple) return;
    String? error;
    bool positive(String value) => (double.tryParse(value) ?? 0) > 0;
    if (_close && !positive(_lots.text)) error = '请输入平仓手数';
    if (_pending && !positive(_price.text)) error = '请输入委托价';
    if (!_close && _useTp && !positive(_tp.text)) error = '请输入止盈价';
    if (!_close && _useSl && !positive(_sl.text)) error = '请输入止损价';
    if (_close &&
        _deviation.text.isNotEmpty &&
        parseTradeDeviationPoints(_deviation.text) == null) {
      error = '最大偏移须为1至1000000的正整数';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final values = <String, dynamic>{
      'lots': _lots.text.trim(),
      'price': _price.text.trim(),
      'use_tp': _useTp,
      'use_sl': _useSl,
      'take_profit': _tp.text.trim(),
      'stop_loss': _sl.text.trim(),
      if (_pending)
        'expire_time':
            pendingTradeDateEndMs(_expiryCalendarDate, _timezone) ~/ 1000,
      if (_close && _deviation.text.isNotEmpty)
        'max_deviation_points': parseTradeDeviationPoints(_deviation.text),
    };
    final submit = widget.onSubmit;
    if (submit == null) {
      setState(() => _savingForm = true);
      Navigator.pop(context, values);
      return;
    }

    final route = ModalRoute.of(context);
    final fallback = AppScope.of(context).t('request_error');
    FocusScope.of(context).unfocus();
    setState(() {
      _savingForm = true;
      _error = null;
    });
    try {
      error = await submit(values);
    } catch (_) {
      error = fallback;
    }
    if (!mounted) return;
    final navigator = route?.navigator;
    if (error == null && route != null && route.isActive && navigator != null) {
      if (route.isCurrent) {
        navigator.pop(values);
      } else {
        navigator.removeRoute(route, values);
      }
      return;
    }
    setState(() {
      _savingForm = false;
      _error = error;
    });
  }

  Widget _submitLabel(String key) {
    final app = AppScope.of(context);
    if (!_savingForm || widget.onSubmit == null) return Text(app.t(key));
    return SizedBox.square(
      dimension: 18,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        semanticsLabel: app.t('loading'),
      ),
    );
  }

  Future<void> _setSimpleClose(bool value) async {
    if (_changingSimple || _savingForm) return;
    setState(() => _changingSimple = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      try {
        if (!await prefs.setBool('s86.simpleClose', value)) {
          throw StateError('平仓偏好保存失败');
        }
      } catch (_) {
        // 旧版偏好组件先更新缓存再返回平台结果，失败后恢复持久值供后续快捷平仓读取。
        await prefs.reload();
        rethrow;
      }
      if (mounted) {
        setState(() {
          _simpleClose = value;
          if (value) {
            _lots.text = textValue(
              widget.order['lots'],
            ).replaceFirst(RegExp(r'^-'), '');
          }
        });
      }
    } catch (_) {
      if (mounted) showMessage(context, '偏好未保存，请重试');
    } finally {
      if (mounted) setState(() => _changingSimple = false);
    }
  }

  Future<void> _showSimpleCloseInfo() async {
    if (_changingSimple || _savingForm) return;
    final app = AppScope.of(context);
    final enabled = _simpleClose;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * .85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  app.t('one_click_closing_position'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  app.t('position_manager.pm_one_click_close_desc'),
                  style: const TextStyle(fontSize: 14, height: 1.8),
                ),
                Text(
                  app.t('position_manager.pm_one_click_close_notice'),
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.8,
                    color: Theme.of(sheet).colorScheme.primary,
                  ),
                ),
                Text(
                  app.t('one_click_close_max_deviation_note'),
                  style: const TextStyle(fontSize: 14, height: 1.8),
                ),
                const SizedBox(height: 16),
                Text(
                  app.t('position_manager.pm_one_click_close_how_to_title'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${app.t('position_manager.pm_one_click_close_how_to_prefix')}${app.t('position_manager.pm_one_click_close_how_to_path')}${app.t('position_manager.pm_one_click_close_how_to_suffix')}',
                  style: const TextStyle(fontSize: 14, height: 1.8),
                ),
                const SizedBox(height: 24),
                Row(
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
                          ).colorScheme.onSurface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () => Navigator.pop(sheet, false),
                        child: Text(app.t('cancel')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        key: const ValueKey('one-click-enable-confirm'),
                        onPressed: () => Navigator.pop(sheet, true),
                        child: Text(
                          app.t(
                            enabled
                                ? 'got_it'
                                : 'position_manager.pm_confirm_enable',
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed == true && mounted && !enabled) await _setSimpleClose(true);
  }

  @override
  Widget build(BuildContext context) {
    final editor = _buildEditor();
    return widget.onSubmit == null
        ? editor
        : PopScope(
            canPop: !_savingForm,
            child: ExcludeFocus(
              excluding: _savingForm,
              child: IgnorePointer(ignoring: _savingForm, child: editor),
            ),
          );
  }

  Widget _buildEditor() {
    if (!_close) {
      final changes = widget.quoteChanges;
      return changes == null
          ? _orderEditor()
          : ListenableBuilder(
              listenable: changes,
              builder: (_, _) => _orderEditor(),
            );
    }
    final app = AppScope.of(context), order = widget.order;
    const title = '平仓';
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          8,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                '${order['symbol']}  ·  ${app.t(textValue(order['direction']) == '0' ? 'long_position' : 'short_position')}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '#${order['position_id'] ?? order['order_id']} · ${order['lots']} ${app.t('lots')}',
              ),
              const SizedBox(height: 24),
              if (_close) ...[
                _field(
                  _lots,
                  '平仓手数',
                  hint:
                      '可平 ${textValue(order['lots']).replaceFirst('-', '')}，步长 ${widget.info['step_lot']}',
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final entry in [
                      ('全部', 1.0),
                      ('一半', .5),
                      ('四分之一', .25),
                    ])
                      ActionChip(
                        label: Text(entry.$1),
                        onPressed: () {
                          final value = double.tryParse(
                            textValue(order['lots']),
                          );
                          if (value != null) {
                            setState(
                              () => _lots.text = (value.abs() * entry.$2)
                                  .toString(),
                            );
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                _field(_deviation, '最大偏移（点）', hint: '留空使用平台默认值'),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(child: Text(app.t('one_click_closing_position'))),
                    IconButton(
                      key: const ValueKey('close-one-click-info'),
                      tooltip: app.t('one_click_closing_position'),
                      onPressed: _changingSimple || _savingForm
                          ? null
                          : _showSimpleCloseInfo,
                      icon: const Icon(Icons.info_outline, size: 18),
                    ),
                    Switch(
                      key: const ValueKey('close-one-click-switch'),
                      value: _simpleClose,
                      onChanged: _changingSimple || _savingForm
                          ? null
                          : (enabled) {
                              if (enabled) {
                                _showSimpleCloseInfo();
                              } else {
                                _setSimpleClose(false);
                              }
                            },
                    ),
                  ],
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              Row(
                children: [
                  if (_close) ...[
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
                          ).colorScheme.onSurface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: _savingForm
                            ? null
                            : () => Navigator.pop(context),
                        child: Text(app.t('cancel')),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      key: const ValueKey('trade-edit-confirm'),
                      onPressed: _savingForm || _changingSimple
                          ? null
                          : _confirm,
                      child: _submitLabel(
                        _close ? 'confirm_close_position' : 'confirm',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
