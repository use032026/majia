import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';

typedef _Translate = String Function(String, {Map<String, Object>? args});

String _contextIdentity(AppState state) =>
    '${identityHashCode(state)}:${identityHashCode(state.api)}:${state.runtime.apiBaseUrl}:${state.runtime.packageName}:${state.api.userId}:${state.api.sessionGeneration}:${state.platform}:${state.account['id']}:${state.account['type']}';

/// A read-only view over the already fetched contract. Trading gates keep their raw data.
Future<void> showMarketContractSheet(
  BuildContext context, {
  required String symbol,
  required Map<String, dynamic> detail,
  required bool modern,
}) async {
  final app = AppScope.of(context);
  if (!app.loggedIn) {
    await openLink(context, '/mine/login');
    return;
  }
  final identity = _contextIdentity(app), platform = app.platform;
  final timezone = await SharedPreferences.getInstance()
      .then((p) => p.getInt('s86.timezone') ?? 8)
      .catchError((_) => 8);
  if (!context.mounted ||
      identity != _contextIdentity(AppScope.of(context)) ||
      !(ModalRoute.of(context)?.isCurrent ?? true)) {
    return;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute<void>(
      builder: (_) => _ContractPage(
        symbol: symbol,
        detail: Map<String, dynamic>.from(detail),
        modern: modern,
        gts2: platform == 'GTS2',
        timezone: timezone,
        identity: identity,
      ),
    ),
  );
}

num? _number(dynamic raw) {
  if (raw == null || textValue(raw).trim().isEmpty || raw is bool) return null;
  final value = num.tryParse(textValue(raw).trim());
  return value != null && value.isFinite ? value : null;
}

String _plain(dynamic raw) =>
    textValue(raw).trim().isEmpty ? '--' : textValue(raw).trim();
String _numberText(dynamic raw, bool gts2) {
  if (raw == null || textValue(raw).trim().isEmpty) return '--';
  final text = textValue(raw).trim();
  if (_number(raw) == null) return gts2 ? '--' : text;
  if (!text.contains('.')) return text;
  final trimmed = text
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  return trimmed;
}

String _simpleNumber(num value) => value == value.truncateToDouble()
    ? value.toInt().toString()
    : value.toString();
String _minute(int value) => value == 1440
    ? '24:00'
    : '${(value ~/ 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';

class ContractTradingDay {
  const ContractTradingDay(this.week, this.periods);
  final String week;
  final List<String> periods;
}

class _Period {
  _Period(this.start, this.end, this.nonTradable);
  final int start;
  int end;
  final bool nonTradable;
}

/// Display-only weekly conversion. The source map and all non-tradable facts remain intact.
List<ContractTradingDay> contractTradingDays(
  Map<String, dynamic> detail, {
  required bool gts2,
  required int timezone,
}) {
  const day = 86400, week = day * 7;
  final source = asMaps(
    detail[gts2 ? 'tradeTimes' : 'sessions_trades_since_sunday'],
  );
  if (!gts2 && source.isEmpty) {
    return asMaps(detail['sessions_trades'])
        .map(
          (item) => ContractTradingDay(
            textValue(item['week']),
            textValue(item['time_period'])
                .split(RegExp(r'[,\s]+'))
                .where((p) => p.trim().isNotEmpty)
                .map((p) => p.trim().replaceAll(RegExp(r'\s*-\s*'), ' - '))
                .toList(),
          ),
        )
        .toList();
  }
  final days = <int, List<_Period>>{};
  void add(int index, int start, int end, bool nonTradable) => days
      .putIfAbsent(index % 7, () => [])
      .add(_Period(start, end, nonTradable));
  for (final item in source) {
    num? start, end;
    if (item.containsKey('time_start') || item.containsKey('time_end')) {
      start = _number(item['time_start']);
      end = _number(item['time_end']);
      if (start == null ||
          end == null ||
          start < 0 ||
          start >= week ||
          end < 0 ||
          end > week) {
        continue;
      }
    } else if (gts2) {
      final weekday = _number(item['dayOfWeek']),
          from = _number(item['startTime']),
          to = _number(item['endTime']);
      if (weekday == null ||
          weekday != weekday.toInt() ||
          weekday < 0 ||
          weekday > 6 ||
          from == null ||
          to == null ||
          from < 0 ||
          from > day ||
          to < 0 ||
          to > day) {
        continue;
      }
      start = (weekday * day + from) % week;
      final duration = from == to
          ? 0
          : to > from
          ? to - from
          : day - from + to;
      end = start + duration;
      if (end > week) end -= week;
    } else {
      continue;
    }
    if (!gts2) {
      if (start % 100 == 99) start += 1;
      if (end % 100 == 99) end += 1;
    }
    final nonTradable = gts2 && item['nonTradable'] == true;
    if (start == 0 && end == week) {
      for (var index = 0; index < 7; index++) {
        add(index, 0, 1440, nonTradable);
      }
      continue;
    }
    final duration = end >= start ? end - start : week - start + end;
    final absoluteStart = start + timezone * 3600;
    if (duration == 0) {
      final normalized = absoluteStart % week;
      final minutes = ((normalized % day) / 60).floor();
      add((normalized / day).floor(), minutes, minutes, nonTradable);
      continue;
    }
    final absoluteEnd = absoluteStart + duration;
    var cursor = absoluteStart;
    while (cursor < absoluteEnd) {
      final absoluteDay = (cursor / day).floor(),
          boundary = ((cursor / day).floor() + 1) * day;
      final segmentEnd = math.min(absoluteEnd, boundary);
      final from = ((cursor % day) / 60).floor(),
          to = segmentEnd == boundary
              ? 1440
              : ((segmentEnd % day) / 60).floor();
      add(absoluteDay, from, to, nonTradable);
      cursor = segmentEnd;
    }
  }
  final result = <ContractTradingDay>[];
  for (final weekday in days.keys.toList()..sort()) {
    final periods = days[weekday]!
      ..sort(
        (a, b) => a.start.compareTo(b.start) != 0
            ? a.start.compareTo(b.start)
            : a.end.compareTo(b.end),
      );
    final merged = <_Period>[];
    for (final period in periods) {
      if (merged.isNotEmpty &&
          merged.last.nonTradable == period.nonTradable &&
          period.start <= merged.last.end) {
        merged.last.end = math.max(merged.last.end, period.end);
      } else {
        merged.add(_Period(period.start, period.end, period.nonTradable));
      }
    }
    final tradable = merged.where((p) => !p.nonTradable).toList();
    if (tradable.isNotEmpty) {
      result.add(
        ContractTradingDay(
          '$weekday',
          tradable
              .map((p) => '${_minute(p.start)} - ${_minute(p.end)}')
              .toList(growable: false),
        ),
      );
    }
  }
  return result;
}

num? _percent(dynamic raw) {
  final value = _number(raw);
  return value != null && value >= 0 && value <= 100 ? value : null;
}

num? _uniquePercent(Iterable<dynamic> raw) {
  final values = raw.map(_percent).whereType<num>().toList();
  return values.isNotEmpty && values.every((value) => value == values.first)
      ? values.first
      : null;
}

/// Mirrors effectiveSet and tier selection, without calculating a margin requirement.
num? contractHedgedPercent(Map<String, dynamic> detail) {
  final margin = asMap(detail['margin']), group = asMap(detail['group']);
  if (margin.isEmpty) return null;
  final set = switch (_number(margin['effectiveSet'])) {
    1 => 'normal',
    2 => 'special',
    3 => 'holiday',
    _ => null,
  };
  if (_number(margin['mode']) == 0 && _number(group['marginMode']) == 1) {
    final tiers = asMaps(detail['symbolMargins']);
    if (tiers.isEmpty) return null;
    return _uniquePercent([
      for (final tier in tiers)
        for (final key
            in set == null ? ['normal', 'special', 'holiday'] : [set])
          asMap(tier[key])['hedged'],
    ]);
  }
  final selected = set == null ? null : asMap(margin[set])['hedged'];
  return selected != null
      ? _percent(selected)
      : _uniquePercent([
          for (final key in ['normal', 'special', 'holiday'])
            asMap(margin[key])['hedged'],
        ]);
}

String contractSettlementTime(
  dynamic raw, {
  required bool gts2,
  required int timezone,
}) {
  final value = _number(raw);
  if (value == null ||
      gts2 &&
          (raw is! num ||
              value != value.toInt() ||
              value < 0 ||
              value >= 86400)) {
    return '--';
  }
  final adjusted =
      ((value % 100 == 99 ? value + 1 : value) + timezone * 3600) % 86400;
  return _minute((adjusted / 60).floor());
}

// Both endpoints use JavaScript-safe integer milliseconds for the client date.
String? contractExpiryTime(Object? raw, {required int timezone}) {
  if (raw is! num ||
      !raw.isFinite ||
      raw <= 0 ||
      raw > 9_007_199_254_740_991 ||
      raw != raw.truncate()) {
    return null;
  }
  final seconds = raw ~/ 1000;
  final milliseconds = (seconds + timezone * 3600) * 1000;
  if (seconds == 0 || milliseconds.abs() > 8_640_000_000_000_000) return '--';
  return DateFormat(
    'yyyy-MM-dd HH:mm:ss',
  ).format(DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true));
}

class _ContractPage extends StatefulWidget {
  const _ContractPage({
    required this.symbol,
    required this.detail,
    required this.modern,
    required this.gts2,
    required this.timezone,
    required this.identity,
  });
  final String symbol, identity;
  final Map<String, dynamic> detail;
  final bool modern, gts2;
  final int timezone;
  @override
  State<_ContractPage> createState() => _ContractPageState();
}

class _ContractPageState extends State<_ContractPage> {
  final _collapsed = <String>{};
  bool get modern => widget.modern;
  bool get gts2 => widget.gts2;
  bool get dark => Theme.of(context).brightness == Brightness.dark;
  Color get page => modern
      ? configuredColor(context, 'var(--color-bg-2)')
      : dark
      ? const Color(0xff18191a)
      : const Color(0xfff4f6fa);
  Color get card => modern
      ? configuredColor(context, 'var(--color-bg-card-2)')
      : dark
      ? const Color(0xff212229)
      : Colors.white;
  Color get row => modern
      ? card
      : dark
      ? const Color(0xff18191a)
      : Colors.white;
  Color get chip => modern
      ? page
      : dark
      ? const Color(0xff212329)
      : const Color(0xfff7f7f7);
  Color get border => modern
      ? Colors.transparent
      : dark
      ? const Color(0xff2f3340)
      : const Color(0xffececec);
  Color get label => modern
      ? configuredColor(context, 'var(--color-text-2)')
      : dark
      ? const Color(0xffabafb7)
      : const Color(0xff60656d);
  Color get muted => !modern && dark
      ? const Color(0xff6e727d)
      : configuredColor(context, 'var(--color-text-3)');
  Color get value => !modern && dark
      ? const Color(0xffedf1f8)
      : configuredColor(context, 'var(--color-text)');
  _Translate get t => AppScope.of(context).t;
  Map<String, dynamic> get detail => widget.detail;
  bool get tiered =>
      _number(asMap(detail['margin'])['mode']) == 0 &&
      _number(asMap(detail['group'])['marginMode']) == 1 &&
      asMaps(detail['symbolMargins']).isNotEmpty;

  String _contractText(dynamic raw) => gts2
      ? _plain(raw)
      : raw == null
      ? ''
      : textValue(raw);
  String _amount(dynamic raw) {
    final n = _number(raw);
    return n == null
        ? '--'
        : NumberFormat(
            '#,##0.00',
            AppScope.of(context).locale.replaceAll('-', '_'),
          ).format(n);
  }

  String _marginValue(dynamic raw) => _number(raw) == null ? '--' : _plain(raw);
  String _hedged() {
    final percentage = contractHedgedPercent(detail);
    return percentage == null
        ? '--'
        : t(
            'gts2_margin_hedged_description',
            args: {'percentage': _simpleNumber(percentage)},
          );
  }

  List<(String, String)> _general() {
    final volume = asMap(detail['volume']),
        trading = asMap(detail['trading']),
        swap = asMap(detail['swap']);
    final rows = <(String, String)>[
      ('product_name', _contractText(detail['symbol'])),
      (
        'contract_unit',
        _numberText(detail[gts2 ? 'contractSize' : 'contract_size'], gts2),
      ),
      (
        'base_currency',
        _contractText(detail[gts2 ? 'baseCurrency' : 'currency_base']),
      ),
      (
        'revenue_currency',
        _contractText(detail[gts2 ? 'profitCurrency' : 'currency_profit']),
      ),
      if (gts2)
        (
          'gts2_margin_currency',
          _plain(
            textValue(detail['marginCurrency']).isNotEmpty
                ? detail['marginCurrency']
                : asMap(detail['margin'])['currency'],
          ),
        ),
      ('quotation_decimal_places', _numberText(detail['digits'], gts2)),
    ];
    if (!gts2 && textValue(detail['display_spread']).trim().isNotEmpty) {
      final spread = _number(detail['display_spread']),
          digits = _number(detail['digits']);
      rows.add((
        'spread',
        spread == null
            ? textValue(detail['display_spread']).trim()
            : spread.toStringAsFixed(
                digits != null && digits >= 0 && digits <= 100
                    ? digits.toInt()
                    : 2,
              ),
      ));
    }
    rows.addAll([
      (
        'single_transaction_volume',
        '${_numberText(gts2 ? volume['min'] : detail['volume_min'], gts2)} - ${_numberText(gts2 ? volume['max'] : detail['volume_max'], gts2)}',
      ),
      (
        'minimum_hanging_distance',
        _numberText(gts2 ? trading['stopLevel'] : detail['stops_level'], gts2),
      ),
      (
        'hand_count_difference',
        _numberText(gts2 ? volume['step'] : detail['volume_step'], gts2),
      ),
      if (!gts2 && textValue(detail['display_margin_ratio']).trim().isNotEmpty)
        ('margin_ratio', textValue(detail['display_margin_ratio']).trim()),
      (
        'overnight_interest',
        '${_numberText(gts2 ? swap['long'] : detail['swap_long'], gts2)} / ${_numberText(gts2 ? swap['short'] : detail['swap_short'], gts2)}',
      ),
    ]);
    return rows;
  }

  Widget _card(Widget child, {bool time = false, bool last = false}) =>
      Container(
        margin: EdgeInsets.only(bottom: last ? 0 : (modern ? 8 : 22)),
        padding: modern
            ? const EdgeInsets.all(16)
            : time
            ? const EdgeInsets.fromLTRB(11, 20, 11, 26)
            : const EdgeInsets.symmetric(horizontal: 15, vertical: 20),
        decoration: BoxDecoration(
          color: card,
          border: modern ? null : Border.all(width: .5, color: border),
          borderRadius: BorderRadius.circular(modern ? 0 : 16),
        ),
        child: child,
      );
  Widget _infoRow(
    String title,
    String text, {
    bool last = false,
    bool first = false,
  }) => Container(
    constraints: BoxConstraints(minHeight: modern ? 24 : 31),
    margin: EdgeInsets.only(top: modern && !first ? 8 : 0),
    padding: EdgeInsets.only(
      top: modern || first ? 0 : 5,
      bottom: modern || last ? 0 : 5,
    ),
    decoration: last || modern
        ? null
        : BoxDecoration(
            border: Border(bottom: BorderSide(width: .5, color: border)),
          ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: modern ? 150 : MediaQuery.sizeOf(context).width * .44,
          ),
          child: Text(
            title,
            style: TextStyle(
              color: label,
              fontSize: 14,
              fontWeight: FontWeight.w500,
              height: (modern ? 19 : 20) / 14,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            text,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: value,
              fontSize: 14,
              fontWeight: FontWeight.w500,
              height: (modern ? 22 : 20) / 14,
            ),
          ),
        ),
      ],
    ),
  );
  Widget _rows(List<(String, String)> rows) => Column(
    children: [
      for (var i = 0; i < rows.length; i++)
        _infoRow(
          t(rows[i].$1),
          rows[i].$2,
          first: i == 0,
          last: i == rows.length - 1,
        ),
    ],
  );
  Widget _sectionTitle(String key) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Text(
      t(key),
      style: TextStyle(
        color: value,
        fontSize: modern ? 17 : 18,
        fontWeight: FontWeight.w500,
        height: modern ? 23 / 17 : 22 / 18,
      ),
    ),
  );
  Widget _tierTable(String groupKey, String metric) {
    final tiers = asMaps(detail['symbolMargins']);
    final currency = _plain(
      textValue(detail['marginCurrency']).isNotEmpty
          ? detail['marginCurrency']
          : asMap(detail['margin'])['currency'],
    );
    Widget line(String left, String right, {bool heading = false}) =>
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  left,
                  style: TextStyle(
                    fontSize: 13,
                    color: heading ? muted : value,
                    height: 1.39,
                    fontWeight: heading ? FontWeight.w400 : FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  right,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 13,
                    color: heading ? muted : value,
                    height: 1.39,
                    fontWeight: heading ? FontWeight.w400 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('gts2_margin_$metric'),
            style: TextStyle(
              color: label,
              fontSize: 13,
              height: 1.39,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: row,
              border: Border.all(width: .5, color: border),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                line(
                  t('gts2_margin_lot_range'),
                  t('gts2_margin_requirement', args: {'currency': currency}),
                  heading: true,
                ),
                for (final tier in tiers)
                  line(
                    _number(tier['rangeMin']) == null ||
                            _number(tier['rangeMax']) == null
                        ? '--'
                        : '${_numberText(tier['rangeMin'], true)}<${t('lots')}≤${_numberText(tier['rangeMax'], true)}',
                    _number(asMap(tier[groupKey])[metric]) == null
                        ? '--'
                        : t(
                            'gts2_margin_per_lot',
                            args: {
                              'amount': _amount(asMap(tier[groupKey])[metric]),
                            },
                          ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _margins() {
    final margin = asMap(detail['margin']),
        tiers = asMaps(detail['symbolMargins']);
    final currency = _plain(
      textValue(detail['marginCurrency']).isNotEmpty
          ? detail['marginCurrency']
          : margin['currency'],
    );
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle('gts2_margin_parameters'),
          for (final group in ['normal', 'holiday'])
            Padding(
              padding: EdgeInsets.only(top: group == 'normal' ? 0 : 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (tiered) ...[
                    Builder(
                      builder: (_) {
                        final initial = tiers
                            .map(
                              (tier) => _number(asMap(tier[group])['initial']),
                            )
                            .whereType<num>()
                            .toList();
                        final minimum = initial.isEmpty
                            ? '--'
                            : t(
                                'gts2_margin_tier_minimum',
                                args: {
                                  'amount': _amount(initial.reduce(math.min)),
                                  'currency': currency,
                                },
                              );
                        return Semantics(
                          button: true,
                          label: t(
                            group == 'normal'
                                ? 'gts2_margin_tier_initial'
                                : 'gts2_margin_tier_holiday',
                          ),
                          expanded: !_collapsed.contains(group),
                          child: InkWell(
                            key: ValueKey('contract-tier-$group'),
                            onTap: () => setState(
                              () => _collapsed.contains(group)
                                  ? _collapsed.remove(group)
                                  : _collapsed.add(group),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Row(
                                crossAxisAlignment:
                                    MediaQuery.sizeOf(context).width <= 340
                                    ? CrossAxisAlignment.start
                                    : CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Text(
                                      t(
                                        group == 'normal'
                                            ? 'gts2_margin_tier_initial'
                                            : 'gts2_margin_tier_holiday',
                                      ),
                                      style: TextStyle(
                                        color: value,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        height: 1.33,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            minimum,
                                            textAlign: TextAlign.right,
                                            style: TextStyle(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.primary,
                                              fontSize:
                                                  MediaQuery.sizeOf(
                                                        context,
                                                      ).width <=
                                                      340
                                                  ? 12
                                                  : 13,
                                              fontWeight: FontWeight.w500,
                                              height: 1.39,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          _collapsed.contains(group)
                                              ? Icons.keyboard_arrow_down
                                              : Icons.keyboard_arrow_up,
                                          size: 14,
                                          color: muted,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    if (!_collapsed.contains(group))
                      Column(
                        key: ValueKey('contract-tier-table-$group'),
                        children: [
                          _tierTable(group, 'initial'),
                          _tierTable(group, 'stopout'),
                        ],
                      ),
                  ] else ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        t('gts2_margin_$group'),
                        style: TextStyle(
                          color: value,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.33,
                        ),
                      ),
                    ),
                    _rows([
                      (
                        'gts2_margin_initial',
                        _marginValue(asMap(margin[group])['initial']),
                      ),
                      (
                        'gts2_margin_stopout',
                        _marginValue(asMap(margin[group])['stopout']),
                      ),
                    ]),
                  ],
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _infoRow(
              t('gts2_margin_hedged'),
              _hedged(),
              first: true,
              last: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _hours() {
    final days = contractTradingDays(
          detail,
          gts2: gts2,
          timezone: widget.timezone,
        ),
        narrow = MediaQuery.sizeOf(context).width <= 340;
    const weeks = [
      'sunday',
      'monday',
      'tuesday',
      'wednesday',
      'thursday',
      'friday',
      'saturday',
    ];
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, right: 4, bottom: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t('trading_hours'),
                    style: TextStyle(
                      color: value,
                      fontSize: modern ? 17 : 18,
                      fontWeight: FontWeight.w500,
                      height: modern ? 23 / 17 : 22 / 18,
                    ),
                  ),
                ),
                Text(
                  'GMT${widget.timezone >= 0 ? '+' : ''}${widget.timezone}',
                  style: TextStyle(
                    color: modern ? value : muted,
                    fontSize: modern ? 12 : 13,
                    fontWeight: FontWeight.w500,
                    height: modern ? 16 / 12 : 18 / 13,
                  ),
                ),
              ],
            ),
          ),
          for (final (index, day) in days.indexed)
            Container(
              key: ValueKey('contract-day-${day.week}'),
              constraints: BoxConstraints(minHeight: modern ? 46 : 56),
              margin: EdgeInsets.only(
                bottom: index == days.length - 1 ? 0 : (modern ? 6 : 12),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: narrow ? (modern ? 8 : 10) : 12,
                vertical: modern ? 6 : 8,
              ),
              decoration: BoxDecoration(
                color: modern ? Colors.transparent : row,
                border: modern ? null : Border.all(width: .5, color: border),
                borderRadius: BorderRadius.circular(modern ? 12 : 16),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: modern
                        ? 42
                        : narrow
                        ? 54
                        : 64,
                    child: Text(
                      int.tryParse(day.week) != null &&
                              int.parse(day.week) >= 0 &&
                              int.parse(day.week) < 7
                          ? t(weeks[int.parse(day.week)])
                          : day.week,
                      style: TextStyle(
                        color: modern
                            ? value
                            : dark
                            ? muted
                            : const Color(0xff9a9da2),
                        fontSize: modern ? 14 : 15,
                        fontWeight: modern ? FontWeight.w400 : FontWeight.w500,
                        height: modern ? 19 / 14 : 20 / 15,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: modern
                        ? narrow
                              ? 18
                              : 26
                        : 8,
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (_, box) {
                        final spacing = narrow ? 6.0 : (modern ? 12.0 : 10.0);
                        final column = (box.maxWidth - spacing) / 2;
                        final width = modern ? math.min(110.0, column) : column;
                        return Wrap(
                          spacing: spacing,
                          runSpacing: modern ? 4 : 8,
                          children: [
                            for (final period in day.periods)
                              Container(
                                width: width,
                                constraints: BoxConstraints(
                                  minHeight: modern ? 26 : 24,
                                ),
                                padding: EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: modern ? 4 : 2,
                                ),
                                decoration: BoxDecoration(
                                  color: chip,
                                  borderRadius: BorderRadius.circular(100),
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    period,
                                    maxLines: 1,
                                    style: TextStyle(
                                      color: modern
                                          ? value
                                          : const Color(0xff60656d),
                                      fontSize: modern || narrow ? 13 : 14,
                                      fontWeight: modern
                                          ? FontWeight.w400
                                          : FontWeight.w500,
                                      height: modern
                                          ? 18 / 13
                                          : 20 / (narrow ? 13 : 14),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      time: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final current = app.loggedIn && _contextIdentity(app) == widget.identity;
    final matches = textValue(detail['symbol']) == widget.symbol;
    final expiration = contractExpiryTime(
      detail[gts2 ? 'contractExpiryTime' : 'contract_expiry_time'],
      timezone: widget.timezone,
    );
    return Scaffold(
      backgroundColor: page,
      appBar: AppBar(
        backgroundColor: modern ? card : page,
        foregroundColor: value,
        toolbarHeight: modern ? 50 : 44,
        centerTitle: true,
        leadingWidth: 54,
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => Navigator.maybePop(context),
          icon: S86Image(
            dark
                ? 'assets/images/navBar/back_white.png'
                : 'assets/images/navBar/back_black.png',
            width: 24,
            height: 24,
          ),
        ),
        title: Text(
          t('contract_attributes'),
          style: TextStyle(
            color: value,
            fontSize: 18,
            fontWeight: modern ? FontWeight.w600 : FontWeight.w500,
            height: modern ? 2 : 22 / 18,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: !current
            ? const EmptyView(message: '账户身份已变化，请返回重新查看')
            : !matches
            ? EmptyView(message: t('noData'))
            : ListView(
                padding: EdgeInsets.fromLTRB(
                  modern
                      ? 0
                      : MediaQuery.sizeOf(context).width <= 340
                      ? 12
                      : 15,
                  modern ? 12 : 24,
                  modern
                      ? 0
                      : MediaQuery.sizeOf(context).width <= 340
                      ? 12
                      : 15,
                  32,
                ),
                children: [
                  _card(_rows(_general())),
                  if (gts2) _margins(),
                  _hours(),
                  _card(
                    _rows([
                      (
                        'settlement_time',
                        contractSettlementTime(
                          detail[gts2 ? 'endOfDay' : 'overnight_time'],
                          gts2: gts2,
                          timezone: widget.timezone,
                        ),
                      ),
                      if (expiration != null)
                        (
                          gts2
                              ? 'gts2_contract_expiry_date'
                              : 'contract_expiration_date',
                          expiration,
                        ),
                    ]),
                    last: true,
                  ),
                ],
              ),
      ),
    );
  }
}
