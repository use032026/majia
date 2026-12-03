import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'runtime_config.dart';
import 'secure_storage.dart';
import 'remembered_login_storage_factory.dart'
    if (dart.library.js_interop) 'remembered_login_storage_web.dart'
    as platform;

/// 凭据只进入平台安全存储；不复用会话偏好、接口签名密钥或日志。
abstract interface class RememberedLoginStorage {
  Future<Map<String, String>> readAll();
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class PlatformRememberedLoginStorage implements RememberedLoginStorage {
  PlatformRememberedLoginStorage(String namespace)
    : _storage = s86SecureStorage(namespace);
  final FlutterSecureStorage _storage;
  @override
  Future<Map<String, String>> readAll() => _storage.readAll();
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

enum RememberedLoginChannel { phone, email, account }

class LoginIdentity {
  LoginIdentity({
    required this.channel,
    required String account,
    String dialCode = '',
    String countryKey = '',
  }) : account = channel == RememberedLoginChannel.email
           ? account.trim().toLowerCase()
           : channel == RememberedLoginChannel.phone
           ? account.replaceAll(RegExp(r'\D'), '')
           : account.trim(),
       dialCode =
           channel == RememberedLoginChannel.phone &&
               dialCode.replaceAll(RegExp(r'\D'), '').isNotEmpty
           ? '+${dialCode.replaceAll(RegExp(r'\D'), '')}'
           : '',
       countryKey = channel == RememberedLoginChannel.phone
           ? countryKey.trim().toUpperCase()
           : '';
  final RememberedLoginChannel channel;
  final String account;
  final String dialCode;
  final String countryKey;
  bool get valid =>
      account.isNotEmpty &&
      (channel != RememberedLoginChannel.phone || dialCode.isNotEmpty);
  bool matches(LoginIdentity other) =>
      channel == other.channel &&
      account == other.account &&
      dialCode == other.dialCode;
  Map<String, dynamic> toJson() => {
    'channel': channel.name,
    'account': account,
    'dialCode': dialCode,
    'countryKey': countryKey,
  };
}

class RememberedLogin {
  const RememberedLogin({required this.identity, required this.updatedAt});
  final LoginIdentity identity;
  final int updatedAt;
}

class RememberedLoginException implements Exception {
  const RememberedLoginException();
  @override
  String toString() => '暂时无法使用记住密码，不影响正常登录';
}

/// 以完整环境和精确身份定位一条记录，各操作按环境串行执行。
/// 同时打开的登录页共用该队列，取消记忆不会被较晚完成的保存覆盖。
class RememberedLoginStore {
  RememberedLoginStore(
    RuntimeConfig config, {
    RememberedLoginStorage? storage,
    int Function()? now,
  }) : context = contextFor(config),
       namespace = namespaceFor(config),
       _storage =
           storage ??
           platform.createRememberedLoginStorage(namespaceFor(config)),
       _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);
  final String context;
  final String namespace;
  final RememberedLoginStorage _storage;
  final int Function() _now;
  static final Map<String, Future<void>> _queues = {};

  static String contextFor(RuntimeConfig config) =>
      jsonEncode([config.packageName, config.apiBaseUrl]);
  static String namespaceFor(RuntimeConfig config) =>
      's86_login_${sha256.convert(utf8.encode(contextFor(config)))}';
  String _key(LoginIdentity identity) =>
      '$namespace.${sha256.convert(utf8.encode(jsonEncode([identity.channel.name, identity.account, identity.dialCode])))}';

  Future<T> _run<T>(Future<T> Function() operation) {
    final result = (_queues[namespace] ?? Future<void>.value()).then(
      (_) => operation(),
    );
    final settled = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _queues[namespace] = settled;
    settled.then((_) {
      if (identical(_queues[namespace], settled)) _queues.remove(namespace);
    });
    return result;
  }

  (RememberedLogin, String)? _decode(String key, String raw) {
    try {
      final value = jsonDecode(raw);
      if (value is! Map ||
          value['version'] != 1 ||
          value['context'] != context ||
          value['account'] is! String ||
          value['dialCode'] is! String ||
          value['password'] is! String ||
          (value['password'] as String).isEmpty ||
          value['updatedAt'] is! int) {
        return null;
      }
      final channel = RememberedLoginChannel.values
          .where((e) => e.name == value['channel'])
          .firstOrNull;
      if (channel == null) return null;
      final identity = LoginIdentity(
        channel: channel,
        account: value['account'] as String,
        dialCode: value['dialCode'] as String,
        countryKey: value['countryKey'] is String
            ? value['countryKey'] as String
            : '',
      );
      if (!identity.valid || key != _key(identity)) return null;
      return (
        RememberedLogin(
          identity: identity,
          updatedAt: value['updatedAt'] as int,
        ),
        value['password'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<RememberedLogin>> list() => _run(() async {
    try {
      final values = await _storage.readAll();
      final entries = <RememberedLogin>[];
      for (final entry in values.entries) {
        if (!entry.key.startsWith('$namespace.')) continue;
        final decoded = _decode(entry.key, entry.value);
        if (decoded != null) entries.add(decoded.$1);
      }
      return entries..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    } catch (_) {
      throw const RememberedLoginException();
    }
  });

  Future<String?> readPassword(LoginIdentity identity) => _run(() async {
    if (!identity.valid) throw const RememberedLoginException();
    try {
      final key = _key(identity);
      final raw = await _storage.read(key);
      if (raw == null) return null;
      final decoded = _decode(key, raw);
      if (decoded == null) throw const RememberedLoginException();
      return decoded.$2;
    } catch (_) {
      throw const RememberedLoginException();
    }
  });

  Future<bool> save(
    LoginIdentity identity,
    String password, {
    bool Function()? authorized,
  }) => _run(() async {
    if (!identity.valid || password.isEmpty) {
      throw const RememberedLoginException();
    }
    bool allowed() => authorized?.call() ?? true;
    if (!allowed()) return false;
    try {
      final key = _key(identity);
      final previous = await _storage.read(key);
      if (!allowed()) return false;
      await _storage.write(
        key,
        jsonEncode({
          'version': 1,
          'context': context,
          ...identity.toJson(),
          'password': password,
          'updatedAt': _now(),
        }),
      );
      if (!allowed()) {
        // 写入期间撤销授权时还原本次写入；不清空其他身份或环境的凭据。
        if (previous == null) {
          await _storage.delete(key);
        } else {
          await _storage.write(key, previous);
        }
        return false;
      }
      return true;
    } catch (_) {
      throw const RememberedLoginException();
    }
  });

  Future<void> remove(LoginIdentity identity) => _run(() async {
    if (!identity.valid) return;
    try {
      await _storage.delete(_key(identity));
    } catch (_) {
      throw const RememberedLoginException();
    }
  });

  Future<void> drain() => _queues[namespace] ?? Future<void>.value();
}
