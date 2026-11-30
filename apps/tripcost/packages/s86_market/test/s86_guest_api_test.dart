import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:s86_market/src/guest/s86_guest_api.dart';
import 'package:s86_market/src/market_data.dart';

const _loginPath = '/proxy/violet/api/account/login';
const _quotePath = '/proxy/violet/quotepush/quote';
const _newsPath = '/proxy/violet/api/content/news';
const _ticketPath = '/proxy/violet/quotepush/ws-ticket';

http.Response _ok(Map<String, Object?> data) => http.Response.bytes(
  utf8.encode(jsonEncode({'code': 0, 'data': data})),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Response _login({
  String token = 'fixture-guest',
  String platform = 'GTS2',
}) => _ok({
  'token': token,
  'user_id': 'anonymous',
  'transaction_platform': platform,
});

S86GuestMarketApi _api(
  Future<http.Response> Function(http.Request) respond, {
  String locale = 'zh-CN',
  Duration timeout = const Duration(seconds: 12),
}) {
  final client = MockClient(respond);
  final api = S86GuestMarketApi(
    baseUri: Uri.parse('https://market.example.test:8443/proxy/'),
    packageName: 'test.s86',
    deviceId: 'local-test-install',
    locale: locale,
    timeout: timeout,
    client: client,
  );
  addTearDown(client.close);
  addTearDown(api.close);
  return api;
}

void main() {
  test(
    'catalog and news share one anonymous login and keep wire fields',
    () async {
      final loginResponse = Completer<http.Response>();
      final loginStarted = Completer<void>();
      final loginRequests = <http.Request>[];
      final api = _api((request) async {
        expect(request.followRedirects, isFalse);
        expect(request.headers, containsPair('x-language', 'zh-Hans'));
        expect(
          request.headers,
          containsPair('x-request-id', 'local-test-install'),
        );
        expect(request.headers, containsPair('x-platform', 'h5'));
        expect(request.headers, containsPair('x-pkg-name', 'test.s86'));
        expect(
          request.headers,
          containsPair('x-client-timezone', 'Asia/Shanghai'),
        );
        if (request.url.path == _loginPath) {
          loginRequests.add(request);
          if (!loginStarted.isCompleted) loginStarted.complete();
          expect(request.method, 'POST');
          expect(request.headers['authorization'], isNull);
          expect(jsonDecode(request.body), {
            'device_id': 'local-test-install',
            'app_id': 1,
            'platform': 'h5',
          });
          return loginResponse.future;
        }
        expect(request.method, 'GET');
        expect(request.headers, containsPair('authorization', 'fixture-guest'));
        if (request.url.path == '$_quotePath/symbols') {
          expect(request.url.queryParameters, {
            'platform': 'gts2',
            'category': 'all',
            'limit': '20',
            'cursor': 'opaque /+=',
          });
          return _ok({
            'symbols': [
              {'symbol': 'EURUSD', 'displayName': '欧元 / 美元', 'digits': '5'},
              {'symbol': 'USDJPY', 'digits': -1},
              {'name': 'missing symbol'},
            ],
            'nextCursor': 'page +2',
          });
        }
        expect(request.url.path, '$_newsPath/list');
        expect(request.url.queryParameters, {
          'offset': '0',
          'limit': '20',
          'lang': 'zh-CN',
        });
        return _ok({
          'list': [
            {'id': 8, 'title': '市场资讯', 'publish_time': '1800000000'},
          ],
          'count': 1,
        });
      });

      final catalog = api.fetchCatalog(cursor: 'opaque /+=');
      final news = api.fetchNews();
      await loginStarted.future;
      loginResponse.complete(_login());

      final page = await catalog;
      expect(page.nextCursor, 'page +2');
      expect(page.instruments.map((item) => item.symbol), ['EURUSD', 'USDJPY']);
      expect(page.instruments.map((item) => item.name), ['欧元 / 美元', 'USDJPY']);
      expect(page.instruments.map((item) => item.priceDigits), [5, 3]);
      final article = (await news).single;
      expect(article.id, '8');
      expect(article.title, '市场资讯');
      expect(article.publishedAt?.millisecondsSinceEpoch, 1800000000000);
      expect(loginRequests, hasLength(1));
    },
  );

  test(
    'reads reference snapshots in bounded batches and omits rejects',
    () async {
      final batches = <List<String>>[];
      final api = _api((request) async {
        if (request.url.path == _loginPath) return _login();
        expect(request.url.path, '$_quotePath/snapshot');
        final query = request.url.queryParameters;
        expect(query['accountMode'], 'reference');
        expect(query['include'], 'points');
        expect(query['pointsLimit'], '24');
        final symbols = query['symbols']!.split(',');
        batches.add(symbols);
        return _ok({
          'items': [
            if (symbols.contains('S0'))
              {
                'meta': {'symbol': 'S0'},
                'snapshot': {'price': '1.086', 'prevClose': '1.08'},
              },
            if (symbols.contains('S1')) {'symbol': 'S1', 'price': 0.0},
            if (symbols.contains('S40')) {'symbol': 'S40', 'price': 4.2},
            {'symbol': 'UNREQUESTED', 'price': 1.5},
          ],
          'rejected': [
            {'symbol': 'S1', 'code': 'SYMBOL_NOT_VISIBLE'},
          ],
        });
      });

      final result = await api.fetchQuotes([
        ...List.generate(41, (i) => 'S$i'),
        'S0',
      ]);
      expect(batches.map((symbols) => symbols.length), [40, 1]);
      expect(result.keys, ['S0', 'S40']);
      expect(result['S0']?.price, 1.086);
      expect(result['S0']?.previousClose, 1.08);
      expect(result['S40']?.price, 4.2);
    },
  );

  test(
    'validates GTS2 candle identity and parses chronological UTC OHLC',
    () async {
      final periods = <String>[];
      final api = _api((request) async {
        if (request.url.path == _loginPath) return _login();
        expect(request.url.path, '$_quotePath/klines');
        final query = request.url.queryParameters;
        expect(query['symbol'], 'EURUSD');
        expect(query['limit'], '300');
        final period = query['period']!;
        periods.add(period);
        return _ok({
          'symbol': 'EURUSD',
          'period': period == 'D1' ? 'M5' : period,
          'klines': [
            {'t': 1800000300000, 'o': '2', 'h': '4', 'l': '1', 'c': '3'},
            {'t': 1800000000000, 'o': 1, 'h': 3, 'l': 0.5, 'c': 2},
            {'t': '1800000000000', 'o': 1, 'h': 3, 'l': 0.5, 'c': '2.5'},
            {'t': 1800000000000, 'o': 1, 'h': 0.5, 'l': 0.3, 'c': 2},
          ],
        });
      });

      final candles = await api.fetchCandles(
        'EURUSD',
        MarketPeriod.fiveMinutes,
      );
      expect(candles.map((bar) => bar.close), [2.5, 3]);
      expect(candles.first.time.isUtc, isTrue);
      expect(candles.first.time.millisecondsSinceEpoch, 1800000000000);
      expect(
        await api.fetchCandles('EURUSD', MarketPeriod.oneHour),
        hasLength(2),
      );
      await expectLater(
        api.fetchCandles('EURUSD', MarketPeriod.oneDay),
        throwsA(isA<S86GuestApiException>()),
      );
      expect(periods, ['M5', 'H1', 'D1']);
    },
  );

  test('reauthenticates once and hides raw server error details', () async {
    var logins = 0;
    final authorizations = <String?>[];
    final api = _api((request) async {
      if (request.url.path == _loginPath) {
        return _login(token: 'fixture-${++logins}');
      }
      authorizations.add(request.headers['authorization']);
      if (authorizations.length == 1) {
        return http.Response('{"code":"401","message":"private detail"}', 200);
      }
      return http.Response('{"code":401,"message":"private detail"}', 401);
    });
    await expectLater(
      api.fetchCatalog(),
      throwsA(
        isA<S86GuestApiException>().having(
          (error) => error.message,
          'message',
          '游客会话已失效，请重试',
        ),
      ),
    );
    expect(logins, 2);
    expect(authorizations, ['fixture-1', 'fixture-2']);
  });

  test(
    'rejects a different trading platform before reading the market',
    () async {
      final requests = <String>[];
      final api = _api((request) async {
        requests.add(request.url.path);
        return _login(platform: 'MT5');
      });
      await expectLater(
        api.fetchCatalog(),
        throwsA(isA<S86GuestApiException>()),
      );
      expect(requests, [_loginPath]);
    },
  );

  test(
    'renders article content as readable text without active elements',
    () async {
      final api = _api((request) async {
        if (request.url.path == _loginPath) return _login();
        expect(request.url.path, '$_newsPath/8');
        expect(request.url.queryParameters, {'lang': 'zh-Hant'});
        expect(request.headers['x-language'], 'zh-Hant');
        return _ok({
          'title': '市場情報',
          'summary': '<p>市場 &amp; 報價</p>',
          'content':
              '<p>首段 <b>加粗</b></p><script>hidden()</script>'
              '<p>次段<br>換行</p><iframe>secret</iframe>',
          'publish_time': 1800000000000,
        });
      }, locale: 'zh-TW');

      final article = await api.fetchNewsDetail('8');
      expect(article.summary, '市場 & 報價');
      expect(article.content, '首段 加粗\n次段\n換行');
      expect(article.publishedAt?.microsecondsSinceEpoch, 1800000000000000);
      await expectLater(
        api.fetchNewsDetail('../8'),
        throwsA(isA<S86GuestApiException>()),
      );
    },
  );

  test(
    'constructs a same-environment WSS URL and rejects another origin',
    () async {
      var tickets = 0;
      final api = _api((request) async {
        if (request.url.path == _loginPath) return _login();
        expect(request.url.path, _ticketPath);
        expect(request.method, 'POST');
        expect(jsonDecode(request.body), isEmpty);
        return _ok({
          'ticket': 'fixture short-lived ticket',
          'wsPath': ++tickets == 1
              ? '/violet/quotepush/ws?transport=debug'
              : 'wss://different.example.test:8443/violet/quotepush/ws',
        });
      });

      final url = await api.createQuoteTicket();
      expect(url.scheme, 'wss');
      expect(url.host, 'market.example.test');
      expect(url.port, 8443);
      expect(url.path, '/proxy/violet/quotepush/ws');
      expect(url.queryParameters, {
        'transport': 'debug',
        'ticket': 'fixture short-lived ticket',
      });
      await expectLater(
        api.createQuoteTicket(),
        throwsA(isA<S86GuestApiException>()),
      );
    },
  );

  test('bounds a timed out login and allows the next attempt', () async {
    final pending = Completer<http.Response>();
    var logins = 0;
    final api = _api((request) async {
      if (request.url.path != _loginPath) return _ok({'symbols': []});
      if (++logins == 1) return pending.future;
      return _login();
    }, timeout: const Duration(milliseconds: 100));

    await expectLater(
      api.fetchCatalog(),
      throwsA(
        isA<S86GuestApiException>().having(
          (error) => error.message,
          'message',
          '游客行情请求超时',
        ),
      ),
    );
    pending.complete(_login());
    expect((await api.fetchCatalog()).instruments, isEmpty);
    expect(logins, 2);
  });
}
