import 'dart:js_interop';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

Widget articleView(
  BuildContext context,
  String document,
  Widget fallback, {
  required String baseUrl,
  required Object viewKey,
}) => HtmlElementView.fromTagName(
  key: ObjectKey(viewKey),
  tagName: 'iframe',
  onElementCreated: (element) {
    final frame = element as web.HTMLIFrameElement;
    frame.setAttribute('sandbox', '');
    frame.setAttribute('title', 'Article');
    frame.style.border = '0';
    frame.style.width = '100%';
    frame.style.height = '100%';
    frame.srcdoc = document.toJS;
  },
);
