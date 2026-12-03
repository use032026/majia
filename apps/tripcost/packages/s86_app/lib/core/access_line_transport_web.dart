import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

void Function() listenAccessLineOnline(void Function() onOnline) {
  final listener = ((web.Event _) => onOnline()).toJS;
  web.window.addEventListener('online', listener);
  return () => web.window.removeEventListener('online', listener);
}

Future<String?> fetchAccessLineText(
  Uri uri, {
  Duration timeout = const Duration(seconds: 3),
  Future<void>? cancelled,
}) async {
  final controller = web.AbortController();
  if (cancelled != null) unawaited(cancelled.then((_) => controller.abort()));
  final timer = Timer(timeout, () => controller.abort());
  try {
    final response = await web.window
        .fetch(
          uri.toString().toJS,
          web.RequestInit(
            credentials: 'omit',
            cache: 'no-store',
            redirect: 'error',
            signal: controller.signal,
          ),
        )
        .toDart;
    if (response.status != 200) return null;
    final body = (await response.text().toDart).toDart;
    return body.length <= 262144 ? body : null;
  } catch (_) {
    return null;
  } finally {
    timer.cancel();
  }
}
