import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'h5_attribution.dart';
import 'runtime_config.dart';

H5Attribution? deployedAttribution(
  RuntimeConfig config,
  Uri entry,
  int openedAt,
) {
  try {
    final apple = web.window
        .getProperty<JSObject?>('webkit'.toJS)
        ?.getProperty<JSObject?>('messageHandlers'.toJS);
    const channel = 'CMSScriptMessageChannel';
    bool available(JSObject? scope) {
      final handler = scope?.getProperty<JSObject?>(channel.toJS);
      return handler
              ?.getProperty<JSAny?>('postMessage'.toJS)
              .typeofEquals('function') ??
          false;
    }

    if (available(apple) || available(web.window)) return null;
    final browserConfig = web.window.getProperty<JSObject?>(
      '__APP_CONFIG__'.toJS,
    );
    final provisioned = browserConfig
        ?.getProperty<JSString?>('LINKFORTY_SDK_ORIGIN'.toJS)
        ?.toDart;
    const override = String.fromEnvironment('LINKFORTY_SDK_ORIGIN');
    final origin = override.isEmpty ? provisioned ?? '' : override;
    if (origin.trim().isEmpty) return null;
    final navigator = web.window.navigator;
    final ua = navigator.userAgent;
    final platform = switch (ua.toLowerCase()) {
      final ua when RegExp(r'harmonyos|openharmony|\bohos\b').hasMatch(ua) =>
        'harmony',
      final ua
          when RegExp(r'ipad|iphone|ipod').hasMatch(ua) ||
              navigator.platform == 'MacIntel' &&
                  navigator.maxTouchPoints > 1 =>
        'ios',
      final ua when ua.contains('android') => 'android',
      final ua when ua.contains('windows') => 'windows',
      final ua when RegExp(r'macintosh|mac os x').hasMatch(ua) => 'macos',
      '' => 'unknown',
      _ => 'other',
    };
    return H5Attribution(
      origin: origin,
      entry: entry,
      openedAt: openedAt,
      packageName: config.packageName,
      version: config.version,
      platform: platform,
      post: _post,
    );
  } catch (_) {
    return null;
  }
}

Future<AttributionResponse> _post(Uri endpoint, String body) async {
  final controller = web.AbortController();
  final timeout = Timer(const Duration(seconds: 5), () => controller.abort());
  try {
    final headers = web.Headers()..set('Content-Type', 'application/json');
    final response = await web.window
        .fetch(
          endpoint.toString().toJS,
          web.RequestInit(
            method: 'POST',
            headers: headers,
            body: body.toJS,
            credentials: 'omit',
            referrerPolicy: 'no-referrer',
            redirect: 'error',
            signal: controller.signal,
          ),
        )
        .toDart;
    final data = response.status == 200
        ? jsonDecode((await response.text().toDart).toDart)
        : null;
    return (status: response.status, data: data);
  } finally {
    timeout.cancel();
  }
}

String _inviteKey(String packageName) => 's86.invite_code:$packageName';

String rememberedInviteCode(String packageName) {
  try {
    return web.window.sessionStorage.getItem(_inviteKey(packageName)) ?? '';
  } catch (_) {
    return '';
  }
}

void rememberInviteCode(String packageName, String code) {
  try {
    web.window.sessionStorage.setItem(_inviteKey(packageName), code);
  } catch (_) {
    // An unavailable web store must not prevent opening an invitation.
  }
}
