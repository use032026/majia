import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frame_ferry/hls.dart';

/// Only transport is simulated. Parse and assemble the actual fMP4 fixtures.
class _Client extends Fake implements HttpClient {
  _Client(this.respond);
  final Future<_Response> Function(Uri) respond;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _Request(() => respond(url));
  @override
  void close({bool force = false}) {}
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.respond);
  final Future<_Response> Function() respond;
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() async {
    if (followRedirects) throw StateError('Redirects must be disabled');
    return respond();
  }
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, List<int> data) : super(Stream.value(data));
  @override
  final int statusCode;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const origin = 'https://media.invalid';
  const source = '$origin/master.m3u8?secret=local';
  test('same-origin master selects only the requested variant, rechecks and exports', () async {
    final temp = await Directory.systemTemp.createTemp('frame_ferry_network_');
    addTearDown(() => temp.delete(recursive: true));
    final output = File('${temp.path}/out.mp4');
    final requests = <Uri>[];
    await HttpOverrides.runZoned(
      () async {
        final hls = HlsEngine();
        final info = await hls.inspect(source, 1);
        expect(info['count'], 3);
        await hls.merge(source, output.path, 1, (_) {});
      },
      createHttpClient: (_) => _Client((url) async {
        requests.add(url);
        final fixture = File('docs/release/evidence/hls${url.path}');
        return _Response(200, await fixture.readAsBytes());
      }),
    );
    expect(requests.every((u) => u.origin == origin), true);
    expect(
      requests
          .where((u) => u.path != '/master.m3u8')
          .every((u) => u.query.isEmpty),
      true,
    );
    expect(requests.map((u) => u.path), [
      '/master.m3u8',
      '/fmp4/video.m3u8',
      '/master.m3u8',
      '/fmp4/video.m3u8',
      '/fmp4/init.mp4',
      '/fmp4/video0.m4s',
      '/fmp4/video1.m4s',
      '/fmp4/video2.m4s',
    ]);
    expect(await output.length(), greaterThan(60000));
  });
  test(
    'HTTPS rejects local, downgraded, cross-origin, redirect and expired media',
    () async {
      for (final (ref, status, code) in [
        ('file:///media.ts', 200, 'unsafe'),
        ('http://media.invalid/media.ts', 200, 'unsafe'),
        ('//other.invalid/media.ts', 200, 'unsafe'),
        ('media.ts', 302, 'expired'),
        ('media.ts', 403, 'expired'),
        ('media.ts', 503, 'network'),
      ]) {
        var calls = 0;
        await HttpOverrides.runZoned(
          () async {
            await expectLater(
              HlsEngine().inspect(source),
              throwsA(isA<HlsException>().having((e) => e.code, 'code', code)),
            );
          },
          createHttpClient: (_) => _Client((url) async {
            calls++;
            return _Response(
              status,
              utf8.encode('#EXTM3U\n#EXTINF:1,\n$ref\n#EXT-X-ENDLIST'),
            );
          }),
        );
        expect(calls, 1);
      }
    },
  );
  for (final alter in ['resume', 'corrupt', 'changed']) {
    test(
      'checkpoint over restart with $alter skips only committed identical segments',
      () async {
        final temp = await Directory.systemTemp.createTemp('ferry-resume-');
        addTearDown(() => temp.delete(recursive: true));
        final dir = Directory('${temp.path}/cache');
        final calls = <String>[];
        var interrupted = true;
        await HttpOverrides.runZoned(
          () async {
            final engine = HlsEngine(cache: SegmentCache(dir));
            final first = await engine.inspect(source, 1);
            expect(first['network'], true);
            final file = File('${temp.path}/clip.mp4');
            await expectLater(
              engine.merge(source, file.path, 1, (v) {
                if (v >= .3) engine.cancel();
              }),
              throwsA(
                isA<HlsException>().having((e) => e.code, 'code', 'cancelled'),
              ),
            );
            expect(await file.exists(), false);
            expect(await engine.savedCount(), 1);
            expect(await SegmentCache(dir).pruneAndCount(), 1);
            interrupted = false;
            await for (final f in dir.list(recursive: true)) {
              expect(f.path, isNot(contains('secret')));
              if (f is File && f.path.endsWith('.ok')) {
                expect(
                  await f.readAsString(),
                  matches(RegExp(r'^[0-9a-f]{64}$')),
                );
              }
              if (alter == 'corrupt' && f is File && f.path.endsWith('.part')) {
                await f.writeAsBytes([0, 1, 2]);
              }
            }
            final restart = HlsEngine(cache: SegmentCache(dir));
            final info = await restart.inspect(source, 1);
            expect(info['saved'], alter == 'changed' ? 0 : 1);
            await restart.merge(source, file.path, 1, (_) {});
            expect(await file.length(), greaterThan(60000));
            expect(await restart.savedCount(), 0);
            expect(
              calls.where((s) => s.endsWith('video0.m4s')).length,
              alter == 'resume' ? 1 : 2,
            );
            expect(calls.where((s) => s.endsWith('video1.m4s')).length, 1);
          },
          createHttpClient: (_) => _Client((url) async {
            calls.add(url.path);
            final fixture = File('docs/release/evidence/hls${url.path}');
            final data = await fixture.readAsBytes();
            if (!interrupted &&
                alter == 'changed' &&
                url.path.endsWith('video.m3u8')) {
              return _Response(200, [...data, ...utf8.encode('\n#changed\n')]);
            }
            return _Response(200, data);
          }),
        );
      },
    );
  }
  test('playlist reimport can resume all segments until verification and rename commit', () async {
    final tmp = await Directory.systemTemp.createTemp('ff_commit_');
    addTearDown(() => tmp.delete(recursive: true));
    final cache = SegmentCache(Directory('${tmp.path}/cache'));
    var hits = 0;
    await HttpOverrides.runZoned(
      () async {
        for (final run in ['one', 'two']) {
          final local = File('${tmp.path}/$run/video.m3u8');
          await local.create(recursive: true);
          final text = await File('docs/release/evidence/hls/mpegts/video.m3u8')
              .readAsString();
          await local.writeAsString(
            text.replaceAll('\nvideo', '\n$origin/mpegts/video'),
          );
          final engine = HlsEngine(cache: cache)..authorizedOrigin = origin;
          final meta = await engine.inspect(local.path);
          expect(meta['saved'], run == 'one' ? 0 : 3);
          final pending = File('${tmp.path}/new.mp4');
          await engine.merge(
            local.path,
            pending.path,
            0,
            (_) {},
            retainUntilCommit: true,
          );
          expect(await engine.savedCount(), 3);
          if (run == 'one') {
            await pending.delete();
          } else {
            await pending.rename('${tmp.path}/ready.mp4');
            await engine.discard();
            expect(await engine.savedCount(), 0);
          }
        }
        expect(hits, 3);
      },
      createHttpClient: (_) => _Client((uri) async {
        hits++;
        return _Response(
          200,
          await File('docs/release/evidence/hls${uri.path}').readAsBytes(),
        );
      }),
    );
  });
}
