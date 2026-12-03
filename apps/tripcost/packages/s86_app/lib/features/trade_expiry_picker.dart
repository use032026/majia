import 'dart:math' as math;
import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import '../core/app_scope.dart';
import '../widgets/s86_widgets.dart';

/// 以 UTC 容器保存用户时区的日历日，避免设备时区或夏令时影响滚轮。
DateTime pendingTradeCalendarDate(int timestampMs, int offsetHours) {
  final shown = DateTime.fromMillisecondsSinceEpoch(
    timestampMs,
    isUtc: true,
  ).add(Duration(hours: offsetHours));
  return DateTime.utc(shown.year, shown.month, shown.day);
}

DateTime pendingTradeDefaultDate(int nowMs, int offsetHours) =>
    pendingTradeCalendarDate(nowMs, offsetHours).add(const Duration(days: 7));

int pendingTradeDateEndMs(DateTime date, int offsetHours) => DateTime.utc(
  date.year,
  date.month,
  date.day,
  23,
  59,
  59,
).subtract(Duration(hours: offsetHours)).millisecondsSinceEpoch;

String pendingTradeDateLabel(DateTime date) =>
    '${date.year}-${_twoDigits(date.month)}-${_twoDigits(date.day)}';

String _twoDigits(int value) => value.toString().padLeft(2, '0');

String pendingTradePresetLabel(String preset) =>
    preset == 'day' ? 'current_day' : 'same_week';

/// H5 两种入口共用行布局，区分日期三角和预设下拉箭头。
class PendingTradeExpiryField extends StatefulWidget {
  const PendingTradeExpiryField({
    super.key,
    required this.value,
    required this.onOpen,
    this.preset = false,
    this.labelColor,
    this.valueWeight,
  });

  final String value;
  final Future<void> Function()? onOpen;
  final bool preset;
  final Color? labelColor;
  final FontWeight? valueWeight;

  @override
  State<PendingTradeExpiryField> createState() =>
      _PendingTradeExpiryFieldState();
}

class _PendingTradeExpiryFieldState extends State<PendingTradeExpiryField> {
  bool _open = false;

  Future<void> _show() async {
    final open = widget.onOpen;
    if (_open || open == null) return;
    setState(() => _open = true);
    try {
      await open();
    } finally {
      if (mounted) setState(() => _open = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final foreground = configuredColor(context, 'var(--color-text)');
    final label = AppScope.of(context).t('select_validity_period');
    final labelStyle = TextStyle(
      color: widget.labelColor ?? foreground,
      fontSize: 14,
      height: (widget.labelColor == null ? 20 : 19.5) / 14,
      letterSpacing: 0,
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: Text(label, style: labelStyle)),
        Flexible(
          flex: 2,
          child: Align(
            alignment: Alignment.centerRight,
            child: Semantics(
              label: label,
              expanded: _open,
              child: InkWell(
                onTap: widget.onOpen == null ? null : _show,
                child: Container(
                  constraints: BoxConstraints(minWidth: widget.preset ? 74 : 0),
                  padding: EdgeInsetsDirectional.fromSTEB(
                    widget.valueWeight == null ? 0 : 16,
                    10,
                    !widget.preset && widget.valueWeight == null ? 16 : 0,
                    10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.end,
                    spacing: widget.preset ? 6 : 5,
                    children: [
                      Flexible(
                        child: Text(
                          widget.value,
                          textAlign: TextAlign.end,
                          style: labelStyle.copyWith(
                            color: foreground,
                            fontWeight: widget.valueWeight,
                          ),
                        ),
                      ),
                      AnimatedRotation(
                        turns: widget.preset
                            ? (_open ? .5 : 0)
                            : (_open ? -.25 : .25),
                        duration: widget.preset
                            ? const Duration(milliseconds: 200)
                            : Duration.zero,
                        child: Icon(
                          widget.preset
                              ? Icons.keyboard_arrow_down
                              : Icons.play_arrow,
                          size: 12,
                          color: widget.preset
                              ? configuredColor(context, 'var(--color-text-2)')
                              : const Color(0xff8b8c8e),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Future<DateTime?> showPendingTradeCalendar(
  BuildContext context, {
  required DateTime initialDate,
  required int currentYear,
}) {
  final minYear = currentYear - 10, maxYear = currentYear + 10;
  final first = DateTime.utc(minYear), last = DateTime.utc(maxYear, 12, 31);
  final initial = initialDate.isBefore(first)
      ? first
      : initialDate.isAfter(last)
      ? last
      : initialDate;
  return showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
    backgroundColor: configuredColor(context, 'var(--color-popup-bg)'),
    constraints: const BoxConstraints(maxWidth: 600),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (_) => _PendingTradeCalendar(
      initial: initial,
      minYear: minYear,
      maxYear: maxYear,
    ),
  );
}

class _PendingTradeCalendar extends StatefulWidget {
  const _PendingTradeCalendar({
    required this.initial,
    required this.minYear,
    required this.maxYear,
  });

  final DateTime initial;
  final int minYear, maxYear;

  @override
  State<_PendingTradeCalendar> createState() => _PendingTradeCalendarState();
}

class _PendingTradeCalendarState extends State<_PendingTradeCalendar> {
  static const _itemHeight = 44.0;
  late int _year = widget.initial.year;
  late int _month = widget.initial.month;
  late int _day = widget.initial.day;

  int get _days => DateUtils.getDaysInMonth(_year, _month);

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    final border = configuredColor(context, 'var(--color-border)');
    final background = configuredColor(context, 'var(--color-popup-bg)');
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mask = dark ? Colors.black : background;
    final outerMask = mask.withValues(alpha: dark ? .6 : .9);
    final innerMask = mask.withValues(alpha: dark ? .1 : .4);
    final extent = math.min(
      _itemHeight * 6,
      math.max(
        0.0,
        MediaQuery.sizeOf(context).height * .8 -
            _itemHeight -
            MediaQuery.paddingOf(context).bottom,
      ),
    );

    Widget action(String key, Color color, VoidCallback tap) => TextButton(
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(48, _itemHeight),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(
          fontFamily: 'packages/s86_app/SourceHanSansCN',
          fontSize: 14,
          fontWeight: FontWeight.w400,
        ),
      ),
      onPressed: tap,
      child: Text(t(key)),
    );

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: _itemHeight,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                action(
                  'cancel',
                  configuredColor(context, 'var(--color-text-2)'),
                  () => Navigator.pop(context),
                ),
                action(
                  'confirm',
                  configuredColor(context, 'var(--color-theme)'),
                  () =>
                      Navigator.pop(context, DateTime.utc(_year, _month, _day)),
                ),
              ],
            ),
          ),
          SizedBox(
            key: const ValueKey('trade-expiry-calendar'),
            height: extent,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Row(
                  children: [
                    _PendingDateWheel(
                      key: const ValueKey('trade-expiry-year'),
                      first: widget.minYear,
                      count: widget.maxYear - widget.minYear + 1,
                      initial: _year,
                      onChanged: (year) => setState(() {
                        _year = year;
                        _day = math.min(_day, _days);
                      }),
                    ),
                    _PendingDateWheel(
                      key: const ValueKey('trade-expiry-month'),
                      first: 1,
                      count: 12,
                      initial: _month,
                      onChanged: (month) => setState(() {
                        _month = month;
                        _day = math.min(_day, _days);
                      }),
                    ),
                    _PendingDateWheel(
                      key: ValueKey(('trade-expiry-day', _days)),
                      first: 1,
                      count: _days,
                      initial: _day,
                      onChanged: (day) => setState(() => _day = day),
                    ),
                  ],
                ),
                if (extent > _itemHeight)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              outerMask,
                              innerMask,
                              innerMask.withValues(alpha: 0),
                              innerMask.withValues(alpha: 0),
                              innerMask,
                              outerMask,
                            ],
                            stops: [
                              0,
                              .5 - _itemHeight / 2 / extent,
                              .5 - _itemHeight / 2 / extent,
                              .5 + _itemHeight / 2 / extent,
                              .5 + _itemHeight / 2 / extent,
                              1,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                IgnorePointer(
                  child: Container(
                    height: _itemHeight,
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      border: Border.symmetric(
                        horizontal: BorderSide(color: border, width: .5),
                      ),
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
}

class _PendingDateWheel extends StatefulWidget {
  const _PendingDateWheel({
    super.key,
    required this.first,
    required this.count,
    required this.initial,
    required this.onChanged,
  });

  final int first, count, initial;
  final ValueChanged<int> onChanged;

  @override
  State<_PendingDateWheel> createState() => _PendingDateWheelState();
}

class _PendingDateWheelState extends State<_PendingDateWheel> {
  late final _scroll = FixedExtentScrollController(
    initialItem: widget.initial - widget.first,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Expanded(
    child: CupertinoPicker(
      itemExtent: _PendingTradeCalendarState._itemHeight,
      scrollController: _scroll,
      diameterRatio: 100,
      squeeze: 1,
      selectionOverlay: null,
      onSelectedItemChanged: (index) => widget.onChanged(widget.first + index),
      children: [
        for (var i = 0; i < widget.count; i++)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _scroll.animateToItem(
              i,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
            ),
            child: Center(
              child: Text(
                _twoDigits(widget.first + i),
                style: TextStyle(
                  color: configuredColor(context, 'var(--color-text)'),
                  fontFamily: 'packages/s86_app/SourceHanSansCN',
                  fontSize: 16,
                  letterSpacing: 0,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

Future<String?> showPendingTradePreset(BuildContext context, String selected) {
  final t = AppScope.of(context).t;
  final background = configuredColor(context, 'var(--color-bg)');
  final border = configuredColor(context, 'var(--color-border)');
  final foreground = configuredColor(context, 'var(--color-text)');
  final brand = configuredColor(context, 'var(--color-theme)');
  return showModalBottomSheet<String>(
    context: context,
    barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
    backgroundColor: background,
    constraints: const BoxConstraints(maxWidth: 600),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheet) => SafeArea(
      top: false,
      child: Column(
        key: const ValueKey('trade-expiry-presets'),
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 54,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 48),
                  child: Text(
                    t('select_validity_period'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: foreground,
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    onPressed: () => Navigator.pop(sheet),
                    tooltip: t('close'),
                    icon: Icon(
                      Icons.close,
                      size: 20,
                      color: configuredColor(context, 'var(--color-text-3)'),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Divider(height: 1, thickness: 1, color: border),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: Column(
              children: [
                for (final preset in ['day', 'week'])
                  Semantics(
                    checked: selected == preset,
                    inMutuallyExclusiveGroup: true,
                    child: Material(
                      color: selected == preset
                          ? const Color(0x142d7aff)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => Navigator.pop(sheet, preset),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 54),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    t(pendingTradePresetLabel(preset)),
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: selected == preset
                                          ? brand
                                          : foreground,
                                    ),
                                  ),
                                ),
                                if (selected == preset)
                                  SizedBox(
                                    width: 20,
                                    child: Icon(
                                      Icons.check,
                                      size: 18,
                                      color: brand,
                                    ),
                                  ),
                              ],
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
      ),
    ),
  );
}
