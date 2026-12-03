import 'dart:js_interop';
import 'package:web/web.dart' as web;

void Function() listenInboxPageShow(void Function() refresh) {
  final listener = ((web.Event _) => refresh()).toJS;
  web.window.addEventListener('pageshow', listener);
  return () => web.window.removeEventListener('pageshow', listener);
}
