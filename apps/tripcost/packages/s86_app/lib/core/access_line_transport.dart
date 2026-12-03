import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

void Function() listenAccessLineOnline(void Function() onOnline) => () {};

Future<String?> fetchAccessLineText(
  Uri uri, {
  Duration timeout = const Duration(seconds: 3),
  Future<void>? cancelled,
}) async {
  final client = http.Client();
  if (cancelled != null) unawaited(cancelled.then((_) => client.close()));
  try {
    return await (() async {
      final response = await client.send(
        http.Request('GET', uri)..followRedirects = false,
      );
      if (response.statusCode != 200) return null;
      final bytes = <int>[];
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > 262144) return null;
        bytes.addAll(chunk);
      }
      return utf8.decode(bytes);
    })().timeout(timeout);
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}
