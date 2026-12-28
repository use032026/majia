import 'dart:convert';

import 'package:stmini_flutter/stmini_flutter.dart';

/// Owns the Future Invest WebView bridge for a single presentation stack.
class AstfxH5WebHost {
  static const homeUrl = 'https://h5.futureinvest.id/polymer/h5app/#/';
  static const h5PackageName = 'com.futureinvest.mt51';
  // The Flutter first frame waits for these two native replies. WebKit has
  // its own deadline for loading the H5 document after presentation.
  static const _nativeReplyTimeout = Duration(seconds: 10);
  static final _home = Uri.parse(homeUrl);
  static const _commonPath = '/polymer/common/';
  static const _proxyCommonPath = '/h5.futureinvest$_commonPath';
  static const _customerRoutes = {'/alipay', '/identity', '/bank'};
  static final _unsafeCharacters = RegExp(r'[\x00-\x20\x7f\\]');

  // This is host code, never taken from the open request. The H5 router
  // recognizes a back navigation to the marked root as a native child pop.
  static final _customerPageScript =
      '''
(() => {
  if (location.origin !== ${jsonEncode(_home.origin)}) return;
  const isCustomerPage = loc => {
    const route = loc.hash.slice(1).split('?')[0];
    return loc.origin === location.origin && loc.pathname === '$_commonPath'
      && ${jsonEncode(_customerRoutes.toList())}.includes(route.endsWith('/') ? route.slice(0, -1) : route);
  };
  const isWrapper = loc => {
    if (loc.pathname !== ${jsonEncode(_home.path)} || !loc.hash.startsWith('#/webview?')) return false;
    const params = new URLSearchParams(loc.hash.split('?')[1]);
    if (params.get('__mini_route_child') !== '1') return false;
    try { return isCustomerPage(new URL(params.get('url'))); }
    catch { return false; }
  };
  if (window === top) {
    if (!isWrapper(location) || history.length > 1) return;
    const entry = location.href;
    history.replaceState(null, '', '#/?__mini_route_child=1');
    history.pushState(null, '', entry);
    return;
  }
  // Only the top document can use the native bridge. Let common detect its
  // parent and request the current V2 session and language from that parent.
  if (parent !== top || !window.frameElement || !isCustomerPage(location)
      || !isWrapper(parent.location)) return;
  delete window.CMSScriptMessageChannel;
  const handlers = window.webkit?.messageHandlers;
  if (handlers?.CMSScriptMessageChannel) {
    Object.defineProperty(handlers, 'CMSScriptMessageChannel', {value: undefined});
    // WebKit can recreate its JS wrappers after garbage collection. Keep
    // the masked handler namespace alive for this frame's entire lifetime.
    Object.defineProperty(window, Symbol('STMini frame handlers'), {value: handlers});
  }
})();
''';

  bool _initialized = false;
  bool _disposed = false;

  Future<void> openHome() async {
    if (_disposed) throw StateError('The H5 host is closed');
    if (!_initialized) {
      StminiFlutter.setWebBridgeHandler(handleBridge);
      final initialization = StminiFlutter.initialize(
        bridgeContext: {
          'packageName': h5PackageName,
          'sameOriginFrameScript': _customerPageScript,
          'webSecurity': {
            'allowInsecureHTTP': false,
            'bridgeOrigins': [_home.origin],
          },
          'webLoading': {
            // Bootstrap can finish before the home route has painted.
            'readyEvent': 'futrenapp:first-content-ready',
            'failureEvent': 'futrenapp:startup-failed',
            'languageStorage': {
              'valueKey': 'language',
              'manualKey': 'language_user_set',
            },
          },
        },
      );
      // A late initialize reply must not open a second page after a retry.
      await initialization.timeout(_nativeReplyTimeout);
      if (_disposed) throw StateError('The H5 host is closed');
      _initialized = true;
    }
    await StminiFlutter.openWeb(
      homeUrl,
      showNavigationBar: false,
    ).timeout(_nativeReplyTimeout);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    StminiFlutter.setWebBridgeHandler(null);
  }

  Future<Map<String, dynamic>> handleBridge(WebBridgeRequest request) async {
    if (_disposed) return _failure('网页宿主已关闭');
    final origin = _httpsUri(request.origin);
    if (origin == null) return _failure('网页来源无效');
    final isHome = origin.origin == _home.origin;
    try {
      switch (request.method) {
        case 'applog':
          // Acknowledge diagnostics without logging page-controlled data.
          return _success();
        case 'close':
          await StminiFlutter.closeWeb();
          return _success();
        case 'web_notifySessionChanged':
          if (!isHome) return _failure('当前网页不能通知会话变更');
          final reason = request.params['reason'];
          if (reason != null && reason is! String) {
            return _failure('会话通知参数无效');
          }
          final count = await StminiFlutter.notifyWebSessionChanged(
            switch (reason) {
              'login' => 'login',
              'logout' => 'logout',
              _ => 'sessionChanged',
            },
          );
          return _success({'notified': count});
        case 'open':
          if (!isHome) return _failure('当前网页不能打开应用路由');
          return await _openRoute(request.params);
        default:
          return _failure('网页请求不受支持');
      }
    } catch (_) {
      return _failure('原生网页操作失败');
    }
  }

  Future<Map<String, dynamic>> _openRoute(Map<String, dynamic> params) async {
    final router = params['router'];
    if (router is! String ||
        !router.startsWith('/') ||
        router.startsWith('//') ||
        _unsafeCharacters.hasMatch(router)) {
      return _failure('网页路由无效');
    }

    if (router == '/web') {
      final link = params['link'];
      final uri = link is String ? _httpsUri(link) : null;
      final title = params['title'];
      if (uri == null || (title != null && title is! String)) {
        return _failure('网页地址无效');
      }
      final showNavigationBar = switch (params['isNeedNavigationBar']) {
        true || 1 || '1' || 'true' || 'yes' => true,
        _ => false,
      };
      await StminiFlutter.openWeb(
        (_customerPage(uri) ?? uri).toString(),
        title: title as String?,
        showNavigationBar: showNavigationBar,
      );
      return _success();
    }

    final routeParams = Map<String, dynamic>.from(params)..remove('methodId');
    if (router == '/login' || router == '/mine/login') {
      routeParams['isBack'] = '1';
    }
    final encoded = base64Url
        .encode(utf8.encode(jsonEncode(routeParams)))
        .replaceAll('=', '');
    final url = _home.replace(
      fragment:
          '/?__mini_child=1&__mini_route_child=1&__mini_open_route=$encoded',
    );
    await StminiFlutter.openWeb(url.toString(), showNavigationBar: false);
    return _success();
  }

  // Like Trip Delta, keep a separate WebView and restrict raw storage to the
  // homepage origin. V2 sessions belong to the H5 parent, which authorizes its
  // same-origin common iframe via getCustomerPageSession.
  static Uri? _customerPage(Uri link) {
    final path = link.path.endsWith('/') ? link.path : '${link.path}/';
    final direct = link.origin == _home.origin && path == _commonPath;
    final proxy =
        link.port == 443 && path == _proxyCommonPath && _isIpv4(link.host);
    if (!direct && !proxy) return null;
    final route = link.fragment.split('?').first;
    if (!_customerRoutes.contains(route.replaceFirst(RegExp(r'/$'), ''))) {
      return null;
    }

    // The selected IP can change. Never grant that origin a native session
    // or forward it as the iframe destination.
    final page = _home.replace(
      path: _commonPath,
      query: link.hasQuery ? link.query : null,
      fragment: link.fragment,
    );
    return _home.replace(
      fragment:
          '/webview?url=${Uri.encodeComponent(page.toString())}&__mini_route_child=1',
    );
  }

  static bool _isIpv4(String host) {
    try {
      Uri.parseIPv4Address(host);
      return true;
    } on FormatException {
      return false;
    }
  }

  static Uri? _httpsUri(String value) {
    if (_unsafeCharacters.hasMatch(value)) return null;
    final uri = Uri.tryParse(value);
    return uri != null &&
            uri.scheme == 'https' &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  static Map<String, dynamic> _success([Map<String, dynamic>? data]) => {
    'code': '1',
    'data': data ?? <String, dynamic>{},
  };

  static Map<String, dynamic> _failure(String message) => {
    'code': '0',
    'data': {'msg': message},
  };
}
