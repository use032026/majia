import 'dart:io';

import 'package:flutter/services.dart';

String fileSize(num? count) {
  if (count == null) return '—';
  if (count < 1000) return '$count B';
  if (count < 1000000) return '${(count / 1000).toStringAsFixed(1)} KB';
  return '${(count / 1000000).toStringAsFixed(2)} MB';
}

typedef Fields = Map<String, dynamic>;

class Source {
  Source(this.name, this.location, [this.receipt]);
  final String? receipt;
  final String name, location;
  bool get remote => location.startsWith('https://');
  bool get hls => remote || location.toLowerCase().endsWith('.m3u8');
  static Source? from(Fields? map) {
    if (map == null) return null;
    final raw = (map['path'] ?? map['url']) as String;
    if (!raw.startsWith('/')) {
      final value = link(raw);
      return Source(value.name, value.location, map['receipt'] as String?);
    }
    return Source(map['name'] as String? ?? raw.split('/').last, raw);
  }

  static Source link(String input) {
    final raw = input.trim();
    final uri = Uri.tryParse(raw);
    if (!RegExp(r'^https://[^/\s]', caseSensitive: false).hasMatch(raw) ||
        RegExp(r'[\s\\]').hasMatch(raw) ||
        uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        !uri.path.toLowerCase().endsWith('.m3u8')) {
      throw const FormatException('url');
    }
    return Source(uri.host, uri.toString());
  }
}

class Native {
  const Native();
  static const channel = MethodChannel('frame_ferry/media');
  Future<T?> call<T>(String op, [Fields? args]) =>
      channel.invokeMethod<T>(op, args);
  Future<Fields?> map(String op, [Fields? args]) =>
      channel.invokeMapMethod<String, dynamic>(op, args);
  Future<Source?> pick(String op) async => Source.from(await map(op));
  Future<Fields> inspect(String path) async =>
      (await map('inspect', {'path': path}))!;
  Future<Fields> inspectTrack(String path, int index) async => index == 0
      ? inspect(path)
      : (await map('inspect', {'path': path, 'audioIndex': index}))!;
  Future<List<Source>> pickBatch() async {
    final list = await channel.invokeListMethod<dynamic>('pickBatch') ?? [];
    return [
      for (final entry in list)
        if (entry is Map) Source.from(Map<String, dynamic>.from(entry))!,
    ];
  }

  Future<Fields> encode(
    String path,
    String output,
    String mode, {
    required int audioIndex,
    int? videoBitrate,
    required bool toneMap,
  }) async => (await map('convert', {
    'path': path,
    'output': output,
    'mode': mode,
    'audioIndex': audioIndex,
    'toneMap': toneMap,
    'videoBitrate': ?videoBitrate,
  }))!;
  Future<Fields> convert(String path, String output, String mode) async =>
      (await map('convert', {'path': path, 'output': output, 'mode': mode}))!;
  Future<bool> file(String method, String path) async =>
      await call<bool>(method, {'path': path}) ?? false;
  void listen(
    void Function(double) update, {
    void Function()? onExpiry,
    void Function()? onInbox,
  }) {
    channel.setMethodCallHandler((c) async {
      if (c.method == 'progress') update((c.arguments as num).toDouble());
      if (c.method == 'backgroundExpired') onExpiry?.call();
      if (c.method == 'inboxReady') onInbox?.call();
    });
  }
}

class TempStore {
  TempStore(this.root);
  final Directory root;
  Directory get exports => Directory('${root.path}/Outputs');
  Directory get imports => Directory('${root.path}/Ferry');
  Future<String> destination(String name, {String suffix = ''}) async {
    await exports.create(recursive: true);
    final label = name
        .replaceFirst(
          RegExp(r'\.(mp4|m3u8|mov|m4v)$', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'[/\\:\x00-\x1f]'), '_');
    final short = String.fromCharCodes(label.runes.take(42));
    final base = '${exports.path}/${short.isEmpty ? 'Video' : short}$suffix';
    var candidate = '$base.mp4';
    for (var n = 2; await File(candidate).exists(); n++) {
      candidate = '$base-$n.mp4';
    }
    return candidate;
  }

  // No caller-provided or security-scoped path may be passed to deletion.
  Future<void> clean() async {
    for (final dir in [imports, exports]) {
      if (await FileSystemEntity.type(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        continue;
      }
      await for (final item in dir.list(followLinks: false)) {
        await item.delete(recursive: true);
      }
    }
  }

  Future<void> pruneInterrupted() async {
    const uuid = r'[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}';
    for (final dir in [exports, imports]) {
      if (await FileSystemEntity.type(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        continue;
      }
      final inExports = dir.path == exports.path;
      final staging = RegExp((inExports ? r'^\.stage-' : r'^\.') + uuid + r'$');
      await for (final item in dir.list(followLinks: false)) {
        final name = item.path.split('/').last;
        if ((item is Directory && staging.hasMatch(name)) ||
            (item is File && inExports && name.endsWith('.mp4.pending.mp4'))) {
          try {
            await item.delete(recursive: true);
          } on FileSystemException {
            continue;
          }
        }
      }
    }
  }

  // Do not walk through thousands of cached segments or unfinished imports
  // when refreshing the user's recent videos.
  Stream<File> _visibleFiles(Directory folder) async* {
    await for (final entry in folder.list(followLinks: false)) {
      if (entry.path.split('/').last.startsWith('.')) continue;
      if (entry is File) yield entry;
      if (entry is Directory) yield* _visibleFiles(entry);
    }
  }

  Future<List<Source>> pending() async {
    final files = <(Source, DateTime)>[];
    for (final dir in [exports, imports]) {
      if (!await dir.exists()) continue;
      await for (final item in _visibleFiles(dir)) {
        if (dir.path == exports.path && item.path.endsWith('.pending.mp4')) {
          continue;
        }
        if (RegExp(
          r'\.(mp4|mov|m4v|m3u8)$',
          caseSensitive: false,
        ).hasMatch(item.path)) {
          final parent = dir.path == imports.path ? item.parent : item;
          final changed = (await parent.stat()).changed;
          files.add((Source(item.uri.pathSegments.last, item.path), changed));
        }
      }
    }
    files.sort((a, b) => b.$2.compareTo(a.$2));
    return files.map((entry) => entry.$1).toList();
  }
}
