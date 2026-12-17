import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../model.dart';

/// Only controlled basenames can resolve to a file in the media directory.
/// Never accept absolute or nested paths from a restored file.
File mediaFile(Directory directory, String name) {
  if (!RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,199}$').hasMatch(name)) {
    throw const FormatException('Invalid media filename');
  }
  return File('${directory.path}/$name');
}

String safeExtension(String name) =>
    RegExp(r'\.([a-zA-Z0-9]{1,12})$')
        .firstMatch(name)
        ?.group(1)
        ?.toLowerCase() ??
    'bin';

String _safeName(String name) {
  final base = name.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
  return base.length > 90
      ? '${base.substring(0, 72)}.${safeExtension(base)}'
      : base;
}

const _prefix = 'XJDFX-out-';

Future<void> _discard(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Restart cleanup handles abandoned exports.
  }
}

/// The iOS plugin stages exports in Documents even when the user cancels.
/// Never remove the destination returned by the system picker.
Future<bool> saveLocalFile(String name, Uint8List bytes) async {
  final stagedName = '$_prefix${uid().substring(0, 8)}-${_safeName(name)}';
  if (Platform.isAndroid) {
    // Send metadata only. The Android document provider streams from cache.
    final temp = await getTemporaryDirectory();
    final source = '${_prefix}save-${uid()}';
    final staged = File('${temp.path}/$source');
    await staged.create(exclusive: true);
    try {
      await staged.writeAsBytes(bytes, flush: true);
      return await const MethodChannel('xjdfx/device').invokeMethod<bool>(
            'exportDocument',
            {'source': source, 'name': stagedName, 'length': bytes.length},
          ) ==
          true;
    } finally {
      await _discard(staged);
    }
  }
  final staged = Platform.isIOS
      ? File('${(await getApplicationDocumentsDirectory()).path}/$stagedName')
      : null;
  try {
    final destination = await FilePicker.saveFile(
      fileName: stagedName,
      bytes: bytes,
    );
    return destination != null && (Platform.isIOS || destination.isNotEmpty);
  } finally {
    if (staged != null) await _discard(staged);
  }
}

Future<void> purgeExports({bool wipe = false}) async {
  if (Platform.isAndroid) {
    final temp = await getTemporaryDirectory();
    await AndroidPickerCache(temp).purge(wipe: wipe);
    return;
  }
  for (final dir in [
    if (Platform.isIOS) await getApplicationDocumentsDirectory(),
    await getTemporaryDirectory(),
  ]) {
    if (!await dir.exists()) continue;
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is File && entry.path.startsWith('${dir.path}/$_prefix')) {
        await _discard(entry);
      }
    }
  }
}

/// Only remove proven temporary copies, never a document provider's original.
Future<void> releasePickedFile(String path) async {
  if (Platform.isAndroid) {
    try {
      await AndroidPickerCache(await getTemporaryDirectory()).release(path);
    } catch (_) {
      // Cache lookup can fail during teardown. Retry at the next launch.
    }
    return;
  }
  if (!Platform.isIOS) return;
  final file = File(path);
  try {
    if (await FileSystemEntity.identical(
      file.parent.path,
      Directory.systemTemp.path,
    )) {
      await _discard(file);
    }
  } on FileSystemException {
    // No safe proof of ownership.
  }
}

/// Android's file_picker and image_picker store copies under Context.cacheDir.
/// Directory.systemTemp may instead point at the separate code cache.
class AndroidPickerCache {
  AndroidPickerCache(this.root);

  final Directory root;
  static const _uuid = r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}';
  static final _pickerDir = RegExp('^(?:file_picker/[0-9]{13}|$_uuid)\$');
  static final _camera = RegExp(
    '^$_uuid'
    r'[0-9]+\.jpg$',
  );

  Future<void> release(String path) => _remove(File(path));

  Future<void> _remove(
    File file, {
    bool exports = false,
    DateTime? before,
  }) async {
    final prefix = '${root.path}/';
    if (!file.path.startsWith(prefix)) return;
    final relative = file.path.substring(prefix.length);
    final slash = relative.lastIndexOf('/');
    final dir = slash < 0 ? '' : relative.substring(0, slash);
    final name = relative.substring(slash + 1);
    final picked = _pickerDir.hasMatch(dir);
    final camera = slash < 0 && _camera.hasMatch(name);
    final exported =
        exports &&
        (slash < 0 || dir == 'share_plus') &&
        name.startsWith(_prefix);
    if (!picked && !camera && !exported) return;
    try {
      // Reject symlinks (including parent links) and path traversal.
      final expected = '${await root.resolveSymbolicLinks()}/$relative';
      if (await file.resolveSymbolicLinks() != expected ||
          !await file.exists()) {
        return;
      }
      if (before != null && !(await file.lastModified()).isBefore(before))
        return;
      await file.delete();
      if (picked) await file.parent.delete(); // Only if already empty.
    } on FileSystemException {
      // Another file may share the directory or Android may have evicted it.
    }
  }

  Future<void> purge({bool wipe = false}) async {
    // A recipient can open share_plus's provider URI after the chooser closes.
    // Leave recent copies available unless the user explicitly wipes data.
    final before = wipe
        ? null
        : DateTime.now().subtract(const Duration(days: 1));
    Future<void> scan(Directory directory) async {
      try {
        await for (final entry in directory.list(followLinks: false)) {
          if (entry is File) {
            await _remove(entry, exports: true, before: before);
          } else if (entry is Directory) {
            final dir = entry.path.substring(root.path.length + 1);
            if (dir == 'file_picker' ||
                dir == 'share_plus' ||
                _pickerDir.hasMatch(dir)) {
              await scan(entry);
            }
          }
        }
      } on FileSystemException {
        // Android can remove cache directories at any time.
      }
    }

    await scan(root);
  }
}

Future<bool> shareLocalFile(
  BuildContext context,
  String name,
  Uint8List bytes,
) async {
  final box = context.findRenderObject() as RenderBox;
  final origin = box.localToGlobal(Offset.zero) & box.size;
  final dir = await getTemporaryDirectory();
  final file = File(
    '${dir.path}/$_prefix${uid().substring(0, 8)}-${_safeName(name)}',
  );
  try {
    await file.writeAsBytes(bytes, flush: true);
    final result = await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], sharePositionOrigin: origin),
    );
    return result.status == ShareResultStatus.success;
  } finally {
    await _discard(file);
  }
}
