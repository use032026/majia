import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

class Preferences extends ChangeNotifier {
  Preferences(this.file);
  final File file;
  bool ready = false;
  String? language;
  ThemeMode appearance = ThemeMode.system;
  static Locale match(Locale? locale) => locale?.languageCode == 'zh'
      ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')
      : const Locale('en');
  Future<void> load() async {
    try {
      final data = jsonDecode(await file.readAsString()) as Map;
      ready = data['seen'] == true;
      language = ['en', 'zh'].contains(data['language'])
          ? data['language'] as String
          : null;
      appearance = ThemeMode.values.firstWhere(
        (i) => i.name == data['appearance'],
        orElse: () => ThemeMode.system,
      );
    } on FileSystemException {
      return;
    } on FormatException {
      return;
    } on TypeError {
      return;
    }
  }

  Future<void> change({String? locale, ThemeMode? mode, bool? seen}) async {
    final l = locale == 'system' ? null : (locale ?? language);
    final m = mode ?? appearance;
    final complete = seen ?? ready;
    final tmp = File('${file.path}.writing');
    await tmp.writeAsString(
      jsonEncode({
        'seen': complete,
        'language': ?l,
        if (m != ThemeMode.system) 'appearance': m.name,
      }),
      flush: true,
    );
    await tmp.rename(file.path);
    ready = complete;
    language = l;
    appearance = m;
    notifyListeners();
  }
}
