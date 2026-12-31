import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:xjdfx/model.dart';
import 'package:xjdfx/store.dart';

const _intake = <String, dynamic>{'type': 'phone', 'problem': '屏幕碎裂'};
const _full = <String, dynamic>{
  ..._intake,
  'brand': 'PhoneMaker',
  'model': 'X-1',
  'customer': '小周',
  'phone': '010-55550000',
  'serial': 'abc_987',
  'imei': '88887777',
  'accessories': ['卡针', '充电线'],
  'charges': [
    {'type': 'part', 'name': '屏幕', 'price': 10010, 'quantity': 2, 'cost': 1000},
    {'type': 'labor', 'name': '人工', 'price': 500, 'quantity': 1},
  ],
  'payments': [
    {'type': 'deposit', 'amount': 2000},
  ],
};

void main() {
  late Directory root;
  late Store s;
  File media(String name) => File('${s.media.path}/$name');

  setUp(() {
    root = Directory.systemTemp.createTempSync('xjdfx-db-');
    s = Store.open(root);
  });
  tearDown(() {
    s.close();
    root.deleteSync(recursive: true);
  });
  void reopen() {
    s.close();
    s = Store.open(root);
  }

  test('new draft survives relaunch, invalid write rolls back numbering and history', () {
    s.saveDraft({'type': 'phone', 'problem': '', '_estimate': '12.'});
    reopen();
    expect(s.draft!['_estimate'], '12.');
    expect(() => s.save(s.draft!), throwsFormatException);
    expect(s.find(), isEmpty);
    expect(s.draft, isNotNull);
    final t = s.save(_intake);
    expect(t['number'], matches(RegExp(r'^\d{8}-001$')));
    expect(t.i('status'), 0);
    expect(t.rows('events').single.s('type'), 'create');
    expect(s.draft, isNull);
    s.configure({'prefix': '店-', 'language': 'zh', 'theme': 'dark'});
    expect(s.save({...t, 'number': 'forged'})['number'], t['number']);
    final second = s.save(_intake);
    expect(second['number'], matches(RegExp(r'^店-\d{8}-002$')));
    s.remove('ticket', second.s('id'));
    s.remove('ticket', second.s('id'), permanent: true);
    reopen();
    expect(s.settings.s('language'), 'zh');
    s.configure({'theme': null, 'language': null});
    reopen();
    expect(s.settings.containsKey('theme'), isFalse);
    expect(s.settings.containsKey('language'), isFalse);
    expect(s.save(_intake)['number'], endsWith('-003'));
  });

  test('pasted ticket numbers accept both list and detail prefixes', () {
    s.configure({'prefix': 'Fix-'});
    final first = s.save(_intake);
    final number = first.s('number');
    s.save({..._intake, 'problem': 'See $number for #parts'});
    for (final query in [
      '#$number',
      '# ${number.toUpperCase()}',
      '＃ $number',
    ]) {
      expect(s.find(search: query).single.s('id'), first.s('id'));
      expect(s.find(search: query, status: 5), isEmpty);
    }
    expect(s.find(search: '#parts').single.s('problem'), contains('#parts'));
    expect(s.find(search: '#'), hasLength(1));
    expect(s.find(search: '#%'), isEmpty);
  });

  test('ledger recalculates, invalid charge or payment never commits', () {
    var t = s.save(_full);
    expect(quote(t), 20520);
    expect(total(t), 20520);
    expect(due(t), 18520);
    expect(() => s.save({...t, 'finalPrice': -1}), throwsFormatException);
    expect(
      () => s.save({
        ...t,
        'payments': [
          {'amount': -1},
        ],
      }),
      throwsFormatException,
    );
    expect(
      () => s.save({
        ...t,
        'charges': [
          {'price': 99999999999999, 'quantity': 999999},
        ],
      }),
      throwsFormatException,
    );
    t = s.save({
      ...t,
      'charges': [t.rows('charges').last],
      'events': [],
    }, type: 'charge');
    expect(quote(t), 500);
    expect(due(t), -1500);
    t = s.save({...t, 'payments': [], 'finalPrice': 0}, type: 'payment');
    expect(due(t), 0);
    expect(t.rows('events').map((e) => e.s('type')), [
      'payment',
      'charge',
      'create',
    ]);
    expect(s.ticket(t.s('id')), t);
  });

  test('due today counts and searches share local open-ticket boundaries', () {
    final day = DateTime(2028, 12, 31);
    final noon = DateTime(2028, 12, 31, 12);
    final next = DateTime(2029);
    const tick = Duration(microseconds: 1);
    RowData add(DateTime d) =>
        s.save({..._intake, 'expectedAt': d.toIso8601String()});

    s.save(_intake);
    add(day.subtract(tick));
    final first = add(day.toUtc());
    // A legacy timestamp for 00:01 local, written in UTC-12.
    final shifted = day.toUtc().add(const Duration(hours: -12, minutes: 1));
    final second = s.save({
      ..._intake,
      'expectedAt': shifted.toIso8601String().replaceFirst('Z', '-12:00'),
    });
    final last = s.save({...add(next.subtract(tick)), 'status': 5});
    final tomorrow = add(next);
    for (final status in [6, 7]) {
      s.save({...add(noon), 'status': status});
    }
    s.save({...add(noon), 'archived': true});
    s.remove('ticket', add(noon).s('id'));
    reopen();
    final counts = s.counts(at: noon);
    expect(counts[Store.dueTodayCount], 3);
    expect(counts[Store.overdueCount], 3);
    expect(s.find(dueOn: noon, sort: 'due'), [first, second, last]);
    expect(
      s.find(dueOn: noon, status: 5, search: last.s('number')).single,
      last,
    );
    expect(s.find(dueOn: noon, status: 5, search: first.s('number')), isEmpty);
    expect(s.find(dueOn: noon, archived: true), isEmpty);
    expect(s.find(dueOn: noon, trash: true), isEmpty);
    expect(s.counts(at: next)[Store.dueTodayCount], 1);
    expect(s.find(dueOn: next).single, tomorrow);
  });

  test('due order and overdue counts distinguish a repeated local hour', () {
    // In New York these are 01:45 EDT and 01:15 EST on the same day.
    final first = s.save({
      ..._intake,
      'expectedAt': '2026-11-01T01:45:00-04:00',
    });
    final second = s.save({
      ..._intake,
      'expectedAt': '2026-11-01T01:15:00-05:00',
    });
    final between = DateTime.utc(2026, 11, 1, 6);
    expect(s.counts(at: between)[Store.overdueCount], 1);
    expect(s.find(sort: 'due'), [first, second]);
  });

  test('compact and space-separated backup dates use the card time', () {
    final later = s.save({..._intake, 'expectedAt': '20261231T150000'});
    final earlier = s.save({..._intake, 'expectedAt': '2026-12-31 13:00:00'});
    final now = DateTime(2026, 12, 31, 12);
    expect(s.counts(at: now)[Store.dueTodayCount], 2);
    expect(s.counts(at: now)[Store.overdueCount], 0);
    expect(s.find(dueOn: now, sort: 'due'), [earlier, later]);
  });

  test(
    'status jumps, archive visibility, overdue order and scoped searches',
    () {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      final t = s.save({
        ..._full,
        'expectedAt': yesterday.toIso8601String(),
        'reminderAt': tomorrow.toIso8601String(),
      });
      s.save({
        ..._intake,
        'type': 'tablet',
        'expectedAt': tomorrow.toIso8601String(),
      });
      s.save(_intake);
      expect(s.counts()[-1], 1);
      expect(s.counts()[0], 3);
      expect(s.find(late: true).single, t);
      expect(s.find(sort: 'due', limit: 1).single, t);
      expect(s.find(deviceType: 'tablet', status: 0), hasLength(1));
      expect(s.find(end: yesterday), isEmpty);
      expect(s.find(start: tomorrow), isEmpty);
      expect(s.find(end: DateTime.now()), hasLength(3));
      expect(s.reminders().single, t);
      final delivered = s.save({...t, 'status': 6}, type: 'delivery');
      expect(delivered.s('deliveredAt'), isNotEmpty);
      expect(delivered.rows('events').first.i('from'), 0);
      expect(delivered.rows('events').first.i('to'), 6);
      expect(s.reminders(), isEmpty);
      final archived = s.save({
        ...delivered,
        'archived': true,
        'solution': '换屏',
      });
      expect(archived.s('deliveredAt'), delivered.s('deliveredAt'));
      expect(s.find(archived: false), hasLength(2));
      expect(s.find(archived: true).single, archived);
      expect(s.find(late: true), isEmpty);
      expect(s.counts()[6], 0);
      for (final query in [
        '小周',
        '55550000',
        'x-1',
        'phonemaker',
        '换屏',
        'ABC_987',
        '88887777',
        t.s('number'),
      ]) {
        expect(s.find(search: query).single, archived);
      }
      expect(s.find(search: '%'), isEmpty);
      final reopened = s.save({
        ...archived,
        'status': 1,
        'archived': false,
      }, type: 'status');
      expect(reopened.s('deliveredAt'), isEmpty);
      expect(s.counts()[1], 1);
    },
  );

  test(
    'directory search pages results and separates changed identities on copy',
    () {
      expect(s.hasDirectory('customer'), isFalse);
      final first = s.save(_full);
      final copy = s.save({
        ..._full,
        'customerId': first['customerId'],
        'deviceId': first['deviceId'],
        'phone': '021-12345678',
        'customer': 'Alex',
        'serial': 'NEW-SERIAL',
      });
      expect(s.hasDirectory('device'), isTrue);
      expect(copy['customerId'], isNot(first['customerId']));
      expect(copy['deviceId'], isNot(first['deviceId']));
      expect(
        s.directory('customer', search: 'alEX').single['id'],
        copy['customerId'],
      );
      expect(
        s.directory('customer', search: '0105555').single['id'],
        first['customerId'],
      );
      expect(
        s.directory('device', search: 'new-serial').single['id'],
        copy['deviceId'],
      );
      expect(
        s
            .directory('device', search: 'phonemaker', limit: 1, offset: 1)
            .single['id'],
        first['deviceId'],
      );
      expect(s.directory('customer', search: 'customer'), isEmpty);
    },
  );

  test('restore aborts when the store changes during validation', () async {
    final original = s.save(_full);
    final zip = await s.backup();
    final operation = s.importBackup(zip, merge: false);
    final fresh = s.save(_intake);
    final inFlight = media('new.jpg')..writeAsStringSync('pending capture');
    await expectLater(operation, throwsStateError);
    expect(s.ticket(original.s('id')), original);
    expect(s.ticket(fresh.s('id')), fresh);
    expect(inFlight.readAsStringSync(), 'pending capture');
  });

  test(
    'merge resumes an imported edit without applying it to a duplicate',
    () async {
      final t = s.save(_full);
      s.saveDraft({...t, 'problem': 'draft correction'});
      final bytes = await s.backup();
      s.wipe();
      await s.importBackup(bytes, merge: true);
      expect(s.draft!.s('problem'), 'draft correction');
      expect(s.ticket(t.s('id'))!.s('problem'), _full['problem']);
      s.saveDraft(null);
      s.save({...t, 'problem': 'local update'});
      await s.importBackup(bytes, merge: true);
      expect(s.draft, isNull);
      expect(s.ticket(t.s('id'))!.s('problem'), 'local update');
    },
  );

  test('directory edits and deletes preserve historical ticket snapshots', () {
    final t = s.save(_full);
    final other = s.save(_full);
    expect(s.directory('customer'), hasLength(1));
    expect(s.directory('device'), hasLength(1));
    expect(s.find(customerId: t.s('customerId')), hasLength(2));
    expect(s.find(deviceId: t.s('deviceId')), hasLength(2));
    s.put('customer', {...s.directory('customer').single, 'customer': '周女士'});
    s.save({...t, 'status': 3});
    expect(s.directory('customer').single.s('customer'), '周女士');
    expect(s.ticket(t.s('id'))!.s('customer'), '小周');
    for (final kind in ['device', 'customer']) {
      final id = t.s('${kind}Id');
      s.remove(kind, id);
      expect(s.directory(kind), isEmpty);
      expect(s.directory(kind, trash: true), hasLength(1));
      s.restore(kind, id);
      expect(s.directory(kind), hasLength(1));
      s.remove(kind, id);
      s.remove(kind, id, permanent: true);
      expect(s.directory(kind, trash: true), isEmpty);
    }
    s.save({...other, 'status': 7});
    expect(s.directory('device'), isEmpty);
    expect(s.directory('customer'), isEmpty);
    expect(s.find(search: '小周'), hasLength(2));
    expect(s.find(search: 'abc_987'), hasLength(2));
  });

  test(
    'edit draft follows detail changes and cannot resurrect deleted work',
    () {
      final t = s.save(_intake);
      final id = t.s('id');
      s.saveDraft({...t, 'problem': 'changed'});
      final done = s.save({
        ...t,
        'status': 6,
        'finalPrice': 300,
      }, type: 'delivery');
      s.save({...done, 'archived': true});
      reopen();
      expect(s.draft!.s('problem'), 'changed');
      expect(s.draft!.i('status'), 6);
      expect(s.draft!.i('finalPrice'), 300);
      expect(s.draft!.flag('archived'), isTrue);
      s.remove('ticket', id);
      expect(s.draft!.s('deletedAt'), isNotEmpty);
      expect(() => s.save(s.draft!, finishDraft: true), throwsStateError);
      s.restore('ticket', id);
      final saved = s.save(s.draft!, finishDraft: true);
      expect(saved.s('problem'), 'changed');
      expect(saved.rows('events'), hasLength(6));
      expect(s.draft, isNull);
      s.saveDraft({...saved, 'problem': 'later'});
      s.remove('ticket', id);
      s.remove('ticket', id, permanent: true);
      expect(s.draft, isNull);
      expect(() => s.save(saved), throwsStateError);
    },
  );

  test('shared media is retained through soft deletion, restore and draft', () {
    final file = media('proof.pdf')..writeAsStringSync('test');
    final t = s.save({
      ..._intake,
      'attachments': [
        {'original': 'proof.pdf', 'name': '凭证.pdf'},
      ],
    });
    s.saveDraft({'attachments': t['attachments']});
    s.remove('ticket', t.s('id'));
    reopen();
    expect(file.existsSync(), isTrue);
    expect(s.find(trash: true).single.s('id'), t.s('id'));
    s.restore('ticket', t.s('id'));
    expect(s.find().single.s('id'), t.s('id'));
    s.remove('ticket', t.s('id'));
    s.remove('ticket', t.s('id'), permanent: true);
    expect(file.existsSync(), isTrue);
    s.saveDraft(null);
    s.pruneFiles();
    expect(file.existsSync(), isFalse);
  });

  test('full backup roundtrip, local lock retained, merge skips duplicates, wipe clears data', () async {
    s.configure({
      'shop': '维修店',
      'templates': [
        {'id': uid(), 'category': 'fault', 'name': '屏幕'},
      ],
    });
    final names = ['pic.jpg', 'marked.png', 'thumb.png', 'bill.pdf'];
    for (final name in names) {
      media(name).writeAsStringSync('data:$name');
    }
    final t = s.save({
      ..._full,
      'photos': [
        {
          'stage': 0,
          'original': names[0],
          'edited': names[1],
          'thumb': names[2],
          'marks': [
            {
              'tool': 'mosaic',
              'points': [0.0, 0.2, 1.0, 1.0],
            },
          ],
        },
      ],
      'attachments': [
        {'original': names[3], 'name': '维修单.pdf'},
      ],
    });
    s.saveDraft({'type': 'computer', '_deposit': '12.'});
    final zip = await s.backup();
    final summary = await s.inspect(zip);
    expect(summary['tickets'], 1);
    expect(summary['photos'], 1);
    expect(summary['version'], 1);
    expect(DateTime.tryParse(summary.s('createdAt')), isNotNull);
    s.wipe();
    expect(s.find(), isEmpty);
    expect(s.settings, isEmpty);
    expect(s.draft, isNull);
    expect(s.media.listSync(), isEmpty);
    s.configure({'lock': true});
    expect(await s.importBackup(zip, merge: false), {
      'imported': 1,
      'skipped': 0,
    });
    reopen();
    expect(s.ticket(t.s('id')), t);
    expect(s.settings.flag('lock'), isTrue);
    expect(s.settings.s('shop'), '维修店');
    expect(s.settings.rows('templates'), hasLength(1));
    expect(s.draft!.s('_deposit'), '12.');
    for (final name in names) {
      expect(media(name).readAsStringSync(), 'data:$name');
    }
    s.configure({'shop': '新店'});
    expect(await s.importBackup(zip, merge: true), {
      'imported': 0,
      'skipped': 1,
    });
    expect(s.settings.s('shop'), '新店');
    expect(s.draft!.s('_deposit'), '12.');
    expect(s.directory('customer'), hasLength(1));
    expect(s.directory('device'), hasLength(1));
    expect(s.media.listSync(), hasLength(4));
    expect(s.save(_intake).s('number'), endsWith('-002'));
  });

  test(
    'import never overwrites an unrelated live file with the same name',
    () async {
      final blob = media('sample.pdf')..writeAsStringSync('old');
      final old = s.save({
        ..._intake,
        'attachments': [
          {'original': 'sample.pdf'},
        ],
      });
      final bytes = await s.backup();
      s.wipe();
      s.configure({'prefix': 'B'});
      blob.writeAsStringSync('new');
      s.save({
        ..._intake,
        'attachments': [
          {'original': 'sample.pdf'},
        ],
      });
      expect(await s.importBackup(bytes, merge: true), {
        'imported': 1,
        'skipped': 0,
      });
      final name = s
          .ticket(old.s('id'))!
          .rows('attachments')
          .single
          .s('original');
      expect(name, isNot('sample.pdf'));
      expect(media(name).readAsStringSync(), 'old');
      expect(blob.readAsStringSync(), 'new');
      expect(s.find(), hasLength(2));
    },
  );

  test('corrupt/unsafe backup is rejected before any overwrite', () async {
    final blob = media('sample.pdf')..writeAsStringSync('before');
    final t = s.save({
      ..._full,
      'attachments': [
        {'original': 'sample.pdf'},
      ],
    });
    final bytes = await s.backup();
    final badCrc = Uint8List.fromList(bytes);
    final marker = latin1.decode(badCrc).indexOf('before');
    expect(marker, greaterThan(0));
    badCrc[marker] ^= 1;
    final unexpected = ZipEncoder().encodeBytes(
      Archive()..add(ArchiveFile.string('media/../sample.pdf', 'evil')),
    );
    final tampered = ZipDecoder().decodeBytes(bytes);
    final forged = Archive();
    for (final entry in tampered) {
      final data = entry.name == 'media/sample.pdf'
          ? utf8.encode('evil')
          : entry.content;
      forged.add(
        entry.name == 'database.json'
            ? ArchiveFile.bytes(entry.name, data)
            : ArchiveFile.noCompress(entry.name, data.length, data),
      );
    }
    for (final invalid in [
      Uint8List(0),
      Uint8List.sublistView(bytes, 0, bytes.length - 1),
      badCrc,
      unexpected,
      ZipEncoder().encodeBytes(forged),
    ]) {
      await expectLater(s.inspect(invalid), throwsFormatException);
      await expectLater(
        s.importBackup(invalid, merge: false),
        throwsFormatException,
      );
      expect(s.ticket(t.s('id')), t);
      expect(blob.readAsStringSync(), 'before');
    }
    expect(
      () => s.save({
        ...t,
        'attachments': [
          {'original': '../bad'},
        ],
      }),
      throwsFormatException,
    );
    expect(s.ticket(t.s('id')), t);
  });

  test(
    'CSV escapes quotes and formulas, excludes notes and deleted tickets',
    () {
      final trash = s.save({..._intake, 'problem': 'removed'});
      s.remove('ticket', trash.s('id'));
      s.save({
        ..._full,
        'customer': ' =SUM(1,2)',
        'note': 'private',
        'solution': 'A, "B"',
      });
      final text = utf8.decode(s.csv());
      expect(text, contains("' =SUM(1,2)"));
      expect(text, contains('"A, ""B"""'));
      expect(text, contains('205.20'));
      expect(text, isNot(contains('private')));
      expect(text, isNot(contains('removed')));
    },
  );

  test('v1 to v2 migration preserves media and reindexes 10,000 tickets; old trash expires', () {
    final t = s.save(_full);
    s.close();
    final db = sqlite3.open('${root.path}/xjdfx.sqlite');
    db.execute('''
      DROP INDEX by_search;
      ALTER TABLE tickets DROP COLUMN search;
      ALTER TABLE tickets DROP COLUMN files;
      PRAGMA user_version=1;
      BEGIN;
    ''');
    final add = db.prepare(
      'INSERT INTO tickets VALUES(?,?,?,?,?,?,?,?,?,?,?,?)',
    );
    try {
      for (var i = 1; i <= 10000; i++) {
        final record = {
          ...t,
          'id': 'id-$i',
          'number': 'unique-$i',
          'serial': 'S-$i',
          if (i == 1)
            'attachments': [
              {'id': 'photo', 'original': 'legacy.jpg'},
            ],
          if (i == 2) 'deletedAt': '2001-01-01T00:00:00.000',
        };
        add.execute([
          record['id'],
          record['number'],
          jsonEncode(record),
          t['createdAt'],
          t['updatedAt'],
          record['deletedAt'] ?? '',
          0,
          0,
          '',
          'phone',
          t['customerId'],
          t['deviceId'],
        ]);
      }
    } finally {
      add.dispose();
      db.execute('COMMIT');
      db.dispose();
    }
    media('legacy.jpg').writeAsStringSync('proof');
    s = Store.open(root);
    expect(s.counts()[0], 10000);
    expect(s.find(trash: true), isEmpty);
    expect(s.ticket('id-2'), isNull);
    expect(s.find(limit: 20, offset: 9980), hasLength(20));
    expect(s.ticket(t.s('id')), t);
    expect(media('legacy.jpg').readAsStringSync(), 'proof');
    final watch = Stopwatch()..start();
    expect(s.find(search: 's-10000').single['id'], 'id-10000');
    watch.stop();
    expect(watch.elapsedMilliseconds, lessThan(300));
  });
}
