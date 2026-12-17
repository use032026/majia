part of '../store.dart';

// Work in a separate isolate so ZIP I/O, hashing and verification do not
// stall rendering. Only JSON snapshots cross this boundary, never SQLite handles.
Future<Uint8List> _encodeAsync(RowData snapshot, String media) =>
    Isolate.run(() => _encode(snapshot, media));
Future<RowData> _inspectAsync(Uint8List bytes) =>
    Isolate.run(() => _verify(bytes, null));
Future<RowData> _stageAsync(Uint8List bytes, String path) =>
    Isolate.run(() => _verify(bytes, path));

const _manifest = 'manifest.json';
const _database = 'database.json';
const _version = 1;

Uint8List _encode(RowData snapshot, String media) {
  _checkSnapshot(snapshot);
  final digest = <String, String>{};
  final output = archive.OutputMemoryStream();
  final writer = archive.ZipEncoder()..startEncode(output);
  final db = utf8.encode(jsonEncode(snapshot));
  writer.add(archive.ArchiveFile.bytes(_database, db));
  digest[_database] = sha256.convert(db).toString();
  for (final name in _snapshotMedia(snapshot)) {
    final file = File('$media/$name');
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('Missing media');
    }
    final data = file.readAsBytesSync();
    final key = 'media/$name';
    digest[key] = sha256.convert(data).toString();
    // JPEG, HEIC and PNG are already compressed. Store one item at a time.
    writer.add(archive.ArchiveFile.noCompress(key, data.length, data));
  }
  final manifest = utf8.encode(
    jsonEncode({
      'app': 'XJDFX',
      'version': _version,
      'createdAt': now(),
      'sha256': digest,
    }),
  );
  writer.add(
    archive.ArchiveFile.noCompress(_manifest, manifest.length, manifest),
  );
  writer.endEncode();
  return output.getBytes();
}

RowData _verify(Uint8List bytes, String? stage) {
  try {
    return _verifyContent(bytes, stage);
  } on FileSystemException {
    rethrow;
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('Invalid XJDFX backup');
  }
}

RowData _verifyContent(Uint8List bytes, String? stage) {
  final directory = archive.ZipDirectory()
    ..read(archive.InputMemoryStream(bytes));
  _require(
    directory.filePosition + 22 == bytes.length &&
        directory.fileHeaders.length == directory.totalCentralDirectoryEntries,
    'archive directory',
  );
  final entries = <String, archive.ZipFileHeader>{};
  final names = <String>{};
  for (final header in directory.fileHeaders) {
    final name = header.filename;
    final file = header.file!;
    _require(
      name == _database ||
          name == _manifest ||
          (name.startsWith('media/') && _validName.hasMatch(name.substring(6))),
      'archive path',
    );
    // Only stored media and the deflated database are valid in this format.
    // Reject links, encryption, duplicates, and local/central name mismatch
    // before touching any payload. No ZIP path is passed to an extractor.
    _require(
      names.add(name.toLowerCase()) &&
          file.filename == name &&
          (header.externalFileAttributes >> 16) & 0xf000 != 0xa000 &&
          header.generalPurposeBitFlag & 1 == 0 &&
          file.flags & 1 == 0 &&
          header.compressionMethod == (name == _database ? 8 : 0) &&
          header.compressedSize == file.length &&
          header.crc32 == file.crc32,
      'archive entry',
    );
    entries[name] = header;
  }
  Uint8List read(String name) {
    final header = entries.remove(name)!;
    final raw = header.file!.getRawContent();
    final data = name == _database
        ? _inflate(raw, header.uncompressedSize)
        : raw;
    _require(
      data.length == header.uncompressedSize &&
          archive.getCrc32(data) == header.crc32,
      'CRC32',
    );
    return data;
  }

  final manifest = jsonDecode(utf8.decode(read(_manifest))) as RowData;
  _require(
    manifest['app'] == 'XJDFX' &&
        manifest['version'] == _version &&
        DateTime.tryParse(manifest.s('createdAt')) != null,
    'version',
  );
  final digest = manifest['sha256'] as RowData;
  Uint8List verified(String key) {
    final data = read(key);
    _require(digest.remove(key) == sha256.convert(data).toString(), 'SHA-256');
    return data;
  }

  final db = jsonDecode(utf8.decode(verified(_database))) as RowData;
  _checkSnapshot(db);
  for (final name in _snapshotMedia(db)) {
    final data = verified('media/$name');
    if (stage != null) {
      final file = File('$stage/$name')..createSync(exclusive: true);
      file.writeAsBytesSync(data, flush: true);
    }
  }
  _require(entries.isEmpty && digest.isEmpty, 'unexpected content');
  if (stage != null) return db;
  final tickets = db.rows('tickets');
  return {
    'version': _version,
    'createdAt': manifest['createdAt'],
    'tickets': tickets.length,
    'photos':
        tickets.fold<int>(0, (n, t) => n + t.rows('photos').length) +
        ((db['draft'] as RowData?)?.rows('photos').length ?? 0),
  };
}

Uint8List _inflate(Uint8List compressed, int expected) {
  // Bound expansion by both the declared size and the input size. A malformed
  // deflate stream must not force an unbounded allocation on the main isolate.
  _require(
    expected >= 0 && expected <= compressed.length * 1032,
    'database size',
  );
  final out = _CheckedBytes(expected);
  final sink = ZLibDecoder(raw: true).startChunkedConversion(out);
  for (var i = 0; i < compressed.length; i += 2048) {
    final end = i + 2048 < compressed.length ? i + 2048 : compressed.length;
    sink.add(Uint8List.sublistView(compressed, i, end));
  }
  sink.close();
  return out.bytes.takeBytes();
}

class _CheckedBytes implements Sink<List<int>> {
  _CheckedBytes(this.expected);
  final int expected;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    _require(data.length + bytes.length <= expected, 'inflated size');
    bytes.add(data);
  }

  @override
  void close() {}
}
