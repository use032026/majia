import 'dart:convert';

import 'package:stmini_flutter/stmini_flutter.dart';

/// Owns the Future Invest WebView bridge for a single presentation stack.
class FyltoH5WebHost {
  static const homeUrl = 'https://h5.futureinvest.id/polymer/h5app/#/';
  static const h5PackageName = 'com.futureinvest.mt51';
  static final _home = Uri.parse(homeUrl);
  static final _unsafeCharacters = RegExp(r'[\x00-\x20\x7f\\]');

  bool _initialized = false;
  bool _disposed = false;

  Future<void> openHome() async {
    if (_disposed) throw StateError('The H5 host is closed');
    if (!_initialized) {
      StminiFlutter.setWebBridgeHandler(handleBridge);
      await StminiFlutter.initialize(
        bridgeContext: {
          'packageName': h5PackageName,
          'webSecurity': {
            'allowInsecureHTTP': false,
            'bridgeOrigins': [_home.origin],
          },
          'webLoading': {
            'readyEvent': 'futrenapp:startup-complete',
            'failureEvent': 'futrenapp:startup-failed',
          },
        },
      );
      if (_disposed) throw StateError('The H5 host is closed');
      _initialized = true;
    }
    await StminiFlutter.openWeb(homeUrl, showNavigationBar: false);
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
        uri.toString(),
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
