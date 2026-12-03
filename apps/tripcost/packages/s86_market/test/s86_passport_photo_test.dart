import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/src/host/passport_photo_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('corrupt source images cannot be submitted', () async {
    await expectLater(
      passportImageForUpload(Uint8List.fromList([1, 2, 3])),
      throwsA(isA<Exception>()),
    );
  });

  test(
    'passport upload image omits metadata and uses a generic filename',
    () async {
      final photo = base64Decode(_source);
      expect(latin1.decode(photo), contains('private-source-metadata'));
      final upload = await passportImageForUpload(photo);
      expect(upload.mime, 'image/png');
      expect(upload.name, 'passport.png');
      expect(
        latin1.decode(upload.bytes),
        isNot(contains('private-source-metadata')),
      );

      final decoder = await ui.instantiateImageCodec(upload.bytes);
      final frame = await decoder.getNextFrame();
      try {
        expect(frame.image.width, 2);
        expect(frame.image.height, 1);
      } finally {
        frame.image.dispose();
        decoder.dispose();
      }
    },
  );
}

const _source =
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAH3RFWHRDb21tZW50AHByaXZhdGUtc291cmNlLW1ldGFkYXRh+uj52wAAAA9JREFUeJxj+M/A8P//fwAL+wP93RdvRwAAAABJRU5ErkJggg==';
