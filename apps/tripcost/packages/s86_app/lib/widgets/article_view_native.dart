import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 's86_widgets.dart';

Widget articleView(
  BuildContext context,
  String document,
  Widget fallback, {
  required String baseUrl,
  required Object viewKey,
}) {
  if (WebViewPlatform.instance == null ||
      ![
        TargetPlatform.android,
        TargetPlatform.iOS,
      ].contains(defaultTargetPlatform)) {
    return fallback;
  }
  return _Article(document: document, baseUrl: baseUrl);
}

class _Article extends StatefulWidget {
  const _Article({required this.document, required this.baseUrl});
  final String document, baseUrl;
  @override
  State<_Article> createState() => _ArticleState();
}

class _ArticleState extends State<_Article> {
  late final WebViewController _controller;
  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.disabled)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri?.scheme == 'about' || uri?.scheme == 'data') {
              return NavigationDecision.navigate;
            }
            if (mounted &&
                request.isMainFrame &&
                ['http', 'https'].contains(uri?.scheme)) {
              unawaited(openLink(context, request.url));
            }
            return NavigationDecision.prevent;
          },
        ),
      );
    _loadDocument();
  }

  void _loadDocument() => unawaited(
    _controller.loadHtmlString(widget.document, baseUrl: widget.baseUrl),
  );

  @override
  void didUpdateWidget(covariant _Article oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document != widget.document ||
        oldWidget.baseUrl != widget.baseUrl) {
      _loadDocument();
    }
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);
}
