import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:s86_market/s86_market.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<String>? _openingDeviceId;

bool get supportsS86AccountSessions =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

Future<S86AccountController> createAccountSession() async {
  if (!supportsS86AccountSessions) {
    throw UnsupportedError('内测宿主的账户安全存储仅支持 Android 和 iOS。');
  }

  const endpoint = String.fromEnvironment(
    'S86_GUEST_API_BASE_URL',
    defaultValue: 'https://api-x.761242.com',
  );
  const packageName = String.fromEnvironment(
    'S86_GUEST_PACKAGE_NAME',
    defaultValue: 'com.s869.lite.test',
  );
  const passwordSecret = String.fromEnvironment('S86_ACCOUNT_PASSWORD_SECRET');

  final baseUri = Uri.parse(endpoint);
  final namespace = s86AccountStorageNamespace(baseUri, packageName);
  final credentials = SecureS86CredentialStore(namespace);
  // Concurrent openings on this host share the same private installation ID.
  final opening = _openingDeviceId ??= credentials
      .readOrCreateDeviceId()
      .whenComplete(() => _openingDeviceId = null);
  final deviceId = await opening;
  return S86AccountController(
    api: S86RestAccountApi(
      baseUri: baseUri,
      packageName: packageName,
      deviceId: deviceId,
      passwordSecret: passwordSecret,
    ),
    credentials: credentials,
    preferences: _ExampleAccountPreferences(
      namespace,
      SharedPreferencesAsync(),
    ),
  );
}

String s86AccountStorageNamespace(Uri baseUri, String packageName) {
  final normalizedUri = baseUri.replace(
    path: baseUri.path.replaceFirst(RegExp(r'/+$'), ''),
  );
  final input = jsonEncode([normalizedUri.toString(), packageName.trim()]);
  return 'tripcost_s86_account_v4_${sha256.convert(utf8.encode(input))}';
}

final class SecureS86CredentialStore implements S86CredentialStore {
  SecureS86CredentialStore(String namespace, {FlutterSecureStorage? storage})
    : _sessionKey = '$namespace.session.v1',
      _deviceIdKey = '$namespace.device_id.v1',
      _storage =
          storage ??
          FlutterSecureStorage(
            aOptions: AndroidOptions(
              storageNamespace: namespace,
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

final class _ExampleAccountPreferences implements S86AccountPreferences {
  _ExampleAccountPreferences(String namespace, this._storage)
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
