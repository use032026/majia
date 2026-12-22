import 'dart:io';

import 'package:cocfx/reminders.dart';
import 'package:cocfx/settings.dart';
import 'package:cocfx/store.dart';
import 'package:cocfx/ui.dart';
import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory sandbox;
  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('cocfx-settings-');
    db = Store(Directory('${sandbox.path}/current'));
  });
  tearDown(() {
    db.dispose();
    sandbox.deleteSync(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    bool chinese = false,
    double scale = 1,
    Size size = const Size(390, 844),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ledgerTheme(chinese ? Brightness.dark : Brightness.light),
        locale: Locale(chinese ? 'zh' : 'en'),
        supportedLocales: const [Locale('en'), Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const Scaffold(body: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(
    WidgetTester tester,
    String text, {
    bool scroll = true,
  }) async {
    final element = find.text(text).first;
    if (scroll) {
      if (find.text(text).evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          find.text(text),
          220,
          scrollable: find.byType(Scrollable).first,
        );
      } else {
        await tester.ensureVisible(element);
      }
      await tester.pumpAndSettle();
    }
    await tester.tap(element);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'First setup validates both limits, translates units without rounding and schedules today',
    (t) async {
      await open(t);
      await tap(t, 'Checkpoints & schedules');
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(4));
      await t.enterText(fields.at(2), '5');
      await t.enterText(fields.at(3), '0');
      await tap(t, 'Save');
      expect(find.text('Must be at least the minimum'), findsOneWidget);
      expect(db.sites, isEmpty);
      await t.enterText(fields.at(2), '-0,7');
      await tap(t, '°F');
      expect(t.widget<TextField>(fields.at(2)).controller!.text, '30.74');
      await tap(t, 'Save');
      expect(db.site['name'], 'My store');
      final point = db.points.single;
      expect(point['unit'], 'F');
      expect(point['rules'].single['fromDay'], dayKey(DateTime.now()));
      expect(point['rules'].single['toDay'], isNull);
      expect(point['low'], -.7);
      expect(point['high'], 0);
      expect(
        db.tasks(DateTime.now(), DateTime.now()).single['pointId'],
        point['id'],
      );
      expect(db.settings['onboarded'], true);
      expect(find.byType(PointPage), findsNothing);
    },
  );

  testWidgets(
    'Schedule sheet, date wheel and editor cancel without mutation, then persist two rules',
    (t) async {
      await open(t);
      await tap(t, 'Checkpoints & schedules');
      await tap(t, 'Add schedule');
      await tap(t, 'Window opens');
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      await tap(t, 'Cancel', scroll: false);
      await tap(t, 'Window opens');
      await t.tapAt(const Offset(20, 70));
      await t.pumpAndSettle();
      expect(find.byType(CupertinoDatePicker), findsNothing);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(db.points, isEmpty);
      await tap(t, 'Add schedule');
      await tap(t, 'Weekdays');
      await tap(t, 'Reminder');
      await tap(t, 'Cancel', scroll: false);
      await tap(t, 'Reminder');
      await tap(t, '10 min before', scroll: false);
      await tap(t, 'Done');
      await tap(t, 'Save');
      final rules = db.points.single['rules'] as List;
      expect(rules.length, 2);
      expect(rules.last['days'], [1, 2, 3, 4, 5]);
      expect(rules.last['offset'], 10);
      expect(rules.first['offset'], isNull);
    },
  );

  testWidgets(
    'Chinese large dark compact layout supports manual-only points, inactive lock denial and operator creation',
    (t) async {
      await open(t, chinese: true, scale: 1.5, size: const Size(320, 568));
      await tap(t, '检查点与计划');
      await tap(t, '冷藏');
      await tap(t, '冷冻', scroll: false);
      await tap(t, '暂不设置计划');
      await tap(t, '保存并开始巡检');
      expect(db.points.single['type'], 'freezer');
      expect(db.points.single['rules'], isEmpty);
      await tap(t, '操作人员');
      await tap(t, '添加操作人员');
      await t.enterText(find.byType(TextField).first, '阿青');
      await tap(t, '保存');
      expect(db.people.single['name'], '阿青');
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await tap(t, '应用锁');
      expect(db.settings['locked'], isNot(true));
    },
  );

  testWidgets(
    'Choosing system appearance clears override, cancel never persists',
    (t) async {
      await open(t);
      await tap(t, 'Appearance');
      await tap(t, 'Cancel', scroll: false);
      expect(db.settings.containsKey('theme'), isFalse);
      await tap(t, 'Appearance');
      await tap(t, 'Dark', scroll: false);
      expect(db.settings['theme'], 'dark');
      await tap(t, 'Appearance');
      await t.tap(find.text('Use system').last);
      await t.pumpAndSettle();
      expect(db.settings.containsKey('theme'), isFalse);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Switching sites isolates checkpoints, editing limits leaves active task snapshot intact',
    (t) async {
      await open(t);
      await tap(t, 'Checkpoints & schedules');
      await tap(t, 'Save');
      final first = db.siteId;
      await tap(t, 'Sites');
      await tap(t, 'Add site');
      await t.enterText(find.byType(TextField).first, 'Second kitchen');
      await tap(t, 'Save and switch');
      expect(db.site['name'], 'Second kitchen');
      expect(db.points, isEmpty);
      await tap(t, 'My store');
      expect(db.siteId, first);
      await tap(t, 'Checkpoints & schedules');
      await tap(t, 'Fridge 1');
      await t.enterText(find.byType(TextField).at(2), '4');
      await tap(t, 'Save');
      expect(db.points.single['high'], 4);
      expect(
        db.tasks(DateTime.now(), DateTime.now()).single['point']['high'],
        isNull,
      );
    },
  );

  testWidgets(
    'Permanent removal can be cancelled and reopened, restore keeps actions',
    (t) async {
      await open(t);
      await tap(t, 'Checkpoints & schedules');
      await tap(t, 'Save');
      final point = db.points.single;
      db.put('record', {
        'id': 'reading',
        'siteId': db.siteId,
        'point': point,
        'pointId': point['id'],
        'unit': 'C',
        'measured': epoch,
        'entered': epoch,
        'operator': 'staff',
        'value': 2.5,
        'result': 'log',
        'photos': [],
        'actions': [
          {'at': epoch, 'text': 'Check again', 'operator': 'staff'},
        ],
      });
      db.deleteRecord('reading');
      await t.pumpAndSettle();
      await tap(t, 'Recently deleted');
      await tap(t, 'Delete forever');
      await tap(t, 'Cancel', scroll: false);
      expect(db.trash.single['id'], 'reading');
      await tap(t, 'Restore');
      expect(db.trash, isEmpty);
      expect(
        db.get('record', 'reading')!['actions'].single['text'],
        'Check again',
      );
      db.deleteRecord('reading');
      await t.pumpAndSettle();
      await tap(t, 'Delete forever');
      await t.tap(find.text('Delete forever').last);
      await t.pumpAndSettle();
      expect(db.get('record', 'reading'), isNull);
      expect(t.takeException(), isNull);
    },
  );

  test(
    'Reminders use fixed civil bounds and the stored task instant after travel',
    () {
      final oldMidnight = DateTime(2030, 1, 1, 17).millisecondsSinceEpoch;
      final J rule = {
        'id': 'rule',
        'enabled': true,
        'days': [1, 2, 3, 4, 5, 6, 7],
        'from': oldMidnight,
        'to': oldMidnight,
        'fromDay': '2030-01-02',
        'toDay': '2030-01-02',
        'start': 540,
        'end': 600,
        'offset': 15,
      };
      final J point = {
        'id': 'p',
        'name': 'Freezer',
        'siteId': 's',
        'enabled': true,
        'rules': [rule],
      };
      db.setup({'id': 's', 'name': 'Bakery', 'enabled': true}, point);
      final clock = DateTime(2030, 1, 2, 3);
      final planned = occurrence(point, rule, clock)!;
      expect(
        localTime(reminderQueue(db, clock).single['at']),
        DateTime(2030, 1, 2, 8, 45),
      );
      final frozen = {
        ...planned,
        'start': DateTime(2030, 1, 2, 12).millisecondsSinceEpoch,
        'end': DateTime(2030, 1, 2, 13).millisecondsSinceEpoch,
      };
      db.put('task', frozen);
      final scheduled = reminderQueue(db, DateTime(2030, 1, 2, 10)).single;
      expect(localTime(scheduled['at']), DateTime(2030, 1, 2, 11, 45));
      expect(scheduled['body'], '12:00');
      db.put('task', {...frozen, 'cancelled': true});
      expect(reminderQueue(db, DateTime(2030, 1, 2, 10)), isEmpty);
    },
  );

  testWidgets(
    'Editing a point preserves dates and compares overlapping schedules by civil day',
    (t) async {
      await open(t);
      await tap(t, 'Checkpoints & schedules');
      await tap(t, 'Save');
      final point = db.points.single;
      final first = point['rules'].single as J;
      final old = DateTime(2030, 1, 1, 17).millisecondsSinceEpoch;
      db.put('point', {
        ...point,
        'rules': [
          {
            ...first,
            'from': old,
            'to': old,
            'fromDay': '2030-01-02',
            'toDay': '2030-01-02',
          },
          {
            ...first,
            'id': 'legacy',
            'from': old,
            'to': old,
            'fromDay': null,
            'toDay': null,
          },
        ],
      });
      await t.pumpAndSettle();
      await tap(t, 'Checkpoints & schedules');
      await tap(t, 'Fridge 1');
      await tap(t, 'Daily  All day');
      await tap(t, 'Start date');
      expect(
        t
            .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
            .initialDateTime,
        DateTime(2030, 1, 2),
      );
      await tap(t, 'Cancel', scroll: false);
      await tap(t, 'Done');
      await tap(t, 'Save');
      expect(find.byType(PointPage), findsNothing);
      final saved = db.points.single['rules'] as List;
      expect(saved.first['fromDay'], '2030-01-02');
      expect(saved.first['toDay'], '2030-01-02');
      expect(saved.first['from'], old);
      expect(saved.first['to'], old);
      expect(saved.last['fromDay'], '2030-01-01');
      expect(saved.last['toDay'], '2030-01-01');
    },
  );
}
