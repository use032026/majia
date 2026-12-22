part of 'hls.dart';

// Flat ISO BMFF. Each sample is its own chunk, so interleaving in the source
// can be retained without buffering an entire track. Tables use 64-bit offsets.
Uint8List _uint(int n, int bytes) {
  final b = Uint8List(bytes);
  for (var i = bytes - 1; i >= 0; i--) {
    b[i] = n & 255;
    n >>= 8;
  }
  return b;
}

Uint8List _u16(int n) => _uint(n, 2);
Uint8List _u32(int n) => _uint(n, 4);
// Keep movie tables in typed byte arrays. Expanding a long movie to a Dart
// List<int> at each container level wastes many times the final file size.
Uint8List _container(String type, List<List<int>> fields) {
  final n = fields.fold<int>(8, (size, field) => size + field.length);
  final result = Uint8List(n);
  ByteData.sublistView(result).setUint32(0, n);
  result.setRange(4, 8, type.codeUnits);
  var cursor = 8;
  for (final field in fields) {
    result.setRange(cursor, cursor + field.length, field);
    cursor += field.length;
  }
  return result;
}

Uint8List _box(String name, List<int> payload) => _container(name, [payload]);
Uint8List _full(String name, List<int> payload, [int flags = 0]) =>
    _container(name, [_u32(flags), payload]);
final _identity = [
  ..._u32(65536),
  ...Uint8List(12),
  ..._u32(65536),
  ...Uint8List(12),
  ..._u32(1 << 30),
];
final _ftyp = _box('ftyp', [
  ...'isom'.codeUnits,
  ..._u32(512),
  ...'isomiso2avc1mp41'.codeUnits,
]);
const _clock = 90000;
const _movieScale = 1000;

class _Sample {
  _Sample(this.offset, this.size, this.dts, this.pts, this.key);
  final int offset, size, dts, pts;
  final bool key;
}

class _Track {
  _Track(this.video);
  final bool video;
  int width = 0, height = 0, rate = 0;
  List<int>? description;
  final samples = <_Sample>[];
  int get scale => rate > 0 ? rate : _clock;
  int? lastDuration;
  int delayMs = 0;
  List<int> matrix = _identity;
  int get firstPts => samples.first.pts;
  int get firstTime => delayMs + (firstPts * _movieScale / scale).round();
  int durationAt(int i) {
    if (lastDuration != null && i == samples.length - 1) return lastDuration!;
    if (!video && lastDuration == null) return 1024;
    if (samples.length == 1) return 3750;
    final next = math.min(i + 1, samples.length - 1);
    return samples[next].dts - samples[next - 1].dts;
  }

  int get duration =>
      samples.last.dts - samples.first.dts + durationAt(samples.length - 1);
  int get movieDuration => (duration * _movieScale / scale).round();

  Uint8List runs(String name, int Function(int) field) {
    var n = 0, old = field(0), count = 0;
    final body = BytesBuilder();
    for (var i = 0; i <= samples.length; i++) {
      final value = i < samples.length ? field(i) : null;
      if (value != old) {
        body.add(_u32(count));
        body.add(_u32(old));
        n++;
        count = 0;
        if (value != null) old = value;
      }
      count++;
    }
    return _container(name, [_u32(0), _u32(n), body.takeBytes()]);
  }

  Uint8List box(int start) {
    final delay = firstTime - start;
    final mediaStart = firstPts - samples.first.dts;
    if (mediaStart < 0 ||
        delay < 0 ||
        duration > 0xffffffff ||
        description == null) {
      _fail('timeline');
    }
    final sync = <int>[
      if (video)
        for (var i = 0; i < samples.length; i++)
          if (samples[i].key) i + 1,
    ];
    final sizes = ByteData(8 + 4 * samples.length)
      ..setUint32(4, samples.length);
    final chunks = ByteData(4 + 8 * samples.length)
      ..setUint32(0, samples.length);
    for (var i = 0; i < samples.length; i++) {
      sizes.setUint32(8 + i * 4, samples[i].size);
      chunks.setUint64(4 + i * 8, samples[i].offset);
    }
    final stbl = _container('stbl', [
      _container('stsd', [_u32(0), _u32(1), description!]),
      runs('stts', durationAt),
      if (video) runs('ctts', (i) => samples[i].pts - samples[i].dts),
      if (video)
        _full('stss', [
          ..._u32(sync.length),
          for (final key in sync) ..._u32(key),
        ]),
      _full('stsc', [for (var i = 0; i < 4; i++) ..._u32(1)]),
      _full('stsz', sizes.buffer.asUint8List()),
      _full('co64', chunks.buffer.asUint8List()),
    ]);
    final dinf = _box(
      'dinf',
      _full('dref', [..._u32(1), ..._full('url ', [], 1)]),
    );
    final minf = _container('minf', [
      if (video)
        _full('vmhd', Uint8List(8), 1)
      else
        _full('smhd', Uint8List(4)),
      dinf,
      stbl,
    ]);
    final mdia = _container('mdia', [
      _full('mdhd', [
        ...Uint8List(8),
        ..._u32(scale),
        ..._u32(duration),
        ..._u16(0x55c4),
        0,
        0,
      ]),
      _full('hdlr', [
        ..._u32(0),
        ...(video ? 'vide' : 'soun').codeUnits,
        ...Uint8List(13),
      ]),
      minf,
    ]);
    final tkhd = _full('tkhd', [
      ...Uint8List(8),
      ..._u32(video ? 1 : 2),
      ..._u32(0),
      ..._u32(movieDuration + delay),
      ...Uint8List(12),
      ..._u16(video ? 0 : 256),
      0,
      0,
      ...matrix,
      ..._u32(width << 16),
      ..._u32(height << 16),
    ], 7);
    final edts = _box(
      'edts',
      _full('elst', [
        ..._u32(delay > 0 ? 2 : 1),
        if (delay > 0) ...[..._u32(delay), ..._u32(-1), ..._u32(65536)],
        ..._u32(movieDuration),
        ..._u32(mediaStart),
        ..._u32(65536),
      ]),
    );
    return _container('trak', [tkhd, edts, mdia]);
  }
}

class _Mux {
  final video = _Track(true), audio = _Track(false);
  final BytesBuilder data = BytesBuilder(copy: false);
  int offset = _ftyp.length + 16;

  void sample(_Track track, Uint8List bytes, int dts, int pts, bool key) {
    if (bytes.isEmpty || track.samples.length > 1000000) _fail('limit');
    if (track.samples.isNotEmpty) {
      final dx = dts - track.samples.last.dts;
      if (dx <= 0 || dx > track.scale * 2) _fail('timeline');
    }
    if (pts < dts) _fail('timeline');
    track.samples.add(_Sample(offset, bytes.length, dts, pts, key));
    data.add(bytes);
    offset += bytes.length;
  }

  Future<void> flush(RandomAccessFile out) async {
    if (await out.position() == 0) {
      await out.writeFrom(_ftyp);
      await out.writeFrom([0, 0, 0, 1, ...'mdat'.codeUnits, ...Uint8List(8)]);
    }
    await out.writeFrom(data.takeBytes());
  }

  Future<void> finish(RandomAccessFile out, double seconds) async {
    final tracks = [video, if (audio.samples.isNotEmpty) audio];
    if (video.samples.isEmpty || !video.samples.first.key) _fail('corrupt');
    final start = tracks.map((t) => t.firstTime).reduce(math.min);
    final duration = tracks
        .map((t) => t.movieDuration + t.firstTime - start)
        .reduce(math.max);
    for (final t in tracks) {
      if ((seconds - t.movieDuration / _movieScale).abs() > .3 ||
          t.firstTime - start > 300) {
        _fail('timeline');
      }
    }
    final mvhd = _full('mvhd', [
      ...Uint8List(8),
      ..._u32(_movieScale),
      ..._u32(duration),
      ..._u32(65536),
      ..._u16(256),
      ...Uint8List(10),
      ..._identity,
      ...Uint8List(24),
      ..._u32(3),
    ]);
    await out.writeFrom(
      _container('moov', [mvhd, for (final t in tracks) t.box(start)]),
    );
    await out.setPosition(_ftyp.length + 8);
    await out.writeFrom(_uint(offset - _ftyp.length, 8));
  }
}
