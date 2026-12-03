import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:intl/intl.dart' show DateFormat;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/app_scope.dart';
import '../../widgets/s86_widgets.dart'
    show showMessage, configuredColor, textValue, S86Image;
import 'chart_models.dart';
import 'chart_indicators.dart';
import 'chart_settings.dart';
import 'chart_drawings.dart';
export 'chart_models.dart';

final _anonymousDrawingSession = ChartDrawing.newId();

typedef _IndicatorSeries = ({
  String name,
  List<double> parameters,
  IndicatorRows rows,
});

class _ChartIndicatorCache {
  List<MarketBar> _bars = const [];
  _IndicatorSeries? _main, _sub;

  IndicatorRows get main => _main?.rows ?? const [];
  IndicatorRows get sub => _sub?.rows ?? const [];

  void clear() {
    _bars = const [];
    _main = _sub = null;
  }

  void update(
    List<MarketBar> bars,
    String main,
    String sub,
    ChartSettings settings,
  ) {
    // Compare the immutable bars instead of copying data on each redraw. A
    // snapshot of the references also detects replacements in a reused list.
    if (!listEquals(_bars, bars)) {
      _bars = List.of(bars, growable: false);
      _main = _sub = null;
    }
    _main = _resolve(_main, main, bars, settings);
    _sub = _resolve(_sub, sub, bars, settings);
  }

  _IndicatorSeries? _resolve(
    _IndicatorSeries? previous,
    String name,
    List<MarketBar> bars,
    ChartSettings settings,
  ) {
    if (name.isEmpty || bars.isEmpty) return null;
    final parameters = settings.values(name);
    if (previous?.name == name &&
        listEquals(previous?.parameters, parameters)) {
      return previous;
    }
    return (
      name: name,
      parameters: parameters,
      rows: calculateChartIndicator(name, bars, parameters),
    );
  }
}

/// One chart instance owns navigation gestures and draft drawings. Completed drawings
/// and saved preferences are shared through the source-scoped stores only.
class NativeMarketChart extends StatefulWidget {
  const NativeMarketChart({
    super.key,
    required this.bars,
    required this.symbol,
    required this.period,
    required this.onPeriod,
    this.loading = false,
    this.digits = 3,
    this.onPopupActive,
    this.onHistoryBoundary,
    this.onTickHistory,
    this.quote = const {},
    this.symbolName,
    this.priceChange = 0,
    this.plotStatus,
  });
  final List<MarketBar> bars;
  final Map<String, dynamic> quote;
  final String? symbolName;
  final String? plotStatus;
  final double priceChange;
  final String symbol, period;
  final ValueChanged<String> onPeriod;
  final ValueChanged<bool>? onPopupActive;
  final VoidCallback? onHistoryBoundary;
  final VoidCallback? onTickHistory;
  final bool loading;
  final int digits;
  @override
  State<NativeMarketChart> createState() => _NativeMarketChartState();
}

class _NativeMarketChartState extends State<NativeMarketChart>
    with WidgetsBindingObserver {
  ChartSettingsStore? _settings;
  DrawingStore? _drawings;
  final _indicators = _ChartIndicatorCache();
  String _scope = '';
  Object? _scopeOwner;
  int? _scopeSession;
  String _main = 'MA', _sub = 'MACD';
  List<String> _preferred = List.from(defaultPreferredPeriods);
  final OverlayPortalController _overlay = OverlayPortalController();
  bool _full = false, _hidden = false, _magnet = false;
  int _color = drawingPalette.first, _visible = 70, _offset = 0, _timezone = 8;
  bool _timezoneLoading = false;
  bool _historyRequested = false;
  String? _tool, _selected, _pendingPeriod, _panel;
  bool _detailsVisible = false, _instructionVisible = false;
  bool _drawingMode = false;
  final _quoteDetails = ValueNotifier<List<Map<String, dynamic>>>([]);
  final List<DrawingAnchor> _draft = [];
  DrawingAnchor? _preview;
  ChartDrawing? _editingOriginal, _editing;
  int? _editAnchor;
  Offset? _gestureStart, _crosshair;
  double _scaleStart = 70, _offsetStart = 0;
  bool _multi = false;
  int _contextGeneration = 0, _ownPopups = 0, _periodChange = 0;
  String tr(String key) => AppScope.of(context).t(key);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadTimezone();
    _syncContext();
  }

  void _syncContext() {
    final s = AppScope.of(context);
    final source =
        '${s.runtime.apiBaseUrl}|${s.runtime.packageName}|${s.platform}';
    final user = s.loggedIn
        ? '${s.api.session['user_id']}'
        : 'anonymous-$_anonymousDrawingSession';
    final scope = '$source|$user|${widget.symbol}';
    if (scope != _scope ||
        !identical(_scopeOwner, s) ||
        _scopeSession != s.api.sessionGeneration) {
      _scopeOwner = s;
      _scopeSession = s.api.sessionGeneration;
      if (_full) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _fullscreen(false);
        });
      }
      _scope = scope;
      _detailsVisible = false;
      _panel = null;
      final next = ++_contextGeneration;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && next == _contextGeneration && !_detailsVisible) {
          _quoteDetails.value = [];
        }
      });
      _periodChange++;
      _pendingPeriod = null;
      _cancel();
      _settings?.removeListener(_settingsChanged);
      final previousDrawings = _drawings;
      _drawings = DrawingStore.open(source, user, widget.symbol);
      previousDrawings?.removeListener(_drawingsChanged);
      previousDrawings?.release();
      _drawings!.addListener(_drawingsChanged);
      _settings = ChartSettingsStore.forSource(source)
        ..addListener(_settingsChanged);
      final generation = _contextGeneration;
      _settings!.load().then((_) {
        if (mounted && generation == _contextGeneration) {
          _settingsChanged();
          final p = _settings!.value.period;
          if (p != widget.period) widget.onPeriod(p);
        }
      });
      _drawings!.load();
    }
    if (!(ModalRoute.isCurrentOf(context) ?? true) &&
        _full &&
        _ownPopups == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fullscreen(false);
      });
    }
  }

  Future<void> _loadTimezone() async {
    if (_timezoneLoading) return;
    _timezoneLoading = true;
    try {
      final offset =
          (await SharedPreferences.getInstance()).getInt('s86.timezone') ?? 8;
      if (mounted && offset != _timezone) setState(() => _timezone = offset);
    } catch (_) {
      // Keep the same UTC+8 default used by the existing settings page.
    } finally {
      _timezoneLoading = false;
    }
  }

  @override
  void didUpdateWidget(covariant NativeMarketChart old) {
    super.didUpdateWidget(old);
    if (old.symbol != widget.symbol) _syncContext();
    if (_detailsVisible && old.quote != widget.quote) {
      final generation = _contextGeneration, quote = widget.quote;
      // 明细弹层属于另一路由，等待当前布局结束后再通知其视图。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _contextGeneration && _detailsVisible) {
          _appendQuoteDetail(quote);
        }
      });
    }
    if (old.period != widget.period ||
        widget.loading && !old.loading ||
        old.symbol != widget.symbol) {
      _cancel();
      _offset = 0;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _quoteDetails.value = [];
      _cancel();
      if (_full) _fullscreen(false);
    }
  }

  void _settingsChanged() {
    if (!mounted) return;
    final settings = _settings!.value;
    setState(() {
      if (!settings.main.contains(_main)) _main = settings.main.first;
      if (!settings.sub.contains(_sub)) _sub = settings.sub.firstOrNull ?? '';
    });
  }

  void _drawingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settings?.removeListener(_settingsChanged);
    _drawings?.removeListener(_drawingsChanged);
    _drawings?.release();
    _quoteDetails.dispose();
    super.dispose();
  }

  void _cancel() {
    _crosshair = null;
    _instructionVisible = false;
    _draft.clear();
    _preview = null;
    _editing = null;
    _editingOriginal = null;
    _selected = null;
    _gestureStart = null;
    _editAnchor = null;
  }

  void _fullscreen(bool value) {
    setState(() {
      _full = value;
      _panel = null;
      _detailsVisible = false;
      _quoteDetails.value = [];
      _cancel();
      if (!value) {
        _tool = null;
        _drawingMode = false;
      }
    });
    if (value) {
      _overlay.show();
    } else {
      _overlay.hide();
    }
  }

  bool Function() _settingsOwnerCheck() {
    final owner = AppScope.of(context), session = owner.api.sessionGeneration;
    final generation = _contextGeneration, store = _settings;
    return () =>
        mounted &&
        generation == _contextGeneration &&
        store == _settings &&
        identical(AppScope.of(context), owner) &&
        session == owner.api.sessionGeneration;
  }

  Future<void> _choosePeriod(String period) async {
    if (period == widget.period && _pendingPeriod == null) return;
    setState(() {
      _cancel();
      _pendingPeriod = period;
    });
    final store = _settings!, change = ++_periodChange;
    final current = _settingsOwnerCheck();
    try {
      await store.update((latest) {
        if (!current()) throw StateError('图表来源已变化');
        return latest..period = period;
      });
      if (current() && change == _periodChange) {
        _pendingPeriod = null;
        widget.onPeriod(period);
      }
    } catch (e) {
      if (mounted && current() && change == _periodChange) {
        setState(() => _pendingPeriod = null);
        showMessage(context, '$e');
      }
    }
  }

  Future<bool> _saveDrawing(Future<bool> operation) async {
    final generation = _contextGeneration;
    final ok = await operation;
    if (!mounted || generation != _contextGeneration) return false;
    if (!ok) showMessage(context, tr('chart_drawing.save_failed'));
    return ok;
  }

  void _popupOpened() {
    if (_ownPopups++ == 0) widget.onPopupActive?.call(true);
  }

  void _popupClosed() {
    if (--_ownPopups == 0) widget.onPopupActive?.call(false);
  }

  Future<T?> _popup<T>(Future<T?> Function() open) async {
    _popupOpened();
    try {
      return await open();
    } finally {
      _popupClosed();
    }
  }

  Future<T?> _showPanel<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    bool isScrollControlled = false,
    bool useSafeArea = false,
  }) {
    if (!_full) {
      return _popup(
        () => showModalBottomSheet<T>(
          context: context,
          builder: builder,
          isScrollControlled: isScrollControlled,
          useSafeArea: useSafeArea,
        ),
      );
    }
    return _landscapeDialog<T>(builder);
  }

  Future<T?> _landscapeDialog<T>(WidgetBuilder builder) async {
    _popupOpened();
    try {
      return await showGeneralDialog<T>(
        context: context,
        barrierDismissible: true,
        barrierLabel: tr('cancel'),
        transitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (c, _, _) => SafeArea(
          child: LayoutBuilder(
            builder: (c, box) {
              final rotated = box.maxHeight > box.maxWidth;
              final size = rotated
                  ? Size(box.maxHeight, box.maxWidth)
                  : Size(box.maxWidth, box.maxHeight);
              return RotatedBox(
                quarterTurns: rotated ? 1 : 0,
                child: MediaQuery(
                  data: MediaQuery.of(c).copyWith(size: size),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: math.min(600, size.width - 32),
                          maxHeight: size.height - 16,
                        ),
                        child: Material(
                          borderRadius: BorderRadius.circular(16),
                          clipBehavior: Clip.antiAlias,
                          child: Builder(builder: builder),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
    } finally {
      _popupClosed();
    }
  }

  Future<T?> _showChartDialog<T>({
    required BuildContext context,
    required WidgetBuilder builder,
  }) => _full
      ? _landscapeDialog<T>(builder)
      : _popup(() => showDialog<T>(context: context, builder: builder));

  Future<void> _settingsSheet() async {
    if (_full) _fullscreen(false);
    final store = _settings!, current = _settingsOwnerCheck();
    await _popup(
      () => Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => ChartSettingsSheet(
            initial: store.value,
            currentMain: _main,
            currentSub: _sub,
            onCommit: (change) async {
              await store.update((latest) {
                if (!current()) throw StateError('图表来源已变化');
                return change(latest);
              });
              return store.value.copy();
            },
          ),
        ),
      ),
    );
  }

  void _appendQuoteDetail([Map<String, dynamic>? sample]) {
    final quote = sample ?? widget.quote;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!_detailsVisible ||
        lifecycle != null && lifecycle != AppLifecycleState.resumed ||
        quote['priceMode'] == 'unavailable' ||
        quote['price_mode'] == 'unavailable') {
      return;
    }
    final price = textValue(quote['price'] ?? quote['close']).trim();
    final value = double.tryParse(price),
        raw = double.tryParse(
          textValue(
            quote['timestamp'] ?? quote['time'] ?? quote['update_time'],
          ),
        );
    if (value == null ||
        !value.isFinite ||
        value <= 0 ||
        raw == null ||
        !raw.isFinite ||
        raw <= 0) {
      return;
    }
    final seconds = (raw >= 1000000000000 ? raw / 1000 : raw).floor();
    final previous = _quoteDetails.value.firstOrNull;
    if (seconds > 8640000000000 ||
        previous?['timestamp'] == seconds && previous?['price'] == price) {
      return;
    }
    final before = double.tryParse(textValue(previous?['price'])) ?? value;
    final time = DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    ).add(Duration(hours: _timezone));
    String pad(int n) => n.toString().padLeft(2, '0');
    _quoteDetails.value = [
      {
        'timestamp': seconds,
        'price': price,
        'time': '${pad(time.hour)}:${pad(time.minute)}:${pad(time.second)}',
        'direction': value > before
            ? 'up'
            : value < before
            ? 'down'
            : 'unchanged',
      },
      ..._quoteDetails.value,
    ].take(50).toList();
  }

  Widget _periodPanel(VoidCallback close, {int? owner}) {
    final generation = owner ?? _contextGeneration;
    bool current() => mounted && generation == _contextGeneration;
    return _ChartPeriodPanel(
      period: widget.period,
      readPreferred: () => _preferred,
      details: _quoteDetails,
      isCurrent: current,
      onTickHistory: _full || widget.onTickHistory == null
          ? null
          : () {
              if (!current()) return;
              close();
              widget.onTickHistory!();
            },
      onSelect: (period) {
        close();
        if (current()) _choosePeriod(period);
      },
      onPreferred: (periods) {
        if (current()) setState(() => _preferred = periods);
      },
    );
  }

  Future<void> _periodSheet() async {
    final owner = _contextGeneration;
    if (_full) {
      _togglePanel('periods');
      return;
    }
    _detailsVisible = true;
    _appendQuoteDetail();
    try {
      await _popup(
        () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          builder: (page) => SafeArea(
            top: false,
            child: SizedBox(
              height: math.min(633.65, MediaQuery.sizeOf(page).height - 64),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: Column(
                  children: [
                    Container(
                      width: 48,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xffc7ccd6),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Expanded(
                      child: _periodPanel(
                        () => Navigator.pop(page),
                        owner: owner,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        _detailsVisible = false;
        _quoteDetails.value = [];
      }
    }
  }

  Future<void> _colorSheet() async {
    if (_full) {
      _togglePanel('colors');
      return;
    }
    await _showPanel<void>(
      context: context,
      useSafeArea: true,
      builder: (c) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('chart_drawing.color')),
            const SizedBox(height: 16),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: drawingPalette
                  .map(
                    (color) => InkWell(
                      onTap: () {
                        setState(() => _color = color);
                        Navigator.pop(c);
                      },
                      child: CircleAvatar(
                        backgroundColor: Color(color),
                        child: _color == color
                            ? const Icon(Icons.check, color: Colors.white)
                            : null,
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 16),
            Text(tr('chart_drawing.new_color_hint')),
          ],
        ),
      ),
    );
  }

  Future<void> _delete({bool all = false}) async {
    final ids = all
        ? _drawings!.document.drawings.map((d) => d.id).toList()
        : [_selected].whereType<String>().toList();
    if (ids.isEmpty) return;
    final store = _drawings!;
    final confirmed = await _showChartDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          tr(all ? 'chart_drawing.clear_title' : 'chart_drawing.delete_title'),
        ),
        content: Text(tr('chart_drawing.delete_message')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('confirm')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted && store == _drawings) {
      await _saveDrawing(store.remove(ids));
      if (mounted) setState(_cancel);
    }
  }

  ChartProjection _projection(Size size, IndicatorRows mainRows) {
    final end = (widget.bars.length - _offset)
            .clamp(1, math.max(1, widget.bars.length))
            .toInt(),
        start = math.max(0, end - _visible),
        shown = widget.bars.isEmpty
            ? <MarketBar>[]
            : widget.bars.sublist(start, end);
    var hi = shown.isEmpty ? 1.0 : shown.map((b) => b.high).reduce(math.max),
        lo = shown.isEmpty ? 0.0 : shown.map((b) => b.low).reduce(math.min);
    if (mainRows.isNotEmpty) {
      for (var i = start; i < end; i++) {
        for (final value in mainRows[i].values) {
          if (!value.isFinite) continue;
          hi = math.max(hi, value);
          lo = math.min(lo, value);
        }
      }
    }
    final pad = math.max(
      math.max((hi - lo) * .12, hi.abs() * .0001),
      .00000001,
    );
    hi += pad;
    lo -= pad;
    return ChartProjection(
      bars: widget.bars,
      period: drawingPeriod(widget.period),
      start: start,
      count: math.max(1, end - start),
      size: size,
      minPrice: lo,
      maxPrice: hi,
    );
  }

  ChartDrawing? _draftDrawing() {
    final anchors = [..._draft, ?_preview];
    if (_tool == null || anchors.isEmpty) return null;
    while (anchors.length < math.max(2, drawingPointCount(_tool!))) {
      anchors.add(anchors.last);
    }
    return ChartDrawing(
      id: 'draft',
      tool: _tool!,
      anchors: anchors,
      period: drawingPeriod(widget.period),
      color: _color,
      text: _tool == 'text' ? 'Text' : null,
    );
  }

  void _start(ScaleStartDetails d, ChartProjection view) {
    _scaleStart = _visible.toDouble();
    _offsetStart = _offset.toDouble();
    _historyRequested = false;
    _gestureStart = d.localFocalPoint;
    _multi = d.pointerCount > 1;
    if (_multi) {
      setState(_cancel);
      return;
    }
    if (widget.loading || _drawings?.loaded != true) return;
    if (_tool != null) {
      setState(
        () => _preview = view.capture(d.localFocalPoint, magnet: _magnet),
      );
      return;
    }
    if (_full && !_hidden) {
      final scenes = _drawings!.document.drawings
          .map((v) => buildDrawingScene(v, view))
          .whereType<DrawingScene>()
          .toList();
      DrawingScene? selected;
      for (final scene in scenes.reversed) {
        if (scene.drawing.id == _selected &&
                scene.anchors.any(
                  (a) => (a - d.localFocalPoint).distance < 14,
                ) ||
            scene.hit(d.localFocalPoint)) {
          selected = scene;
          break;
        }
      }
      if (selected != null) {
        setState(() => _selected = selected!.drawing.id);
        if (selected.drawing.period != view.period) {
          showMessage(context, tr('chart_drawing.source_period_edit'));
          return;
        }
        if (_drawings!.document.readOnly) return;
        _editingOriginal = selected.drawing;
        _editing = selected.drawing;
        for (var i = 0; i < selected.anchors.length; i++) {
          if ((selected.anchors[i] - d.localFocalPoint).distance < 14) {
            _editAnchor = i;
            break;
          }
        }
        return;
      }
    }
    setState(() => _selected = null);
  }

  void _move(ScaleUpdateDetails d, ChartProjection view) {
    if (d.pointerCount > 1) {
      if (!_multi) {
        _multi = true;
        _draft.clear();
        _preview = null;
        _editing = null;
        _editingOriginal = null;
      }
      setState(() {
        _visible = (_scaleStart / d.scale).round().clamp(15, 300);
        _offset = _offset.clamp(0, math.max(0, widget.bars.length - _visible));
      });
      return;
    }
    if (_multi) return;
    if (_tool != null) {
      setState(
        () => _preview = view.capture(d.localFocalPoint, magnet: _magnet),
      );
      return;
    }
    if (_editingOriginal != null) {
      final original = _editingOriginal!;
      ChartDrawing? next;
      if (_editAnchor != null) {
        final anchor = view.capture(d.localFocalPoint, magnet: _magnet);
        if (anchor != null) {
          final list = List<DrawingAnchor>.from(original.anchors);
          list[_editAnchor!] = anchor;
          if (drawingPointCount(original.tool) == 1) {
            list[0] = anchor;
            list[1] = anchor;
          }
          next = original.copy(anchors: list);
        }
      } else if (_gestureStart != null) {
        next = view.translate(original, _gestureStart!, d.localFocalPoint);
      }
      if (next != null) setState(() => _editing = next);
      return;
    }
    if (_gestureStart != null) {
      final movement = d.localFocalPoint.dx - _gestureStart!.dx;
      final requested = (_offsetStart - movement / view.size.width * view.count)
          .round();
      final limit = math.max(0, widget.bars.length - _visible);
      setState(() => _offset = requested.clamp(0, limit));
      if (!_historyRequested &&
          !widget.loading &&
          widget.bars.isNotEmpty &&
          movement < 0 &&
          requested >= limit) {
        _historyRequested = true;
        widget.onHistoryBoundary?.call();
      }
    }
  }

  Future<void> _end(ScaleEndDetails d) async {
    if (_multi) {
      setState(_cancel);
      _multi = false;
      return;
    }
    if (_editingOriginal != null && _editing != null) {
      final original = _editingOriginal!, next = _editing!;
      _editingOriginal = null;
      _editing = null;
      _editAnchor = null;
      if (jsonEncode(original.toJson()) == jsonEncode(next.toJson())) return;
      await _saveDrawing(_drawings!.update(original, next));
      if (mounted) setState(() {});
      return;
    }
    if (_tool == null || _preview == null) return;
    final anchor = _preview!;
    _preview = null;
    _draft.add(anchor);
    final needed = drawingPointCount(_tool!);
    if (_draft.length < needed) {
      setState(() {});
      return;
    }
    final tool = _tool!, anchors = List<DrawingAnchor>.from(_draft);
    if (needed == 1) anchors.add(anchors[0]);
    _draft.clear();
    String? text;
    final generation = _contextGeneration;
    final period = drawingPeriod(widget.period);
    final store = _drawings!;
    if (tool == 'text') {
      final input = TextEditingController();
      text = await _showChartDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('chart_drawing.add_text')),
          content: TextField(
            controller: input,
            autofocus: true,
            maxLength: 500,
            decoration: InputDecoration(
              hintText: tr('chart_drawing.text_placeholder'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, input.text.trim()),
              child: Text(tr('chart_drawing.done')),
            ),
          ],
        ),
      );
      input.dispose();
    }
    if (!mounted ||
        generation != _contextGeneration ||
        widget.loading ||
        period != drawingPeriod(widget.period)) {
      return;
    }
    if (tool == 'text' && (text == null || text.isEmpty)) {
      setState(() {});
      return;
    }
    final saved = await _saveDrawing(
      store.add(
        ChartDrawing(
          id: ChartDrawing.newId(),
          tool: tool,
          anchors: anchors,
          period: period,
          color: _color,
          text: text,
        ),
      ),
    );
    if (mounted && generation == _contextGeneration) {
      setState(() {
        if (saved) _instructionVisible = false;
        if (tool == 'fixedPointLine') _draft.add(anchor);
      });
    }
  }

  Widget _periodBar({bool fullscreen = false}) => SizedBox(
    height: 44,
    child: Row(
      children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: ['TICK', ..._preferred]
                .map(
                  (p) => TextButton(
                    onPressed: () => _choosePeriod(p),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(42, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(
                      p == 'TICK'
                          ? tr('chart_period_tick')
                          : p == '1MO'
                          ? 'MN'
                          : chartPeriods[p]!,
                      style: TextStyle(
                        fontSize: 12,
                        color: widget.period == p
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
        ),
        IconButton(
          tooltip: tr('more'),
          onPressed: _periodSheet,
          icon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.period != 'TICK' && !_preferred.contains(widget.period)
                    ? (widget.period == '1MO'
                          ? 'MN'
                          : chartPeriods[widget.period] ?? tr('more'))
                    : tr('more'),
                style: TextStyle(
                  fontSize: 12,
                  color:
                      widget.period != 'TICK' &&
                          !_preferred.contains(widget.period)
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
              ),
              const Icon(Icons.expand_more, size: 16),
            ],
          ),
        ),
        if (!fullscreen)
          IconButton(
            tooltip: tr('chart_drawing.title'),
            onPressed: () => _fullscreen(true),
            icon: const Icon(Icons.draw_outlined, size: 19),
          ),
        if (!fullscreen)
          IconButton(
            tooltip: tr('setting'),
            onPressed: _settingsSheet,
            icon: const Icon(Icons.tune, size: 20),
          ),
      ],
    ),
  );
  Widget _shortcut(
    List<String> items,
    String current,
    ValueChanged<String> changed,
  ) => Expanded(
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: items
          .map(
            (name) => TextButton(
              onPressed: () => setState(() => changed(name)),
              style: TextButton.styleFrom(
                minimumSize: const Size(40, 44),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: Text(
                name,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: name == current
                      ? FontWeight.w500
                      : FontWeight.w400,
                  color: name == current
                      ? Theme.of(context).colorScheme.onSurface
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          )
          .toList(),
    ),
  );
  Widget _drawingIcon(String name, {Color? color}) {
    name =
        const {
          'threeWave': 'eightWave',
          'fiveWave': 'eightWave',
          'fibonacciTimeZones': 'equalTimeLine',
          'doubleCurve': 'curve',
        }[name] ??
        name;
    const boxes = <String, List<double>>{
      'straightLine': [16.8, 16.8, 1.6, 1.6],
      'trendLine': [16.8, 16.8, 1.6, 1.6],
      'horizontalLine': [16.8, 1.8, 1.6, 9.1],
      'verticalLine': [1.8, 16.8, 9.1, 1.6],
      'ray': [16.8, 16.8, 1.6, 1.6],
      'arrowLine': [15.13, 15.13, 2.435, 2.435],
      'fixedPointLine': [16.8, 13.467, 1.6, 2.433],
      'parallelLine': [16.8, 16.8, 1.6, 1.6],
      'parallelChannel': [18.467, 18.467, 0.7665, 0.7665],
      'circle': [14.983, 14.983, 2.5085, 2.5085],
      'ellipse': [20, 20, 0, 0],
      'rectangle': [20, 20, 0, 0],
      'triangle': [20, 20, 0, 0],
      'arc': [20, 20, 0, 0],
      'curve': [20, 20, 0, 0],
      'andrewsPitchfork': [20, 20, 0, 0],
      'schiffPitchfork': [20, 20, 0, 0],
      'modifiedSchiffPitchfork': [20, 20, 0, 0],
      'insidePitchfork': [20, 20, 0, 0],
      'gannAngle': [16.65, 16.65, 1.675, 1.675],
      'equalTimeLine': [14.15, 14.983, 2.509, 2.509],
      'fibonacciRetracement': [16.65, 13.317, 1.675, 3.3415],
      'eightWave': [18.317, 12.483, 0.8415, 2.0915],
      'text': [14.983, 14.983, 2.5085, 2.5085],
      'magnet': [13.317, 15.817, 3.3415, 1.675],
      'visible': [20, 20, 0, 0],
      'delete': [20, 20, 0, 0],
      'indicators': [20, 20, 0, 0],
      'exit': [20, 20, 0, 0],
      'undo': [20, 20, 0, 0],
      'hidden': [20, 20, 0, 0],
      'check': [20, 20, 0, 0],
    };
    final box = boxes[name] ?? const [20.0, 20.0, 0.0, 0.0];
    return SizedBox(
      width: 20,
      height: 20,
      child: Stack(
        children: [
          Positioned(
            left: box[2],
            top: box[3],
            width: box[0],
            height: box[1],
            child: ColorFiltered(
              colorFilter: ColorFilter.mode(
                color ?? configuredColor(context, 'var(--color-text)'),
                BlendMode.srcIn,
              ),
              child: S86Image(
                'assets/images/chart-drawing/$name.svg',
                fit: BoxFit.fill,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _togglePanel(String? panel) {
    setState(() {
      _panel = _panel == panel ? null : panel;
      _detailsVisible = _panel == 'periods';
      if (!_detailsVisible) _quoteDetails.value = [];
    });
    if (_detailsVisible) _appendQuoteDetail();
  }

  Widget _workbenchRail() {
    Widget button(
      String label,
      IconData icon,
      VoidCallback? action, {
      bool selected = false,
    }) => IconButton(
      tooltip: tr(label),
      isSelected: selected,
      onPressed: action,
      icon: _drawingIcon(
        const {
              'chart_drawing.lines': 'trendLine',
              'chart_drawing.more_tools': 'parallelLine',
              'chart_drawing.magnet': 'magnet',
              'chart_drawing.show': 'hidden',
              'chart_drawing.hide': 'visible',
              'chart_drawing.clear_title': 'delete',
              'index': 'indicators',
              'chart_drawing.exit_drawing': 'exit',
            }[label] ??
            'trendLine',
        color: selected ? Theme.of(context).colorScheme.primary : null,
      ),
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
    );
    final locked = _drawings?.document.readOnly == true;
    return SizedBox(
      key: const ValueKey('chart-workbench-rail'),
      width: 48,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              children: [
                button(
                  'chart_drawing.lines',
                  Icons.show_chart,
                  () => _togglePanel('lines'),
                  selected: _panel == 'lines',
                ),
                button(
                  'chart_drawing.more_tools',
                  Icons.gesture,
                  () => _togglePanel('tools'),
                  selected: _panel == 'tools',
                ),
                const Divider(height: 1),
                button(
                  'chart_drawing.magnet',
                  Icons.vertical_align_center,
                  () => setState(() => _magnet = !_magnet),
                  selected: _magnet,
                ),
                button(
                  _hidden ? 'chart_drawing.show' : 'chart_drawing.hide',
                  _hidden ? Icons.visibility_off : Icons.visibility,
                  () => setState(() {
                    _cancel();
                    _tool = null;
                    _hidden = !_hidden;
                  }),
                ),
                button(
                  'chart_drawing.clear_title',
                  Icons.delete_outline,
                  locked ? null : () => _delete(all: true),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          button(
            'index',
            Icons.insights,
            () => _togglePanel('indicators'),
            selected: _panel == 'indicators',
          ),
          button('chart_drawing.exit_drawing', Icons.exit_to_app, () {
            _cancel();
            _tool = null;
            _drawingMode = false;
            _togglePanel(null);
          }),
        ],
      ),
    );
  }

  Widget _workbenchPanel() {
    final title = _panel == 'lines'
        ? 'chart_drawing.lines'
        : _panel == 'tools'
        ? 'chart_drawing.more_tools'
        : _panel == 'colors'
        ? 'chart_drawing.color'
        : 'index';
    if (_panel == 'periods') return _periodPanel(() => _togglePanel('periods'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            tr(title),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              if (_panel == 'lines' || _panel == 'tools')
                for (final group
                    in (_panel == 'lines'
                        ? ['basic']
                        : [
                            'parallel',
                            'time',
                            'wave',
                            'shape',
                            'fork',
                            'ratio',
                            'annotation',
                          ])) ...[
                  if (_panel == 'tools')
                    Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 6),
                      child: Text(
                        tr('chart_drawing.groups.$group'),
                        style: TextStyle(
                          fontSize: 12,
                          color: configuredColor(
                            context,
                            'var(--color-text-2)',
                          ),
                        ),
                      ),
                    ),
                  for (final tool
                      in (group == 'wave'
                          ? drawingGroups[group]!.reversed
                          : drawingGroups[group]!))
                    InkWell(
                      key: ValueKey('drawing-tool-$tool'),
                      onTap: _drawings!.document.readOnly
                          ? null
                          : () => setState(() {
                              _cancel();
                              _tool = tool;
                              _drawingMode = true;
                              _instructionVisible = true;
                              _hidden = false;
                              _panel = null;
                            }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            _drawingIcon(tool),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                tr('chart_drawing.tools.$tool'),
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            if (_tool == tool)
                              Icon(
                                Icons.check,
                                size: 18,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              if (_panel == 'colors')
                LayoutBuilder(
                  builder: (page, box) => Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final color in drawingPalette)
                        SizedBox(
                          width: (box.maxWidth - 24) / 5,
                          height: 40,
                          child: InkWell(
                            onTap: () => setState(() {
                              _color = color;
                              _panel = null;
                            }),
                            child: Center(
                              child: CircleAvatar(
                                radius: 16,
                                backgroundColor: Color(color),
                                child: _color == color
                                    ? const Icon(
                                        Icons.check,
                                        color: Colors.white,
                                        size: 16,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (_panel == 'indicators')
                for (final main in [true, false]) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Text(
                      tr(main ? 'host_graph' : 'supplementary_image'),
                      style: TextStyle(
                        fontSize: 12,
                        color: configuredColor(context, 'var(--color-text-2)'),
                      ),
                    ),
                  ),
                  for (final name
                      in (main ? _settings!.value.main : _settings!.value.sub))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(name),
                      trailing: (main ? _main : _sub) == name
                          ? Icon(
                              Icons.check,
                              size: 18,
                              color: Theme.of(context).colorScheme.primary,
                            )
                          : null,
                      onTap: () => setState(() {
                        if (main) {
                          _main = name;
                        } else {
                          _sub = name;
                        }
                      }),
                    ),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _workbenchHeader() {
    final quote = widget.quote;
    final price = textValue(quote['price'] ?? quote['close'], '--');
    final previous = double.tryParse(
      textValue(quote['pre_close'] ?? quote['prev_close']),
    );
    final muted = configuredColor(context, 'var(--color-text-3)');
    Color color(dynamic raw) {
      final number = double.tryParse(textValue(raw));
      return number == null || previous == null || number == previous
          ? configuredColor(context, 'var(--color-text)')
          : configuredColor(
              context,
              number > previous ? 'var(--color-up)' : 'var(--color-down)',
            );
    }

    final rate = textValue(quote['change_rate']).replaceAll('%', '');
    final numericRate = double.tryParse(rate);
    final change = formatChartQuoteChange(
      gts2: AppScope.of(context).platform == 'GTS2',
      change: quote['change'],
      price: price,
      previous: previous,
      digits: widget.digits,
    );
    final rawTime = double.tryParse(
      textValue(quote['update_time'] ?? quote['timestamp'] ?? quote['time']),
    );
    final milliseconds = rawTime == null || !rawTime.isFinite
        ? 0
        : (rawTime >= 1000000000000 ? rawTime : rawTime * 1000).toInt();
    String pad(int n) => n.toString().padLeft(2, '0');
    String time = '--';
    if (milliseconds > 0 && milliseconds <= 8640000000000000) {
      final date = DateTime.fromMillisecondsSinceEpoch(
        milliseconds,
        isUtc: true,
      ).add(Duration(hours: _timezone));
      time =
          '${pad(date.month)}-${pad(date.day)} ${pad(date.hour)}:${pad(date.minute)}:${pad(date.second)}';
    }
    return SizedBox(
      key: const ValueKey('chart-workbench-quote'),
      height: 44,
      child: Row(
        children: [
          IconButton(
            tooltip: tr('chart_drawing.exit_fullscreen'),
            onPressed: () => _fullscreen(false),
            icon: const Icon(Icons.arrow_back, size: 20),
          ),
          Flexible(
            flex: 2,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.symbolName ?? widget.symbol,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (widget.symbolName != null &&
                    widget.symbolName != widget.symbol)
                  Text(
                    widget.symbol,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 3,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        price,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 20,
                          height: 1.2,
                          fontWeight: FontWeight.w500,
                          color: color(price),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '$change（${numericRate == null ? '--' : '${numericRate > 0 ? '+' : ''}$rate%'}）',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: color(price)),
                      ),
                    ),
                  ],
                ),
                Text(
                  time,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 4,
            child: Row(
              children: [
                for (final field in [
                  ('market_open_full', quote['open']),
                  ('market_high_full', quote['high']),
                  (
                    'market_prev_full',
                    quote['pre_close'] ?? quote['prev_close'],
                  ),
                  ('market_low_full', quote['low']),
                ])
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr(field.$1),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: muted),
                        ),
                        Text(
                          textValue(field.$2, '--'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: field.$1 == 'market_prev_full'
                                ? null
                                : color(field.$2),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
    );
  }

  Widget _workbenchControls() {
    final selected = _drawings?.document.drawings
        .where((item) => item.id == _selected)
        .firstOrNull;
    final tool =
        selected?.tool ??
        ((_instructionVisible || _draft.isNotEmpty) ? _tool : null);
    final locked = _drawings?.document.readOnly ?? true;
    final instruction = selected != null
        ? (selected.period == drawingPeriod(widget.period)
              ? 'chart_drawing.edit_hint'
              : 'chart_drawing.source_period_edit')
        : tool == null
        ? ''
        : tool == 'text'
        ? 'chart_drawing.place_text'
        : drawingPointCount(tool) == 1
        ? 'chart_drawing.place_point'
        : _draft.isEmpty
        ? 'chart_drawing.place_start'
        : _draft.length + 1 == drawingPointCount(tool)
        ? 'chart_drawing.place_end'
        : 'chart_drawing.place_control';
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: tool == null
                ? _periodBar(fullscreen: true)
                : Row(
                    children: [
                      _drawingIcon(tool),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${tr('chart_drawing.tools.$tool')}  ${tr(instruction)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (selected != null)
                        IconButton(
                          tooltip: tr('chart_drawing.delete_title'),
                          onPressed: locked ? null : () => _delete(),
                          icon: _drawingIcon('delete'),
                        ),
                      TextButton(
                        onPressed: () {
                          _cancel();
                          _tool = null;
                          _togglePanel(null);
                        },
                        child: Text(tr('cancel')),
                      ),
                    ],
                  ),
          ),
          if (_drawingMode) ...[
            IconButton(
              tooltip: tr('chart_drawing.color'),
              onPressed: _colorSheet,
              icon: Icon(Icons.circle, color: Color(_color), size: 20),
            ),
            IconButton(
              tooltip: tr('chart_drawing.undo'),
              onPressed: locked || _drawings!.document.drawings.isEmpty
                  ? null
                  : () => _saveDrawing(_drawings!.undo()),
              icon: _drawingIcon('undo'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _content({bool full = false}) {
    final settings = _settings?.value ?? ChartSettings();
    final plot = LayoutBuilder(
      builder: (c, constraints) {
        if (widget.plotStatus case final status?) {
          _indicators.clear();
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                status,
                key: const ValueKey('market-plot-status'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          );
        }
        final tick = widget.period == 'TICK';
        _indicators.update(widget.bars, tick ? '' : _main, _sub, settings);
        final mainHeight = math.max(
              50.0,
              constraints.maxHeight - (_sub.isEmpty ? 22 : 120),
            ),
            view = _projection(
              Size(math.max(1, constraints.maxWidth - 62), mainHeight),
              _indicators.main,
            );
        final selection = _crosshair;
        final chart = Listener(
          onPointerCancel: (_) => setState(_cancel),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              _start(
                ScaleStartDetails(
                  localFocalPoint: d.localPosition,
                  pointerCount: 1,
                ),
                view,
              );
              _end(ScaleEndDetails());
            },
            onScaleStart: (d) => _start(d, view),
            onScaleUpdate: (d) => _move(d, view),
            onScaleEnd: _end,
            onLongPressStart: (d) =>
                setState(() => _crosshair = d.localPosition),
            onLongPressMoveUpdate: (d) =>
                setState(() => _crosshair = d.localPosition),
            onLongPressEnd: (_) => setState(() => _crosshair = null),
            child: CustomPaint(
              key: const ValueKey('advanced-market-canvas'),
              size: Size(constraints.maxWidth, constraints.maxHeight),
              painter: AdvancedChartPainter(
                bars: widget.bars,
                view: view,
                settings: settings,
                main: _main,
                sub: _sub,
                digits: widget.digits,
                tick: tick,
                mainRows: _indicators.main,
                subRows: _indicators.sub,
                period: widget.period,
                timezone: _timezone,
                priceChange: widget.priceChange,
                crosshair: _crosshair,
                up: AppScope.of(context).greenUp
                    ? const Color(0xff009e4a)
                    : const Color(0xffea394c),
                down: AppScope.of(context).greenUp
                    ? const Color(0xffea394c)
                    : const Color(0xff009e4a),
                text: Theme.of(context).colorScheme.onSurfaceVariant,
                scenes: [
                  if (!_hidden)
                    for (final d
                        in _drawings?.document.drawings ?? <ChartDrawing>[])
                      if (d.id != _editing?.id) ?buildDrawingScene(d, view),
                  if (_editing != null) ?buildDrawingScene(_editing!, view),
                  if (_draftDrawing() != null)
                    ?buildDrawingScene(_draftDrawing()!, view),
                ],
                selected: _selected,
              ),
            ),
          ),
        );
        return Stack(
          children: [
            Positioned.fill(child: chart),
            if (selection != null &&
                selection.dx < view.size.width &&
                widget.bars.isNotEmpty)
              Positioned(
                top: 18,
                left: selection.dx < view.size.width / 2
                    ? math.max(4, view.size.width - 196)
                    : 4,
                child: IgnorePointer(child: _candleTooltip(view, selection)),
              ),
            if (!full && selection == null)
              Positioned(
                top: 10,
                right: 62,
                child: IconButton(
                  key: const ValueKey('market-plot-fullscreen'),
                  tooltip: tr('chart_drawing.enter_fullscreen'),
                  onPressed: () => _fullscreen(true),
                  icon: const Icon(Icons.fullscreen, size: 18),
                ),
              ),
          ],
        );
      },
    );
    return Column(
      children: [
        if (full) _workbenchHeader(),
        if (full) _workbenchControls() else _periodBar(),
        if (_drawings?.document.readOnly == true)
          Text(
            tr('chart_drawing.read_only'),
            style: const TextStyle(fontSize: 11),
          ),
        Expanded(
          child: full
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _workbenchRail(),
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(child: plot),
                          if (_panel != null) ...[
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _togglePanel(_panel!),
                              ),
                            ),
                            Align(
                              alignment: Alignment.topLeft,
                              child: Container(
                                width: _panel == 'colors'
                                    ? 280
                                    : _panel == 'periods'
                                    ? 240
                                    : 216,
                                margin: const EdgeInsets.all(8),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: configuredColor(
                                    context,
                                    'var(--color-bg-card-2)',
                                  ),
                                  border: Border.all(
                                    color: Theme.of(context).dividerColor,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: _workbenchPanel(),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                )
              : plot,
        ),
        SizedBox(
          height: 44,
          child: Row(
            children: [
              _shortcut(settings.main, _main, (v) => _main = v),
              if (settings.sub.isNotEmpty) ...[
                const VerticalDivider(indent: 12, endIndent: 12, width: 1),
                _shortcut(settings.sub, _sub, (v) => _sub = v),
              ],
              if (!full)
                IconButton(
                  tooltip: tr('setting'),
                  onPressed: _settingsSheet,
                  icon: const Icon(Icons.tune, size: 18),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _candleTooltip(ChartProjection view, Offset selection) {
    final end = math.min(widget.bars.length, view.start + view.count);
    final index = view.index(selection.dx).round().clamp(view.start, end - 1);
    final bar = widget.bars[index];
    final previous = index == 0 ? bar.open : widget.bars[index - 1].close;
    final change = bar.close - previous;
    final percent = previous == 0 ? 0.0 : change / previous * 100;
    final digits = widget.digits.clamp(0, 10);
    final clock = DateTime.fromMillisecondsSinceEpoch(
      utcBarTime(bar.time),
      isUtc: true,
    ).add(Duration(hours: _timezone));
    final dateOnly = const ['1D', '1W', '1MO'].contains(widget.period);
    String fixed(double n) => n.toStringAsFixed(digits);
    String signed(double n, int places) =>
        '${n >= 0 ? '+' : ''}${n.toStringAsFixed(places)}';
    final rows = [
      (tr('kline_open_price'), fixed(bar.open)),
      (tr('kline_close_price'), fixed(bar.close)),
      (tr('kline_high_price'), fixed(bar.high)),
      (tr('kline_low_price'), fixed(bar.low)),
      (tr('kline_change_amount'), signed(change, digits)),
      (tr('chg'), '${signed(percent, 2)}%'),
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: math.min(192, math.max(1, view.size.width - 8)),
        maxHeight: math.max(1, view.size.height - 20),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.topLeft,
        child: DecoratedBox(
          key: const ValueKey('market-candle-tooltip'),
          decoration: BoxDecoration(
            color: configuredColor(context, 'var(--color-bg-card-2)'),
            border: Border.all(color: Theme.of(context).dividerColor),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: DefaultTextStyle.merge(
              style: const TextStyle(fontSize: 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    DateFormat(
                      dateOnly ? 'yyyy/MM/dd' : 'yyyy/MM/dd HH:mm',
                    ).format(clock),
                  ),
                  for (final (label, value) in rows) Text('$label  $value'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_full,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && _full) _fullscreen(false);
    },
    child: OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: (c) => Positioned.fill(
        child: Material(
          color: Theme.of(c).colorScheme.surface,
          child: SafeArea(
            child: LayoutBuilder(
              builder: (c, box) => RotatedBox(
                quarterTurns: box.maxHeight > box.maxWidth ? 1 : 0,
                child: _content(full: true),
              ),
            ),
          ),
        ),
      ),
      child: SizedBox(
        height: 538,
        child: _full ? const SizedBox.expand() : _content(),
      ),
    ),
  );
}

class _ChartPeriodPanel extends StatefulWidget {
  const _ChartPeriodPanel({
    required this.period,
    required this.readPreferred,
    required this.details,
    required this.onSelect,
    required this.onPreferred,
    required this.isCurrent,
    this.onTickHistory,
  });
  final String period;
  final List<String> Function() readPreferred;
  final ValueListenable<List<Map<String, dynamic>>> details;
  final ValueChanged<String> onSelect;
  final ValueChanged<List<String>> onPreferred;
  final bool Function() isCurrent;
  final VoidCallback? onTickHistory;
  @override
  State<_ChartPeriodPanel> createState() => _ChartPeriodPanelState();
}

class _ChartPeriodPanelState extends State<_ChartPeriodPanel> {
  List<String>? _draft;
  bool _expanded = false;
  String tr(String key) => AppScope.of(context).t(key);
  void finish() {
    if (_draft == null) {
      setState(() => _draft = List.from(widget.readPreferred()));
      return;
    }
    if (_draft!.length != 5) {
      showMessage(context, tr('chart_period_count_tip'));
      return;
    }
    widget.onPreferred(chartPeriods.keys.where(_draft!.contains).toList());
    setState(() => _draft = null);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!_expanded)
        Row(
          children: [
            Expanded(
              flex: 3,
              child: Text(
                _draft == null
                    ? tr('chart_period_title')
                    : AppScope.of(context).t(
                        'chart_period_preferred',
                        args: {'count': _draft!.length},
                      ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Flexible(
              flex: 2,
              child: TextButton(
                key: const ValueKey('chart-period-edit-done'),
                onPressed: finish,
                child: Text(
                  tr(
                    _draft == null ? 'chart_period_edit' : 'chart_period_done',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      Expanded(
        child: ListView(
          children: [
            if (!_expanded)
              for (final group in <(String, List<String>)>[
                ('chart_period_minutes', ['1MIN', '5MIN', '30MIN']),
                ('chart_period_hours', ['1H', '2H', '4H']),
                ('chart_period_days', ['1D', '1W', '1MO']),
              ]) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 6),
                  child: Text(
                    tr(group.$1),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: configuredColor(context, 'var(--color-text-2)'),
                    ),
                  ),
                ),
                LayoutBuilder(
                  builder: (page, box) => Wrap(
                    spacing: 8,
                    runSpacing: 12,
                    children: [
                      for (final period in group.$2)
                        SizedBox(
                          width: (box.maxWidth - 24) / 4,
                          height: group.$1 == 'chart_period_minutes' ? 28 : 32,
                          child: Material(
                            color: configuredColor(
                              page,
                              Theme.of(page).brightness == Brightness.dark
                                  ? 'var(--color-bg)'
                                  : 'var(--color-bg-card)',
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(100),
                              side: BorderSide(
                                color:
                                    (_draft?.contains(period) ??
                                        (period == widget.period))
                                    ? Theme.of(page).colorScheme.primary
                                    : Colors.transparent,
                              ),
                            ),
                            child: InkWell(
                              key: ValueKey('chart-period-$period'),
                              borderRadius: BorderRadius.circular(100),
                              onTap: () {
                                if (_draft == null) {
                                  widget.onSelect(period);
                                } else {
                                  setState(() {
                                    if (_draft!.contains(period)) {
                                      _draft!.remove(period);
                                    } else if (_draft!.length < 5) {
                                      _draft!.add(period);
                                    } else {
                                      showMessage(
                                        page,
                                        tr('chart_period_count_tip'),
                                      );
                                    }
                                  });
                                }
                              },
                              child: Center(
                                child: Text(
                                  period == '1MO'
                                      ? 'MN'
                                      : chartPeriods[period]!,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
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
            const SizedBox(height: 24),
            const Divider(),
            InkWell(
              key: const ValueKey('chart-period-details-toggle'),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('details'),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Icon(
                      _expanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                    ),
                  ],
                ),
              ),
            ),
            Row(
              children: [
                Expanded(child: Text(tr('time'))),
                Text(tr('price_usd')),
              ],
            ),
            ValueListenableBuilder<List<Map<String, dynamic>>>(
              valueListenable: widget.details,
              builder: (page, history, _) {
                final details = widget.isCurrent()
                    ? history
                    : <Map<String, dynamic>>[];
                return Column(
                  children: [
                    if (details.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          tr('noData'),
                          style: TextStyle(
                            color: configuredColor(page, 'var(--color-text-3)'),
                          ),
                        ),
                      ),
                    for (final item in (_expanded ? details : details.take(3)))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Expanded(child: Text(item['time'] as String)),
                            Text(
                              item['price'] as String,
                              style: TextStyle(
                                color: configuredColor(
                                  page,
                                  item['direction'] == 'up'
                                      ? 'var(--color-up)'
                                      : item['direction'] == 'down'
                                      ? 'var(--color-down)'
                                      : 'var(--color-text-3)',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
            if (widget.onTickHistory != null)
              ListTile(
                key: const ValueKey('chart-period-tick-history'),
                contentPadding: EdgeInsets.zero,
                title: Text(tr('tickHistory.entry')),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.onTickHistory,
              ),
          ],
        ),
      ),
    ],
  );
}

class ChartSettingsSheet extends StatefulWidget {
  const ChartSettingsSheet({
    super.key,
    required this.initial,
    required this.currentMain,
    required this.currentSub,
    this.onCommit,
  });
  final ChartSettings initial;
  final String currentMain, currentSub;
  final Future<ChartSettings> Function(ChartSettings Function(ChartSettings))?
  onCommit;
  @override
  State<ChartSettingsSheet> createState() => _ChartSettingsSheetState();
}

class _ChartSettingsSheetState extends State<ChartSettingsSheet> {
  late ChartSettings _draft = widget.initial.copy();
  late String _main = widget.currentMain, _sub = widget.currentSub;
  bool _saving = false;
  String tr(String key) => AppScope.of(context).t(key);
  String args(String key, Map<String, Object> values) =>
      AppScope.of(context).t(key, args: values);
  Color get card => configuredColor(context, 'var(--color-bg-card)');
  Future<void> commit(ChartSettings Function(ChartSettings) change) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final onCommit = widget.onCommit;
      final next = onCommit == null
          ? change(_draft.copy())
          : await onCommit(change);
      if (mounted) setState(() => _draft = next.copy());
    } catch (error) {
      if (mounted) showMessage(context, '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _selection(bool main) async {
    final options = main ? mainChartIndicators : subChartIndicators;
    var draft = List<String>.from(main ? _draft.main : _draft.sub);
    final result = await Navigator.push<List<String>>(
      context,
      MaterialPageRoute(
        builder: (page) => StatefulBuilder(
          builder: (page, update) => Scaffold(
            backgroundColor: configuredColor(page, 'var(--color-bg-card-2)'),
            appBar: AppBar(
              toolbarHeight: 54,
              centerTitle: true,
              backgroundColor: configuredColor(page, 'var(--color-bg-card-2)'),
              title: Text(
                tr(main ? 'main_image_indicators' : 'sub_graph_indicators'),
              ),
            ),
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final name in options)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: draft.contains(name)
                          ? Color.alphaBlend(
                              Theme.of(
                                page,
                              ).colorScheme.primary.withValues(alpha: .1),
                              configuredColor(page, 'var(--color-bg-card-2)'),
                            )
                          : card,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(
                          color: draft.contains(name)
                              ? Theme.of(page).colorScheme.primary
                              : Colors.transparent,
                        ),
                      ),
                      child: InkWell(
                        key: ValueKey('chart-indicator-$name'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => update(() {
                          if (draft.contains(name)) {
                            if (main && draft.length == 1) {
                              showMessage(
                                page,
                                tr('chart_settings.minimum_one_indicator'),
                              );
                              return;
                            }
                            draft.remove(name);
                          } else {
                            draft.add(name);
                          }
                        }),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 52,
                                child: Text(
                                  name,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  tr('chart_settings.names.$name'),
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: configuredColor(
                                      page,
                                      'var(--color-text-2)',
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              SizedBox(
                                width: 20,
                                child: draft.contains(name)
                                    ? Icon(
                                        Icons.check_circle,
                                        size: 20,
                                        color: Theme.of(
                                          page,
                                        ).colorScheme.primary,
                                      )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            bottomNavigationBar: _ChartFooter(
              cancel: () => Navigator.pop(page),
              onSave: () =>
                  Navigator.pop(page, options.where(draft.contains).toList()),
              saveLabel: tr('complete'),
            ),
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    await commit((latest) {
      if (main) {
        latest.main = List.of(result);
      } else {
        latest.sub = List.of(result);
      }
      return latest;
    });
    if (!mounted) return;
    setState(() {
      if (!_draft.main.contains(_main)) _main = _draft.main.first;
      if (!_draft.sub.contains(_sub)) _sub = _draft.sub.firstOrNull ?? '';
    });
  }

  Future<void> _parameters(String name) async {
    final result = await Navigator.push<ChartSettings>(
      context,
      MaterialPageRoute(
        builder: (_) => ChartParameterSheet(name: name, settings: _draft),
      ),
    );
    if (result != null && mounted) {
      await commit((latest) {
        if (name == 'MA' || name == 'EMA') {
          latest.averages[name] = List.of(result.averages[name]!);
          latest.averageEnabled[name] = List.of(result.averageEnabled[name]!);
        } else if (result.params[name] case final values?) {
          latest.params[name] = List.of(values);
        } else {
          latest.params.remove(name);
        }
        return latest;
      });
    }
  }

  Future<void> _help(String type) async {
    final selected = type == 'main' ? _draft.main : _draft.sub;
    final separator = tr('chart_settings.help_list_separator');
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (page) => SafeArea(
        top: false,
        child: SizedBox(
          height: math.min(422, MediaQuery.sizeOf(page).height * .75),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 32,
                  height: 4,
                  margin: const EdgeInsets.fromLTRB(0, 18, 0, 22),
                  decoration: BoxDecoration(
                    color: configuredColor(page, 'var(--color-text-3)'),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  tr('chart_settings.help_titles.$type'),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: type == 'basic'
                      ? [
                          for (final entry in [
                            ('grid_line', 'chart_settings.grid_help'),
                            (
                              'Market2.chart_settings_price_line',
                              'chart_settings.price_help',
                            ),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(bottom: 26),
                              child: Text(
                                '${tr(entry.$1)}\n${tr(entry.$2)}',
                                style: const TextStyle(
                                  fontSize: 16,
                                  height: 1.625,
                                ),
                              ),
                            ),
                        ]
                      : [
                          Text(
                            tr('chart_settings.${type}_help'),
                            style: const TextStyle(fontSize: 16, height: 1.625),
                          ),
                          for (final name in selected)
                            Padding(
                              padding: const EdgeInsets.only(top: 26),
                              child: Text(
                                '${name == 'MACD' ? args('chart_settings.help_indicator_params', {'name': name, 'params': _draft.values(name).join(separator)}) : args('chart_settings.help_indicator_name', {'name': name, 'description': tr('chart_settings.names.$name')})}\n${name == 'MA' ? args('chart_settings.ma_help', {'lines': _draft.values(name).map((v) => 'MA${v.toString().replaceFirst(RegExp(r'\.0$'), '')}').join(separator), 'periods': _draft.values(name).join(separator)}) : tr(name == 'MACD' ? 'chart_settings.macd_help' : 'chart_settings.descriptions.$name')}',
                                style: const TextStyle(
                                  fontSize: 16,
                                  height: 1.625,
                                ),
                              ),
                            ),
                          if (type == 'main')
                            Padding(
                              padding: const EdgeInsets.only(top: 26),
                              child: Text(
                                tr('chart_settings.main_legend_help'),
                                style: const TextStyle(
                                  fontSize: 16,
                                  height: 1.625,
                                ),
                              ),
                            ),
                        ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 11, 16, 24),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: configuredColor(page, 'var(--color-bg-2)'),
                    foregroundColor: configuredColor(page, 'var(--color-text)'),
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => Navigator.pop(page),
                  child: Text(tr('got_it')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget heading(String title, String help) => Row(
    children: [
      Flexible(
        child: Text(
          tr(title),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      IconButton(
        key: ValueKey('chart-settings-help-$help'),
        tooltip: args('chart_settings.help_for', {'name': tr(title)}),
        onPressed: () => _help(help),
        icon: const Icon(Icons.help_outline, size: 20),
      ),
    ],
  );
  Widget field(String label, String value, VoidCallback action) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Expanded(child: Text(tr(label), style: const TextStyle(fontSize: 15))),
        const SizedBox(width: 16),
        Expanded(
          flex: 2,
          child: Material(
            color: card,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              onTap: _saving ? null : action,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(value, style: const TextStyle(fontSize: 14)),
                    ),
                    const Icon(Icons.keyboard_arrow_down, size: 14),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
  Widget group(bool main) {
    final name = main ? _main : _sub;
    return Column(
      children: [
        heading(
          main ? 'host_graph' : 'supplementary_image',
          main ? 'main' : 'sub',
        ),
        KeyedSubtree(
          key: ValueKey('chart-settings-indicators-$name'),
          child: field(
            'index',
            name.isEmpty ? '--' : name,
            () => _selection(main),
          ),
        ),
        if (name.isNotEmpty)
          KeyedSubtree(
            key: ValueKey('chart-settings-parameters-$name'),
            child: field(
              'chart_settings.parameters',
              _draft
                  .values(name)
                  .map((v) => v.toString().replaceFirst(RegExp(r'\.0$'), ''))
                  .join(', '),
              () => _parameters(name),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
    appBar: AppBar(
      toolbarHeight: 54,
      centerTitle: true,
      backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
      title: Text(tr('kline_settings')),
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          tr('chart_settings.style'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (page, box) => Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < chartStyles.length; i++)
                SizedBox(
                  width: (box.maxWidth - 16) / 3,
                  height: 48,
                  child: Material(
                    color: _draft.style == chartStyles[i]
                        ? configuredColor(page, 'var(--color-bg-card-2)')
                        : card,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(
                        color: _draft.style == chartStyles[i]
                            ? Theme.of(page).colorScheme.primary
                            : Colors.transparent,
                      ),
                    ),
                    child: InkWell(
                      key: ValueKey('chart-style-${chartStyles[i]}'),
                      onTap: _saving
                          ? null
                          : () => commit(
                              (latest) => latest..style = chartStyles[i],
                            ),
                      child: Center(
                        child: Text(
                          tr(
                            [
                              'candles',
                              'hollow_candles',
                              'candle_up_stroke',
                              'candle_down_stroke',
                              'bars',
                              'area',
                            ][i],
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            color: _draft.style == chartStyles[i]
                                ? Theme.of(page).colorScheme.primary
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 32),
        heading('basic_settings', 'basic'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          thumbColor: const WidgetStatePropertyAll(Colors.white),
          title: Text(tr('grid_line')),
          value: _draft.grid,
          onChanged: _saving
              ? null
              : (value) => commit((latest) => latest..grid = value),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          thumbColor: const WidgetStatePropertyAll(Colors.white),
          title: Text(tr('Market2.chart_settings_price_line')),
          value: _draft.priceMark,
          onChanged: _saving
              ? null
              : (value) => commit((latest) => latest..priceMark = value),
        ),
        const Divider(height: 32),
        group(true),
        const Divider(height: 32),
        group(false),
      ],
    ),
  );
}

class _ChartFooter extends StatelessWidget {
  const _ChartFooter({
    this.cancel,
    required this.onSave,
    required this.saveLabel,
  });
  final VoidCallback? cancel, onSave;
  final String saveLabel;
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Row(
        children: [
          if (cancel != null) ...[
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: configuredColor(
                    context,
                    'var(--color-bg-card)',
                  ),
                  foregroundColor: configuredColor(
                    context,
                    'var(--color-text-2)',
                  ),
                  minimumSize: const Size(0, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: cancel,
                child: Text(AppScope.of(context).t('cancel')),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: onSave,
              child: Text(saveLabel),
            ),
          ),
        ],
      ),
    ),
  );
}

class ChartParameterSheet extends StatefulWidget {
  const ChartParameterSheet({
    super.key,
    required this.name,
    required this.settings,
  });
  final String name;
  final ChartSettings settings;
  @override
  State<ChartParameterSheet> createState() => _ChartParameterSheetState();
}

class _ChartParameterSheetState extends State<ChartParameterSheet> {
  late final bool _average = widget.name == 'MA' || widget.name == 'EMA';
  late final List<TextEditingController> _inputs =
      (_average
              ? widget.settings.averages[widget.name]!
              : widget.settings.values(widget.name))
          .map(
            (v) => TextEditingController(
              text: v.toString().replaceFirst(RegExp(r'\.0$'), ''),
            ),
          )
          .toList();
  late List<bool> _enabled = List.from(
    widget.settings.averageEnabled[widget.name] ??
        List.filled(_inputs.length, true),
  );
  String tr(String key) => AppScope.of(context).t(key);
  List<double> get _values =>
      _inputs.map((c) => double.tryParse(c.text) ?? double.nan).toList();
  bool get _valid =>
      validIndicatorParams(widget.name, _values) &&
      (!_average || _enabled.any((v) => v));
  @override
  void dispose() {
    for (final c in _inputs) {
      c.dispose();
    }
    super.dispose();
  }

  String label(int i) {
    const labels = <String, List<String>>{
      'SMA': ['period', 'weight'],
      'BOLL': ['period', 'deviation'],
      'SAR': [
        'initial_acceleration',
        'acceleration_step',
        'maximum_acceleration',
      ],
      'BBI': ['period', 'period', 'period', 'period'],
      'MACD': ['fast_period', 'slow_period', 'signal_period'],
      'KDJ': ['period', 'k_period', 'd_period'],
      'RSI': ['period', 'period', 'period'],
      'BIAS': ['period', 'period', 'period'],
      'DMI': ['period', 'smoothing_period'],
      'CR': [
        'period',
        'average_period',
        'average_period',
        'average_period',
        'average_period',
      ],
      'PSY': ['period', 'average_period'],
      'DMA': ['fast_period', 'slow_period', 'average_period'],
      'TRIX': ['period', 'average_period'],
      'WR': ['period', 'period', 'period'],
      'MTM': ['period', 'average_period'],
      'AO': ['fast_period', 'slow_period'],
      'ROC': ['period', 'average_period'],
    };
    if (_average) return '${widget.name}${i + 1}';
    final names = labels[widget.name] ?? ['period'];
    final name = names[i];
    final text = tr('chart_settings.$name');
    return names.where((v) => v == name).length > 1 ? '$text ${i + 1}' : text;
  }

  String? nextValue(int i, int direction) {
    if (_average && !_enabled[i] || _inputs[i].text.trim().isEmpty) return null;
    final value = double.tryParse(_inputs[i].text);
    if (value == null || !value.isFinite) return null;
    final decimal = widget.name == 'SAR' || widget.name == 'BOLL' && i == 1;
    final next = double.parse(
      (value + direction * (decimal ? .1 : 1)).toStringAsPrecision(15),
    );
    final values = List<double>.from(_values)..[i] = next;
    if (!validIndicatorParams(widget.name, values)) return null;
    return next.toString().replaceFirst(RegExp(r'\.0$'), '');
  }

  void step(int i, int direction) {
    final next = nextValue(i, direction);
    if (next != null) setState(() => _inputs[i].text = next);
  }

  void restore() {
    final values = _average
        ? <double>[5, 10, 20, 30, 60, 120]
        : indicatorDefaults[widget.name]!;
    setState(() {
      for (var i = 0; i < _inputs.length; i++) {
        _inputs[i].text = values[i].toString().replaceFirst(
          RegExp(r'\.0$'),
          '',
        );
      }
      if (_average) _enabled = [true, true, true, false, false, false];
    });
  }

  void save() {
    if (!_valid) return;
    final value = widget.settings.copy();
    if (_average) {
      value.averages[widget.name] = _values;
      value.averageEnabled[widget.name] = List.from(_enabled);
    } else {
      value.params[widget.name] = _values;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    final active = [
      for (var i = 0; i < _inputs.length; i++)
        if (!_average || _enabled[i]) _inputs[i].text,
    ];
    final hint = _average
        ? 'chart_settings.average_hint'
        : widget.name == 'MACD'
        ? 'chart_settings.macd_params_hint'
        : 'chart_settings.params_hint';
    final preview = AppScope.of(context).t(
      _average
          ? 'chart_settings.average_preview'
          : 'chart_settings.chart_preview',
      args: {
        'name': widget.name,
        'count': active.length,
        'lines': active
            .map((v) => '${widget.name}($v)')
            .join(tr('chart_settings.help_list_separator')),
        'params': active.join(','),
      },
    );
    return Scaffold(
      backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
      appBar: AppBar(
        toolbarHeight: 54,
        centerTitle: true,
        backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
        title: Text(
          AppScope.of(
            context,
          ).t('chart_settings.parameter_title', args: {'name': widget.name}),
        ),
        actions: [
          TextButton(
            onPressed: restore,
            child: Text(tr('chart_settings.restore_defaults')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            tr(hint),
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: configuredColor(context, 'var(--color-text-2)'),
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < _inputs.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: configuredColor(context, 'var(--color-bg-card)'),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  if (_average)
                    SizedBox(
                      width: 24,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 44,
                        ),
                        iconSize: 18,
                        onPressed: () {
                          if (_enabled[i] &&
                              _enabled.where((v) => v).length == 1) {
                            showMessage(
                              context,
                              tr('chart_settings.minimum_one_average'),
                            );
                            return;
                          }
                          setState(() => _enabled[i] = !_enabled[i]);
                        },
                        icon: Icon(
                          _enabled[i]
                              ? Icons.check_circle
                              : Icons.circle_outlined,
                          color: configuredColor(
                            context,
                            _enabled[i]
                                ? 'var(--color-theme)'
                                : 'var(--color-text-3)',
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      label(i),
                      style: TextStyle(
                        fontSize: _average ? 14 : 15,
                        color: _average && !_enabled[i]
                            ? configuredColor(context, 'var(--color-text-3)')
                            : null,
                      ),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('indicator-decrease-$i'),
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 44,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: nextValue(i, -1) == null
                        ? null
                        : () => step(i, -1),
                    icon: const Icon(Icons.remove_circle_outline, size: 16),
                  ),
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: TextField(
                      key: ValueKey('indicator-param-$i'),
                      enabled: !_average || _enabled[i],
                      controller: _inputs[i],
                      keyboardType: TextInputType.numberWithOptions(
                        decimal:
                            widget.name == 'SAR' ||
                            widget.name == 'BOLL' && i == 1,
                      ),
                      textAlign: TextAlign.center,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontSize: 16),
                      decoration: InputDecoration(
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 10,
                        ),
                        filled: true,
                        fillColor: _average && !_enabled[i]
                            ? Colors.transparent
                            : configuredColor(
                                context,
                                'var(--color-bg-card-2)',
                              ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('indicator-increase-$i'),
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 44,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: nextValue(i, 1) == null
                        ? null
                        : () => step(i, 1),
                    icon: const Icon(Icons.add_circle_outline, size: 16),
                  ),
                ],
              ),
            ),
          if (!_valid)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                tr('chart_settings.invalid_parameters'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          Text(
            preview,
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: configuredColor(context, 'var(--color-text-2)'),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            tr(
              _average
                  ? 'chart_settings.average_input_hint'
                  : widget.name == 'MACD'
                  ? 'chart_settings.macd_values_hint'
                  : 'chart_settings.descriptions.${widget.name}',
            ),
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: configuredColor(context, 'var(--color-text-2)'),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _ChartFooter(
        onSave: _valid ? save : null,
        saveLabel: tr('Market2.chart_settings_save_config'),
      ),
    );
  }
}

class AdvancedChartPainter extends CustomPainter {
  AdvancedChartPainter({
    required this.bars,
    required this.view,
    required this.settings,
    required this.main,
    required this.sub,
    required this.digits,
    required this.tick,
    required this.period,
    required this.timezone,
    required this.up,
    required this.down,
    required this.text,
    required this.scenes,
    this.selected,
    this.crosshair,
    this.priceChange = 0,
    IndicatorRows? mainRows,
    IndicatorRows? subRows,
  }) : _mainRows = mainRows,
       _subRows = subRows;
  final List<MarketBar> bars;
  final ChartProjection view;
  final ChartSettings settings;
  final IndicatorRows? _mainRows, _subRows;
  final String main, sub, period;
  final int timezone;
  final double priceChange;
  Color get areaTone => priceChange >= 0 ? up : down;
  final int digits;
  final bool tick;
  final Color up, down, text;
  final List<DrawingScene> scenes;
  final String? selected;
  final Offset? crosshair;
  static const colors = [
    Color(0xffffa726),
    Color(0xffa978ed),
    Color(0xff2d7aff),
    Color(0xff009e8a),
    Color(0xffef5da8),
    Color(0xffa1acbc),
  ];
  void label(
    Canvas c,
    String value,
    Offset point, {
    Color? color,
    double font = 10,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(fontSize: font, color: color ?? text),
      ),
      textDirection: TextDirection.ltr,
    );
    try {
      painter.layout(maxWidth: math.max(1, view.size.width + 60));
      painter.paint(c, point);
    } finally {
      painter.dispose();
    }
  }

  String fixed(double value) => value.toStringAsFixed(digits.clamp(0, 10));
  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) {
      label(canvas, '--', Offset(size.width / 2, size.height / 2));
      return;
    }
    final start = view.start,
        end = math.min(bars.length, start + view.count),
        width = view.size.width,
        height = view.size.height,
        step = width / view.count;
    final mainRows = tick
        ? const <Map<String, double>>[]
        : _mainRows ??
              calculateChartIndicator(main, bars, settings.values(main));
    final grid = Paint()
      ..color = text.withValues(alpha: .13)
      ..strokeWidth = .5;
    for (var row = 0; row <= 4; row++) {
      final y = height * row / 4;
      if (settings.grid) canvas.drawLine(Offset(0, y), Offset(width, y), grid);
      label(
        canvas,
        fixed(view.maxPrice - (view.maxPrice - view.minPrice) * row / 4),
        Offset(width + 4, y - 5),
      );
    }
    if (settings.grid) {
      for (var col = 0; col <= 4; col++) {
        canvas.drawLine(
          Offset(width * col / 4, 0),
          Offset(width * col / 4, height),
          grid,
        );
      }
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, width, height));
    if (tick || settings.style == 'area') {
      final path = Path();
      for (var i = start; i < end; i++) {
        final point = Offset(view.x(i.toDouble()), view.y(bars[i].close));
        if (i == start) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
      }
      final area = Path.from(path)
        ..lineTo(view.x((end - 1).toDouble()), height)
        ..lineTo(view.x(start.toDouble()), height)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              areaTone.withValues(alpha: 0),
              areaTone.withValues(alpha: .7),
            ],
          ).createShader(Rect.fromLTWH(0, 0, width, height)),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = areaTone
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    } else {
      for (var i = start; i < end; i++) {
        final b = bars[i],
            x = view.x(i.toDouble()),
            rising = b.close >= b.open,
            paint = Paint()
              ..color = (rising ? up : down)
              ..strokeWidth = 1;
        if (settings.style == 'ohlc') {
          canvas.drawLine(
            Offset(x, view.y(b.high)),
            Offset(x, view.y(b.low)),
            paint,
          );
          canvas.drawLine(
            Offset(x - step * .28, view.y(b.open)),
            Offset(x, view.y(b.open)),
            paint,
          );
          canvas.drawLine(
            Offset(x, view.y(b.close)),
            Offset(x + step * .28, view.y(b.close)),
            paint,
          );
        } else {
          canvas.drawLine(
            Offset(x, view.y(b.high)),
            Offset(x, view.y(b.low)),
            paint,
          );
          final hollow =
              settings.style == 'candle_stroke' ||
              settings.style == 'candle_up_stroke' && rising ||
              settings.style == 'candle_down_stroke' && !rising;
          paint.style = hollow ? PaintingStyle.stroke : PaintingStyle.fill;
          canvas.drawRect(
            Rect.fromLTRB(
              x - step * .3,
              view.y(math.max(b.open, b.close)),
              x + step * .3,
              math.max(
                view.y(math.min(b.open, b.close)),
                view.y(math.max(b.open, b.close)) + 1,
              ),
            ),
            paint,
          );
        }
      }
    }
    void series(
      IndicatorRows rows,
      double Function(double) y, {
      bool secondary = false,
    }) {
      final keys = <String>{
        for (var i = start; i < end; i++) ...rows[i].keys,
      }.toList();
      for (var k = 0; k < keys.length; k++) {
        final key = keys[k],
            isBar =
                secondary && ((sub == 'MACD' && key == 'macd') || sub == 'AO');
        final path = Path();
        var begun = false;
        for (var i = start; i < end; i++) {
          final value = rows[i][key];
          if (value == null || !value.isFinite) {
            begun = false;
            continue;
          }
          final x = view.x(i.toDouble()), yy = y(value);
          if (isBar) {
            canvas.drawRect(
              Rect.fromLTRB(
                x - step * .28,
                math.min(y(0), yy),
                x + step * .28,
                math.max(y(0), yy) + .5,
              ),
              Paint()..color = (value >= 0 ? up : down),
            );
          } else if (main == 'SAR' && !secondary) {
            canvas.drawCircle(
              Offset(x, yy),
              2,
              Paint()..color = colors[k % colors.length],
            );
          } else {
            if (!begun) {
              path.moveTo(x, yy);
              begun = true;
            } else {
              path.lineTo(x, yy);
            }
          }
        }
        if (!isBar) {
          canvas.drawPath(
            path,
            Paint()
              ..color = colors[k % colors.length]
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.1,
          );
        }
      }
    }

    if (!tick) series(mainRows, view.y);
    if (settings.priceMark) {
      final last = bars.last, y = view.y(last.close);
      final paint = Paint()
        ..color = last.close >= last.open ? up : down
        ..strokeWidth = .7;
      for (var x = 0.0; x < width; x += 6) {
        canvas.drawLine(Offset(x, y), Offset(math.min(width, x + 3), y), paint);
      }
    }
    for (final scene in scenes) {
      final color = Color(scene.drawing.color);
      for (final stroke in scene.strokes) {
        if (stroke.points.isEmpty) continue;
        final path = Path()..addPolygon(stroke.points, stroke.closed);
        if (stroke.fill > 0) {
          canvas.drawPath(
            path,
            Paint()..color = color.withValues(alpha: color.a * stroke.fill),
          );
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = scene.drawing.id == selected ? 1.8 : 1.2,
        );
      }
      for (final item in scene.labels) {
        label(canvas, item.text, item.point, color: color, font: 11);
      }
      if (scene.drawing.id == selected || scene.drawing.id == 'draft') {
        for (final anchor in scene.anchors) {
          canvas.drawCircle(anchor, 5, Paint()..color = color);
          canvas.drawCircle(anchor, 3, Paint()..color = Colors.white);
        }
      }
    }
    canvas.restore();
    final last = bars.last;
    if (settings.priceMark) {
      final y = view.y(last.close);
      if (y >= 0 && y < height) {
        final color = last.close >= last.open ? up : down;
        canvas.drawRect(
          Rect.fromLTWH(width, y - 8, 62, 16),
          Paint()..color = color,
        );
        label(
          canvas,
          fixed(last.close),
          Offset(width + 3, y - 6),
          color: Colors.white,
        );
      }
    }
    if (sub.isNotEmpty) {
      final subRows =
          _subRows ?? calculateChartIndicator(sub, bars, settings.values(sub));
      final subTop = height + 20.0,
          subHeight = math.max(10.0, size.height - subTop - 22);
      final values = [
        for (var i = start; i < end; i++) ...subRows[i].values,
      ].where((v) => v.isFinite).toList();
      var low = values.isEmpty ? -1.0 : values.reduce(math.min),
          high = values.isEmpty ? 1.0 : values.reduce(math.max);
      if (sub == 'MACD' || sub == 'AO') {
        low = math.min(0, low);
        high = math.max(0, high);
      }
      final pad = math.max((high - low) * .08, .0000001);
      low -= pad;
      high += pad;
      double subY(double value) =>
          subTop + (high - value) / (high - low) * subHeight;
      canvas.drawLine(Offset(0, subTop), Offset(size.width, subTop), grid);
      label(
        canvas,
        '$sub (${settings.values(sub).join(',')})',
        Offset(4, subTop + 2),
        color: colors[0],
      );
      label(canvas, high.toStringAsFixed(2), Offset(width + 4, subTop + 2));
      label(
        canvas,
        low.toStringAsFixed(2),
        Offset(width + 4, subTop + subHeight - 10),
      );
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, subTop, width, subHeight));
      series(subRows, subY, secondary: true);
      canvas.restore();
    }
    if (!tick) {
      final entries = mainRows[end - 1].entries.toList();
      var x = 4.0;
      for (var i = 0; i < entries.length; i++) {
        final entry = entries[i],
            title = '${entry.key.toUpperCase()}:${fixed(entry.value)}  ';
        label(
          canvas,
          title,
          Offset(x, 2),
          color: colors[i % colors.length],
          font: 9,
        );
        x += title.length * 5;
        if (x > width - 55) break;
      }
    }
    var axisLabelEnd = -4.0;
    for (var j = 0; j <= 3; j++) {
      final i = (start + (end - start - 1) * j / 3).round().clamp(
            0,
            bars.length - 1,
          ),
          value = formatChartAxisTime(
            bars[i].time,
            period: period,
            offsetHours: timezone,
          );
      final axisLabel = TextPainter(
        text: TextSpan(
          text: value,
          style: TextStyle(fontSize: 9, color: text),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: width);
      final left = (width * j / 3 - axisLabel.width / 2)
          .clamp(0.0, math.max(0.0, width - axisLabel.width))
          .toDouble();
      if (left >= axisLabelEnd + 4) {
        axisLabel.paint(canvas, Offset(left, size.height - 13));
        axisLabelEnd = left + axisLabel.width;
      }
      axisLabel.dispose();
    }
    // Extremes use the visible candle's exact high/low, never an inferred quote.
    final shown = bars.sublist(start, end),
        hi = shown.reduce((a, b) => a.high > b.high ? a : b),
        lo = shown.reduce((a, b) => a.low < b.low ? a : b);
    for (final pair in [(hi, hi.high), (lo, lo.low)]) {
      final i = bars.indexOf(pair.$1),
          x = view.x(i.toDouble()),
          y = view.y(pair.$2);
      label(
        canvas,
        fixed(pair.$2),
        Offset((x + 4).clamp(0, math.max(0, width - 80)), y - 12),
        font: 9,
      );
    }
    if (crosshair != null && crosshair!.dx < width) {
      final i = view.index(crosshair!.dx).round().clamp(start, end - 1),
          x = view.x(i.toDouble()),
          y = crosshair!.dy.clamp(0.0, height);
      final paint = Paint()
        ..color = text.withValues(alpha: .6)
        ..strokeWidth = .6;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height - 20), paint);
      canvas.drawLine(Offset(0, y), Offset(width, y), paint);
      label(canvas, fixed(view.price(y)), Offset(width + 3, y - 5));
    }
  }

  @override
  bool shouldRepaint(covariant AdvancedChartPainter old) => true;
}

String formatChartAxisTime(
  int utcTime, {
  required String period,
  required int offsetHours,
}) {
  final date = DateTime.fromMillisecondsSinceEpoch(
    utcBarTime(utcTime),
    isUtc: true,
  ).add(Duration(hours: offsetHours));
  String two(int v) => v.toString().padLeft(2, '0');
  final day = '${date.year}-${two(date.month)}-${two(date.day)}';
  return ['1D', '1W', '1MO'].contains(period)
      ? day
      : '${two(date.month)}/${two(date.day)} ${two(date.hour)}:${two(date.minute)}';
}
