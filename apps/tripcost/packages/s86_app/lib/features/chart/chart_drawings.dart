import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'chart_models.dart';

const drawingGroups = <String, List<String>>{
  'basic': [
    'straightLine',
    'trendLine',
    'horizontalLine',
    'verticalLine',
    'ray',
    'arrowLine',
    'fixedPointLine',
  ],
  'ratio': ['gannAngle', 'fibonacciRetracement'],
  'parallel': ['parallelLine', 'parallelChannel'],
  'time': ['equalTimeLine', 'fibonacciTimeZones'],
  'wave': ['threeWave', 'fiveWave', 'eightWave'],
  'shape': ['circle', 'ellipse', 'rectangle', 'triangle', 'arc', 'curve'],
  'fork': [
    'andrewsPitchfork',
    'schiffPitchfork',
    'modifiedSchiffPitchfork',
    'insidePitchfork',
  ],
  'annotation': ['text'],
};
const drawingPalette = [
  0xff2D7AFF,
  0xffEA394C,
  0xff009E4A,
  0xff111318,
  0xffFC820A,
  0xffB58900,
  0xff008C9E,
  0xff3B9DDB,
  0xff8054D9,
  0xffD63F91,
];
String normalizeDrawingSymbol(String s) =>
    s.trim().toUpperCase().replaceAll(RegExp(r'[/\s_.-]'), '');
String drawingPeriod(String p) => p == 'TICK'
    ? 'FS'
    : p.replaceFirst(RegExp(r'MIN$'), 'm').replaceFirst(RegExp(r'MO$'), 'M');
int drawingPointCount(String tool) =>
    ['horizontalLine', 'verticalLine', 'text'].contains(tool)
    ? 1
    : tool == 'doubleCurve'
    ? 4
    : [
        'parallelLine',
        'parallelChannel',
        'triangle',
        'arc',
        'curve',
        'andrewsPitchfork',
        'schiffPitchfork',
        'modifiedSchiffPitchfork',
        'insidePitchfork',
      ].contains(tool)
    ? 3
    : 2;
int utcBarTime(int value) => value < 100000000000 ? value * 1000 : value;

class DrawingAnchor {
  const DrawingAnchor(
    this.timestamp,
    this.price,
    this.xOffset,
    this.barDurationSeconds,
  );
  final int timestamp, barDurationSeconds;
  final double price, xOffset;
  int get time =>
      timestamp + ((.5 + xOffset) * barDurationSeconds).round() * 1000;
  Map<String, dynamic> toJson() => {
    'timestamp': timestamp,
    'price': price,
    'xOffset': xOffset,
    'barDurationSeconds': barDurationSeconds,
  };
  static DrawingAnchor? parse(dynamic value) {
    if (value is! Map) return null;
    final t = value['timestamp'],
        p = value['price'],
        x = value['xOffset'],
        d = value['barDurationSeconds'];
    if (t is! int ||
        t <= 0 ||
        t > 9007199254740991 ||
        p is! num ||
        !p.isFinite ||
        x is! num ||
        !x.isFinite ||
        x.abs() > .5 ||
        d is! int ||
        d <= 0) {
      return null;
    }
    return DrawingAnchor(t, p.toDouble(), x.toDouble(), d);
  }
}

class ChartDrawing {
  const ChartDrawing({
    required this.id,
    required this.tool,
    required this.anchors,
    required this.period,
    required this.color,
    this.allPeriods = true,
    this.text,
  });
  final String id, tool, period;
  final int color;
  final bool allPeriods;
  final String? text;
  final List<DrawingAnchor> anchors;
  ChartDrawing copy({List<DrawingAnchor>? anchors, String? text}) =>
      ChartDrawing(
        id: id,
        tool: tool,
        anchors: anchors ?? this.anchors,
        period: period,
        color: color,
        allPeriods: allPeriods,
        text: text ?? this.text,
      );
  Map<String, dynamic> toJson() => {
    'id': id,
    'tool': tool,
    'periodKey': period,
    'showOnAllPeriods': allPeriods,
    'color': color,
    for (var i = 0; i < anchors.length; i++)
      ['start', 'end', 'third', 'fourth'][i]: anchors[i].toJson(),
    if (text != null) 'text': text,
  };
  static ChartDrawing? parse(dynamic value) {
    if (value is! Map) return null;
    final id = value['id'],
        tool = value['tool'],
        period = value['periodKey'],
        color = value['color'],
        all = value['showOnAllPeriods'];
    if (id is! String ||
        !RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          caseSensitive: false,
        ).hasMatch(id) ||
        ![
          ...drawingGroups.values.expand((v) => v),
          'doubleCurve',
        ].contains(tool) ||
        period is! String ||
        !RegExp(r'^(?:FS|[1-9]\d*[mHDWM])$').hasMatch(period) ||
        color is! int ||
        color < 0 ||
        color > 0xffffffff ||
        all is! bool) {
      return null;
    }
    final count = math.max(2, drawingPointCount(tool));
    final anchors = <DrawingAnchor>[];
    for (final key in ['start', 'end', 'third', 'fourth'].take(count)) {
      final a = DrawingAnchor.parse(value[key]);
      if (a == null) return null;
      anchors.add(a);
    }
    if (drawingPointCount(tool) == 1 &&
        jsonEncode(anchors[0].toJson()) != jsonEncode(anchors[1].toJson())) {
      return null;
    }
    if (tool == 'text' &&
        (value['text'] is! String ||
            (value['text'] as String).trim().isEmpty)) {
      return null;
    }
    return ChartDrawing(
      id: id,
      tool: tool,
      anchors: anchors,
      period: period,
      color: color,
      allPeriods: all,
      text: value['text'] is String ? value['text'] : null,
    );
  }

  static String newId() {
    final bytes = List.generate(16, (_) => math.Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final s = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
  }
}

class DrawingDocument {
  DrawingDocument(this.records, {this.readOnly = false, this.issue});
  final List<dynamic> records;
  final bool readOnly;
  final String? issue;
  List<ChartDrawing> get drawings {
    final ids = <String>{};
    return records
        .map(ChartDrawing.parse)
        .whereType<ChartDrawing>()
        .where((v) => ids.add(v.id))
        .toList();
  }

  factory DrawingDocument.decode(String? raw, String symbol) {
    if (raw == null) return DrawingDocument([]);
    try {
      final json = jsonDecode(raw);
      if (json is Map &&
          json['format'] == 'st.chart.drawings' &&
          json['version'] != 1) {
        return DrawingDocument([], readOnly: true, issue: 'future');
      }
      if (json is! Map ||
          json['format'] != 'st.chart.drawings' ||
          json['version'] != 1 ||
          json['symbol'] != normalizeDrawingSymbol(symbol) ||
          json['drawings'] is! List) {
        return DrawingDocument([], readOnly: true, issue: 'invalid');
      }
      return DrawingDocument(List.from(json['drawings']));
    } catch (_) {
      return DrawingDocument([], readOnly: true, issue: 'invalid');
    }
  }
  String encode(String symbol) => jsonEncode({
    'format': 'st.chart.drawings',
    'version': 1,
    'symbol': normalizeDrawingSymbol(symbol),
    'drawings': records,
  });
}

/// The storage key deliberately excludes account number and real/demo type.
String drawingStorageKey(String source, String user, String symbol) =>
    'chart-drawings:v1:${[source, user, normalizeDrawingSymbol(symbol)].map(Uri.encodeComponent).join(':')}';

class DrawingStore extends ChangeNotifier {
  DrawingStore._(this.key, this.symbol);
  DrawingStore.testing(this.key, this.symbol, {this.read, this.write});
  Future<String?> Function()? read;
  Future<bool> Function(String)? write;
  static final _entries = <String, DrawingStore>{};
  static Object? _stalePreferences;

  /// Keep the shared document alive until the caller releases it.
  static DrawingStore open(String source, String user, String symbol) {
    final key = drawingStorageKey(source, user, symbol);
    final store = _entries.putIfAbsent(key, () => DrawingStore._(key, symbol));
    store._owners++;
    return store;
  }

  final String key, symbol;
  DrawingDocument document = DrawingDocument([]);
  Future<void>? _loading;
  Future<void> _queue = Future.value();
  int _owners = 0, _operations = 0;
  bool loaded = false;

  void release() {
    assert(_owners > 0);
    _owners--;
    _evictIfIdle();
  }

  void _evictIfIdle() {
    if (_owners == 0 && _operations == 0 && identical(_entries[key], this)) {
      _entries.remove(key);
      dispose();
    }
  }

  Future<String?> _readPersisted() async {
    if (read != null) return read!();
    final preferences = await SharedPreferences.getInstance();
    final stale = _stalePreferences;
    if (stale != null) {
      await preferences.reload();
      if (identical(stale, _stalePreferences)) _stalePreferences = null;
    }
    return preferences.getString(key);
  }

  Future<bool> _persist(String value) async {
    if (write != null) return write!(value);
    final preferences = await SharedPreferences.getInstance();
    var saved = false;
    try {
      saved = await preferences.setString(key, value);
      return saved;
    } finally {
      // Legacy SharedPreferences updates its cache before persisting.
      if (!saved) _stalePreferences = Object();
    }
  }

  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    _operations++;
    try {
      try {
        document = DrawingDocument.decode(await _readPersisted(), symbol);
      } catch (_) {
        document = DrawingDocument([], readOnly: true, issue: 'invalid');
      }
      loaded = true;
      notifyListeners();
    } finally {
      _operations--;
      _evictIfIdle();
    }
  }

  Future<bool> mutate(List<dynamic>? Function(List<dynamic>) change) async {
    _operations++;
    try {
      await load();
      final task = _queue.then((_) async {
        try {
          if (document.readOnly) return false;
          final next = change(List.from(document.records));
          if (next == null) return false;
          final candidate = DrawingDocument(next);
          if (!await _persist(candidate.encode(symbol))) return false;
          document = candidate;
          notifyListeners();
          return true;
        } catch (_) {
          return false;
        }
      });
      _queue = task.then<void>((_) {});
      return await task;
    } finally {
      _operations--;
      _evictIfIdle();
    }
  }

  Future<bool> add(ChartDrawing drawing) => mutate(
    (records) =>
        document.drawings.any((d) => d.id == drawing.id) ||
            ChartDrawing.parse(drawing.toJson()) == null
        ? null
        : [...records, drawing.toJson()],
  );
  Future<bool> update(ChartDrawing original, ChartDrawing next) =>
      mutate((records) {
        final i = records.indexWhere(
          (r) => ChartDrawing.parse(r)?.id == original.id,
        );
        if (i < 0 ||
            jsonEncode(ChartDrawing.parse(records[i])!.toJson()) !=
                jsonEncode(original.toJson()) ||
            next.id != original.id ||
            ChartDrawing.parse(next.toJson()) == null) {
          return null;
        }
        records[i] = next.toJson();
        return records;
      });
  Future<bool> remove(Iterable<String> ids) => mutate(
    (records) =>
        records.where((r) => !ids.contains(ChartDrawing.parse(r)?.id)).toList(),
  );
  Future<bool> undo() => document.drawings.isEmpty
      ? Future.value(false)
      : remove([document.drawings.last.id]);
}

class ChartProjection {
  ChartProjection({
    required this.bars,
    required this.period,
    required this.start,
    required this.count,
    required this.size,
    required this.minPrice,
    required this.maxPrice,
  });
  final List<MarketBar> bars;
  final String period;
  final int start, count;
  final Size size;
  final double minPrice, maxPrice;
  double x(double index) => (index - start + .5) * size.width / count;
  double index(double x) => x / size.width * count + start - .5;
  double y(double price) =>
      (maxPrice - price) / (maxPrice - minPrice) * size.height;
  double price(double y) => maxPrice - y / size.height * (maxPrice - minPrice);
  bool valid(int i) =>
      i >= 0 &&
      i < bars.length &&
      bars[i].time > 0 &&
      (i == 0 || bars[i - 1].time < bars[i].time) &&
      (i == bars.length - 1 || bars[i + 1].time > bars[i].time);
  int? duration(int i) {
    if (!valid(i)) return null;
    final delta = valid(i + 1)
        ? utcBarTime(bars[i + 1].time) - utcBarTime(bars[i].time)
        : valid(i - 1)
        ? utcBarTime(bars[i].time) - utcBarTime(bars[i - 1].time)
        : 0;
    return delta > 0 && delta % 1000 == 0 ? delta ~/ 1000 : null;
  }

  double? _time(int i, {bool centers = false}) {
    if (!valid(i)) return null;
    final d = centers ? duration(i) : 0;
    return d == null ? null : utcBarTime(bars[i].time) + d * 500.0;
  }

  double? timeIndex(double time, {bool centers = false}) {
    List<double>? first, last;
    for (var i = 0; i < bars.length - 1; i++) {
      final l = _time(i, centers: centers), r = _time(i + 1, centers: centers);
      if (l == null || r == null || r <= l) continue;
      first ??= [i.toDouble(), l, r];
      last = [i.toDouble(), l, r];
      if (time >= l && time <= r) return i + (time - l) / (r - l);
    }
    final pair = first != null && time < first[1]
        ? first
        : last != null && time > last[2]
        ? last
        : null;
    return pair == null
        ? null
        : pair[0] + (time - pair[1]) / (pair[2] - pair[1]);
  }

  double? indexTime(double index, {bool centers = false}) {
    if (bars.length < 2) return null;
    final i = index.floor().clamp(0, bars.length - 2),
        l = _time(i, centers: centers),
        r = _time(i + 1, centers: centers);
    return l == null || r == null || r <= l ? null : l + (r - l) * (index - i);
  }

  Offset? project(DrawingAnchor a, ChartDrawing drawing) {
    double? idx;
    if (drawing.period == period) {
      final exact = bars.indexWhere((b) => utcBarTime(b.time) == a.timestamp);
      if (!valid(exact)) return null;
      idx = exact + a.xOffset;
    } else {
      if (!drawing.allPeriods) return null;
      idx = timeIndex(
        a.time.toDouble(),
        centers: ['equalTimeLine', 'fibonacciTimeZones'].contains(drawing.tool),
      );
    }
    return idx == null ? null : Offset(x(idx), y(a.price));
  }

  DrawingAnchor? capture(Offset point, {bool magnet = false}) {
    if (!Rect.fromLTWH(0, 0, size.width, size.height).contains(point)) {
      return null;
    }
    final idx = index(point.dx), i = idx.round(), d = duration(i);
    if (d == null) return null;
    var value = price(point.dy);
    if (magnet) {
      var distance = 10.0;
      final b = bars[i];
      for (final v in [b.open, b.high, b.low, b.close]) {
        final delta = (y(v) - point.dy).abs();
        if (delta <= distance) {
          distance = delta;
          value = v;
        }
      }
    }
    return DrawingAnchor(
      utcBarTime(bars[i].time),
      value,
      (idx - i).clamp(-.5, .5),
      d,
    );
  }

  DrawingAnchor? anchorAt(double time, double price) {
    for (var i = 0; i < bars.length; i++) {
      final d = duration(i), t = utcBarTime(bars[i].time);
      if (d != null && time >= t && time <= t + d * 1000) {
        return DrawingAnchor(t, price, (time - t) / (d * 1000) - .5, d);
      }
    }
    return null;
  }

  ChartDrawing? translate(ChartDrawing drawing, Offset from, Offset to) {
    final a = indexTime(index(from.dx), centers: true),
        b = indexTime(index(to.dx), centers: true);
    if (a == null || b == null) return null;
    final dt = ((b - a) / 1000).round() * 1000,
        dp = price(to.dy) - price(from.dy),
        anchors = <DrawingAnchor>[];
    for (final old in drawing.anchors) {
      final next = anchorAt((old.time + dt).toDouble(), old.price + dp);
      if (next == null) return null;
      anchors.add(next);
    }
    return drawing.copy(anchors: anchors);
  }
}

class DrawingStroke {
  DrawingStroke(this.points, {this.closed = false, this.fill = 0});
  final List<Offset> points;
  final bool closed;
  final double fill;
}

class DrawingLabel {
  DrawingLabel(this.point, this.text);
  final Offset point;
  final String text;
}

class DrawingScene {
  DrawingScene(this.drawing, this.anchors);
  final ChartDrawing drawing;
  final List<Offset> anchors;
  final strokes = <DrawingStroke>[];
  final labels = <DrawingLabel>[];
  bool hit(Offset point, {double tolerance = 10}) {
    if (labels.any((l) => (l.point - point).distance < 28)) return true;
    for (final s in strokes) {
      for (var i = 1; i < s.points.length; i++) {
        final a = s.points[i - 1], b = s.points[i], v = b - a, w = point - a;
        final l = v.dx * v.dx + v.dy * v.dy,
            t = l == 0
                ? 0.0
                : ((w.dx * v.dx + w.dy * v.dy) / l).clamp(0.0, 1.0);
        if ((point - (a + v * t)).distance <= tolerance) return true;
      }
      if (s.closed && s.points.length > 2) {
        final path = Path()..addPolygon(s.points, true);
        if (path.contains(point)) return true;
      }
    }
    return false;
  }
}

DrawingScene? buildDrawingScene(ChartDrawing drawing, ChartProjection view) {
  if (!drawing.allPeriods && drawing.period != view.period) return null;
  final anchors = drawing.anchors.map((a) => view.project(a, drawing)).toList();
  if (anchors.any((a) => a == null)) return null;
  final scene = DrawingScene(drawing, anchors.cast<Offset>()),
      s = scene.anchors[0],
      e = scene.anchors[1],
      third = scene.anchors.length > 2 ? scene.anchors[2] : null,
      q = scene.anchors.length > 3 ? scene.anchors[3] : null;
  Offset lerp(Offset a, Offset b, double t) => a + (b - a) * t;
  List<Offset> clip(Offset a, Offset b, [double from = 0, double to = 1]) {
    final d = b - a;
    if (d.distance < 1e-8) return [a, b];
    for (final pair in [
      [-d.dx, a.dx],
      [d.dx, view.size.width - a.dx],
      [-d.dy, a.dy],
      [d.dy, view.size.height - a.dy],
    ]) {
      final p = pair[0], q = pair[1];
      if (p == 0 && q < 0) return [];
      if (p < 0) from = math.max(from, q / p);
      if (p > 0) to = math.min(to, q / p);
    }
    return from <= to ? [lerp(a, b, from), lerp(a, b, to)] : [];
  }

  void line(Offset a, Offset b, [double from = 0, double to = 1]) =>
      scene.strokes.add(DrawingStroke(clip(a, b, from, to)));
  void path(List<Offset> points, {bool closed = false, double fill = 0}) =>
      scene.strokes.add(DrawingStroke(points, closed: closed, fill: fill));
  switch (drawing.tool) {
    case 'horizontalLine':
      line(Offset(0, s.dy), Offset(view.size.width, s.dy));
      break;
    case 'verticalLine':
      line(Offset(s.dx, 0), Offset(s.dx, view.size.height));
      break;
    case 'straightLine':
      line(s, e, double.negativeInfinity, double.infinity);
      break;
    case 'ray':
      line(s, e, 0, double.infinity);
      break;
    case 'trendLine':
    case 'fixedPointLine':
      line(s, e);
      break;
    case 'arrowLine':
      line(s, e);
      final angle = math.atan2(e.dy - s.dy, e.dx - s.dx);
      for (final sign in [-1, 1]) {
        line(
          e,
          Offset(
            e.dx - 8 * math.cos(angle) - sign * 3.6 * math.sin(angle),
            e.dy - 8 * math.sin(angle) + sign * 3.6 * math.cos(angle),
          ),
        );
      }
      break;
    case 'rectangle':
      path([s, Offset(e.dx, s.dy), e, Offset(s.dx, e.dy)], closed: true);
      break;
    case 'triangle':
      if (third != null) path([s, e, third], closed: true, fill: .13);
      break;
    case 'circle':
    case 'ellipse':
      final circle = drawing.tool == 'circle',
          center = circle ? s : lerp(s, e, .5),
          rx = circle
              ? math.max(2.0, (e - s).distance)
              : (e.dx - s.dx).abs() / 2,
          ry = circle ? rx : (e.dy - s.dy).abs() / 2;
      path(
        List.generate(
          97,
          (i) => Offset(
            center.dx + rx * math.cos(i * math.pi / 48),
            center.dy + ry * math.sin(i * math.pi / 48),
          ),
        ),
        closed: true,
      );
      break;
    case 'parallelLine':
    case 'parallelChannel':
      if (third != null) {
        final other = third + e - s;
        line(s, e);
        line(third, other);
        if (drawing.tool == 'parallelChannel') {
          path([s, e, other, third], closed: true, fill: .12);
        }
      }
      break;
    case 'curve':
    case 'arc':
    case 'doubleCurve':
      if (third != null) {
        final control = third * 2 - (s + e) / 2;
        path(
          List.generate(97, (i) {
            final t = i / 96, u = 1 - t;
            return drawing.tool == 'doubleCurve' && q != null
                ? s * (u * u * u) +
                      third * (3 * u * u * t) +
                      q * (3 * u * t * t) +
                      e * (t * t * t)
                : s * (u * u) + control * (2 * u * t) + e * (t * t);
          }),
          fill: drawing.tool == 'arc' ? .13 : 0,
        );
      }
      break;
    case 'gannAngle':
      if ((e.dx - s.dx).abs() > 1e-6) {
        final ratios = [1 / 8, 1 / 4, 1 / 3, 1 / 2, 1.0, 2.0, 3.0, 4.0, 8.0],
            labels = [
              '1×8',
              '1×4',
              '1×3',
              '1×2',
              '1×1',
              '2×1',
              '3×1',
              '4×1',
              '8×1',
            ];
        for (var i = 0; i < ratios.length; i++) {
          final edge = e.dx >= s.dx ? view.size.width : 0.0,
              target = Offset(
                edge,
                s.dy +
                    (e.dy - s.dy) * ratios[i] * (edge - s.dx) / (e.dx - s.dx),
              );
          line(s, target);
          final visible = clip(s, target);
          if (visible.isNotEmpty) {
            scene.labels.add(
              DrawingLabel(lerp(visible[0], visible[1], .85), labels[i]),
            );
          }
        }
      }
      break;
    case 'fibonacciRetracement':
      for (final ratio in [0.0, .236, .382, .5, .618, 1.0]) {
        final y = s.dy + (e.dy - s.dy) * ratio;
        line(Offset(math.min(s.dx, e.dx), y), Offset(math.max(s.dx, e.dx), y));
        scene.labels.add(
          DrawingLabel(
            Offset(math.min(s.dx, e.dx) + 3, y - 3),
            ratio.toStringAsFixed(3),
          ),
        );
      }
      break;
    case 'equalTimeLine':
    case 'fibonacciTimeZones':
      final time = drawing.anchors[0].time,
          delta = drawing.anchors[1].time - time,
          interval = drawing.tool == 'fibonacciTimeZones' ? delta : delta.abs();
      if (interval == 0) break;
      final min = view.indexTime(view.index(0), centers: true),
          max = view.indexTime(view.index(view.size.width), centers: true);
      if (min == null || max == null) break;
      final range = [(min - time) / interval, (max - time) / interval]..sort();
      final from = range[0].ceil(), to = range[1].floor();
      final factors = drawing.tool == 'fibonacciTimeZones'
          ? [0, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144]
          : to - from > 4096
          ? <int>[]
          : List.generate(math.max(0, to - from + 1), (i) => from + i);
      var previous = double.negativeInfinity;
      for (final f in factors) {
        final idx = view.timeIndex(
          (time + interval * f).toDouble(),
          centers: true,
        );
        if (idx == null) continue;
        final x = view.x(idx);
        if (x < 0 || x > view.size.width || (x - previous).abs() < 24) continue;
        previous = x;
        line(Offset(x, 0), Offset(x, view.size.height));
        scene.labels.add(
          DrawingLabel(
            Offset(
              x + 3,
              drawing.tool == 'fibonacciTimeZones' ? view.size.height - 5 : 14,
            ),
            '$f',
          ),
        );
      }
      break;
    case 'threeWave':
    case 'fiveWave':
    case 'eightWave':
      final pattern = drawing.tool == 'threeWave'
          ? [0.0, .62, .38, 1.0]
          : drawing.tool == 'fiveWave'
          ? [0.0, .38, .23, .75, .55, 1.0]
          : [0.0, .5, .25, 1.5, 1.0, 2.0, 1.25, 1.75, 1.0];
      final points = List.generate(
        pattern.length,
        (i) => Offset(
          s.dx + (e.dx - s.dx) * i / (pattern.length - 1),
          view.y(
            drawing.anchors[0].price +
                (drawing.anchors[1].price - drawing.anchors[0].price) *
                    pattern[i],
          ),
        ),
      );
      path(points);
      for (var i = 0; i < points.length; i++) {
        scene.labels.add(DrawingLabel(points[i], '$i'));
      }
      break;
    case 'andrewsPitchfork':
    case 'schiffPitchfork':
    case 'modifiedSchiffPitchfork':
    case 'insidePitchfork':
      if (third != null) {
        final origin = drawing.tool == 'andrewsPitchfork'
                ? s
                : drawing.tool == 'schiffPitchfork'
                ? Offset(s.dx, (s.dy + e.dy) / 2)
                : lerp(s, e, .5),
            target = drawing.tool == 'insidePitchfork'
                ? third
                : lerp(e, third, .5),
            dx = target.dx - origin.dx;
        if (dx.abs() < .5) break;
        final edgeX = dx > 0 ? view.size.width : 0.0;
        Offset edge(Offset a) =>
            Offset(edgeX, a.dy + (target.dy - origin.dy) * (edgeX - a.dx) / dx);
        final upper = edge(e), lower = edge(third);
        for (final range in [
          [0.0, .25, .13],
          [.25, .75, .16],
          [.75, 1.0, .13],
        ]) {
          path(
            [
              lerp(e, third, range[0]),
              lerp(upper, lower, range[0]),
              lerp(upper, lower, range[1]),
              lerp(e, third, range[1]),
            ],
            closed: true,
            fill: range[2],
          );
        }
        line(origin, edge(origin));
        for (final ratio in [0.0, .25, .75, 1.0]) {
          line(lerp(e, third, ratio), lerp(upper, lower, ratio));
        }
      }
      break;
    case 'text':
      scene.labels.add(DrawingLabel(s, drawing.text ?? ''));
      break;
  }
  return scene;
}
