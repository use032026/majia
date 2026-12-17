import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../ui.dart';
import 'files.dart';

/// Android consumes the result once. Retain only its cache path while the
/// user switches to the right ticket or stage, never a ticket association.
class RecoveredPhoto {
  XFile? _pending;

  Future<XFile?> check(ImagePicker picker) async {
    if (_pending == null) {
      final lost = await picker.retrieveLostData();
      if (lost.exception case final error?) throw error;
      _pending = lost.file ?? lost.files?.singleOrNull;
    }
    final photo = _pending;
    if (photo != null && !await File(photo.path).exists()) {
      _pending = null;
    }
    return _pending;
  }

  bool take(XFile photo) {
    if (!identical(_pending, photo)) return false;
    _pending = null;
    return true;
  }
}

final recoveredPhoto = RecoveredPhoto();

/// Also consume any result that hasn't yet been requested from Android.
Future<void> discardRecoveredPhoto() async {
  if (!Platform.isAndroid) return;
  try {
    final photo = await recoveredPhoto.check(ImagePicker());
    if (photo != null && recoveredPhoto.take(photo)) {
      await releasePickedFile(photo.path);
    }
  } catch (_) {
    // A stale Android result must not block erasure of local data or caches.
  }
}

enum RecoveryChoice { discard, add }

Future<RecoveryChoice?> reviewRecoveredPhoto(
  BuildContext context,
  XFile photo,
  String destination,
) => showDialog<RecoveryChoice>(
  context: context,
  builder: (c) {
    if (AppPrivacy.lockedOf(c)) return const SizedBox.shrink();
    String l(String zh, String en) => tr(c, zh, en);
    Widget dialog(Widget preview, {bool ready = false}) => AlertDialog(
      scrollable: true,
      title: Text(l('上次未添加的照片', 'Unfinished photo import')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 170, child: preview),
          const SizedBox(height: 12),
          Text(l('添加到 $destination？', 'Add to $destination?')),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, RecoveryChoice.discard),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(c).colorScheme.error,
          ),
          child: Text(l('放弃照片', 'Discard')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(l('稍后', 'Later')),
        ),
        FilledButton(
          onPressed: ready ? () => Navigator.pop(c, RecoveryChoice.add) : null,
          child: Text(l('添加照片', 'Add photo')),
        ),
      ],
    );
    return Image.file(
      File(photo.path),
      cacheWidth: 640,
      fit: BoxFit.contain,
      frameBuilder: (_, image, frame, _) => dialog(image, ready: frame != null),
      errorBuilder: (_, _, _) =>
          dialog(Center(child: Text(l('照片无法读取', 'Photo unavailable')))),
    );
  },
);
