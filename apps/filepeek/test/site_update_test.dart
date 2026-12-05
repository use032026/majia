import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:filerecheck/site_update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('posts only the installed version and accepts A and B', () async {
    final requests = <List<Object?>>[];
    final endpoint = await _localEndpoint((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      requests.add([
        request.method,
        request.uri.path,
        request.headers.contentType?.mimeType,
        body,
      ]);
      request.response.write(
        requests.length == 1
            ? '{"side":"B","hasUpdate":true,"downloadUrl":"unrelated"}'
            : '{"side":"A"}',
      );
      await request.response.close();
    });

    expect(await checkStartupSide('1.1.1', endpoint: endpoint), StartupSide.b);
    expect(await checkStartupSide('1.2.0', endpoint: endpoint), StartupSide.a);
    expect(requests, [
      [
        'POST',
        '/_zt/check-update',
        'application/json',
        {'version': '1.1.1'},
      ],
      [
        'POST',
        '/_zt/check-update',
        'application/json',
        {'version': '1.2.0'},
      ],
    ]);
  });

  test(
    'rejects missing, lowercase, padded, nonstring and malformed sides',
    () async {
      final invalidBodies = [
        '{}',
        '{"side":"a"}',
        '{"side":"A "}',
        '{"side":1}',
        '{"side":"C"}',
        'not json',
      ];
      final responses = invalidBodies.iterator;
      final endpoint = await _localEndpoint((request) async {
        responses.moveNext();
        request.response.write(responses.current);
        await request.response.close();
      });

      for (final _ in invalidBodies) {
        await expectLater(
          checkStartupSide('1.1.1', endpoint: endpoint),
          throwsFormatException,
        );
      }
    },
  );

  test('rejects a redirect without contacting its destination', () async {
    final paths = <String>[];
    final endpoint = await _localEndpoint((request) async {
      paths.add(request.uri.path);
      if (request.uri.path == '/redirect-target') {
        request.response.write('{"side":"A"}');
      } else {
        request.response.statusCode = HttpStatus.seeOther;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          '/redirect-target',
        );
      }
      await request.response.close();
    });

    await expectLater(
      checkStartupSide('1.1.1', endpoint: endpoint),
      throwsA(isA<HttpException>()),
    );
    expect(paths, ['/_zt/check-update']);
  });

  test('bounds the size of the response', () async {
    final endpoint = await _localEndpoint((request) async {
      request.response.write('{"side":"A","notes":"${'x' * 65536}"}');
      await request.response.close();
    });

    await expectLater(
      checkStartupSide('1.1.1', endpoint: endpoint),
      throwsFormatException,
    );
  });

  test('bounds the wait for an incomplete response', () async {
    var receivedRequest = false;
    final endpoint = await _localEndpoint((request) async {
      receivedRequest = true;
      request.response.write('{"side":');
      await request.response.flush();
    });

    await expectLater(
      checkStartupSide(
        '1.1.1',
        endpoint: endpoint,
        timeout: const Duration(milliseconds: 500),
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(receivedRequest, isTrue);
  });
}

Future<Uri> _localEndpoint(Future<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen(handler);
  return Uri(
    scheme: 'http',
    host: server.address.address,
    port: server.port,
    path: '/_zt/check-update',
  );
}
