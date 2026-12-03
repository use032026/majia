import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:s86_market/s86_market.dart';

const _maxSourceBytes = 24 * 1024 * 1024;
const _maxUploadBytes = 8 * 1024 * 1024;
const _maxDimension = 1800;

Future<S86FundingImage?> pickPassportPhoto() async {
  // On supported iOS versions this uses PHPicker and reads only the selected
  // image. Resize after picking so Android creates only one temporary copy.
  final selected = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    requestFullMetadata: false,
  );
  if (selected == null) return null;

  Uint8List? input;
  try {
    final length = await selected.length();
    if (length < 1 || length > _maxSourceBytes) throw const FormatException();
    input = await selected.readAsBytes();
    return await passportImageForUpload(input);
  } finally {
    input?.fillRange(0, input.length, 0);
    await _discardPickerCopy(selected);
  }
}

// Re-encode the displayed pixels so a source file's EXIF and original filename
// are excluded from the upload.
Future<S86FundingImage> passportImageForUpload(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > _maxSourceBytes) {
    throw const FormatException();
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    codec = await descriptor.instantiateCodec(
      targetWidth: width >= height && width > _maxDimension
          ? _maxDimension
          : null,
      targetHeight: height > width && height > _maxDimension
          ? _maxDimension
          : null,
    );
    image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw const FormatException();
    final sanitized = png.buffer.asUint8List(
      png.offsetInBytes,
      png.lengthInBytes,
    );
    if (sanitized.length > _maxUploadBytes) {
      sanitized.fillRange(0, sanitized.length, 0);
      throw const FormatException();
    }
    return (bytes: sanitized, name: 'passport.png', mime: 'image/png');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

Future<void> _discardPickerCopy(XFile selected) async {
  try {
    final platform = defaultTargetPlatform;
    final cacheDirectory = platform == TargetPlatform.iOS
        ? Directory.systemTemp
        : await getTemporaryDirectory();
    final cache = await cacheDirectory.resolveSymbolicLinks();
    final file = File(await File(selected.path).resolveSymbolicLinks());
    if (platform == TargetPlatform.iOS &&
        file.parent.path == cache &&
        file.uri.pathSegments.last.startsWith('image_picker_')) {
      await file.delete();
    } else if (platform == TargetPlatform.android &&
        file.parent.parent.path == cache &&
        _pickerDirectory.hasMatch(
          file.parent.path.split(Platform.pathSeparator).last,
        )) {
      await file.delete();
      await file.parent.delete();
    }
  } on Exception {
    // A missing or unavailable cache file should not block the selected image.
  }
}

final _pickerDirectory = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
