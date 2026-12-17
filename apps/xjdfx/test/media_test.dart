import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:xjdfx/media/files.dart';
import 'package:xjdfx/media/markup.dart';
import 'package:xjdfx/media/render.dart';
import 'package:xjdfx/media/slip.dart';
import 'package:xjdfx/model.dart';
import 'package:xjdfx/receipt.dart';
import 'package:xjdfx/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('xjdfx_media_'));
  tearDown(() => dir.deleteSync(recursive: true));

  final ticket = <String, dynamic>{
    'type': 'phone',
    'model': 'Handset',
    'number': '20261216-001',
    'customer': 'Sam',
    'phone': '13800001111',
    'serial': 'S01234',
    'imei': 'IMEI-555',
    'problem': 'Broken glass',
    'solution': 'Replace panel',
    'note': 'secret',
    'customerNote': 'secret',
    'deviceNote': 'secret',
    'deliveryNote': 'Collect cable',
    'warranty': '90 days',
    'charges': [
      {
        'name': 'Panel',
        'quantity': 2,
        'price': 12345,
        'cost': 999,
        'note': 'secret',
      },
    ],
    'payments': [
      {'type': 'deposit', 'amount': 1000, 'note': 'secret'},
    ],
    'photos': [
      {
        'id': 'p',
        'stage': 2,
        'original': 'original.png',
        'edited': 'edited.png',
        'caption': 'After repair',
        'thumb': 'thumb.png',
      },
    ],
  };

  testWidgets(
    'All receipt formats respect opt-in fields and never include private notes or costs',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final c = tester.element(find.byType(Scaffold));
      String content(List<SlipLine> lines) =>
          lines.map((line) => line.span().toPlainText()).join('\n');
      for (var kind = 0; kind < 3; kind++) {
        final defaults = content(
          receiptLines(c, ticket, {}, kind: kind, issuedAt: now()),
        );
        for (final field in [
          '13800001111',
          'S01234',
          'IMEI-555',
          'After repair',
          'secret',
          '9.99',
        ]) {
          expect(defaults, isNot(contains(field)));
        }
        expect(defaults, contains('236.90'));
        if (kind == 2) {
          expect(defaults, contains('90 days'));
          expect(defaults, contains('Collect cable'));
        }
        final selected = receiptLines(
          c,
          ticket,
          {},
          kind: kind,
          issuedAt: now(),
          customer: false,
          phone: true,
          serial: true,
          selected: {'p'},
        );
        expect(selected.last.photo, 'edited.png');
        expect(content(selected), isNot(contains('Sam')));
        expect(content(selected), isNot(contains('secret')));
        for (final field in [
          '13800001111',
          'S01234',
          'IMEI-555',
          'After repair',
        ]) {
          expect(content(selected), contains(field));
        }
      }
    },
  );

  testWidgets('Cancelling and reopening export leaves the ticket unchanged', (
    tester,
  ) async {
    final store = Store.open(dir);
    addTearDown(store.close);
    final t = store.save({
      'type': 'tablet',
      'problem': 'Screen',
      'customer': 'Sam',
      'phone': '18000000000',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ReceiptPage(store: store, ticket: t),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Export or print'));
      await tester.pumpAndSettle();
      expect(find.text('Save PDF'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    expect(store.ticket(t.s('id')), equals(t));
  });

  test('Markup retains the original and writes a separate readable image and thumbnail', () async {
    final source = mediaFile(dir, 'original.png');
    final pixels = img.Image(width: 512, height: 384);
    img.fill(pixels, color: img.ColorRgb8(255, 255, 255));
    final bytes = img.encodePng(pixels);
    await source.writeAsBytes(bytes);
    final image = await readPhoto(source, 2400);
    final mosaic = await readPhoto(source, 26);
    final edited = mediaFile(dir, 'edited.png');
    final thumb = mediaFile(dir, 'thumb.png');
    try {
      await renderMarkup(image, mosaic, [
        {
          'tool': 'arrow',
          'points': [.1, .1, .5, .5],
        },
        {
          'tool': 'circle',
          'points': [.1, .1, .5, .5],
        },
        {
          'tool': 'ink',
          'points': [.1, .1, .2, .5, .4, .2],
        },
        {
          'tool': 'text',
          'text': '裂痕',
          'points': [.3, .4],
        },
        {
          'tool': 'mosaic',
          'points': [.6, .5, .9, .9],
        },
      ], edited);
    } finally {
      image.dispose();
      mosaic.dispose();
    }
    await writeThumbnail(edited, thumb);
    expect(await source.readAsBytes(), orderedEquals(bytes));
    expect(await edited.readAsBytes(), isNot(orderedEquals(bytes)));
    expect(img.decodePng(await thumb.readAsBytes())!.width, 400);
    expect(() => mediaFile(dir, '../original.png'), throwsFormatException);
  });

  test(
    'PNG spans multiple sheets and PDF contains a complete printable page',
    () async {
      final progress = <double>[];
      final png =
          await SlipRenderer(
            directory: dir,
            asPdf: false,
            progress: progress.add,
          ).render([
            const SlipLine(LineKind.title, '交付单'),
            SlipLine(LineKind.field, 'Repair 维修\n' * 56),
          ]);
      final decoded = img.decodePng(png)!;
      expect(decoded.width, 1120);
      expect(decoded.height, greaterThan(2200));
      // A regression that only preserves the top/bottom sheet borders
      // must not pass just because the resulting PNG is tall enough.
      int inkRows(int first, int last) {
        var n = 0;
        for (var y = first; y < last; y++) {
          for (var x = 68; x < 360; x += 2) {
            if (decoded.getPixel(x, y).r < 150) {
              n++;
              break;
            }
          }
        }
        return n;
      }

      expect(inkRows(180, 1200), greaterThan(200));
      expect(inkRows(1650, decoded.height - 68), greaterThan(100));
      expect(progress.last, 1.0);
      final pdf =
          await SlipRenderer(
            directory: dir,
            asPdf: true,
            progress: progress.add,
          ).render(const [
            SlipLine(LineKind.title, '报价单'),
            SlipLine(LineKind.field, '¥150'),
          ]);
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
      expect(
        String.fromCharCodes(pdf.skip(pdf.length - 20)),
        contains('%%EOF'),
      );
    },
  );

  test('Cancellation interrupts export before handoff', () async {
    late SlipRenderer renderer;
    renderer = SlipRenderer(
      directory: dir,
      asPdf: false,
      progress: (_) => renderer.cancel(),
    );
    await expectLater(
      renderer.render(const [
        SlipLine(LineKind.title, 'Estimate'),
        SlipLine(LineKind.photo, 'Never read', photo: 'missing.png'),
      ]),
      throwsA(isA<CancelledExport>()),
    );
  });
}
