import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:s86_market/s86_market.dart';

import 'account_session.dart';
import 'funding_fixture.dart';
import 'funding_webview.dart';
import 'passport_photo_picker.dart';

/// Explicit funding sandbox settings supplied by a dedicated integration host.
final class S86HostFundingSandbox {
  const S86HostFundingSandbox({
    required this.endpoint,
    required this.packageName,
    required this.checkoutOrigin,
    required this.returnAddress,
    required this.passwordSecret,
  });

  final String endpoint;
  final String packageName;
  final String checkoutOrigin;
  final String returnAddress;
  final String passwordSecret;
}

final class S86HostFundingSession {
  S86HostFundingSession(this.fixture)
    : _fixtureApi = S86FundingApi(fixture),
      _fixtureJournal = _FundingJournal();

  final S86HostFundingFixture fixture;
  final S86FundingApi _fixtureApi;
  final _FundingJournal _fixtureJournal;
  final _fixtureValidity = ValueNotifier(true);
  final _journals = <String, _FundingJournal>{};
  bool _disposed = false;

  Future<void> openFixture(BuildContext context) async {
    final controller = S86FundingController(
      api: _fixtureApi,
      session: S86HostFundingFixture.session,
      accountCurrency: 'USD',
      journal: _fixtureJournal,
      checkoutPolicy: S86FundingCheckoutPolicy(
        checkoutOrigin: Uri.https(S86HostFundingFixture.checkoutHost),
        returnAddress: Uri.https(
          S86HostFundingFixture.checkoutHost,
          '/complete',
        ),
      ),
      validity: _fixtureValidity,
      isCurrent: () => !_disposed,
      onExpired: () {},
    );
    await _open(
      context,
      controller,
      fixtureMode: true,
      pickImage: () async => (
        bytes: Uint8List.fromList(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jLn8AAAAASUVORK5CYII=',
          ),
        ),
        name: 'synthetic.png',
        mime: 'image/png',
      ),
    );
  }

  Future<void> openIdentity(
    BuildContext context,
    S86AccountController account, {
    bool Function()? isWorkspaceActive,
  }) async {
    final service = s86AccountServiceOf(account);
    final lease = account.leaseVerifiedSession();
    bool isCurrent() =>
        !_disposed &&
        (isWorkspaceActive?.call() ?? true) &&
        lease?.isCurrent() == true;
    if (service == null ||
        lease == null ||
        !isCurrent() ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }

    final request = S86RestFundingRequest(
      baseUri: service.baseUri,
      packageName: service.packageName,
      deviceId: service.deviceId,
    );
    final controller = S86FundingController.identityOnly(
      api: S86FundingApi(request),
      session: lease.session,
      journal: _secureJournal([
        service.namespace,
        lease.session.userId,
        'identity',
      ], androidStorageNamespace: service.androidStorageNamespace),
      validity: account,
      isCurrent: isCurrent,
      onExpired: () => unawaited(lease.expire()),
    );
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => S86FundingScreen.identityOnly(
            controller: controller,
            pickImage: pickPassportPhoto,
          ),
        ),
      );
    } finally {
      controller.dispose();
      request.close();
    }
  }

  Future<void> openSandbox(
    BuildContext context,
    S86AccountController account,
    S86HostFundingSandbox sandbox,
  ) async {
    if (!supportsS86RemoteFundingWebView) return;
    final lease = account.leaseVerifiedSession();
    if (lease == null || !const {0, 4}.contains(lease.session.accountType)) {
      _show(context, '当前账户无法进入资金联调');
      return;
    }
    final selected = account.accounts
        .where((item) => item.isCurrent && lease.session.matches(item))
        .singleOrNull;
    final currency = selected?.selection['currency'];
    if (currency is! String || !RegExp(r'^[A-Z]{3,8}$').hasMatch(currency)) {
      _show(context, '当前交易账户的币种无法确认');
      return;
    }
    S86RestFundingRequest? request;
    try {
      final endpoint = Uri.parse(sandbox.endpoint);
      final namespace = s86AccountStorageNamespace(
        endpoint,
        sandbox.packageName,
      );
      if (!usesS86AccountNamespace(account, namespace)) {
        _show(context, '实名与资金联调配置不可用');
        return;
      }
      final deviceId = await readS86AccountDeviceId(
        namespace,
        SecureS86CredentialStore(namespace),
      );
      if (!context.mounted ||
          !lease.isCurrent() ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final owner = [namespace, lease.session.userId];
      final journal = _secureJournal([
        ...owner,
        lease.session.accountId,
        lease.session.accountType,
        lease.session.platform,
      ]);
      final identityJournal = _secureJournal([...owner, 'identity']);
      final checkout = S86FundingCheckoutPolicy(
        checkoutOrigin: Uri.parse(sandbox.checkoutOrigin),
        returnAddress: Uri.parse(sandbox.returnAddress),
      );
      request = S86RestFundingRequest(
        baseUri: endpoint,
        packageName: sandbox.packageName,
        deviceId: deviceId,
      );
      final controller = S86FundingController(
        api: S86FundingApi(request),
        session: lease.session,
        accountCurrency: currency,
        journal: journal,
        identityJournal: identityJournal,
        checkoutPolicy: checkout,
        validity: account,
        isCurrent: lease.isCurrent,
        onExpired: () => unawaited(lease.expire()),
      );
      await _open(
        context,
        controller,
        pickImage: pickPassportPhoto,
        hashFundsPassword: (value) =>
            hashS86FundingPassword(value, sandbox.passwordSecret),
      );
    } catch (_) {
      if (context.mounted) _show(context, '实名与资金联调配置不可用');
    } finally {
      request?.close();
    }
  }

  _FundingJournal _secureJournal(
    List<Object> owner, {
    String? androidStorageNamespace,
  }) {
    final scope = sha256.convert(utf8.encode(jsonEncode(owner)));
    final key = 'tripcost.s86.funding.v6.$scope';
    return _journals.putIfAbsent(
      key,
      () => _FundingJournal(
        storage: FlutterSecureStorage(
          aOptions: AndroidOptions(
            storageNamespace: androidStorageNamespace,
            resetOnError: false,
          ),
          iOptions: const IOSOptions(
            accessibility: KeychainAccessibility.unlocked_this_device,
            synchronizable: false,
          ),
        ),
        key: key,
      ),
    );
  }

  Future<void> _open(
    BuildContext context,
    S86FundingController controller, {
    bool fixtureMode = false,
    required S86FundingImagePicker pickImage,
    String Function(String)? hashFundsPassword,
  }) async {
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => S86FundingScreen(
            controller: controller,
            fixture: fixtureMode,
            pickImage: pickImage,
            afterReturn: fixtureMode ? fixture.confirmCheckout : null,
            approveFixture: fixtureMode ? fixture.approveIdentity : null,
            settleFixture: fixtureMode ? fixture.settleWithdrawal : null,
            hashFundsPassword: hashFundsPassword,
            openCheckout: (context, uri, acceptReturn) => openS86FundingWebView(
              context,
              checkout: uri,
              onNavigation: acceptReturn,
              returnAddress: controller.checkoutPolicy.returnAddress,
              validity: controller,
              isCurrent: () => controller.current,
              localFixture: fixtureMode,
            ),
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  static void _show(BuildContext context, String message) =>
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));

  void dispose() {
    _disposed = true;
    _fixtureValidity.value = false;
    _fixtureValidity.dispose();
  }
}

final class _FundingJournal implements S86FundingJournal {
  _FundingJournal({this.storage, this.key})
    : assert((storage == null) == (key == null));

  final FlutterSecureStorage? storage;
  final String? key;
  S86FundingPending? _memory;
  Future<void> _tail = Future<void>.value();

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<S86FundingPending?> _read() async {
    final selected = storage;
    if (selected == null) return _memory;
    final stored = await selected.read(key: key!);
    if (stored == null) return null;
    final value = jsonDecode(stored);
    if (value is! Map ||
        value['operation'] is! String ||
        (value['reference'] != null && value['reference'] is! String)) {
      throw const FormatException('Invalid pending funding operation');
    }
    return S86FundingPending(
      S86FundingOperation.values.byName(value['operation'] as String),
      reference: value['reference'] as String?,
    );
  }

  Future<void> _save(S86FundingPending? value) async {
    final selected = storage;
    if (selected == null) {
      _memory = value;
    } else if (value == null) {
      await selected.delete(key: key!);
    } else {
      await selected.write(
        key: key!,
        value: jsonEncode({
          'operation': value.operation.name,
          if (value.reference != null) 'reference': value.reference,
        }),
      );
    }
  }

  @override
  Future<S86FundingPending?> read() => _serial(_read);

  @override
  Future<bool> reserve(S86FundingPending pending) => _serial(() async {
    if (await _read() != null) return false;
    await _save(pending);
    return true;
  });

  @override
  Future<void> attachReference(String reference) => _serial(() async {
    final value = await _read();
    if (value == null) throw StateError('No pending funding operation');
    await _save(S86FundingPending(value.operation, reference: reference));
  });

  @override
  Future<void> clear() => _serial(() => _save(null));
}
