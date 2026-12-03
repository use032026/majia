import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';
import 'market_pages.dart';

const marketTickHistoryPath = '/market/tick-history';

void openMarketTickHistory(
  BuildContext context,
  String symbol, {
  Map<String, dynamic> symbolInfo = const {},
}) {
  final navigator = Navigator.of(context);
  final arguments = {'symbol': symbol, 'symbolInfo': symbolInfo};
  if (AppScope.of(context).loggedIn) {
    navigator.pushNamed(marketTickHistoryPath, arguments: arguments);
  } else {
    navigator.pushNamed(
      '/mine/login',
      arguments: {
        'onAuthenticated': () {
          navigator.pushReplacementNamed(
            marketTickHistoryPath,
            arguments: arguments,
          );
        },
      },
    );
  }
}

typedef _AccountContext = ({
  AppState app,
  int generation,
  int line,
  String platform,
  String userId,
  String accountId,
  String accountType,
  bool loggedIn,
  bool transitioning,
});
typedef _DisplayRow = ({DateTime date, _Tick? tick, _Tick? previous});

const _windowLimit = 2000;
const _day = Duration.millisecondsPerDay;
const _minute = Duration.millisecondsPerMinute;
const _rowHeight = 34.0;
const _edgeThreshold = 240.0;

int _now() => DateTime.now().millisecondsSinceEpoch;

int? _integerField(dynamic value) {
  final number = num.tryParse(textValue(value));
  if (number == null || !number.isFinite || number.abs() > 8640000000000000) {
    return null;
  }
  return number.toInt();
}

// Preserve decimal precision for rounded display and adjacent-tick comparisons.
class _TickPrice {
  _TickPrice(this.units, this.scale);
  final BigInt units;
  final int scale;
  static final _pattern = RegExp(
    r'^([+-]?)([0-9]*)(?:\.([0-9]*))?(?:[eE]([+-]?[0-9]+))?$',
  );

  static _TickPrice? parse(String value) {
    final match = _pattern.firstMatch(value);
    if (match == null) return null;
    final fraction = match[3] ?? '';
    final coefficient = BigInt.tryParse('${match[1]}${match[2]}$fraction');
    final exponent = int.tryParse(match[4] ?? '0');
    if (coefficient == null || exponent == null || exponent.abs() > 100) {
      return null;
    }
    return _TickPrice(coefficient, fraction.length - exponent);
  }

  BigInt _aligned(int places) => units * BigInt.from(10).pow(places - scale);

  int compareTo(_TickPrice other) {
    final places = math.max(scale, other.scale);
    return _aligned(places).compareTo(other._aligned(places));
  }

  String fixed(int digits) {
    var magnitude = units.abs();
    if (scale <= digits) {
      magnitude *= BigInt.from(10).pow(digits - scale);
    } else {
      final divisor = BigInt.from(10).pow(scale - digits);
      magnitude = (magnitude + divisor ~/ BigInt.two) ~/ divisor;
    }
    final prefix = units.isNegative ? '-' : '';
    final value = magnitude.toString().padLeft(digits + 1, '0');
    if (digits == 0) return '$prefix$value';
    final point = value.length - digits;
    return '$prefix${value.substring(0, point)}.${value.substring(point)}';
  }
}

class _Tick {
  _Tick(this.cursor, this.time, this.bid, this.ask, this.spread)
    : bidValue = _TickPrice.parse(bid),
      askValue = _TickPrice.parse(ask);

  final String cursor, bid, ask;
  final int time;
  final int? spread;
  final _TickPrice? bidValue, askValue;

  static Iterable<_Tick> readRows(dynamic response) sync* {
    for (final value in asMaps(response)) {
      final cursor = textValue(value['cursor']);
      final time = _integerField(value['time']);
      if (cursor.isEmpty || time == null) continue;
      yield _Tick(
        cursor,
        time,
        textValue(value['bid']).trim(),
        textValue(value['ask']).trim(),
        _integerField(value['spread_points']),
      );
    }
  }

  // Keep server order at equal timestamps and retain previously loaded values.
  static List<_Tick> merge(
    List<_Tick> current,
    Iterable<_Tick> page, {
    bool earlier = false,
  }) {
    final previous = {for (final tick in current) tick.cursor: tick};
    final incoming = page.map((tick) => previous[tick.cursor] ?? tick);
    final rows = earlier
        ? [...incoming, ...current]
        : [...current, ...incoming];
    final entries = rows.indexed.toList()
      ..sort((a, b) {
        final comparison = a.$2.time.compareTo(b.$2.time);
        return comparison == 0 ? a.$1.compareTo(b.$1) : comparison;
      });
    final seen = <String>{};
    return [
      for (final entry in entries)
        if (seen.add(entry.$2.cursor)) entry.$2,
    ];
  }
}

class MarketTickHistoryPage extends StatefulWidget {
  const MarketTickHistoryPage({
    super.key,
    this.initialSymbol = '',
    this.symbolInfo = const {},
  });

  final String initialSymbol;
  final Map<String, dynamic> symbolInfo;

  @override
  State<MarketTickHistoryPage> createState() => _MarketTickHistoryPageState();
}

class _MarketTickHistoryPageState extends State<MarketTickHistoryPage>
    with WidgetsBindingObserver {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _date = DateFormat('yyyy-MM-dd');
  final _clock = DateFormat('HH:mm:ss');
  final _dateTime = DateFormat('yyyy-MM-dd HH:mm:ss');
  static const _weekdays = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];

  _AccountContext? _owner;
  int _revision = 0;
  int _anchorTime = _now();
  int _earliestTime = _now() - 7 * _day;
  int? _digits;
  Map<String, dynamic> _symbol = const {};
  String _anchorCursor = '';
  List<_Tick> _ticks = const [];
  List<_DisplayRow> _rows = const [];
  bool _loading = true, _waitingAccount = false, _failed = false;
  bool _followingNow = true, _refreshing = false, _wasBackgrounded = false;
  bool _hasEarlier = false, _hasLater = false;
  bool? _pagingEarlier;
  final _failedEdges = <bool>{};
  bool _edgeScheduled = false;

  AppState get _app => AppScope.of(context);
  String _t(String key, {Map<String, Object>? args}) =>
      _app.t('tickHistory.$key', args: args);
  String get _symbolCode => textValue(_symbol['symbol']);
  double get _rowExtent => math.max(
    _rowHeight,
    (MediaQuery.textScalerOf(context).scale(13) * 1.4 + 12).ceilToDouble(),
  );
  int _clampTime(int time, int now) =>
      time.clamp(math.min(_earliestTime, now), now);
  DateTime _local(int time) => DateTime.fromMillisecondsSinceEpoch(time);
  bool get _nearLatest =>
      !_scroll.hasClients || _scroll.position.extentAfter < _edgeThreshold;

  _AccountContext _contextOf(AppState app) => (
    app: app,
    generation: app.api.sessionGeneration,
    line: app.api.accessLineGeneration,
    platform: app.platform,
    userId: app.api.userId,
    accountId: textValue(app.account['id']),
    accountType: textValue(app.account['type']),
    loggedIn: app.loggedIn,
    transitioning: app.api.accountCalibrationPending,
  );

  bool _current(_AccountContext owner, int revision) =>
      mounted &&
      _owner == owner &&
      _revision == revision &&
      _contextOf(owner.app) == owner;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_scheduleEdgeCheck);
    if (!kIsWeb) WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final owner = _contextOf(_app);
    final previous = _owner;
    if (previous == owner) return;
    final keepSymbol =
        previous?.loggedIn == true &&
        previous?.platform == owner.platform &&
        previous?.userId == owner.userId;
    final useEntrySymbol =
        previous == null || (!previous.loggedIn && owner.loggedIn);
    _owner = owner;
    final revision = ++_revision;
    _waitingAccount = owner.loggedIn && owner.accountId.isEmpty;
    _loading = true;
    _failed = false;
    _refreshing = false;
    _digits = null;
    _anchorCursor = '';
    _hasEarlier = false;
    _hasLater = false;
    _pagingEarlier = null;
    _failedEdges.clear();
    _setRows(const []);
    if (!keepSymbol) _symbol = const {};
    final explicit = widget.initialSymbol.trim();
    if (useEntrySymbol && explicit.isNotEmpty) {
      final current = owner.app.currentMarketSelection;
      _symbol = {
        if (current['symbol'] == explicit) ...current,
        ...widget.symbolInfo,
        'symbol': explicit,
      };
    }
    if (!owner.loggedIn || owner.transitioning) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current(owner, revision)) _initialize(owner, revision);
    });
  }

  @override
  void dispose() {
    if (!kIsWeb) WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasBackgrounded = true;
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      if (_followingNow && _pagingEarlier == null && _nearLatest) {
        unawaited(_refresh());
      }
    }
  }

  Future<void> _refresh({bool interactive = false}) async {
    if (_loading || _refreshing || ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    await _query(refresh: true, reportFailure: interactive);
  }

  Future<void> _initialize(_AccountContext owner, int revision) async {
    var failed = false;
    // Resolve the fallback after the owner is ready, not when the route is built.
    var selected = _symbolCode.isEmpty
        ? owner.app.currentMarketSelection
        : _symbol;
    try {
      if (owner.accountId.isEmpty) {
        await owner.app.refreshUser(allowMissingAccount: true);
      } else if (textValue(selected['symbol']).isEmpty) {
        if (!mounted) return;
        final categories = marketCategoryTabs(context, const {});
        for (final category in categories) {
          if (!mounted || !_current(owner, revision)) return;
          final choices = await loadMarketItems(
            context,
            category: category['value']!,
            limit: 20,
            isCurrent: () => _current(owner, revision),
            visibleInCurrentAccount: true,
          );
          if (!_current(owner, revision)) return;
          final match = choices
              .where((item) => textValue(item['symbol']).isNotEmpty)
              .firstOrNull;
          if (match != null) {
            selected = match;
            break;
          }
        }
      }
    } catch (_) {
      failed = true;
    }
    if (!_current(owner, revision)) return;
    setState(() {
      _symbol = selected;
      _waitingAccount = false;
      _loading = false;
      _failed = failed;
    });
    if (owner.accountId.isNotEmpty && _symbolCode.isNotEmpty) await _query();
  }

  void _retry() {
    final owner = _owner;
    if (owner == null || owner.transitioning) return;
    if (owner.accountId.isNotEmpty && _symbolCode.isNotEmpty) {
      _query();
    } else {
      setState(() {
        _loading = true;
        _waitingAccount = owner.accountId.isEmpty;
        _failed = false;
      });
      _initialize(owner, ++_revision);
    }
  }

  Future<Map<String, dynamic>> _request(
    _AccountContext owner,
    String direction, {
    int? time,
    String? cursor,
  }) async => asMap(
    await owner.app.api.get(
      '/violet/api/transaction/quote/ticks',
      query: {
        'symbol': _symbolCode,
        'direction': direction,
        'limit': 50,
        'time': ?time,
        'cursor': ?cursor,
      },
    ),
  );

  void _applyMetadata(Map<String, dynamic> page) {
    final digits = num.tryParse(textValue(page['digits']));
    if (digits != null &&
        digits >= 0 &&
        digits <= 12 &&
        digits == digits.toInt()) {
      _digits = digits.toInt();
    }
    final earliest = _integerField(page['earliest_time']);
    if (earliest != null && earliest > 0) _earliestTime = earliest;
  }

  void _setRows(List<_Tick> ticks) {
    _ticks = ticks;
    final rows = <_DisplayRow>[];
    for (var index = 0; index < ticks.length; index++) {
      final tick = ticks[index],
          previous = index == 0 ? null : ticks[index - 1];
      final date = _local(tick.time);
      if (previous == null ||
          !DateUtils.isSameDay(date, _local(previous.time))) {
        rows.add((date: date, tick: null, previous: null));
      }
      rows.add((date: date, tick: tick, previous: previous));
    }
    _rows = rows;
  }

  Future<void> _queryNow() async {
    _followingNow = true;
    await _query(time: _now());
  }

  Future<void> _selectTime(int time) async {
    _followingNow = false;
    await _query(time: time);
  }

  Future<void> _query({
    int? time,
    bool refresh = false,
    bool reportFailure = false,
  }) async {
    final owner = _owner;
    if (owner == null ||
        !_current(owner, _revision) ||
        !owner.loggedIn ||
        owner.accountId.isEmpty ||
        owner.transitioning ||
        _symbolCode.isEmpty) {
      return;
    }
    final revision = ++_revision;
    final keepRows = refresh && _ticks.isNotEmpty;
    final browsingHistory = keepRows && _followingNow && !_nearLatest;
    final keepViewport = keepRows && (!_followingNow || browsingHistory);
    final previousOffset = _scroll.hasClients ? _scroll.offset : 0.0;
    final previousIndex = keepViewport && _scroll.hasClients
        ? _rows.indexWhere(
            (row) => row.tick != null,
            math.max(0, previousOffset ~/ _rowExtent - 1),
          )
        : -1;
    final previousTick = previousIndex < 0 ? null : _rows[previousIndex].tick;
    final now = _now();
    final anchor = _clampTime(
      time ??
          (browsingHistory
              ? previousTick?.time ?? _anchorTime
              : !kIsWeb && _followingNow
              ? now
              : _anchorTime),
      now,
    );
    setState(() {
      if (!keepRows) {
        _anchorTime = anchor;
        _digits = null;
      }
      _loading = !keepRows;
      _refreshing = keepRows;
      _failed = false;
      _pagingEarlier = null;
      if (!keepRows) _failedEdges.clear();
    });
    try {
      final page = await _request(owner, 'around', time: anchor);
      if (!_current(owner, revision)) return;
      if (keepRows && !keepViewport && !_nearLatest) {
        setState(() => _refreshing = false);
        _scheduleEdgeCheck();
        return;
      }
      final rows = _Tick.merge(const [], _Tick.readRows(page['list']));
      setState(() {
        _anchorTime = anchor;
        if (browsingHistory) _followingNow = false;
        _digits = null;
        _applyMetadata(page);
        _setRows(rows);
        _hasEarlier = page['has_earlier'] == true;
        _hasLater = page['has_later'] == true;
        _anchorCursor = rows.isEmpty
            ? ''
            : rows
                  .lastWhere(
                    (tick) => tick.time <= anchor,
                    orElse: () => rows.first,
                  )
                  .cursor;
        _loading = false;
        _refreshing = false;
        _failedEdges.clear();
      });
    } catch (_) {
      if (!_current(owner, revision)) return;
      setState(() {
        if (!keepRows) {
          _setRows(const []);
          _anchorCursor = '';
          _failed = true;
        }
        _loading = false;
        _refreshing = false;
      });
      if (mounted &&
          keepRows &&
          reportFailure &&
          ModalRoute.isCurrentOf(context) != false) {
        showMessage(context, _t('loadFailed'));
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current(owner, revision) || !_scroll.hasClients) return;
      final retainedIndex = previousTick == null
          ? -1
          : _rows.indexWhere((row) => row.tick?.cursor == previousTick.cursor);
      if (retainedIndex >= 0) {
        _jumpTo(previousOffset + (retainedIndex - previousIndex) * _rowExtent);
      } else {
        final index = _rows.indexWhere(
          (row) => row.tick?.cursor == _anchorCursor,
        );
        if (index >= 0) {
          _jumpTo(
            (index + 1.5) * _rowExtent - _scroll.position.viewportDimension / 2,
          );
        }
      }
      _checkEdges();
    });
  }

  void _jumpTo(double offset) {
    final position = _scroll.position;
    _scroll.jumpTo(
      offset.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  void _scheduleEdgeCheck() {
    if (_edgeScheduled || !mounted) return;
    _edgeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _edgeScheduled = false;
      _checkEdges();
    });
  }

  void _checkEdges() {
    if (!mounted ||
        !_scroll.hasClients ||
        _loading ||
        _refreshing ||
        _pagingEarlier != null ||
        _ticks.isEmpty) {
      return;
    }
    final position = _scroll.position;
    if (_hasEarlier &&
        !_failedEdges.contains(true) &&
        position.extentBefore < _edgeThreshold) {
      _page(earlier: true);
    } else if (_hasLater &&
        !_failedEdges.contains(false) &&
        position.extentAfter < _edgeThreshold) {
      _page(earlier: false);
    }
  }

  Future<void> _page({required bool earlier}) async {
    final owner = _owner;
    final revision = _revision;
    if (owner == null ||
        !_current(owner, revision) ||
        owner.transitioning ||
        _ticks.isEmpty ||
        _loading ||
        _refreshing ||
        _pagingEarlier != null ||
        !_scroll.hasClients) {
      return;
    }
    final cursor = (earlier ? _ticks.first : _ticks.last).cursor;
    setState(() {
      _pagingEarlier = earlier;
      _failedEdges.remove(earlier);
    });
    try {
      final page = await _request(
        owner,
        earlier ? 'before' : 'after',
        cursor: cursor,
      );
      if (!_current(owner, revision)) return;
      final merged = _Tick.merge(
        _ticks,
        _Tick.readRows(page['list']),
        earlier: earlier,
      );
      final advanced = merged.length > _ticks.length;
      final trimmed = merged.length > _windowLimit;
      final previous = _rows;
      final offset = _scroll.hasClients ? _scroll.offset : 0.0;
      final firstVisible = math.max(0, offset ~/ _rowExtent - 1);
      final oldIndex = previous.indexWhere(
        (row) => row.tick != null,
        firstVisible,
      );
      final retained = !trimmed
          ? merged
          : earlier
          ? merged.take(_windowLimit).toList()
          : merged.skip(merged.length - _windowLimit).toList();
      setState(() {
        _applyMetadata(page);
        _setRows(retained);
        if (earlier) {
          _hasEarlier = page['has_earlier'] == true && advanced;
          if (trimmed) _hasLater = true;
        } else {
          _hasLater = page['has_later'] == true && advanced;
          if (trimmed) _hasEarlier = true;
        }
        _pagingEarlier = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_current(owner, revision) || !_scroll.hasClients) return;
        if (oldIndex >= 0) {
          final key = previous[oldIndex].tick!.cursor;
          final newIndex = _rows.indexWhere((row) => row.tick?.cursor == key);
          if (newIndex >= 0) {
            _jumpTo(_scroll.offset + (newIndex - oldIndex) * _rowExtent);
          }
        }
        _checkEdges();
      });
    } catch (_) {
      if (!_current(owner, revision)) return;
      setState(() {
        _pagingEarlier = null;
        _failedEdges.add(earlier);
      });
      _scheduleEdgeCheck();
    }
  }

  void _login() {
    final navigator = Navigator.of(context);
    navigator.pushNamed(
      '/mine/login',
      arguments: {'onAuthenticated': () => navigator.pop()},
    );
  }

  Future<void> _pickSymbol() async {
    final owner = _owner;
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .9,
        child: MarketSearchPage(
          onSelectMarketItem: (item) => Navigator.pop(sheet, item),
        ),
      ),
    );
    if (selected == null ||
        !mounted ||
        _owner != owner ||
        owner == null ||
        _contextOf(owner.app) != owner ||
        textValue(selected['symbol']).isEmpty) {
      return;
    }
    owner.app.selectMarketSymbol(selected);
    setState(() => _symbol = selected);
    await _query();
  }

  Future<void> _pickTime() async {
    final owner = _owner;
    final now = _now();
    final anchor = _local(_clampTime(_anchorTime, now));
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheet) => _TickTimePicker(
        firstDate: _local(math.min(_earliestTime, now)),
        lastDate: _local(now),
        initial: anchor,
      ),
    );
    if (picked == null ||
        !mounted ||
        owner == null ||
        _owner != owner ||
        _contextOf(owner.app) != owner) {
      return;
    }
    final time = picked.millisecondsSinceEpoch,
        clamped = _clampTime(time, _now());
    if (time != clamped) showMessage(context, _t('timeAdjusted'));
    await _selectTime(clamped);
  }

  String get _symbolTitle {
    final name = textValue(_symbol['name'], _symbolCode);
    final chinese = _app.locale == 'zh-CN' || _app.locale == 'zh-TW';
    final candidates = [
      if (chinese) textValue(_symbol['alias']).trim(),
      if (_owner?.platform == 'GTS2')
        textValue(_symbol['display_name'] ?? _symbol['displayName']).trim(),
    ];
    return candidates.firstWhere(
      (value) =>
          value.isNotEmpty &&
          value != '--' &&
          value != _symbolCode &&
          value != name,
      orElse: () => name,
    );
  }

  String get _timezone {
    final offset = _local(_anchorTime).timeZoneOffset.inMinutes;
    final minutes = offset.abs() % 60;
    final suffix = minutes == 0 ? '' : ':${minutes.toString().padLeft(2, '0')}';
    return 'UTC${offset < 0 ? '-' : '+'}${offset.abs() ~/ 60}$suffix';
  }

  Widget _status(
    String message,
    String action,
    VoidCallback onPressed, {
    bool error = false,
  }) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            error ? Icons.wifi_off_rounded : Icons.insert_chart_outlined,
            size: 42,
            color: Theme.of(context).disabledColor,
          ),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: onPressed, child: Text(action)),
        ],
      ),
    ),
  );

  Color? _trendColor(int trend) => trend == 0
      ? null
      : configuredColor(
          context,
          trend > 0 ? 'var(--color-up)' : 'var(--color-down)',
        );

  double _clockColumnWidth(double tableWidth) {
    final clockWidth = TextPainter.computeWidth(
      text: TextSpan(
        text: '00:00:00',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
    );
    return math.min(
      tableWidth * .38,
      math.max(tableWidth * 100 / 410, clockWidth.ceilToDouble() + 18),
    );
  }

  Widget _cell(
    String value,
    int column,
    double clockColumnWidth, {
    int trend = 0,
    bool heading = false,
    bool anchor = false,
  }) {
    final spread = column == 3;
    final trendColor = spread
        ? switch (trend) {
            > 0 => configuredColor(context, 'var(--color-warning)'),
            < 0 => configuredColor(context, 'var(--color-text-3)'),
            _ => null,
          }
        : _trendColor(trend);
    final text = Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: heading ? 12 : 13,
        height: 1.35,
        fontWeight: anchor || (spread && trend > 0)
            ? FontWeight.w600
            : FontWeight.w400,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: heading
            ? configuredColor(context, 'var(--color-text-2)')
            : trendColor,
      ),
    );
    final cell = DecoratedBox(
      decoration: BoxDecoration(
        color: spread ? null : trendColor?.withValues(alpha: .10),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          start: column == 0 ? 12 : 6,
          end: spread ? 12 : 6,
        ),
        child: Align(
          alignment: column == 0
              ? AlignmentDirectional.centerStart
              : AlignmentDirectional.centerEnd,
          child: spread && trend != 0
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: text),
                    Icon(
                      trend > 0 ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                      size: 14,
                      color: trendColor,
                      semanticLabel: _t(
                        trend > 0 ? 'spreadWiden' : 'spreadNarrow',
                      ),
                    ),
                  ],
                )
              : text,
        ),
      ),
    );
    return column == 0
        ? SizedBox(width: clockColumnWidth, child: cell)
        : Expanded(flex: spread ? 80 : 115, child: cell);
  }

  Widget _shortcut(String key, VoidCallback? onPressed) {
    final isNow = key == 'now';
    final primary = Theme.of(context).colorScheme.primary;
    return TextButton(
      key: ValueKey('tick-history-$key'),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 28),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        backgroundColor: isNow
            ? primary.withValues(alpha: .12)
            : configuredColor(context, 'var(--color-bg-card)'),
        foregroundColor: isNow
            ? primary
            : Theme.of(context).colorScheme.onSurface,
        disabledForegroundColor: configuredColor(
          context,
          'var(--color-text-4)',
        ),
        side: BorderSide(
          color: isNow ? primary : Theme.of(context).dividerColor,
        ),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 12, height: 1.35),
      ),
      child: Text(_t(key)),
    );
  }

  Widget _header(double clockColumnWidth) {
    final accountLabel = textValue(
      _app.account['label'] ?? _app.account['name'],
    );
    final product = _symbolTitle;
    final local = _local(_anchorTime);
    final time = _dateTime.format(local);
    final enabled = _symbolCode.isNotEmpty;
    final scheme = Theme.of(context).colorScheme;
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    final inlineButtonStyle = TextButton.styleFrom(
      foregroundColor: scheme.onSurface,
      minimumSize: const Size(0, 36),
      padding: const EdgeInsets.symmetric(vertical: 4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      alignment: AlignmentDirectional.centerStart,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      key: const ValueKey('tick-history-symbol'),
                      style: inlineButtonStyle,
                      onPressed: _pickSymbol,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              product.isEmpty ? _t('selectSymbol') : product,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                height: 1.4,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (product != _symbolCode && enabled)
                            Flexible(
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 6,
                                ),
                                child: Text(
                                  _symbolCode,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: muted),
                                ),
                              ),
                            ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.keyboard_arrow_down,
                            color: muted,
                            size: 16,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (accountLabel.isNotEmpty)
                          Text(
                            accountLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.4,
                              color: secondary,
                            ),
                          ),
                        Text(
                          _owner!.accountId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.4,
                            fontWeight: FontWeight.w500,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              TextButton(
                key: const ValueKey('tick-history-time'),
                style: inlineButtonStyle,
                onPressed: enabled ? _pickTime : null,
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Text(
                      time,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      _timezone,
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    Icon(Icons.keyboard_arrow_down, color: muted, size: 16),
                  ],
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _shortcut(
                      'minusMinute',
                      enabled &&
                              _clampTime(_anchorTime - _minute, _now()) <
                                  _anchorTime
                          ? () => _selectTime(_anchorTime - _minute)
                          : null,
                    ),
                    _shortcut(
                      'plusMinute',
                      enabled ? () => _selectTime(_anchorTime + _minute) : null,
                    ),
                    _shortcut('now', enabled ? _queryNow : null),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _t(
                    'scopeHint',
                    args: {
                      'days': math.max(
                        1,
                        ((_now() - _earliestTime) / _day).round(),
                      ),
                    },
                  ),
                  style: TextStyle(fontSize: 12, height: 1.42, color: muted),
                ),
              ),
            ],
          ),
        ),
        Container(
          height: math.max(32, _rowExtent - 2),
          decoration: BoxDecoration(
            color: configuredColor(context, 'var(--color-bg-card)'),
            border: Border.symmetric(
              horizontal: BorderSide(color: Theme.of(context).dividerColor),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _cell(_t('colTime'), 0, clockColumnWidth, heading: true),
              _cell(_t('colBid'), 1, clockColumnWidth, heading: true),
              _cell(_t('colAsk'), 2, clockColumnWidth, heading: true),
              _cell(_t('colSpread'), 3, clockColumnWidth, heading: true),
            ],
          ),
        ),
      ],
    );
  }

  Widget _edge(bool earlier) {
    if (_pagingEarlier == earlier) {
      return const Center(
        child: SizedBox.square(
          dimension: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_failedEdges.contains(earlier)) {
      return Center(
        child: TextButton(
          key: ValueKey('tick-history-retry-${earlier ? 'before' : 'after'}'),
          onPressed: () => _page(earlier: earlier),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: const TextStyle(fontSize: 12),
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          child: Text(_t('loadFailedTapRetry')),
        ),
      );
    }
    if (earlier ? _hasEarlier : _hasLater) return const SizedBox.shrink();
    return Center(
      child: Text(
        _t(earlier ? 'reachedEarliest' : 'reachedLatest'),
        style: TextStyle(
          fontSize: 12,
          height: 1.35,
          color: configuredColor(context, 'var(--color-text-3)'),
        ),
      ),
    );
  }

  Widget _list(double clockColumnWidth) => ListView.builder(
    key: const ValueKey('tick-history-scroll'),
    controller: _scroll,
    physics: kIsWeb ? null : const AlwaysScrollableScrollPhysics(),
    shrinkWrap: true,
    itemExtent: _rowExtent,
    itemCount: _rows.length + 2,
    itemBuilder: (_, index) {
      if (index == 0 || index == _rows.length + 1) return _edge(index == 0);
      final row = _rows[index - 1];
      final tick = row.tick, prior = row.previous;
      final border = BorderSide(color: Theme.of(context).dividerColor);
      if (tick == null) {
        return Container(
          key: ValueKey('tick-history-date-${_date.format(row.date)}'),
          decoration: BoxDecoration(
            color: configuredColor(context, 'var(--color-bg-card)'),
            border: Border(bottom: border),
          ),
          alignment: AlignmentDirectional.centerStart,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            '${_date.format(row.date)} ${_app.t(_weekdays[row.date.weekday - 1])}',
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: configuredColor(context, 'var(--color-text-2)'),
            ),
          ),
        );
      }
      final digits = _digits;
      final bid = digits == null
          ? tick.bid
          : tick.bidValue?.fixed(digits) ?? tick.bid;
      final ask = digits == null
          ? tick.ask
          : tick.askValue?.fixed(digits) ?? tick.ask;
      final anchor = tick.cursor == _anchorCursor;
      final primary = Theme.of(context).colorScheme.primary;
      return Stack(
        key: ValueKey('tick-history-tick-${tick.cursor}'),
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: border),
              color: anchor ? primary.withValues(alpha: .12) : null,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _cell(
                  _clock.format(row.date),
                  0,
                  clockColumnWidth,
                  anchor: anchor,
                ),
                _cell(
                  bid.isEmpty ? '--' : bid,
                  1,
                  clockColumnWidth,
                  anchor: anchor,
                  trend: prior?.bidValue == null
                      ? 0
                      : tick.bidValue?.compareTo(prior!.bidValue!) ?? 0,
                ),
                _cell(
                  ask.isEmpty ? '--' : ask,
                  2,
                  clockColumnWidth,
                  anchor: anchor,
                  trend: prior?.askValue == null
                      ? 0
                      : tick.askValue?.compareTo(prior!.askValue!) ?? 0,
                ),
                _cell(
                  tick.spread?.toString() ?? '--',
                  3,
                  clockColumnWidth,
                  anchor: anchor,
                  trend: prior?.spread == null
                      ? 0
                      : tick.spread?.compareTo(prior!.spread!) ?? 0,
                ),
              ],
            ),
          ),
          if (anchor)
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 1,
              width: 3,
              child: ColoredBox(color: primary),
            ),
        ],
      );
    },
  );

  Widget _results(double clockColumnWidth) {
    if (_loading) return const LoadingView();
    if (_failed) {
      return _status(_t('loadFailed'), _app.t('retry'), _retry, error: true);
    }
    if (_symbolCode.isEmpty) {
      return _status(_t('selectSymbol'), _t('symbol'), _pickSymbol);
    }
    if (_ticks.isEmpty) {
      return _status(_t('emptyNearTime'), _t('backToNow'), _queryNow);
    }
    final list = _list(clockColumnWidth);
    return kIsWeb
        ? list
        : RefreshIndicator.adaptive(
            onRefresh: () => _refresh(interactive: true),
            child: list,
          );
  }

  @override
  Widget build(BuildContext context) {
    final owner = _owner!;
    Widget content;
    if (!owner.loggedIn) {
      content = _status(_t('loginRequired'), _app.t('go_login'), _login);
    } else if (owner.transitioning || _waitingAccount) {
      content = const LoadingView();
    } else if (owner.accountId.isEmpty) {
      content = _failed
          ? _status(_t('loadFailed'), _app.t('retry'), _retry, error: true)
          : _status(_t('noAccount'), _t('openAccount'), () {
              openLink(context, '/action/accountopen');
            });
    } else {
      content = SizedBox.expand(
        child: ColoredBox(
          color: configuredColor(context, 'var(--color-bg-2)'),
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Material(
                  color: configuredColor(context, 'var(--color-bg-card-2)'),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final clockColumnWidth = _clockColumnWidth(
                        constraints.maxWidth,
                      );
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _header(clockColumnWidth),
                          Flexible(child: _results(clockColumnWidth)),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return PageFrame(title: _t('title'), child: content);
  }
}

class _TickTimePicker extends StatefulWidget {
  const _TickTimePicker({
    required this.firstDate,
    required this.lastDate,
    required this.initial,
  });

  final DateTime firstDate, lastDate, initial;

  @override
  State<_TickTimePicker> createState() => _TickTimePickerState();
}

class _TickTimePickerState extends State<_TickTimePicker>
    with SingleTickerProviderStateMixin {
  late DateTime _date = DateUtils.dateOnly(widget.initial);
  late final _values = [
    widget.initial.hour,
    widget.initial.minute,
    widget.initial.second,
  ];
  late final _controllers = _values
      .map((value) => FixedExtentScrollController(initialItem: value))
      .toList();
  late final TabController _tabs;
  bool _showTime = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this)..addListener(_updateAction);
  }

  void _updateAction() {
    final showTime = _tabs.index == 1;
    if (_showTime != showTime) setState(() => _showTime = showTime);
  }

  @override
  void dispose() {
    _tabs.dispose();
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _advance() {
    if (!_showTime) {
      _tabs.animateTo(1);
      return;
    }
    Navigator.pop(
      context,
      DateTime(
        _date.year,
        _date.month,
        _date.day,
        _values[0],
        _values[1],
        _values[2],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final wheelExtent = math.max(
      44.0,
      MediaQuery.textScalerOf(context).scale(18) * 1.4 + 8,
    );
    final wheelStyle = TextStyle(
      fontFamily: theme.textTheme.bodyMedium?.fontFamily,
      fontSize: 18,
      height: 1.4,
      color: theme.colorScheme.onSurface,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return SafeArea(
      top: false,
      child: SizedBox(
        height: math.min(
          MediaQuery.sizeOf(context).height * .8,
          118 + wheelExtent * 5,
        ),
        child: Column(
          key: const ValueKey('tick-history-picker'),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Flexible(
                    child: TextButton(
                      key: const ValueKey('tick-history-cancel-time'),
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.onSurfaceVariant,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: Text(app.t('cancel'), textAlign: TextAlign.start),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      app.t('tickHistory.selectTime'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        key: ValueKey(
                          _showTime
                              ? 'tick-history-confirm-time'
                              : 'tick-history-next-time',
                        ),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: _advance,
                        child: Text(
                          app.t(_showTime ? 'confirm' : 'tickHistory.nextStep'),
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                dividerColor: Colors.transparent,
                labelColor: theme.colorScheme.onSurface,
                unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
                indicatorColor: theme.colorScheme.primary,
                tabs: [
                  Tab(
                    key: const ValueKey('tick-history-date-tab'),
                    text: app.t('tickHistory.date'),
                  ),
                  Tab(
                    key: const ValueKey('tick-history-time-tab'),
                    text: app.t('tickHistory.time'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: CupertinoTheme(
                data: CupertinoTheme.of(context).copyWith(
                  textTheme: CupertinoTextThemeData(
                    dateTimePickerTextStyle: wheelStyle,
                    pickerTextStyle: wheelStyle,
                  ),
                ),
                child: TabBarView(
                  controller: _tabs,
                  children: [
                    CupertinoDatePicker(
                      key: const ValueKey('tick-history-date-wheel'),
                      mode: CupertinoDatePickerMode.date,
                      dateOrder: DatePickerDateOrder.ymd,
                      itemExtent: wheelExtent,
                      initialDateTime: _date,
                      minimumDate: DateUtils.dateOnly(widget.firstDate),
                      maximumDate: DateUtils.dateOnly(widget.lastDate),
                      minimumYear: widget.firstDate.year,
                      maximumYear: widget.lastDate.year,
                      onDateTimeChanged: (value) => _date = value,
                    ),
                    Row(
                      children: [
                        for (var index = 0; index < _values.length; index++)
                          Expanded(
                            child: CupertinoPicker.builder(
                              key: ValueKey('tick-history-time-part-$index'),
                              scrollController: _controllers[index],
                              itemExtent: wheelExtent,
                              childCount: index == 0 ? 24 : 60,
                              onSelectedItemChanged: (value) =>
                                  _values[index] = value,
                              itemBuilder: (_, item) => Center(
                                child: Text(item.toString().padLeft(2, '0')),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
