import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xjdfx/detail.dart';
import 'package:xjdfx/model.dart';
import 'package:xjdfx/store.dart';

void main() {
  late Store store;
  late Directory dir;
  late String id;

  RowData read() => store.ticket(id)!;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('xjdfx_detail_');
    store = Store.open(dir);
    id = store
        .save({
          'type': 'phone',
          'problem': 'Broken glass',
          'phone': '18012345678',
        })
        .s('id');
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> launch(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DetailPage(store: store, id: id),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    if (target.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(target), alignment: .65);
    }
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String input) async {
    final target = find.byKey(ValueKey('ticket-$key'));
    if (target.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(target), alignment: .65);
    }
    await tester.enterText(target, input);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Denying notifications does not schedule or claim a reminder, then retry works',
    (tester) async {
      var allowed = false;
      final calls = <String>[];
      const channel = MethodChannel('xjdfx/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method != 'authorize' || allowed;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await launch(tester);
      Future<void> attempt() async {
        await tap(tester, 'Set reminder');
        await tap(tester, 'Done');
        await tap(tester, 'Confirm');
      }

      await attempt();
      expect(store.settings.flag('reminders'), isFalse);
      expect(read().s('reminderAt'), isEmpty);
      expect(calls, ['authorize']);
      allowed = true;
      await tester.pump(const Duration(seconds: 4));
      await attempt();
      expect(store.settings.flag('reminders'), isTrue);
      expect(read().s('reminderAt'), isNotEmpty);
      expect(calls.last, 'remind');
    },
  );

  testWidgets(
    'Ticket edits retain evidence and add timeline entries only on save',
    (tester) async {
      await launch(tester);
      await tap(tester, 'Start inspection');
      expect(read().i('status'), 1);
      expect(read().rows('events').first['from'], 0);
      await tap(tester, 'Edit findings');
      await enter(tester, 'diagnosis', 'Uncommitted');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(read().s('diagnosis'), '');
      await tap(tester, 'Edit findings');
      await enter(tester, 'diagnosis', 'Glass only');
      await tap(tester, 'Save');
      expect(read().s('diagnosis'), 'Glass only');
      await tap(tester, 'History');
      await tap(tester, 'Work note');
      await enter(tester, 'content', 'Cleaned glass');
      await tap(tester, 'Save');
      expect(read().rows('events').first['content'], 'Cleaned glass');
      expect(read().rows('events'), hasLength(4));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Charge and payment validation, precision, adjustment and confirmed deletion',
    (tester) async {
      await launch(tester);
      await tap(tester, 'Costs');
      await tap(tester, 'Add item');
      await enter(tester, 'name', 'Panel');
      await enter(tester, 'quantity', '2');
      await enter(tester, 'price', '-20');
      await tap(tester, 'Save');
      expect(quote(read()), 0);
      await enter(tester, 'price', '20.15');
      await tap(tester, 'Save');
      expect(quote(read()), 4030);
      await tap(tester, 'Log payment');
      await tap(tester, 'Deposit');
      await enter(tester, 'amount', '10.05');
      await tap(tester, 'Save');
      expect(due(read()), 3025);
      await tap(tester, 'Final price');
      await enter(tester, 'finalPrice', '40');
      await tap(tester, 'Save');
      expect(due(read()), 2995);
      await tap(tester, 'Delete');
      await tap(tester, 'Cancel');
      expect(paid(read()), 1005);
      await tap(tester, 'Delete');
      await tap(tester, 'Confirm');
      expect(paid(read()), 0);
      expect(due(read()), 4000);
      expect(read().rows('events').first['type'], 'payment');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Filling a payment deducts deposits and only records it on save',
    (tester) async {
      store.save({
        ...read(),
        'finalPrice': 4000,
        'payments': [
          {'type': 'deposit', 'amount': 1005, 'paidAt': now()},
        ],
      });
      await launch(tester);
      await tap(tester, 'Costs');
      await tap(tester, 'Log payment');
      await tap(tester, 'Deposit');
      expect(find.text('Fill balance · ¥29.95'), findsNothing);
      await tap(tester, 'Payment');
      await tap(tester, 'Save');
      expect(find.text('Required'), findsOneWidget);
      await tap(tester, 'Fill balance · ¥29.95');
      expect(find.text('Required'), findsNothing);
      expect(find.text('Balance after saving'), findsOneWidget);
      expect(find.text('¥0.00'), findsOneWidget);
      expect(paid(read()), 1005);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(read().rows('payments'), hasLength(1));
      await tap(tester, 'Log payment');
      await tap(tester, 'Fill balance · ¥29.95');
      await tap(tester, 'Save');
      expect(read().rows('payments').last.i('amount'), 2995);
      expect(due(read()), 0);
      await tap(tester, 'Log payment');
      expect(find.textContaining('Fill balance'), findsNothing);
    },
  );

  testWidgets('Payment preview honors the same total limit as saving', (
    tester,
  ) async {
    store.save({
      ...read(),
      'finalPrice': 4000,
      'payments': [
        {'type': 'payment', 'amount': 9007199254740990, 'paidAt': now()},
      ],
    });
    await launch(tester);
    await tap(tester, 'Costs');
    await tap(tester, 'Log payment');
    await enter(tester, 'amount', '0.01');
    expect(find.text('Overpaid after saving'), findsOneWidget);
    await enter(tester, 'amount', '0.02');
    expect(find.text('Overpaid after saving'), findsNothing);
    await tap(tester, 'Save');
    expect(find.textContaining('Total too large'), findsOneWidget);
    expect(read().rows('payments'), hasLength(1));
  });

  testWidgets(
    'Editing a payment replaces its old amount in the balance preview',
    (tester) async {
      store.save({
        ...read(),
        'finalPrice': 4000,
        'payments': [
          {'type': 'deposit', 'amount': 1005, 'paidAt': now()},
          {'type': 'payment', 'amount': 2000, 'paidAt': now()},
        ],
      });
      await launch(tester);
      await tap(tester, 'Costs');
      await tap(tester, 'Edit');
      expect(find.text('¥9.95'), findsOneWidget);
      await enter(tester, 'amount', '');
      expect(find.text('29.95'), findsOneWidget);
      await enter(tester, 'amount', '30,05');
      expect(find.text('Overpaid after saving'), findsOneWidget);
      expect(find.text('¥0.10'), findsOneWidget);
      await enter(tester, 'amount', 'bad');
      expect(find.text('Overpaid after saving'), findsNothing);
      await tap(tester, 'Fill balance · ¥29.95');
      await tap(tester, 'Save');
      expect(read().rows('payments'), hasLength(2));
      expect(read().rows('payments').first.i('amount'), 1005);
      expect(read().rows('payments').last.i('amount'), 2995);
      expect(due(read()), 0);
    },
  );

  testWidgets(
    'Direct status changes and handover require explicit confirmation',
    (tester) async {
      await launch(tester);
      await tap(tester, 'Received');
      await tap(tester, 'Cancel');
      expect(read().i('status'), 0);
      await tap(tester, 'Received');
      await tap(tester, 'Delivered');
      await enter(tester, 'warranty', '30 days');
      await tap(tester, 'Confirm handover');
      await tap(tester, 'Cancel');
      expect(read().i('status'), 0);
      expect(read().s('warranty'), '');
      await tap(tester, 'Confirm handover');
      await tap(tester, 'Confirm');
      expect(read().i('status'), 6);
      expect(read().s('warranty'), '30 days');
      expect(DateTime.tryParse(read().s('deliveredAt')), isNotNull);
      expect(read().rows('events').first['from'], 0);
      expect(read().rows('events').first['to'], 6);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Compact dark display keeps long values and final action reachable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final model = 'Custom device with a long name ' * 4;
      store.save({
        ...read(),
        'model': model.trim(),
        'status': 2,
        'warranty': 'Parts coverage only. ' * 12,
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(
              textScaler: const TextScaler.linear(1.6),
              viewPadding: const EdgeInsets.only(bottom: 34),
            ),
            child: child!,
          ),
          home: DetailPage(store: store, id: id),
        ),
      );
      await tester.pumpAndSettle();
      final preview = find.text('Preview handover');
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(preview.hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(preview).dy, lessThanOrEqualTo(534));
      expect(find.text('18012345678'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
