import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'files.dart';
import 'markup.dart';
import 'slip.dart';

const _width = 560;
const _height = 792;
const _scale = 2;
const _margin = 34.0;
const _inside = _width - 2 * _margin;
const _bottom = _height - _margin;
const _blue = Color(0xff2356df);

class CancelledExport implements Exception {
  const CancelledExport();
}

/// Render with system glyphs, including CJK, emoji and user-entered text.
/// A page at a time keeps peak image size independent of the ticket length.
class SlipRenderer {
  SlipRenderer({
    required this.directory,
    required this.asPdf,
    required this.progress,
  });
  final Directory directory;
  final bool asPdf;
  final void Function(double value) progress;

  bool _cancelled = false;
  void cancel() => _cancelled = true;
  void _check() {
    if (_cancelled) throw const CancelledExport();
  }

  late Canvas _canvas;
  late ui.PictureRecorder _recorder;
  late double _y;
  final _document = pw.Document(deflate: zlib.encode);
  late final _image = _LongImage(_width * _scale);

  Future<Uint8List> render(List<SlipLine> lines) async {
    _start();
    try {
      for (var index = 0; index < lines.length; index++) {
        _check();
        final line = lines[index];
        if (line.kind == LineKind.photo) await _drawPhoto(line);
        await _drawText(line);
        if (index % 8 == 0 || line.kind == LineKind.photo) {
          progress(.95 * (index + 1) / lines.length);
          await Future<void>.delayed(Duration.zero);
        }
      }
      await _emit();
      _check();
      final bytes = asPdf ? await _document.save() : _image.finish();
      _check();
      progress(1);
      return bytes;
    } finally {
      if (_recorder.isRecording) _recorder.endRecording().dispose();
      if (!asPdf) _image.close();
    }
  }

  void _start() {
    _recorder = ui.PictureRecorder();
    _canvas = Canvas(_recorder);
    _canvas.scale(_scale.toDouble());
    _canvas.drawColor(Colors.white, BlendMode.src);
    _canvas.drawRect(
      const Rect.fromLTWH(_margin, 20, 44, 3),
      Paint()..color = _blue,
    );
    _y = _margin;
  }

  Future<void> _next() async {
    await _emit();
    _check();
    _start();
  }

  Future<void> _emit() async {
    final height = asPdf ? _height : (_y + _margin).ceil();
    final picture = _recorder.endRecording();
    try {
      final raster = await picture.toImage(_width * _scale, height * _scale);
      try {
        final data = await raster.toByteData();
        if (data == null) throw const FormatException('Empty page');
        _check();
        final pixels = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        if (asPdf) {
          final jpeg = await compute(_encodePage, pixels);
          _check();
          final image = pw.MemoryImage(jpeg);
          _document.addPage(
            pw.Page(
              pageFormat: PdfPageFormat.a4,
              margin: pw.EdgeInsets.zero,
              build: (_) => pw.Image(image, fit: pw.BoxFit.contain),
            ),
          );
        } else {
          _image.append(pixels, height * _scale);
        }
      } finally {
        raster.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  Future<void> _drawPhoto(SlipLine line) async {
    final image = await readPhoto(
      mediaFile(directory, line.photo),
      _scale * _width,
    );
    try {
      final scale = math.min(_inside / image.width, 345 / image.height);
      final w = image.width * scale;
      final h = image.height * scale;
      if (_y + h + 45 > _bottom) await _next();
      _canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Rect.fromLTWH((_width - w) / 2, _y + 5, w, h),
        Paint()..filterQuality = FilterQuality.medium,
      );
      _y += h + 10;
    } finally {
      image.dispose();
    }
  }

  Future<void> _drawText(SlipLine line) async {
    final painter = TextPainter(
      text: line.span(),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: _inside);
    try {
      final section = line.kind == LineKind.section;
      final keepWithNext = section
          ? 65.0
          : line.kind == LineKind.item
          ? 26.0
          : 0.0;
      if (_y > _margin &&
          _y +
                  (painter.height > _bottom - _margin ? 42 : painter.height) +
                  keepWithNext >
              _bottom)
        await _next();
      if (section) {
        _y += 7;
        _canvas.drawLine(
          Offset(_margin, _y),
          Offset(_width - _margin, _y),
          Paint()
            ..color = const Color(0xffcfd8e7)
            ..strokeWidth = 1,
        );
        _y += 11;
      }
      // Split long freeform notes at line boundaries without truncation.
      var top = 0.0;
      if (painter.height > _bottom - _y) {
        var cut = 0.0;
        for (final metric in painter.computeLineMetrics()) {
          final end = metric.baseline + metric.descent;
          if (_y + (end - top) > _bottom && cut > top) {
            _canvas.save();
            _canvas.clipRect(Rect.fromLTWH(_margin, _y, _inside, cut - top));
            painter.paint(_canvas, Offset(_margin, _y - top));
            _canvas.restore();
            // PNG output crops each sheet to its consumed height. Include
            // the partial paragraph in that height before emitting it.
            _y += cut - top;
            await _next();
            top = cut;
          }
          cut = end;
        }
      }
      _canvas.save();
      _canvas.clipRect(
        Rect.fromLTWH(_margin, _y, _inside, painter.height - top),
      );
      painter.paint(_canvas, Offset(_margin, _y - top));
      _canvas.restore();
      _y += painter.height - top + (line.kind == LineKind.item ? 2 : 6);
    } finally {
      painter.dispose();
    }
  }
}

Uint8List _encodePage(Uint8List pixels) {
  final page = img.Image.fromBytes(
    width: _width * _scale,
    height: _height * _scale,
    bytes: pixels.buffer,
    bytesOffset: pixels.offsetInBytes,
    numChannels: 4,
  );
  return img.encodeJpg(page, quality: 94);
}

/// PNG scanlines are streamed into one deflate stream. This avoids both
/// allocating a canvas as tall as all photos and the GPU texture limit.
class _LongImage implements Sink<List<int>> {
  _LongImage(this.width);
  final int width;
  int _height = 0;
  final _chunks = BytesBuilder(copy: false);
  late final _deflater = ZLibEncoder(level: 5).startChunkedConversion(this);
  bool _finished = false;

  void append(Uint8List rgba, int height) {
    final stride = width * 4;
    final scanlines = Uint8List((stride + 1) * height);
    for (var y = 0; y < height; y++) {
      // Filter 0 (None) precedes every row of RGBA pixels.
      final start = y * (stride + 1) + 1;
      scanlines.setRange(start, start + stride, rgba, y * stride);
    }
    _height += height;
    _deflater.add(scanlines);
  }

  @override
  void add(List<int> data) => _chunks.add(data);

  @override
  void close() {
    if (!_finished) {
      _finished = true;
      _deflater.close();
    }
  }

  Uint8List finish() {
    close();
    final header = ByteData(13)
      ..setUint32(0, width)
      ..setUint32(4, _height)
      ..setUint8(8, 8)
      ..setUint8(9, 6);
    final output = BytesBuilder(copy: false)
      ..add([137, 80, 78, 71, 13, 10, 26, 10]);
    void chunk(String tag, Uint8List bytes) {
      final crc = getCrc32(bytes, getCrc32(tag.codeUnits));
      output
        ..add((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List())
        ..add(tag.codeUnits)
        ..add(bytes)
        ..add((ByteData(4)..setUint32(0, crc)).buffer.asUint8List());
    }

    chunk('IHDR', header.buffer.asUint8List());
    chunk('IDAT', _chunks.takeBytes());
    chunk('IEND', Uint8List(0));
    return output.takeBytes();
  }
}
