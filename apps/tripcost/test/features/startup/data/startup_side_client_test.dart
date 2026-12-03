import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:trip_cost/features/startup/data/startup_side_client.dart';

void main() {
  late HttpServer server;
  late Uri endpoint;

  setUp(() async {
    PackageInfo.setMockInitialValues(
      appName: 'TripCost',
      packageName: 'com.tripcost.lite',
      version: '1.0.8',
      buildNumber: '42',
      buildSignature: '',
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    endpoint = Uri.http('127.0.0.1:${server.port}', '/_zt/check-update');
  });

  tearDown(() => server.close(force: true));

  for (final (wireSide, expected) in [
    ('A', StartupSide.s86),
    ('B', StartupSide.travel),
  ]) {
    test('POSTs the installed version and recognizes side $wireSide', () async {
      final requestData =
          Completer<
            ({String method, String path, String? contentType, Object? json})
          >();
      server.listen((request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        requestData.complete((
          method: request.method,
          path: request.uri.path,
          contentType: request.headers.contentType?.mimeType,
          json: body,
        ));
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'side': wireSide, 'hasUpdate': false}));
        await request.response.close();
      });

      expect(await checkInstalledStartupSide(endpoint: endpoint), expected);
      final observed = await requestData.future;
      expect(observed.method, 'POST');
      expect(observed.path, '/_zt/check-update');
      expect(observed.contentType, 'application/json');
      expect(observed.json, {'version': '1.0.8'});
    });
  }

  test('reports an unavailable endpoint', () async {
    server.listen((request) {
      request.response.statusCode = HttpStatus.notFound;
      unawaited(request.response.close());
    });

    await expectLater(
      checkInstalledStartupSide(endpoint: endpoint),
      throwsA(isA<HttpException>()),
    );
  });

  test('rejects an unknown side', () async {
    server.listen((request) {
      request.response.write('{"side":"unknown"}');
      unawaited(request.response.close());
    });

    await expectLater(
      checkInstalledStartupSide(endpoint: endpoint),
      throwsFormatException,
    );
  });

  test('bounds the response body wait', () async {
    server.listen((request) {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"side":');
      unawaited(request.response.flush());
    });

    await expectLater(
      checkInstalledStartupSide(
        endpoint: endpoint,
        timeout: const Duration(milliseconds: 120),
      ),
      throwsA(isA<TimeoutException>()),
    );
  });
}
