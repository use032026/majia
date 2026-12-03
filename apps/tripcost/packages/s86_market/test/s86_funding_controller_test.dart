import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/s86_market.dart';

void main() {
  test(
    'unknown deposit outcome prevents a second write after reopen',
    () async {
      final journal = _MemoryJournal();
      final transport = _DepositService();
      final owner = ValueNotifier(true);
      final first = _controller(transport, journal, owner);
      await first.load();
      await first.loadMethods(S86FundingOperation.deposit);
      await first.requestQuote(S86FundingOperation.deposit, '1', '100');
      final quote = first.quote!;
      expect(await first.requiresFundsPassword(quote), false);
      await first.submitQuote(quote);
      expect(first.result, S86FundingResult.unknown);
      expect(first.pending?.operation, S86FundingOperation.deposit);
      expect(transport.writes, 1);
      first.dispose();

      final reopened = _controller(transport, journal, owner);
      await reopened.load();
      await reopened.recheck();
      await reopened.loadMethods(S86FundingOperation.deposit);
      await reopened.requestQuote(S86FundingOperation.deposit, '1', '100');
      expect(reopened.result, S86FundingResult.unknown);
      expect(reopened.canSubmit, false);
      expect(reopened.quote, isNull);
      expect(transport.writes, 1);
      reopened.dispose();
      owner.dispose();
    },
  );

  test(
    'a confirmed payment on the next ledger page clears its reservation',
    () async {
      final journal = _MemoryJournal()
        ..pending = const S86FundingPending(
          S86FundingOperation.deposit,
          reference: 'deposit-123',
        );
      final transport = _DepositService();
      final owner = ValueNotifier(true);
      final controller = _controller(transport, journal, owner);
      await controller.load();
      await controller.recheck();
      expect(transport.ledgerOffsets, [0, 20]);
      expect(controller.result, S86FundingResult.completed);
      expect(controller.lastReference, 'deposit-123');
      expect(await journal.read(), isNull);
      controller.dispose();
      owner.dispose();
    },
  );

  test('signed-in scope is rechecked immediately before dispatch', () async {
    final owner = ValueNotifier(true);
    final journal = _MemoryJournal()..onReserve = () => owner.value = false;
    final transport = _DepositService();
    final controller = _controller(transport, journal, owner);
    await controller.load();
    await controller.loadMethods(S86FundingOperation.deposit);
    await controller.requestQuote(S86FundingOperation.deposit, '1', '100');
    final quote = controller.quote!;
    expect(await controller.requiresFundsPassword(quote), false);
    await controller.submitQuote(quote);
    expect(transport.writes, 0);
    expect(await journal.read(), isNull);
    controller.dispose();
    owner.dispose();
  });

  test('checkout policy rejects lookalike origins and extra callback keys', () {
    final policy = _policy();
    final checkout = policy.checkout(
      'https://checkout.invalid/pay?state=0123456789abcdef',
    )!;
    Uri callback(String query) =>
        Uri.parse('https://checkout.invalid/complete?$query');
    expect(
      policy.matchesReturn(checkout, callback('state=0123456789abcdef')),
      true,
    );
    expect(
      policy.matchesReturn(
        checkout,
        callback('state=0123456789abcdef&status=success'),
      ),
      false,
    );
    expect(
      policy.matchesReturn(
        checkout,
        Uri.parse(
          'https://checkout.invalid.evil.invalid/complete?state=0123456789abcdef',
        ),
      ),
      false,
    );
    expect(policy.checkout('https://arbitrary@checkout.invalid/pay'), isNull);
  });
}

S86FundingCheckoutPolicy _policy() => S86FundingCheckoutPolicy(
  checkoutOrigin: Uri.parse('https://checkout.invalid'),
  returnAddress: Uri.parse('https://checkout.invalid/complete'),
);

S86FundingController _controller(
  _DepositService transport,
  _MemoryJournal journal,
  ValueNotifier<bool> owner,
) => S86FundingController(
  api: S86FundingApi(transport),
  session: const S86Session(
    token: 'fixture',
    userId: '4',
    accountId: '5',
    accountType: 0,
    platform: 'GTS2',
  ),
  accountCurrency: 'USD',
  journal: journal,
  checkoutPolicy: _policy(),
  validity: owner,
  isCurrent: () => owner.value,
  onExpired: () => owner.value = false,
);

final class _MemoryJournal implements S86FundingJournal {
  S86FundingPending? pending;
  VoidCallback? onReserve;

  @override
  Future<S86FundingPending?> read() async => pending;

  @override
  Future<bool> reserve(S86FundingPending value) async {
    if (pending != null) return false;
    pending = value;
    onReserve?.call();
    return true;
  }

  @override
  Future<void> attachReference(String reference) async {
    pending = S86FundingPending(pending!.operation, reference: reference);
  }

  @override
  Future<void> clear() async => pending = null;
}

final class _DepositService implements S86FundingRequest {
  int writes = 0;
  final ledgerOffsets = <int>[];

  static const _allow = {
    'operation': 'DEPOSIT',
    'entry': {'allowed': true},
  };

  @override
  Future<Object?> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    required S86Session session,
  }) async {
    switch (path) {
      case '/violet/api/user/info':
        return {'user_id': 4, 'identity_status': 2};
      case '/violet/api/user/get/identity_document/list':
        return {'identity_documents': <Object?>[]};
      case '/violet/api/user/get/verification_status':
        return {'deposit': _allow};
      case '/violet/api/user/kyc/funding/prepare':
        return _allow;
      case '/violet/api/finance/get/pay_channel/list':
        return {
          'pay_channels': [
            {
              'id': 1,
              'name': 'Test',
              'currency': 'USD',
              'min_amount': '1',
              'max_amount': '500',
              'customized_status': true,
            },
          ],
        };
      case '/violet/api/finance/get/deposit_quote':
        return {
          'can_submit': true,
          'credited_amount': '100',
          'credited_currency': 'USD',
          'payment_currency': 'USD',
        };
      case '/violet/api/finance/get/payment_address':
        writes++;
        throw const S86FundingApiException('Timeout', outcomeUnknown: true);
      case '/violet/api/transaction/accounts/fundflow':
        expect(query?['account_id'], '5');
        expect(query?['account_type'], '0');
        final offset = int.parse(query!['offset']!);
        ledgerOffsets.add(offset);
        return {
          'count': 21,
          'fundflows': offset == 0
              ? [
                  for (var i = 0; i < 20; i++)
                    {
                      'order_id': 'unrelated-$i',
                      'type': 'DEPOSIT',
                      'status': 'SUCCESS',
                    },
                ]
              : [
                  {
                    'order_id': 'deposit-123',
                    'type': 'DEPOSIT',
                    'status': 'SUCCESS',
                    'account_id': 5,
                    'account_type': 0,
                    'account_platform': 'GTS2',
                  },
                ],
        };
    }
    throw StateError('Unexpected test request');
  }
}
