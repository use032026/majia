import 'package:flutter/foundation.dart';

import '../account/s86_account_data.dart';
import 's86_funding_api.dart';
import 's86_funding_data.dart';

/// One route owns one verified account and never updates a replacement owner.
final class S86FundingController extends ChangeNotifier {
  S86FundingController({
    required this.api,
    required this.session,
    required String accountCurrency,
    required this.journal,
    this.identityJournal,
    required S86FundingCheckoutPolicy checkoutPolicy,
    required this.validity,
    required this.isCurrent,
    required this.onExpired,
  }) : _accountCurrency = accountCurrency,
       _checkoutPolicy = checkoutPolicy {
    validity.addListener(_ownerChanged);
  }

  S86FundingController.identityOnly({
    required this.api,
    required this.session,
    required this.journal,
    required this.validity,
    required this.isCurrent,
    required this.onExpired,
  }) : _accountCurrency = null,
       _checkoutPolicy = null,
       identityJournal = null {
    validity.addListener(_ownerChanged);
  }

  final S86FundingApi api;
  final S86Session session;
  final String? _accountCurrency;
  final S86FundingCheckoutPolicy? _checkoutPolicy;
  final S86FundingJournal journal;
  final S86FundingJournal? identityJournal;

  bool get identityOnlyMode => _accountCurrency == null;

  String get accountCurrency =>
      _accountCurrency ??
      (throw StateError('Funding currency is unavailable.'));

  S86FundingCheckoutPolicy get checkoutPolicy =>
      _checkoutPolicy ?? (throw StateError('Checkout is unavailable.'));

  S86FundingJournal _journalFor(S86FundingOperation operation) =>
      operation == S86FundingOperation.identity
      ? (identityJournal ?? journal)
      : journal;

  Future<S86FundingPending?> _readPending() async {
    final pending = await _read(journal.read);
    if (identityOnlyMode &&
        pending != null &&
        pending.operation != S86FundingOperation.identity) {
      throw const _FundingFailure('无法核对当前实名操作记录');
    }
    if (pending != null || identityJournal == null) return pending;
    return _read(identityJournal!.read);
  }

  final Listenable validity;
  final bool Function() isCurrent;
  final VoidCallback onExpired;

  bool _disposed = false;
  bool _busy = false;
  bool _loaded = false;
  String? _error;
  S86IdentityStatus _identity = S86IdentityStatus.unavailable;
  bool _passportAvailable = false;
  bool _depositAvailable = false;
  bool _withdrawalAvailable = false;
  Map<String, Map<String, Object?>> _bankTemplates = const {};
  Map<String, String> _bankCurrencies = const {};
  Map<String, Object?> _bankIds = const {};
  DateTime? _quotedAt;
  S86FundingQuote? _preparedQuote;
  bool _requiresPassword = false;
  List<S86DepositChannel> _channels = const [];
  List<S86BankRecipient> _banks = const [];
  Map<String, String> _bankAccounts = const {};
  S86FundingPending? _pending;
  S86FundingQuote? _quote;
  S86FundingResult? _result;
  S86FundingOperation? _lastOperation;
  String? _lastReference;
  Uri? _checkout;
  bool _returned = false;

  bool get current => !_disposed && isCurrent();
  bool get busy => _busy;
  bool get loaded => _loaded;
  String? get error => _error;
  S86IdentityStatus get identity => _identity;
  bool get passportAvailable => _passportAvailable;
  bool get depositAvailable => _depositAvailable;
  bool get withdrawalAvailable => _withdrawalAvailable;
  List<S86DepositChannel> get channels => _channels;
  List<S86BankRecipient> get banks => _banks;
  S86FundingPending? get pending => _pending;
  S86FundingQuote? get quote => _quote;
  S86FundingResult? get result => _result;
  S86FundingOperation? get lastOperation => _lastOperation;
  String? get lastReference => _lastReference;
  Uri? get checkout => _checkout;
  bool get canSubmit => current && _loaded && !_busy && _pending == null;

  Future<void> load() => _run(() async {
    _loaded = false;
    _passportAvailable = false;
    _identity = S86IdentityStatus.unavailable;
    _depositAvailable = false;
    _withdrawalAvailable = false;
    _channels = const [];
    _banks = const [];
    _bankAccounts = const {};
    _bankTemplates = const {};
    _bankCurrencies = const {};
    _bankIds = const {};
    _quote = null;
    final pending = await _readPending();
    _pending = pending;
    if (pending != null) {
      _lastOperation = pending.operation;
      _lastReference = pending.reference;
      _result ??= S86FundingResult.unknown;
    }
    await _readIdentity(loadTypes: true);
    if (!identityOnlyMode) {
      final status = _map(await _read(() => api.verificationStatus(session)));
      _depositAvailable = _allowed(status['deposit'], 'DEPOSIT');
      _withdrawalAvailable = _allowed(status['withdrawal'], 'WITHDRAWAL');
    }
    _loaded = true;
  });

  Future<void> loadMethods(S86FundingOperation operation) => _run(() async {
    if (identityOnlyMode) return;
    _quote = null;
    switch (operation) {
      case S86FundingOperation.identity:
        return;
      case S86FundingOperation.deposit:
        if (!_depositAvailable) throw const _FundingFailure('当前入金权限未开通');
        _channels = const [];
        final data = _map(await _read(() => api.depositChannels(session)));
        final channels = _rows(data['pay_channels']).map(_channel).nonNulls;
        _channels = List.unmodifiable(channels);
      case S86FundingOperation.withdrawal:
        if (!_withdrawalAvailable) throw const _FundingFailure('当前出金权限未开通');
        _banks = const [];
        _bankAccounts = const {};
        _bankTemplates = await _readBankTemplates();
        final data = _map(await _read(() => api.bankRecipients(session)));
        final accounts = <String, String>{};
        final ids = <String, Object?>{};
        final currencies = <String, String>{};
        final banks = <S86BankRecipient>[];
        for (final row in _rows(data['bank_cards'])) {
          final id = _reference(row['id']);
          final account = _bankAccount(row);
          final currency = _currency(row['currency']);
          if (id == null ||
              account == null ||
              currency == null ||
              !_bankTemplates.containsKey(currency) ||
              accounts.containsKey(id)) {
            continue;
          }
          accounts[id] = account;
          ids[id] = row['id'];
          currencies[id] = currency;
          final suffix = account.length > 4
              ? account.substring(account.length - 4)
              : '****';
          banks.add((id: id, label: '已绑定银行卡 · $suffix · $currency'));
        }
        _bankAccounts = Map.unmodifiable(accounts);
        _bankCurrencies = Map.unmodifiable(currencies);
        _bankIds = Map.unmodifiable(ids);
        _banks = List.unmodifiable(banks);
    }
  });

  Future<void> requestQuote(
    S86FundingOperation operation,
    String methodId,
    String amount,
  ) => _run(() async {
    if (identityOnlyMode) return;
    _quote = null;
    if (_pending != null || !_loaded) return;
    final input = amount.trim();
    final units = _units(input);
    if (units == null) throw const _FundingFailure('请输入有效金额（最多两位小数）');
    switch (operation) {
      case S86FundingOperation.identity:
        return;
      case S86FundingOperation.deposit:
        final channel = _channels
            .where((item) => item.id == methodId)
            .firstOrNull;
        if (channel == null) throw const _FundingFailure('请选择入金渠道');
        final min = _units(channel.minimum, allowZero: true);
        final max = _units(channel.maximum);
        if (min == null ||
            max == null ||
            units < min ||
            units > max ||
            (!channel.custom &&
                !channel.fixedAmounts.any((value) => _units(value) == units))) {
          throw const _FundingFailure('金额不在支付渠道允许的范围内');
        }
        final data = _map(
          await _read(
            () => api.depositQuote(session, channelId: methodId, amount: input),
          ),
        );
        final credited = _value(data['credited_amount']);
        if (data['can_submit'] == true &&
            _positiveDecimal(credited) &&
            data['payment_currency'] == channel.currency &&
            data['credited_currency'] == accountCurrency) {
          _quote = S86FundingQuote(
            operation: operation,
            methodId: methodId,
            input: input,
            inputCurrency: channel.currency,
            accountAmount: credited,
            accountCurrency: accountCurrency,
          );
        }
      case S86FundingOperation.withdrawal:
        final currency = _bankCurrencies[methodId];
        if (!_bankAccounts.containsKey(methodId) || currency == null) {
          throw const _FundingFailure('请选择可用的已绑定银行卡');
        }
        if (!_bankAllows(_bankTemplates[currency], input, currency)) {
          throw const _FundingFailure('金额不在银行卡出金方式允许的范围内');
        }
        final data = _map(
          await _read(
            () => api.withdrawalQuote(
              session,
              targetCurrencyAmount: input,
              accountCurrency: accountCurrency,
              drawCurrency: currency,
            ),
          ),
        );
        final amount = _value(data['withdraw_amount']);
        if (_positiveDecimal(amount) &&
            _positiveDecimal(_value(data['exchange_rate'])) &&
            _feeValid(amount, _value(data['fee'])) &&
            (data['account_currency'] == null ||
                data['account_currency'] == accountCurrency) &&
            (data['draw_currency'] == null ||
                data['draw_currency'] == currency)) {
          _quote = S86FundingQuote(
            operation: operation,
            methodId: methodId,
            input: input,
            inputCurrency: currency,
            accountAmount: amount,
            accountCurrency: accountCurrency,
          );
        }
    }
    if (_quote == null) throw const _FundingFailure('服务未返回完整的资金报价');
    _quotedAt = DateTime.now();
  });

  Future<void> submitPassport({
    required String name,
    required String number,
    required S86FundingImage image,
    required DateTime expiry,
  }) => _run(() async {
    if (!_loaded || !_passportAvailable || _pending != null) return;
    if (name.trim().isEmpty ||
        name.trim().length > 120 ||
        !RegExp(r'^[A-Za-z0-9]{3,30}$').hasMatch(number.trim()) ||
        image.bytes.isEmpty ||
        image.bytes.length > 8 * 1024 * 1024 ||
        !expiry.isAfter(DateTime.now())) {
      throw const _FundingFailure('请核对姓名、护照号码、有效期及证件照片');
    }
    await _readIdentity(loadTypes: false);
    if (_identity != S86IdentityStatus.unsubmitted) {
      throw const _FundingFailure('实名状态已变化，请刷新后继续');
    }
    final picture = await _read(
      () => api.uploadIdentityImage(
        session,
        image.bytes,
        fileName: image.name,
        mime: image.mime,
        isCurrent: () => current,
      ),
    );
    await _write(S86FundingOperation.identity, () async {
      await api.submitIdentity(session, {
        'name': name.trim(),
        'type': 'PASSPORT',
        'id_number': number.trim().toUpperCase(),
        'front_picture': picture,
        'back_picture': '',
        'valid_date': expiry.millisecondsSinceEpoch ~/ 1000,
        'valid_long_term': false,
      });
      return null;
    });
    if (current) await _check();
  });

  /// Returns whether a fresh server preflight requires the funds password.
  Future<bool?> requiresFundsPassword(S86FundingQuote quote) async {
    if (identityOnlyMode) return null;
    bool? required;
    await _run(() async {
      if (!identical(quote, _quote) || _pending != null) return;
      _ensureFreshQuote();
      _preparedQuote = null;
      final data = await _prepare(quote);
      _requiresPassword = data['funds_password_input_required'] == true;
      _preparedQuote = quote;
      required = _requiresPassword;
    });
    return required;
  }

  Future<void> submitQuote(S86FundingQuote quote, {String? hashedPassword}) =>
      _run(() async {
        if (identityOnlyMode ||
            !identical(quote, _quote) ||
            !identical(quote, _preparedQuote) ||
            _pending != null) {
          return;
        }
        _preparedQuote = null;
        _ensureFreshQuote();
        if (quote.operation == S86FundingOperation.withdrawal &&
            _requiresPassword &&
            !(hashedPassword != null &&
                RegExp(r'^[0-9a-f]{64}$').hasMatch(hashedPassword))) {
          throw const _FundingFailure('服务要求资金密码，请重新确认');
        }
        if (quote.operation == S86FundingOperation.withdrawal) {
          final linked = _map(await _read(() => api.bankRecipients(session)));
          final stillLinked = _rows(linked['bank_cards']).any(
            (row) =>
                _reference(row['id']) == quote.methodId &&
                _bankAccount(row) == _bankAccounts[quote.methodId] &&
                row['currency'] == quote.inputCurrency,
          );
          if (!stillLinked) throw const _FundingFailure('收款银行卡已变化，请重新查询');
        }
        _ensureFreshQuote();
        final bankId = _bankIds[quote.methodId];
        _quote = null;
        _checkout = null;
        _returned = false;
        await _write(quote.operation, () async {
          final value = quote.operation == S86FundingOperation.deposit
              ? await api.createDeposit(
                  session,
                  channelId: quote.methodId,
                  amount: quote.input,
                  currency: quote.inputCurrency,
                )
              : await api.submitWithdrawal(
                  session,
                  recipientId: bankId!,
                  recipientAccount: _bankAccounts[quote.methodId]!,
                  amount: quote.accountAmount,
                  targetCurrencyAmount: quote.inputCurrency == 'CNY'
                      ? quote.input
                      : _formatCents(_units(quote.input)!),
                  fundsPassword: _requiresPassword ? hashedPassword : null,
                );
          final response = _map(value);
          if (current && quote.operation == S86FundingOperation.deposit) {
            _checkout = checkoutPolicy.checkout(_value(response['pay_url']));
            if (_checkout == null) _error = '支付地址不可用，请查询资金流水';
          }
          return _reference(response['order_id']);
        }, beforeDispatch: _ensureFreshQuote);
      });

  bool consumeReturn(Uri uri) {
    final checkout = _checkout;
    if (identityOnlyMode ||
        !current ||
        _returned ||
        checkout == null ||
        _pending?.operation != S86FundingOperation.deposit ||
        !checkoutPolicy.matchesReturn(checkout, uri)) {
      return false;
    }
    _returned = true;
    _checkout = null;
    _notify();
    return true;
  }

  Future<void> recheck() => _run(_check);

  Future<void> _readIdentity({required bool loadTypes}) async {
    final user = _map(await _read(() => api.userInfo(session)));
    final claimedUser = _value(user['user_id'] ?? user['id']);
    if (claimedUser.isNotEmpty && claimedUser != session.userId) {
      throw const S86SessionExpired();
    }
    final documentData = _map(
      await _read(() => api.identityDocuments(session)),
    );
    final documents = documentData['identity_documents'];
    if (documents is! List) throw const _FundingFailure('无法确认实名资料状态');
    _identity = switch (_value(user['identity_status'])) {
      '0' when documents.isEmpty => S86IdentityStatus.unsubmitted,
      '1' => S86IdentityStatus.reviewing,
      '2' => S86IdentityStatus.verified,
      '3' => S86IdentityStatus.rejected,
      _ => S86IdentityStatus.unavailable,
    };
    if (!loadTypes) return;
    _passportAvailable = false;
    if (_identity == S86IdentityStatus.unsubmitted) {
      final typeData = _map(
        await _read(() => api.identityDocumentTypes(session)),
      );
      final types = typeData['document_types'];
      _passportAvailable =
          types is List &&
          types.any(
            (value) => value == 'PASSPORT' || _map(value)['type'] == 'PASSPORT',
          );
    }
  }

  Future<Map<String, Map<String, Object?>>> _readBankTemplates() async {
    final data = _map(
      await _read(
        () => api.withdrawalTypes(session, accountCurrency: accountCurrency),
      ),
    );
    if (!_rows(data['types']).any(
      (row) => row['type'] == 'BankCard' && row['in_service_hours'] == true,
    )) {
      throw const _FundingFailure('当前银行卡出金渠道不可用');
    }
    final templates = <String, Map<String, Object?>>{};
    final ambiguous = <String>{};
    for (final row in _rows(data['templates'])) {
      final currency = _currency(row['draw_currency']);
      if (currency == null ||
          row['type'] != 'BankCard' ||
          row['account_currency'] != accountCurrency) {
        continue;
      }
      if (templates.containsKey(currency)) ambiguous.add(currency);
      templates[currency] = row;
    }
    ambiguous.forEach(templates.remove);
    if (templates.isEmpty) throw const _FundingFailure('无法确认银行卡出金方式');
    return templates;
  }

  void _ensureFreshQuote() {
    final quoted = _quotedAt;
    if (quoted == null ||
        DateTime.now().difference(quoted) > const Duration(seconds: 45)) {
      _quote = null;
      throw const _FundingFailure('报价已过期，请重新获取');
    }
  }

  Future<Map<String, Object?>> _prepare(S86FundingQuote quote) async {
    final withdrawal = quote.operation == S86FundingOperation.withdrawal;
    if (withdrawal) {
      final templates = await _readBankTemplates();
      if (!_bankAllows(
        templates[quote.inputCurrency],
        quote.input,
        quote.inputCurrency,
      )) {
        throw const _FundingFailure('出金方式已变化，请重新报价');
      }
    }
    final operation = quote.operation.name.toUpperCase();
    final status = _map(
      await _read(
        () => api.prepareFundingKyc(
          session,
          operation: operation,
          bankCardId: withdrawal ? _bankIds[quote.methodId] : null,
        ),
      ),
    );
    if (!_allowed(status, operation)) {
      throw const _FundingFailure('资金权限或实名状态已变化，当前不能提交');
    }
    return status;
  }

  Future<void> _write(
    S86FundingOperation operation,
    Future<String?> Function() request, {
    VoidCallback? beforeDispatch,
  }) async {
    final pending = S86FundingPending(operation);
    final journal = _journalFor(operation);
    final reserved = await journal.reserve(pending);
    if (!reserved) {
      _pending = await journal.read();
      throw const _FundingFailure('已有待核对的操作，请先查询结果');
    }
    try {
      if (!current) throw const _FundingRevoked();
      beforeDispatch?.call();
    } catch (_) {
      await journal.clear();
      rethrow;
    }
    _pending = pending;
    _lastOperation = operation;
    _lastReference = null;
    _result = S86FundingResult.checking;
    _notify();
    if (!current) {
      await journal.clear();
      throw const _FundingRevoked();
    }
    try {
      final reference = await request();
      if (reference != null) {
        await journal.attachReference(reference);
        if (current) {
          _pending = S86FundingPending(operation, reference: reference);
          _lastReference = reference;
        }
      }
      if (current) {
        _result = reference == null && _checkout == null
            ? S86FundingResult.unknown
            : S86FundingResult.pending;
      }
    } on S86SessionExpired {
      try {
        await journal.clear();
        if (current) {
          _pending = null;
          _checkout = null;
          _result = S86FundingResult.rejected;
        }
      } catch (_) {
        // A local storage failure must not keep an expired session active.
      }
      rethrow;
    } on S86FundingApiException catch (failure) {
      if (failure.code != null && !failure.outcomeUnknown) {
        await journal.clear();
        if (current) {
          _pending = null;
          _checkout = null;
          _result = S86FundingResult.rejected;
          _error = failure.message;
        }
      } else {
        _unknownWrite();
      }
    } catch (_) {
      _unknownWrite();
    }
  }

  void _unknownWrite() {
    if (!current) return;
    _result = S86FundingResult.unknown;
    _error = '提交结果未确认，请先查询，避免重复发起操作';
  }

  Future<void> _check() async {
    final persisted = await _readPending();
    _pending = persisted;
    if (persisted == null) {
      await _readIdentity(loadTypes: true);
      return;
    }
    _lastOperation = persisted.operation;
    _lastReference = persisted.reference;
    if (persisted.operation == S86FundingOperation.identity) {
      await _readIdentity(loadTypes: false);
      _result = switch (_identity) {
        S86IdentityStatus.verified => S86FundingResult.completed,
        S86IdentityStatus.rejected => S86FundingResult.rejected,
        S86IdentityStatus.reviewing => S86FundingResult.pending,
        _ => S86FundingResult.unknown,
      };
    } else {
      _result = await _fundFlowResult(persisted);
    }
    if (_result == S86FundingResult.completed ||
        _result == S86FundingResult.rejected) {
      await _journalFor(persisted.operation).clear();
      if (!current) return;
      _pending = null;
      _checkout = null;
    }
  }

  Future<S86FundingResult> _fundFlowResult(S86FundingPending pending) async {
    if (pending.reference == null) {
      // A time or amount match cannot identify a write with no receipt.
      return S86FundingResult.unknown;
    }
    const limit = 20;
    for (var page = 0; page < 5; page++) {
      final data = _map(
        await _read(
          () => api.fundFlow(session, offset: page * limit, limit: limit),
        ),
      );
      final rows = _rows(data['fundflows']).toList();
      final exact = rows
          .where((row) => _reference(row['order_id']) == pending.reference)
          .toList();
      if (exact.length > 1) return S86FundingResult.unknown;
      if (exact.length == 1) {
        final row = exact.single;
        if (_value(row['type']).toUpperCase() !=
                pending.operation.name.toUpperCase() ||
            !_rowOwnerMatches(row)) {
          return S86FundingResult.unknown;
        }
        return switch (_value(row['status']).toUpperCase()) {
          'SUCCESS' => S86FundingResult.completed,
          'FAILED' || 'CANCELLED' || 'REJECTED' => S86FundingResult.rejected,
          'PENDING' || 'PROCESSING' => S86FundingResult.pending,
          _ => S86FundingResult.unknown,
        };
      }
      final count = int.tryParse(_value(data['count']));
      if (rows.length < limit ||
          (count != null && (page + 1) * limit >= count)) {
        break;
      }
    }
    return S86FundingResult.unknown;
  }

  bool _rowOwnerMatches(Map<String, Object?> row) {
    final id = row['account_id'];
    final platform = row['account_platform'] ?? row['platform'];
    final type = row['account_type'];
    final user = row['user_id'];
    return (id == null || _value(id) == session.accountId) &&
        (platform == null ||
            _value(platform).toUpperCase() == session.platform) &&
        (type == null || _value(type) == '${session.accountType}') &&
        (user == null || _value(user) == session.userId);
  }

  Future<T> _read<T>(Future<T> Function() call) async {
    if (!current) throw const _FundingRevoked();
    final value = await call();
    if (!current) throw const _FundingRevoked();
    return value;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!current || _busy) return;
    _busy = true;
    _error = null;
    _notify();
    try {
      if (current) await action();
    } on _FundingRevoked {
      return;
    } on S86SessionExpired {
      if (current) onExpired();
    } on _FundingFailure catch (failure) {
      if (current) _error = failure.message;
    } on S86FundingApiException catch (failure) {
      if (current) _error = failure.message;
    } catch (_) {
      if (current) _error = '暂时无法核对资料，请重试查询';
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _ownerChanged() {
    if (current) return;
    _checkout = null;
    _quote = null;
    _bankAccounts = const {};
    _bankCurrencies = const {};
    _bankIds = const {};
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    validity.removeListener(_ownerChanged);
    super.dispose();
  }
}

final class _FundingRevoked implements Exception {
  const _FundingRevoked();
}

final class _FundingFailure implements Exception {
  const _FundingFailure(this.message);
  final String message;
}

Map<String, Object?> _map(Object? value) =>
    value is Map<String, Object?> ? value : const {};
Iterable<Map<String, Object?>> _rows(Object? value) =>
    value is List ? value.whereType<Map<String, Object?>>() : const [];
String _value(Object? value) =>
    value is String || value is int || value is double ? value.toString() : '';

String? _reference(Object? value) {
  final text = _value(value);
  return RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(text) ? text : null;
}

String? _currency(Object? value) {
  final text = _value(value);
  return RegExp(r'^[A-Z]{3,8}$').hasMatch(text) ? text : null;
}

bool _positiveDecimal(String value) =>
    RegExp(r'^\d{1,12}(?:\.\d{1,8})?$').hasMatch(value) &&
    value.contains(RegExp(r'[1-9]'));

BigInt? _units(String amount, {bool allowZero = false}) {
  final match = RegExp(r'^(\d{1,9})(?:\.(\d{1,2}))?$').firstMatch(amount);
  if (match == null) return null;
  final units = BigInt.parse('${match[1]}${(match[2] ?? '').padRight(2, '0')}');
  return units > BigInt.zero || allowZero ? units : null;
}

String _formatCents(BigInt value) {
  final digits = value.toString().padLeft(3, '0');
  final split = digits.length - 2;
  return '${digits.substring(0, split)}.${digits.substring(split)}';
}

bool _allowed(Object? value, String operation) {
  final status = _map(value);
  return status['operation'] == operation &&
      _map(status['entry'])['allowed'] == true;
}

String? _bankAccount(Map<String, Object?> row) {
  final account = _value(row['card_number']).replaceAll(' ', '');
  if (row['enable'] != true ||
      _value(row['status']) != '1' ||
      !RegExp(r'^\d{8,34}$').hasMatch(account)) {
    return null;
  }
  return account;
}

S86DepositChannel? _channel(Map<String, Object?> row) {
  final id = _reference(row['id']);
  final currency = _currency(row['currency']);
  if (id == null || currency == null || row['enabled'] == false) return null;
  final label = _value(row['name']).trim();
  return (
    id: id,
    label: label.isEmpty ? currency : label,
    currency: currency,
    minimum: _value(row['min_amount']),
    maximum: _value(row['max_amount']),
    custom: row['customized_status'] == true,
    fixedAmounts: List.unmodifiable(
      _rows(row['pay_channel_amount']).map((value) => _value(value['amount'])),
    ),
  );
}

bool _bankAllows(
  Map<String, Object?>? template,
  String input,
  String currency,
) {
  if (template == null ||
      (currency == 'CNY' && !RegExp(r'^[1-9]\d*$').hasMatch(input))) {
    return false;
  }
  final amount = _units(input);
  final min = _units(_value(template['min_amount']), allowZero: true);
  final max = _units(_value(template['max_amount']));
  if (amount == null ||
      min == null ||
      max == null ||
      amount < min ||
      amount > max) {
    return false;
  }
  if (_rows(
    template['amount_details'],
  ).any((row) => _units(_value(row['target_currency_amount'])) == amount)) {
    return true;
  }
  final customMin = _units(
    _value(template['min_customized_amount']),
    allowZero: true,
  );
  return template['customized_status'] == true &&
      (customMin == null || amount >= customMin);
}

bool _feeValid(String amount, String fee) {
  final deduction = double.tryParse(amount);
  final charged = double.tryParse(fee);
  return deduction != null &&
      charged != null &&
      charged.isFinite &&
      charged >= 0 &&
      charged < deduction;
}
