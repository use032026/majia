import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'chart_indicators.dart';

const chartPeriods = {
  '1MIN': 'M1',
  '5MIN': 'M5',
  '30MIN': 'M30',
  '1H': 'H1',
  '2H': 'H2',
  '4H': 'H4',
  '1D': 'D1',
  '1W': 'W1',
  '1MO': 'MN1',
};
const defaultPreferredPeriods = ['1MIN', '5MIN', '30MIN', '1H', '4H'];
const chartStyles = [
  'candle_solid',
  'candle_stroke',
  'candle_up_stroke',
  'candle_down_stroke',
  'ohlc',
  'area',
];
List<String> normalizeIndicatorSelection(
  dynamic raw,
  List<String> allowed,
  String fallback, {
  bool allowEmpty = false,
}) {
  if (allowEmpty && raw is List && raw.isEmpty) return [];
  final items = raw is List ? raw : [raw];
  final values = allowed.where(items.contains).toList();
  return values.isEmpty ? [fallback] : values;
}

class ChartSettings {
  ChartSettings({
    this.style = 'candle_solid',
    this.period = 'TICK',
    this.grid = true,
    this.priceMark = true,
    List<String>? main,
    List<String>? sub,
    Map<String, List<double>>? params,
    Map<String, List<double>>? averages,
    Map<String, List<bool>>? averageEnabled,
  }) : main = main ?? List.from(mainChartIndicators),
       sub = sub ?? List.from(subChartIndicators),
       params = params ?? {},
       averages =
           averages ??
           {
             'MA': [5, 10, 20, 30, 60, 120],
             'EMA': [5, 10, 20, 30, 60, 120],
           },
       averageEnabled =
           averageEnabled ??
           {
             'MA': [true, true, true, false, false, false],
             'EMA': [true, true, true, false, false, false],
           };
  String style, period;
  bool grid, priceMark;
  List<String> main, sub;
  Map<String, List<double>> params, averages;
  Map<String, List<bool>> averageEnabled;
  List<double> values(String name) {
    if (name == 'MA' || name == 'EMA') {
      final list = averages[name]!;
      final flags = averageEnabled[name]!;
      final selected = [
        for (var i = 0; i < list.length; i++)
          if (flags[i]) list[i],
      ];
      return selected.isEmpty ? [list.first] : selected;
    }
    return List.from(params[name] ?? indicatorDefaults[name]!);
  }

  Map<String, dynamic> toJson() => {
    'style': style,
    'period': period,
    'grid': grid,
    'priceMark': priceMark,
    'main': main,
    'sub': sub,
    'params': params,
    'averages': averages,
    'averageEnabled': averageEnabled,
  };
  ChartSettings copy() => ChartSettings.fromJson(toJson());
  factory ChartSettings.fromJson(Map<String, dynamic> json) {
    final result = ChartSettings(
      period:
          json['period'] == 'TICK' || chartPeriods.containsKey(json['period'])
          ? json['period']
          : 'TICK',
      style: chartStyles.contains(json['style'])
          ? json['style']
          : 'candle_solid',
      grid: json['grid'] is bool ? json['grid'] : true,
      priceMark: json['priceMark'] is bool ? json['priceMark'] : true,
      main: normalizeIndicatorSelection(
        json['main'],
        mainChartIndicators,
        'MA',
      ),
      sub: normalizeIndicatorSelection(
        json['sub'],
        subChartIndicators,
        'MACD',
        allowEmpty: true,
      ),
    );
    if (json['params'] is Map) {
      for (final entry in (json['params'] as Map).entries) {
        if (entry.value is List) {
          final values = (entry.value as List)
              .map((v) => double.tryParse('$v') ?? double.nan)
              .toList();
          if (validIndicatorParams('${entry.key}', values)) {
            result.params['${entry.key}'] = values;
          }
        }
      }
    }
    for (final name in ['MA', 'EMA']) {
      final raw = (json['averages'] as Map?)?[name],
          flags = (json['averageEnabled'] as Map?)?[name];
      if (raw is List && raw.length == 6) {
        final values = raw
            .map((v) => double.tryParse('$v') ?? double.nan)
            .toList();
        if (validIndicatorParams(name, values)) result.averages[name] = values;
      }
      if (flags is List && flags.length == 6 && flags.every((v) => v is bool)) {
        result.averageEnabled[name] = flags.cast<bool>().toList();
        if (!result.averageEnabled[name]!.any((v) => v)) {
          result.averageEnabled[name]![0] = true;
        }
      }
    }
    return result;
  }
}

/// One shared configuration per application source; active shortcuts remain local to each chart.
class ChartSettingsStore extends ChangeNotifier {
  ChartSettingsStore._(this.key);
  ChartSettingsStore.testing(this.key, {this.write});
  Future<bool> Function(String)? write;
  Future<void> _writes = Future.value();
  static final Map<String, ChartSettingsStore> _instances = {};
  static ChartSettingsStore forSource(String source) => _instances.putIfAbsent(
    source,
    () => ChartSettingsStore._('s86.chart.settings.v1:$source'),
  );
  final String key;
  ChartSettings value = ChartSettings();
  Future<void>? _loading;
  bool readOnly = false;
  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(key);
      if (raw != null) {
        final json = jsonDecode(raw);
        if (json is! Map || json['version'] != 1) {
          readOnly = true;
          return;
        }
        value = ChartSettings.fromJson(
          Map<String, dynamic>.from(json['settings'] as Map),
        );
        notifyListeners();
      }
    } catch (_) {
      readOnly = true;
    }
  }

  Future<void> save(ChartSettings next) {
    final frozen = next.copy();
    return update((_) => frozen);
  }

  /// 在已有串行保存队列中按最新值应用单次编辑，避免覆盖其他控件的在途保存。
  Future<void> update(ChartSettings Function(ChartSettings) change) {
    final task = _writes.catchError((_) {}).then((_) async {
      await load();
      if (readOnly) throw StateError('图表设置无法读取，已保护原记录');
      final frozen = change(value.copy()).copy();
      final encoded = jsonEncode({'version': 1, 'settings': frozen.toJson()});
      final saved = write != null
          ? await write!(encoded)
          : await (await SharedPreferences.getInstance()).setString(
              key,
              encoded,
            );
      if (!saved) throw StateError('图表设置保存失败');
      value = frozen;
      notifyListeners();
    });
    _writes = task;
    return task;
  }
}
