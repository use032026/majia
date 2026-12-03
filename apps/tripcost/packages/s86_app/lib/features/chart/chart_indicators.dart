// Indicator calculations follow the H5 engine KLineChart 9.8.10 (Apache-2.0).
// https://github.com/klinecharts/KLineChart
import 'dart:math' as math;
import 'chart_models.dart';

const mainChartIndicators = ['MA', 'EMA', 'SMA', 'BOLL', 'SAR', 'BBI'];
const subChartIndicators = [
  'MACD',
  'KDJ',
  'RSI',
  'BIAS',
  'BRAR',
  'CCI',
  'DMI',
  'CR',
  'PSY',
  'DMA',
  'TRIX',
  'WR',
  'MTM',
  'AO',
  'ROC',
];
const indicatorDefaults = <String, List<double>>{
  'MA': [5, 10, 20],
  'EMA': [5, 10, 20],
  'SMA': [12, 2],
  'BOLL': [20, 2],
  'SAR': [2, 2, 20],
  'BBI': [3, 6, 12, 24],
  'MACD': [12, 26, 9],
  'KDJ': [9, 3, 3],
  'RSI': [6, 12, 24],
  'BIAS': [6, 12, 24],
  'BRAR': [26],
  'CCI': [20],
  'DMI': [14, 6],
  'CR': [26, 10, 20, 40, 60],
  'PSY': [12, 6],
  'DMA': [10, 50, 10],
  'TRIX': [12, 9],
  'WR': [6, 10, 14],
  'MTM': [12, 6],
  'AO': [5, 34],
  'ROC': [12, 6],
};
bool validIndicatorParams(String name, List<double> values) {
  final average = name == 'MA' || name == 'EMA';
  if (!indicatorDefaults.containsKey(name) ||
      (average
          ? values.isEmpty || values.length > 6
          : values.length != indicatorDefaults[name]!.length)) {
    return false;
  }
  for (var i = 0; i < values.length; i++) {
    final v = values[i], decimal = name == 'SAR' || (name == 'BOLL' && i == 1);
    if (!v.isFinite ||
        v <= 0 ||
        v > (average ? 120 : 1000) ||
        (!decimal && v != v.roundToDouble())) {
      return false;
    }
  }
  if (['MACD', 'DMA', 'AO'].contains(name) && values[0] >= values[1]) {
    return false;
  }
  if (name == 'SMA' && values[1] > values[0]) return false;
  if (name == 'SAR' &&
      (values[0] > values[2] || values[1] > values[2] || values[2] > 100)) {
    return false;
  }
  return true;
}

/// Missing warm-up values remain null. Every output aligns with the full history.
typedef IndicatorRows = List<Map<String, double>>;
IndicatorRows calculateChartIndicator(
  String name,
  List<MarketBar> bars, [
  List<double>? parameters,
]) {
  final p = parameters ?? indicatorDefaults[name];
  if (p == null || !validIndicatorParams(name, p)) {
    throw ArgumentError('Invalid $name parameters');
  }
  final rows = List.generate(bars.length, (_) => <String, double>{});
  if (bars.isEmpty) return rows;
  final c = bars.map((b) => b.close).toList();
  List<double?> ma(List<double?> values, int n) {
    final out = List<double?>.filled(values.length, null);
    var sum = 0.0, count = 0;
    for (var i = 0; i < values.length; i++) {
      if (values[i] != null) {
        sum += values[i]!;
        count++;
      }
      if (i >= n && values[i - n] != null) {
        sum -= values[i - n]!;
        count--;
      }
      if (i >= n - 1 && count == n) out[i] = sum / n;
    }
    return out;
  }

  List<double?> ema(List<double?> values, int n) {
    final out = List<double?>.filled(values.length, null);
    var sum = 0.0, count = 0;
    double? last;
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      if (v == null) continue;
      if (last == null) {
        sum += v;
        count++;
        if (count == n) last = sum / n;
      } else {
        last = (2 * v + (n - 1) * last) / (n + 1);
      }
      out[i] = last;
    }
    return out;
  }

  void put(String key, List<double?> values) {
    for (var i = 0; i < rows.length; i++) {
      final v = values[i];
      if (v != null && v.isFinite) rows[i][key] = v;
    }
  }

  List<double?> series(double? Function(int) fn) =>
      List.generate(bars.length, fn);
  double total(int i, int n, double Function(int) fn) {
    var s = 0.0;
    for (var j = i - n + 1; j <= i; j++) {
      s += fn(j);
    }
    return s;
  }

  final n = p[0].toInt();
  switch (name) {
    case 'MA':
    case 'EMA':
      for (var j = 0; j < p.length; j++) {
        put(
          '${name.toLowerCase()}${j + 1}',
          name == 'MA' ? ma(c, p[j].toInt()) : ema(c, p[j].toInt()),
        );
      }
      break;
    case 'SMA':
      var last = 0.0;
      for (var i = n - 1; i < bars.length; i++) {
        last = i == n - 1
            ? total(i, n, (j) => c[j]) / n
            : (c[i] * p[1] + last * (n - p[1] + 1)) / (n + 1);
        rows[i]['sma'] = last;
      }
      break;
    case 'BOLL':
      final mid = ma(c, n);
      for (var i = n - 1; i < bars.length; i++) {
        final m = mid[i]!;
        final sd = math.sqrt(
          total(i, n, (j) => math.pow(c[j] - m, 2).toDouble()) / n,
        );
        rows[i].addAll({'mid': m, 'up': m + p[1] * sd, 'dn': m - p[1] * sd});
      }
      break;
    case 'BBI':
      final ms = p.map((v) => ma(c, v.toInt())).toList();
      for (var i = p.reduce(math.max).toInt() - 1; i < bars.length; i++) {
        rows[i]['bbi'] = ms.fold(0.0, (a, v) => a + v[i]!) / 4;
      }
      break;
    case 'SAR':
      final start = p[0] / 100, step = p[1] / 100, maxAf = p[2] / 100;
      var af = start, ep = -100.0, sar = 0.0;
      var increasing = false;
      for (var i = 0; i < bars.length; i++) {
        final b = bars[i], prev = bars[math.max(1, i) - 1];
        if (increasing) {
          if (ep == -100 || ep < b.high) {
            ep = b.high;
            af = math.min(af + step, maxAf);
          }
          sar = sar + af * (ep - sar);
          if (sar > b.low) {
            sar = ep;
            af = start;
            ep = -100;
            increasing = false;
          } else {
            sar = math.min(sar, math.min(prev.low, b.low));
          }
        } else {
          if (ep == -100 || ep > b.low) {
            ep = b.low;
            af = math.min(af + step, maxAf);
          }
          sar = sar + af * (ep - sar);
          if (sar < b.high) {
            sar = ep;
            af = 0;
            ep = -100;
            increasing = true;
          } else {
            sar = math.max(sar, math.max(prev.high, b.high));
          }
        }
        rows[i]['sar'] = sar;
      }
      break;
    case 'MACD':
      final fast = ema(c, n), slow = ema(c, p[1].toInt());
      final dif = series(
            (i) =>
                fast[i] != null && slow[i] != null ? fast[i]! - slow[i]! : null,
          ),
          dea = ema(dif, p[2].toInt());
      put('dif', dif);
      put('dea', dea);
      put(
        'macd',
        series((i) => dea[i] != null ? (dif[i]! - dea[i]!) * 2 : null),
      );
      break;
    case 'KDJ':
      var k = 50.0, d = 50.0;
      for (var i = n - 1; i < bars.length; i++) {
        final range = bars.sublist(i - n + 1, i + 1),
            hi = range.map((b) => b.high).reduce(math.max),
            lo = range.map((b) => b.low).reduce(math.min);
        final rsv = (c[i] - lo) / (hi == lo ? 1 : hi - lo) * 100;
        k = ((p[1] - 1) * k + rsv) / p[1];
        d = ((p[2] - 1) * d + k) / p[2];
        rows[i].addAll({'k': k, 'd': d, 'j': 3 * k - 2 * d});
      }
      break;
    case 'RSI':
    case 'BIAS':
    case 'WR':
      for (var a = 0; a < p.length; a++) {
        final m = p[a].toInt(), av = ma(c, m);
        for (var i = m - 1; i < bars.length; i++) {
          double value;
          if (name == 'BIAS') {
            value = (c[i] - av[i]!) / av[i]! * 100;
          } else if (name == 'WR') {
            final range = bars.sublist(i - m + 1, i + 1),
                hi = range.map((b) => b.high).reduce(math.max),
                lo = range.map((b) => b.low).reduce(math.min);
            value = hi == lo ? 0 : (c[i] - hi) / (hi - lo) * 100;
          } else {
            var up = 0.0, down = 0.0;
            for (var j = i - m + 1; j <= i; j++) {
              final delta = c[j] - c[math.max(0, j - 1)];
              if (delta > 0) {
                up += delta;
              } else {
                down -= delta;
              }
            }
            value = down == 0 ? 0 : 100 - 100 / (1 + up / down);
          }
          if (value.isFinite) rows[i]['${name.toLowerCase()}${a + 1}'] = value;
        }
      }
      break;
    case 'BRAR':
      for (var i = n - 1; i < bars.length; i++) {
        final ho = total(i, n, (j) => bars[j].high - bars[j].open),
            ol = total(i, n, (j) => bars[j].open - bars[j].low),
            hcy = total(i, n, (j) => bars[j].high - c[math.max(0, j - 1)]),
            cyl = total(i, n, (j) => c[math.max(0, j - 1)] - bars[j].low);
        rows[i].addAll({
          'ar': ol == 0 ? 0 : ho / ol * 100,
          'br': cyl == 0 ? 0 : hcy / cyl * 100,
        });
      }
      break;
    case 'CCI':
      final tp = bars.map((b) => (b.high + b.low + b.close) / 3).toList(),
          avg = ma(bars.map((b) => (b.high + b.low + b.close) / 3).toList(), n);
      for (var i = n - 1; i < bars.length; i++) {
        final md = total(i, n, (j) => (tp[j] - avg[i]!).abs()) / n;
        rows[i]['cci'] = md == 0 ? 0 : (tp[i] - avg[i]!) / md / .015;
      }
      break;
    case 'DMI':
      var trSum = 0.0,
          hSum = 0.0,
          lSum = 0.0,
          mtr = 0.0,
          dmp = 0.0,
          dmm = 0.0,
          dxSum = 0.0,
          adx = 0.0;
      for (var i = 0; i < bars.length; i++) {
        final b = bars[i],
            prev = bars[math.max(0, i - 1)],
            tr = math.max(
              b.high - b.low,
              math.max((b.high - prev.close).abs(), (prev.close - b.low).abs()),
            ),
            hd = b.high - prev.high,
            ld = prev.low - b.low,
            h = hd > 0 && hd > ld ? hd : 0.0,
            l = ld > 0 && ld > hd ? ld : 0.0;
        trSum += tr;
        hSum += h;
        lSum += l;
        if (i >= n - 1) {
          if (i == n - 1) {
            mtr = trSum;
            dmp = hSum;
            dmm = lSum;
          } else {
            mtr = mtr - mtr / n + tr;
            dmp = dmp - dmp / n + h;
            dmm = dmm - dmm / n + l;
          }
          final pdi = mtr == 0 ? 0.0 : dmp * 100 / mtr,
              mdi = mtr == 0 ? 0.0 : dmm * 100 / mtr,
              dx = mdi + pdi == 0 ? 0.0 : (mdi - pdi).abs() / (mdi + pdi) * 100;
          rows[i].addAll({'pdi': pdi, 'mdi': mdi});
          dxSum += dx;
          if (i >= n * 2 - 2) {
            adx = i == n * 2 - 2 ? dxSum / n : (adx * (n - 1) + dx) / n;
            rows[i]['adx'] = adx;
            if (i >= n * 2 + p[1] - 3) {
              rows[i]['adxr'] =
                  ((rows[i - (p[1].toInt() - 1)]['adx'] ?? 0) + adx) / 2;
            }
          }
        }
      }
      break;
    case 'CR':
      final cr = series((i) {
        if (i < n - 1) return null;
        final prev = bars[math.max(0, i - 1)],
            mid = (prev.high + prev.close + prev.low + prev.open) / 4,
            den = math.max(0.0, mid - bars[i].low);
        return den == 0 ? 0 : math.max(0.0, bars[i].high - mid) / den * 100;
      });
      put('cr', cr);
      for (var j = 1; j < p.length; j++) {
        final m = p[j].toInt(), av = ma(cr, m), shift = (m / 2.5 + 1).ceil();
        put('ma$j', series((i) => i >= shift ? av[i - shift] : null));
      }
      break;
    case 'PSY':
      final flags = series((i) => c[i] > c[math.max(0, i - 1)] ? 1.0 : 0.0),
          psy = ma(flags, n).map((v) => v == null ? null : v * 100).toList();
      put('psy', psy);
      put('maPsy', ma(psy, p[1].toInt()));
      break;
    case 'DMA':
      final fast = ma(c, n),
          slow = ma(c, p[1].toInt()),
          dma = series(
            (i) =>
                fast[i] != null && slow[i] != null ? fast[i]! - slow[i]! : null,
          );
      put('dma', dma);
      put('ama', ma(dma, p[2].toInt()));
      break;
    case 'TRIX':
      final triple = ema(ema(ema(c, n), n), n),
          trix = series(
            (i) => triple[i] == null
                ? null
                : i == 0 || triple[i - 1] == null
                ? 0
                : triple[i - 1] == 0
                ? null
                : (triple[i]! - triple[i - 1]!) / triple[i - 1]! * 100,
          );
      put('trix', trix);
      put('maTrix', ma(trix, p[1].toInt()));
      break;
    case 'MTM':
    case 'ROC':
      final values = series((i) {
        if (i < (name == 'MTM' ? n : n - 1)) return null;
        final before = c[math.max(0, i - n)];
        return name == 'MTM'
            ? c[i] - before
            : before == 0
            ? 0
            : (c[i] - before) / before * 100;
      });
      put(name.toLowerCase(), values);
      put(name == 'MTM' ? 'maMtm' : 'maRoc', ma(values, p[1].toInt()));
      break;
    case 'AO':
      final med = bars.map((b) => (b.high + b.low) / 2).toList(),
          a = ma(med, n),
          b = ma(med, p[1].toInt());
      put(
        'ao',
        series((i) => a[i] != null && b[i] != null ? a[i]! - b[i]! : null),
      );
      break;
  }
  return rows;
}
