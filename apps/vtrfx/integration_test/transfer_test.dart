// Exercises the OS background assertion and Dart transfer together. The HTTPS
// client returns local fixture bytes. No private credential or CDN is used.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:frame_ferry/hls.dart';
import 'package:frame_ferry/main.dart' as app;
import 'package:frame_ferry/media.dart';

class _Local extends Fake implements HttpClient {
  _Local(this.load);
  final Future<List<int>> Function(Uri) load;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _Request(() => load(url));
  @override
  void close({bool force = false}) {}
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.load);
  final Future<List<int>> Function() load;
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, false);
    return _Fixture(await load());
  }
}

class _Fixture extends StreamView<List<int>> implements HttpClientResponse {
  _Fixture(List<int> data) : super(Stream.value(data));
  @override
  final int statusCode = 200;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('resume after interruption with app actually in background', (
    tester,
  ) async {
    const api = Native();
    final base = Directory((await api.call<String>('root'))!);
    File flag(String key) => File('${base.path}/Checks11/$key');
    Future<void> wait(String key) async {
      for (var i = 0; i < 160 && !await flag(key).exists(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 125));
      }
      expect(await flag(key).exists(), true, reason: key);
    }

    await flag('ready').create(recursive: true);
    await flag('ready').writeAsString('go');
    await wait('seeded');
    await app.main();
    await tester.pump(const Duration(milliseconds: 900));
    if (find.byKey(const Key('skip')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('skip')));
      await tester.pumpAndSettle();
    }
    final calls = <String>[];
    final cache = SegmentCache(Directory('${base.path}/Ferry/.segments'));
    const source = 'https://local.invalid/video.m3u8?token=not-a-real-token';
    final path = '${base.path}/Outputs/continued.mp4';
    await HttpOverrides.runZoned(
      () async {
        final first = HlsEngine(cache: cache);
        await first.inspect(source);
        await expectLater(
          first.merge(source, path, 0, (v) {
            if (v > .3) first.cancel();
          }),
          throwsA(isA<HlsException>()),
        );
        expect(await first.savedCount(), 1);
        expect(await File(path).exists(), false);
        final resume = HlsEngine(cache: cache);
        expect((await resume.inspect(source))['saved'], 1);
        final started = await api.call<bool>('backgroundStart');
        expect(started, true);
        try {
          await flag('armed').writeAsString('go');
          await wait('away');
          await Future<void>.delayed(const Duration(milliseconds: 500));
          final state = WidgetsBinding.instance.lifecycleState;
          debugPrint('lifecycle at merge: $state');
          expect(
            state,
            anyOf(
              AppLifecycleState.paused,
              AppLifecycleState.hidden,
              AppLifecycleState.inactive,
            ),
          );
          await resume.merge(source, path, 0, (v) {
            debugPrint('merge progress $v');
          });
          expect(await resume.savedCount(), 0);
          expect(calls.where((s) => s == 'video0.ts').length, 1);
          expect(calls.where((s) => s == 'video1.ts').length, 1);
          debugPrint(
            'completed in ${WidgetsBinding.instance.lifecycleState}, fixture reads $calls',
          );
          expect(
            WidgetsBinding.instance.lifecycleState,
            isNot(AppLifecycleState.resumed),
          );
          await flag('processed').writeAsString('go');
          await wait('returned');
        } finally {
          await Native.channel.invokeMethod<bool>('backgroundEnd', true);
        }
        final info = await api.inspect(path);
        expect(info['bytes'], greaterThan(60000));
        debugPrint('verified resumed output $info');
      },
      createHttpClient: (_) => _Local((uri) async {
        final name = uri.pathSegments.last;
        calls.add(name);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        return File('${base.path}/Ferry/cases/.parts/mpegts/$name')
            .readAsBytes();
      }),
    );
    await flag('finished').writeAsString('go');
    await wait('saved');
  });
}
