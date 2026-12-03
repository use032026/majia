import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'package:web/web.dart' as web;
import 'remembered_login.dart';

RememberedLoginStorage createRememberedLoginStorage(String namespace) =>
    _WebRememberedLoginStorage(namespace);

/// 各环境使用独立数据库，浏览器密钥只以不可导出的 CryptoKey 保存。
String rememberedLoginWebDatabaseName(String namespace) =>
    's86-remembered-logins.$namespace';

class _WebRememberedLoginStorage implements RememberedLoginStorage {
  _WebRememberedLoginStorage(this.namespace) {
    if (namespace.isEmpty) throw const RememberedLoginException();
  }
  final String namespace;
  static const _keyStore = 'keys', _recordStore = 'records';

  void _requireSecureContext() {
    final location = web.window.location;
    final localhost =
        location.hostname == 'localhost' ||
        location.hostname == '127.0.0.1' ||
        location.hostname == '[::1]' ||
        location.hostname == '::1' ||
        location.hostname.endsWith('.localhost');
    if (!web.window.isSecureContext ||
        (location.protocol != 'https:' &&
            !(location.protocol == 'http:' && localhost))) {
      throw const RememberedLoginException();
    }
  }

  void _requireKey(String key) {
    if (!key.startsWith('$namespace.') || key.length <= namespace.length + 1) {
      throw const RememberedLoginException();
    }
  }

  Future<web.IDBDatabase> _open() {
    _requireSecureContext();
    final done = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open(
      rememberedLoginWebDatabaseName(namespace),
      1,
    );
    request.onblocked = ((web.Event _) {
      if (!done.isCompleted) {
        done.completeError(const RememberedLoginException());
      }
    }).toJS;
    request.onerror = ((web.Event _) {
      if (!done.isCompleted) {
        done.completeError(const RememberedLoginException());
      }
    }).toJS;
    request.onupgradeneeded = ((web.Event _) {
      if (done.isCompleted) {
        request.transaction?.abort();
        return;
      }
      final database = request.result as web.IDBDatabase;
      database.createObjectStore(_keyStore);
      database.createObjectStore(_recordStore);
    }).toJS;
    request.onsuccess = ((web.Event _) {
      final database = request.result as web.IDBDatabase;
      if (done.isCompleted) {
        database.close();
        return;
      }
      database.onversionchange = ((web.Event _) => database.close()).toJS;
      done.complete(database);
    }).toJS;
    return done.future;
  }

  Future<T> _withDatabase<T>(Future<T> Function(web.IDBDatabase) action) async {
    final database = await _open();
    try {
      return await action(database);
    } finally {
      database.close();
    }
  }

  /// 不在 request.success 时承诺成功；只有完整事务提交后才兑现结果。
  Future<T> _transaction<T>(
    web.IDBDatabase database,
    List<String> stores,
    String mode,
    void Function(web.IDBTransaction, void Function(T)) action,
  ) {
    final transaction = database.transaction(
      stores.map((e) => e.toJS).toList().toJS,
      mode,
    );
    final done = Completer<T>();
    late T result;
    var hasResult = false;
    transaction.oncomplete = ((web.Event _) {
      if (!done.isCompleted) {
        if (hasResult) {
          done.complete(result);
        } else {
          done.completeError(const RememberedLoginException());
        }
      }
    }).toJS;
    transaction.onabort = ((web.Event _) {
      if (!done.isCompleted) {
        done.completeError(const RememberedLoginException());
      }
    }).toJS;
    transaction.onerror = ((web.Event _) {
      // 请求错误默认中止事务，最终失败由 abort 回调统一交付。
    }).toJS;
    try {
      action(transaction, (value) {
        result = value;
        hasResult = true;
      });
    } catch (_) {
      transaction.abort();
    }
    return done.future;
  }

  bool _validCryptoKey(JSAny? value) {
    if (value == null || !value.isA<web.CryptoKey>()) return false;
    final key = value as web.CryptoKey;
    final algorithm = key.algorithm;
    final usages = (key.usages as JSArray<JSString>).toDart
        .map((e) => e.toDart)
        .toSet();
    return !key.extractable &&
        key.type == 'secret' &&
        algorithm.getProperty<JSString>('name'.toJS).toDart == 'AES-GCM' &&
        algorithm.getProperty<JSNumber>('length'.toJS).toDartInt == 256 &&
        usages.contains('encrypt') &&
        usages.contains('decrypt');
  }

  Future<web.CryptoKey> _getOrCreateKey(web.IDBDatabase database) async {
    final candidate = await web.window.crypto.subtle
        .generateKey(
          {'name': 'AES-GCM', 'length': 256}.jsify()!,
          false,
          ['encrypt'.toJS, 'decrypt'.toJS].toJS,
        )
        .toDart;
    if (!_validCryptoKey(candidate)) throw const RememberedLoginException();
    return _transaction<web.CryptoKey>(database, [_keyStore], 'readwrite', (
      transaction,
      setResult,
    ) {
      final store = transaction.objectStore(_keyStore);
      final request = store.get(namespace.toJS);
      request.onsuccess = ((web.Event _) {
        final existing = request.result;
        if (existing == null) {
          // 同仓库 readwrite 事务串行：另一实例已写入时必须选取现有密钥。
          store.add(candidate, namespace.toJS);
          setResult(candidate as web.CryptoKey);
        } else if (_validCryptoKey(existing)) {
          setResult(existing as web.CryptoKey);
        } else {
          transaction.abort();
        }
      }).toJS;
    });
  }

  JSUint8Array _aad(String key) =>
      Uint8List.fromList(utf8.encode(jsonEncode([namespace, key]))).toJS;

  Future<String> _decrypt(String key, JSAny? raw, JSAny? encryptionKey) async {
    if (!_validCryptoKey(encryptionKey) ||
        raw == null ||
        !raw.isA<JSObject>()) {
      throw const RememberedLoginException();
    }
    final record = raw as JSObject;
    final version = record.getProperty<JSAny?>('version'.toJS);
    final iv = record.getProperty<JSAny?>('iv'.toJS);
    final ciphertext = record.getProperty<JSAny?>('ciphertext'.toJS);
    if (version == null ||
        !version.isA<JSNumber>() ||
        (version as JSNumber).toDartInt != 1 ||
        iv == null ||
        !iv.isA<JSUint8Array>() ||
        (iv as JSUint8Array).toDart.length != 12 ||
        ciphertext == null ||
        !ciphertext.isA<JSArrayBuffer>() ||
        (ciphertext as JSArrayBuffer).toDart.lengthInBytes <= 16) {
      throw const RememberedLoginException();
    }
    final plaintext = await web.window.crypto.subtle
        .decrypt(
          {
            'name': 'AES-GCM',
            'iv': iv,
            'additionalData': _aad(key),
            'tagLength': 128,
          }.jsify()!,
          encryptionKey as web.CryptoKey,
          ciphertext,
        )
        .toDart;
    return utf8.decode(
      (plaintext as JSArrayBuffer).toDart.asUint8List(),
      allowMalformed: false,
    );
  }

  @override
  Future<String?> read(String key) async {
    _requireKey(key);
    return _withDatabase((database) async {
      final values = await _transaction<(JSAny?, JSAny?)>(
        database,
        [_keyStore, _recordStore],
        'readonly',
        (transaction, setResult) {
          JSAny? record, encryptionKey;
          final recordRequest = transaction
              .objectStore(_recordStore)
              .get(key.toJS);
          final keyRequest = transaction
              .objectStore(_keyStore)
              .get(namespace.toJS);
          recordRequest.onsuccess = ((web.Event _) {
            record = recordRequest.result;
            setResult((record, encryptionKey));
          }).toJS;
          keyRequest.onsuccess = ((web.Event _) {
            encryptionKey = keyRequest.result;
            setResult((record, encryptionKey));
          }).toJS;
        },
      );
      if (values.$1 == null) return null;
      return _decrypt(key, values.$1, values.$2);
    });
  }

  @override
  Future<Map<String, String>> readAll() => _withDatabase((database) async {
    final values = await _transaction<(List<JSAny?>, List<JSAny?>, JSAny?)>(
      database,
      [_keyStore, _recordStore],
      'readonly',
      (transaction, setResult) {
        var keys = <JSAny?>[], records = <JSAny?>[];
        JSAny? encryptionKey;
        final keyRequest = transaction
            .objectStore(_keyStore)
            .get(namespace.toJS);
        final allKeysRequest = transaction
            .objectStore(_recordStore)
            .getAllKeys();
        final allRecordsRequest = transaction
            .objectStore(_recordStore)
            .getAll();
        void publish() => setResult((keys, records, encryptionKey));
        keyRequest.onsuccess = ((web.Event _) {
          encryptionKey = keyRequest.result;
          publish();
        }).toJS;
        allKeysRequest.onsuccess = ((web.Event _) {
          keys = (allKeysRequest.result as JSArray<JSAny?>).toDart;
          publish();
        }).toJS;
        allRecordsRequest.onsuccess = ((web.Event _) {
          records = (allRecordsRequest.result as JSArray<JSAny?>).toDart;
          publish();
        }).toJS;
      },
    );
    final result = <String, String>{};
    if (values.$1.length != values.$2.length) {
      throw const RememberedLoginException();
    }
    for (var i = 0; i < values.$1.length; i++) {
      final rawKey = values.$1[i];
      if (rawKey == null || !rawKey.isA<JSString>()) {
        throw const RememberedLoginException();
      }
      final key = (rawKey as JSString).toDart;
      _requireKey(key);
      result[key] = await _decrypt(key, values.$2[i], values.$3);
    }
    return result;
  });

  @override
  Future<void> write(String key, String value) async {
    _requireKey(key);
    if (value.isEmpty) throw const RememberedLoginException();
    await _withDatabase((database) async {
      final encryptionKey = await _getOrCreateKey(database);
      final iv = Uint8List(12).toJS;
      web.window.crypto.getRandomValues(iv);
      final ciphertext = await web.window.crypto.subtle
          .encrypt(
            {
              'name': 'AES-GCM',
              'iv': iv,
              'additionalData': _aad(key),
              'tagLength': 128,
            }.jsify()!,
            encryptionKey,
            Uint8List.fromList(utf8.encode(value)).toJS,
          )
          .toDart;
      final record = {
        'version': 1,
        'iv': iv,
        'ciphertext': ciphertext,
      }.jsify()!;
      await _transaction<void>(database, [_recordStore], 'readwrite', (
        transaction,
        setResult,
      ) {
        transaction.objectStore(_recordStore).put(record, key.toJS);
        setResult(null);
      });
    });
  }

  @override
  Future<void> delete(String key) async {
    _requireKey(key);
    await _withDatabase(
      (database) => _transaction<void>(database, [_recordStore], 'readwrite', (
        transaction,
        setResult,
      ) {
        transaction.objectStore(_recordStore).delete(key.toJS);
        setResult(null);
      }),
    );
  }
}
