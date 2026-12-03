import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

/// The platform checks the sender and delivers the response to its document.
class NativeBusinessBridge {
  NativeBusinessBridge._(this._id)
    : _requests = MethodChannel('s86/business_webview/$_id');

  static const _host = MethodChannel('s86/business_webview');
  final int _id;
  final MethodChannel _requests;

  static Future<NativeBusinessBridge?> attach(
    WebViewController controller,
    Uri initial,
    Future<String?> Function(Object?) onMessage, {
    required bool waitForDocument,
  }) async {
    final platform = controller.platform;
    final id = switch (platform) {
      AndroidWebViewController() => platform.webViewIdentifier,
      WebKitWebViewController() => platform.webViewIdentifier,
      _ => null,
    };
    if (id == null) return null;
    final bridge = NativeBusinessBridge._(id);
    bridge._requests.setMethodCallHandler((call) async {
      return call.method == 'message' ? onMessage(call.arguments) : null;
    });
    try {
      if (await _host.invokeMethod<bool>('attach', {
            'id': id,
            'origin': initial.origin,
            'script': _documentBridge(jsonEncode(initial.origin)),
            'waitForDocument': waitForDocument,
          }) ==
          true) {
        return bridge;
      }
    } on PlatformException {
      // Provider without a frame-aware channel falls back to the existing host.
    } on MissingPluginException {
      // Flutter test and desktop hosts may not register the native binding.
    }
    await bridge.detach();
    return null;
  }

  Future<void> detach() async {
    _requests.setMethodCallHandler(null);
    try {
      await _host.invokeMethod<void>('detach', {'id': _id});
    } on PlatformException {
      // The native WebView can already have been disposed.
    } on MissingPluginException {
      // There is no native binding to remove.
    }
  }

  static String encodeReply(String documentId, String url, Object reply) =>
      jsonEncode({'documentId': documentId, 'current': url, 'reply': reply});

  static String dispatchScript(String encoded) =>
      'window.__s86BusinessReceive?.(${jsonEncode(encoded)});';

  static String eventScript(String method, String url) =>
      'window.__s86BusinessEvent?.(${jsonEncode(method)},${jsonEncode(url)});';
}

String _documentBridge(String origin) =>
    'if (location.origin === $origin) $_installDocumentBridge';

const _installDocumentBridge = r'''
(() => {
  if (window !== window.top) return;
  const handlers = window.webkit?.messageHandlers;
  const ios = handlers?.S86BusinessBridge;
  const host = ios || window.S86BusinessBridge;
  if (!host) return;
  const documentUrl = location.href;
  const documentId = Array.from(crypto.getRandomValues(new Uint8Array(16)),
    byte => byte.toString(16).padStart(2, '0')).join('');
  let active = true;
  window.addEventListener('pagehide', () => active = false);
  window.addEventListener('pageshow', () => active = true);
  const receive = raw => {
    if (!raw || !active) return;
    const value = JSON.parse(raw);
    if (value.documentId !== documentId || value.current !== location.href) return;
    const callback = window.CMSJsCallBack || window.CMSCallJsMessage;
    if (typeof callback === 'function') callback(value.reply);
  };
  const event = (method, url) => {
    if (!active || url !== location.href) return;
    const callback = window.CMSCallJsMessage || window.CMSJsCallBack;
    if (typeof callback === 'function') callback({method});
  };
  Object.defineProperties(window, {
    __s86BusinessReceive: {value: receive},
    __s86BusinessEvent: {value: event},
    CMSScriptMessageChannel: {value: Object.freeze({postMessage(value) {
      if (!active) return;
      const message = typeof value === 'string' ? JSON.parse(value) : value;
      const packed = JSON.stringify({documentId, document: documentUrl,
        current: location.href, message});
      if (ios) host.postMessage(packed).then(receive).catch(() => {});
      else host.postMessage(packed);
    }})}
  });
  if (ios) {
    Object.defineProperty(handlers, 'CMSScriptMessageChannel', {
      value: window.CMSScriptMessageChannel
    });
  } else {
    host.onmessage = event => receive(event.data);
  }
})();
''';
