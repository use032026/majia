import 'dart:js_interop';

@JS('Intl.DateTimeFormat')
extension type _DateTimeFormat._(JSObject _) implements JSObject {
  external _DateTimeFormat();
  external _DateTimeOptions resolvedOptions();
}

extension type _DateTimeOptions._(JSObject _) implements JSObject {
  external JSString? get timeZone;
}

Future<String?> platformTimezone() async {
  try {
    final value = _DateTimeFormat().resolvedOptions().timeZone?.toDart;
    if (value != null && value.isNotEmpty) return value;
  } catch (_) {
    // 浏览器禁用 Intl 时与 H5 一样使用系统 UTC 偏移。
  }
  final minutes = DateTime.now().timeZoneOffset.inMinutes;
  final hours = minutes % 60 == 0 ? minutes ~/ 60 : minutes / 60;
  return 'UTC${minutes >= 0 ? '+' : ''}$hours';
}
