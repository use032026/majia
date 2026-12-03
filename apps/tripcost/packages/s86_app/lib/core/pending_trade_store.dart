import 'dart:convert';
import 'dart:math';

import 'pending_trade_storage_native.dart'
    if (dart.library.js_interop) 'pending_trade_storage_web.dart';

/// A reservation is durable before the caller can send a trade command.
class PendingTradeStore {
  static const _maxIdleRecords = 8;
  final records = <String, Map<String, dynamic>>{};
  final _leases = <String, int>{};
  static final _random = Random.secure();

  /// Keep the in-memory snapshot while a page or reconciliation owns this key.
  void Function() retain(String key) {
    _leases.update(key, (count) => count + 1, ifAbsent: () => 1);
    var released = false;
    return () {
      if (released) return;
      released = true;
      final count = _leases[key]!;
      if (count == 1) {
        _leases.remove(key);
        _trimIdle();
      } else {
        _leases[key] = count - 1;
      }
    };
  }

  void _trimIdle() {
    if (records.length <= _maxIdleRecords) return;
    final idle = records.keys
        .where((key) => !_leases.containsKey(key))
        .toList(growable: false);
    for (final key in idle.take(max(0, idle.length - _maxIdleRecords))) {
      records.remove(key);
    }
  }

  static String? operationId(Map<String, dynamic>? record) =>
      record?['operation_id'] as String?;

  static String _newId() =>
      base64Url.encode(List.generate(18, (_) => _random.nextInt(256)));

  static Map<String, dynamic> _decode(String value) {
    Map<String, dynamic> record;
    try {
      record = Map<String, dynamic>.from(jsonDecode(value) as Map);
    } catch (_) {
      record = {'unknown': true};
    }
    if (record['operation_id'] is! String ||
        (record['operation_id'] as String).isEmpty) {
      record['operation_id'] = _newId();
    }
    return record;
  }

  Future<Map<String, dynamic>?> _change(
    String key,
    Map<String, dynamic>? Function(Map<String, dynamic>?) change,
  ) async {
    final storageKey = 's86.pendingTrade.${Uri.encodeComponent(key)}';
    final result = await transactPendingTrade(storageKey, (value) {
      final next = change(value == null ? null : _decode(value));
      return next == null ? null : jsonEncode(next);
    });
    records.remove(key);
    if (result == null) return null;
    final snapshot = _decode(result);
    records[key] = snapshot;
    _trimIdle();
    return snapshot;
  }

  Future<void> load(String key) async {
    await _change(key, (current) => current);
  }

  Future<String?> reserve(String key, Map<String, dynamic> value) async {
    final id = _newId();
    final result = await _change(
      key,
      (current) => current ?? {...value, 'operation_id': id},
    );
    return operationId(result) == id ? id : null;
  }

  Future<Map<String, dynamic>> save(
    String key,
    String id,
    Map<String, dynamic> value, {
    Map<String, dynamic>? expected,
  }) async {
    final encoded = expected == null ? null : jsonEncode(expected);
    var updated = false;
    final result = await _change(key, (current) {
      updated =
          operationId(current) == id &&
          (encoded == null || jsonEncode(current) == encoded);
      return updated ? {...value, 'operation_id': id} : current;
    });
    if (!updated) {
      throw StateError('交易查询记录已变化，请核对当前记录');
    }
    return result!;
  }

  Future<bool> clear(
    String key,
    String id, {
    Map<String, dynamic>? expected,
  }) async {
    final encoded = expected == null ? null : jsonEncode(expected);
    final result = await _change(key, (current) {
      final matches =
          operationId(current) == id &&
          (encoded == null || jsonEncode(current) == encoded);
      return matches ? null : current;
    });
    return result == null;
  }
}
