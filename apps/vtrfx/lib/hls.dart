import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

part 'hls_cache.dart';
part 'hls_mp4.dart';
part 'hls_ts.dart';
part 'hls_fragments.dart';

/// Diagnostics contain no source paths, query strings, or playlist content.
class HlsException implements Exception {
  const HlsException(this.code, {this.index, this.origin});
  final String code;
  final int? index;
  final String? origin;

  @override
  String toString() => code;

  String message(bool chinese) {
    final (zh, en) = switch (code) {
      'changed' => (
        '清单已变化，请重新检查并确认清晰度。',
        'The playlist changed. Inspect it again and confirm the quality.',
      ),
      'cancelled' => ('已取消。', 'Cancelled.'),
      'confirm' => (
        '清单引用了网络资源，请先确认来源。',
        'Confirm the remote source before loading this playlist.',
      ),
      'unsafe' => (
        '请使用同一 HTTPS 来源，或所选目录内的相对路径。',
        'Use the same HTTPS origin or files inside the selected folder.',
      ),
      'missing' =>
        index == null
            ? (
                '找不到清单或初始化段，请重新选择完整文件夹。',
                'Playlist or initialization file missing. Select the complete folder.',
              )
            : (
                '缺少第 $index 段，请重新选择完整文件夹。',
                'Segment $index is missing. Select the complete folder.',
              ),
      'gap' => (
        '清单缺少第 $index 段，请获取完整清单。',
        'Segment $index is missing from this playlist. Use a complete playlist.',
      ),
      'network' => (
        '无法读取网络资源，请检查网络后重试。',
        'Unable to load the remote file. Check your connection and retry.',
      ),
      'expired' => (
        '资源不可用或链接已过期，请更换链接。',
        'Resource unavailable or link expired. Try another link.',
      ),
      'live' => ('请使用已经结束的点播清单。', 'Choose a completed, on-demand playlist.'),
      'encrypted' => (
        '不支持加密或受保护的内容。',
        'Encrypted or protected media is unsupported.',
      ),
      'tracks' => (
        '仅支持一路视频和可选的内含 AAC 音轨。',
        'Choose a single video with optional embedded AAC audio.',
      ),
      'codec' => (
        '请选择编码一致的 H.264 TS 或 H.264 / HEVC fMP4 分片。',
        'Use consistent H.264 TS or H.264 / HEVC fMP4 segments.',
      ),
      'timeline' => (
        '分片时间轴不连续或时长不符，请检查完整性。',
        'Segment timeline or duration mismatch. Check the source.',
      ),
      'corrupt' => (
        '分片内容不完整或损坏，请重新获取。',
        'Incomplete or damaged media. Obtain a fresh copy.',
      ),
      'limit' => (
        '清单、单段大小或总时长超出支持范围。',
        'Playlist, segment size, or duration exceeds the supported limit.',
      ),
      'space' => (
        '存储空间不足。请清理后重试。',
        'Storage is full. Free up space and retry.',
      ),
      'output' => ('无法写入新文件，请重试。', 'Could not write a new file. Please retry.'),
      'unsupported' => (
        '暂不支持此清单结构，请使用独立分片。',
        'Unsupported playlist structure. Use separate segment files.',
      ),
      _ => (
        '无法解析清单，请选择有效的 M3U8 文件。',
        'Invalid playlist. Select a valid M3U8 file.',
      ),
    };
    return chinese ? zh : en;
  }
}

Never _fail([String code = 'invalid']) => throw HlsException(code);

// Private identity includes the resolved (possibly signed) URI. Never expose
// that URI to diagnostics, persistence, or the display-only choice list.
typedef _Choice = ({Uri uri, int width, int height, int bandwidth});

/// Each operation owns its network client and cancellation token.
/// File sources are absolute paths to the root playlist in an authorized folder.
class HlsEngine {
  HlsEngine({this.cache});
  final SegmentCache? cache;
  String? _cacheKey;
  Future<int> savedCount() async => await cache?.count(_cacheKey) ?? 0;
  Future<void> discard() async => cache?.discard(_cacheKey);
  String? authorizedOrigin;
  String? _source;
  _Choice? _selection;
  List<Map<String, dynamic>> _available = const [];
  List<Map<String, dynamic>> get availableVariants => _available;

  void _reset(String source) {
    _cacheKey = null;
    _source = source;
    _selection = null;
    _available = const [];
  }

  _Job? _current;
  void cancel() => _current?.cancel();

  Future<T> _run<T>(String source, Future<T> Function(_Job) action) async {
    cancel();
    if (_source != source) _reset(source);
    final job = _Job(authorizedOrigin);
    _current = job;
    try {
      await job.open(source);
      final value = await action(job);
      job.check();
      return value;
    } on HlsException {
      rethrow;
    } on FileSystemException catch (e) {
      _fail(e.osError?.errorCode == 28 ? 'space' : 'output');
    } on FormatException {
      _fail();
    } on UnsupportedError {
      _fail('unsafe');
    } on RangeError {
      _fail('corrupt');
    } finally {
      if (_current == job) _current = null;
      job.cancel();
    }
  }

  Future<Map<String, dynamic>> inspect(String source, [int variant = 0]) {
    _reset(source);
    return _run(source, (job) async {
      await job.parse(job.root, true);
      job.check();
      _available = List.unmodifiable(
        job.variants.map((v) => Map<String, dynamic>.unmodifiable(v)),
      );
      final selection = await job.select(variant);
      job.check();
      _selection = selection;
      _cacheKey = job.cacheKey;
      final saved = await cache?.count(_cacheKey) ?? 0;
      return {
        'network': _cacheKey != null,
        'saved': saved,
        'duration': job.duration,
        'count': job.items.length,
        'variants': _available,
      };
    });
  }

  Future<void> merge(
    String source,
    String output,
    int variant,
    void Function(double) progress, {
    bool retainUntilCommit = false,
  }) => _run(source, (job) async {
    await job.parse(job.root, true);
    job.check();
    await job.select(variant, expected: _selection);
    final key = job.cacheKey;
    if (_selection != null && key != _cacheKey) _fail('changed');
    final use = key != null ? cache : null;
    final file = File(output);
    await file.create(exclusive: true);
    try {
      final out = await file.open(mode: FileMode.write);
      try {
        final init = job.init;
        final _Assembler assembler = init == null
            ? _Transport(out, job.check)
            : _Fragments(out, await job.read(init, 4 << 20));
        for (var i = 0; i < job.items.length; i++) {
          final local = job.items[i].scheme == 'file';
          final saved = local ? null : await use?.get(key!, i);
          final segment =
              saved ?? await job.read(job.items[i], 48 << 20, index: i + 1);
          await assembler.add(segment, job.lengths[i]);
          job.check();
          if (!local && saved == null) await use?.put(key!, i, segment);
          progress((i + 1) / job.items.length);
          job.check();
        }
        await assembler.finish(job.duration);
      } finally {
        await out.close();
      }
      job.check();
      if (!retainUntilCommit) await use?.discard(key);
    } catch (error) {
      await file.delete();
      if (error is HlsException &&
          const {'corrupt', 'codec', 'timeline'}.contains(error.code)) {
        await use?.discard(key);
      }
      rethrow;
    }
  });
}

abstract interface class _Assembler {
  Future<void> add(Uint8List data, double seconds);
  Future<void> finish(double seconds);
}

class _Job {
  final _snapshots = <String>[];
  String? get cacheKey => items.any((uri) => uri.scheme == 'https')
      ? sha256.convert(utf8.encode(_snapshots.join('|'))).toString()
      : null;
  _Job(this.approved);
  final String? approved;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  static const timeout = Duration(seconds: 30);
  bool stopped = false;
  String? folder;
  late final Uri root;
  Uri? init;
  final variants = <Map<String, dynamic>>[];
  final choices = <Uri>[];
  final items = <Uri>[];
  final lengths = <double>[];
  double duration = 0;

  void check() {
    if (stopped) _fail('cancelled');
  }

  void cancel() {
    stopped = true;
    client.close(force: true);
  }

  Future<void> open(String source) async {
    if (source.startsWith('/')) {
      if (await FileSystemEntity.type(source, followLinks: false) !=
          FileSystemEntityType.file) {
        _fail('missing');
      }
      root = Uri.file(await File(source).resolveSymbolicLinks());
      folder = File.fromUri(root).parent.path;
    } else {
      root = Uri.parse(source);
      _https(root);
    }
    check();
  }

  void _https(Uri u) {
    if (u.scheme != 'https' ||
        u.host.isEmpty ||
        u.userInfo.isNotEmpty ||
        u.hasFragment) {
      _fail('unsafe');
    }
    if (folder == null && u.origin != root.origin) _fail('unsafe');
    if (folder != null && u.origin != approved) {
      if (approved != null) _fail('unsafe');
      throw HlsException('confirm', origin: u.origin);
    }
  }

  Uri resolve(Uri base, String raw) {
    if (raw.isEmpty ||
        raw.contains('\\') ||
        raw.contains(r'{$') ||
        raw.contains('\u0000')) {
      _fail('unsafe');
    }
    final ref = Uri.parse(raw);
    if (base.scheme == 'file' && !ref.hasScheme) {
      if (ref.hasAuthority ||
          raw.startsWith('/') ||
          ref.hasQuery ||
          ref.hasFragment) {
        _fail('unsafe');
      }
      final result = base.resolveUri(ref);
      if (result.pathSegments.any((s) => s == '..' || s.contains('/'))) {
        _fail('unsafe');
      }
      final path = result.toFilePath();
      if (!path.startsWith('$folder/') || path.contains('\u0000')) {
        _fail('unsafe');
      }
      return result;
    }
    final result = base.resolveUri(ref);
    _https(result);
    return result;
  }

  Future<Uint8List> read(Uri uri, int max, {int? index}) async {
    check();
    final data = BytesBuilder(copy: false);
    try {
      Stream<List<int>> chunks;
      if (uri.scheme == 'file') {
        final f = File.fromUri(uri);
        final real = await f.resolveSymbolicLinks();
        if (!real.startsWith('$folder/') ||
            await FileSystemEntity.type(real) != FileSystemEntityType.file) {
          _fail('unsafe');
        }
        chunks = File(real).openRead();
      } else {
        _https(uri);
        final request = await client.getUrl(uri).timeout(timeout);
        request.followRedirects = false;
        final response = await request.close().timeout(timeout);
        if (response.statusCode != HttpStatus.ok) {
          _fail(response.statusCode >= 500 ? 'network' : 'expired');
        }
        chunks = response.timeout(timeout);
      }
      await for (final part in chunks) {
        check();
        if (data.length + part.length > max) _fail('limit');
        data.add(part);
      }
    } on HlsException {
      rethrow;
    } on FileSystemException {
      check();
      throw HlsException('missing', index: index);
    } catch (_) {
      check();
      _fail('network');
    }
    check();
    if (data.isEmpty) _fail('corrupt');
    return data.takeBytes();
  }

  Future<_Choice> select(int variant, {_Choice? expected}) async {
    if (variant < 0 || variant >= math.max(choices.length, 1)) {
      _fail(expected == null ? 'invalid' : 'changed');
    }
    final _Choice selection = choices.isEmpty
        ? (uri: root, width: 0, height: 0, bandwidth: 0)
        : (
            uri: choices[variant],
            width: variants[variant]['width'],
            height: variants[variant]['height'],
            bandwidth: variants[variant]['bandwidth'],
          );
    // Compare before following a child playlist, not just after fetching it.
    if (expected != null && expected != selection) _fail('changed');
    if (choices.isNotEmpty) await parse(selection.uri, false);
    if (items.isEmpty) _fail();
    // Check local references before starting conversion. Resolve again upon
    // opening each file so an intervening change cannot widen the scope.
    final files = [?init, ...items];
    for (var i = 0; i < files.length; i++) {
      if (files[i].scheme != 'file') continue;
      check();
      try {
        final real = await File.fromUri(files[i]).resolveSymbolicLinks();
        if (!real.startsWith('$folder/')) _fail('unsafe');
        if (!await File(real).exists()) _fail('missing');
      } on FileSystemException {
        throw HlsException(
          'missing',
          index: init == null
              ? i + 1
              : i == 0
              ? null
              : i,
        );
      }
    }
    return selection;
  }

  Map<String, String> attributes(String value) {
    final fields = <String, String>{};
    final re = RegExp(r'([A-Z0-9-]+)=(?:"([^"]*)"|([^",\s]+))(?:,\s*|$)');
    var pos = 0;
    while (pos < value.length) {
      final m = re.matchAsPrefix(value, pos);
      if (m == null || fields.containsKey(m[1])) _fail();
      fields[m[1]!] = m[2] ?? m[3]!;
      pos = m.end;
    }
    return fields;
  }

  Future<void> parse(Uri uri, bool masterAllowed) async {
    final text = utf8.decode(await read(uri, 4 << 20));
    // iOS may relocate the sandbox, and a document provider creates a fresh
    // import directory each time the same playlist is selected.
    final identity = uri.scheme == 'file'
        ? uri.toFilePath().substring(folder!.length)
        : uri.toString();
    _snapshots.add(
      sha256.convert(utf8.encode(jsonEncode([identity, text]))).toString(),
    );
    var ended = false, media = false, master = false;
    double? pending;
    Map<String, dynamic>? option;
    final lines = const LineSplitter().convert(text.trim());
    if (lines.isEmpty || lines.first.trim() != '#EXTM3U') _fail();
    var lineCount = 0;
    for (final raw in lines.skip(1)) {
      if (++lineCount % 1024 == 0) {
        await Future<void>.delayed(Duration.zero);
        check();
      }
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (!line.startsWith('#')) {
        if (option != null) {
          variants.add(option);
          choices.add(resolve(uri, line));
          option = null;
        } else if (pending != null) {
          if (items.length >= 50000) _fail('limit');
          items.add(resolve(uri, line));
          lengths.add(pending);
          duration += pending;
          if (duration > 43200) _fail('limit');
          pending = null;
        } else {
          _fail();
        }
        continue;
      }
      if (!line.startsWith('#EXT')) {
        if (line.toUpperCase().startsWith('#EXT')) _fail();
        continue;
      }
      final colon = line.indexOf(':');
      final tag = colon < 0 ? line : line.substring(0, colon);
      final value = colon < 0 ? '' : line.substring(colon + 1).trim();
      if (!RegExp(r'^#EXT[A-Z0-9-]+$').hasMatch(tag)) _fail();
      switch (tag) {
        case '#EXT-X-SESSION-KEY':
        case '#EXT-X-KEY':
          if (tag == '#EXT-X-SESSION-KEY' || value != 'METHOD=NONE') {
            _fail('encrypted');
          }
          media = true;
        case '#EXT-X-STREAM-INF':
          master = true;
          if (option != null || choices.length >= 128) _fail();
          final a = attributes(value);
          final dims = (a['RESOLUTION'] ?? '0x0').split('x');
          final width = int.parse(dims.first), height = int.parse(dims.last);
          final rate = int.parse(a['BANDWIDTH'] ?? '0');
          if (dims.length != 2 || width < 0 || height < 0 || rate <= 0) _fail();
          final label = rate >= 1000000
              ? '${(rate / 1000000).toStringAsFixed(2)} Mbps'
              : '${(rate / 1000).ceil()} kbps';
          option = {
            'bandwidth': rate,
            'width': width,
            'height': height,
            'label': height > 0
                ? '${math.min(width, height)}p · $label'
                : label,
          };
        case '#EXT-X-MEDIA':
          master = true;
          if (attributes(value).containsKey('URI')) _fail('tracks');
        case '#EXT-X-MAP':
          media = true;
          final attrs = attributes(value);
          if (attrs.containsKey('BYTERANGE')) _fail('unsupported');
          final m = resolve(uri, attrs['URI'] ?? '');
          if (init != null && init != m || init == null && items.isNotEmpty) {
            _fail('codec');
          }
          init = m;
        case '#EXTINF':
          media = true;
          if (pending != null) {
            throw HlsException('gap', index: items.length + 1);
          }
          pending = double.parse(value.split(',').first);
          if (!pending.isFinite || pending <= 0) _fail();
        case '#EXT-X-ENDLIST':
          media = true;
          if (ended || colon >= 0) _fail();
          ended = true;
        case '#EXT-X-GAP':
          throw HlsException('gap', index: items.length + 1);
        case '#EXT-X-SKIP':
        case '#EXT-X-PART':
        case '#EXT-X-PRELOAD-HINT':
          _fail('live');
        case '#EXT-X-DISCONTINUITY':
          _fail('timeline');
        case '#EXT-X-BYTERANGE':
        case '#EXT-X-I-FRAMES-ONLY':
          _fail('unsupported');
        case '#EXTM3U':
          _fail();
      }
      if (master && (media || !masterAllowed)) _fail();
    }
    if (pending != null) throw HlsException('gap', index: items.length + 1);
    if (option != null) _fail();
    if (media && !ended) _fail('live');
    if (!media && !master) _fail();
  }
}
