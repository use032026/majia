import 'dart:io';

import 'package:cocfx/store.dart';
import 'package:cocfx/report_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final today = midnight(DateTime.now());
  final site = {'id': 's', 'name': 'Bar', 'enabled': true};
  final rule = {
    'id': 'rule',
    'days': [1, 2, 3, 4, 5, 6, 7],
    'start': 0,
    'end': 1439,
    'from': midnight(today, -60).millisecondsSinceEpoch,
    'enabled': true,
  };
  final J point = {
    'id': 'p',
    'siteId': 's',
    'name': 'Fridge',
    'enabled': true,
    'rules': [rule],
    'low': 0,
    'high': 5,
    'unit': 'C',
    'type': 'fridge',
  };
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('cocfx_test');
    db = Store(Directory('${dir.path}/current'));
    db.setup(site, point);
  });
  tearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });
  test(
    'unrounded limits include bounds and support one-sided or absent limits',
    () {
      for (final n in [-40.1, 0.0, 5.0, 102.5]) {
        expect(toC(fromC(n, 'F'), 'F'), closeTo(n, 1e-10));
      }
      expect(result(toC(41, 'F'), point), 'ok');
      expect(result(toC(32, 'F'), point), 'ok');
      expect(result(5.001, point), 'high');
      expect(result(-.001, point), 'low');
      expect(result(40, {'low': 3}), 'ok');
      expect(result(-50, {'high': 0}), 'ok');
      expect(result(99, {}), 'log');
    },
  );
  test('midnight windows, weekday selection and missed statuses', () {
    final t = occurrence(point, {...rule, 'start': 1380, 'end': 60}, today)!;
    expect(
      localTime(t['end']),
      midnight(
        today,
        1,
      ).add(const Duration(hours: 1, seconds: 59, milliseconds: 999)),
    );
    expect(
      occurrence(point, {
        ...rule,
        'days': [today.weekday % 7 + 1],
      }, today),
      isNull,
    );
    expect(taskState(t, null, t['start'] - 1), 'upcoming');
    expect(taskState(t, null, t['end']), 'due');
    expect(taskState(t, null, t['end'] + 1), 'missed');
    expect(
      taskState({...t, 'unavailable': 'service'}, null, t['end'] + 1),
      'unavailable',
    );
  });
  test('month offline, range snapshot and no duplicate task', () {
    db.configure({'through': dayKey(midnight(today, -30))});
    db.maintain();
    db.maintain();
    db.put('point', {...point, 'high': 8});
    final tasks = db.tasks(midnight(today, -30), midnight(today, 1));
    expect(tasks.length, 32);
    expect(tasks.first['point']['high'], 5);
    expect(tasks[30]['point']['high'], 5);
    expect(tasks.last['point']['high'], 8);
  });
  test('draft persists, atomic save, trash cannot replace new reading', () {
    final t = db.tasks(today, today).single;
    final J r = {
      'id': '1',
      'taskId': t['id'],
      'siteId': 's',
      'measured': epoch,
      'value': 7.0,
      'result': 'high',
    };
    final root = db.root;
    db.put('draft', {'id': 'd', 'input': '7'});
    db.dispose();
    db = Store(root);
    expect(db.get('draft', 'd')?['input'], '7');
    db.commit(r, 'd');
    expect(db.get('draft', 'd'), isNull);
    expect(db.pending().single['id'], '1');
    expect(
      () => db.commit({...r, 'id': '2'}, 'd'),
      throwsA(isA<SqliteException>()),
    );
    db.deleteRecord('1');
    expect(db.records(today, today), isEmpty);
    db.restoreRecord('1');
    expect(db.forTask(t['id'])?['value'], 7.0);
    db.deleteRecord('1');
    db.commit({...r, 'id': '2'}, 'd');
    expect(() => db.restoreRecord('1'), throwsStateError);
    db.purge('1');
    expect(db.trash, isEmpty);
  });
  test(
    'v1 migration preserves task and rollback leaves original accessible',
    () {
      final root = db.root;
      final id = db.tasks(today, today).single['id'];
      db.dispose();
      final raw = sqlite3.open('${root.path}/ledger.db');
      for (final name in [
        'record_dates',
        'active_task',
        'task_dates',
        'open_incidents',
        'removed',
      ]) {
        raw.execute('DROP INDEX $name');
      }
      raw.userVersion = 1;
      raw.dispose();
      db = Store(root);
      expect(db.get('task', id)?['point']['high'], 5);
      final bad = dir.createTempSync('corrupt');
      File('${bad.path}/ledger.db').writeAsStringSync('incomplete');
      expect(() => db.replace(bad), throwsA(isA<SqliteException>()));
      expect(db.site['name'], 'Bar');
      db.reset();
      expect(db.sites, isEmpty);
    },
  );

  test('mixed unit limits ignore machine noise only', () {
    expect(result(toC(34.7, 'F'), {'high': 1.5}), 'ok');
    expect(result(toC(34.7, 'F'), {'low': 1.5}), 'ok');
    expect(result(1.5001, {'high': 1.5}), 'high');
    expect(limitDigits(2.96, 'C'), '2.96');
  });
  test('restoring after disabling a point recovers scheduled reports and incident drafts', () {
    final task = db.tasks(today, today).single;
    db.commit({
      'id': 'warm',
      'siteId': 's',
      'pointId': 'p',
      'taskId': task['id'],
      'point': point,
      'measured': epoch,
      'entered': epoch,
      'start': task['start'],
      'end': task['end'],
      'value': 8,
      'result': 'high',
    }, 'x');
    db.put('draft', {
      'id': 'incident:warm',
      'action': 'review',
      'photos': ['pending.jpg'],
    });
    db.photo('pending.jpg').writeAsBytesSync([1, 2]);
    db.deleteRecord('warm');
    db.put('point', {...point, 'enabled': false});
    expect(db.tasks(today, today), isEmpty);
    db.cleanPhotos();
    db.restoreRecord('warm');
    expect(ReportData.load(today, today).records.single['id'], 'warm');
    expect(db.get('draft', 'incident:warm')?['action'], 'review');
    expect(db.photo('pending.jpg').existsSync(), true);
    db.deleteRecord('warm');
    db.purge('warm');
    expect(db.get('draft', 'incident:warm'), isNull);
    expect(db.photo('pending.jpg').existsSync(), false);
  });
}
