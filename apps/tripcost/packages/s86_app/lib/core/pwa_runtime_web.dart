import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

String? pwaInstallPlatform() {
  final navigator = web.window.navigator;
  final standalone = navigator.getProperty<JSBoolean?>('standalone'.toJS);
  if (web.window.matchMedia('(display-mode: standalone)').matches ||
      standalone?.toDart == true) {
    return null;
  }
  final agent = navigator.userAgent.toLowerCase();
  if (RegExp('iphone|ipad|ipod').hasMatch(agent) ||
      (navigator.platform == 'MacIntel' && navigator.maxTouchPoints > 1)) {
    return 'ios';
  }
  return agent.contains('android') ? 'android' : null;
}

String _dismissKey(String packageName, String platform) =>
    'h5-install-guide-dismissed:${packageName.isEmpty ? 'default' : packageName}:$platform';

void setPwaInstallIdentity(String brand) {
  final title = web.document.querySelector(
    'meta[name="apple-mobile-web-app-title"]',
  );
  final icon = web.document.querySelector('link[rel="apple-touch-icon"]');
  title?.setAttribute('content', brand);
  icon?.setAttribute('href', 'assets/assets/images/logo.png');
}

bool pwaInstallDismissed(String packageName, String platform) {
  try {
    return web.window.localStorage.getItem(
          _dismissKey(packageName, platform),
        ) ==
        '1';
  } catch (_) {
    return false;
  }
}

void dismissPwaInstall(String packageName, String platform) {
  try {
    web.window.localStorage.setItem(_dismissKey(packageName, platform), '1');
  } catch (_) {
    // 浏览器禁止存储时仍允许本次隐藏。
  }
}

web.URL _workerScope() => web.URL(web.document.baseURI)
  ..search = ''
  ..hash = '';

Future<void> registerPwaWorker() async {
  final navigator = web.window.navigator;
  if (!navigator.has('serviceWorker')) return;
  final scope = _workerScope();
  try {
    final worker = web.URL('s86-pwa-worker.js', scope.href);
    final registration = await navigator.serviceWorker
        .register(
          worker.href.toJS,
          web.RegistrationOptions(scope: scope.href, updateViaCache: 'none'),
        )
        .toDart;
    Timer.periodic(const Duration(minutes: 10), (_) async {
      if (web.document.visibilityState != 'visible') return;
      try {
        await registration.update().toDart;
      } catch (_) {
        // 后台更新检查失败不影响当前页面。
      }
    });
  } catch (_) {
    // 浏览器可能禁止注册，网站仍可直接使用。
  }
}

Future<void> reinstallCurrentPwa() async {
  final navigator = web.window.navigator;
  if (!navigator.has('serviceWorker')) return;
  final scope = _workerScope();
  final page = web.URL(web.window.location.href);
  try {
    final registration = await navigator.serviceWorker
        .getRegistration(scope.href)
        .toDart;
    // getRegistration 可能返回上级目录的 worker，只注销完全匹配的一项。
    if (registration != null && registration.scope == scope.href) {
      await registration.unregister().toDart;
    }
  } catch (_) {
    // 和 H5 一样，注销失败仍重新加载，浏览器可以继续检查更新。
  }
  page.searchParams.set(
    'sw-reinstall',
    DateTime.now().millisecondsSinceEpoch.toString(),
  );
  web.window.location.replace(page.href);
}
