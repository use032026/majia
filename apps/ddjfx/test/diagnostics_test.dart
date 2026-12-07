import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ddjfx/diagnostics.dart';
import 'package:ddjfx/domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'normalizes an endpoint and keeps its wire query out of its identity',
    () {
      final endpoint = Endpoint.parse(
        ' HTTPS://Example.COM:443/api?parameter=a%2Bb&parameter=second#section ',
      );
      expect(endpoint.url, 'https://example.com/api');
      expect(endpoint.key, endpoint.url);
      expect(endpoint.host, 'example.com');
      expect(endpoint.hasQuery, isTrue);
      expect(endpoint.requestUri.query, 'parameter=a%2Bb&parameter=second');
      expect(
        Endpoint.parse('example.com:8443').url,
        'https://example.com:8443/',
      );
      expect(Endpoint.parse('2001:db8::1').host, '2001:db8::1');

      for (final invalid in [
        '//example.com',
        'ftp://example.com/path',
        'http://example.com:99999',
        'http://@example.com',
        'http://user:secret@example.com',
        'https://example.com\\other.example',
      ]) {
        expect(
          () => Endpoint.parse(invalid),
          throwsFormatException,
          reason: invalid,
        );
      }
    },
  );

  test(
    'records real redirects and response headers without retaining secrets',
    () async {
      final received = <Uri>[];
      final server = await _server((request) async {
        received.add(request.uri);
        final response = request.response;
        if (request.uri.path == '/start') {
          response.statusCode = 301;
          response.headers.set('Location', '/finished?handoff=redirect-secret');
          response.headers.set('Set-Cookie', 'session=cookie-secret');
        } else {
          expect(request.headers.value('cookie'), isNull);
          response.statusCode = 418;
          response.headers.set('Cache-Control', 'private, max-age=60');
          response.headers.set(
            'Content-Security-Policy',
            "default-src 'self'; report-uri /policy?token=header-secret "
                'collect?token=relative-secret;part=semicolon-secret,comma-secret '
                '?token=query-only-secret '
                'https://account:embedded-secret@collector.example/report '
                '//account:relative-userinfo-secret@collector.example/report',
          );
          response.headers.set('Authorization', 'Bearer header-token');
          response.write('response-body-secret');
        }
        await response.close();
      });

      final endpoint = Endpoint.parse(
        _url(server, '/start?token=input-secret'),
      );
      final snapshot = await EndpointProbe().run(endpoint);
      expect(received.map((uri) => uri.path), ['/start', '/finished']);
      expect(received.first.queryParameters['token'], 'input-secret');
      expect(received.last.queryParameters['handoff'], 'redirect-secret');
      expect(snapshot.status, 'completed');
      expect(snapshot.ipv4, ['127.0.0.1']);
      expect(snapshot.ipv6, isEmpty);
      expect(snapshot.dnsObserved, isTrue);
      expect(snapshot.statusCode, 418);
      expect(snapshot.hops.map((hop) => hop.statusCode), [301, 418]);
      expect(snapshot.hops.first.location, _url(server, '/finished'));
      expect(snapshot.finalUrl, _url(server, '/finished'));
      expect(snapshot.durationMs, snapshot.hops.last.durationMs);
      expect(
        snapshot.headers['cache-control']!.join(','),
        contains('max-age=60'),
      );
      expect(
        snapshot.headers['content-security-policy']!.single,
        contains(
          '/policy?[redacted] collect?[redacted] ?[redacted] '
          'https://collector.example/report //collector.example/report',
        ),
      );
      expect(
        snapshot.headerKeysForTest,
        everyElement(isNot(anyOf('authorization', 'set-cookie'))),
      );

      final json = jsonEncode(snapshot.toJson());
      expect(json, isNot(contains('secret')));
      expect(json, isNot(contains('header-token')));
      final restored = Snapshot.fromJson(
        jsonDecode(json) as Map<String, dynamic>,
      );
      expect(restored.toJson(), snapshot.toJson());
    },
  );

  test(
    'keeps evidence when a redirect loops, exceeds the cap or is invalid',
    () async {
      var requests = 0;
      final server = await _server((request) async {
        requests += 1;
        final path = request.uri.path;
        final String location;
        if (path == '/loop') {
          location = '/loop#section';
        } else if (path == '/invalid') {
          location = 'https://user:password@example.com/path?token=secret';
        } else {
          final step = int.parse(request.uri.pathSegments.last);
          location = '/step/${step + 1}';
        }
        request.response
          ..statusCode = 302
          ..headers.set('Location', location);
        await request.response.close();
      });
      final probe = EndpointProbe();

      final cycle = await probe.run(Endpoint.parse(_url(server, '/loop')));
      expect(cycle.error, 'redirect_loop');
      expect(cycle.hops, hasLength(1));
      expect(cycle.status, 'partial');
      expect(cycle.statusCode, isNull);

      final invalid = await probe.run(Endpoint.parse(_url(server, '/invalid')));
      expect(invalid.error, 'redirect_invalid');
      expect(invalid.hops.single.location, isNull);
      expect(jsonEncode(invalid.toJson()), isNot(contains('password')));

      final limited = await probe.run(Endpoint.parse(_url(server, '/step/0')));
      expect(limited.error, 'redirect_limit');
      expect(limited.hops, hasLength(11));
      expect(requests, 13);
    },
  );

  test('returns partial timeout and can cancel and reuse the probe', () async {
    final requestStarted = Completer<void>();
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) {
        release.complete();
      }
    });
    final server = await _server((request) async {
      if (request.uri.path == '/slow') {
        await release.future;
      } else if (request.uri.path == '/cancel') {
        requestStarted.complete();
        await release.future;
      }
      await request.response.close();
    });
    final endpoint = Endpoint.parse(_url(server, '/slow'));
    final timed = await EndpointProbe(
      stageTimeout: const Duration(milliseconds: 150),
    ).run(endpoint);
    expect(timed.error, 'timeout');
    expect(timed.status, 'partial');
    expect(timed.dnsObserved, isTrue);

    final probe = EndpointProbe();
    final result = expectLater(
      probe.run(Endpoint.parse(_url(server, '/cancel'))),
      throwsA(isA<ProbeCancelled>()),
    );
    await requestStarted.future.timeout(const Duration(seconds: 3));
    probe.cancel();
    await result;
    release.complete();
    final next = await probe.run(Endpoint.parse(_url(server, '/ok')));
    expect(next.statusCode, 200);
  });

  test(
    'finishes a response snapshot when its body has not completed',
    () async {
      final bodyRelease = Completer<void>();
      final server = await _server((request) async {
        final response = request.response;
        response.bufferOutput = false;
        response.contentLength = 100;
        response.write('first');
        await response.flush();
        await bodyRelease.future;
      });
      try {
        final snapshot = await EndpointProbe(
          stageTimeout: const Duration(seconds: 2),
        ).run(Endpoint.parse(_url(server, '/held-body')));
        expect(snapshot.statusCode, 200);
        expect(snapshot.status, 'completed');
        expect(bodyRelease.isCompleted, isFalse);
      } finally {
        bodyRelease.complete();
      }
    },
  );

  test(
    'preserves the trusted leaf through immediate HTTPS response closure',
    () async {
      final fixture = ascii.encode(_loopbackCertificate);
      final serverContext = SecurityContext()
        ..useCertificateChainBytes(fixture)
        ..usePrivateKeyBytes(ascii.encode(_loopbackKey));
      final server = await _server((request) async {
        request.response.persistentConnection = false;
        await request.response.close();
      }, securityContext: serverContext);
      final endpoint = Endpoint.parse('https://127.0.0.1:${server.port}/');

      final rejected = await EndpointProbe().run(endpoint);
      expect(rejected.error, 'tls');
      expect(rejected.certificates, isEmpty);
      expect(rejected.hops, isEmpty);

      final trustedContext = SecurityContext()
        ..setTrustedCertificatesBytes(fixture);
      final accepted = await EndpointProbe(
        securityContext: trustedContext,
      ).run(endpoint);
      expect(accepted.error, isNull);
      expect(accepted.statusCode, 200);
      final leaf = accepted.certificates.single;
      expect(leaf.host, '127.0.0.1:${server.port}');
      expect(leaf.issuer, contains('DDJFX Loopback Test'));
      expect(leaf.expiresAt, DateTime.utc(2040));
    },
  );

  test(
    'compares changed values, observed absences and unavailable results',
    () async {
      var revised = false;
      final server = await _server((request) async {
        if (request.uri.path == '/start' || request.uri.path == '/invalid') {
          request.response
            ..statusCode = 302
            ..headers.set('Cache-Control', revised ? 'max-age=10' : 'no-cache');
          if (request.uri.path == '/start') {
            request.response.headers.set('Location', '/check');
          }
          await request.response.close();
          return;
        }
        request.response
          ..statusCode = revised ? 404 : 200
          ..headers.set(
            'Cache-Control',
            revised ? 'max-age=600' : 'max-age=300',
          );
        if (revised) {
          request.response.headers.set('Referrer-Policy', 'no-referrer');
        }
        await request.response.close();
      });
      final endpoint = Endpoint.parse(_url(server, '/start'));
      final invalid = Endpoint.parse(_url(server, '/invalid'));
      final probe = EndpointProbe();
      final previous = await probe.run(endpoint);
      final previousInvalid = await probe.run(invalid);
      revised = true;
      final current = await probe.run(endpoint);
      final currentInvalid = await probe.run(invalid);
      final changes = compareSnapshots(previous, current);

      SnapshotChange named(String field) =>
          changes.singleWhere((item) => item.field == field);
      expect(named('statusCode').before, '200');
      expect(named('statusCode').after, '404');
      expect(named('cache-control').kind, 'changed');
      expect(named('hop:1:cache-control').after, 'max-age=10');
      expect(named('referrer-policy').kind, 'added');
      expect(named('ipv4').kind, 'same');
      expect(previousInvalid.error, 'redirect_invalid');
      expect(currentInvalid.error, 'redirect_invalid');
      expect(
        compareSnapshots(
          previousInvalid,
          currentInvalid,
        ).singleWhere((item) => item.field == 'hop:1:cache-control').kind,
        'changed',
      );

      await server.close(force: true);
      final unavailable = await probe.run(endpoint);
      final unavailableChanges = compareSnapshots(current, unavailable);
      expect(
        unavailableChanges
            .singleWhere((item) => item.field == 'cache-control')
            .kind,
        'unavailable',
      );
    },
  );
}

Future<HttpServer> _server(
  Future<void> Function(HttpRequest) serve, {
  SecurityContext? securityContext,
}) async {
  final server = securityContext == null
      ? await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      : await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          securityContext,
        );
  server.listen(
    (request) async {
      try {
        await serve(request);
      } on SocketException {
        // Timeout, cancellation and header-only inspection can close the client.
      } on HttpException {
        // The listener can be torn down while a cancelled request is preparing.
      }
    },
    onError: (Object error, StackTrace stack) {
      if (error is! TlsException) {
        Zone.current.handleUncaughtError(error, stack);
      }
    },
  );
  addTearDown(() => server.close(force: true));
  return server;
}

String _url(HttpServer server, String path) {
  return 'http://127.0.0.1:${server.port}$path';
}

extension on Snapshot {
  Iterable<String> get headerKeysForTest => [
    ...headers.keys,
    for (final hop in hops) ...hop.headers.keys,
  ];
}

// Public test fixture valid only for the loopback test address.
const _loopbackCertificate = '''
-----BEGIN CERTIFICATE-----
MIIBpDCCAUmgAwIBAgIUQIr9Vs7hN7dod9r3sD+Jv6XTxzYwCgYIKoZIzj0EAwIw
HjEcMBoGA1UEAwwTRERKRlggTG9vcGJhY2sgVGVzdDAeFw0xODAxMDEwMDAwMDBa
Fw00MDAxMDEwMDAwMDBaMB4xHDAaBgNVBAMME0RESkZYIExvb3BiYWNrIFRlc3Qw
WTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAR8K6DcAy6DsfZRS7FE3EjlzoZp0u6A
Br9P+Gv1mt7qU2hrTXNFjOQa60nq7FjU0iFwWBGS3PvXjX5bg6/ezI0so2UwYzAP
BgNVHREECDAGhwR/AAABMA8GA1UdEwEB/wQFMAMBAf8wCwYDVR0PBAQDAgKkMBMG
A1UdJQQMMAoGCCsGAQUFBwMBMB0GA1UdDgQWBBSiu6N0j4oTD0JpL/FRcg8iCmga
nDAKBggqhkjOPQQDAgNJADBGAiEAiIqr5yTSHFK3/WF/SqS8Ut4lmmHYacM9hmq1
2Amhmu0CIQD5nznrrAmSsGjfDqliZQCzuvu/uBJMk5kRHUOD+um6DQ==
-----END CERTIFICATE-----
''';
const _loopbackKey = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgEf1iv9iWz6+SzL32
R+uZybroSvDl9sHugHVESRpl/1uhRANCAAR8K6DcAy6DsfZRS7FE3EjlzoZp0u6A
Br9P+Gv1mt7qU2hrTXNFjOQa60nq7FjU0iFwWBGS3PvXjX5bg6/ezI0s
-----END PRIVATE KEY-----
''';
