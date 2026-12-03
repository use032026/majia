import 'dart:math';

import 'package:s86_market/s86_market.dart';

/// In-process identity and funding service for the standalone example.
final class S86HostFundingFixture
    implements S86FundingRequest, S86FundingUpload {
  static const session = S86Session(
    token: 'fixture-v6',
    userId: 'fixture-v6-user',
    accountId: '860006',
    accountType: 0,
    platform: 'GTS2',
  );

  static const checkoutHost = 'funding-fixture.invalid';
  static const _api = '/violet/api';
  static const _user = '$_api/user';
  static const _finance = '$_api/finance';
  static const _channelId = 'fixture-usd-checkout';
  static const _identityId = 'fixture-passport';
  static const _accountCurrency = 'USD';
  static const _deposit = 'DEPOSIT';
  static const _withdrawal = 'WITHDRAWAL';
  static const _withdrawalMaximumCents = 100000;
  static const _recipients = [
    {
      'id': 'fixture-bank-cny',
      'name': '模拟人民币银行卡',
      'bank_name': '模拟银行',
      'card_number': '0000000000000006',
      'currency': 'CNY',
      'enable': true,
      'status': 1,
      'is_default': true,
    },
    {
      'id': 'fixture-bank-usd',
      'name': '模拟美元银行卡',
      'bank_name': '模拟银行',
      'card_number': '0000000000000007',
      'currency': 'USD',
      'enable': true,
      'status': 1,
      'is_default': false,
    },
  ];

  final _orders = <_FundingOrder>[];
  final _awaitingCheckout = <String, _FundingOrder>{};
  final _uploadedImages = <String>{};
  final _random = Random.secure();
  int _identityStatus = 0;
  int _sequence = 0;

  @override
  Future<Map<String, Object?>> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    required S86Session session,
  }) async {
    _verifySession(session);
    final request = body ?? query ?? const <String, Object?>{};
    return switch ((method, path)) {
      ('GET', '$_user/info') => {
        'id': session.userId,
        'user_id': session.userId,
        'identity_status': _identityStatus,
        'currency': _accountCurrency,
      },
      ('GET', '$_user/get/verification_status') => {
        'identity_status': _identityStatus,
        'deposit': _verification(_deposit),
        'withdrawal': _verification(_withdrawal),
      },
      ('GET', '$_user/identity_document/types') => {
        'document_types': ['PASSPORT'],
      },
      ('GET', '$_user/get/identity_document/list') => {
        'identity_documents': [
          if (_identityStatus != 0)
            {
              'id': _identityId,
              'type': 'PASSPORT',
              'status': _identityStatus - 1,
            },
        ],
      },
      ('POST', '$_user/identity_document/check_match') => _checkIdentityMatch(
        request,
      ),
      ('POST', '$_user/submit/identity_document') => _submitIdentity(request),
      ('POST', '$_user/kyc/funding/prepare') => _prepare(request),
      ('GET', '$_finance/get/pay_channel/list') => {
        'pay_channels': [
          {
            'id': _channelId,
            'name': '模拟美元收银台',
            'currency': _accountCurrency,
            'min_amount': '0.01',
            'max_amount': '1000.00',
            'customized_status': true,
            'pay_channel_amount': [
              {'amount': '25.00'},
              {'amount': '100.00'},
            ],
          },
        ],
      },
      ('GET', '$_finance/get/deposit_quote') => _depositQuote(request),
      ('GET', '$_finance/get/payment_address') => _beginCheckout(request),
      ('GET', '$_finance/get/withdrawal_types') => _withdrawalTypes(request),
      ('GET', '$_user/get/bank_card/list') => {'bank_cards': _recipients},
      ('POST', '$_finance/get/reverse_calc') => _withdrawalQuote(request),
      ('POST', '$_finance/add/withdrawal') => _submitWithdrawal(request),
      ('GET', '$_api/transaction/accounts/fundflow') => _fundflows(request),
      _ => throw const S86FundingApiException('本地资金夹具不支持此请求。'),
    };
  }

  @override
  Future<String> uploadIdentityImage(
    S86Session session,
    List<int> bytes, {
    required String fileName,
    String? mime,
    bool Function()? isCurrent,
  }) async {
    _verifySession(session);
    if (isCurrent?.call() == false) throw const S86SessionExpired();
    if (bytes.isEmpty || fileName.trim().isEmpty) {
      throw const S86FundingApiException('模拟证件图片为空。');
    }
    final reference = Uri.https(
      checkoutHost,
      '/identity-fixture/${_newOpaqueValue()}',
    ).toString();
    _uploadedImages.add(reference);
    return reference;
  }

  void approveIdentity() {
    if (_identityStatus == 1) _identityStatus = 2;
  }

  /// Simulates one provider settlement after the host has verified the return.
  void confirmCheckout(Uri uri) {
    final state = _checkoutState(uri, '/complete');
    if (state == null) return;
    _awaitingCheckout.remove(state)?.status = 'SUCCESS';
  }

  /// Simulates a settlement for the most recent pending withdrawal.
  void settleWithdrawal() {
    final pending = _orders.reversed
        .where(
          (order) => order.type == _withdrawal && order.status == 'PENDING',
        )
        .firstOrNull;
    pending?.status = 'SUCCESS';
  }

  static Uri? checkoutReturn(Uri checkout) {
    final state = _checkoutState(checkout, '/checkout');
    return state == null
        ? null
        : Uri.https(checkoutHost, '/complete', {'state': state});
  }

  static String? _checkoutState(Uri uri, String path) {
    final state = uri.queryParametersAll['state'];
    if (uri.scheme != 'https' ||
        uri.host != checkoutHost ||
        uri.port != 443 ||
        uri.authority.contains('@') ||
        uri.hasFragment ||
        uri.path != path ||
        uri.queryParametersAll.length != 1 ||
        state == null ||
        state.length != 1 ||
        state.single.isEmpty) {
      return null;
    }
    return state.single;
  }

  static void _verifySession(S86Session candidate) {
    if (candidate.token != session.token ||
        candidate.userId != session.userId ||
        candidate.accountId != session.accountId ||
        candidate.accountType != session.accountType ||
        candidate.platform != session.platform) {
      throw const S86SessionExpired();
    }
  }

  Map<String, Object?> _verification(String operation) => {
    'operation': operation,
    'entry': {
      'allowed': _identityStatus == 2,
      'reason': switch (_identityStatus) {
        0 => 'ACTION_REQUIRED',
        1 => 'IN_REVIEW',
        _ => '',
      },
      'verifications': [if (_identityStatus < 2) 'document_verify'],
    },
    'funds_password_input_required': false,
  };

  static Map<String, Object?> _checkIdentityMatch(
    Map<String, Object?> request,
  ) {
    if (_text(request['id_number']).isEmpty) {
      throw const S86FundingApiException('模拟证件号码为空。');
    }
    return {'number_changed': false};
  }

  Map<String, Object?> _submitIdentity(Map<String, Object?> request) {
    final image = _text(request['front_picture']);
    final expiry = int.tryParse(_text(request['valid_date']));
    if (_identityStatus != 0 ||
        _text(request['type']) != 'PASSPORT' ||
        _text(request['name']).isEmpty ||
        _text(request['id_number']).isEmpty ||
        _text(request['back_picture']).isNotEmpty ||
        request['valid_long_term'] == true ||
        expiry == null ||
        expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 ||
        !_uploadedImages.remove(image)) {
      throw const S86FundingApiException('请使用完整的模拟护照资料。');
    }
    _uploadedImages.clear();
    _identityStatus = 1;
    return {'id': _identityId};
  }

  Map<String, Object?> _prepare(Map<String, Object?> request) {
    final operation = _text(request['operation']);
    if (operation == _withdrawal) {
      if (request['payout_type'] != 'BANK_CARD') {
        throw const S86FundingApiException('请选择模拟银行卡。');
      }
      _recipient(request['bank_card_id']);
    } else if (operation != _deposit) {
      throw const S86FundingApiException('本地夹具不支持该资金操作。');
    }
    return _verification(operation);
  }

  Map<String, Object?> _depositQuote(Map<String, Object?> request) {
    if (request['pay_channel_id'] != _channelId ||
        _text(request['account']) != session.accountId ||
        request['account_platform'] != session.platform) {
      throw const S86FundingApiException('模拟入金渠道或账户无效。');
    }
    final cents = _cents(request['amount']);
    if (cents > 100000) {
      throw const S86FundingApiException('模拟入金金额超过上限。');
    }
    final amount = _money(cents);
    return {
      'credited_amount': amount,
      'credited_currency': _accountCurrency,
      'payment_amount': amount,
      'payment_currency': _accountCurrency,
      'can_submit': true,
    };
  }

  Map<String, Object?> _beginCheckout(Map<String, Object?> request) {
    _requireApprovedIdentity();
    if (request['currency'] != _accountCurrency) {
      throw const S86FundingApiException('模拟入金币种无效。');
    }
    final quote = _depositQuote(request);
    final order = _addOrder(_deposit, _text(quote['credited_amount']));
    final state = _newOpaqueValue();
    _awaitingCheckout[state] = order;
    return {
      'order_id': order.id,
      'pay_url': Uri.https(checkoutHost, '/checkout', {
        'state': state,
      }).toString(),
      'return_url': Uri.https(checkoutHost, '/complete', {
        'state': state,
      }).toString(),
    };
  }

  static Map<String, Object?> _withdrawalTypes(Map<String, Object?> request) {
    if (request['account_currency'] != _accountCurrency) {
      throw const S86FundingApiException('模拟出金账户币种无效。');
    }
    return {
      'types': [
        {'type': 'BankCard', 'in_service_hours': true},
      ],
      'templates': [
        for (final currency in ['CNY', _accountCurrency])
          {
            'type': 'BankCard',
            'account_currency': _accountCurrency,
            'draw_currency': currency,
            'min_amount': '1.00',
            'max_amount': _money(_withdrawalMaximumCents),
            'customized_status': true,
            'min_customized_amount': '1.00',
            'amount_details': [
              {'target_currency_amount': '25', 'is_default': true},
            ],
          },
      ],
      'service_hours': <String, Object?>{},
    };
  }

  static Map<String, Object?> _withdrawalQuote(Map<String, Object?> request) {
    final currency = _text(request['draw_currency']);
    if (request['account_currency'] != _accountCurrency ||
        !['CNY', _accountCurrency].contains(currency)) {
      throw const S86FundingApiException('模拟出金币种无效。');
    }
    final target = _cents(request['target_currency_amount']);
    if (target < 100 ||
        target > _withdrawalMaximumCents ||
        (currency == 'CNY' && target % 100 != 0)) {
      throw const S86FundingApiException('模拟出金金额无效。');
    }
    final rate = currency == _accountCurrency ? 1 : 7;
    final source = (target + rate - 1) ~/ rate;
    return {
      'target_currency_amount': _money(target),
      'draw_currency': currency,
      'withdraw_amount': _money(source),
      'account_currency': _accountCurrency,
      'exchange_rate': rate.toString(),
      'fee': '0.00',
    };
  }

  Map<String, Object?> _submitWithdrawal(Map<String, Object?> request) {
    _requireApprovedIdentity();
    final recipient = _recipient(request['id']);
    if (request['type'] != 'BankCard' ||
        request['account'] != recipient['card_number'] ||
        _text(request['with_account']) != session.accountId ||
        request['with_account_platform'] != session.platform) {
      throw const S86FundingApiException('模拟出金银行卡或账户无效。');
    }
    final quote = _withdrawalQuote({
      'target_currency_amount': request['target_currency_amount'],
      'account_currency': _accountCurrency,
      'draw_currency': recipient['currency'],
    });
    final amount = _cents(request['amount']);
    if (_money(amount) != quote['withdraw_amount']) {
      throw const S86FundingApiException('模拟出金金额与报价不一致。');
    }
    return {'order_id': _addOrder(_withdrawal, _money(amount)).id};
  }

  static Map<String, Object?> _recipient(Object? id) {
    for (final recipient in _recipients) {
      if (recipient['id'] == id) return recipient;
    }
    throw const S86FundingApiException('模拟银行卡不可用。');
  }

  void _requireApprovedIdentity() {
    if (_identityStatus != 2) {
      throw const S86FundingApiException('请先完成模拟身份审核。');
    }
  }

  _FundingOrder _addOrder(String type, String amount) {
    final order = _FundingOrder('fixture-order-${++_sequence}', type, amount);
    _orders.add(order);
    return order;
  }

  Map<String, Object?> _fundflows(Map<String, Object?> request) {
    if (_text(request['account_id']) != session.accountId ||
        _text(request['account_type']) != session.accountType.toString()) {
      throw const S86FundingApiException('模拟资金流水账户无效。');
    }
    final offset = int.tryParse(_text(request['offset'] ?? 0));
    final limit = int.tryParse(_text(request['limit'] ?? 20));
    if (offset == null || offset < 0 || limit == null || limit < 1) {
      throw const S86FundingApiException('模拟资金流水分页无效。');
    }
    final type = _text(request['type']);
    final orders = _orders.reversed.where(
      (order) => type.isEmpty || type == order.type,
    );
    return {
      'count': orders.length,
      'fundflows': [
        for (final order in orders.skip(offset).take(limit))
          {
            'order_id': order.id,
            'type': order.type,
            'status': order.status,
            'amount': order.amount,
            'currency': _accountCurrency,
            'account_id': session.accountId,
            'account_type': session.accountType,
            'account_platform': session.platform,
          },
      ],
    };
  }

  static int _cents(Object? value) {
    final match = RegExp(
      r'^(\d{1,7})(?:\.(\d{1,2}))?$',
    ).firstMatch(_text(value));
    if (match != null) {
      final amount =
          int.parse(match.group(1)!) * 100 +
          int.parse((match.group(2) ?? '').padRight(2, '0'));
      if (amount > 0) return amount;
    }
    throw const S86FundingApiException('请输入有效的模拟金额。');
  }

  static String _money(int cents) =>
      '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

  static String _text(Object? value) => value?.toString().trim() ?? '';

  String _newOpaqueValue() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

final class _FundingOrder {
  _FundingOrder(this.id, this.type, this.amount);

  final String id;
  final String type;
  final String amount;
  String status = 'PENDING';
}
