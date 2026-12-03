import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'funding_fixture.dart';

bool get supportsS86FundingWebView =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

bool get supportsS86RemoteFundingWebView =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

Future<void> openS86FundingWebView(
  BuildContext context, {
  required Uri checkout,
  required bool Function(Uri uri) onNavigation,
  required Listenable validity,
  required bool Function() isCurrent,
  Uri? returnAddress,
  bool localFixture = false,
}) async {
  if (!supportsS86FundingWebView ||
      !_isHttps(checkout) ||
      (returnAddress != null && !_isHttps(returnAddress)) ||
      _matchesReturnPath(checkout, returnAddress) ||
      !isCurrent()) {
    return;
  }
  // Android's standard navigation delegate cannot reject every top-level
  // request before it is sent, including form POST navigation.
  if (!localFixture && !supportsS86RemoteFundingWebView) return;
  final fixture = localFixture ? _fixtureHtml(checkout) : null;
  if ((localFixture && fixture == null) ||
      (!localFixture && checkout.host == S86HostFundingFixture.checkoutHost)) {
    return;
  }

  final navigator = Navigator.of(context);
  late final MaterialPageRoute<void> route;
  route = MaterialPageRoute<void>(
    builder: (_) => _FundingWebView(
      checkout: checkout,
      onNavigation: onNavigation,
      validity: validity,
      isCurrent: isCurrent,
      returnAddress: returnAddress,
      fixture: fixture,
      close: () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (navigator.mounted && route.isActive) navigator.removeRoute(route);
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      },
    ),
  );
  await navigator.push(route);
}

class _FundingWebView extends StatefulWidget {
  const _FundingWebView({
    required this.checkout,
    required this.onNavigation,
    required this.validity,
    required this.isCurrent,
    required this.returnAddress,
    required this.fixture,
    required this.close,
  });

  final Uri checkout;
  final bool Function(Uri uri) onNavigation;
  final Listenable validity;
  final bool Function() isCurrent;
  final Uri? returnAddress;
  final String? fixture;
  final VoidCallback close;

  @override
  State<_FundingWebView> createState() => _FundingWebViewState();
}

class _FundingWebViewState extends State<_FundingWebView> {
  WebViewController? _controller;
  bool _closed = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    widget.validity.addListener(_checkValidity);
    _open();
  }

  Future<void> _open() async {
    if (!_checkValidity()) return;
    try {
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.disabled);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _navigationDecision,
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) _showLoadError();
          },
        ),
      );
      if (!_checkValidity()) return;
      final fixture = widget.fixture;
      if (fixture == null) {
        await controller.loadRequest(widget.checkout);
      } else {
        await controller.loadHtmlString(fixture, baseUrl: 'about:blank');
      }
      if (_checkValidity()) setState(() => _controller = controller);
    } catch (_) {
      _showLoadError();
    }
  }

  NavigationDecision _navigationDecision(NavigationRequest navigation) {
    if (!_checkValidity() || !navigation.isMainFrame) {
      return NavigationDecision.prevent;
    }
    if (widget.fixture != null && navigation.url == 'about:blank') {
      return NavigationDecision.navigate;
    }
    final url = Uri.tryParse(navigation.url);
    if (url == null || !_isHttps(url)) return NavigationDecision.prevent;
    try {
      if (widget.onNavigation(url)) {
        _close();
        return NavigationDecision.prevent;
      }
    } catch (_) {
      return NavigationDecision.prevent;
    }
    return widget.fixture == null &&
            !_matchesReturnPath(url, widget.returnAddress) &&
            url.origin == widget.checkout.origin
        ? NavigationDecision.navigate
        : NavigationDecision.prevent;
  }

  bool _checkValidity() {
    if (!mounted || _closed) return false;
    if (widget.isCurrent()) return true;
    _close();
    return false;
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    widget.close();
  }

  void _showLoadError() {
    if (_checkValidity()) setState(() => _failed = true);
  }

  @override
  void dispose() {
    widget.validity.removeListener(_checkValidity);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(title: const Text('入金确认')),
      body: SafeArea(
        child: _failed
            ? const Center(child: Text('入金确认页面加载失败，请返回后重试。'))
            : controller == null
            ? const Center(child: CircularProgressIndicator())
            : WebViewWidget(controller: controller),
      ),
    );
  }
}

bool _isHttps(Uri uri) =>
    uri.scheme == 'https' &&
    uri.hasAuthority &&
    uri.host.isNotEmpty &&
    !uri.authority.contains('@');

bool _matchesReturnPath(Uri uri, Uri? returnAddress) =>
    returnAddress != null &&
    uri.origin == returnAddress.origin &&
    uri.path == returnAddress.path;

String? _fixtureHtml(Uri checkout) {
  final callback = S86HostFundingFixture.checkoutReturn(checkout);
  if (callback == null) return null;
  final badCallback = callback.replace(
    queryParameters: {'state': '${callback.queryParameters['state']}-invalid'},
  );
  const escape = HtmlEscape(HtmlEscapeMode.attribute);
  final valid = escape.convert(callback.toString());
  final invalid = escape.convert(badCallback.toString());
  return '''<!doctype html>
<html lang="zh-CN">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>本地模拟入金</title>
<style>
body { margin: 32px 22px; font: 17px system-ui, sans-serif; color: #171b24; }
a { display: block; padding: 12px 0; margin-top: 8px; color: #2452a0; }
</style>
<main>
  <h1>本地模拟入金</h1>
  <p>使用测试数据。完成后，宿主查询并显示模拟入金结果。</p>
  <a href="$valid">模拟完成入金</a>
  <a href="$invalid">尝试错误回调</a>
  <a href="https://outside-funding-fixture.invalid/">尝试外部跳转</a>
</main>
</html>''';
}
