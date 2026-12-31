import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pjrfx/app.dart';
import 'package:pjrfx/domain/models.dart';
import 'package:pjrfx/state/app_controller.dart';

import 'test_support.dart';

void main() {
  final now = DateTime(2026, 9, 29, 10);

  testWidgets('creates a goal through the complete empty-state flow', (
    tester,
  ) async {
    final repository = FakeGoalRepository();
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('create-goal')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('goal-name')), 'Laptop buffer');
    await tester.enterText(find.byKey(const Key('target-amount')), '1000');
    await tester.enterText(find.byKey(const Key('starting-amount')), '100');
    await tester.enterText(find.byKey(const Key('weekly-amount')), '100');
    await tester.ensureVisible(find.byKey(const Key('submit-goal')));
    await tester.tap(find.byKey(const Key('submit-goal')));
    await tester.pumpAndSettle();

    expect(controller.goal?.name, 'Laptop buffer');
    expect(find.byKey(const Key('record-week')), findsOneWidget);
    expect(find.text('等待首次记录'), findsOneWidget);
    expect(find.text('节奏详情'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new goal does not reuse the pace scroll offset as tile state', (
    tester,
  ) async {
    final completed = sampleGoal(
      targetCents: 20000,
      events: <SavingsEvent>[
        SavingsEvent(
          id: 'complete-before-next-goal',
          type: SavingsEventType.deposit,
          amountCents: 10000,
          occurredAt: now,
        ),
      ],
    );
    final repository = FakeGoalRepository()..goal = completed;
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    final paceScroll = find.byKey(const PageStorageKey<String>('pace-scroll'));
    await tester.drag(paceScroll, const Offset(0, -300));
    await tester.pumpAndSettle();
    final scrollable = find.descendant(
      of: paceScroll,
      matching: find.byType(Scrollable),
    );
    expect(
      tester.state<ScrollableState>(scrollable).position.pixels,
      greaterThan(0),
    );

    expect(await controller.archiveCompletedGoal(), isTrue);
    await tester.pumpAndSettle();
    expect(
      await controller.createGoal(
        CreateGoalInput(
          name: '60000 goal',
          currency: '¥',
          targetCents: 6000000,
          startingCents: 0,
          weeklyCents: 1000000,
          targetDate: now.add(const Duration(days: 90)),
        ),
      ),
      isTrue,
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const PageStorageKey<String>('pace-details')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  final finishedGoal = sampleGoal(
    targetCents: 20000,
    events: [
      SavingsEvent(
        id: 'last-deposit',
        type: SavingsEventType.deposit,
        amountCents: 10000,
        occurredAt: now,
      ),
    ],
  );

  testWidgets('pace shortcuts open the current goal after browsing history', (
    tester,
  ) async {
    final repository = FakeGoalRepository()..goal = finishedGoal;
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    final records = find.byIcon(Icons.history_outlined);
    final pace = find.byIcon(Icons.route_outlined);
    final current = find.byKey(
      const PageStorageKey<String>('goal-timeline-goal-1'),
    );
    await tap(records);
    await tap(find.text('已完成 (0)'));
    await tap(pace);
    await tap(records);
    expect(find.text('完成目标后，成果会保存在这里。'), findsOneWidget);

    await tap(pace);
    await tap(find.text('查看全部'));
    expect(current, findsOneWidget);

    await tap(find.text('计划 1'));
    await tap(pace);
    await tap(find.text('查看全部'));
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '全部 2'))
          .selected,
      isTrue,
    );

    await controller.setLocaleCode('en');
    await tester.pumpAndSettle();
    await tap(find.text('Completed (0)'));
    expect(current, findsNothing);
    await tap(pace);
    await tap(find.text('View review'));
    expect(current, findsOneWidget);
    expect(repository.saveCalls, 0);
  });

  testWidgets('timeline filters preserve full balances and review summary', (
    tester,
  ) async {
    final goal = sampleGoal(
      events: [
        SavingsEvent(
          id: 'first',
          type: SavingsEventType.deposit,
          amountCents: 5000,
          occurredAt: now.subtract(const Duration(days: 3)),
        ),
        SavingsEvent(
          id: 'out',
          type: SavingsEventType.withdrawal,
          amountCents: 2000,
          occurredAt: now.subtract(const Duration(days: 2)),
        ),
        SavingsEvent(
          id: 'pause',
          type: SavingsEventType.skipped,
          amountCents: 0,
          occurredAt: now.subtract(const Duration(days: 1)),
        ),
        SavingsEvent(
          id: 'last',
          type: SavingsEventType.deposit,
          amountCents: 1000,
          occurredAt: now,
        ),
      ],
    );
    final repository = FakeGoalRepository()..goal = goal;
    String? copied;
    final controller = AppController(
      repository: repository,
      now: () => now,
      clipboardWriter: (value) async => copied = value,
    );
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.history_outlined));
    await tester.pumpAndSettle();

    Future<void> filter(String label) async {
      final chip = find.widgetWithText(ChoiceChip, label);
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
    }

    await filter('存入 2');
    expect(find.byKey(const Key('timeline-event-last')), findsOneWidget);
    expect(find.text(r'记录后进度 · $140.00 / $1,000.00'), findsOneWidget);
    expect(find.byKey(const Key('timeline-event-out')), findsNothing);
    await filter('取出 1');
    expect(find.byKey(const Key('timeline-event-out')), findsOneWidget);
    expect(find.text(r'记录后进度 · $130.00 / $1,000.00'), findsOneWidget);
    await filter('跳过 1');
    expect(find.byKey(const Key('timeline-event-pause')), findsOneWidget);
    expect(find.text(r'记录后进度 · $130.00 / $1,000.00'), findsOneWidget);
    await filter('计划 1');
    expect(find.byKey(const Key('timeline-plan-plan-1')), findsOneWidget);
    expect(find.byKey(const Key('timeline-event-last')), findsNothing);
    expect(find.text('4 条事件 · 1 个计划版本'), findsOneWidget);
    await tester.tap(find.byKey(const Key('copy-summary-goal-1')));
    await tester.pumpAndSettle();
    expect(copied, controller.buildSummary(goal));
    await filter('全部 5');
    expect(find.byKey(const Key('timeline-event-last')), findsOneWidget);
    expect(repository.saveCalls, 0);
  });

  testWidgets('completed timeline filters wrap on a narrow English screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = FakeGoalRepository()
      ..localeCode = 'en'
      ..goal = sampleGoal(id: 'current')
      ..completedGoals = [finishedGoal];
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.history_outlined));
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.tap(find.text('Completed (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('completed-goal-goal-1')));
    await tester.pumpAndSettle();
    expect(find.text('All 2'), findsOneWidget);
    expect(find.text('Deposits 1'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(3));
    await tester.ensureVisible(find.text('Plans 1'));
    await tester.tap(find.text('Plans 1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timeline-plan-plan-1')), findsOneWidget);
    expect(find.byKey(const Key('timeline-event-last-deposit')), findsNothing);
    expect(repository.saveCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a new goal becomes the default timeline after a history-only launch',
    (tester) async {
      final repository = FakeGoalRepository()..completedGoals = [finishedGoal];
      final controller = AppController(repository: repository, now: () => now);
      await controller.initialize();
      await tester.pumpWidget(PjrfxApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.history_outlined));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('completed-goal-goal-1')), findsOneWidget);
      final segments = find.byType(CupertinoSlidingSegmentedControl<int>);
      expect(
        tester
            .widget<CupertinoSlidingSegmentedControl<int>>(segments)
            .disabledChildren,
        contains(0),
      );

      await tester.tap(find.byIcon(Icons.route_outlined));
      await tester.pumpAndSettle();
      expect(
        await controller.createGoal(
          CreateGoalInput(
            name: 'Next goal',
            currency: '¥',
            targetCents: 100000,
            startingCents: 0,
            weeklyCents: 10000,
            targetDate: now.add(const Duration(days: 90)),
          ),
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.history_outlined));
      await tester.pumpAndSettle();
      expect(
        find.byKey(Key('copy-summary-${controller.goal!.id}')),
        findsOneWidget,
      );
      await tester.tap(find.text('已完成 (1)'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('completed-goal-goal-1')), findsOneWidget);
    },
  );

  testWidgets('language switch keeps unsubmitted form input', (tester) async {
    final repository = FakeGoalRepository();
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('create-goal')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('goal-name')),
      'Long mixed 目标 name',
    );
    await tester.tap(find.text('EN'));
    await tester.pumpAndSettle();

    final field = tester.widget<TextFormField>(
      find.byKey(const Key('goal-name')),
    );
    expect(field.controller!.text, 'Long mixed 目标 name');
    expect(find.text('Create a focus goal'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('event sheet cancel and reopen do not mutate or retain input', (
    tester,
  ) async {
    final repository = FakeGoalRepository()..goal = sampleGoal();
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('record-week')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('event-amount')), '25');
    await tester.enterText(find.byKey(const Key('event-note')), 'Lower income');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('取消').last);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(controller.goal!.events, isEmpty);

    await tester.ensureVisible(find.byKey(const Key('record-week')));
    await tester.tap(find.byKey(const Key('record-week')));
    await tester.pumpAndSettle();
    final amount = tester.widget<TextFormField>(
      find.byKey(const Key('event-amount')),
    );
    expect(amount.controller!.text, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'record preview tracks the event type without changing the goal',
    (tester) async {
      final repository = FakeGoalRepository()
        ..goal = sampleGoal(
          events: [
            SavingsEvent(
              id: 'first-deposit',
              type: SavingsEventType.deposit,
              amountCents: 2575,
              occurredAt: now.subtract(const Duration(days: 1)),
            ),
          ],
        );
      final controller = AppController(repository: repository, now: () => now);
      await controller.initialize();
      await tester.pumpWidget(PjrfxApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('record-week')));
      await tester.pumpAndSettle();

      final amount = find.byKey(const Key('event-amount'));
      final preview = find.byKey(const Key('event-amount-preview'));
      final save = find.byKey(const Key('save-event'));
      Future<void> choose(String label) async {
        final choice = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(label),
        );
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pumpAndSettle();
      }

      expect(tester.widget<Text>(preview).data, r'当前已记录 $125.75');
      await tester.enterText(amount, '130.42');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(preview).data, r'当前已记录 $125.75 · 保存后 $256.17');
      await choose('临时取出');
      expect(find.text('取出金额不能超过当前记录'), findsOneWidget);
      expect(tester.widget<Text>(preview).data, r'当前已记录 $125.75');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.saveCalls, 0);

      await choose('已存');
      expect(find.text('取出金额不能超过当前记录'), findsNothing);
      expect(tester.widget<Text>(preview).data, r'当前已记录 $125.75 · 保存后 $256.17');
      await choose('本周跳过');
      expect(preview, findsNothing);
      await choose('临时取出');
      expect(find.text('取出金额不能超过当前记录'), findsOneWidget);
      await tester.enterText(amount, '125.75');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(preview).data, r'当前已记录 $125.75 · 保存后 $0.00');
      expect(controller.goal!.savedCents, 12575);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.goal!.savedCents, 0);
      expect(tester.widget<Text>(preview).data, r'当前已记录 $125.75 · 保存后 $0.00');
      expect(find.text('取出金额不能超过当前记录'), findsNothing);
      await tester.pumpAndSettle();
      expect(repository.saveCalls, 1);
      expect(repository.goal!.savedCents, 0);
      expect(repository.goal!.events.last.type, SavingsEventType.withdrawal);
    },
  );

  testWidgets('pending event save keeps the draft through a downward drag', (
    tester,
  ) async {
    // Fit the whole form so the sheet's drag recognizer can dismiss it.
    await tester.binding.setSurfaceSize(const Size(800, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gate = Completer<void>();
    final repository = FakeGoalRepository()
      ..goal = sampleGoal()
      ..saveGate = gate.future
      ..failSave = true;
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    final record = find.byKey(const Key('record-week'));
    final amount = find.byKey(const Key('event-amount'));
    final note = find.byKey(const Key('event-note'));
    final save = find.byKey(const Key('save-event'));
    Future<void> dragDown() async {
      await tester.drag(find.text('发生了什么？'), const Offset(0, 650));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.tap(record);
    await tester.pumpAndSettle();
    await tester.enterText(amount, '25');
    await tester.enterText(note, 'Week one');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(amount, findsOneWidget);
    await dragDown();
    expect(amount, findsOneWidget);
    expect(tester.widget<TextFormField>(amount).enabled, isFalse);
    expect(tester.widget<TextFormField>(note).enabled, isFalse);
    expect(controller.goal!.events, isEmpty);

    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(amount).controller!.text, '25');
    expect(tester.widget<TextFormField>(note).controller!.text, 'Week one');
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    expect(controller.goal!.events, isEmpty);

    repository.failSave = false;
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(amount, findsNothing);
    expect(repository.saveCalls, 2);
    expect(repository.goal!.events.single.note, 'Week one');
    expect(repository.goal!.savedCents, 12500);

    await tester.tap(record);
    await tester.pumpAndSettle();
    await dragDown();
    expect(amount, findsNothing);
    expect(repository.saveCalls, 2);
  });

  testWidgets('event save accepts only one tap before the next frame', (
    tester,
  ) async {
    final gate = Completer<void>();
    final repository = FakeGoalRepository()
      ..goal = sampleGoal()
      ..saveGate = gate.future;
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('record-week')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('event-amount')), '25');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    final save = find.byKey(const Key('save-event'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.tap(save);
    await tester.pump();
    expect(repository.saveCalls, 1);
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text(r'当前已记录 $100.00 · 保存后 $125.00'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(repository.goal!.events, hasLength(1));
    expect(find.byKey(const Key('record-week')), findsOneWidget);
  });

  testWidgets(
    'record preview respects the supported total and the goal currency',
    (tester) async {
      final repository = FakeGoalRepository()
        ..localeCode = 'en'
        ..goal = sampleGoal();
      final controller = AppController(repository: repository, now: () => now);
      await controller.initialize();
      await tester.pumpWidget(PjrfxApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('record-week')));
      await tester.pumpAndSettle();
      final amount = find.byKey(const Key('event-amount'));
      final preview = find.byKey(const Key('event-amount-preview'));
      await tester.enterText(amount, '9,999,999,900');
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(preview).data, r'Recorded now $100.00');
      expect(
        find.text(r'You can record up to $9,999,999,899.99 more'),
        findsOneWidget,
      );
      await tester.enterText(amount, '1,000.01');
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(preview).data,
        r'Recorded now $100.00 · After saving $1,100.01',
      );
      expect(repository.saveCalls, 0);
    },
  );

  testWidgets('bad pasted amounts cannot turn into valid deposits', (
    tester,
  ) async {
    final repository = FakeGoalRepository()..goal = sampleGoal();
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('record-week')));
    await tester.pumpAndSettle();

    final amount = find.byKey(const Key('event-amount'));
    final save = find.byKey(const Key('save-event'));
    Future<void> submit(String value) async {
      await tester.enterText(amount, value);
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
    }

    for (final input in ['-25', '12,34', '12\n34', '1,234,567,890.123']) {
      await submit(input);
      expect(repository.saveCalls, 0, reason: input);
      expect(tester.widget<TextFormField>(amount).controller!.text, input);
    }
    await submit('1,234.56');
    expect(repository.saveCalls, 1);
    expect(repository.goal!.events.single.amountCents, 123456);
  });

  testWidgets('recovery action appends a plan and returns to pace', (
    tester,
  ) async {
    final repository = FakeGoalRepository()..goal = sampleGoal();
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('open-recovery')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('open-recovery')));
    await tester.tap(find.byKey(const Key('open-recovery')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('apply-plan')));
    await tester.tap(find.byKey(const Key('apply-plan')));
    await tester.pumpAndSettle();

    expect(controller.goal!.plans, hasLength(2));
    expect(find.byKey(const Key('record-week')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('load failure blocks creation and retry restores old goal', (
    tester,
  ) async {
    final repository = FakeGoalRepository()
      ..goal = sampleGoal()
      ..failLoad = true;
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('retry-load')), findsOneWidget);
    expect(find.byKey(const Key('create-goal')), findsNothing);
    repository.failLoad = false;
    await tester.tap(find.byKey(const Key('retry-load')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('record-week')), findsOneWidget);
    expect(controller.goal!.name, 'Laptop buffer');
    expect(repository.saveCalls, 0);
  });

  testWidgets('expired recovery disables keep-date and saves a viable plan', (
    tester,
  ) async {
    final repository = FakeGoalRepository()
      ..goal = sampleGoal(targetDate: DateTime(2026, 9, 1));
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('open-recovery')));
    await tester.tap(find.byKey(const Key('open-recovery')));
    await tester.pumpAndSettle();
    final disabled = tester.widget<InkWell>(
      find.byKey(const Key('strategy-keepDate')),
    );
    expect(disabled.onTap, isNull);
    expect(find.textContaining('原日期已过'), findsOneWidget);

    await tester.tap(find.byKey(const Key('apply-plan')));
    await tester.pumpAndSettle();
    expect(controller.goal!.plans, hasLength(2));
    expect(controller.goal!.currentPlan.targetDate.isAfter(now), isTrue);
  });

  testWidgets('barrier dismisses event sheet and reopen starts clean', (
    tester,
  ) async {
    final repository = FakeGoalRepository()..goal = sampleGoal();
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('record-week')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('event-amount')), '25');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(controller.goal!.events, isEmpty);

    await tester.tap(find.byKey(const Key('record-week')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextFormField>(
      find.byKey(const Key('event-amount')),
    );
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('completed goal is archived before a clean create flow', (
    tester,
  ) async {
    final repository = FakeGoalRepository()
      ..goal = sampleGoal(
        targetCents: 20000,
        events: <SavingsEvent>[
          SavingsEvent(
            id: 'complete',
            type: SavingsEventType.deposit,
            amountCents: 10000,
            occurredAt: now,
          ),
        ],
      );
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.textContaining('完成日期: 2026年9月29日'), findsWidgets);
    expect(find.textContaining(r'还差 $0.00'), findsNothing);
    repository.failSave = true;
    await tester.ensureVisible(find.byKey(const Key('start-new')));
    await tester.tap(find.byKey(const Key('start-new')));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      tester
          .widget<CupertinoDialogAction>(
            find.widgetWithText(CupertinoDialogAction, '保存并继续'),
          )
          .isDestructiveAction,
      isFalse,
    );
    expect(
      tester
          .widget<CupertinoDialogAction>(
            find.widgetWithText(CupertinoDialogAction, '保存并继续'),
          )
          .isDefaultAction,
      isTrue,
    );
    await tester.tap(find.byKey(const Key('confirm-archive')));
    await tester.pumpAndSettle();

    expect(controller.goal, isNotNull);
    expect(controller.completedGoals, isEmpty);
    expect(find.textContaining('未能保存'), findsOneWidget);

    repository.failSave = false;
    await tester.ensureVisible(find.byKey(const Key('start-new')));
    await tester.tap(find.byKey(const Key('start-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-archive')));
    await tester.pumpAndSettle();

    expect(controller.goal, isNull);
    expect(controller.completedGoals, hasLength(1));
    expect(find.byKey(const Key('submit-goal')), findsOneWidget);

    await tester.ensureVisible(find.text('取消').last);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.history_outlined));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('completed-goal-goal-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('completed-goal-goal-1')));
    await tester.pumpAndSettle();
    expect(find.text('完成日期: 2026年9月29日'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('completed history can be deleted after iOS confirmation', (
    tester,
  ) async {
    final completed = sampleGoal(
      id: 'completed-to-delete',
      targetCents: 20000,
      events: <SavingsEvent>[
        SavingsEvent(
          id: 'finish-delete',
          type: SavingsEventType.deposit,
          amountCents: 10000,
          occurredAt: now,
        ),
      ],
      name: '旧目标',
    );
    final repository = FakeGoalRepository()
      ..completedGoals = <SavingsGoal>[completed];
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.history_outlined));
    await tester.pumpAndSettle();
    final deleteButton = find.byKey(
      const Key('delete-completed-completed-to-delete'),
    );
    expect(deleteButton, findsOneWidget);

    await tester.tap(deleteButton);
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      tester
          .widget<CupertinoDialogAction>(
            find.widgetWithText(CupertinoDialogAction, '永久删除'),
          )
          .isDestructiveAction,
      isTrue,
    );
    await tester.tap(find.widgetWithText(CupertinoDialogAction, '取消'));
    await tester.pumpAndSettle();
    expect(controller.completedGoals, hasLength(1));

    repository.failSave = true;
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('confirm-delete-completed-completed-to-delete')),
    );
    await tester.pumpAndSettle();
    expect(controller.completedGoals, hasLength(1));
    expect(find.textContaining('删除失败'), findsOneWidget);

    repository.failSave = false;
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('confirm-delete-completed-completed-to-delete')),
    );
    await tester.pumpAndSettle();
    expect(controller.completedGoals, isEmpty);
    expect(find.byKey(const Key('create-goal')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('destructive confirmations use iOS alert styling', (
    tester,
  ) async {
    final repository = FakeGoalRepository()..goal = sampleGoal();
    final controller = AppController(repository: repository, now: () => now);
    await controller.initialize();
    await tester.pumpWidget(PjrfxApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.tune_outlined));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('delete-all')));
    await tester.tap(find.byKey(const Key('delete-all')));
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      tester
          .widget<CupertinoDialogAction>(
            find.widgetWithText(CupertinoDialogAction, '永久删除'),
          )
          .isDestructiveAction,
      isTrue,
    );
    await tester.tap(find.widgetWithText(CupertinoDialogAction, '取消'));
    await tester.pumpAndSettle();

    final corruptRepository = FakeGoalRepository()..corrupt = true;
    final corruptController = AppController(
      repository: corruptRepository,
      now: () => now,
    );
    await corruptController.initialize();
    await tester.pumpWidget(PjrfxApp(controller: corruptController));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除损坏记录'));
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
