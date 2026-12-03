import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

void downloadPosterPng(
  Uint8List bytes,
  String filename, {
  String mimeType = 'image/png',
}) {
  final blob = web.Blob(
    <JSAny>[bytes.toJS].toJS,
    web.BlobPropertyBag(type: mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = filename;
  try {
    web.document.body?.append(anchor);
    anchor.click();
  } finally {
    anchor.remove();
    // 允许浏览器在下一轮事件循环接管文件，再回收临时地址。
    Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
  }
}
