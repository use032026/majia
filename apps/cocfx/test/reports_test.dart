import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:cocfx/history.dart';
import 'package:cocfx/report_data.dart';
import 'package:cocfx/reports.dart';
import 'package:cocfx/store.dart';
import 'package:cocfx/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory folder;
  late J record, task, point;
  late DateTime today;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('cocfx-reports-');
    db = Store(Directory('${folder.path}/current'));
    today = midnight(DateTime.now());
    point = {
      'id': 'p',
      'name': '操作台, "A"',
      'unit': 'F',
      'type': 'core',
      'siteId': 's',
      'rules': [],
      'low': 0,
      'high': 5,
    };
    db.setup({'id': 's', 'name': '店铺'}, point);
    task = {
      'id': 't',
      'day': dayKey(today),
      'siteId': 's',
      'pointId': 'p',
      'point': point,
      'start': today.millisecondsSinceEpoch,
      'end': today.millisecondsSinceEpoch + 1,
    };
    record = {
      ...task,
      'id': 'r',
      'taskId': 't',
      'value': 10.0,
      'measured': today.millisecondsSinceEpoch,
      'entered': epoch,
      'late': true,
      'result': 'high',
      'note': '=1+2',
      'operator': 'Alex',
      'photos': ['photo.jpg'],
      'closed': epoch,
      'actions': [
        {'at': epoch, 'text': '检查设备', 'operator': 'Alex'},
      ],
      'rechecks': [
        {
          'at': epoch,
          'value': 0.0,
          'result': 'ok',
          'operator': 'Alex',
          'note': '复测',
        },
      ],
      'revisions': [],
    };
    db.put('task', task);
    db.put('record', record);
  });
  tearDown(() {
    db.dispose();
    folder.deleteSync(recursive: true);
  });

  test('scheduled and unscheduled readings have distinct denominators', () {
    db.put('task', {...task, 'id': 'missed', 'end': 0});
    db.put('task', {...task, 'id': 'skipped', 'unavailable': 'closed'});
    db.put('task', {...task, 'id': 'future', 'end': epoch + 100000});
    db.put('record', {
      ...record,
      'id': 'extra',
      'taskId': null,
      'result': 'ok',
      'late': false,
    });
    final data = ReportData.load(today, today);
    expect(data.done, 1);
    expect(data.completion, '25%');
    expect(data.exceptionRate, '50%');
    expect(data.late, 1);
    expect(data.missed, 1);
    expect(data.unavailable, 1);
    expect(data.misses.length, 2);
    db.deleteRecord('r');
    expect(ReportData.load(today, today).done, 0);
  });
  test('across midnight, a task appears once on its planned day', () {
    final yesterday = midnight(today, -1);
    db.put('task', {...task, 'day': dayKey(yesterday)});
    expect(ReportData.load(yesterday, yesterday).records.single['id'], 'r');
    expect(ReportData.load(today, today).records, isEmpty);
    expect(ReportData.load(yesterday, today).records.length, 1);
  });
  test(
    'corrections preserve snapshots, values, result, operator and late flag',
    () {
      expect(
        () => revise(record, {'value': 4}, ' ', epoch),
        throwsFormatException,
      );
      expect(
        () => revise(record, {}, 'no changes', epoch),
        throwsFormatException,
      );
      expect(
        () => revise(record, {'measured': epoch + 10000}, 'future', epoch),
        throwsFormatException,
      );
      db.put('point', {...point, 'high': 3});
      final fixed = revise(
        record,
        {'value': 4, 'operator': 'Kim', 'late': false},
        '探针读数误写',
        epoch,
      );
      expect(record['value'], 10);
      expect(fixed['result'], 'ok');
      expect(fixed['late'], isTrue);
      expect(fixed['closed'], isNull);
      expect(fixed['point']['high'], 5);
      expect(fixed['rechecks'], record['rechecks']);
      expect(maps(fixed['revisions']).map((v) => v['field']), [
        'value',
        'result',
        'operator',
        'closed',
      ]);
      final again = revise(fixed, {'value': -2}, '修正', epoch);
      expect(again['result'], 'low');
      expect(again['revisions'].first['old'], 10);
      expect(again['revisions'].first['reason'], '探针读数误写');
    },
  );
  test(
    'UTF-8 CSV and PDF stream retain dates, notes, limits and optional details',
    () async {
      const text = ReportText(true);
      final options = <String, dynamic>{
        'site': '店铺',
        'period': '本周',
        'generated': text.date(epoch),
        'zh': true,
        'comma': false,
        'details': true,
        'revisions': true,
        'photos': true,
      };
      final edited = revise(record, {'value': 6}, '读数更正', epoch);
      final fields = text.cells(edited, options);
      expect(fields.length, text.headers.length);
      expect(fields[7], text.date(edited['measured']));
      expect(fields[8], text.date(edited['entered']));
      expect(fields[9], text.late);
      expect(fields[10], '42.8');
      expect(fields[11], '°F');
      expect(fields[12], '32.0');
      expect(fields[13], '41.0');
      expect(fields[19], contains('复测'));
      expect(fields[24], contains('读数更正'));
      expect(fields[25], 'photo.jpg');
      final bare = text.cells(edited, {
        ...options,
        'details': false,
        'revisions': false,
        'photos': false,
      });
      for (final i in [18, 19, 20, 21, 24, 25]) {
        expect(bare[i], isEmpty);
      }
      expect(
        csvLine(['-2.3', '+1+2', '@link', '  =A1']),
        '''"-2.3","'+1+2","'@link","'  =A1"''',
      );
      for (final pdf in [false, true]) {
        final port = ReceivePort();
        final stream = File('${folder.path}/rows-$pdf');
        final job = await Isolate.spawn(
          writeReport,
          (
            port.sendPort,
            {...options, 'pdf': pdf, 'stream': stream.path},
            [
              edited,
              {...task, 'unavailable': '无法检查'},
            ],
          ),
          onError: port.sendPort,
          onExit: port.sendPort,
        );
        final messages = await port.toListUntilExit();
        expect(messages.last, isTrue);
        job.kill();
        final bytes = await stream.readAsBytes();
        if (pdf) {
          final line = jsonDecode(utf8.decode(bytes).split('\n').first);
          expect(line['title'], contains('42.8 °F'));
          expect(line['photos'], ['photo.jpg']);
          expect(line['lines'].join(), contains('41.0 °F'));
        } else {
          expect(bytes.take(3), [239, 187, 191]);
          final csv = utf8.decode(bytes);
          expect(csv, contains('操作台, ""A""'));
          expect(csv, contains("'=1+2"));
          expect(csv, contains('无法检查'));
        }
      }
    },
  );
  testWidgets(
    'compact reports, expanded text, custom date, cancel and reopen',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          theme: ledgerTheme(Brightness.dark),
          home: const MediaQuery(
            data: MediaQueryData(
              size: Size(320, 568),
              textScaler: TextScaler.linear(1.5),
            ),
            child: Scaffold(body: ReportsPage()),
          ),
        ),
      );
      expect(find.text('100%'), findsOneWidget);
      await t.tap(find.text('Custom'));
      await t.pumpAndSettle();
      for (int i = 0; i < 2; i++) {
        await t.tap(find.text('Start'));
        await t.pumpAndSettle();
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
      await t.scrollUntilVisible(find.text('Export CSV'), 250);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'history actions search, correction, cancel delete, confirm and restore',
    (t) async {
      t.view.physicalSize = const Size(375, 812);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      db.put('record', {...record, 'photos': []});
      await t.pumpWidget(
        MaterialApp(
          theme: ledgerTheme(Brightness.light),
          home: const Scaffold(body: HistoryPage()),
        ),
      );
      await t.enterText(find.byType(TextField), 'missing');
      await t.pumpAndSettle();
      expect(find.text('No matching readings'), findsOneWidget);
      await t.enterText(find.byType(TextField), '检查设备');
      await t.pumpAndSettle();
      expect(find.text('50.0 °F'), findsOneWidget);
      await t.tap(find.text('50.0 °F'));
      await t.pumpAndSettle();
      expect(find.text('Reading details'), findsOneWidget);
      Future<void> tap(String text) async {
        await t.scrollUntilVisible(
          find.text(text),
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        await t.tap(find.text(text));
        await t.pumpAndSettle();
      }

      await tap('Correct reading');
      await t.enterText(find.byType(TextField).first, '32.0');
      await t.enterText(find.byType(TextField).last, 'Typing error');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      await tap('Save correction');
      expect(db.get('record', 'r')!['result'], 'ok');
      expect(
        db.get('record', 'r')!['revisions'].first['reason'],
        'Typing error',
      );
      await tap('Delete reading');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(db.trash, isEmpty);
      await tap('Delete reading');
      await t.tap(find.text('Delete'));
      await t.pumpAndSettle();
      expect(db.trash.length, 1);
      expect(find.text('No matching readings'), findsOneWidget);
      db.restoreRecord('r');
      await t.pumpAndSettle();
      expect(find.text('32.0 °F'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}

extension on ReceivePort {
  Future<List<dynamic>> toListUntilExit() async {
    final all = <dynamic>[];
    await for (final item in this) {
      if (item == null) break;
      all.add(item);
    }
    close();
    return all;
  }
}
