import 'dart:async';

import 'package:diafx/app.dart';
import 'package:diafx/domain/diary_entry.dart';
import 'package:diafx/state/diary_controller.dart';
import 'package:diafx/ui/entry_widgets.dart';
import 'package:diafx/ui/trash_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_repository.dart';

Future<DiaryController> pumpDiary(
  WidgetTester tester, {
  DiarySnapshot initial = const DiarySnapshot(
    entries: <DiaryEntry>[],
    localeCode: 'en',
  ),
}) async {
  final repository = FakeDiaryRepository(
    initial: initial.copyWith(hasCompletedOnboarding: true),
  );
  final controller = DiaryController(repository);
  await controller.initialize();
  await tester.pumpWidget(DiafxApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('DIAFX stays the same when switching from English to Chinese', (
    tester,
  ) async {
    await pumpDiary(tester);
    expect(find.text('DIAFX'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
    expect(find.textContaining('DIAFX · '), findsOneWidget);

    await tester.tap(find.text('简体中文'));
    await tester.pumpAndSettle();
    expect(find.text('设置'), findsOneWidget);
    expect(find.textContaining('DIAFX · '), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('DIAFX'), findsOneWidget);
  });

  testWidgets('bottom spacing adapts to the safe area and keyboard', (
    tester,
  ) async {
    const contentKey = ValueKey<String>('safe_area_content');
    double? spacing;

    Future<void> pumpInsets(MediaQueryData data) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: data,
            child: Builder(
              builder: (context) {
                spacing = bottomSafeSpacing(context);
                return const Scaffold(
                  resizeToAvoidBottomInset: false,
                  body: BottomSafeArea(child: SizedBox.expand(key: contentKey)),
                );
              },
            ),
          ),
        ),
      );
    }

    await pumpInsets(
      const MediaQueryData(
        padding: EdgeInsets.only(bottom: 34),
        viewPadding: EdgeInsets.only(bottom: 34),
      ),
    );
    final safeAreaBottom = tester.getBottomRight(find.byKey(contentKey)).dy;
    final viewBottom =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(spacing, 54);
    expect(safeAreaBottom, viewBottom - 34);

    await pumpInsets(
      const MediaQueryData(
        viewPadding: EdgeInsets.only(bottom: 34),
        viewInsets: EdgeInsets.only(bottom: 300),
      ),
    );
    expect(spacing, 320);
    expect(tester.getBottomRight(find.byKey(contentKey)).dy, safeAreaBottom);
  });

  testWidgets('all standalone pages share the bottom safe area policy', (
    tester,
  ) async {
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetViewInsets);
    final physicalBottomInset = 34 * tester.view.devicePixelRatio;
    tester.view.padding = FakeViewPadding(bottom: physicalBottomInset);
    tester.view.viewPadding = FakeViewPadding(bottom: physicalBottomInset);
    final active = sampleEntry();
    final deleted = sampleEntry(
      id: 'deleted-entry',
      deletedAt: DateTime(2026, 10, 8),
    );
    await pumpDiary(
      tester,
      initial: DiarySnapshot(
        entries: <DiaryEntry>[active, deleted],
        localeCode: 'en',
      ),
    );

    expect(
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .maintainBottomViewPadding,
      isTrue,
    );

    await tester.tap(find.text(active.title));
    await tester.pumpAndSettle();
    final detailList = tester.widget<ListView>(
      find.byKey(const ValueKey<String>('entry_detail_scroll')),
    );
    expect((detailList.padding! as EdgeInsets).bottom, 70);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    final settingsList = tester.widget<ListView>(find.byType(ListView));
    expect((settingsList.padding! as EdgeInsets).bottom, 70);
    await tester.dragUntilVisible(
      find.text('Recently Deleted'),
      find.byType(ListView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    final trashTile = find.ancestor(
      of: find.text('Recently Deleted'),
      matching: find.byType(ListTile),
    );
    expect(trashTile, findsOneWidget);
    await tester.tap(trashTile);
    await tester.pumpAndSettle();
    expect(find.byType(TrashPage), findsOneWidget);
    expect(find.text('Restore'), findsOneWidget);
    final trashList = tester.widget<ListView>(find.byType(ListView));
    expect((trashList.padding! as EdgeInsets).bottom, 70);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('new_entry')));
    await tester.pumpAndSettle();
    final editorList = tester.widget<ListView>(
      find.byKey(const ValueKey<String>('entry_editor_scroll')),
    );
    expect((editorList.padding! as EdgeInsets).bottom, 24);

    final bottomSave = find.byKey(const ValueKey<String>('save_entry_bottom'));
    final logicalViewBottom =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(tester.getSize(bottomSave).height, greaterThanOrEqualTo(48));
    expect(
      tester.getBottomRight(bottomSave).dy,
      lessThanOrEqualTo(logicalViewBottom - 46),
    );

    tester.view.viewInsets = FakeViewPadding(
      bottom: 300 * tester.view.devicePixelRatio,
    );
    await tester.pumpAndSettle();
    expect(bottomSave, findsNothing);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(bottomSave, findsOneWidget);
  });

  testWidgets('selected choice chips use color without checkmarks', (
    tester,
  ) async {
    await pumpDiary(tester);
    await tester.tap(find.byKey(const ValueKey<String>('new_entry')));
    await tester.pumpAndSettle();

    final rawChoiceChips = tester.widgetList<RawChip>(
      find.descendant(
        of: find.byType(ChoiceChip),
        matching: find.byType(RawChip),
      ),
    );
    expect(rawChoiceChips, hasLength(EntryMood.values.length));
    expect(rawChoiceChips.where((chip) => chip.selected), hasLength(1));
    expect(rawChoiceChips.every((chip) => chip.showCheckmark == false), isTrue);
  });

  testWidgets('revisit time uses a bottom sheet with longer options', (
    tester,
  ) async {
    await pumpDiary(tester);
    await tester.tap(find.byKey(const ValueKey<String>('new_entry')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey<String>('entry_editor_scroll')),
      const Offset(0, -420),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('question_field')),
      'What will matter later?',
    );
    await tester.pump();
    await tester.drag(
      find.byKey(const ValueKey<String>('entry_editor_scroll')),
      const Offset(0, -520),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('revisit_dropdown')));
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    for (final label in <String>[
      'In 3 days',
      'In 7 days',
      'In 2 weeks',
      'In 30 days',
      'In 3 months',
      'In 6 months',
      'In 1 year',
    ]) {
      expect(find.descendant(of: sheet, matching: find.text(label)), findsOne);
    }

    final selectedSurface = tester.widget<Material>(
      find.byKey(const ValueKey<String>('revisit_option_surface_7')),
    );
    expect(
      selectedSurface.color,
      Theme.of(tester.element(sheet)).colorScheme.primaryContainer,
    );
    expect(
      find.descendant(of: sheet, matching: find.byIcon(Icons.check_rounded)),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey<String>('revisit_option_365')));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('In 1 year'), findsOneWidget);
  });

  testWidgets(
    'user creates a thread, dismisses and reopens echo, then closes it',
    (tester) async {
      final controller = await pumpDiary(tester);
      expect(find.text('Your first thread starts here'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('new_entry')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('title_field')),
        'A quiet turning point',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('body_field')),
        'I chose to wait before answering.',
      );
      await tester.drag(
        find.byKey(const ValueKey<String>('entry_editor_scroll')),
        const Offset(0, -420),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('question_field')),
        'Will waiting change what I notice?',
      );
      await tester.pump();
      await tester.drag(
        find.byKey(const ValueKey<String>('entry_editor_scroll')),
        const Offset(0, -520),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('revisit_dropdown')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey<String>('save_entry')));
      await tester.pumpAndSettle();

      expect(controller.activeEntries, hasLength(1));
      expect(find.text('A quiet turning point'), findsOneWidget);

      await tester.tap(find.text('A quiet turning point'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('add_echo')),
      );
      await tester.tap(find.byKey(const ValueKey<String>('add_echo')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('echo_body_field')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey<String>('cancel_echo')));
      await tester.pumpAndSettle();
      expect(controller.activeEntries.single.echoes, isEmpty);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('add_echo')),
      );
      await tester.tap(find.byKey(const ValueKey<String>('add_echo')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 110));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('echo_body_field')),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey<String>('add_echo')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('echo_body_field')),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey<String>('add_echo')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('echo_body_field')),
        'The pause made the next step easier to see.',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('save_echo')),
      );
      await tester.tap(find.byKey(const ValueKey<String>('save_echo')));
      await tester.pumpAndSettle();

      expect(controller.activeEntries.single.echoes, hasLength(1));
      expect(controller.activeEntries.single.isClosed, isTrue);
      expect(
        find.text('The pause made the next step easier to see.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('canceling entry editor makes no data change', (tester) async {
    final controller = await pumpDiary(tester);

    await tester.tap(find.byKey(const ValueKey<String>('new_entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('body_field')),
      'A draft that should be discarded.',
    );
    await tester.tap(find.byKey(const ValueKey<String>('cancel_editor')));
    await tester.pumpAndSettle();

    expect(controller.activeEntries, isEmpty);
    expect(find.text('A draft that should be discarded.'), findsNothing);
  });

  testWidgets(
    'pending entry save blocks dismissal and preserves a failed draft',
    (tester) async {
      final repository = FakeDiaryRepository(
        initial: const DiarySnapshot(
          localeCode: 'en',
          hasCompletedOnboarding: true,
          entries: <DiaryEntry>[],
        ),
      );
      final controller = DiaryController(repository);
      await controller.initialize();
      await tester.pumpWidget(DiafxApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new_entry')));
      await tester.pumpAndSettle();

      final body = find.byKey(const Key('body_field'));
      final save = find.byKey(const Key('save_entry'));
      final cancel = find.byKey(const Key('cancel_editor'));
      const draft = 'Keep this page until the write succeeds.';
      await tester.enterText(body, draft);
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      repository.saveGate = Completer<void>();
      repository.failSave = true;
      // These callbacks may still be enabled until the next frame.
      await tester.tap(save);
      await tester.tap(save);
      await tester.tap(cancel);
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();

      expect(tester.widget<TextButton>(save).onPressed, isNull);
      expect(tester.widget<TextButton>(cancel).onPressed, isNull);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('save_entry_bottom')))
            .onPressed,
        isNull,
      );
      final editable = find.descendant(
        of: body,
        matching: find.byType(EditableText),
      );
      expect(
        tester.widget<EditableText>(editable).focusNode.canRequestFocus,
        isFalse,
      );
      expect(repository.saveCount, 1);
      expect(controller.activeEntries, isEmpty);

      repository.saveGate!.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<TextFormField>(body).controller!.text, draft);
      expect(
        tester.widget<EditableText>(editable).focusNode.canRequestFocus,
        isTrue,
      );
      expect(tester.widget<TextButton>(cancel).onPressed, isNotNull);
      expect(controller.activeEntries, isEmpty);
      repository.failSave = false;
      await tester.enterText(body, 'Revised after retry');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(save, findsNothing);
      expect(repository.saveCount, 2);
      expect(controller.activeEntries.single.body, 'Revised after retry');
    },
  );

  testWidgets('failed echo save keeps the sheet and typed draft for retry', (
    tester,
  ) async {
    final entry = sampleEntry();
    final repository = FakeDiaryRepository(
      initial: DiarySnapshot(
        localeCode: 'en',
        hasCompletedOnboarding: true,
        entries: <DiaryEntry>[entry],
      ),
    );
    final controller = DiaryController(repository);
    await controller.initialize();
    await tester.pumpWidget(DiafxApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text(entry.title));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey<String>('add_echo')));
    await tester.tap(find.byKey(const ValueKey<String>('add_echo')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('echo_body_field')),
      'Keep this draft when storage fails.',
    );
    repository.failSave = true;
    await tester.tap(find.byKey(const ValueKey<String>('save_echo')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('echo_body_field')),
      findsOneWidget,
    );
    expect(find.text('Keep this draft when storage fails.'), findsOneWidget);
    expect(controller.entryById(entry.id)!.echoes, isEmpty);

    repository.failSave = false;
    await tester.tap(find.byKey(const ValueKey<String>('save_echo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('echo_body_field')), findsNothing);
    expect(controller.entryById(entry.id)!.echoes, hasLength(1));
  });

  testWidgets('pending echo save blocks back, barrier, and drag dismissal', (
    tester,
  ) async {
    final entry = sampleEntry();
    final repository = FakeDiaryRepository(
      initial: DiarySnapshot(
        localeCode: 'en',
        hasCompletedOnboarding: true,
        entries: <DiaryEntry>[entry],
      ),
    );
    final controller = DiaryController(repository);
    await controller.initialize();
    await tester.pumpWidget(DiafxApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text(entry.title));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey<String>('add_echo')));
    await tester.tap(find.byKey(const ValueKey<String>('add_echo')));
    await tester.pumpAndSettle();
    final idleHandle = tester.getRect(find.byType(BottomSheet)).topCenter;
    await tester.dragFrom(
      idleHandle + const Offset(0, 18),
      const Offset(0, 500),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('echo_body_field')), findsNothing);
    await tester.tap(find.byKey(const Key('add_echo')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('echo_body_field')),
      'Persist this exactly once.',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    repository.saveGate = Completer<void>();
    await tester.tap(find.byKey(const Key('save_echo')));
    await tester.tap(find.byKey(const Key('save_echo')));
    await tester.tap(find.byKey(const Key('cancel_echo')));
    await tester.pump();
    expect(repository.saveCount, 1);

    final editable = find.descendant(
      of: find.byKey(const Key('echo_body_field')),
      matching: find.byType(EditableText),
    );
    expect(
      tester.widget<EditableText>(editable).focusNode.canRequestFocus,
      isFalse,
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('echo_body_field')),
      findsOneWidget,
    );
    await tester.tapAt(const Offset(10, 100));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('echo_body_field')),
      findsOneWidget,
    );
    final handle = tester.getRect(find.byType(BottomSheet)).topCenter;
    await tester.dragFrom(handle + const Offset(0, 18), const Offset(0, 500));
    await tester.pump();
    // An outgoing sheet still has its widgets during the reverse animation.
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      find.byKey(const ValueKey<String>('echo_body_field')),
      findsOneWidget,
    );
    expect(controller.entryById(entry.id)!.echoes, isEmpty);

    repository.saveGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('echo_body_field')), findsNothing);
    expect(find.widgetWithText(AppBar, entry.title), findsOneWidget);
    expect(controller.entryById(entry.id)!.echoes, hasLength(1));
  });

  testWidgets('editing a due thread preserves its exact revisit date', (
    tester,
  ) async {
    final dueDate = DateTime.now().subtract(const Duration(days: 2));
    final entry = sampleEntry(revisitAt: dueDate);
    final controller = await pumpDiary(
      tester,
      initial: DiarySnapshot(localeCode: 'en', entries: <DiaryEntry>[entry]),
    );

    await tester.tap(find.text(entry.title).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('title_field')),
      'Edited without rescheduling',
    );
    await tester.drag(
      find.byKey(const ValueKey<String>('entry_editor_scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('save_entry')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('save_entry')));
    await tester.pumpAndSettle();

    expect(controller.entryById(entry.id)!.revisitAt, dueDate);
    expect(controller.entryById(entry.id)!.isDue(DateTime.now()), isTrue);
  });

  testWidgets(
    'an overdue thread can be moved directly to three days from now',
    (tester) async {
      final dueDate = DateTime.now().subtract(const Duration(days: 2));
      final entry = sampleEntry(revisitAt: dueDate);
      final controller = await pumpDiary(
        tester,
        initial: DiarySnapshot(localeCode: 'zh', entries: <DiaryEntry>[entry]),
      );
      await tester.tap(find.text(entry.title).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey<String>('entry_editor_scroll')),
        const Offset(0, -700),
      );
      await tester.pumpAndSettle();

      final dropdown = find.byKey(const ValueKey<String>('revisit_dropdown'));
      final original = MaterialLocalizations.of(
        tester.element(dropdown),
      ).formatShortDate(dueDate);
      expect(
        find.descendant(of: dropdown, matching: find.text(original)),
        findsOne,
      );
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('revisit_option_3')));
      await tester.pumpAndSettle();
      expect(find.text('3 天后'), findsOneWidget);

      const interval = Duration(days: 3);
      final earliest = DateTime.now().add(interval);
      await tester.tap(find.byKey(const ValueKey<String>('save_entry')));
      await tester.pumpAndSettle();
      final scheduled = controller.entryById(entry.id)!.revisitAt!;
      expect(scheduled.isBefore(earliest), isFalse);
      expect(scheduled.isAfter(DateTime.now().add(interval)), isFalse);
      expect(controller.dueEntries(), isEmpty);
    },
  );

  testWidgets('archive search finds text from a later echo', (tester) async {
    final echo = DiaryEcho(
      id: 'echo-1',
      createdAt: DateTime(2026, 10, 7),
      body: 'A copper-colored answer appeared.',
      shift: EchoShift.changed,
    );
    await pumpDiary(
      tester,
      initial: DiarySnapshot(
        localeCode: 'en',
        entries: <DiaryEntry>[
          sampleEntry(echoes: <DiaryEcho>[echo], closedAt: echo.createdAt),
        ],
      ),
    );

    await tester.tap(find.byIcon(Icons.auto_stories_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('search_field')),
      'copper-colored',
    );
    await tester.pump();

    expect(find.text('A small turning point'), findsOneWidget);
    expect(find.text('No matching threads found.'), findsNothing);
  });

  testWidgets(
    'archive separates journal pages from closed threads during search',
    (tester) async {
      final closedAt = DateTime(2026, 10, 7);
      final controller = await pumpDiary(
        tester,
        initial: DiarySnapshot(
          localeCode: 'zh',
          entries: <DiaryEntry>[
            sampleEntry(id: 'waiting'),
            sampleEntry(id: 'closed', closedAt: closedAt),
            sampleEntry(id: 'plain', question: '', closedAt: closedAt),
            sampleEntry(
              id: 'older',
              title: 'Trail notes',
              question: '',
            ).copyWith(clearRevisitAt: true),
            sampleEntry(
              id: 'trash',
              question: '',
              closedAt: closedAt,
              deletedAt: closedAt,
            ),
          ],
        ),
      );
      await tester.tap(find.byIcon(Icons.auto_stories_outlined));
      await tester.pumpAndSettle();

      Future<void> checkFilter(String label, List<String> ids) async {
        await tester.tap(find.widgetWithText(ChoiceChip, label));
        await tester.pumpAndSettle();
        final cards = tester.widgetList<EntryCard>(find.byType(EntryCard));
        expect(cards.map((card) => card.entry.id), unorderedEquals(ids));
      }

      await checkFilter('完成', ['closed']);
      await checkFilter('等待', ['waiting']);
      await checkFilter('普通日记页', ['plain', 'older']);
      await checkFilter('全部', ['closed', 'waiting', 'plain', 'older']);

      await controller.setLocale('en');
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('search_field')), 'TRAIL');
      await tester.pumpAndSettle();
      await checkFilter('Closed', []);
      expect(find.text('No matching threads found.'), findsOneWidget);
      await checkFilter('Journal page', ['older']);
    },
  );

  testWidgets('trash preview is read-only and restores only the chosen page', (
    tester,
  ) async {
    final selected = sampleEntry(
      id: 'selected',
      deletedAt: DateTime(2026, 10, 2),
      echoes: [
        DiaryEcho(
          id: 'answer',
          createdAt: DateTime(2026, 10),
          shift: EchoShift.clearer,
          body: 'It feels much easier today.',
        ),
      ],
    );
    final other = sampleEntry(
      id: 'other',
      deletedAt: DateTime(2026, 10, 1),
      body: 'A different page with the same title.',
    );
    final controller = await pumpDiary(
      tester,
      initial: DiarySnapshot(localeCode: 'en', entries: [other, selected]),
    );
    await tester.tap(find.byIcon(Icons.auto_stories_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recently Deleted · 2'));
    await tester.pumpAndSettle();
    expect(find.text(selected.title), findsNWidgets(2));
    expect(find.text(selected.body), findsNothing);

    final preview = find.byKey(const Key('preview-selected'));
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.text(selected.body), findsOneWidget);
    expect(find.text(other.body), findsNothing);
    expect(find.text(selected.futureQuestion), findsOneWidget);
    expect(find.text(selected.echoes.single.body), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byType(PopupMenuButton<String>), findsNothing);
    expect(find.byKey(const Key('add_echo')), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(controller.trashEntries, hasLength(2));
    expect(controller.activeEntries, isEmpty);

    await tester.tap(preview);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(find.byType(TrashPage), findsOneWidget);
    expect(controller.trashEntries.single.id, other.id);
    expect(controller.activeEntries.single.id, selected.id);
    expect(
      controller.activeEntries.single.echoes.single.body,
      selected.echoes.single.body,
    );
  });

  testWidgets(
    'untitled trash preview and deletion confirmation identify the page on a small screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deleted = sampleEntry(
        title: '',
        body: '去江边散步的时候遇到了老朋友。',
        deletedAt: DateTime(2026, 10, 1),
      );
      final controller = await pumpDiary(
        tester,
        initial: DiarySnapshot(localeCode: 'zh', entries: [deleted]),
      );
      await tester.tap(find.byIcon(Icons.auto_stories_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('最近删除 · 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('预览'));
      await tester.pumpAndSettle();
      expect(find.text('无标题的一页'), findsOneWidget);
      expect(find.text(deleted.body), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久删除'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AlertDialog, deleted.body), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(controller.trashEntries.single.id, deleted.id);
      expect(tester.takeException(), isNull);
    },
  );

  for (final preview in [false, true]) {
    testWidgets(
      'restore failure from ${preview ? 'preview' : 'trash'} keeps the page and allows retry',
      (tester) async {
        final deleted = sampleEntry(deletedAt: DateTime(2026, 10, 1));
        final repository = FakeDiaryRepository(
          initial: DiarySnapshot(
            localeCode: 'en',
            hasCompletedOnboarding: true,
            entries: <DiaryEntry>[deleted],
          ),
        );
        final controller = DiaryController(repository);
        await controller.initialize();
        await tester.pumpWidget(DiafxApp(controller: controller));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.auto_stories_outlined));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Recently Deleted · 1'));
        await tester.pumpAndSettle();
        if (preview) {
          await tester.tap(find.text('Preview'));
          await tester.pumpAndSettle();
          expect(repository.saveCount, 0);
        }
        repository.failSave = true;

        await tester.tap(find.text('Restore'));
        await tester.pumpAndSettle();

        expect(
          find.text('Not saved; existing data was unchanged.'),
          findsOneWidget,
        );
        expect(controller.trashEntries.single.id, deleted.id);
        expect(repository.stored.entries.single.isDeleted, isTrue);
        repository.failSave = false;
        await tester.tap(find.text('Restore'));
        await tester.pumpAndSettle();
        expect(controller.trashEntries, isEmpty);
        expect(controller.activeEntries.single.id, deleted.id);
        expect(repository.saveCount, 2);
      },
    );
  }

  testWidgets('clipboard platform failure is reported without success', (
    tester,
  ) async {
    final entry = sampleEntry();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        throw PlatformException(code: 'clipboard-unavailable');
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await pumpDiary(
      tester,
      initial: DiarySnapshot(localeCode: 'en', entries: <DiaryEntry>[entry]),
    );
    await tester.tap(find.text(entry.title));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Copy full record'));
    await tester.pumpAndSettle();

    expect(
      find.text('Could not write to the system clipboard. Nothing was copied.'),
      findsOneWidget,
    );
    expect(find.text('Copied to the system clipboard'), findsNothing);
  });

  testWidgets(
    'Chinese locale and compact large-text home stay exception-free',
    (tester) async {
      addTearDown(() => tester.view.resetPhysicalSize());
      addTearDown(() => tester.view.resetDevicePixelRatio());
      addTearDown(
        () => tester.platformDispatcher.clearTextScaleFactorTestValue(),
      );
      tester.view.physicalSize = const Size(640, 1136);
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = 3.2;
      final longEntry = sampleEntry(
        title: '这是一个用于验证小屏幕和大字体的很长标题',
        body: List<String>.filled(20, '这段文字会换行但不应遮住主要操作。').join(),
        question: '等一周以后，最重要的变化会是什么？',
      );

      await pumpDiary(
        tester,
        initial: DiarySnapshot(
          localeCode: 'zh',
          entries: <DiaryEntry>[longEntry],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DIAFX'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('new_entry')), findsOneWidget);
      expect(tester.takeException(), isNull);

      final titleFinder = find.text(longEntry.title);
      final homeList = find
          .ancestor(of: titleFinder, matching: find.byType(ListView))
          .first;
      await tester.dragUntilVisible(
        titleFinder,
        homeList,
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      await tester.drag(homeList, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.drag(homeList, const Offset(0, -220));
      await tester.pumpAndSettle();
      await tester.tap(titleFinder);
      await tester.pumpAndSettle();
      expect(find.text('当时写下'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('body_field')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.tune_rounded));
      await tester.pumpAndSettle();
      expect(find.text('数据与隐私'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unreadable storage presents a retry lock screen', (
    tester,
  ) async {
    final repository = FakeDiaryRepository(failLoad: true);
    final controller = DiaryController(repository);
    await controller.initialize();
    await tester.pumpWidget(DiafxApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Local diary data is unavailable'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('new_entry')), findsNothing);
  });
}
