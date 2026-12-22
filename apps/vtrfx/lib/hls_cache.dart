part of 'hls.dart';

/// No URLs or request parameters on disk. The key covers the exact playlists
/// fetched, resolved origins, rendition, and init segment. A changed list starts
/// a different transfer. Only fully read segments have a commit marker.
class SegmentCache {
  SegmentCache(this.base);
  final Directory base;
  static final _pattern = RegExp(r'^[0-9a-f]{64}$');
  Directory dir(String key) {
    if (!_pattern.hasMatch(key)) throw const HlsException('invalid');
    return Directory('${base.path}/$key');
  }

  Future<int> count(String? key) async {
    if (key == null) return 0;
    try {
      return await dir(key)
          .list(followLinks: false)
          .where((f) => f is File && f.path.endsWith('.ok'))
          .length;
    } on FileSystemException {
      return 0;
    }
  }

  Future<int> pruneAndCount() async {
    var n = 0;
    if (!base.existsSync()) return n;
    final deadline = DateTime.now().subtract(const Duration(days: 7));
    await for (final d in base.list(followLinks: false)) {
      if (d is! Directory ||
          !_pattern.hasMatch(
            d.uri.pathSegments.where((e) => e.isNotEmpty).last,
          )) {
        continue;
      }
      try {
        if ((await d.stat()).modified.isBefore(deadline)) {
          await d.delete(recursive: true);
          continue;
        }
        if (await d
            .list(followLinks: false)
            .any((f) => f.path.endsWith('.ok'))) {
          n++;
        }
      } on FileSystemException {
        continue;
      }
    }
    return n;
  }

  Future<void> discard(String? key) async {
    if (key == null) return;
    try {
      await dir(key).delete(recursive: true);
    } on FileSystemException {
      /* best effort */
    }
  }

  Future<Uint8List?> get(String key, int index) async {
    final file = File('${dir(key).path}/$index.part');
    final marker = File('${file.path}.ok');
    try {
      if (!await marker.exists() ||
          await file.length() > 48 << 20 ||
          await marker.length() > 64) {
        return null;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty ||
          sha256.convert(bytes).toString() != await marker.readAsString()) {
        return null;
      }
      return bytes;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> put(String key, int index, Uint8List bytes) async {
    final folder = dir(key);
    await folder.create(recursive: true);
    final file = File('${folder.path}/$index.part');
    final marker = File('${file.path}.ok');
    if (await marker.exists()) await marker.delete();
    await file.writeAsBytes(bytes, flush: true);
    await marker.writeAsString(sha256.convert(bytes).toString(), flush: true);
  }
}
