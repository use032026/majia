import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

const _store = 'pending';
Future<web.IDBDatabase>? _opening;

Future<web.IDBDatabase> _open() async {
  final result = Completer<web.IDBDatabase>();
  final request = web.window.indexedDB.open('s86-pending-trades', 1);
  request.onupgradeneeded = ((web.Event _) {
    (request.result as web.IDBDatabase).createObjectStore(_store);
  }).toJS;
  request.onsuccess = ((web.Event _) {
    final database = request.result as web.IDBDatabase;
    if (result.isCompleted) {
      database.close();
      return;
    }
    database.onversionchange = ((web.Event _) {
      database.close();
      _opening = null;
    }).toJS;
    database.onclose = ((web.Event _) {
      _opening = null;
    }).toJS;
    result.complete(database);
  }).toJS;
  void fail(web.Event _) {
    if (!result.isCompleted) {
      result.completeError(StateError('无法打开交易保护存储'));
    }
  }

  request.onerror = fail.toJS;
  request.onblocked = fail.toJS;
  return result.future;
}

String? _legacy(String key) {
  final value = web.window.localStorage.getItem('flutter.$key');
  if (value == null) return null;
  try {
    return jsonDecode(value) as String;
  } catch (_) {
    return '{"unknown":true}';
  }
}

Future<String?> transactPendingTrade(
  String key,
  String? Function(String? current) change,
) async {
  final opening = _opening ??= _open();
  final web.IDBDatabase database;
  try {
    database = await opening;
  } catch (_) {
    if (identical(_opening, opening)) _opening = null;
    rethrow;
  }
  final transaction = database.transaction(_store.toJS, 'readwrite');
  final store = transaction.objectStore(_store);
  final result = Completer<String?>();
  String? after;
  Object? failure;
  StackTrace? stack;
  transaction.oncomplete = ((web.Event _) => result.complete(after)).toJS;
  transaction.onabort = ((web.Event _) {
    result.completeError(failure ?? StateError('交易保护存储事务未完成'), stack);
  }).toJS;
  final request = store.get(key.toJS);
  request.onsuccess = ((web.Event _) {
    try {
      final stored = (request.result as JSString?)?.toDart;
      final before = switch (stored) {
        'null' => null,
        null => _legacy(key),
        _ => stored,
      };
      after = change(before);
      if (stored != null && before == after) return;
      if (after != null) {
        store.put(after!.toJS, key.toJS);
      } else if (before != null) {
        // A prior client version's record must never revive after a confirmed
        // clear. Keep a marker only where the legacy value still exists.
        if (_legacy(key) != null) {
          store.put('null'.toJS, key.toJS);
        } else {
          store.delete(key.toJS);
        }
      }
    } catch (error, trace) {
      failure = error;
      stack = trace;
      transaction.abort();
    }
  }).toJS;
  return result.future;
}
