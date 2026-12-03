import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

typedef PwaPushListener = bool Function(Map<String, dynamic> message);

@JS('s86PwaPush.prepare')
external JSPromise<JSAny?> _prepare(
  JSString owner,
  JSString recipient,
  JSAny? config,
  JSString vapid,
);

@JS('s86PwaPush.bind')
external JSPromise<JSBoolean> _bind(
  JSString owner,
  JSString ticket,
  JSBoolean ack,
);

@JS('s86PwaPush.clear')
external JSPromise<JSAny?> _clear(JSString owner);

@JS('s86PwaPush.acceptMessage')
external JSBoolean _acceptMessage(web.MessageEvent event);

@JS('s86PwaPush.takeClick')
external JSPromise<JSAny?> _takeClick(JSString owner);

class PwaPushTransport {
  PwaPushTransport(this.onMessage) {
    if (!_supported) return;
    _listener = ((web.Event raw) {
      if (!_loaded || _disposed) return;
      final event = raw as web.MessageEvent;
      if (!_acceptMessage(event).toDart) return;
      final accepted = _deliver(event.data);
      for (final port in event.ports.toDart) {
        port.postMessage(accepted.toJS);
        port.close();
      }
    }).toJS;
    web.window.navigator.serviceWorker.addEventListener('message', _listener);
  }

  static Future<bool>? _loading;
  static bool _loaded = false;
  final PwaPushListener onMessage;
  JSFunction? _listener;
  bool _disposed = false;

  bool get _supported =>
      web.window.isSecureContext && web.window.navigator.has('serviceWorker');

  static Future<bool> _load() async {
    final uri = web.URL('s86-pwa-push.js', web.document.baseURI);
    if (uri.origin != web.window.location.origin) return false;
    final result = Completer<bool>();
    final script =
        web.document.createElement('script') as web.HTMLScriptElement;
    script.src = uri.href;
    script.onload = ((web.Event _) {
      _loaded = true;
      result.complete(true);
    }).toJS;
    script.onerror = ((web.Event _) => result.complete(false)).toJS;
    web.document.head?.appendChild(script);
    final ready = await result.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => false,
    );
    if (!ready) {
      script.remove();
      _loading = null;
    }
    return ready;
  }

  Future<({String ticket, String token})?> prepare(
    String owner,
    String recipient,
    Map<String, dynamic> config,
    String vapid,
  ) async {
    if (!_supported || _disposed || vapid.isEmpty) return null;
    try {
      if (!await (_loading ??= _load()) || _disposed) return null;
      final prepared = (await _prepare(
        owner.toJS,
        recipient.toJS,
        config.jsify(),
        vapid.toJS,
      ).toDart)?.dartify();
      if (prepared is! Map ||
          prepared['ticket'] is! String ||
          prepared['token'] is! String) {
        return null;
      }
      return (
        ticket: prepared['ticket'] as String,
        token: prepared['token'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> bind(String owner, String ticket) async {
    if (_disposed || !_loaded) return false;
    try {
      final bound = (await _bind(
        owner.toJS,
        ticket.toJS,
        true.toJS,
      ).toDart).toDart;
      if (bound && !_disposed) {
        unawaited(
          _takeClick(owner.toJS).toDart
              .then<void>((raw) {
                _deliver(raw);
              })
              .catchError((_) {}),
        );
      }
      return bound;
    } catch (_) {
      return false;
    }
  }

  Future<void> clear(String owner) async {
    if (!_loaded) return;
    try {
      await _clear(owner.toJS).toDart;
    } catch (_) {
      // 设备可能离线；下一次账户注册仍必须取得 worker 的新租约。
    }
  }

  bool _deliver(JSAny? raw) {
    final data = raw?.dartify();
    if (data is Map && !_disposed) {
      return onMessage(Map<String, dynamic>.from(data));
    }
    return false;
  }

  void dispose() {
    _disposed = true;
    final listener = _listener;
    if (listener != null) {
      web.window.navigator.serviceWorker.removeEventListener(
        'message',
        listener,
      );
    }
  }
}
