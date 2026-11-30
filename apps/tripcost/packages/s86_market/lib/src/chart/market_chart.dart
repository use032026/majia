import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show listEquals;

@immutable
class MarketCandle {
  const MarketCandle({
    required this.time,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
  });

  final DateTime time;
  final double open;
  final double high;
  final double low;
  final double close;

  bool get _isValid =>
      open.isFinite &&
      high.isFinite &&
      low.isFinite &&
      close.isFinite &&
      low <= math.min(open, close) &&
      high >= math.max(open, close);
}

class MarketChart extends StatefulWidget {
  const MarketChart({super.key, required this.candles, this.priceDigits = 4})
    : assert(priceDigits >= 0 && priceDigits <= 20);

  final List<MarketCandle> candles;
  final int priceDigits;

  @override
  State<MarketChart> createState() => _MarketChartState();
}

class _MarketChartState extends State<MarketChart> {
  late List<MarketCandle> _candles;
  int? _selectedTimeMicros;

  @override
  void initState() {
    super.initState();
    _readCandles();
  }

  @override
  void didUpdateWidget(covariant MarketChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    _readCandles();
  }

  void _readCandles() {
    final candlesByTime = <int, MarketCandle>{
      for (final candle in widget.candles)
        if (candle._isValid) candle.time.microsecondsSinceEpoch: candle,
    };
    _candles = candlesByTime.values.toList()
      ..sort((first, second) => first.time.compareTo(second.time));
  }

  void _select(int index) {
    final timeMicros = _candles[index].time.microsecondsSinceEpoch;
    if (_selectedTimeMicros == timeMicros) return;
    setState(() => _selectedTimeMicros = timeMicros);
  }

  @override
  Widget build(BuildContext context) {
    final chinese = Localizations.maybeLocaleOf(context)?.languageCode != 'en';
    if (_candles.isEmpty) {
      return SizedBox(
        height: 176,
        child: Center(child: Text(chinese ? '暂无 K 线数据' : 'No candle data')),
      );
    }
    final activeIndex = _candles.indexWhere(
      (candle) => candle.time.microsecondsSinceEpoch == _selectedTimeMicros,
    );
    final index = activeIndex < 0 ? _candles.length - 1 : activeIndex;
    final candle = _candles[index];
    final time = _timeLabel(candle.time);
    final digits = widget.priceDigits;
    final prices = _priceLabels(candle, chinese, digits);
    final textColor = CupertinoColors.secondaryLabel.resolveFrom(context);
    final caption = TextStyle(fontSize: 12, color: textColor);
    final hasEarlier = index > 0;
    final hasLater = index < _candles.length - 1;
    String semanticsValueFor(int index) {
      final candle = _candles[index];
      final prices = _priceLabels(candle, chinese, digits);
      return '${_timeLabel(candle.time)}, ${prices.join(', ')}';
    }

    return Semantics(
      container: true,
      label: chinese ? 'K 线图' : 'Candlestick chart',
      value: '$time, ${prices.join(', ')}',
      decreasedValue: hasEarlier ? semanticsValueFor(index - 1) : null,
      increasedValue: hasLater ? semanticsValueFor(index + 1) : null,
      onDecrease: hasEarlier ? () => _select(index - 1) : null,
      onIncrease: hasLater ? () => _select(index + 1) : null,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(time, style: caption),
            const SizedBox(height: 4),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final price in prices) Text(price, style: caption),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 176,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.hasBoundedWidth
                      ? constraints.maxWidth
                      : 320.0;
                  final plotWidth = _plotWidth(width);
                  void selectAt(double x) {
                    if (plotWidth <= 0) return;
                    final index = (x / plotWidth * _candles.length).floor();
                    _select(math.max(0, math.min(index, _candles.length - 1)));
                  }

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) => selectAt(details.localPosition.dx),
                    onHorizontalDragStart: (details) =>
                        selectAt(details.localPosition.dx),
                    onHorizontalDragUpdate: (details) =>
                        selectAt(details.localPosition.dx),
                    child: CustomPaint(
                      size: Size(width, constraints.maxHeight),
                      painter: _CandlePainter(
                        candles: _candles,
                        index: index,
                        priceDigits: widget.priceDigits,
                        textColor: textColor,
                        textDirection: Directionality.of(context),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<String> _priceLabels(MarketCandle candle, bool chinese, int digits) => [
  '${chinese ? '开' : 'Open'} ${candle.open.toStringAsFixed(digits)}',
  '${chinese ? '高' : 'High'} ${candle.high.toStringAsFixed(digits)}',
  '${chinese ? '低' : 'Low'} ${candle.low.toStringAsFixed(digits)}',
  '${chinese ? '收' : 'Close'} ${candle.close.toStringAsFixed(digits)}',
];

String _timeLabel(DateTime value) {
  final time = value.toUtc();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)} UTC';
}

double _plotWidth(double width) => math.max(0.0, width - 64);

// The grid, padded price range, and wick/body geometry follow the S86
// AdvancedChartPainter and chart projection in advanced_market_chart.dart.
class _CandlePainter extends CustomPainter {
  const _CandlePainter({
    required this.candles,
    required this.index,
    required this.priceDigits,
    required this.textColor,
    required this.textDirection,
  });

  final List<MarketCandle> candles;
  final int index;
  final int priceDigits;
  final Color textColor;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final width = _plotWidth(size.width);
    if (width <= 0 || size.height <= 0) return;
    final height = size.height;
    var high = candles.first.high;
    var low = candles.first.low;
    for (final candle in candles) {
      high = math.max(high, candle.high);
      low = math.min(low, candle.low);
    }
    final pad = math.max(
      math.max((high - low) * .12, high.abs() * .0001),
      1e-8,
    );
    high += pad;
    low -= pad;
    final range = high - low;
    final step = width / candles.length;
    double y(double price) => (high - price) / range * height;
    double x(int index) => (index + .5) * step;

    final grid = Paint()
      ..color = textColor.withValues(alpha: .24)
      ..strokeWidth = .5;
    final axis = TextPainter(
      textDirection: textDirection,
      maxLines: 1,
      ellipsis: '…',
    );
    for (var division = 0; division <= 4; division++) {
      final ratio = division / 4;
      final gridY = height * ratio;
      final gridX = width * ratio;
      canvas.drawLine(Offset(0, gridY), Offset(width, gridY), grid);
      canvas.drawLine(Offset(gridX, 0), Offset(gridX, height), grid);
      axis.text = TextSpan(
        text: (high - range * ratio).toStringAsFixed(priceDigits),
        style: TextStyle(fontSize: 10, color: textColor),
      );
      axis.layout(maxWidth: size.width - width - 4);
      final top = math.max(
        0.0,
        math.min(gridY - axis.height / 2, height - axis.height),
      );
      axis.paint(canvas, Offset(width + 4, top));
    }
    axis.dispose();

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, width, height));
    final crosshair = Paint()
      ..color = textColor.withValues(alpha: .7)
      ..strokeWidth = .6;
    final selectedX = x(index);
    final selectedY = y(candles[index].close);
    canvas.drawLine(Offset(selectedX, 0), Offset(selectedX, height), crosshair);
    canvas.drawLine(Offset(0, selectedY), Offset(width, selectedY), crosshair);

    final paint = Paint()..strokeWidth = 1;
    for (final (index, candle) in candles.indexed) {
      final center = x(index);
      paint.color = candle.close >= candle.open
          ? const Color(0xff009e4a)
          : const Color(0xffea394c);
      canvas.drawLine(
        Offset(center, y(candle.high)),
        Offset(center, y(candle.low)),
        paint,
      );
      final top = y(math.max(candle.open, candle.close));
      final bottom = y(math.min(candle.open, candle.close));
      canvas.drawRect(
        Rect.fromLTRB(
          center - step * .3,
          top,
          center + step * .3,
          math.max(bottom, top + 1),
        ),
        paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CandlePainter oldDelegate) =>
      index != oldDelegate.index ||
      priceDigits != oldDelegate.priceDigits ||
      textColor != oldDelegate.textColor ||
      textDirection != oldDelegate.textDirection ||
      !listEquals(candles, oldDelegate.candles);
}
