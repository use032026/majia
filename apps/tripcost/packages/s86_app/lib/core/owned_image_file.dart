import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:share_plus/share_plus.dart';

import 'owned_image_file_stub.dart'
    if (dart.library.js_interop) 'owned_image_file_web.dart';

/// The caller must own the file from the picker or from XFile.fromData.
void releaseOwnedImageFile(XFile? file) {
  final path = file?.path;
  if (path != null && path.startsWith('blob:')) revokeImageObjectUrl(path);
}

Future<ShareResult> shareOwnedImage({
  required Uint8List bytes,
  required String mimeType,
  required String name,
  required Rect? sharePositionOrigin,
  required bool downloadFallbackEnabled,
}) async {
  final file = XFile.fromData(bytes, mimeType: mimeType);
  try {
    return await SharePlus.instance.share(
      ShareParams(
        files: [file],
        fileNameOverrides: [name],
        sharePositionOrigin: sharePositionOrigin,
        downloadFallbackEnabled: downloadFallbackEnabled,
      ),
    );
  } finally {
    releaseOwnedImageFile(file);
  }
}
