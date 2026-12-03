import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_scope.dart';
import 'article_view_native.dart'
    if (dart.library.js_interop) 'article_view_web.dart'
    as platform;

final Future<String> _articleFont = rootBundle
    .load('packages/s86_app/assets/fonts/SourceHanSansCN.ttf')
    .then(
      (bytes) => base64Encode(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      ),
    );

/// 保留服务端文章的段落、强调、列表、链接与图片，正文不接入业务桥。
class S86ArticleView extends StatefulWidget {
  const S86ArticleView({
    super.key,
    required this.title,
    required this.metadata,
    required this.html,
    required this.fallback,
  });
  final String title, metadata, html;
  final Widget fallback;
  @override
  State<S86ArticleView> createState() => _S86ArticleViewState();
}

class _S86ArticleViewState extends State<S86ArticleView> {
  Object? _inputs;
  String _document = '';
  Object _viewKey = Object();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = (
      background: theme.scaffoldBackgroundColor,
      foreground: theme.colorScheme.onSurface,
      subtitle:
          theme.textTheme.bodySmall?.color ??
          theme.colorScheme.onSurfaceVariant,
      link: theme.colorScheme.primary,
    );
    final base = AppScope.of(context).h5BaseUrl;
    final inputs = (widget.title, widget.metadata, widget.html, base, colors);
    String color(Color value) =>
        '#${value.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';
    return FutureBuilder<String>(
      future: _articleFont,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return widget.fallback;
        if (_inputs != inputs) {
          const escape = HtmlEscape();
          final baseHref = escape.convert(base.endsWith('/') ? base : '$base/');
          final document =
              '''<!doctype html><html><head><base href="$baseHref"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="script-src 'none'; style-src 'unsafe-inline'; img-src https: http: data:; object-src 'none'; frame-src 'none'"><style>
html,body{margin:0;padding:0;background:${color(colors.background)};color:${color(colors.foreground)};font-family:Arial,'Noto Sans CJK SC',sans-serif;overflow-wrap:anywhere}
article{padding:12px 15px 16px}h1{font-size:18px;line-height:1.25;font-weight:700;margin:0}.meta{font-size:12px;line-height:18px;color:${color(colors.subtitle)};margin:10px 0 16px;display:flex;justify-content:space-between;gap:12px}.content{font-size:14px;line-height:1.6}.content img{max-width:100%;height:auto;border-radius:8px}.content p{margin:0 0 .5em}.content a{color:${color(colors.link)}}.content table{max-width:100%;border-collapse:collapse}.content pre{white-space:pre-wrap}
</style></head><body><article><h1>${escape.convert(widget.title)}</h1><div class="meta">${widget.metadata}</div><div class="content">${widget.html}</div></article></body></html>''';
          final font =
              '@font-face{font-family:SourceHanSansCN;src:url(data:font/ttf;base64,${snapshot.data}) format("truetype")}html,body{font-family:SourceHanSansCN,Arial,sans-serif}';
          _document = document.replaceFirst('</style>', '$font</style>');
          _inputs = inputs;
          _viewKey = Object();
        }
        return platform.articleView(
          context,
          _document,
          widget.fallback,
          baseUrl: base,
          viewKey: _viewKey,
        );
      },
    );
  }
}
