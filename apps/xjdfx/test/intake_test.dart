import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xjdfx/main.dart';
import 'package:xjdfx/model.dart';
import 'package:xjdfx/store.dart';

void main() {
  late Store s;
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('intake_test');
    s = Store.open(dir);
    s.configure({'language': 'en', 'onboarded': true});
  });
  tearDown(() {
    s.close();
    dir.deleteSync(recursive: true);
  });
  Future<void> press(WidgetTester t, Finder finder) async {
    if (finder.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(t.element(finder), alignment: .45);
      await t.pumpAndSettle();
    }
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  Future<void> start(WidgetTester t) async {
    await t.pumpWidget(Workshop(store: s));
    await t.pumpAndSettle();
    await press(t, find.byKey(const Key('new-ticket')));
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  testWidgets(
    'Unassigning a device clears its next intake but keeps the old ticket',
    (t) async {
      final ticket = s.save({
        'type': 'phone',
        'model': 'Aurora',
        'problem': 'No power',
        'customer': 'Customer A',
        'phone': '13800000001',
      });
      final clientId = ticket.s('customerId');
      final deviceId = ticket.s('deviceId');
      await t.pumpWidget(Workshop(store: s));
      await t.pumpAndSettle();
      await press(t, find.text('Records'));
      await press(t, find.text('Devices'));
      await press(t, find.text('Aurora'));
      await press(t, find.byTooltip('Edit'));
      await press(t, find.byTooltip('Unassign client'));
      await press(t, find.text('Confirm'));
      expect(find.text('Unassigned'), findsOneWidget);
      expect(s.activeContact('device', deviceId)?.s('customerId'), clientId);
      await press(t, find.text('Save'));
      await finish(t);

      s.close();
      s = Store.open(dir);
      expect(s.directory('device', customerId: clientId), isEmpty);
      expect(
        s.activeContact('customer', clientId)?.s('customer'),
        'Customer A',
      );
      expect(s.ticket(ticket.s('id')), ticket);
      final edited = s.save({...ticket, 'model': 'Aurora 2'});
      expect(edited.s('customerId'), clientId);
      expect(edited.s('deviceId'), deviceId);
      expect(s.activeContact('device', deviceId)?.s('customerId'), isEmpty);
      await start(t);
      await press(t, find.text('Choose saved').first);
      await press(t, find.text('Aurora 2'));
      await t.pump(const Duration(milliseconds: 300));
      expect(s.draft?.s('deviceId'), deviceId);
      expect(s.draft?.s('customerId'), isEmpty);
      expect(s.draft?.s('customer'), isEmpty);
      expect(s.draft?.s('phone'), isEmpty);
      await finish(t);
    },
  );
  testWidgets(
    'Switching to an unassigned device removes previous client and phone',
    (t) async {
      s.put('customer', {
        'id': 'a',
        'customer': 'Customer A',
        'phone': '13800000001',
      });
      s.put('device', {
        'id': 'd1',
        'type': 'phone',
        'model': 'Aurora',
        'customerId': 'a',
      });
      s.put('device', {'id': 'd2', 'type': 'tablet', 'model': 'Vista'});
      await start(t);
      await press(t, find.text('Choose saved').first);
      await press(t, find.textContaining('Aurora'));
      await t.pump(const Duration(milliseconds: 300));
      expect(s.draft?.s('customer'), 'Customer A');
      await press(t, find.text('Choose saved').first);
      await press(t, find.textContaining('Vista'));
      await press(t, find.text('Cracked screen'));
      await press(t, find.byKey(const Key('save-ticket')));
      final saved = s.find().single;
      expect(saved.s('customer'), '');
      expect(saved.s('phone'), '');
      expect(saved.s('customerId'), '');
      expect(saved.s('deviceId'), 'd2');
      expect(s.directory('customer').single.s('id'), 'a');
      await finish(t);
    },
  );
  testWidgets('Interrupted intake reopens draft and charges deposit once', (
    t,
  ) async {
    t.view.physicalSize = const Size(360, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await start(t);
    final submit = find.byKey(const Key('save-ticket'));
    await press(t, submit);
    expect(s.find(), isEmpty);
    await press(t, find.text('Phone').first);
    await press(t, find.text('No power'));
    Future<void> setValue(String k, String v) async {
      final x = find.byKey(Key('field-$k'));
      await Scrollable.ensureVisible(t.element(x));
      await t.enterText(x, v);
      await t.pump();
    }

    await setValue('_estimate', '124.35');
    await setValue('_deposit', '-30');
    await press(t, submit);
    expect(s.find(), isEmpty);
    await setValue('_deposit', '30');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await finish(t);
    s.close();
    s = Store.open(dir);
    expect(s.draft?.s('_deposit'), '30');
    await t.pumpWidget(Workshop(store: s));
    await t.pumpAndSettle();
    await press(t, find.text('Continue draft'));
    await press(t, submit);
    expect(s.draft, isNull);
    expect(due(s.find().single), 9435);
    expect(s.find().single.rows('payments'), hasLength(1));
    await finish(t);
  });
}
