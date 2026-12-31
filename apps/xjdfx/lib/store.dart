import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data' show BytesBuilder;

import 'package:archive/archive.dart' as archive;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'model.dart';

part 'data/backup.dart';
part 'data/validation.dart';

/// One atomic write per user action. Tickets own immutable customer/device
/// snapshots and the full event history. Indexed columns are projections,
/// always refreshed in the same transaction as the source JSON.
class Store extends ChangeNotifier {
  Store._(this._db, this.media);

  final Database _db;
  final Directory media;

  static Store open(Directory root) {
    root.createSync(recursive: true);
    final media = Directory('${root.path}/media')..createSync();
    final db = sqlite3.open('${root.path}/xjdfx.sqlite');
    final store = Store._(db, media);
    try {
      db.execute('PRAGMA secure_delete=ON');
      db.execute('PRAGMA busy_timeout=3000');
      db.createFunction(
        functionName: 'due_us',
        function: (args) =>
            DateTime.tryParse(args.single as String)?.microsecondsSinceEpoch,
      );
      store._transaction(store._migrate);
      store._transaction(store._expire);
      // This private folder can be left behind by an interrupted import.
      final staging = Directory('${root.path}/restore-staging');
      if (staging.existsSync()) staging.deleteSync(recursive: true);
      store.pruneFiles();
      return store;
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  void close() {
    _db.dispose();
    dispose();
  }

  T _transaction<T>(T Function() action) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _migrate() {
    if (_db.userVersion > 2) {
      throw UnsupportedError('Newer XJDFX database version');
    }
    if (_db.userVersion == 0) {
      _db.execute('''
        CREATE TABLE meta (key TEXT PRIMARY KEY, payload TEXT NOT NULL);
        CREATE TABLE sequence (day TEXT PRIMARY KEY, last INTEGER NOT NULL);
        CREATE TABLE contacts (
          kind TEXT NOT NULL, id TEXT NOT NULL, payload TEXT NOT NULL,
          deleted TEXT NOT NULL, updated TEXT NOT NULL, identity TEXT NOT NULL,
          PRIMARY KEY(kind,id)
        );
        CREATE INDEX by_identity ON contacts(kind,identity);
        CREATE INDEX directory_list ON contacts(kind,deleted,updated DESC);
        CREATE TABLE tickets (
          id TEXT PRIMARY KEY, number TEXT NOT NULL UNIQUE, payload TEXT NOT NULL,
          created TEXT NOT NULL, updated TEXT NOT NULL, deleted TEXT NOT NULL,
          status INTEGER NOT NULL CHECK(status BETWEEN 0 AND 7),
          archived INTEGER NOT NULL, expected TEXT NOT NULL, device_type TEXT NOT NULL,
          customer_id TEXT NOT NULL, device_id TEXT NOT NULL
        );
        CREATE INDEX recent ON tickets(deleted,updated DESC);
        CREATE INDEX intake ON tickets(deleted,created DESC);
        CREATE INDEX pending ON tickets(deleted,archived,status,expected);
        CREATE INDEX by_customer ON tickets(customer_id,updated DESC);
        CREATE INDEX by_device ON tickets(device_id,updated DESC);
        PRAGMA user_version=1;
      ''');
    }
    if (_db.userVersion == 1) {
      _db.execute("""
        ALTER TABLE tickets ADD COLUMN search TEXT NOT NULL DEFAULT '';
        ALTER TABLE tickets ADD COLUMN files TEXT NOT NULL DEFAULT '[]';
      """);
      // Re-index the existing snapshots in place. Any failure rolls back both
      // the columns and the version, leaving the old store available for retry.
      final update = _db.prepare(
        'UPDATE tickets SET search=?,files=? WHERE id=?',
      );
      try {
        for (final row in _db.select('SELECT id,payload FROM tickets')) {
          final t = _decode(row);
          update.execute([
            _searchText(t),
            jsonEncode(_mediaNames(t).toList()),
            row['id'],
          ]);
        }
      } finally {
        update.dispose();
      }
      _db.execute('CREATE INDEX by_search ON tickets(deleted,search)');
      _db.userVersion = 2;
    }
  }

  static RowData _decode(Row row) =>
      jsonDecode(row['payload'] as String) as RowData;

  RowData? _one(String sql, List<Object?> args) {
    final rows = _db.select(sql, args);
    return rows.isEmpty ? null : _decode(rows.first);
  }

  RowData? _meta(String key) =>
      _one('SELECT payload FROM meta WHERE key=?', [key]);
  void _setMeta(String key, RowData? values) {
    if (values == null) {
      _db.execute('DELETE FROM meta WHERE key=?', [key]);
    } else {
      _db.execute('INSERT OR REPLACE INTO meta VALUES(?,?)', [
        key,
        jsonEncode(values),
      ]);
    }
  }

  RowData get settings => _meta('settings') ?? {};
  void configure(RowData patch) {
    final next = {...settings, ...patch}
      ..removeWhere((_, value) => value == null);
    _setMeta('settings', next);
    notifyListeners();
  }

  RowData? get draft => _meta('draft');
  void saveDraft(RowData? ticket) {
    if (ticket != null) _mediaNames(ticket).toList();
    _setMeta('draft', ticket);
    notifyListeners();
  }

  RowData? ticket(String id) =>
      _one('SELECT payload FROM tickets WHERE id=?', [id]);

  String _nextNumber(String timestamp) {
    final day = timestamp.substring(0, 10).replaceAll('-', '');
    final prefix = settings.s('prefix').trim();
    final previous = _db.select('SELECT last FROM sequence WHERE day=?', [day]);
    var seq = previous.isEmpty ? 0 : previous.first['last'] as int;
    String number;
    do {
      seq++;
      number = '$prefix$day-${seq.toString().padLeft(3, '0')}';
    } while (_db.select('SELECT 1 FROM tickets WHERE number=?', [
      number,
    ]).isNotEmpty);
    _db.execute('INSERT OR REPLACE INTO sequence VALUES(?,?)', [day, seq]);
    return number;
  }

  RowData save(
    RowData ticket, {
    String type = 'edit',
    String content = '',
    bool finishDraft = false,
  }) {
    final saved = _transaction(() {
      final t = ticket.copy();
      final before = this.ticket(t.s('id'));
      if ((before == null && t.s('number').isNotEmpty) ||
          (before != null && before.s('deletedAt').isNotEmpty)) {
        throw StateError('Ticket was removed');
      }
      final at = now();
      if (before == null) {
        t['id'] = t.s('id').isEmpty ? uid() : t.s('id');
        t['number'] = _nextNumber(at);
        t['createdAt'] = at;
        t['status'] = 0;
        t.remove('deletedAt');
      } else {
        t['number'] = before['number'];
        t['createdAt'] = before['createdAt'];
        t['deletedAt'] = before.s('deletedAt');
        t['status'] ??= before.i('status');
      }
      if (t.i('status') == 6) {
        if (t.s('deliveredAt').isEmpty) t['deliveredAt'] = at;
      } else {
        t.remove('deliveredAt');
      }
      if (t.i('status') >= 6) t.remove('reminderAt');
      t['updatedAt'] = at;
      for (final key in ['charges', 'payments', 'photos', 'attachments']) {
        for (final entry in t.rows(key)) {
          if (entry.s('id').isEmpty) entry['id'] = uid();
        }
      }
      t['events'] = [
        {
          'id': uid(),
          'createdAt': at,
          'type': before == null ? 'create' : type,
          'from': before?.i('status') ?? 0,
          'to': t.i('status'),
          'content': content,
        },
        ...?before?.rows('events'),
      ];
      _checkTicket(t);
      _link(t, before, 'customer');
      _link(t, before, 'device');
      _writeTicket(t);
      final currentDraft = draft;
      if (currentDraft != null &&
          (currentDraft.s('id') == t.s('id') ||
              (before == null && currentDraft.s('id').isEmpty))) {
        if (finishDraft || before == null) {
          _setMeta('draft', null);
        } else {
          _rebase(currentDraft, before, t);
        }
      }
      return t;
    });
    notifyListeners();
    return saved;
  }

  // Keep unsaved intake fields, but carry forward newer status, accounting,
  // photo edits and events when someone continues work from the detail page.
  void _rebase(RowData pending, RowData before, RowData latest) {
    for (final key in {...before.keys, ...latest.keys}) {
      if (key == 'photos' || key == 'attachments') {
        Map<String, RowData> index(RowData row) => {
          for (final entry in row.rows(key)) entry.s('id'): entry,
        };
        final old = index(before),
            saved = index(latest),
            draft = index(pending);
        final merged = <RowData>[];
        for (final entry in draft.entries) {
          final id = entry.key;
          if (!old.containsKey(id)) {
            merged.add(entry.value);
          } else if (saved.containsKey(id)) {
            final item = saved[id]!.copy();
            for (final field in entry.value.keys) {
              if (field != 'exported' &&
                  jsonEncode(entry.value[field]) !=
                      jsonEncode(old[id]![field])) {
                item[field] = entry.value[field];
              }
            }
            merged.add(item);
          }
        }
        merged.addAll(
          saved.values.where((item) => !old.containsKey(item.s('id'))),
        );
        pending[key] = merged;
      } else if (jsonEncode(before[key]) != jsonEncode(latest[key])) {
        if (latest.containsKey(key)) {
          pending[key] = latest[key];
        } else {
          pending.remove(key);
        }
      }
    }
    _setMeta('draft', pending);
  }

  List<RowData> reminders() =>
      _db
          .select("""
      SELECT payload FROM tickets
      WHERE deleted='' AND archived=0 AND status<6 AND instr(payload,'"reminderAt":')>0
    """)
          .map(_decode)
          .where((t) => t.s('reminderAt').isNotEmpty)
          .toList()
        ..sort((a, b) => a.s('reminderAt').compareTo(b.s('reminderAt')));

  static String _searchText(RowData t) => [
    for (final k in [
      'number',
      'customer',
      'phone',
      'type',
      'brand',
      'model',
      'serial',
      'imei',
      'problem',
      'diagnosis',
      'solution',
    ])
      t.s(k),
    t.s('phone').replaceAll(RegExp(r'\D'), ''),
  ].join(' ').toLowerCase();

  void _writeTicket(RowData t) {
    _db.execute(
      '''
      INSERT INTO tickets(id,number,payload,created,updated,deleted,
        status,archived,expected,device_type,customer_id,device_id,search,files)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET payload=excluded.payload,updated=excluded.updated,
        deleted=excluded.deleted,status=excluded.status,archived=excluded.archived,
        expected=excluded.expected,device_type=excluded.device_type,
        customer_id=excluded.customer_id,device_id=excluded.device_id,
        search=excluded.search,files=excluded.files
    ''',
      [
        t.s('id'),
        t.s('number'),
        jsonEncode(t),
        t.s('createdAt'),
        t.s('updatedAt'),
        t.s('deletedAt'),
        t.i('status'),
        t.flag('archived') ? 1 : 0,
        t.s('expectedAt'),
        t.s('type'),
        t.s('customerId'),
        t.s('deviceId'),
        _searchText(t),
        jsonEncode(_mediaNames(t).toList()),
      ],
    );
  }

  static const overdueCount = -1, dueTodayCount = -2;
  // Parse the same dates as the ticket card, including legacy backups.
  // Comparing instants keeps the two occurrences of a repeated hour distinct.
  static const _late = "status<6 AND expected<>'' AND due_us(expected)<?";
  static const _dueOn =
      "status<6 AND expected<>'' AND due_us(expected) BETWEEN ? AND ?";

  // SQLite BETWEEN includes both bounds. A local day need not be 24 hours.
  static List<int> _dayBounds(DateTime day) {
    final d = day.toLocal();
    return [
      DateTime(d.year, d.month, d.day).microsecondsSinceEpoch,
      DateTime(d.year, d.month, d.day + 1).microsecondsSinceEpoch - 1,
    ];
  }

  List<RowData> find({
    String search = '',
    int? status,
    String? deviceType,
    DateTime? start,
    DateTime? end,
    DateTime? dueOn,
    bool late = false,
    bool trash = false,
    bool? archived,
    String? customerId,
    String? deviceId,
    String sort = 'updated',
    int limit = 100,
    int offset = 0,
  }) {
    final filters = [trash ? "deleted<>''" : "deleted=''"];
    final args = <Object>[];
    void where(String clause, Object? value) {
      if (value != null) {
        filters.add(clause);
        args.add(value);
      }
    }

    final query = search.trim().toLowerCase();
    if (query.isNotEmpty) {
      final number = query.startsWith('#') || query.startsWith('＃')
          ? query.substring(1).trimLeft()
          : '';
      if (number.isEmpty) {
        where('instr(search,?)>0', query);
      } else {
        // _searchText starts with the case-folded ticket number. Keep literal
        // hashtags searchable and only drop the display prefix for this field.
        filters.add(
          '(instr(search,?)>0 OR instr(substr(search,1,length(number)),?)>0)',
        );
        args.addAll([query, number]);
      }
    }
    where('status=?', status);
    where('device_type=?', deviceType);
    where('customer_id=?', customerId);
    where('device_id=?', deviceId);
    if (archived != null) where('archived=?', archived ? 1 : 0);
    if (start != null)
      where(
        'created>=?',
        DateTime(start.year, start.month, start.day).toIso8601String(),
      );
    if (end != null)
      where(
        'created<?',
        DateTime(end.year, end.month, end.day + 1).toIso8601String(),
      );
    if (late)
      where('archived=0 AND $_late', DateTime.now().microsecondsSinceEpoch);
    if (dueOn != null) {
      if (trash || archived == true) return [];
      filters.add('archived=0 AND $_dueOn');
      args.addAll(_dayBounds(dueOn));
    }
    final order = switch (sort) {
      'oldest' => 'created ASC,rowid ASC',
      'newest' => 'created DESC,rowid DESC',
      'due' => "expected='',CASE WHEN expected<>'' THEN due_us(expected) END ASC,updated DESC,rowid DESC",
      _ => 'updated DESC,rowid DESC',
    };
    return _db
        .select(
          'SELECT payload FROM tickets WHERE ${filters.join(' AND ')} ORDER BY $order LIMIT ? OFFSET ?',
          [...args, limit, offset],
        )
        .map(_decode)
        .toList();
  }

  Map<int, int> counts({DateTime? at}) {
    final current = at?.toLocal() ?? DateTime.now();
    final counts = <int, int>{
      overdueCount: 0,
      dueTodayCount: 0,
      for (var n = 0; n < 8; n++) n: 0,
    };
    for (final row in _db.select(
      """
        SELECT status,count(*) AS n,
          sum(CASE WHEN $_late THEN 1 ELSE 0 END) AS late,
          sum(CASE WHEN $_dueOn THEN 1 ELSE 0 END) AS today
        FROM tickets WHERE deleted='' AND archived=0 GROUP BY status
      """,
      [current.microsecondsSinceEpoch, ..._dayBounds(current)],
    )) {
      counts[row['status'] as int] = row['n'] as int;
      counts[overdueCount] = counts[overdueCount]! + (row['late'] as int);
      counts[dueTodayCount] = counts[dueTodayCount]! + (row['today'] as int);
    }
    return counts;
  }

  bool hasDirectory(String kind) => _db.select(
    "SELECT 1 FROM contacts WHERE kind=? AND deleted='' LIMIT 1",
    [kind],
  ).isNotEmpty;

  // Some older system builds do not compile SQLite with JSON1.
  late final bool _json1 = _detectJson();
  bool _detectJson() {
    try {
      _db.select("SELECT json_extract('{}','\$.id')");
      return true;
    } on SqliteException {
      _db.createFunction(
        functionName: 'directory_text',
        deterministic: true,
        function: (args) {
          final row = jsonDecode(args[0] as String) as RowData;
          return _fields[args[1]]!.map(row.s).join(' ').toLowerCase();
        },
      );
      return false;
    }
  }

  List<RowData> directory(
    String kind, {
    bool trash = false,
    String search = '',
    String? customerId,
    int limit = -1,
    int offset = 0,
  }) {
    if (!_fields.containsKey(kind)) throw ArgumentError.value(kind);
    var sql =
        "SELECT payload FROM contacts WHERE kind=? AND deleted${trash ? '<>' : '='}''";
    final args = <Object>[kind];
    if (customerId != null) {
      // Contact records are always encoded with jsonEncode; the fallback also
      // works on older system SQLite builds without JSON1.
      if (_json1) {
        sql += " AND json_extract(payload,'\$.customerId')=?";
        args.add(customerId);
      } else {
        sql += ' AND instr(payload,?)>0';
        args.add('"customerId":${jsonEncode(customerId)}');
      }
    }
    final query = search.trim().toLowerCase();
    if (query.isNotEmpty) {
      final columns = _fields[kind]!.where((k) => k != 'customerId');
      final text = _json1
          ? columns
                .map((k) => "coalesce(json_extract(payload,'\$.$k'),'')")
                .join(" || ' ' || ")
          : "directory_text(payload,kind)";
      sql += " AND (instr(identity,?)>0 OR instr(lower($text),?)>0)";
      args.addAll([query, query]);
    }
    return _db
        .select('$sql ORDER BY updated DESC,rowid DESC LIMIT ? OFFSET ?', [
          ...args,
          limit,
          offset,
        ])
        .map(_decode)
        .toList();
  }

  RowData? activeContact(String kind, String id) {
    final row = _contact(kind, id);
    return row != null && row.s('deletedAt').isEmpty ? row : null;
  }

  RowData? _contact(String kind, String id) =>
      _one('SELECT payload FROM contacts WHERE kind=? AND id=?', [kind, id]);

  static const _fields = {
    'customer': ['customer', 'phone', 'customerNote'],
    'device': [
      'type',
      'brand',
      'model',
      'serial',
      'imei',
      'color',
      'deviceNote',
      'customerId',
    ],
  };

  static String _identity(String kind, RowData row) {
    if (kind == 'customer') return row.s('phone').replaceAll(RegExp(r'\D'), '');
    final serial = row.s('serial').trim().toLowerCase();
    return serial.isEmpty ? row.s('imei').trim() : serial;
  }

  void _writeContact(String kind, RowData row) {
    _db.execute('INSERT OR REPLACE INTO contacts VALUES(?,?,?,?,?,?)', [
      kind,
      row.s('id'),
      jsonEncode(row),
      row.s('deletedAt'),
      row.s('updatedAt'),
      _identity(kind, row),
    ]);
  }

  void put(String kind, RowData row) {
    if (!_fields.containsKey(kind)) throw ArgumentError.value(kind);
    final at = now();
    final old = _contact(kind, row.s('id'));
    _writeContact(kind, {
      ...?old,
      ...row,
      'id': row.s('id').isEmpty ? uid() : row.s('id'),
      'createdAt': old?['createdAt'] ?? at,
      'updatedAt': at,
      'deletedAt': old?.s('deletedAt') ?? '',
    });
    notifyListeners();
  }

  // A status edit on an old ticket must never revert a later correction made
  // in the address book, or recreate a contact the user already deleted.
  void _link(RowData t, RowData? before, String kind) {
    final key = '${kind}Id';
    final fields = _fields[kind]!;
    final changed = fields.where((k) => before?.s(k) != t.s(k)).toList();
    if (before != null && before.s(key) == t.s(key) && changed.isEmpty) return;
    if (fields.every((k) => t.s(k).trim().isEmpty)) {
      t.remove(key);
      return;
    }
    RowData? old;
    if (t.s(key).isNotEmpty) {
      old = _contact(kind, t.s(key));
      if (old == null || old.s('deletedAt').isNotEmpty) {
        if (before != null && t.s(key) == before.s(key)) return;
        old = null;
      }
      // Changing identities during "copy" must not append the new owner's
      // repair history to the old owner or alter a different device.
      if (old != null && before == null) {
        final owner = kind == 'customer' ? 'customer' : 'customerId';
        if (old.s(owner) != t.s(owner) ||
            _identity(kind, old) != _identity(kind, t)) {
          old = null;
        }
      }
    }
    if (old == null) {
      final identity = _identity(kind, t);
      if (identity.isNotEmpty) {
        final matches = _db.select(
          "SELECT payload FROM contacts WHERE kind=? AND identity=? AND deleted='' LIMIT 2",
          [kind, identity],
        );
        if (matches.length == 1) {
          final candidate = _decode(matches.single);
          final owner = kind == 'customer' ? 'customer' : 'customerId';
          if (candidate.s(owner).isEmpty || candidate.s(owner) == t.s(owner)) {
            old = candidate;
          }
        }
      }
    }
    t[key] = old?['id'] ?? uid();
    final at = t.s('updatedAt');
    final entry = <String, dynamic>{
      ...?old,
      'id': t[key],
      'createdAt': old?['createdAt'] ?? at,
      'updatedAt': at,
    };
    final sameContact = before != null && before.s(key) == t.s(key);
    for (final k in fields) {
      // A historical ticket must not fill a deliberately cleared device owner.
      if (sameContact && k == 'customerId' && !changed.contains(k)) continue;
      if (old == null ||
          (sameContact && changed.contains(k)) ||
          (entry.s(k).isEmpty && t.s(k).isNotEmpty)) {
        entry[k] = t.s(k);
      }
    }
    _writeContact(kind, entry);
  }

  void _toggleTrash(String kind, String id, String deleted) {
    final isTicket = kind == 'ticket';
    final row = isTicket ? ticket(id) : _contact(kind, id);
    if (row == null || row.s('deletedAt').isEmpty == deleted.isEmpty) return;
    row['updatedAt'] = now();
    row['deletedAt'] = deleted;
    if (isTicket) {
      row['events'] = [
        {
          'id': uid(),
          'createdAt': row['updatedAt'],
          'type': deleted.isEmpty ? 'restore' : 'delete',
          'from': row.i('status'),
          'to': row.i('status'),
          'content': '',
        },
        ...row.rows('events'),
      ];
      _transaction(() {
        _writeTicket(row);
        final pending = draft;
        if (pending != null && pending.s('id') == id) {
          pending['deletedAt'] = deleted;
          pending['events'] = row['events'];
          _setMeta('draft', pending);
        }
      });
    } else {
      _writeContact(kind, row);
    }
    notifyListeners();
  }

  void remove(String kind, String id, {bool permanent = false}) {
    if (!permanent) {
      _toggleTrash(kind, id, now());
      return;
    }
    if (kind == 'ticket') {
      _transaction(() {
        _db.execute("DELETE FROM tickets WHERE id=? AND deleted<>''", [id]);
        if (_db.updatedRows != 0 && draft?.s('id') == id)
          _setMeta('draft', null);
      });
      pruneFiles();
    } else {
      _db.execute(
        "DELETE FROM contacts WHERE kind=? AND id=? AND deleted<>''",
        [kind, id],
      );
    }
    notifyListeners();
  }

  void restore(String kind, String id) => _toggleTrash(kind, id, '');

  void _expire() {
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .toIso8601String();
    for (final table in ['contacts', 'tickets']) {
      _db.execute("DELETE FROM $table WHERE deleted<>'' AND deleted<=?", [
        cutoff,
      ]);
    }
    final pending = draft;
    if (pending != null &&
        pending.s('number').isNotEmpty &&
        ticket(pending.s('id')) == null)
      _setMeta('draft', null);
  }

  void _clearTables() {
    _db.execute(
      'DELETE FROM tickets;DELETE FROM contacts;DELETE FROM sequence;DELETE FROM meta;',
    );
  }

  void wipe() {
    _transaction(_clearTables);
    pruneFiles();
    notifyListeners();
  }

  Set<String> _referencedMedia() => <String>{
    for (final row in _db.select("SELECT files FROM tickets WHERE files<>'[]'"))
      ...(jsonDecode(row['files'] as String) as List).cast<String>(),
    if (draft case final pending?) ..._mediaNames(pending),
  };
  void pruneFiles() {
    final keep = _referencedMedia();
    for (final entry in media.listSync(followLinks: false)) {
      if ((entry is File || entry is Link) &&
          !keep.contains(entry.uri.pathSegments.last)) {
        entry.deleteSync();
      }
    }
  }

  Uint8List csv() {
    final out = StringBuffer('\uFEFF');
    String cell(String value) {
      // Neutralize spreadsheet formulas, including whitespace-prefixed input.
      final safe = RegExp(r'^\s*[=+@-]').hasMatch(value) ? "'$value" : value;
      return '"${safe.replaceAll('"', '""')}"';
    }

    void add(List<String> fields) =>
        out.write('${fields.map(cell).join(',')}\r\n');
    add([
      'Number',
      'Created',
      'Status',
      'Device type',
      'Brand',
      'Model',
      'Customer',
      'Phone',
      'Serial',
      'IMEI',
      'Problem',
      'Diagnosis',
      'Solution',
      'Quote',
      'Final',
      'Paid',
      'Balance',
      'Due',
      'Delivered',
      'Warranty',
      'Warranty until',
      'Archived',
    ]);
    const labels = [
      'Received',
      'Diagnosing',
      'Awaiting approval',
      'Awaiting parts',
      'Repairing',
      'Ready',
      'Delivered',
      'Cancelled',
    ];
    for (final row in _db.select(
      "SELECT payload FROM tickets WHERE deleted='' ORDER BY created DESC",
    )) {
      final t = _decode(row);
      add([
        t.s('number'),
        t.s('createdAt'),
        labels[t.i('status')],
        for (final key in [
          'type',
          'brand',
          'model',
          'customer',
          'phone',
          'serial',
          'imei',
          'problem',
          'diagnosis',
          'solution',
        ])
          t.s(key),
        decimal(quote(t)),
        decimal(total(t)),
        decimal(paid(t)),
        (due(t) < 0 ? '-' : '') + decimal(due(t).abs()),
        t.s('expectedAt'),
        t.s('deliveredAt'),
        t.s('warranty'),
        t.s('warrantyUntil'),
        t.flag('archived') ? 'Yes' : 'No',
      ]);
    }
    return utf8.encode(out.toString());
  }

  Future<Uint8List> backup() {
    final snapshot = _transaction(
      () => <String, dynamic>{
        for (final kind in _fields.keys)
          kind: [...directory(kind), ...directory(kind, trash: true)],
        'tickets': _db
            .select('SELECT payload FROM tickets')
            .map(_decode)
            .toList(),
        'sequence': {
          for (final r in _db.select('SELECT * FROM sequence'))
            r['day'] as String: r['last'],
        },
        'settings': settings,
        'draft': draft,
      },
    );
    return _encodeAsync(snapshot, media.path);
  }

  Future<RowData> inspect(Uint8List zip) => _inspectAsync(zip);

  Future<RowData> importBackup(Uint8List zip, {required bool merge}) async {
    int revision() =>
        _db.select('SELECT total_changes() AS n').first['n'] as int;
    final initial = revision();
    final staging = Directory('${media.parent.path}/restore-staging')
      ..createSync();
    final stage = staging.createTempSync('verify-');
    final cleanup = <String>{};
    try {
      final snapshot = await _stageAsync(zip, stage.path);
      if (initial != revision())
        throw StateError('Data changed during restore');
      cleanup.addAll(_referencedMedia());
      final result = _transaction(
        () => _install(snapshot, stage, merge, cleanup),
      );
      notifyListeners();
      return result;
    } finally {
      // Cleanup is outside the transaction. A leftover private file after an
      // interrupted import is swept on next launch, never attached to a ticket.
      try {
        stage.deleteSync(recursive: true);
      } on FileSystemException {
        /* Retry on launch. */
      }
      // Limit removal to the old snapshot and files moved by this import.
      // An unrelated in-progress capture has not acquired a database row yet.
      if (cleanup.isNotEmpty) {
        cleanup.removeAll(_referencedMedia());
        for (final name in cleanup) {
          try {
            File('${media.path}/$name').deleteSync();
          } on FileSystemException {
            /* Retry on launch. */
          }
        }
      }
    }
  }

  RowData _install(
    RowData snapshot,
    Directory stage,
    bool merge,
    Set<String> cleanup,
  ) {
    final local = settings;
    final incoming = snapshot['settings'] as RowData;
    if (!merge) {
      _clearTables();
      // Device authentication is local to the current phone. A backup cannot
      // disable an existing lock or cause a lockout on a new device.
      incoming.remove('lock');
      if (local['lock'] != null) incoming['lock'] = local['lock'];
      _setMeta('settings', incoming);
    } else {
      final ids = local.rows('templates').map((r) => r.s('id')).toSet();
      local['templates'] = [
        ...local.rows('templates'),
        ...incoming.rows('templates').where((r) => ids.add(r.s('id'))),
      ];
      _setMeta('settings', local);
    }
    for (final entry in (snapshot['sequence'] as RowData).entries) {
      _db.execute(
        'INSERT INTO sequence(day,last) VALUES(?,?) ON CONFLICT(day) DO UPDATE SET last=max(last,excluded.last)',
        [entry.key, entry.value],
      );
    }
    for (final kind in _fields.keys) {
      for (final row in snapshot.rows(kind)) {
        if (!merge || _contact(kind, row.s('id')) == null) {
          _writeContact(kind, row);
        }
      }
    }
    final mapping = <String, String>{};
    // Rename files only on collision and never overwrite a live file. SQLite
    // commit publishes the new references; an aborted transaction keeps old ones.
    String install(String name) => mapping.putIfAbsent(name, () {
      var target = name;
      while (FileSystemEntity.typeSync(
            '${media.path}/$target',
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound) {
        final dot = name.lastIndexOf('.');
        target = '${uid()}${dot < 0 ? '' : name.substring(dot)}';
      }
      File('${stage.path}/$name').renameSync('${media.path}/$target');
      cleanup.add(target);
      return target;
    });
    var imported = 0, skipped = 0;
    final pending = snapshot['draft'] as RowData?;
    var canResume = pending?.s('id').isEmpty ?? false;
    for (final row in snapshot.rows('tickets')) {
      if (merge &&
          _db.select('SELECT 1 FROM tickets WHERE id=? OR number=?', [
            row['id'],
            row['number'],
          ]).isNotEmpty) {
        skipped++;
        continue;
      }
      _mapMedia(row, install);
      _writeTicket(row);
      if (pending?.s('id') == row.s('id')) canResume = true;
      imported++;
    }
    // A duplicate ticket skipped by merge must not acquire a stale draft from
    // a different snapshot. A newly inserted one can safely resume its edit.
    if (pending != null && canResume && draft == null) {
      _mapMedia(pending, install);
      _setMeta('draft', pending);
    }
    _expire();
    return {'imported': imported, 'skipped': skipped};
  }
}
