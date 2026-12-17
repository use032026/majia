import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../model.dart';
import '../ui.dart';
import 'files.dart';

/// Decode at the requested display size, retaining the source file untouched.
Future<ui.Image> readPhoto(File file, int maxSide) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final scale = math.min(
        1.0,
        maxSide / math.max(descriptor.width, descriptor.height),
      );
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<void> _writePng(ui.Image image, File destination) async {
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw const FormatException('Invalid photo');
    await destination.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
  } finally {
    image.dispose();
  }
}

Future<void> writeThumbnail(File source, File destination) async {
  await _writePng(await readPhoto(source, 400), destination);
}

Future<void> renderMarkup(
  ui.Image image,
  ui.Image mosaic,
  List<RowData> marks,
  File editedFile,
) async {
  final recorder = ui.PictureRecorder();
  _AnnotationPainter(image, mosaic, marks).paint(
    Canvas(recorder),
    Size(image.width.toDouble(), image.height.toDouble()),
  );
  final picture = recorder.endRecording();
  try {
    await _writePng(
      await picture.toImage(image.width, image.height),
      editedFile,
    );
  } finally {
    picture.dispose();
  }
}

class PhotoEditor extends StatefulWidget {
  const PhotoEditor({super.key, required this.directory, required this.photo});
  final Directory directory;
  final RowData photo;

  @override
  State<PhotoEditor> createState() => _PhotoEditorState();
}

class _PhotoEditorState extends State<PhotoEditor> {
  ui.Image? _image;
  ui.Image? _mosaic;
  late final _marks = widget.photo.copy().rows('marks').toList();
  final _redo = <RowData>[];
  String _tool = 'circle';
  RowData? _drag;
  bool _failed = false;
  bool _saving = false;
  bool _original = false;
  int? _pointer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final file = mediaFile(widget.directory, widget.photo.s('original'));
    ui.Image? image;
    try {
      image = await readPhoto(file, 2400);
      final mosaic = await readPhoto(file, 26);
      if (!mounted) {
        image.dispose();
        mosaic.dispose();
        return;
      }
      setState(() {
        _image = image;
        _mosaic = mosaic;
      });
    } catch (_) {
      image?.dispose();
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    _mosaic?.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final image = _image!;
    final edited = '${uid()}.png';
    final thumb = '${uid()}.png';
    final editedFile = mediaFile(widget.directory, edited);
    final thumbFile = mediaFile(widget.directory, thumb);
    setState(() => _saving = true);
    try {
      await renderMarkup(image, _mosaic!, _marks, editedFile);
      await writeThumbnail(editedFile, thumbFile);
      if (!mounted) return;
      Navigator.pop<RowData>(context, {
        ...widget.photo,
        'marks': _marks,
        'edited': edited,
        'thumb': thumb,
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      toast(
        context,
        tr(
          context,
          '未能保存标记，请检查可用空间。',
          'Could not save. Check available storage.',
        ),
      );
    }
  }

  List<double> _position(Offset point, Size size) => [
    (point.dx / size.width).clamp(0.0, 1.0),
    (point.dy / size.height).clamp(0.0, 1.0),
  ];

  Future<void> _begin(PointerDownEvent event, Size size) async {
    if (_pointer != null || _saving || _original) return;
    final position = _position(event.localPosition, size);
    if (_tool == 'text') {
      final text = await prompt(context, tr(context, '标记文字', 'Text label'));
      if (!mounted || text == null || text.trim().isEmpty) return;
      setState(() {
        _marks.add({'tool': 'text', 'points': position, 'text': text.trim()});
        _redo.clear();
      });
    } else {
      _pointer = event.pointer;
      setState(
        () => _drag = {
          'tool': _tool,
          'points': [...position, ...position],
        },
      );
    }
  }

  void _move(PointerMoveEvent event, Size size) {
    if (event.pointer != _pointer) return;
    final points = _drag!['points'] as List<double>;
    final p = _position(event.localPosition, size);
    setState(() {
      if (_drag!['tool'] == 'ink') {
        points.addAll(p);
      } else {
        points.setRange(2, 4, p);
      }
    });
  }

  void _finish(PointerEvent e) {
    if (e.pointer != _pointer) return;
    setState(() {
      if (e is PointerUpEvent) {
        _marks.add(_drag!);
        _redo.clear();
      }
      _drag = null;
      _pointer = null;
    });
  }

  Widget _canvas(ui.Image image) {
    return Center(
      child: AspectRatio(
        aspectRatio: image.width / image.height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            return Listener(
              onPointerDown: (e) => _begin(e, size),
              onPointerMove: (e) => _move(e, size),
              onPointerUp: _finish,
              onPointerCancel: _finish,
              child: CustomPaint(
                painter: _AnnotationPainter(image, _mosaic!, [
                  if (!_original) ..._marks,
                  ?_drag,
                ]),
                size: size,
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tools = <String, (IconData, String)>{
      'circle': (Icons.circle_outlined, tr(context, '圆圈', 'Circle')),
      'arrow': (Icons.north_east_rounded, tr(context, '箭头', 'Arrow')),
      'ink': (Icons.gesture_rounded, tr(context, '画笔', 'Pen')),
      'text': (Icons.text_fields_rounded, tr(context, '文字', 'Text')),
      'mosaic': (Icons.grid_on_rounded, tr(context, '马赛克', 'Mosaic')),
    };
    final image = _image;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr(context, '照片标记', 'Annotate')),
          actions: [
            TextButton(
              onPressed: image == null || _saving || _original || _drag != null
                  ? null
                  : _save,
              child: Text(tr(context, '保存', 'Save')),
            ),
          ],
        ),
        body: image == null
            ? Center(
                child: _failed
                    ? Text(tr(context, '原图无法读取', 'Original photo unavailable'))
                    : const CircularProgressIndicator(),
              )
            : SafeArea(
                child: Column(
                  children: [
                    Expanded(
                      child: ColoredBox(
                        color: Colors.black,
                        child: _canvas(image),
                      ),
                    ),
                    if (_saving) const LinearProgressIndicator(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton(
                          tooltip: tr(context, '撤销', 'Undo'),
                          onPressed: _marks.isEmpty || _saving || _original
                              ? null
                              : () => setState(
                                  () => _redo.add(_marks.removeLast()),
                                ),
                          icon: const Icon(Icons.undo_rounded),
                        ),
                        Flexible(
                          child: TextButton(
                            onPressed: _saving
                                ? null
                                : () => setState(() => _original = !_original),
                            child: Text(
                              _original
                                  ? tr(context, '返回标记', 'Show edits')
                                  : tr(context, '对比原图', 'Original'),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: tr(context, '重做', 'Redo'),
                          onPressed: _redo.isEmpty || _saving || _original
                              ? null
                              : () => setState(
                                  () => _marks.add(_redo.removeLast()),
                                ),
                          icon: const Icon(Icons.redo_rounded),
                        ),
                      ],
                    ),
                    if (!_original)
                      SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final entry in tools.entries)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                child: ChoiceChip(
                                  showCheckmark: false,
                                  selected: entry.key == _tool,
                                  onSelected: _saving
                                      ? null
                                      : (_) =>
                                            setState(() => _tool = entry.key),
                                  avatar: Icon(entry.value.$1, size: 18),
                                  label: Text(entry.value.$2),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(
                        top: 6,
                        bottom: 12,
                        left: 12,
                        right: 12,
                      ),
                      child: Text(
                        _original
                            ? tr(
                                context,
                                '正在查看未标记的原图',
                                'Showing the unedited original',
                              )
                            : _tool == 'text'
                            ? tr(
                                context,
                                '轻点照片添加文字',
                                'Tap the photo to add text',
                              )
                            : _tool == 'mosaic'
                            ? tr(
                                context,
                                '拖出矩形遮盖区域，原图仍保留在本机。',
                                'Drag across the area. The original stays on this device.',
                              )
                            : tr(
                                context,
                                '在照片上拖动即可标记',
                                'Drag on the photo to mark it',
                              ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// A single renderer for live edits and saved output. Normalized coordinates
/// keep the same annotations editable on any screen width.
class _AnnotationPainter extends CustomPainter {
  const _AnnotationPainter(this.image, this.mosaic, this.marks);
  final ui.Image image;
  final ui.Image mosaic;
  final List<RowData> marks;

  @override
  bool shouldRepaint(_AnnotationPainter oldDelegate) => true;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      bounds,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final width = size.shortestSide * .011;
    final stroke = Paint()
      ..color = const Color(0xFFFF4925)
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final mark in marks) {
      final coords = (mark['points'] as List).cast<num>();
      Offset at(int i) =>
          Offset(coords[i] * size.width, coords[i + 1] * size.height);
      final a = at(0);
      final b = at(coords.length - 2);
      switch (mark.s('tool')) {
        case 'circle':
          canvas.drawOval(Rect.fromPoints(a, b), stroke);
        case 'arrow':
          final angle = (a - b).direction;
          final length = math.min(width * 5, (a - b).distance * .48);
          canvas.drawLine(a, b, stroke);
          for (final side in [-.55, .55]) {
            canvas.drawLine(
              b,
              b + Offset.fromDirection(angle + side, length),
              stroke,
            );
          }
        case 'ink':
          final path = Path()..moveTo(a.dx, a.dy);
          for (var i = 2; i < coords.length; i += 2) {
            final point = at(i);
            path.lineTo(point.dx, point.dy);
          }
          canvas.drawPath(path, stroke);
        case 'mosaic':
          canvas.save();
          canvas.clipRect(Rect.fromPoints(a, b), doAntiAlias: false);
          canvas.drawColor(Colors.black, BlendMode.srcOver);
          canvas.drawImageRect(
            mosaic,
            Rect.fromLTWH(
              0,
              0,
              mosaic.width.toDouble(),
              mosaic.height.toDouble(),
            ),
            bounds,
            Paint()..filterQuality = FilterQuality.none,
          );
          canvas.restore();
        case 'text':
          final label = TextPainter(
            text: TextSpan(
              text: mark.s('text'),
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: size.shortestSide * .055,
                height: 1.2,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: size.width - width * 4);
          final offset = Offset(
            math.max(width, math.min(size.width - label.width - width, a.dx)),
            math.max(width, math.min(size.height - label.height - width, a.dy)),
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              (offset & label.size).inflate(width),
              Radius.circular(width),
            ),
            Paint()..color = const Color(0xE61B304A),
          );
          label.paint(canvas, offset);
          label.dispose();
      }
    }
    canvas.restore();
  }
}
