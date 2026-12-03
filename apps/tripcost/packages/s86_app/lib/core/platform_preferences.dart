import 'dart:ui' show Locale;

export 'platform_timezone_native.dart'
    if (dart.library.js_interop) 'platform_timezone_web.dart';

String platformLocale(Iterable<Locale> preferred, Iterable<Locale> supported) {
  for (final locale in preferred) {
    final tag = locale.toLanguageTag();
    if (tag == 'zh-Hans') return 'zh-CN';
    if (tag == 'zh-Hant') return 'zh-TW';
    final exact = supported
        .where((value) => value.toLanguageTag() == tag)
        .firstOrNull;
    if (exact != null) return exact.toLanguageTag();
    final language = supported
        .where((value) => value.languageCode == locale.languageCode)
        .firstOrNull;
    if (language != null) return language.toLanguageTag();
  }
  return 'zh-CN';
}
