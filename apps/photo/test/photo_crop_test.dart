import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:jufu/app_settings.dart';
import 'package:jufu/main.dart';
import 'package:jufu/photo_crop.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const frame = Size(200, 200);
  const drag = Offset(10, 10);

  test('an unzoomed original cannot be dragged off its frame', () {
    final crop = PhotoCrop(sourceRatio: 1.5, cropRatio: 1.5, zoom: 1);
    expect(crop.clampOffset(drag), Offset.zero);
    expect(
      crop.imageRect(const Size(300, 200), -drag),
      const Rect.fromLTWH(0, 0, 300, 200),
    );
  });

  test('square crop can reach both sides of a landscape photo', () {
    final crop = PhotoCrop(sourceRatio: 2, cropRatio: 1, zoom: 1);
    expect(crop.imageRect(frame, drag), const Rect.fromLTWH(0, 0, 400, 200));
    expect(
      crop.imageRect(frame, -drag),
      const Rect.fromLTWH(-200, 0, 400, 200),
    );
  });

  test('portrait photo pans vertically while keeping both sides covered', () {
    final crop = PhotoCrop(sourceRatio: .5, cropRatio: 1, zoom: 1);
    expect(
      crop.imageRect(frame, Offset.zero),
      const Rect.fromLTWH(0, -100, 200, 400),
    );
    expect(
      crop.imageRect(frame, -drag),
      const Rect.fromLTWH(0, -200, 200, 400),
    );
  });

  test('zooming out clamps the previous pan on each axis', () {
    final zoomed = PhotoCrop(sourceRatio: 1, cropRatio: .8, zoom: 2);
    final offset = zoomed.clampOffset(drag);
    expect(offset, const Offset(.75, .5));
    final reduced = PhotoCrop(sourceRatio: 1, cropRatio: .8, zoom: 1);
    expect(reduced.clampOffset(offset), const Offset(.125, 0));
    expect(
      reduced.imageRect(const Size(160, 200), offset),
      const Rect.fromLTWH(0, 0, 200, 200),
    );
  });

  testWidgets(
    'original preview blocks saving and recovers on release or tool change',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(667, 375);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);

      SharedPreferences.setMockInitialValues({'language_code': 'en'});
      final settings = AppSettingsController(
        await SharedPreferences.getInstance(),
      );
      addTearDown(settings.dispose);
      const picker = MethodChannel('plugins.flutter.io/image_picker');
      final messenger = tester.binding.defaultBinaryMessenger;
      final fixture = File(
        'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-60x60@2x.png',
      );
      messenger.setMockMethodCallHandler(
        picker,
        (_) async => fixture.absolute.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(picker, null));
      await tester.pumpWidget(
        AppSettingsScope(
          controller: settings,
          child: MaterialApp(home: const PhotoEditorPage()),
        ),
      );

      // File access and codec completion need real event-loop turns.
      await tester.runAsync(() => tester.tap(find.byTooltip('Choose Photo')));
      final preview = find.byType(ColorFiltered);
      for (var i = 0; i < 100 && preview.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(tester.getSize(preview).height, greaterThan(100));

      final mark = find.byWidgetPredicate(
        (widget) => widget is Text && widget.data == 'Shine in your own way',
      );
      final saveButton = find.ancestor(
        of: find.text('Save to Photos'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      );
      bool canSave() =>
          tester.widget<FilledButton>(saveButton).onPressed != null;
      expect(canSave(), isTrue);
      final hold = await tester.startGesture(tester.getCenter(preview));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(mark, findsNothing);
      expect(canSave(), isFalse);
      await hold.up();
      await tester.pumpAndSettle();
      expect(mark, findsOneWidget);
      expect(canSave(), isTrue);

      tester.view.physicalSize = const Size(320, 568);
      await tester.pumpAndSettle();
      final secondHold = await tester.startGesture(tester.getCenter(preview));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(canSave(), isFalse);
      final tools = tester.getTopLeft(find.byType(PageView));
      await tester.dragFrom(
        tools + const Offset(200, 32),
        const Offset(-260, 0),
      );
      await tester.pumpAndSettle();
      expect(canSave(), isTrue);
      expect(mark, findsOneWidget);
      await secondHold.up();
      final field = find.byType(TextField);
      await tester.showKeyboard(field);
      tester.view.viewInsets = const FakeViewPadding(bottom: 290);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
      await tester.enterText(field, 'Sample mark');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(GestureDetector, 'Sample mark'), findsWidgets);
      expect(tester.getSize(preview).height, greaterThan(100));
      expect(tester.takeException(), isNull);
    },
  );
}
