import 'dart:math' as math;
import 'dart:ui';

/// Dimensions and movement in fractions of the crop frame, so the composition
/// stays the same when the preview changes size.
class PhotoCrop {
  PhotoCrop({
    required double sourceRatio,
    required double cropRatio,
    required this.zoom,
  }) : _width = math.max(1.0, sourceRatio / cropRatio) * zoom,
       _height = math.max(1.0, cropRatio / sourceRatio) * zoom;

  final double zoom;
  final double _width;
  final double _height;

  Offset clampOffset(Offset offset) {
    final dx = (_width - 1) / 2;
    final dy = (_height - 1) / 2;
    return Offset(offset.dx.clamp(-dx, dx), offset.dy.clamp(-dy, dy));
  }

  /// Keep the photo point under the fingers fixed as the pinch moves.
  /// Positions are in frame fractions relative to the center. The slider
  /// uses the center as its stationary focal point.
  Offset offsetAfterZoom(
    Offset offset, {
    required double previousZoom,
    Offset focalPoint = Offset.zero,
    Offset delta = Offset.zero,
  }) {
    final previousFocus = focalPoint - delta;
    final scaled = (offset - previousFocus) * (zoom / previousZoom);
    return clampOffset(focalPoint + scaled);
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
