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
