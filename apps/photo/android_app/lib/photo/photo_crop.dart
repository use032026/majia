import 'dart:math' as math;
import 'dart:ui';

/// Dimensions and movement in fractions of the crop frame, so the composition
/// stays the same when the preview changes size.
class PhotoCrop {
  PhotoCrop({
    required double sourceRatio,
    required double cropRatio,
    required double zoom,
  }) : _width = math.max(1.0, sourceRatio / cropRatio) * zoom,
       _height = math.max(1.0, cropRatio / sourceRatio) * zoom;

  final double _width;
  final double _height;

  Offset clampOffset(Offset offset) {
    final dx = (_width - 1) / 2;
    final dy = (_height - 1) / 2;
    return Offset(offset.dx.clamp(-dx, dx), offset.dy.clamp(-dy, dy));
  }

  Rect imageRect(Size frame, Offset offset) {
    final bounded = clampOffset(offset);
    return Rect.fromLTWH(
      (bounded.dx - (_width - 1) / 2) * frame.width,
      (bounded.dy - (_height - 1) / 2) * frame.height,
      _width * frame.width,
      _height * frame.height,
    );
  }
}
