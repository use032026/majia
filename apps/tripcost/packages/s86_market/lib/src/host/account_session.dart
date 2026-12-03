import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:s86_market/s86_market.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _openingDeviceIds = <String, Future<String>>{};
typedef S86AccountService = ({
  Uri baseUri,
  String packageName,
  String namespace,
  String deviceId,
  String? androidStorageNamespace,
});

final _accountServices = Expando<S86AccountService>();

bool get supportsS86AccountSessions =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

Future<S86AccountController> createConfiguredAccountSession({
  required Uri baseUri,
  required String packageName,
  required String passwordSecret,
  String? androidStorageNamespace,
}) async {
  if (!supportsS86AccountSessions) {
    throw UnsupportedError('S86 account storage requires Android or iOS.');
  }

  final namespace = s86AccountStorageNamespace(baseUri, packageName);
  final credentials = SecureS86CredentialStore(
    namespace,
    androidStorageNamespace: androidStorageNamespace,
  );
  final deviceId = await readS86AccountDeviceId(namespace, credentials);
  final controller = S86AccountController(
    api: S86RestAccountApi(
      baseUri: baseUri,
      packageName: packageName,
      deviceId: deviceId,
      passwordSecret: passwordSecret,
    ),
    credentials: credentials,
    preferences: _HostAccountPreferences(namespace, SharedPreferencesAsync()),
  );
  _accountServices[controller] = (
    baseUri: baseUri,
    packageName: packageName,
    namespace: namespace,
    deviceId: deviceId,
    androidStorageNamespace: androidStorageNamespace,
  );
  return controller;
}

bool usesS86AccountNamespace(
  S86AccountController controller,
  String namespace,
) => s86AccountServiceOf(controller)?.namespace == namespace;

S86AccountService? s86AccountServiceOf(S86AccountController controller) =>
    _accountServices[controller];

Future<String> readS86AccountDeviceId(
  String namespace,
  SecureS86CredentialStore credentials,
) => _openingDeviceIds.putIfAbsent(
  namespace,
  () => credentials.readOrCreateDeviceId().whenComplete(() {
    _openingDeviceIds.remove(namespace);
  }),
);

String s86AccountStorageNamespace(Uri baseUri, String packageName) {
  final normalizedUri = baseUri.replace(
    path: baseUri.path.replaceFirst(RegExp(r'/+$'), ''),
  );
  final input = jsonEncode([normalizedUri.toString(), packageName.trim()]);
  return 'tripcost_s86_account_v4_${sha256.convert(utf8.encode(input))}';
}

final class SecureS86CredentialStore implements S86CredentialStore {
  SecureS86CredentialStore(
    String namespace, {
    FlutterSecureStorage? storage,
    String? androidStorageNamespace,
  }) : _sessionKey = '$namespace.session.v1',
       _deviceIdKey = '$namespace.device_id.v1',
       _storage =
           storage ??
           FlutterSecureStorage(
             aOptions: AndroidOptions(
               storageNamespace: androidStorageNamespace ?? namespace,
               resetOnError: false,
             ),
             iOptions: IOSOptions(
               accountName: namespace,
               accessibility: KeychainAccessibility.unlocked_this_device,
               synchronizable: false,
             ),
           );

  final String _sessionKey;
  final String _deviceIdKey;
  final FlutterSecureStorage _storage;

  Future<String> readOrCreateDeviceId() async {
    final current = await _storage.read(key: _deviceIdKey);
    if (current != null && RegExp(r'^[0-9a-f]{32}$').hasMatch(current)) {
      return current;
    }
    final random = Random.secure();
    final deviceId = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await clear();
    await _storage.write(key: _deviceIdKey, value: deviceId);
    return deviceId;
  }

  @override
  Future<S86Session?> read() async {
    final record = await _storage.read(key: _sessionKey);
    if (record == null) return null;
    try {
      final Object? value = jsonDecode(record);
      if (value
          case {
            'version': 1,
            'token': final String token,
            'userId': final String userId,
            'accountId': final String accountId,
            'accountType': final int accountType,
            'platform': final String platform,
          }
          when token.isNotEmpty &&
              userId.isNotEmpty &&
              userId != 'anonymous' &&
              accountId.isNotEmpty &&
              platform.isNotEmpty) {
        return S86Session(
          token: token,
          userId: userId,
          accountId: accountId,
          accountType: accountType,
          platform: platform,
        );
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  @override
  Future<void> write(S86Session session) => _storage.write(
    key: _sessionKey,
    value: jsonEncode({
      'version': 1,
      'token': session.token,
      'userId': session.userId,
      'accountId': session.accountId,
      'accountType': session.accountType,
      'platform': session.platform,
    }),
  );

  @override
  Future<void> clear() => _storage.delete(key: _sessionKey);
}

final class _HostAccountPreferences implements S86AccountPreferences {
  _HostAccountPreferences(String namespace, this._storage)
    : _rememberKey = '$namespace.remember-session.v1';

  final String _rememberKey;
  final SharedPreferencesAsync _storage;

  @override
  Future<bool> readRememberSession() async =>
      await _storage.getBool(_rememberKey) ?? false;

  @override
  Future<void> writeRememberSession(bool value) =>
      _storage.setBool(_rememberKey, value);
}
