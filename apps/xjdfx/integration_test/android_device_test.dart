// Run on an isolated emulator only. This probe intentionally replaces the
// test package's reminder queue and requires system picker interaction.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xjdfx/media/files.dart';
import 'package:xjdfx/ui.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android notification queue and document writer',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: Text('XJDFX · Android QA'))),
        ),
      );
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await deviceRequest('authorize'), isTrue);
      expect(await deviceRequest('clear'), isTrue);
      const key = 'xjdfx-smoke';
      Future<bool> schedule(int seconds) => deviceRequest('remind', {
        'id': key,
        'time': DateTime.now().millisecondsSinceEpoch / 1000 + seconds,
        'body': '隐私测试标记 private-marker',
      });
      expect(await schedule(120), isTrue);
      expect(await schedule(-1), isTrue);
      expect(await schedule(8), isTrue);
      debugPrint('XJDFX-ALARM ready');
      await Future<void>.delayed(const Duration(seconds: 25));
      expect(await deviceRequest('clear'), isTrue);
      debugPrint('XJDFX-ALARM cleared');
      final data = Uint8List(16 * 1024 * 1024);
      for (var i = 0; i < data.length; i += 4096) {
        data[i] = (i ~/ 4096) % 251;
      }
      debugPrint('XJDFX-DOCUMENT cancel');
      expect(await saveLocalFile('cancel.bin', data), isFalse);
      debugPrint('XJDFX-DOCUMENT save');
      expect(await saveLocalFile('sample.bin', data), isTrue);
      final dir = await getTemporaryDirectory();
      expect(
        dir.listSync().where(
          (f) => f.path.split('/').last.startsWith('XJDFX-out-save-'),
        ),
        isEmpty,
      );
      debugPrint('XJDFX-DOCUMENT complete');
    },
    skip:
        !Platform.isAndroid ||
        !const bool.fromEnvironment('XJDFX_TEST_SANDBOX'),
  );
}
