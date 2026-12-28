import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../main.dart' show FileRecheckApp;
import '../site_update.dart';
import '../web_startup.dart';

void main() {
  const openH5 = bool.fromEnvironment('FYLTO_H5_STARTUP');
  final useH5 = kDebugMode && openH5 && !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  runApp(
    useH5
        ? const PtdfxStartup(
            nativeBuilder: _nativeHome,
            chooseSide: _forceWebSide,
          )
        : const FileRecheckApp(),
  );
}

Widget _nativeHome(BuildContext _) => const FileRecheckApp();

Future<StartupSide> _forceWebSide() async => StartupSide.a;
