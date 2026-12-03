import 'dart:typed_data';

void downloadPosterPng(
  Uint8List bytes,
  String filename, {
  String mimeType = 'image/png',
}) {
  throw UnsupportedError('此平台不支持浏览器下载。');
}
