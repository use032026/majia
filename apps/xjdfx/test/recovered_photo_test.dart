import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:xjdfx/media/recovered_photo.dart';
import 'package:xjdfx/ui.dart';

class _Picker extends ImagePicker {
  _Picker(this.result);

  LostDataResponse result;
  int calls = 0;

  @override
  Future<LostDataResponse> retrieveLostData() async {
    calls++;
    final data = result;
    result = LostDataResponse.empty();
    return data;
  }
}

void main() {
  test(
    'deferring keeps a recovered result available for one explicit choice',
    () async {
      final dir = Directory.systemTemp.createTempSync('xjdfx_lost_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/photo.jpg')..createSync();
      final photo = XFile(file.path);
      final picker = _Picker(LostDataResponse(files: [photo]));
      final pending = RecoveredPhoto();
      expect(await pending.check(picker), same(photo));
      expect(await pending.check(picker), same(photo));
      expect(picker.calls, 1);
      expect(pending.take(XFile('different.jpg')), isFalse);
      expect(pending.take(photo), isTrue);
      expect(pending.take(photo), isFalse);
      expect(await pending.check(picker), isNull);
    },
  );

  test('an evicted or erased photo cannot be attached later', () async {
    final dir = Directory.systemTemp.createTempSync('xjdfx_lost_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/photo.jpg')..createSync();
    final photo = XFile(file.path);
    final picker = _Picker(LostDataResponse(file: photo));
    final pending = RecoveredPhoto();
    expect(await pending.check(picker), same(photo));
    file.deleteSync();
    expect(await pending.check(picker), isNull);
    expect(pending.take(photo), isFalse);
  });

  test('a lost picker error is surfaced once', () async {
    final failure = PlatformException(code: 'camera_access_denied');
    final picker = _Picker(LostDataResponse(exception: failure));
    final pending = RecoveredPhoto();
    await expectLater(pending.check(picker), throwsA(same(failure)));
    expect(await pending.check(picker), isNull);
  });

  testWidgets('the lock excludes the recovered image and its destination', (
    tester,
  ) async {
    await tester.pumpWidget(
      const AppPrivacy(locked: true, child: MaterialApp(home: Scaffold())),
    );
    final context = tester.element(find.byType(Scaffold));
    final result = reviewRecoveredPhoto(
      context,
      XFile('private.jpg'),
      'Ticket 103 · Repair',
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(find.textContaining('Ticket 103'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    Navigator.pop(context);
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });
}
