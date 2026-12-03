double? _number(dynamic value) =>
    value is num ? value.toDouble() : double.tryParse('$value');

/// 详情报价与绘图工作台使用同一来源的涨跌额文本。
String formatChartQuoteChange({
  required bool gts2,
  required Object? change,
  required Object? price,
  required Object? previous,
  required int digits,
}) {
  if (gts2) {
    final value = _number(change);
    if (value == null || !value.isFinite) return '--';
    final text = '$change'.trim();
    return '${value > 0 && !text.startsWith('+') ? '+' : ''}$text';
  }
  final current = _number(price), close = _number(previous);
  if (current == null || close == null) return '--';
  final delta = current - close;
  if (!delta.isFinite) return '--';
  final fixed = delta.toStringAsFixed(digits == 0 ? 3 : digits.clamp(0, 20));
  final text = fixed.contains('.')
      ? fixed.replaceFirst(RegExp(r'\.?0+$'), '')
      : fixed;
  return '${delta > 0 ? '+' : ''}$text';
}

class MarketBar {
  const MarketBar(
    this.time,
    this.open,
    this.high,
    this.low,
    this.close,
    this.volume, {
    this.version,
  });
  final int time;
  final BigInt? version;
  final double open, high, low, close, volume;
  static MarketBar? fromMap(Map<String, dynamic> item, {bool gts = false}) {
    final o = _number(item[gts ? 'o' : 'open']),
        h = _number(item[gts ? 'h' : 'high']),
        l = _number(item[gts ? 'l' : 'low']),
        c = _number(item[gts ? 'c' : 'close']),
        t = _number(item[gts ? 't' : 'timestamp']);
    if (o == null ||
        h == null ||
        l == null ||
        c == null ||
        t == null ||
        t <= 0 ||
        ![o, h, l, c, t].every((e) => e.isFinite)) {
      return null;
    }
    return MarketBar(
      t.toInt(),
      o,
      h,
      l,
      c,
      _number(item[gts ? 'v' : 'volume']) ?? 0,
      version: BigInt.tryParse('${item['version']}'),
    );
  }
}
