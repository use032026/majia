import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'media.dart';

/// Decimal MB as in the result page. Reserve a little for MP4 tables and VBR.
class SizePlan {
  const SizePlan(this.bytes, this.seconds, this.audio);
  final int bytes, audio;
  final double seconds;
  static const minRate = 100000, maxRate = 50000000;

  static int? parse(String input) {
    final s = input.trim().replaceAll(',', '.');
    if (!RegExp(r'^\d{1,5}(?:\.\d{1,2})?$').hasMatch(s)) return null;
    final value = double.parse(s);
    if (value < 0.1 || value > 50000) return null;
    return (value * 1000000).round();
  }

  factory SizePlan.from(Fields input, int bytes, int selected) {
    final tracks = tracksOf(input);
    final rate = tracks
        .where((e) => e['index'] == selected)
        .firstOrNull?['bitrate'];
    final audio = input['audio'] == 'None'
        ? 0
        : rate is num && rate > 0
        ? rate.ceil()
        : 192000;
    return SizePlan(bytes, (input['duration'] as num).toDouble(), audio);
  }
  int get overhead => math.max(8192, (bytes * .035).ceil());
  int get videoBitrate => seconds <= 0
      ? 0
      : math.min(maxRate, ((bytes - overhead) * 8 / seconds - audio).floor());
  bool get valid => videoBitrate >= minRate;
  int? retryRate(int actual) {
    if (!valid || actual <= bytes || videoBitrate == minRate) return null;
    final sound = seconds * audio / 8;
    final correction = (bytes - overhead - sound) / (actual - sound);
    return (videoBitrate * correction * .94).floor().clamp(
      minRate,
      videoBitrate - 1,
    );
  }
}

List<Fields> tracksOf(Fields info) => [
  for (final entry in (info['audioTracks'] as List? ?? const []))
    if (entry is Map) Map<String, dynamic>.from(entry),
];

class Recipe {
  const Recipe({
    this.mode = 'copy',
    this.audioIndex = 0,
    this.toneMap = false,
    this.targetBytes = 25000000,
  });
  final String mode;
  final int audioIndex, targetBytes;
  final bool toneMap;
  Recipe withMode(String value, {int? bytes}) => Recipe(
    mode: value,
    audioIndex: audioIndex,
    toneMap: toneMap,
    targetBytes: bytes ?? targetBytes,
  );
  Fields get json => {
    'mode': mode,
    'audioIndex': audioIndex,
    'toneMap': toneMap,
    'targetBytes': targetBytes,
  };
  factory Recipe.read(Map data) {
    final mode = data['mode'];
    if (!const ['copy', 'small', 'high', 'target'].contains(mode)) {
      throw const FormatException();
    }
    return Recipe(
      mode: mode,
      audioIndex: data['audioIndex'],
      toneMap: data['toneMap'],
      targetBytes: data['targetBytes'],
    );
  }
  String? issue(Fields input) {
    final tracks = tracksOf(input);
    if (tracks.isNotEmpty && !tracks.any((t) => t['index'] == audioIndex)) {
      return 'track';
    }
    if (mode != 'copy' && input['hdr'] == true && !toneMap) return 'hdr';
    if (mode == 'target' &&
        !SizePlan.from(input, targetBytes, audioIndex).valid) {
      return 'budget';
    }
    return null;
  }
}

/// In both the one-file and queued flows only publish the winning, verified MP4.
class VideoJob {
  VideoJob(this.native, this.store);
  final Native native;
  final TempStore store;
  Future<({String path, Fields info})> run(
    Source source,
    Fields input,
    Recipe recipe, {
    required bool Function() stopped,
    required void Function(int) onPass,
  }) async {
    final reason = recipe.issue(input);
    if (reason != null) throw JobIssue(reason);
    final target = recipe.mode == 'target'
        ? SizePlan.from(input, recipe.targetBytes, recipe.audioIndex)
        : null;
    final dest = await store.destination(
      source.name,
      suffix: recipe.mode == 'copy' ? '-copy' : '-H264',
    );
    final pending = File('$dest.pending.mp4');
    final retry = File('$dest-retry.mp4.pending.mp4');
    void check() {
      if (stopped()) throw const JobIssue('cancelled');
    }

    Future<Fields> encode(File out, int? rate) async {
      check();
      final info = await native.encode(
        source.location,
        out.path,
        recipe.mode,
        audioIndex: recipe.audioIndex,
        videoBitrate: rate,
        toneMap:
            recipe.toneMap && input['hdr'] == true && recipe.mode != 'copy',
      );
      check();
      final bytes = await out.length();
      if (bytes == 0 ||
          bytes != info['bytes'] ||
          (recipe.mode != 'copy' && info['hdr'] == true)) {
        throw const JobIssue('verify');
      }
      return info;
    }

    try {
      onPass(1);
      var winner = pending;
      var info = await encode(pending, target?.videoBitrate);
      final lower = target?.retryRate(info['bytes']);
      if (lower != null) {
        onPass(2);
        // A failed optional pass must not destroy an already playable result.
        try {
          final second = await encode(retry, lower);
          if (second['bytes'] < info['bytes']) {
            info = second;
            winner = retry;
          }
        } on PlatformException catch (e) {
          if (e.code == 'cancelled') rethrow;
        } on FileSystemException {
          check();
        } on JobIssue catch (e) {
          if (e.code != 'verify') rethrow;
        }
      }
      if (await File(dest).exists()) throw const JobIssue('exists');
      check();
      await winner.rename(dest);
      return (path: dest, info: info);
    } finally {
      for (final file in [pending, retry]) {
        try {
          await file.delete();
        } on FileSystemException {
          /* absent or pruned next launch */
        }
      }
    }
  }
}

class JobIssue implements Exception {
  final String code;
  const JobIssue(this.code);
}

class BatchItem {
  BatchItem(
    this.source, {
    this.recipe = const Recipe(),
    this.output,
    this.error,
    this.chosen = false,
  });
  final Source source;
  Recipe recipe;
  String? output, error;
  bool chosen;
  bool get ready => output == null && error == null;
}

/// Store paths relative to each application directory. iOS can move containers.
class BatchStore {
  BatchStore(this.store);
  final TempStore store;
  static const limit = 20;
  File get file => File(p.join(store.imports.path, '.queue.json'));
  String relative(Directory base, String path) {
    if (!p.isAbsolute(path) || !p.isWithin(base.path, p.normalize(path))) {
      throw const FormatException();
    }
    return p.relative(path, from: base.path);
  }

  Future<String> restore(Directory base, String name) async {
    final path = p.normalize(p.join(base.path, name));
    relative(base, path);
    if (!await File(path).exists() ||
        !p.isWithin(
          await base.resolveSymbolicLinks(),
          await File(path).resolveSymbolicLinks(),
        )) {
      throw const FormatException();
    }
    return path;
  }

  Future<void> save(List<BatchItem> items) async {
    if (items.length > limit) throw const FormatException();
    await store.imports.create(recursive: true);
    final data = [
      for (final job in items)
        {
          'file': relative(store.imports, job.source.location),
          'options': job.recipe.json,
          'chosen': job.chosen,
          'error': job.error,
          if (job.output != null)
            'output': relative(store.exports, job.output!),
        },
    ];
    final tmp = File('${file.path}.part');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(file.path);
  }

  Future<List<BatchItem>> load() async {
    final items = <BatchItem>[];
    if (!file.existsSync()) return items;
    try {
      final records = jsonDecode(await file.readAsString()) as List;
      for (final data in records.take(limit)) {
        try {
          final input = await restore(store.imports, data['file']);
          final source = Source(p.basename(input), input);
          if (source.hls) continue;
          final job = BatchItem(
            source,
            recipe: Recipe.read(data['options']),
            chosen: data['chosen'] == true,
            error: data['error'],
          );
          if (data['output'] != null) {
            try {
              job.output = await restore(store.exports, data['output']);
            } on FormatException {
              job.error = 'missingOutput';
            }
          }
          items.add(job);
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
    } on FormatException {
      return [];
    } on TypeError {
      return [];
    }
    return items;
  }
}
