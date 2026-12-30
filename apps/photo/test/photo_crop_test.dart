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

  test('an off-center pinch follows the fingers as they spread and pan', () {
    final crop = PhotoCrop(sourceRatio: 2, cropRatio: 1, zoom: 2);
    final offset = crop.offsetAfterZoom(
      const Offset(.125, 0),
      previousZoom: 1,
      focalPoint: const Offset(.375, -.125),
      delta: const Offset(.125, .125),
    );
    // The same source point moves from (150, 50) to (175, 75).
    final rect = crop.imageRect(frame, offset);
    expect(rect.topLeft + const Offset(450, 100), const Offset(175, 75));
  });

  test('slider zoom keeps the panned center and respects frame limits', () {
    final crop = PhotoCrop(sourceRatio: 1, cropRatio: 1, zoom: 2);
    const offset = Offset(.125, -.25);
    expect(
      crop.offsetAfterZoom(offset, previousZoom: 1.5),
      const Offset(1 / 6, -1 / 3),
    );
    expect(
      crop.offsetAfterZoom(offset, previousZoom: 2, delta: drag),
      const Offset(.5, .5),
    );
    final original = PhotoCrop(sourceRatio: 1, cropRatio: 1, zoom: 1);
    expect(original.offsetAfterZoom(offset, previousZoom: 2), Offset.zero);
  });

  Future<Finder> openPhoto(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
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
    return preview;
  }

  Future<Finder> openCrop(WidgetTester tester) async {
    final preview = await openPhoto(tester, const Size(390, 844));
    final tools = tester.getTopLeft(find.byType(PageView));
    for (var page = 0; page < 2; page++) {
      await tester.dragFrom(
        tools + const Offset(250, 32),
        const Offset(-310, 0),
      );
      await tester.pumpAndSettle();
    }
    return preview;
  }

  testWidgets('pinching off center keeps the same pixel under the fingers', (
    tester,
  ) async {
    final preview = await openCrop(tester);
    final image = find.descendant(of: preview, matching: find.byType(Image));
    final frame = tester.getRect(preview);
    final before = tester.getRect(image);
    final focus = frame.center + Offset(frame.width * .15, -frame.height * .1);
    final span = Offset(frame.width * .1, 0);
    final left = await tester.startGesture(focus - span);
    final right = await tester.startGesture(focus + span);
    await left.moveTo(focus - span * 2);
    await right.moveTo(focus + span * 2);
    await tester.pump();
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    final after = tester.getRect(image);
    expect(after.width, greaterThan(before.width));
    final pixel = (focus - before.topLeft) / before.width;
    expect((after.topLeft + pixel * after.width - focus).distance, lessThan(1));
  });

  testWidgets('original ratio supports slider zoom and reset', (tester) async {
    final preview = await openCrop(tester);
    final slider = find.byWidgetPredicate(
      (widget) => widget is Slider && widget.max == 2.4,
    );
    final image = find.descendant(of: preview, matching: find.byType(Image));
    final originalSize = tester.getSize(image);
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    await tester.tap(slider);
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, greaterThan(1));
    expect(tester.getSize(image).width, greaterThan(originalSize.width));
    await tester.ensureVisible(find.text('Reset Position'));
    await tester.tap(find.text('Reset Position'));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, 1);
    expect(tester.getSize(image), originalSize);
  });

  testWidgets(
    'original preview blocks saving and recovers on release or tool change',
    (tester) async {
      final preview = await openPhoto(tester, const Size(667, 375));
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
