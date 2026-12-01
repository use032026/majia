import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:s86_market/src/account/s86_account_api.dart';
import 'package:s86_market/src/account/s86_account_data.dart';

const _login = '/proxy/violet/api/account/login';
const _logout = '/proxy/violet/api/user/logout';
const _accounts = '/proxy/violet/api/transaction/accounts';
const _positionList = '/proxy/violet/api/transaction/orders/position/list';
const _historyList = '/proxy/violet/api/transaction/orders/history/list';
const _session = S86Session(
  token: 'customer-fixture-token',
  userId: 'customer-fixture',
  accountId: '10000000000000001',
  accountType: 0,
  platform: 'GTS2',
);
const _current = {
  'id': '10000000000000001',
  'type': 0,
  'platform': 'GTS2',
  'is_current': true,
  'user_id': 'customer-fixture',
  'label': 'Reference Test Account',
};
const _alternate = {
  'id': 2,
  'type': 1,
  'platform': 'GTS2',
  'is_current': false,
  'user_id': 'customer-fixture',
  'name': 'Another Test Account',
  'trading_channel': 'example',
};

http.Response _ok(Object? data) =>
    http.Response(jsonEncode({'code': 0, 'data': data}), 200);

Map<String, Object?> _loginResponse({
  String userId = 'customer-fixture',
  String platform = 'GTS2',
}) => {
  'token': 'customer-fixture-token',
  'user_id': userId,
  'transaction_account': '10000000000000001',
  'transaction_account_type': '0',
  'transaction_platform': platform,
};

S86RestAccountApi _api(Future<http.Response> Function(http.Request) respond) {
  final client = MockClient(respond);
  final api = S86RestAccountApi(
    baseUri: Uri.parse('https://market.example.test:8443/proxy/'),
    packageName: 'internal.s86.fixture',
    deviceId: 'local-demo-install',
    passwordSecret: 'fixture-hmac',
    client: client,
  );
  addTearDown(client.close);
  addTearDown(api.close);
  return api;
}

void main() {
  test(
    'login signs the untouched password and sends each supported identity',
    () async {
      final bodies = <Object?>[];
      final api = _api((request) async {
        expect(request.url.path, _login);
        expect(request.url.port, 8443);
        expect(request.method, 'POST');
        expect(request.followRedirects, isFalse);
        expect(request.headers['authorization'], isNull);
        expect(request.headers['x-request-id'], 'local-demo-install');
        expect(request.headers['x-platform'], 'h5');
        expect(request.headers['x-language'], 'zh-Hans');
        expect(request.headers['x-pkg-name'], 'internal.s86.fixture');
        expect(request.headers['x-client-timezone'], 'Asia/Shanghai');
        bodies.add(jsonDecode(request.body));
        return _ok(_loginResponse());
      });

      const password = ' fixture-password ';
      const common = {
        'password':
            'b1f5ecf01026eb2492f32ffd077596e5da530cdfa2360a9dbc307f5a6ac31022',
        'device_id': 'local-demo-install',
        'app_id': 1,
        'platform': 'h5',
      };
      final result = await api.login(
        const S86Login(
          kind: S86LoginKind.email,
          identifier: ' FIXTURE@example.test ',
          password: password,
        ),
      );
      await api.login(
        const S86Login(
          kind: S86LoginKind.phone,
          identifier: ' 0000000000 ',
          dialingCode: '+86',
          password: password,
        ),
      );
      await api.login(
        const S86Login(
          kind: S86LoginKind.customerNumber,
          identifier: 'fixture-account',
          password: password,
        ),
      );

      expect(result.userId, 'customer-fixture');
      expect(result.token, _session.token);
      expect(result.accountId, _session.accountId);
      expect(result.accountType, 0);
      expect(result.platform, 'GTS2');
      expect(bodies, [
        {...common, 'login_type': 1, 'email': 'fixture@example.test'},
        {
          ...common,
          'login_type': 0,
          'tel': '0000000000',
          'tel_area_code': '+86',
        },
        {...common, 'login_type': 4, 'customer_number': 'fixture-account'},
      ]);
    },
  );

  test('calls only account actions and account-scoped order reads', () async {
    final requests = <String>[];
    final api = _api((request) async {
      final path = request.url.path;
      requests.add('${request.method} $path');
      expect(request.followRedirects, isFalse);
      expect(
        request.headers['authorization'],
        path == _positionList || path == _historyList || path == _logout
            ? 'replacement-fixture-token'
            : _session.token,
      );
      switch (path) {
        case _accounts:
          return _ok({
            'accounts': [
              _current,
              _alternate,
              {'id': 31, 'type': 1, 'platform': 'MT5', 'is_current': false},
            ],
          });
        case '$_accounts/current':
          return _ok(_current);
        case '$_accounts/switch':
          expect(jsonDecode(request.body), {
            'account': _alternate,
            'app_id': 1,
            'platform': 'h5',
            'login_type': 0,
          });
          return _ok({'token': 'replacement-fixture-token'});
        case _positionList:
          expect(request.url.queryParameters, {
            'account_id': '2',
            'account_type': '1',
            'offset': '0',
            'limit': '20',
          });
          return _ok({
            'orders': [
              {
                'position_id': 291,
                'symbol': 'EURUSD',
                'direction': 0,
                'lots': '0.25000',
                'price_pair': {
                  'right': '1.12000',
                  'right_type': 'open_price',
                  'left': '1.12150',
                  'left_type': 'current_price',
                },
                'pnl': '-110.20',
                'open_time': 1800000000,
              },
            ],
            'count': '30',
          });
        case _historyList:
          expect(request.url.queryParameters, isEmpty);
          expect(jsonDecode(request.body), {
            'account_id': '2',
            'account_type': 1,
            'offset': 20,
            'limit': 10,
          });
          return _ok({
            'orders': [
              {
                'order_id': '9223372036854775807',
                'symbol': 'XAUUSD',
                'direction': '1',
                'open_time': '1800000000000',
                'close_time': '1800000300000',
                'price': '2300.00',
              },
            ],
            'count': 21,
          });
        case _logout:
          expect(jsonDecode(request.body), isEmpty);
          return _ok(null);
        default:
          fail('Unexpected route: ${request.method} $path');
      }
    });

    expect((await api.currentAccount(_session)).id, _session.accountId);
    final accounts = await api.listAccounts(_session);
    expect(accounts.map((account) => account.id), [_session.accountId, '2']);
    final replacement = await api.switchAccount(_session, accounts.last);
    expect(replacement.token, 'replacement-fixture-token');
    expect(replacement.userId, _session.userId);
    expect(replacement.matches(accounts.last), isTrue);

    final page = await api.positions(replacement, offset: 0);
    expect(page.count, 30);
    final position = page.orders.single;
    expect(position.id, '291');
    expect(position.direction, 0);
    expect(position.lots, '0.25000');
    expect(position.openPrice, '1.12000');
    expect(position.currentPrice, '1.12150');
    expect(position.profit, '-110.20');
    expect(position.openedAt?.millisecondsSinceEpoch, 1800000000000);
    expect(position.openedAt?.isUtc, isTrue);
    expect(position.closedAt, isNull);

    final historical = await api.history(replacement, offset: 20, limit: 10);
    expect(historical.count, 21);
    expect(historical.orders.single.id, '9223372036854775807');
    expect(historical.orders.single.direction, 1);
    expect(historical.orders.single.closePrice, '2300.00');
    expect(
      historical.orders.single.closedAt?.millisecondsSinceEpoch,
      1800000300000,
    );
    await api.logout(replacement);
    expect(requests, [
      'GET $_accounts/current',
      'GET $_accounts',
      'POST $_accounts/switch',
      'GET $_positionList',
      'POST $_historyList',
      'POST $_logout',
    ]);
  });

  test('MT5 uses the same read-only order endpoints', () async {
    final requests = <String>[];
    final api = _api((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.url.path == _login) {
        return _ok(_loginResponse(platform: 'MT5'));
      }
      return _ok({'orders': [], 'count': 0});
    });
    final session = await api.login(
      const S86Login(
        kind: S86LoginKind.customerNumber,
        identifier: 'fixture-account',
        password: 'fixture-password',
      ),
    );
    expect(session.platform, 'MT5');
    expect((await api.positions(session, offset: 0)).orders, isEmpty);
    expect((await api.history(session, offset: 0)).count, 0);
    expect(requests, [
      'POST $_login',
      'GET $_positionList',
      'POST $_historyList',
    ]);
  });

  test(
    'rejects an anonymous login response and a wrong current identity',
    () async {
      final api = _api((request) async {
        if (request.url.path == _login) {
          return _ok(_loginResponse(userId: 'anonymous'));
        }
        return _ok({..._current, 'user_id': 'wrong-customer'});
      });
      await expectLater(
        api.login(
          const S86Login(
            kind: S86LoginKind.customerNumber,
            identifier: 'fixture-account',
            password: 'fixture-password',
          ),
        ),
        throwsA(isA<S86AccountException>()),
      );
      await expectLater(
        api.currentAccount(_session),
        throwsA(isA<S86SessionExpired>()),
      );
    },
  );

  test('rejects a different account switch response without retry', () async {
    var switches = 0;
    final api = _api((request) async {
      expect(request.url.path, '$_accounts/switch');
      switches++;
      return _ok({
        'token': 'private-fixture-value',
        'transaction_account': 'wrong-account',
      });
    });
    await expectLater(
      api.switchAccount(
        _session,
        const S86Account(
          id: '2',
          type: 1,
          platform: 'GTS2',
          selection: _alternate,
        ),
      ),
      throwsA(
        isA<S86AccountException>().having(
          (error) => error.toString(),
          'message',
          isNot(contains('private-fixture-value')),
        ),
      ),
    );
    expect(switches, 1);
  });

  test(
    'expires authenticated reads without retry and masks raw backend errors',
    () async {
      var requests = 0;
      final api = _api((request) async {
        requests++;
        if (requests == 1) return http.Response('unauthorized', 401);
        if (requests < 5) {
          return http.Response(
            jsonEncode({
              'code': [401, 402, 110016][requests - 2],
            }),
            200,
          );
        }
        return http.Response(
          '{"code":999,"message":"private-fixture-value"}',
          200,
        );
      });

      for (var i = 0; i < 4; i++) {
        await expectLater(
          api.listAccounts(_session),
          throwsA(isA<S86SessionExpired>()),
        );
      }
      await expectLater(
        api.listAccounts(_session),
        throwsA(
          isA<S86AccountException>().having(
            (error) => error.toString(),
            'message',
            isNot(contains('private-fixture-value')),
          ),
        ),
      );
      expect(requests, 5);
    },
  );
}
