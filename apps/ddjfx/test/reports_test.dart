import 'dart:convert';

import 'package:ddjfx/domain.dart';
import 'package:ddjfx/reports.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const reports = ReportService();

  test('summary uses the site origin and never includes raw observations', () {
    final snapshot = Snapshot.fromJson({
      ..._snapshot('first', durationMs: 140).toJson(),
      'url': 'https://example.com:8443/private/key?token=private#private',
      'finalUrl': 'https://private.example.com/?value=private',
    });
    final text = reports.buildSummary([snapshot], chinese: false);
    expect(text.split('\n'), contains('https://example.com:8443'));
    expect(text, contains('UTC'));
    expect(text, contains('HTTP status 200 · Response headers time 140 ms'));
    for (final value in [
      'private',
      'token',
      '192.0.2.16',
      '2001:db8::16',
      '示例签发机构',
      'cache-control',
      'max-age',
      'www.example.com',
      'default-src',
    ]) {
      expect(text, isNot(contains(value)));
    }
  });

  test('summary omits literal addresses and unrecognized raw errors', () {
    for (final input in [
      'https://192.0.2.16:8443/',
      'https://192.0.2.16./',
      'https://[2001:db8::16]/',
      'https://192.0.2.16.example.com/private',
      'https://host-192-0-2-16.example.com/',
      'https://192.16/',
      'https://3221226000/',
      'https://0xc0000210/',
      'https://name:private@example.com/',
    ]) {
      final snapshot = Snapshot.fromJson({
        ..._snapshot('first', durationMs: 140).toJson(),
        'url': input,
        'status': 'failed',
        'statusCode': null,
        'durationMs': null,
        'error': 'private',
      });
      final text = reports.buildSummary([snapshot], chinese: true);
      expect(text, contains('失败'));
      expect(text, contains('HTTP 状态码 未采集 · 响应头耗时 未采集'));
      expect(text, isNot(contains('https://')));
      expect(text, isNot(contains('private')));
    }
  });

  test(
    'JSON comparison includes full observations and derived changes',
    () async {
      final before = _snapshot('first', durationMs: 140);
      final after = _snapshot('second', durationMs: 90);
      final body = utf8.decode(await reports.buildJson([before, after]));
      final exported = jsonDecode(body) as Map<String, dynamic>;
      expect(exported['schemaVersion'], 1);
      expect(exported['kind'], 'comparison');
      expect(exported['timingDefinition'], 'request_start_to_response_headers');
      expect((exported['snapshots'] as List).first, before.toJson());
      expect((exported['snapshots'] as List).last, after.toJson());
      expect(
        exported['changes'],
        contains(
          equals({
            'group': 'http',
            'field': 'durationMs',
            'kind': 'changed',
            'before': '140',
            'after': '90',
          }),
        ),
      );
      expect(body, isNot(contains('sample-secret')));
      expect(body, isNot(contains('private-value')));
    },
  );

  test('partial comparisons retain unavailable values for export', () async {
    final before = _snapshot('first', durationMs: 140);
    final after = Snapshot.fromJson({
      ..._snapshot('second', durationMs: 90).toJson(),
      'status': 'partial',
      'dnsObserved': false,
      'ipv4': <String>[],
      'ipv6': <String>[],
    });
    final pair = [before, after];
    final json = jsonDecode(utf8.decode(await reports.buildJson(pair)));
    final changes = (json['changes'] as List).cast<Map<String, dynamic>>();
    final dns = changes.where((item) => item['group'] == 'dns');
    expect(dns, hasLength(2));
    expect(dns.map((item) => item['kind']), everyElement('unavailable'));
    expect(dns.map((item) => item['before']), contains('192.0.2.16'));
    expect(dns.map((item) => item['after']), everyElement(isNull));
    final pdf = await reports.buildPdf(pair, chinese: false);
    expect(latin1.decode(pdf), startsWith('%PDF-'));
  });

  test('embedded Chinese font supports paginated comparison PDFs', () async {
    final saved = _snapshot('first', durationMs: 140, longHeader: true);
    final newer = _snapshot('second', durationMs: 90, longHeader: true);
    final bytes = await reports.buildPdf([saved, newer], chinese: true);
    final pdf = latin1.decode(bytes);
    expect(pdf, startsWith('%PDF-'));
    expect(pdf, contains('/FontFile2'));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf).length, greaterThan(1));
  });
}

Snapshot _snapshot(
  String id, {
  required int durationMs,
  bool longHeader = false,
}) {
  final endpoint = Endpoint.parse('https://example.com/?secret=sample-secret');
  final finalEndpoint = Endpoint.parse(
    'https://www.example.com/status?token=private-value',
  );
  final responseHeaders = {
    'cache-control': ['max-age=300', 'public'],
    'content-security-policy': [
      if (longHeader)
        List.filled(240, 'https://cdn.example.com/allowed').join(' ')
      else
        "default-src 'self'",
    ],
  };
  return Snapshot(
    id: id,
    key: endpoint.key,
    url: endpoint.url,
    host: endpoint.host,
    hasQuery: endpoint.hasQuery,
    detectedAt: DateTime.utc(2026, 12, id == 'first' ? 4 : 5, 10),
    status: 'completed',
    error: null,
    statusCode: 200,
    durationMs: durationMs,
    finalUrl: finalEndpoint.url,
    ipv4: const ['192.0.2.16'],
    ipv6: const ['2001:db8::16'],
    dnsObserved: true,
    hops: [
      Hop(
        url: endpoint.url,
        statusCode: 301,
        durationMs: 32,
        location: finalEndpoint.url,
        headers: const {
          'cache-control': ['no-cache'],
        },
      ),
      Hop(
        url: finalEndpoint.url,
        statusCode: 200,
        durationMs: durationMs,
        location: null,
        headers: responseHeaders,
      ),
    ],
    certificates: [
      CertificateInfo(
        host: endpoint.host,
        issuer: '示例签发机构',
        expiresAt: DateTime.utc(2027, 1, 1),
      ),
    ],
    headers: responseHeaders,
  );
}
