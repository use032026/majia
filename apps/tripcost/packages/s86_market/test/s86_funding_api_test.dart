import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:s86_market/src/account/s86_account_data.dart';
import 'package:s86_market/src/funding/s86_funding_api.dart';

const _user = '/proxy/violet/api/user';
const _finance = '/proxy/violet/api/finance';
const _paymentAddress = '$_finance/get/payment_address';
const _withdrawal = '$_finance/add/withdrawal';
const _upload = '/proxy/cape/v1/upload/';
const _session = S86Session(
  token: 'fixture-customer-token',
  userId: 'fixture-customer',
  accountId: '10000000000000001',
  accountType: 0,
  platform: 'GTS2',
);
const _sessionSimulation = S86Session(
  token: 'fixture-customer-token',
  userId: 'fixture-customer',
  accountId: '500001',
  accountType: 1,
  platform: 'GTS2',
);

S86RestFundingRequest _transport(
  Future<http.Response> Function(http.Request request) respond, {
  Duration timeout = const Duration(seconds: 1),
}) {
  final client = MockClient(respond);
  final request = S86RestFundingRequest(
    baseUri: Uri.parse('https://funding.example.test:8443/proxy/'),
    packageName: 'internal.s86.funding.fixture',
    deviceId: 'fixture-install',
    client: client,
    timeout: timeout,
  );
  addTearDown(client.close);
  addTearDown(request.close);
  return request;
}

http.Response _ok([Object? data]) =>
    http.Response(jsonEncode({'code': 0, 'data': data}), 200);

void main() {
  test(
    'identity and funding preparation mirror the donor wire contract',
    () async {
      final sent = <http.Request>[];
      final api = S86FundingApi(
        _transport((request) async {
          sent.add(request);
          expect(request.followRedirects, isFalse);
          expect(request.url.scheme, 'https');
          expect(request.url.port, 8443);
          expect(request.headers['authorization'], _session.token);
          expect(request.headers['x-request-id'], 'fixture-install');
          expect(request.headers['x-platform'], 'h5');
          expect(request.headers['x-pkg-name'], 'internal.s86.funding.fixture');
          expect(request.headers['x-language'], 'zh-Hans');
          expect(request.headers['x-client-timezone'], 'Asia/Shanghai');
          return _ok({'fixture': true});
        }),
      );

      expect(await api.userInfo(_session), {'fixture': true});
      await api.verificationStatus(_session);
      await api.identityDocumentTypes(_session);
      await api.identityDocuments(_session);
      await api.checkIdentityMatch(_session, 'fixture-document');
      const document = {
        'name': 'Fixture Customer',
        'type': 'PASSPORT',
        'id_number': 'fixture-document',
        'front_picture':
            'https://funding.example.test:8443/proxy/cape/v1/upload/fixture',
        'back_picture': '',
      };
      await api.submitIdentity(_session, document);
      await api.submitIdentity(_session, {...document, 'id': 5});
      await api.prepareFundingKyc(_session, operation: 'DEPOSIT');
      await api.prepareFundingKyc(
        _session,
        operation: 'WITHDRAWAL',
        bankCardId: 7,
      );

      expect(sent.map((request) => (request.method, request.url.path)), [
        ('GET', '$_user/info'),
        ('GET', '$_user/get/verification_status'),
        ('GET', '$_user/identity_document/types'),
        ('GET', '$_user/get/identity_document/list'),
        ('POST', '$_user/identity_document/check_match'),
        ('POST', '$_user/submit/identity_document'),
        ('POST', '$_user/update/identity_document'),
        ('POST', '$_user/kyc/funding/prepare'),
        ('POST', '$_user/kyc/funding/prepare'),
      ]);
      expect(jsonDecode(sent[4].body), {'id_number': 'fixture-document'});
      expect(jsonDecode(sent[5].body), document);
      expect(jsonDecode(sent[6].body), {...document, 'id': 5});
      expect(jsonDecode(sent[7].body), {'operation': 'DEPOSIT'});
      expect(jsonDecode(sent[8].body), {
        'operation': 'WITHDRAWAL',
        'payout_type': 'BANK_CARD',
        'bank_card_id': 7,
      });
    },
  );

  test(
    'deposit, linked bank withdrawal, and fundflow stay account-scoped',
    () async {
      final sent = <http.Request>[];
      final api = S86FundingApi(
        _transport((request) async {
          sent.add(request);
          return switch (request.url.path) {
            _paymentAddress => _ok({
              'pay_url': 'https://checkout.example.test',
              'order_id': 'D-33',
            }),
            _withdrawal => _ok({'order_id': 'W-44'}),
            _ => _ok({'fixture': true}),
          };
        }),
      );
      final password = hashS86FundingPassword(
        ' fixture-password ',
        'fixture-hmac',
      );
      expect(
        password,
        'b1f5ecf01026eb2492f32ffd077596e5da530cdfa2360a9dbc307f5a6ac31022',
      );
      await api.depositChannels(_session);
      await api.depositQuote(_session, channelId: '1', amount: '100.25');
      await api.createDeposit(
        _session,
        channelId: '1',
        amount: '100.25',
        currency: 'CNY',
      );
      await api.withdrawalTypes(_session, accountCurrency: 'USD');
      await api.withdrawalQuote(
        _session,
        targetCurrencyAmount: '149',
        accountCurrency: 'USD',
        drawCurrency: 'CNY',
      );
      await api.bankRecipients(_session);
      await api.submitWithdrawal(
        _session,
        recipientId: 7,
        recipientAccount: 'fixture-bank',
        amount: '22',
        targetCurrencyAmount: '149',
        fundsPassword: password,
      );
      await api.fundFlow(
        _session,
        offset: 5,
        limit: 10,
        method: '1',
        createdAfter: 1000,
        createdBefore: 2000,
      );

      expect(sent.map((request) => (request.method, request.url.path)), [
        ('GET', '$_finance/get/pay_channel/list'),
        ('GET', '$_finance/get/deposit_quote'),
        ('GET', _paymentAddress),
        ('GET', '$_finance/get/withdrawal_types'),
        ('POST', '$_finance/get/reverse_calc'),
        ('GET', '$_user/get/bank_card/list'),
        ('POST', _withdrawal),
        ('GET', '/proxy/violet/api/transaction/accounts/fundflow'),
      ]);
      final deposit = {
        'pay_channel_id': '1',
        'amount': '100.25',
        'account': _session.accountId,
        'account_platform': _session.platform,
      };
      expect(sent[1].url.queryParameters, deposit);
      expect(sent[2].url.queryParameters, {...deposit, 'currency': 'CNY'});
      expect(sent[2].headers['cache-control'], 'no-cache, no-store');
      expect(sent[3].url.queryParameters, {'account_currency': 'USD'});
      expect(jsonDecode(sent[4].body), {
        'target_currency_amount': '149',
        'account_currency': 'USD',
        'draw_currency': 'CNY',
      });
      expect(jsonDecode(sent[6].body), {
        'type': 'BankCard',
        'id': 7,
        'account': 'fixture-bank',
        'amount': '22',
        'target_currency_amount': '149',
        'with_account': _session.accountId,
        'with_account_platform': _session.platform,
        'funds_password': password,
      });
      expect(sent[7].url.queryParameters, {
        'account_id': _session.accountId,
        'account_type': '0',
        'offset': '5',
        'limit': '10',
        'type': '1',
        'create_time_start': '1000',
        'create_time_end': '2000',
      });
    },
  );

  test('unknown responses never replay the deposit GET', () async {
    final scenarios = <Future<http.Response> Function()>[
      () async => http.Response(
        '',
        302,
        headers: {'location': 'https://other.example.test'},
      ),
      () async => http.Response('not-json', 200),
      () async => http.Response(
        jsonEncode({'code': 140020, 'message': 'fixture provider content'}),
        200,
      ),
      () async => _ok({'order_id': 'D-private-fixture'}),
      () => Completer<http.Response>().future,
    ];
    for (final respond in scenarios) {
      var sends = 0;
      final api = S86FundingApi(
        _transport((request) {
          sends++;
          expect(request.url.path, _paymentAddress);
          expect(request.followRedirects, isFalse);
          return respond();
        }, timeout: const Duration(milliseconds: 15)),
      );
      await expectLater(
        api.createDeposit(
          _session,
          channelId: '1',
          amount: '100',
          currency: 'USD',
        ),
        throwsA(
          isA<S86FundingApiException>()
              .having((error) => error.outcomeUnknown, 'outcomeUnknown', true)
              .having(
                (error) => error.toString(),
                'sanitized message',
                isNot(contains('fixture')),
              ),
        ),
      );
      expect(sends, 1);
    }
  });

  test('known password rejection and session expiry do not replay', () async {
    var writes = 0;
    final api = S86FundingApi(
      _transport((request) async {
        writes++;
        return request.url.path == _withdrawal
            ? http.Response(
                jsonEncode({
                  'code': 20094,
                  'message': 'fixture password metadata',
                }),
                200,
              )
            : http.Response(jsonEncode({'code': 110016}), 200);
      }),
    );
    await expectLater(
      api.submitWithdrawal(
        _session,
        recipientId: 7,
        recipientAccount: 'fixture-bank',
        amount: '2',
        targetCurrencyAmount: '7',
      ),
      throwsA(
        isA<S86FundingApiException>()
            .having((error) => error.code, 'code', 20094)
            .having((error) => error.outcomeUnknown, 'outcomeUnknown', false)
            .having(
              (error) => error.toString(),
              'sanitized message',
              isNot(contains('fixture')),
            ),
      ),
    );
    expect(writes, 1);
    await expectLater(
      api.verificationStatus(_session),
      throwsA(isA<S86SessionExpired>()),
    );
    expect(writes, 2);
  });

  test(
    'refuses unrelated paths, demo funding and plaintext before transport',
    () async {
      var sends = 0;
      final transport = _transport((_) async {
        sends++;
        return _ok();
      });
      final api = S86FundingApi(transport);
      await expectLater(
        transport.call('GET', '/outside', session: _session),
        throwsA(isA<S86FundingApiException>()),
      );
      await expectLater(
        api.createDeposit(
          _sessionSimulation,
          channelId: '1',
          amount: '100',
          currency: 'USD',
        ),
        throwsA(isA<S86FundingApiException>()),
      );
      await expectLater(
        api.submitWithdrawal(
          _session,
          recipientId: 7,
          recipientAccount: 'fixture-bank',
          amount: '2',
          targetCurrencyAmount: '7',
          fundsPassword: 'not a digest',
        ),
        throwsA(isA<S86FundingApiException>()),
      );
      expect(sends, 0);
      expect(
        () => S86RestFundingRequest(
          baseUri: Uri.parse('http://funding.example.test'),
          packageName: 'fixture.package',
          deviceId: 'fixture-install',
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'upload binds the scoped TUS create and chunk to the same HTTPS path',
    () async {
      final sent = <http.Request>[];
      final api = S86FundingApi(
        _transport((request) async {
          sent.add(request);
          expect(request.headers['authorization'], _session.token);
          expect(request.headers['tus-resumable'], '1.0.0');
          expect(request.followRedirects, isFalse);
          expect(request.method, 'POST');
          expect(request.url.port, 8443);
          if (sent.length == 1) {
            return http.Response(
              '',
              201,
              headers: {'location': 'fixture-upload'},
            );
          }
          return http.Response('', 204, headers: {'upload-offset': '3'});
        }),
      );
      const bits = [0xff, 0xd8, 0xff];
      expect(
        await api.uploadIdentityImage(_session, bits, fileName: 'fixture.jpg'),
        'https://funding.example.test:8443${_upload}fixture-upload',
      );
      expect(sent.map((request) => request.url.path), [
        _upload,
        '${_upload}fixture-upload',
      ]);
      expect(sent.first.headers['upload-length'], '3');
      expect(
        sent.first.headers['upload-metadata'],
        [
          'filename ${base64Encode(utf8.encode('fixture.jpg'))}',
          'filetype ${base64Encode(utf8.encode('image/jpeg'))}',
          'platform ${base64Encode(utf8.encode('h5app'))}',
        ].join(','),
      );
      expect(sent.last.headers['x-http-method-override'], 'PATCH');
      expect(sent.last.headers['upload-offset'], '0');
      expect(sent.last.bodyBytes, bits);
    },
  );

  test(
    'upload rejects unsafe locations and stops after the owner changes',
    () async {
      final cases = [
        (
          location: 'https://other.example.test/cape/v1/upload/upload',
          invalidate: false,
        ),
        (location: '/proxy/other/upload', invalidate: false),
        (location: 'valid-upload', invalidate: true),
      ];
      for (final scenario in cases) {
        var sends = 0;
        var current = true;
        final api = S86FundingApi(
          _transport((_) async {
            sends++;
            if (scenario.invalidate) current = false;
            return http.Response(
              '',
              201,
              headers: {'location': scenario.location},
            );
          }),
        );
        await expectLater(
          api.uploadIdentityImage(
            _session,
            [1, 2, 3],
            fileName: 'fixture.png',
            isCurrent: () => current,
          ),
          throwsA(isA<S86FundingApiException>()),
        );
        expect(sends, 1);
      }
    },
  );
}
