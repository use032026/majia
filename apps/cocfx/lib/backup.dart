import 'dart:convert';
import 'dart:io';
import 'dart:ffi';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite3/open.dart';

import 'store.dart';

/// Run these operations off the UI isolate. Only private, newly-created
/// staging directories are writable. The caller owns the final replacement.
const _version = 1;
const _manifest = 'manifest.json';
const _database = 'ledger.db';
final _photoName = RegExp(r'^[\w-]+\.[a-zA-Z0-9]+$');

void _check(bool ok, String reason) {
  if (!ok) throw FormatException(reason);
}

bool _time(dynamic t) =>
    t is int && t >= -62135596800000 && t < 253402300800000;
bool _minute(dynamic m) => m is int && m >= 0 && m < 1440;
bool _number(dynamic value) => value is num && value.isFinite;

void _textFields(J data, List<String> names) {
  for (final key in names) {
    _check(data[key] == null || data[key] is String, 'text field');
  }
}

void _enabled(J data) =>
    _check(data['enabled'] == null || data['enabled'] is bool, 'enabled');

void _validatePoint(J point) {
  _textFields(point, ['location', 'note', 'personId']);
  _enabled(point);
  _check(
    [null, 'optional', 'required', 'never'].contains(point['photo']),
    'photo policy',
  );
  _check(
    point['name'] is String &&
        point['type'] is String &&
        const ['C', 'F'].contains(point['unit']) &&
        (point['low'] == null || _number(point['low'])) &&
        (point['high'] == null || _number(point['high'])) &&
        (point['low'] == null ||
            point['high'] == null ||
            point['low'] <= point['high']) &&
        point['rules'] is List,
    'point',
  );
  final ids = <String>{};
  for (final J rule in point['rules']) {
    _enabled(rule);
    for (final field in ['fromDay', 'toDay']) {
      if (rule[field] != null) {
        final date = DateTime.tryParse(rule[field]);
        _check(date != null && dayKey(date) == rule[field], 'civil day');
      }
    }
    _check(
      ids.add(rule['id']) &&
          _time(rule['from']) &&
          (rule['to'] == null || _time(rule['to'])) &&
          (rule['offset'] == null || _minute(rule['offset'])) &&
          _minute(rule['start']) &&
          _minute(rule['end']) &&
          rule['days'] is List &&
          (rule['days'] as List).isNotEmpty &&
          (rule['days'] as List).every(
            (day) => day is int && day >= 1 && day <= 7,
          ),
      'schedule',
    );
  }
}

/// Validate the relational graph and return the exact set of photos that the
/// snapshot owns, including drafts and trash. Never back up unrelated files.
class _Inventory {
  final counts = <String, int>{
    for (final k in ['site', 'person', 'point', 'task', 'record', 'draft'])
      k: 0,
  };
  final photos = <String>{};
  final sites = <String>{};
  final people = <String, String>{};
  final points = <String, String>{};
  final tasks = <String, String>{};
  final filled = <String>{};
  J? settings;
  late int schema;

  void _validate(String kind, String id, J item) {
    _check(id.isNotEmpty && item['id'] == id, 'identity');
    if (kind == 'settings') {
      _check(id == 'app', 'settings');
      settings = item;
      return;
    }
    _check(counts.containsKey(kind), 'kind');
    counts[kind] = counts[kind]! + 1;
    final site = item['siteId'];
    final point = item['pointId'];
    if (kind != 'draft' && kind != 'site') {
      _check(sites.contains(site), 'site reference');
    }
    if (kind == 'task' || kind == 'record') {
      _check(
        points[point] == site &&
            item['point']?['id'] == point &&
            item['point']?['siteId'] == site,
        'checkpoint snapshot',
      );
      _validatePoint(item['point']);
    }
    switch (kind) {
      case 'draft':
        if (item['point'] != null) {
          _check(
            item['point']['id'] == point && item['point']['siteId'] == site,
            'draft snapshot',
          );
          _validatePoint(item['point']);
        }
        _textFields(item, ['operator', 'input', 'action', 'note', 'recheck']);
        for (final field in ['start', 'end']) {
          _check(item[field] == null || _time(item[field]), 'draft window');
        }
        _check(
          item['measured'] == null || _time(item['measured']),
          'draft time',
        );
        _check(
          item['followUp'] == null || _time(item['followUp']),
          'draft reminder',
        );
        _check(
          item['selected'] == null ||
              item['selected'] is List &&
                  (item['selected'] as List).every((value) => value is String),
          'draft options',
        );
        _check(
          point == null || points.containsKey(point) && points[point] == site,
          'draft reference',
        );
      case 'site':
        _enabled(item);
        _textFields(item, ['address', 'note']);
        _check(item['name'] is String, 'site name');
        sites.add(id);
      case 'person':
        _enabled(item);
        _textFields(item, ['role']);
        _check(item['order'] == null || item['order'] is int, 'sort order');
        _check(item['name'] is String, 'operator name');
        people[id] = site;
      case 'point':
        _validatePoint(item);
        final op = item['personId'];
        _check(
          op == null || op == '' || people[op] == site,
          'operator reference',
        );
        points[id] = site;
      case 'task':
        _textFields(item, ['unavailable', 'ruleId']);
        _check(
          item['unavailableAt'] == null || _time(item['unavailableAt']),
          'unavailable date',
        );
        _check(
          _time(item['start']) &&
              _time(item['end']) &&
              item['start'] <= item['end'] &&
              DateTime.tryParse(item['day']) != null,
          'task',
        );
        tasks[id] = point;
      case 'record':
        _check(item['late'] == null || item['late'] is bool, 'late flag');
        final task = item['taskId'];
        _check(
          task == null ||
              tasks[task] == point &&
                  (item['deleted'] != null || filled.add(task)),
          'task reference',
        );
        _check(
          _time(item['measured']) &&
              _time(item['entered']) &&
              _number(item['value']) &&
              item['result'] ==
                  result((item['value'] as num).toDouble(), item['point']) &&
              item['operator'] is String &&
              item['note'] is String &&
              item['actions'] is List &&
              item['rechecks'] is List &&
              item['revisions'] is List &&
              item['photos'] is List,
          'record',
        );
        for (final field in ['start', 'end', 'deleted', 'closed', 'followUp']) {
          _check(item[field] == null || _time(item[field]), 'record time');
        }
        for (final J a in item['actions']) {
          _textFields(a, ['operator']);
          _check(_time(a['at']) && a['text'] is String, 'action');
        }
        for (final J r in item['rechecks']) {
          _textFields(r, ['operator', 'note', 'result']);
          _check(_time(r['at']) && _number(r['value']), 'recheck');
          final verdict = result((r['value'] as num).toDouble(), item['point']);
          r['result'] ??= verdict;
          _check(r['result'] == verdict, 'recheck result');
        }
        for (final J r in item['revisions']) {
          _check(
            _time(r['at']) && r['reason'] is String && r['field'] is String,
            'revision',
          );
        }
    }
    if (kind == 'record' || kind == 'draft') {
      for (final String photo in item['photos'] ?? []) {
        _check(
          _photoName.hasMatch(photo) && !photo.startsWith('thumb_'),
          'photo name',
        );
        photos.add(photo);
      }
    }
  }

  _Inventory(File file, {Directory? rebuild}) {
    // Isolates do not inherit the host's SQLite dynamic library override.
    if (Platform.isIOS) {
      open.overrideFor(
        OperatingSystem.iOS,
        () => DynamicLibrary.open('/usr/lib/libsqlite3.dylib'),
      );
    }
    final source = sqlite3.open(file.path, mode: OpenMode.readOnly);
    Database? clean;
    PreparedStatement? write, query;
    try {
      schema = source.userVersion;
      _check(schema >= 1 && schema <= Store.schema, 'version');
      _check(
        source
            .select(
              "SELECT 1 FROM sqlite_master WHERE (type='table' AND name!='items') OR type NOT IN ('table','index') OR sql LIKE 'CREATE VIRTUAL%'",
            )
            .isEmpty,
        'unexpected schema',
      );
      _check(
        source.select('PRAGMA integrity_check(1)').single.values.first == 'ok',
        'SQLite',
      );
      if (rebuild != null) {
        // Use the installed app's schema and indexes. Imported SQL, triggers
        // and database metadata are never promoted to the live store.
        Store(rebuild).dispose();
        clean = sqlite3.open('${rebuild.path}/$_database');
        clean.execute('BEGIN; DELETE FROM items');
        write = clean.prepare('INSERT INTO items(kind,id,data) VALUES(?,?,?)');
      }
      query = source.prepare('SELECT id,data FROM items WHERE kind=?');
      var seen = 0;
      for (final kind in ['settings', ...counts.keys]) {
        final cursor = query.selectCursor([kind]);
        while (cursor.moveNext()) {
          final row = cursor.current;
          final J item = jsonDecode(row['data']);
          _validate(kind, row['id'], item);
          write?.execute([kind, row['id'], jsonEncode(item)]);
          seen++;
        }
      }
      _check(
        seen == source.select('SELECT COUNT(*) FROM items').single.values.first,
        'unknown entity',
      );
      final prefs = settings!;
      _textFields(prefs, ['lastOperator', 'lastPoint']);
      _check(
        [null, 'C', 'F'].contains(prefs['unit']) &&
            [null, '.', ','].contains(prefs['decimal']),
        'format',
      );
      _check(
        prefs['siteId'] == null ||
            prefs['siteId'] == '' ||
            sites.contains(prefs['siteId']),
        'active site',
      );
      _check(
        [null, 'dark', 'light'].contains(prefs['theme']) &&
            [null, 'en', 'zh'].contains(prefs['language']),
        'preferences',
      );
      for (final key in ['locked', 'mask', 'onboarded', 'reminders']) {
        _check(prefs[key] == null || prefs[key] is bool, 'boolean');
      }
      final through = DateTime.tryParse(prefs['through'] ?? '');
      _check(
        through != null && through.year >= 1970 && through.year <= 9999,
        'calendar',
      );
      counts['photo'] = photos.length;
      clean?.execute('COMMIT');
    } finally {
      query?.dispose();
      write?.dispose();
      clean?.dispose();
      source.dispose();
    }
  }
}

Future<String> _digest(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

/// [snapshot] is a VACUUM INTO snapshot, not the live ledger.
Future<void> packBackup(Directory snapshot, Directory live, File output) async {
  final ledger = File('${snapshot.path}/$_database');
  final contents = _Inventory(ledger);
  final hashes = <String, String>{};
  final sink = OutputFileStream(output.path);
  final zip = ZipEncoder()..startEncode(sink);
  try {
    Future<void> add(String name, File file) async {
      _check(
        FileSystemEntity.typeSync(file.path, followLinks: false) ==
            FileSystemEntityType.file,
        'missing photo',
      );
      hashes[name] = await _digest(file);
      final stream = InputFileStream(file.path);
      try {
        final entry = ArchiveFile.stream(name, stream);
        if (name.startsWith('photos/')) {
          entry.compression = CompressionType.none;
        }
        zip.add(entry, autoClose: false);
      } finally {
        stream.closeSync();
      }
    }

    await add(_database, ledger);
    for (final photo in contents.photos) {
      await add('photos/$photo', File('${live.path}/photos/$photo'));
      final thumb = File('${live.path}/photos/thumb_$photo');
      if (thumb.existsSync()) await add('photos/thumb_$photo', thumb);
    }
    zip.add(
      ArchiveFile.string(
        _manifest,
        jsonEncode({
          'app': 'CoCFX',
          'version': _version,
          'schemaVersion': contents.schema,
          'createdAt': epoch,
          'counts': contents.counts,
          'sha256': hashes,
        }),
      ),
    );
    zip.endEncode();
  } finally {
    sink.closeSync();
  }
}

/// Limit writes during decompression even when a corrupt entry lies about its
/// size. The encoder stores photos and compresses SQLite and the manifest.
class _CheckedSink extends OutputFileStream {
  final int size;
  int crc = 0;
  _CheckedSink(String path, this.size)
    : super.withFileHandle(
        FileHandle(path, mode: FileAccess.write),
        bufferSize: 65536,
      );
  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final n = length ?? bytes.length;
    _check(this.length + n <= size, 'expanded size');
    crc = getCrc32(n == bytes.length ? bytes : bytes.sublist(0, n), crc);
    super.writeBytes(bytes, length: length);
  }
}

Future<J> unpackBackup(File input, Directory stage) async {
  final stream = InputFileStream(input.path);
  final length = input.lengthSync();
  final files = <String, ZipFileHeader>{};
  try {
    final directory = ZipDirectory()..read(stream);
    _check(
      directory.totalCentralDirectoryEntries == directory.fileHeaders.length,
      'ZIP index',
    );
    for (final h in directory.fileHeaders) {
      final name = h.filename;
      final file = h.file!;
      _check(
        !files.containsKey(name) &&
            file.filename == name &&
            file.flags & 1 == 0 &&
            h.generalPurposeBitFlag & 1 == 0 &&
            h.externalFileAttributes >> 16 & 0xf000 != 0xa000 &&
            (h.compressionMethod == 0 || h.compressionMethod == 8) &&
            (name == _database ||
                name == _manifest ||
                name.startsWith('photos/') &&
                    _photoName.hasMatch(name.substring(7))),
        'ZIP entry',
      );
      _check(
        h.compressedSize > 0 &&
            h.compressedSize <= length &&
            h.uncompressedSize > 0 &&
            h.uncompressedSize <= h.compressedSize * 1100,
        'sizes',
      );
      files[name] = h;
    }
    _check(
      files.containsKey(_manifest) && files.containsKey(_database),
      'missing manifest',
    );
    stage.createSync(recursive: true);
    final ready = Directory('${stage.path}/verified');
    _check(!ready.existsSync(), 'staging');
    Directory('${ready.path}/photos').createSync(recursive: true);
    File extract(String name, Directory target) {
      final header = files[name]!;
      final destination = File('${target.path}/$name');
      _check(!destination.existsSync(), 'duplicate');
      final sink = _CheckedSink(destination.path, header.uncompressedSize);
      try {
        header.file!.decompress(sink);
        _check(
          sink.length == header.uncompressedSize &&
              sink.crc == header.crc32 &&
              sink.crc == header.file!.crc32,
          'ZIP checksum',
        );
      } finally {
        sink.closeSync();
      }
      return destination;
    }

    _check(
      files[_manifest]!.uncompressedSize <= length * 4 + 4096,
      'manifest length',
    );
    final J manifest = jsonDecode(extract(_manifest, stage).readAsStringSync());
    _check(
      manifest['version'] == _version && manifest['app'] == 'CoCFX',
      'version',
    );
    _check(_time(manifest['createdAt']), 'backup date');
    final J hashes = manifest['sha256'];
    _check(
      hashes.length == files.length - 1 &&
          hashes.keys.every((k) => k != _manifest && files.containsKey(k)),
      'file list',
    );
    final ledger = extract(_database, stage);
    _check(hashes[_database] == await _digest(ledger), 'database checksum');
    final contents = _Inventory(ledger, rebuild: ready);
    _check(contents.schema == manifest['schemaVersion'], 'version');
    final J counts = manifest['counts'];
    _check(
      counts.length == contents.counts.length &&
          contents.counts.entries.every((e) => counts[e.key] == e.value),
      'counts',
    );
    _check(
      contents.photos.every((p) => hashes.containsKey('photos/$p')),
      'missing photo',
    );
    for (final name in hashes.keys.where((n) => n.startsWith('photos/'))) {
      final filename = name.substring(7).replaceFirst(RegExp(r'^thumb_'), '');
      _check(contents.photos.contains(filename), 'orphan photo');
      _check(
        hashes[name] == await _digest(extract(name, ready)),
        'photo checksum',
      );
    }
    return {
      'createdAt': manifest['createdAt'],
      ...contents.counts,
      'locked': contents.settings!['locked'] == true,
    };
  } finally {
    stream.closeSync();
  }
}
