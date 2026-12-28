import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'file_app.dart' as files;
import 'web_startup.dart';

export 'file_app.dart' show FileRecheckApp;

bool get supportsPtdfxWebStartup =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

void main() {
  if (supportsPtdfxWebStartup) {
    runApp(PtdfxStartup(nativeBuilder: (_) => const files.FileRecheckApp()));
    return;
  }
  files.main();
}
