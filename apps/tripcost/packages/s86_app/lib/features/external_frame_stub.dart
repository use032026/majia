import 'package:flutter/widgets.dart';

Uri externalAppBaseUri() => Uri.base;

void replaceWithExternalPage(Uri url) {
  throw UnsupportedError('此平台不支持浏览器整页跳转。');
}

Widget externalFrame({
  required String url,
  required String title,
  String language = 'en-US',
  required bool bridgeAllowed,
  required String nonce,
  required Future<Map<String, dynamic>?> Function(Map<String, dynamic>)
  onMessage,
  ValueChanged<Object>? onFrameCreated,
  ValueChanged<void Function(Map<String, dynamic>)>? onBridgeSender,
}) => const SizedBox.shrink();
