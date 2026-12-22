import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:cocfx/backup.dart';
import 'package:cocfx/reminders.dart';
import 'package:cocfx/services.dart';
import 'package:cocfx/store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/sqlite3.dart';

Future<J> _stage(File zip, Directory stage) =>
    Isolate.run(() => unpackBackup(zip, stage));

void main() {
  late Directory sandbox;
  late Store store;
  late J point, record;
  late File zip;
  late Directory staged;
  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('cocfx-ledger-test-');
    store = Store(Directory('${sandbox.path}/live'));
    zip = File('${sandbox.path}/sample.zip');
    staged = Directory('${sandbox.path}/staged');
    final now = DateTime.now();
    point = {
      'id': 'p',
      'name': '冷棚',
      'siteId': 's',
      'unit': 'C',
      'low': 0,
      'high': 5,
      'type': 'fridge',
      'enabled': true,
      'rules': [
        {
          'id': 'r',
          'days': [1, 2, 3, 4, 5, 6, 7],
          'from': midnight(now).millisecondsSinceEpoch,
          'start': 480,
          'end': 720,
          'offset': 15,
          'enabled': true,
        },
      ],
    };
    store.setup({'name': 'Kitchen', 'id': 's', 'enabled': true}, point);
    final task = store.tasks(now, now).single;
    record = {
      'id': 'reading',
      'taskId': task['id'],
      'pointId': 'p',
      'point': point,
      'siteId': 's',
      'entered': epoch,
      'measured': epoch,
      'value': 8.3,
      'operator': 'Leo',
      'note': 'Note',
      'result': 'high',
      'actions': [
        {'at': epoch, 'text': 'Inspect'},
      ],
      'rechecks': [
        {'at': epoch, 'value': 4.0},
      ],
      'photos': ['x.jpg'],
      'revisions': [],
      'followUp': epoch + Duration.millisecondsPerHour,
    };
    store.commit(record, 'n');
    store.photo('x.jpg').writeAsBytesSync([1, 2, 3]);
    store.photo('x.jpg', thumb: true).writeAsBytesSync([4, 5, 6]);
    store.configure({'locked': true, 'theme': 'light', 'language': 'zh'});
  });
  tearDown(() {
    store.dispose();
    sandbox.deleteSync(recursive: true);
  });
  Future<void> backup() async {
    final directory = sandbox.createTempSync('snap');
    store.snapshot(directory);
    await packBackup(directory, store.root, zip);
  }

  test('restore verified SQLite rows, snapshots, settings, attachments, trash and drafts after reset', () async {
    store.put('person', {'id': 'person', 'siteId': 's', 'name': 'Leo'});
    store.put('draft', {
      'id': 'draft',
      'photos': ['x.jpg'],
      'value': '-1.',
    });
    store.put('record', {...record, 'id': 'older', 'taskId': null});
    store.deleteRecord('older');
    store.photo('orphan.jpg').writeAsBytesSync([8]);
    store.put('point', {...point, 'high': 9});
    await backup();
    final stats = await _stage(zip, staged);
    expect(stats, containsPair('site', 1));
    expect(stats, containsPair('record', 2));
    expect(stats, containsPair('photo', 1));
    expect(stats, containsPair('locked', true));
    store.reset();
    expect(store.sites, isEmpty);
    expect(store.photo('x.jpg').existsSync(), false);
    store.replace(Directory('${staged.path}/verified'));
    expect(store.people.single['name'], 'Leo');
    expect(store.pending().single, {
      ...record,
      'rechecks': [
        {...record['rechecks'].single as J, 'result': 'ok'},
      ],
    });
    expect(store.settings['language'], 'zh');
    expect(store.get('draft', 'draft')?['value'], '-1.');
    expect(store.points.single['high'], 9);
    expect(store.trash.single['id'], 'older');
    expect(store.photo('x.jpg').readAsBytesSync(), [1, 2, 3]);
    expect(store.photo('x.jpg', thumb: true).readAsBytesSync(), [4, 5, 6]);
    expect(store.photo('orphan.jpg').existsSync(), isFalse);
  });

  for (final change in [
    'version',
    'counts',
    'photo',
    'digest',
    'traversal',
    'broken relation',
    'truncated',
  ]) {
    test('reject $change while preserving live data', () async {
      await backup();
      final initial = ZipDecoder().decodeBytes(zip.readAsBytesSync());
      final entries = {for (final entry in initial) entry.name: entry.content};
      final J manifest = jsonDecode(utf8.decode(entries['manifest.json']!));
      switch (change) {
        case 'version':
          manifest['version'] = 999;
        case 'counts':
          manifest['counts']['site'] = 55;
        case 'photo':
          entries.remove('photos/x.jpg');
        case 'digest':
          entries['photos/x.jpg'] = utf8.encode('bogus');
        case 'traversal':
          entries['photos/../../outside'] = utf8.encode('unexpected');
        case 'broken relation':
          final file = File('${sandbox.path}/copy.db')
            ..writeAsBytesSync(entries['ledger.db']!);
          final connection = sqlite3.open(file.path);
          connection.execute("DELETE FROM items WHERE kind='point'");
          connection.dispose();
          entries['ledger.db'] = file.readAsBytesSync();
          manifest['counts']['point'] = 0;
          manifest['sha256']['ledger.db'] = sha256
              .convert(entries['ledger.db']!)
              .toString();
      }
      entries['manifest.json'] = utf8.encode(jsonEncode(manifest));
      final archive = Archive();
      for (final e in entries.entries) {
        archive.add(ArchiveFile.bytes(e.key, e.value));
      }
      final data = ZipEncoder().encode(archive);
      zip.writeAsBytesSync(change == 'truncated' ? data.sublist(0, 60) : data);
      await expectLater(unpackBackup(zip, staged), throwsFormatException);
      expect(store.pending().single, record);
      expect(store.photo('x.jpg').readAsBytesSync(), [1, 2, 3]);
      expect(File('${sandbox.path}/outside').existsSync(), isFalse);
    });
  }

  test('schedule by nearest available occurrence, skip completed, deduplicate and cancel', () {
    final morning = midnight(DateTime.now());
    store.put('record', {
      ...record,
      'followUp': morning.millisecondsSinceEpoch + 3600000,
    });
    final queue = reminderQueue(store, morning, capacity: 3);
    expect(queue.first['id'], 'follow:reading');
    expect(queue[1]['body'], '08:00');
    expect(
      localTime(queue[1]['at']),
      midnight(morning, 1).add(const Duration(hours: 7, minutes: 45)),
    );
    expect(queue.map((e) => e['id']).toSet(), hasLength(3));
    store.put('record', {...record, 'closed': epoch});
    expect(
      reminderQueue(store, morning, capacity: 1).single['id'],
      startsWith('check:'),
    );
    store.configure({'reminders': false});
    expect(reminderQueue(store, morning), isEmpty);
    store.configure({'reminders': true});
    store.put('point', {...point, 'enabled': false});
    expect(reminderQueue(store, morning), isEmpty);
  });

  test(
    'older backup is re-indexed with the current schema before replacement',
    () async {
      final snapshot = sandbox.createTempSync('v1');
      store.snapshot(snapshot);
      final sql = sqlite3.open('${snapshot.path}/ledger.db');
      for (final row in sql.select(
        "SELECT name FROM sqlite_master WHERE type='index' AND sql IS NOT NULL",
      )) {
        sql.execute('DROP INDEX "${row['name']}"');
      }
      sql.userVersion = 1;
      sql.dispose();
      await packBackup(snapshot, store.root, zip);
      await _stage(zip, staged);
      final ready = Directory('${staged.path}/verified');
      final check = sqlite3.open(
        '${ready.path}/ledger.db',
        mode: OpenMode.readOnly,
      );
      expect(check.userVersion, Store.schema);
      expect(
        check.select("SELECT name FROM sqlite_master WHERE name='active_task'"),
        hasLength(1),
      );
      check.dispose();
      store.replace(ready);
      expect(store.pending().single['rechecks'].single['result'], 'ok');
    },
  );

  testWidgets(
    'backup and erase dialogs cancel cleanly, reopen and require a second decision',
    (tester) async {
      db = store;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('cocfx/device'),
        (_) async => true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () => createBackup(context),
                    child: const Text('Backup'),
                  ),
                  TextButton(
                    onPressed: () => eraseAll(context),
                    child: const Text('Erase'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      for (var i = 0; i < 2; i++) {
        await tap('Backup');
        expect(find.textContaining('unencrypted'), findsOneWidget);
        await tap('Cancel');
      }
      await tap('Erase');
      await tap('Cancel');
      await tap('Erase');
      await tap('Continue');
      await tap('Cancel');
      expect(store.pending().single, record);
      await tap('Erase');
      await tap('Continue');
      await tap('Erase permanently');
      expect(store.sites, isEmpty);
      expect(store.photo('x.jpg').existsSync(), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'denied permissions do not discard scheduled tasks or force authentication',
    (tester) async {
      db = store;
      const channel = MethodChannel('cocfx/device');
      final methods = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        methods.add(call);
        return false;
      });
      expect(await authenticate('Unlock'), false);
      expect(await scheduleReminders(request: true), false);
      expect(methods.last.arguments['request'], isTrue);
      expect(store.pending().single, record);
      store.configure({'reminders': false});
      expect(await scheduleReminders(), false);
      expect(methods.last.arguments['request'], isFalse);
      expect(methods.last.arguments['items'], isEmpty);
    },
  );
}
