part of 'hls.dart';

/// RFC 8216 §3.2. A single MPEG program with AVC access units and optional
/// ADTS AAC-LC. Do not join arbitrary TS bytes or guess missing timestamps.
class _Transport implements _Assembler {
  _Transport(this.out, this.check);
  final void Function() check;
  final RandomAccessFile out;
  final _Mux mux = _Mux();
  Uint8List? sps, pps;
  int? channels;
  bool? hasAudio;

  @override
  Future<void> add(Uint8List data, double seconds) async {
    if (data.length % 188 != 0 || data[0] != 0x47) _fail('corrupt');
    final before = mux.video.samples.length;
    int? pmt, video, audio;
    final buffers = <int, BytesBuilder>{};
    final counters = <int, int>{};

    void complete(int pid) {
      final buffer = buffers.remove(pid);
      if (buffer == null) return;
      final pes = buffer.takeBytes();
      if (pes.length < 14 ||
          pes[0] != 0 ||
          pes[1] != 0 ||
          pes[2] != 1 ||
          (pes[7] & 128) == 0) {
        _fail('corrupt');
      }
      final length = (pes[4] << 8) + pes[5];
      if (length != 0 && length + 6 != pes.length) _fail('corrupt');
      int time(int p) {
        if ((pes[p] & pes[p + 2] & pes[p + 4] & 1) != 1) _fail('corrupt');
        return ((pes[p] & 14) << 29) +
            (pes[p + 1] << 22) +
            ((pes[p + 2] & 254) << 14) +
            (pes[p + 3] << 7) +
            (pes[p + 4] >> 1);
      }

      final pts = time(9);
      final dts = (pes[7] & 64) != 0 ? time(14) : pts;
      final payload = Uint8List.sublistView(pes, 9 + pes[8]);
      if (pid == video) {
        avc(payload, dts, pts);
      } else {
        aac(payload, pts);
      }
    }

    for (var i = 0; i < data.length; i += 188) {
      // Keep the UI responsive and release assembled samples throughout large segments.
      if (i > 0 && i % (188 * 1024) == 0) {
        if (mux.data.length >= 4 << 20) await mux.flush(out);
        await Future<void>.delayed(Duration.zero);
        check();
      }
      final end = i + 188;
      if (data[i] != 0x47 || data[i + 1] & 128 != 0) _fail('corrupt');
      final pid = ((data[i + 1] & 31) << 8) + data[i + 2];
      final start = (data[i + 1] & 64) != 0;
      final flags = data[i + 3];
      if (flags & 192 != 0) _fail('encrypted');
      if (flags & 16 == 0) continue;
      var p = i + 4;
      if (flags & 32 != 0) p += data[p] + 1;
      if (p >= end) _fail('corrupt');
      if (pid == 0 || pid == pmt) {
        if (!start) _fail('unsupported');
        p += 1 + data[p];
        if (p + 8 > end || data[p] != (pid == 0 ? 0 : 2)) _fail('corrupt');
        final stop = p + 3 + ((data[p + 1] & 15) << 8) + data[p + 2] - 4;
        if (stop + 4 > end || stop < p + 8) _fail('unsupported');
        if (pid == 0) {
          int? program;
          for (var j = p + 8; j + 4 <= stop; j += 4) {
            if (data[j] == 0 && data[j + 1] == 0) continue;
            if (program != null) _fail('tracks');
            program = ((data[j + 2] & 31) << 8) + data[j + 3];
          }
          if (program == null || pmt != null && program != pmt) _fail('tracks');
          pmt = program;
        } else {
          int? v, a;
          var j = p + 12 + ((data[p + 10] & 15) << 8) + data[p + 11];
          while (j + 5 <= stop) {
            final stream = ((data[j + 1] & 31) << 8) + data[j + 2];
            switch (data[j]) {
              case 0x1b:
                if (v != null) _fail('tracks');
                v = stream;
              case 0x0f:
                if (a != null) _fail('tracks');
                a = stream;
              case 0x15:
                break; // timed ID3 metadata
              default:
                _fail('codec');
            }
            j += 5 + ((data[j + 3] & 15) << 8) + data[j + 4];
          }
          if (j != stop ||
              v == null ||
              video != null && (v != video || a != audio)) {
            _fail('tracks');
          }
          video = v;
          audio = a;
        }
      } else if (pid == video || pid == audio) {
        final last = counters[pid];
        if (last != null && ((last + 1) & 15) != (flags & 15)) _fail('corrupt');
        counters[pid] = flags & 15;
        if (start) {
          complete(pid);
          buffers[pid] = BytesBuilder();
        }
        if (!buffers.containsKey(pid)) _fail('corrupt');
        buffers[pid]!.add(Uint8List.sublistView(data, p, end));
      }
    }
    if (video == null) _fail('tracks');
    complete(video);
    if (audio != null) complete(audio);
    if (hasAudio != null && hasAudio != (audio != null)) _fail('tracks');
    hasAudio = audio != null;
    final samples = mux.video.samples;
    if (samples.length <= before) _fail('corrupt');
    if (samples.length - before >= 2) {
      final span =
          (samples.last.dts -
              samples[before].dts +
              mux.video.durationAt(samples.length - 1)) /
          _clock;
      if ((span - seconds).abs() > .25) _fail('timeline');
    }
    await mux.flush(out);
  }

  void avc(Uint8List bytes, int dts, int pts) {
    final payload = BytesBuilder();
    var key = false, frame = false;
    void nal(int start, int end) {
      if (end <= start) return;
      final unit = Uint8List.sublistView(bytes, start, end);
      final kind = unit[0] & 31;
      if (kind == 7 || kind == 8) {
        final old = kind == 7 ? sps : pps;
        if (old != null &&
            (old.length != unit.length ||
                !old.asMap().entries.every((e) => e.value == unit[e.key]))) {
          _fail('codec');
        }
        if (kind == 7) {
          sps ??= Uint8List.fromList(unit);
        } else {
          pps ??= Uint8List.fromList(unit);
        }
      } else if (kind == 1 || kind == 5 || kind == 6) {
        if (kind != 6) {
          if (frame && unit[1] & 0x80 != 0) {
            _fail('unsupported'); // second picture in the same PES
          }
          frame = true;
          key = key || kind == 5;
        }
        payload.add(_u32(unit.length));
        payload.add(unit);
      } else if (kind != 9 && kind != 12) {
        _fail('codec');
      }
    }

    int? begin;
    var zeros = 0;
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] == 0) {
        zeros++;
        continue;
      }
      if (bytes[i] == 1 && zeros >= 2) {
        if (begin != null) nal(begin, i - zeros);
        begin = i + 1;
      }
      zeros = 0;
    }
    if (begin == null) _fail('corrupt');
    nal(begin, bytes.length - zeros);
    if (!frame || sps == null || pps == null) _fail('codec');
    final track = mux.video;
    if (track.description == null) {
      final seq = sps!, pic = pps!;
      if (seq.length > 65535 || pic.length > 65535) _fail('codec');
      final (w, h) = _dimensions(seq);
      track.width = w;
      track.height = h;
      final config = _box('avcC', [
        1,
        seq[1],
        seq[2],
        seq[3],
        255,
        225,
        ..._u16(seq.length),
        ...seq,
        1,
        ..._u16(pic.length),
        ...pic,
      ]);
      track.description = _box('avc1', [
        ...Uint8List(6),
        ..._u16(1),
        ...Uint8List(16),
        ..._u16(w),
        ..._u16(h),
        ..._u32(72 << 16),
        ..._u32(72 << 16),
        ..._u32(0),
        ..._u16(1),
        ...Uint8List(32),
        ..._u16(24),
        255,
        255,
        ...config,
      ]);
    }
    mux.sample(track, payload.takeBytes(), dts, pts, key);
  }

  void aac(Uint8List data, int pts) {
    const rates = [
      96000,
      88200,
      64000,
      48000,
      44100,
      32000,
      24000,
      22050,
      16000,
      12000,
      11025,
      8000,
      7350,
    ];
    final track = mux.audio;
    for (var i = 0, frame = 0; i < data.length; frame++) {
      if (i + 7 > data.length ||
          data[i] != 255 ||
          data[i + 1] & 246 != 240 ||
          data[i + 6] & 3 != 0) {
        _fail('corrupt');
      }
      final profile = 1 + (data[i + 2] >> 6), freq = (data[i + 2] >> 2) & 15;
      final count = ((data[i + 2] & 1) << 2) + (data[i + 3] >> 6);
      if (profile != 2 ||
          freq < 3 ||
          freq >= rates.length ||
          count < 1 ||
          count > 2) {
        _fail('codec');
      }
      final rate = rates[freq];
      if (track.description == null) {
        track.rate = rate;
        channels = count;
        final asc = _u16((profile << 11) + (freq << 7) + (count << 3));
        final esds = _full('esds', [
          3,
          25,
          0,
          2,
          0,
          4,
          17,
          64,
          21,
          0,
          0,
          0,
          ..._u32(0),
          ..._u32(0),
          5,
          2,
          ...asc,
          6,
          1,
          2,
        ]);
        track.description = _box('mp4a', [
          ...Uint8List(6),
          ..._u16(1),
          ...Uint8List(8),
          ..._u16(count),
          ..._u16(16),
          ..._u32(0),
          ..._u32(rate << 16),
          ...esds,
        ]);
      } else if (track.rate != rate || channels != count) {
        _fail('codec');
      }
      final size =
          ((data[i + 3] & 3) << 11) + (data[i + 4] << 3) + (data[i + 5] >> 5);
      final header = data[i + 1] & 1 != 0 ? 7 : 9;
      if (size <= header || i + size > data.length) _fail('corrupt');
      final expected = (pts * rate / _clock).round() + frame * 1024;
      final time = track.samples.isEmpty
          ? expected
          : track.samples.last.dts + 1024;
      if ((expected - time).abs() > rate * .01) _fail('timeline');
      mux.sample(
        track,
        Uint8List.sublistView(data, i + header, i + size),
        time,
        time,
        true,
      );
      i += size;
    }
  }

  @override
  Future<void> finish(double seconds) async {
    if (hasAudio == true && mux.audio.samples.isEmpty) _fail('tracks');
    await mux.finish(out, seconds);
  }
}

// H.264 sequence parameter set. Remove emulation-prevention bytes before
// parsing Exp-Golomb values. Accept progressive or interlaced 8-bit 4:2:0.
(int, int) _dimensions(Uint8List sps) {
  final rbsp = <int>[];
  for (var i = 4; i < sps.length; i++) {
    if (i >= 6 && sps[i] == 3 && sps[i - 1] == 0 && sps[i - 2] == 0) continue;
    rbsp.add(sps[i]);
  }
  var bit = 0;
  int read(int n) {
    var value = 0;
    for (var j = 0; j < n; j++) {
      value = (value << 1) + ((rbsp[bit >> 3] >> (7 - (bit & 7))) & 1);
      bit++;
    }
    return value;
  }

  int ue() {
    var n = 0;
    while (read(1) == 0) {
      if (++n > 24) _fail('codec');
    }
    return (1 << n) - 1 + read(n);
  }

  ue();
  if (![66, 77, 88].contains(sps[1])) {
    if (ue() != 1 || ue() != 0 || ue() != 0) _fail('codec');
    read(1);
    if (read(1) != 0) {
      for (var i = 0; i < 8; i++) {
        if (read(1) == 0) continue;
        var next = 8;
        for (var j = 0; j < (i < 6 ? 16 : 64) && next != 0; j++) {
          final delta = ue();
          next =
              (next + (delta.isOdd ? (delta + 1) ~/ 2 : -(delta ~/ 2))) & 255;
        }
      }
    }
  }
  ue();
  final poc = ue();
  if (poc == 0) {
    ue();
  } else if (poc == 1) {
    read(1);
    ue();
    ue();
    final cycle = ue();
    if (cycle > 255) _fail('codec');
    for (var i = 0; i < cycle; i++) {
      ue();
    }
  } else if (poc != 2) {
    _fail('codec');
  }
  ue();
  read(1);
  var width = (ue() + 1) * 16, height = (ue() + 1) * 16;
  final factor = 2 - read(1);
  if (factor == 2) read(1);
  height *= factor;
  read(1);
  if (read(1) != 0) {
    width -= 2 * (ue() + ue());
    height -= 2 * factor * (ue() + ue());
  }
  if (width <= 0 || height <= 0 || width > 16384 || height > 16384) {
    _fail('codec');
  }
  return (width, height);
}
