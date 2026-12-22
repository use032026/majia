import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:cocfx/history.dart';
import 'package:cocfx/store.dart';
import 'package:cocfx/today.dart';
import 'package:cocfx/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

void _sqlite() {
  if (Platform.isIOS) {
    open.overrideFor(
      OperatingSystem.iOS,
      () => DynamicLibrary.open('/usr/lib/libsqlite3.dylib'),
    );
  }
}

Map<String, int> _seed(String path, DateTime today) {
  _sqlite();
  final root = Directory(path);
  final store = Store(root);
  store.put('site', {
    'id': 'shop',
    'name': '南岸咖啡',
    'enabled': true,
    'address': 'Main Street',
    'note': '',
  });
  store.configure({'siteId': 'shop', 'onboarded': true});
  store.dispose();

  final first = midnight(today, -499);
  final sql = sqlite3.open('$path/ledger.db');
  final insert = sql.prepare('INSERT INTO items(kind,id,data) VALUES(?,?,?)');
  void add(String kind, J row) =>
      insert.execute([kind, row['id'], jsonEncode(row)]);
  try {
    sql.execute('BEGIN IMMEDIATE');
    for (var i = 0; i < 100; i++) {
      final number = i.toString().padLeft(3, '0');
      final J rule = {
        'id': 'af209e4d-74af-4d65-ac64-000000000$number',
        'days': [1, 2, 3, 4, 5, 6, 7],
        'start': 0,
        'end': 1439,
        'enabled': true,
        'offset': null,
        'from': first.millisecondsSinceEpoch,
        'fromDay': dayKey(first),
        'to': null,
        'toDay': null,
      };
      final J point = {
        'id': '0cb7603d-d091-43fd-b78e-000000000$number',
        'siteId': 'shop',
        'name': 'Chiller $number',
        'location': '后厨 ${i ~/ 10 + 1} 区',
        'type': 'fridge',
        'unit': 'C',
        'low': 0.0,
        'high': 5.0,
        'enabled': true,
        'note': '交班前检查温度显示屏',
        'photo': 'optional',
        'personId': null,
        'rules': [rule],
      };
      add('point', point);
      for (var d = 0; d < 500; d++) {
        final day = midnight(first, d);
        final task = occurrence(point, rule, day)!;
        add('task', task);
        final measured = DateTime(
          day.year,
          day.month,
          day.day,
          8 + i ~/ 30,
          i % 30,
        ).millisecondsSinceEpoch;
        final value = (i + d) % 100 == 0 ? 6.2 : 1.5 + (i + d) % 30 / 10;
        final high = value > 5, closed = high && d < 499;
        add('record', {
          'id':
              'e9033407-9eea-4b49-a75e-${(d * 100 + i).toString().padLeft(12, '0')}',
          'siteId': 'shop',
          'pointId': point['id'],
          'point': point,
          'taskId': task['id'],
          'start': task['start'],
          'end': task['end'],
          'measured': measured,
          'entered': measured + 2000,
          'updated': measured + 3000,
          'late': false,
          'value': value,
          'result': result(value, point),
          'operator': i.isEven ? '小陈' : 'Alex',
          'note': '开店巡检，已核实设备编号 $number',
          'photos': [],
          'actions': [
            if (closed)
              {'at': measured + 3000, 'operator': 'Alex', 'text': '调整设备'},
          ],
          'rechecks': [],
          'revisions': [],
          'followUp': null,
          'closed': closed ? measured + 3000 : null,
        });
      }
    }
    sql.execute('COMMIT');
    return {
      for (final r in sql.select(
        'SELECT kind, count(*) AS n FROM items GROUP BY kind',
      ))
        r['kind'] as String: r['n'] as int,
    };
  } finally {
    insert.dispose();
    sql.dispose();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('100 checkpoints, 500 days, 50,000 scheduled readings', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('cocfx-volume-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final path = temp.path, today = midnight(DateTime.now());
    final counts = await Isolate.run(() => _seed(path, today));
    expect(counts, containsPair('point', 100));
    expect(counts, containsPair('task', 50000));
    expect(counts, containsPair('record', 50000));
    debugPrint(
      'CoCFX volume $counts, ${File("$path/ledger.db").lengthSync()} bytes',
    );

    _sqlite();
    db = Store(temp);
    addTearDown(db.dispose);
    final timer = Stopwatch();
    void start() => timer
      ..reset()
      ..start();
    void report(String name) {
      timer.stop();
      debugPrint('CoCFX volume $name ${timer.elapsedMicroseconds / 1000} ms');
    }

    Widget host(Widget body) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ledgerTheme(Brightness.light),
      home: Scaffold(body: SafeArea(child: body)),
    );

    start();
    await tester.pumpWidget(host(const TodayPage()));
    report('Today first widget frame');
    expect(find.text('100 of 100 logged'), findsOneWidget);

    start();
    final points = db.points;
    final pending = db.pending();
    final prior = db.tasks(midnight(today, -1), midnight(today, -1));
    final tasks = db.tasks(today, today);
    final completed = tasks
        .where((task) => db.forTask(task['id']) != null)
        .length;
    final readings = db.records(today, today);
    report('Today warm queries');
    expect(
      [
        points.length,
        pending.length,
        prior.length,
        tasks.length,
        completed,
        readings.length,
      ],
      [100, 1, 100, 100, 100, 100],
    );

    start();
    await tester.pumpWidget(host(const HistoryPage()));
    report('History first widget frame, 30 days');
    expect(find.textContaining('·  3000 readings'), findsOneWidget);
    final search = find.byType(TextField);
    await tester.showKeyboard(search);
    for (final (input, count) in [
      ('chiller', 3000),
      ('chiller 04', 300),
      ('chiller 042', 30),
    ]) {
      start();
      tester.testTextInput.enterText(input);
      await tester.pump();
      report('History input "$input" to widget frame');
      expect(find.textContaining('·  $count readings'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 5)));
}
