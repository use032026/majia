import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:frame_ferry/hls.dart';

const fixturePath = 'docs/release/evidence/hls';
const header = '#EXTM3U\n';
const end = '\n#EXT-X-ENDLIST\n';
const media = '#EXTINF:1,\n1.ts';

Matcher failure(String code) =>
    throwsA(isA<HlsException>().having((e) => e.code, 'code', code));

void main() {
  late Directory temp;
  late File input, output;
  late HlsEngine engine;
  setUp(() async {
    engine = HlsEngine();
    temp = await Directory.systemTemp.createTemp('frame_ferry_hls_');
    final folder = await Directory('${temp.path}/media').create();
    input = File('${folder.path}/input.m3u8');
    output = File('${temp.path}/out.mp4');
  });
  tearDown(() async {
    engine.cancel();
    await temp.delete(recursive: true);
  });

  Future<Map<String, dynamic>> inspect(String text) async {
    await input.writeAsString(text);
    return engine.inspect(input.path);
  }

  const good =
      '#EXT-X-STREAM-INF:BANDWIDTH=333001,RESOLUTION=202x114\ngood.m3u8\n';
  const bad =
      '#EXT-X-STREAM-INF:BANDWIDTH=420000,RESOLUTION=256x144\nbad.m3u8\n';

  test(
    'a failed child still offers other choices, but a new source clears them',
    () async {
      await File('${input.parent.path}/good.m3u8')
          .writeAsString('$header$media$end');
      await File('${input.parent.path}/1.ts').writeAsBytes([0]);
      await expectLater(inspect('$header$bad$good'), failure('missing'));
      expect(engine.availableVariants, hasLength(2));
      expect(engine.availableVariants.last['width'], 202);
      expect(engine.availableVariants.last.containsKey('uri'), false);
      expect((await engine.inspect(input.path, 1))['count'], 1);
      await File('${input.parent.path}/bad.m3u8')
          .writeAsString('$header$media');
      await expectLater(engine.inspect(input.path), failure('live'));
      expect(engine.availableVariants, hasLength(2));
      await expectLater(
        engine.inspect('${input.path}.missing'),
        failure('missing'),
      );
      expect(engine.availableVariants, isEmpty);
    },
  );

  test('merge verifies the exact choice again before fetching reordered or replaced media', () async {
    await File('${input.parent.path}/good.m3u8')
        .writeAsString('$header$media$end');
    await File('${input.parent.path}/1.ts').writeAsBytes([0]);
    await inspect('$header$good$bad');
    for (final replacement in [
      '$bad$good',
      good.replaceFirst('good.m3u8', 'signed.m3u8'),
      good.replaceFirst('333001', '333002'),
      good.replaceFirst('202x114', '200x114'),
      '$media$end',
    ]) {
      await input.writeAsString('$header$replacement');
      await expectLater(
        engine.merge(input.path, output.path, 0, (_) {}),
        failure('changed'),
      );
      expect(await output.exists(), false);
    }
  });

  for (final i in [0, 1]) {
    test(
      'master -> ${i == 0 ? 'TS' : 'fMP4'} reconstructs a single flat MP4 with H.264 and AAC',
      () async {
        final playlist = File('$fixturePath/master.m3u8').absolute.path;
        final info = await engine.inspect(playlist, i);
        expect(info['count'], 3);
        expect(info['duration'], 2.5);
        final choices = info['variants'] as List;
        expect(choices, hasLength(2));
        expect(choices[i]['width'], 202);
        expect(choices[i]['height'], 114);
        final progress = <double>[];
        await engine.merge(playlist, output.path, i, progress.add);
        expect(progress, [1 / 3, 2 / 3, 1]);
        final bytes = await output.readAsBytes();
        final data = ByteData.sublistView(bytes);
        final mdat = data.getUint32(0);
        expect(String.fromCharCodes(bytes, 4, 8), 'ftyp');
        expect(String.fromCharCodes(bytes, mdat + 4, mdat + 8), 'mdat');
        final moov = mdat + data.getUint64(mdat + 8);
        expect(moov, greaterThan(60000));
        expect(moov + data.getUint32(moov), bytes.length);
        final metadata = String.fromCharCodes(bytes, moov);
        expect(metadata, contains('moov'));
        expect(metadata, contains('avcC'));
        expect(metadata, contains('mp4a'));
        expect(metadata, contains('stss'));
        expect(metadata, contains('co64'));
      },
    );
  }

  test(
    'missing references identify the segment and never overwrite a file',
    () async {
      await File('${input.parent.path}/1.ts').writeAsString('content');
      await expectLater(
        inspect('$header$media\n#EXTINF:2,\n2.ts$end'),
        throwsA(
          isA<HlsException>()
              .having((e) => e.code, 'code', 'missing')
              .having((e) => e.index, 'index', 2),
        ),
      );
      await output.writeAsString('keep');
      final source = File('$fixturePath/master.m3u8').absolute.path;
      await expectLater(
        engine.merge(source, output.path, 0, (_) {}),
        failure('output'),
      );
      expect(await output.readAsString(), 'keep');
    },
  );

  test('local paths cannot escape the selected directory', () async {
    final outside = await File('${temp.path}/outside.ts')
        .writeAsString('private');
    await Link('${input.parent.path}/alias.ts').create(outside.path);
    for (final uri in [
      '../outside.ts',
      '%2e%2e/outside.ts',
      'alias.ts',
      'file:///outside.ts',
      '/root.ts',
      'bad%2fpath.ts',
      'http://example.invalid/a',
    ]) {
      await expectLater(
        inspect('$header#EXTINF:1,\n$uri$end'),
        failure('unsafe'),
      );
    }
    await expectLater(
      engine.inspect('http://example.invalid/a.m3u8'),
      failure('unsafe'),
    );
  });

  test('local playlist needs explicit HTTPS origin approval and rejects cross-origin segments', () async {
    const text = '$header#EXTINF:1,\nhttps://one.invalid/1.ts?secret=abc';
    await expectLater(
      inspect('$text$end'),
      throwsA(
        isA<HlsException>()
            .having((e) => e.origin, 'origin', 'https://one.invalid')
            .having((e) => e.code, 'code', 'confirm')
            .having(
              (e) => e.message(false),
              'description',
              isNot(contains('secret')),
            ),
      ),
    );
    engine.authorizedOrigin = 'https://one.invalid';
    expect((await inspect('$text$end'))['count'], 1);
    await expectLater(
      inspect('$text\n#EXTINF:2,\nhttps://two.invalid/2.ts$end'),
      failure('unsafe'),
    );
  });

  test(
    'rejects unbounded, protected, malformed and unsupported playlists',
    () async {
      for (final (line, code) in [
        ('<html>', 'invalid'),
        ('$header$media', 'live'),
        (
          '$header#EXT-X-KEY:METHOD=AES-128,URI="secret"\n$media$end',
          'encrypted',
        ),
        ('$header#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES', 'encrypted'),
        ('$header#EXT-X-GAP\n$media$end', 'gap'),
        ('$header#EXTINF:2,\n$media$end', 'gap'),
        ('$header#EXT-X-DISCONTINUITY\n$media$end', 'timeline'),
        ('$header#EXT-X-BYTERANGE:10@0\n$media$end', 'unsupported'),
        ('$header#EXT-X-MEDIA:TYPE=AUDIO,URI="audio.m3u8"', 'tracks'),
        ('$header#EXTINF:NaN,\n1.ts$end', 'invalid'),
        ('$header#EXTINF:99999,\n1.ts$end', 'limit'),
      ]) {
        await expectLater(inspect(line), failure(code));
      }
    },
  );

  test('cancel removes the partial output and allows retry', () async {
    final source = File('$fixturePath/master.m3u8').absolute.path;
    await expectLater(
      engine.merge(source, output.path, 0, (_) => engine.cancel()),
      failure('cancelled'),
    );
    expect(await output.exists(), false);
    await engine.merge(source, output.path, 0, (_) {});
    expect(await output.exists(), true);
  });

  test('truncated TS or misordered fMP4 fails without a partial file', () async {
    await input.writeAsString('$header$media$end');
    final ts = await File('$fixturePath/mpegts/video0.ts').readAsBytes();
    await File('${input.parent.path}/1.ts')
        .writeAsBytes(ts.sublist(0, ts.length - 1));
    await expectLater(
      engine.merge(input.path, output.path, 0, (_) {}),
      failure('corrupt'),
    );
    expect(await output.exists(), false);
    for (final name in ['init.mp4', 'video0.m4s', 'video2.m4s']) {
      await File('$fixturePath/fmp4/$name').copy('${input.parent.path}/$name');
    }
    await input.writeAsString(
      '$header#EXT-X-MAP:URI="init.mp4"\n#EXTINF:1,\nvideo0.m4s\n#EXTINF:0.5,\nvideo2.m4s$end',
    );
    await expectLater(
      engine.merge(input.path, output.path, 0, (_) {}),
      failure('timeline'),
    );
    expect(await output.exists(), false);
  });
}
