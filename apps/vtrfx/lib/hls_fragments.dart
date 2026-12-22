part of 'hls.dart';

// Resolve movie-fragment-relative sample offsets and flatten into a seekable
// MP4. Preserve codec descriptions, transforms and relative presentation times.
// Merely concatenating init and fragments can fail in AVAssetReader.
class _Atom {
  _Atom(this.type, this.start, this.body);
  final String type;
  final int start;
  final Uint8List body;
  int u32(int i) => ByteData.sublistView(body).getUint32(i);
  int u64(int i) => ByteData.sublistView(body).getUint64(i);
  int get flags => u32(0) & 0xffffff;
  Iterable<_Atom> children([int offset = 0]) sync* {
    for (var i = offset; i < body.length;) {
      final size = u32(i);
      final type = String.fromCharCodes(body, i + 4, i + 8);
      if (size < 8 || i + size > body.length) _fail('corrupt');
      if (const [
        'pssh',
        'encv',
        'enca',
        'senc',
        'sinf',
        'saiz',
        'saio',
      ].contains(type)) {
        _fail('encrypted');
      }
      yield _Atom(type, i, Uint8List.sublistView(body, i + 8, i + size));
      i += size;
    }
  }

  _Atom one(String type, [int skip = 0]) {
    final matches = children(skip).where((b) => b.type == type).toList();
    if (matches.length != 1) _fail('corrupt');
    return matches.single;
  }
}

class _Clock {
  _Clock(this.scale, this.duration, this.size, this.flags, this.track);
  final int flags;
  final _Track track;
  final int scale, duration, size;
  int? next;
  int elapsed = 0;
}

class _Fragments implements _Assembler {
  _Fragments(this.out, Uint8List init) {
    final file = _Atom('', 0, init);
    file.one('ftyp');
    final moov = file.one('moov');
    final defaults = moov.one('mvex');
    final mvhd = moov.one('mvhd');
    final movieScale = mvhd.u32(mvhd.body[0] == 1 ? 20 : 12);
    if (movieScale == 0) _fail('corrupt');
    bool audio = false;
    for (final track in moov.children().where((a) => a.type == 'trak')) {
      final tkhd = track.one('tkhd');
      final id = tkhd.u32(tkhd.body[0] == 1 ? 20 : 12);
      final mdia = track.one('mdia');
      final mdhd = mdia.one('mdhd');
      final scale = mdhd.u32(mdhd.body[0] == 1 ? 20 : 12);
      if (scale <= 0 || clocks.containsKey(id)) _fail('corrupt');
      final minf = mdia.one('minf');
      final dref = minf.one('dinf').one('dref');
      if (dref.u32(4) != 1 || dref.one('url ', 8).flags != 1) _fail('unsafe');
      final stsd = minf.one('stbl').one('stsd');
      if (stsd.u32(4) != 1) _fail('tracks');
      final entries = stsd.children(8).toList();
      if (entries.length != 1) _fail('tracks');
      final entry = entries.single;
      if (ByteData.sublistView(entry.body).getUint16(6) != 1) _fail('unsafe');
      switch (entry.type) {
        case 'avc1':
        case 'hvc1':
        case 'hev1':
          if (video != null) _fail('tracks');
          video = id;
          entry.one(entry.type == 'avc1' ? 'avcC' : 'hvcC', 78);
        case 'mp4a':
          if (audio) _fail('tracks');
          audio = true;
        default:
          _fail('codec');
      }
      final trex = defaults
          .children()
          .where((a) => a.type == 'trex' && a.u32(4) == id)
          .toList();
      if (trex.length != 1) _fail('corrupt');
      final target = video == id ? mux.video : mux.audio;
      target.rate = scale;
      target.description = _box(entry.type, entry.body);
      if (target.video) {
        final dimensions = ByteData.sublistView(entry.body);
        target.width = dimensions.getUint16(24);
        target.height = dimensions.getUint16(26);
        final matrixStart = tkhd.body[0] == 1 ? 52 : 40;
        target.matrix = Uint8List.sublistView(
          tkhd.body,
          matrixStart,
          matrixStart + 36,
        );
      }
      // A single media edit may be preceded by one empty edit for A/V sync.
      for (final edits in track.children().where((a) => a.type == 'edts')) {
        final list = edits.one('elst');
        final count = list.u32(4);
        if (count == 0 || count > 2) _fail('unsupported');
        final long = list.body[0] == 1;
        final bytes = ByteData.sublistView(list.body);
        for (var k = 0; k < count; k++) {
          final pos = 8 + k * (long ? 20 : 12);
          final duration = long ? list.u64(pos) : list.u32(pos);
          final start = long
              ? bytes.getInt64(pos + 8)
              : bytes.getInt32(pos + 4);
          if (start == -1 && k == 0 && count == 2) {
            target.delayMs += (duration * _movieScale / movieScale).round();
          } else if (start >= 0 && k == count - 1) {
            target.delayMs -= (start * _movieScale / scale).round();
          } else {
            _fail('unsupported');
          }
        }
      }
      clocks[id] = _Clock(
        scale,
        trex.single.u32(12),
        trex.single.u32(16),
        trex.single.u32(20),
        target,
      );
    }
    if (video == null) _fail('tracks');
  }
  final RandomAccessFile out;
  final mux = _Mux();
  int? video;
  final clocks = <int, _Clock>{};

  void validate(_Atom moof, _Atom mdat) {
    final tracks = moof.children().where((a) => a.type == 'traf').toList();
    var referenced = 0;
    if (tracks.isEmpty) _fail('corrupt');
    for (final traf in tracks) {
      final header = traf.one('tfhd');
      final flags = header.flags;
      if (flags & 1 != 0 || tracks.length > 1 && flags & 0x20000 == 0) {
        _fail('unsupported');
      }
      final clock = clocks[header.u32(4)];
      if (clock == null) _fail('tracks');
      final time = traf.one('tfdt');
      final start = time.body[0] == 1 ? time.u64(4) : time.u32(4);
      if (start < 0 || clock.next != null && clock.next != start) {
        _fail('timeline');
      }
      var pos = 8;
      if (flags & 2 != 0) {
        if (header.u32(pos) != 1) _fail('codec');
        pos += 4;
      }
      var duration = clock.duration, size = clock.size;
      if (flags & 8 != 0) {
        duration = header.u32(pos);
        pos += 4;
      }
      if (flags & 16 != 0) {
        size = header.u32(pos);
        pos += 4;
      }
      final defaultFlags = flags & 32 != 0 ? header.u32(pos) : clock.flags;
      var ticks = 0;
      int? offset;
      for (final run in traf.children().where((a) => a.type == 'trun')) {
        final count = run.u32(4), f = run.flags;
        if (count == 0 || count > 100000) _fail('limit');
        var p = 8;
        if (f & 1 != 0) {
          offset = moof.start + run.u32(p) - mdat.start - 8;
          p += 4;
        }
        if (offset == null || offset < 0) _fail('corrupt');
        final firstFlags = f & 4 != 0 ? run.u32(p) : defaultFlags;
        if (f & 4 != 0) p += 4;
        for (var i = 0; i < count; i++) {
          if (f & 256 != 0) {
            duration = run.u32(p);
            p += 4;
          }
          if (f & 512 != 0) {
            size = run.u32(p);
            p += 4;
          }
          var sampleFlags = i == 0 ? firstFlags : defaultFlags;
          if (f & 1024 != 0) {
            sampleFlags = run.u32(p);
            p += 4;
          }
          var cts = 0;
          if (f & 2048 != 0) {
            cts = run.body[0] == 1
                ? ByteData.sublistView(run.body).getInt32(p)
                : run.u32(p);
            p += 4;
          }
          if (duration == 0 || size == 0) _fail('corrupt');
          final end = offset! + size;
          referenced += size;
          if (end > mdat.body.length || referenced > mdat.body.length) {
            _fail('corrupt');
          }
          final dts = start + ticks;
          mux.sample(
            clock.track,
            Uint8List.sublistView(mdat.body, offset, end),
            dts,
            dts + cts,
            sampleFlags & 0x10000 == 0,
          );
          clock.track.lastDuration = duration;
          ticks += duration;
          offset = end;
        }
        if (p != run.body.length) _fail('corrupt');
      }
      if (ticks == 0) _fail('corrupt');
      clock.elapsed += ticks;
      clock.next = start + ticks;
    }
  }

  @override
  Future<void> add(Uint8List data, double seconds) async {
    final clock = clocks[video]!;
    final previous = clock.elapsed;
    _Atom? pending;
    for (final box in _Atom('', 0, data).children()) {
      if (box.type == 'moof') {
        if (pending != null) _fail('corrupt');
        pending = box;
      } else if (box.type == 'mdat') {
        if (pending == null) _fail('corrupt');
        validate(pending, box);
        pending = null;
      } else if (!const [
        'styp',
        'sidx',
        'emsg',
        'prft',
        'free',
      ].contains(box.type)) {
        _fail('unsupported');
      }
    }
    if (pending != null || clock.elapsed == previous) _fail('corrupt');
    if (((clock.elapsed - previous) / clock.scale - seconds).abs() > .25) {
      _fail('timeline');
    }
    await mux.flush(out);
  }

  @override
  Future<void> finish(double seconds) async {
    for (final clock in clocks.values) {
      if (clock.elapsed <= 0 ||
          (clock.elapsed / clock.scale - seconds).abs() > .3) {
        _fail('timeline');
      }
    }
    await mux.finish(out, seconds);
  }
}
