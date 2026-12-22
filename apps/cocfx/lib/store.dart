import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

typedef J = Map<String, dynamic>;
late Store db;
String uid() => const Uuid().v4();
double toC(num input, String unit) =>
    unit == 'F' ? (input - 32) * 5 / 9 : input.toDouble();
double fromC(num c, String unit) => unit == 'F' ? c * 9 / 5 + 32 : c.toDouble();
String result(double valueC, J point) {
  final num? low = point['low'], high = point['high'];
  if (low != null && valueC < low - 1e-10) return 'low';
  if (high != null && valueC > high + 1e-10) return 'high';
  return low == null && high == null ? 'log' : 'ok';
}

bool abnormal(J r) => r['result'] == 'high' || r['result'] == 'low';
String dayKey(DateTime d) => d.toIso8601String().split('T').first;
DateTime midnight(DateTime d, [int offset = 0]) =>
    DateTime(d.year, d.month, d.day + offset);
DateTime localTime(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
DateTime ruleDate(J rule, String field) =>
    DateTime.tryParse(rule['${field}Day'] ?? '') ??
    midnight(localTime(rule[field]));

String limitDigits(num c, String unit) {
  final text = fromC(
    c,
    unit,
  ).toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '');
  return text.endsWith('.') ? '${text}0' : text;
}

int get epoch => DateTime.now().millisecondsSinceEpoch;

/// One occurrence per civil day. A cross-midnight window belongs to its start
/// day. Use calendar constructors even on 23- or 25-hour days.
J? occurrence(J p, J rule, DateTime date) {
  final d = midnight(date);
  if (rule['enabled'] == false ||
      !(rule['days'] as List).contains(d.weekday) ||
      d.isBefore(ruleDate(rule, 'from')) ||
      rule['to'] != null && d.isAfter(ruleDate(rule, 'to'))) {
    return null;
  }
  final int start = rule['start'], end = rule['end'];
  DateTime wall(int minutes, int offset) =>
      DateTime(d.year, d.month, d.day + offset, minutes ~/ 60, minutes % 60);
  final opens = wall(start, 0);
  var closes = wall(end, end < start ? 1 : 0);
  if (closes.isBefore(opens)) closes = opens;
  final day = dayKey(d);
  return {
    'id': "${p['id']}:${rule['id']}:$day",
    'day': day,
    'pointId': p['id'],
    'ruleId': rule['id'],
    'siteId': p['siteId'],
    'point': p,
    'start': opens.millisecondsSinceEpoch,
    'end': closes.millisecondsSinceEpoch + 59999,
    'createdAt': epoch,
  };
}

String taskState(J task, J? record, int now) {
  if (record != null) {
    if (abnormal(record)) return record['closed'] == null ? 'open' : 'closed';
    return record['late'] == true ? 'late' : 'done';
  }
  if (task['unavailable'] != null) return 'unavailable';
  if (now < task['start']) return 'upcoming';
  return now > task['end'] ? 'missed' : 'due';
}

class Store extends ChangeNotifier {
  Store(this.root) {
    if (!root.existsSync() && _previous.existsSync()) {
      _previous.renameSync(root.path);
    }
    _open();
    if (_previous.existsSync()) _previous.deleteSync(recursive: true);
  }
  final Directory root;
  Directory get _previous => Directory('${root.path}.previous');
  late Database _sql;
  String get _path => '${root.path}/ledger.db';
  static const schema = 2;
  late J settings;
  void _open() {
    Directory('${root.path}/photos').createSync(recursive: true);
    _sql = sqlite3.open(_path);
    try {
      _sql.execute('PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;');
      if (_sql.userVersion > schema) throw StateError('Unsupported schema');
      _transaction(() {
        if (_sql.userVersion == 0) {
          _sql.execute(
            'CREATE TABLE items(kind TEXT NOT NULL,id TEXT NOT NULL,data TEXT NOT NULL CHECK(json_valid(data)),PRIMARY KEY(kind,id))',
          );
          _sql.userVersion = 1;
        }
        if (_sql.userVersion == 1) {
          _sql.execute("""
            CREATE INDEX record_dates ON items(json_extract(data,'\$.siteId'),json_extract(data,'\$.measured')) WHERE kind='record' AND json_extract(data,'\$.deleted') IS NULL;
            CREATE UNIQUE INDEX active_task ON items(json_extract(data,'\$.taskId')) WHERE kind='record' AND json_extract(data,'\$.deleted') IS NULL;
            CREATE INDEX task_dates ON items(json_extract(data,'\$.siteId'),json_extract(data,'\$.day')) WHERE kind='task';
            CREATE INDEX open_incidents ON items(json_extract(data,'\$.siteId')) WHERE kind='record' AND json_extract(data,'\$.deleted') IS NULL AND json_extract(data,'\$.closed') IS NULL AND json_extract(data,'\$.result') IN ('low','high');
            CREATE INDEX removed ON items(json_extract(data,'\$.deleted')) WHERE kind='record' AND json_extract(data,'\$.deleted') IS NOT NULL;
          """);
          _sql.userVersion = 2;
        }
      });
      settings = get('settings', 'app') ?? {'id': 'app'};
      maintain();
    } catch (_) {
      _sql.dispose();
      rethrow;
    }
  }

  void _transaction(void Function() work) {
    _sql.execute('BEGIN IMMEDIATE');
    try {
      work();
      _sql.execute('COMMIT');
    } catch (_) {
      _sql.execute('ROLLBACK');
      rethrow;
    }
  }

  List<J> _rows(String where, [List<Object?> params = const []]) => _sql
      .select('SELECT data FROM items WHERE $where', params)
      .map((r) => jsonDecode(r['data']) as J)
      .toList();
  J? get(String kind, String id) =>
      _rows('kind=? AND id=?', [kind, id]).firstOrNull;
  List<J> get sites => _rows("kind='site'");
  List<J> get allPoints => _rows("kind='point'");
  List<J> get allPeople => _rows("kind='person'");
  String get siteId => settings['siteId'] ?? '';
  J get site => get('site', siteId) ?? {};
  List<J> get points => allPoints.where((p) => p['siteId'] == siteId).toList();
  List<J> get people =>
      allPeople.where((p) => p['siteId'] == siteId).toList()
        ..sort((a, b) => (a['order'] ?? 0).compareTo(b['order'] ?? 0));
  static const _active =
      "kind='record' AND json_extract(data,'\$.deleted') IS NULL";
  List<J> records(DateTime from, DateTime to, {String? siteId}) => _rows(
    "$_active AND json_extract(data,'\$.siteId')=? AND json_extract(data,'\$.measured')>=? AND json_extract(data,'\$.measured')<? ORDER BY json_extract(data,'\$.measured') DESC",
    [
      siteId ?? this.siteId,
      midnight(from).millisecondsSinceEpoch,
      midnight(to, 1).millisecondsSinceEpoch,
    ],
  );
  List<J> pending({bool allSites = false}) => _rows(
    "$_active AND json_extract(data,'\$.closed') IS NULL AND json_extract(data,'\$.result') IN ('low','high') ${allSites ? '' : "AND json_extract(data,'\$.siteId')=?"} ORDER BY json_extract(data,'\$.entered')",
    allSites ? [] : [siteId],
  );
  J? forTask(String taskId) => _rows(
    "$_active AND json_extract(data,'\$.taskId')=?",
    [taskId],
  ).firstOrNull;
  List<J> get trash => _rows(
    "kind='record' AND json_extract(data,'\$.deleted') IS NOT NULL ORDER BY json_extract(data,'\$.deleted') DESC",
  );

  void _write(String kind, J item) {
    _sql.execute(
      'INSERT INTO items(kind,id,data) VALUES(?,?,?) ON CONFLICT(kind,id) DO UPDATE SET data=excluded.data',
      [kind, item['id'], jsonEncode(item)],
    );
  }

  void _drop(String kind, String id) =>
      _sql.execute('DELETE FROM items WHERE kind=? AND id=?', [kind, id]);
  void remove(String kind, String id) {
    _drop(kind, id);
    if (kind != 'draft') notifyListeners();
  }

  void configure(J changes) {
    final next = {...settings, ...changes}..removeWhere((_, v) => v == null);
    _write('settings', next);
    settings = next;
    notifyListeners();
  }

  void setup(J site, J point) {
    final next = {...settings, 'siteId': site['id'], 'onboarded': true};
    _transaction(() {
      _write('site', site);
      _write('point', point);
      _write('settings', next);
      _generate([point], DateTime.now(), DateTime.now());
    });
    settings = next;
    notifyListeners();
  }

  void put(String kind, J obj) {
    if (kind == 'point' || kind == 'site') {
      final now = DateTime.now();
      _transaction(() {
        _write(kind, obj);
        final affected = kind == 'point'
            ? [obj]
            : allPoints.where((p) => p['siteId'] == obj['id']).toList();
        for (final p in affected) {
          final ids = (p['rules'] as List)
              .where((r) => r['enabled'] != false)
              .map((r) => r['id'])
              .toSet();
          for (final t in _rows(
            "kind='task' AND json_extract(data,'\$.pointId')=? AND json_extract(data,'\$.end')>=?",
            [p['id'], now.millisecondsSinceEpoch],
          )) {
            if (t['unavailable'] != null || forTask(t['id']) != null) continue;
            if (p['enabled'] == false ||
                obj['enabled'] == false ||
                !ids.contains(t['ruleId']) ||
                t['start'] > now.millisecondsSinceEpoch) {
              _write('task', {...t, 'cancelled': true});
            }
          }
        }
        _generate(affected, now, now);
      });
    } else {
      _write(kind, obj);
    }
    if (kind != 'draft') notifyListeners();
  }

  void _generate(List<J> points, DateTime from, DateTime to) {
    if (points.isEmpty) return;
    final active = sites
        .where((s) => s['enabled'] != false)
        .map((s) => s['id'])
        .toSet();
    final insert = _sql.prepare(
      """INSERT INTO items(kind,id,data) VALUES('task',?,?)
       ON CONFLICT(kind,id) DO UPDATE SET data=excluded.data WHERE json_extract(items.data,'\$.cancelled')=1""",
    );
    try {
      for (final p in points) {
        if (p['enabled'] == false || !active.contains(p['siteId'])) continue;
        for (final rule in p['rules']) {
          for (
            var d = midnight(from);
            !d.isAfter(midnight(to));
            d = midnight(d, 1)
          ) {
            final t = occurrence(p, rule, d);
            if (t != null) insert.execute([t['id'], jsonEncode(t)]);
          }
        }
      }
    } finally {
      insert.dispose();
    }
  }

  List<J> tasks(DateTime from, DateTime to, {String? siteId}) {
    final site = siteId ?? this.siteId;
    final tomorrow = midnight(DateTime.now(), 1);
    if (!midnight(to).isBefore(tomorrow)) {
      _transaction(
        () => _generate(
          allPoints.where((p) => p['siteId'] == site).toList(),
          from.isBefore(tomorrow) ? tomorrow : from,
          to,
        ),
      );
    }
    return _rows(
      "kind='task' AND json_extract(data,'\$.siteId')=? AND json_extract(data,'\$.day') BETWEEN ? AND ? AND json_extract(data,'\$.cancelled') IS NOT 1 ORDER BY json_extract(data,'\$.start')",
      [site, dayKey(from), dayKey(to)],
    );
  }

  /// Backfill days the device was offline before allowing edits to today's rules.
  void maintain() {
    final today = midnight(DateTime.now());
    final last = DateTime.tryParse(settings['through'] ?? '') ?? today;
    final next = {...settings, 'through': dayKey(today)};
    _transaction(() {
      _generate(allPoints, last.isAfter(today) ? today : last, today);
      _write('settings', next);
    });
    settings = next;
    for (final r in trash) {
      if (epoch - r['deleted'] >= const Duration(days: 30).inMilliseconds) {
        purge(r['id']);
      }
    }
  }

  void commit(J record, String draftId) {
    final next = {
      ...settings,
      'lastPoint': record['pointId'],
      'lastOperator': record['operator'],
    };
    _transaction(() {
      _write('record', record);
      _drop('draft', draftId);
      _write('settings', next);
    });
    settings = next;
    notifyListeners();
  }

  void deleteRecord(String id) {
    final r = get('record', id)!;
    _transaction(() {
      _write('record', {...r, 'deleted': epoch});
    });
    notifyListeners();
  }

  void restoreRecord(String id) {
    final r = get('record', id)!;
    if (r['taskId'] != null && forTask(r['taskId']) != null) {
      throw StateError('Duplicate task');
    }
    _transaction(() {
      if (r['taskId'] != null) {
        final t = get('task', r['taskId']);
        if (t == null || t['unavailable'] != null) {
          throw StateError('Task conflict');
        }
        t.remove('cancelled');
        for (final field in ['point', 'start', 'end']) {
          if (r[field] != null) t[field] = r[field];
        }
        _write('task', t);
      }
      _write('record', r..remove('deleted'));
    });
    notifyListeners();
  }

  void purge(String id) {
    final r = get('record', id);
    if (r == null || r['deleted'] == null) return;
    _transaction(() {
      _drop('record', id);
      _drop('draft', 'incident:$id');
    });
    cleanPhotos();
    notifyListeners();
  }

  File photo(String name, {bool thumb = false}) {
    if (!RegExp(r'^[\w-]+\.[A-Za-z0-9]+$').hasMatch(name)) {
      throw const FormatException('Bad photo name');
    }
    return File('${root.path}/photos/${thumb ? "thumb_" : ""}$name');
  }

  void cleanPhotos() {
    final used = <String>{};
    for (final row in _sql.select(
      """SELECT pics.value FROM items, json_each(items.data,'\$.photos') pics WHERE kind IN ('record','draft')""",
    )) {
      used.add(row['value']);
      used.add("thumb_${row['value']}");
    }
    for (final file in Directory('${root.path}/photos').listSync()) {
      if (file is File && !used.contains(file.uri.pathSegments.last)) {
        file.deleteSync();
      }
    }
  }

  void snapshot(Directory dest) {
    dest.createSync(recursive: true);
    _sql.execute("VACUUM INTO ?", ['${dest.path}/ledger.db']);
  }

  void replace(Directory verified) {
    if (!File('${verified.path}/ledger.db').existsSync()) {
      throw const FormatException('Missing database');
    }
    if (_previous.existsSync()) _previous.deleteSync(recursive: true);
    _sql.dispose();
    try {
      root.renameSync(_previous.path);
      verified.renameSync(root.path);
      _open();
    } catch (_) {
      if (_previous.existsSync()) {
        if (root.existsSync()) root.renameSync(verified.path);
        _previous.renameSync(root.path);
      }
      _open();
      rethrow;
    }
    // From here the swap has committed. Retry stale cleanup on next launch.
    for (final old in [_previous, Directory('${root.parent.path}/exports')]) {
      try {
        if (old.existsSync()) old.deleteSync(recursive: true);
      } on FileSystemException catch (_) {}
    }
    notifyListeners();
  }

  void reset() {
    final blank = root.parent.createTempSync('reset');
    final temp = Store(blank);
    temp.dispose();
    replace(blank);
  }

  @override
  void dispose() {
    _sql.dispose();
    super.dispose();
  }
}
