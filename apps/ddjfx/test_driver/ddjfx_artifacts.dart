import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() async {
  final output = Platform.environment['DDJFX_EVIDENCE_DIR'];
  await integrationDriver(
    timeout: const Duration(minutes: 3),
    responseDataCallback: output == null
        ? null
        : (data) async {
            final directory = await Directory(output).create(recursive: true);
            for (final (key, filename) in [
              ('comparisonJson', 'comparison.json'),
              ('comparisonPdf', 'comparison.pdf'),
            ]) {
              if (data?[key] case final String encoded) {
                await File(
                  '${directory.path}/$filename',
                ).writeAsBytes(base64Decode(encoded));
              }
            }
            final screenshots = data?['screenshots'];
            if (screenshots is! List) return;
            for (final shot in screenshots.whereType<Map>()) {
              final name = shot['screenshotName'];
              final bytes = shot['bytes'];
              if (name is String &&
                  RegExp(r'^[a-z][a-z0-9-]{0,40}$').hasMatch(name) &&
                  bytes is List) {
                await File(
                  '${directory.path}/$name.png',
                ).writeAsBytes(bytes.cast<int>());
              }
            }
          },
  );
}
