import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frame_ferry/jobs.dart';
import 'package:frame_ferry/media.dart';

class _Encoder extends Native {
  _Encoder(this.sizes);
  final List<int> sizes;
  final rates = <int?>[];
  @override
  Future<Fields> encode(
    String path,
    String output,
    String mode, {
    required int audioIndex,
    int? videoBitrate,
    required bool toneMap,
  }) async {
    rates.add(videoBitrate);
    final n = sizes.removeAt(0);
    if (n < 0) throw const FileSystemException();
    await File(output).writeAsBytes(List.filled(n, 0));
    return {'bytes': n, 'hdr': false, 'audioIndex': audioIndex};
  }
}

void main() {
  late Directory root;
  late TempStore store;
  late Source source;
  final metadata = <String, dynamic>{
    'duration': 2.0,
    'hdr': false,
    'audio': 'AAC 2ch',
    'audioTracks': [
      {'index': 0, 'bitrate': 192000},
      {'index': 1, 'bitrate': 96000},
    ],
  };
  setUp(() async {
    root = await Directory.systemTemp.createTemp('ferry-jobs-');
    store = TempStore(root);
    final origin = File('${store.imports.path}/items/one.mp4');
    await origin.create(recursive: true);
    source = Source('one.mp4', origin.path);
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });
  test(
    'size budget accounts for selected audio, decimal MB and impossible limits',
    () {
      expect(SizePlan.parse('57.35'), 57350000);
      expect(SizePlan.parse(' 0,10 '), 100000);
      for (final bad in ['0', 'NaN', '-1', '99999', '1.111', '2e4']) {
        expect(SizePlan.parse(bad), isNull);
      }
      final first = SizePlan.from(metadata, 100000, 0);
      final second = SizePlan.from(metadata, 100000, 1);
      expect(second.videoBitrate - first.videoBitrate, 96000);
      expect(first.retryRate(100000), isNull);
      expect(first.retryRate(102000), lessThan(first.videoBitrate));
      expect(const SizePlan(100000, 200, 128000).valid, isFalse);
      expect(
        const Recipe(
          mode: 'target',
          targetBytes: 100000,
        ).issue({...metadata, 'duration': 500}),
        'budget',
      );
    },
  );
  test('explicit HDR permission and correct track are required', () {
    final hdr = {...metadata, 'hdr': true};
    expect(const Recipe(mode: 'small').issue(hdr), 'hdr');
    expect(const Recipe(mode: 'copy').issue(hdr), isNull);
    expect(const Recipe(mode: 'high', toneMap: true).issue(hdr), isNull);
    expect(const Recipe(audioIndex: 2).issue(metadata), 'track');
  });
  for (final sizes in [
    [92000],
    [135000, 95000],
    [140000, 145000],
  ]) {
    test('size retry selects smaller verified file $sizes', () async {
      final encoder = _Encoder([...sizes]);
      final passes = <int>[];
      final result = await VideoJob(encoder, store).run(
        source,
        metadata,
        const Recipe(mode: 'target', targetBytes: 100000, audioIndex: 1),
        stopped: () => false,
        onPass: passes.add,
      );
      expect(passes.length, sizes.length);
      if (passes.length > 1) {
        expect(encoder.rates[1], lessThan(encoder.rates[0]!));
      }
      expect(
        await File(result.path).length(),
        sizes.reduce((a, b) => a < b ? a : b),
      );
      expect(result.info['audioIndex'], 1);
      expect(await store.exports.list().length, 1);
    });
  }
  test('failed second encoding keeps verified first result and removes temporary files', () async {
    final job = VideoJob(_Encoder([123456, -1]), store);
    final result = await job.run(
      source,
      metadata,
      const Recipe(mode: 'target', targetBytes: 100000),
      stopped: () => false,
      onPass: (_) {},
    );
    expect(await File(result.path).length(), 123456);
    expect(await store.exports.list().length, 1);
  });
  test('pause during size retry leaves only the original', () async {
    var stop = false;
    await expectLater(
      VideoJob(_Encoder([120000, 100000]), store).run(
        source,
        metadata,
        const Recipe(mode: 'target', targetBytes: 100000),
        stopped: () => stop,
        onPass: (n) {
          if (n == 2) stop = true;
        },
      ),
      throwsA(isA<JobIssue>()),
    );
    expect(await store.exports.list().length, 0);
    expect(await File(source.location).exists(), isTrue);
  });
  test('durable queue rebinds a moved sandbox, keeps finished jobs and excludes external files', () async {
    final file = await store.destination(source.name);
    await File(file).writeAsString('finished');
    final job = BatchItem(
      source,
      recipe: const Recipe(mode: 'target', audioIndex: 1, toneMap: true),
      chosen: true,
      output: file,
    );
    final q = BatchStore(store);
    await q.save([job]);
    expect(await q.file.readAsString(), isNot(contains(root.path)));
    final moved = await root.rename('${root.path}-moved');
    root = moved;
    final relaunched = BatchStore(TempStore(root));
    final restored = (await relaunched.load()).single;
    expect(restored.ready, isFalse);
    expect(restored.chosen, isTrue);
    expect(restored.recipe.audioIndex, 1);
    expect(restored.recipe.toneMap, isTrue);
    expect(await File(restored.output!).readAsString(), 'finished');
    await expectLater(
      relaunched.save([
        BatchItem(Source('escape', '${root.path}/outside.mp4')),
      ]),
      throwsFormatException,
    );
    await File(restored.output!).delete();
    expect((await relaunched.load()).single.error, 'missingOutput');
  });
}
