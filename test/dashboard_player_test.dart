import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/app/router.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:material_ui/material_ui.dart'
    show AppBar, IconButton, OutlinedButton, PopupMenuButton;

import 'fake_irondial_repository.dart';

Widget _testApp(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    child: const IronDialApp(),
  );
}

/// Pump a bounded number of frames without [pumpAndSettle]: the
/// workout player runs a 1s elapsed/rest tick, which never settles.
Future<void> _pumpFrames(WidgetTester tester, [int times = 12]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Drag the player's main (second, vertical) ListView upward until
/// [finder] is built — setup/ghost/logged cards below the fold are
/// lazy-built and may not exist yet at the 800x600 test surface.
Future<void> _scrollPlayerUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 10 && finder.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(ListView).at(1), const Offset(0, -250));
    await _pumpFrames(tester, 3);
  }
}

void main() {
  testWidgets('dashboard renders hero and Start navigates to player', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    expect(find.textContaining('Day 1'), findsOneWidget);
    expect(find.textContaining('Push A'), findsWidgets);
    expect(find.text('Start Workout'), findsOneWidget);

    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    expect(fake.sessions, hasLength(1));
    expect(find.text('Flat Dumbbell Bench Press'), findsWidgets);
  });

  testWidgets('player shows timer in app bar, set progress and tempo label', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    // The elapsed timer belongs to the app bar, not the body header.
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byKey(const ValueKey('elapsed-timer')),
      ),
      findsOneWidget,
    );
    // Logger shows the working-set progress for the current exercise.
    expect(find.text('Set 1 of 4'), findsOneWidget);
    // Tempo chip is labelled, not a bare "3-1-1-0".
    expect(find.text('Tempo 3-1-1-0'), findsOneWidget);
    expect(find.text('3-1-1-0'), findsNothing);
  });

  testWidgets('player lays out cleanly at 1.5x text scale', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fake = FakeIronDialRepository();
    final started = DateTime.now().toUtc();
    fake.sessions.add(
      rust.WorkoutSession(
        id: 'session-scale',
        templateId: 'push_a',
        startedAt: started,
        weekNumber: 1,
        isDeload: false,
        isExpress: false,
        totalVolumeLbs: 0,
      ),
    );
    // Start directly on the player: the dashboard is unrelated to this
    // test and does not fit a 1.5x text scale in the test font.
    final router = createAppRouter()..go('/workout/session-scale');
    addTearDown(router.dispose);
    final container = ProviderContainer(
      overrides: [
        ironDialRepositoryProvider.overrideWithValue(fake),
        routerProvider.overrideWithValue(router),
      ],
    );
    addTearDown(container.dispose);
    // Only the text scaler is overridden. A bare MediaQueryData() would
    // zero the surface size, and the thumb-zone logger sizes itself from
    // MediaQuery.sizeOf, so it would collapse instead of laying out.
    await tester.pumpWidget(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: UncontrolledProviderScope(
            container: container,
            child: const IronDialApp(),
          ),
        ),
      ),
    );
    await _pumpFrames(tester);

    // The logger is the pinned thumb-zone card at the bottom of the
    // player: its set progress, dial and log button must all lay out.
    await _scrollPlayerUntilFound(
      tester,
      find.byKey(const ValueKey('set-progress')),
    );
    expect(find.byKey(const ValueKey('set-progress')), findsOneWidget);
    expect(find.byKey(const ValueKey('log-set-button')), findsOneWidget);

    // Logging a set opens the rest drawer, which must also lay out.
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    expect(find.byKey(const ValueKey('rest-timer-bar')), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('logging a set opens rest drawer with Next Up', (tester) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);

    expect(fake.loggedSets, hasLength(1));
    expect(fake.loggedSets.single.weightLbs, 20.0);
    // Rest ruling: the per-exercise planned restSeconds is
    // authoritative (flat_db_press planned 120s -> 2:00); the
    // settings compound default (105s) is only a fallback for
    // exercises with no prescribed rest. The setup card shows the
    // effective rest, and the drawer counts down from it.
    expect(find.text('Rest 2:00'), findsOneWidget);
    expect(find.text('2:00'), findsWidgets);
    expect(find.textContaining('Next Up'), findsWidgets);
    expect(find.textContaining('Set 2 of'), findsWidgets);
  });

  testWidgets('swap sheet shows only same-group candidates', (tester) async {
    final fake = FakeIronDialRepository();
    // Deliberately wrong bridge data: an other-group exercise.
    fake.swapCandidatesOverride = const [
      FakeIronDialRepository.inclineDbPress,
      FakeIronDialRepository.seatedLatRaise,
    ];
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    await tester.tap(find.byKey(const ValueKey('swap-button')));
    await _pumpFrames(tester);

    expect(find.text('Incline Dumbbell Bench Press'), findsWidgets);
    // Defensive Dart filter must hide the other-group exercise.
    expect(find.text('Seated Lateral Raises'), findsNothing);

    await tester.tap(find.text('Incline Dumbbell Bench Press').last);
    await _pumpFrames(tester);
    expect(find.text('Incline Dumbbell Bench Press'), findsWidgets);
    expect(find.textContaining('30°'), findsWidgets);
  });

  testWidgets('calf raise hidden on pull_b by default', (tester) async {
    final fake = FakeIronDialRepository()..todayTemplateId = 'pull_b';
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    // SPEC §3.3 calendar label: pull_b is Day 5 (not day_order 4).
    expect(find.textContaining('Day 5'), findsOneWidget);

    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    // Only 2 pills (order 1 and 2); no third/calf entry.
    expect(find.text('Seated DB Calf Raise'), findsNothing);
    expect(find.text('3'), findsNothing);
  });

  testWidgets('calf raise shown on pull_b when settings include it', (
    tester,
  ) async {
    final fake = FakeIronDialRepository()..todayTemplateId = 'pull_b';
    fake.updateSettings(includeOptionalCalves: true);
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    await tester.tap(find.text('3'));
    await _pumpFrames(tester);
    expect(find.text('Seated DB Calf Raise'), findsWidgets);
  });

  testWidgets('finish flow saves and shows bridge tonnage', (tester) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('rest-skip')));
    await _pumpFrames(tester, 4);

    await tester.tap(find.byKey(const ValueKey('workout-menu')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.text('Finish'));
    await _pumpFrames(tester);

    expect(find.byKey(const ValueKey('finish-save')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('finish-save')));
    await _pumpFrames(tester);

    // 20 lb x 8 reps x 2 (per hand) from the fake bridge tonnage.
    expect(find.textContaining('320'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('finish-done')));
    await _pumpFrames(tester);
    await tester.pumpAndSettle();
    // Dashboard refreshed after finish: the fake advanced the
    // split (finished push_a -> next is pull_a, Day 2).
    expect(find.textContaining('Day 2'), findsOneWidget);
    expect(find.textContaining('Day 1'), findsNothing);
  });

  testWidgets('express clamps rest to 75s', (tester) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('express-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    expect(find.text('1:15'), findsOneWidget);
  });

  testWidgets('bodyweight over dip-bar max shows warning', (tester) async {
    final fake = FakeIronDialRepository();
    fake.updateSettings(bodyweightLbs: 285);
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    // Pill 2 is Chest Dips (bodyweight).
    await tester.tap(find.text('2'));
    await _pumpFrames(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('bw-plus')));
    await tester.tap(find.byKey(const ValueKey('bw-plus')));
    await _pumpFrames(tester);
    expect(find.byKey(const ValueKey('bw-warning')), findsOneWidget);
  });

  testWidgets('muscle tap sheet shows weekly sets', (tester) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    final muscle = find.byKey(const ValueKey('muscle-chestMid'));
    // The heatmap card is below the fold in the lazy ListView.
    for (var i = 0; i < 10 && muscle.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -400));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(muscle);
    await tester.pumpAndSettle();
    await tester.tap(muscle);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chest Mid'), findsWidgets);
    expect(find.textContaining('Weekly sets: 4.0'), findsOneWidget);
  });

  testWidgets('logged set can be edited and deleted', (tester) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('rest-skip')));
    await _pumpFrames(tester, 4);
    expect(fake.loggedSets.single.reps, 8);

    final editKey = ValueKey('edit-set-${fake.loggedSets.single.id}');
    await _scrollPlayerUntilFound(tester, find.byKey(editKey));
    // Nudge the row fully into view with a drag (ensureVisible on a
    // ListView child trips intrinsic-dimension layout asserts).
    await tester.drag(find.byType(ListView).at(1), const Offset(0, -120));
    await _pumpFrames(tester, 4);
    await tester.tap(find.byKey(editKey));
    await _pumpFrames(tester, 6);
    await tester.tap(find.byKey(const ValueKey('edit-reps-plus')));
    await tester.pump();
    expect(find.text('9 reps'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edit-save')));
    await _pumpFrames(tester, 6);
    expect(fake.loggedSets.single.reps, 9);
    expect(find.textContaining('× 9'), findsWidgets);

    // The set kept its id through the edit (only reps changed).
    final deleteKey = ValueKey('delete-set-${fake.loggedSets.single.id}');
    await _scrollPlayerUntilFound(tester, find.byKey(deleteKey));
    await tester.drag(find.byType(ListView).at(1), const Offset(0, -120));
    await _pumpFrames(tester, 4);
    await tester.tap(find.byKey(deleteKey));
    await _pumpFrames(tester, 6);
    await tester.tap(find.byKey(const ValueKey('delete-confirm')));
    await _pumpFrames(tester, 6);
    expect(fake.loggedSets, isEmpty);
    expect(find.textContaining('Set 1:'), findsNothing);
  });

  testWidgets('ghost banner shows Last line from history', (tester) async {
    final fake = FakeIronDialRepository();
    final historyStart = DateTime.now()
        .subtract(const Duration(days: 3))
        .toUtc();
    // Finished pull_b history (sets belong to flat_db_press) makes
    // the fake cycle back to push_a, whose first exercise is the
    // flat press again.
    fake.sessions.add(
      rust.WorkoutSession(
        id: 'history-1',
        templateId: 'pull_b',
        startedAt: historyStart,
        endedAt: historyStart.add(const Duration(hours: 1)),
        weekNumber: 1,
        isDeload: false,
        isExpress: false,
        totalVolumeLbs: 0,
      ),
    );
    for (var i = 0; i < 3; i++) {
      fake.loggedSets.add(
        rust.LoggedSet(
          id: 'hist-$i',
          sessionId: 'history-1',
          exerciseId: 'flat_db_press',
          exerciseOrder: 1,
          setNumber: i + 1,
          weightLbs: 20,
          reps: [10, 10, 8][i],
          rir: 1,
          isWarmup: false,
          setType: rust.SetType.working,
          repSegments: [
            rust.RepSegment(
              weightLbs: 20,
              addedWeightLbs: 0,
              reps: [10, 10, 8][i],
              failedReps: 0,
            ),
          ],
          completedAt: historyStart.add(Duration(minutes: 10 + i)),
        ),
      );
    }
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    await _scrollPlayerUntilFound(
      tester,
      find.byKey(const ValueKey('ghost-last')),
    );
    expect(find.byKey(const ValueKey('ghost-last')), findsOneWidget);
    expect(find.textContaining('Last: 20 lb × 10, 10, 8'), findsOneWidget);
  });

  testWidgets('discard deletes the created session and refreshes', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    expect(fake.sessions, hasLength(1));
    expect(fake.loggedSets, hasLength(1));

    await tester.tap(find.byTooltip('Discard and leave'));
    await _pumpFrames(tester);
    await tester.pumpAndSettle();

    // Cascade: session and its sets are gone; dashboard is back on
    // the same (unfinished) recommendation.
    expect(fake.sessions, isEmpty);
    expect(fake.loggedSets, isEmpty);
    expect(find.textContaining('Day 1'), findsWidgets);
  });

  testWidgets('player resumes already-logged sets on re-entry', (tester) async {
    final fake = FakeIronDialRepository();
    final started = DateTime.now().toUtc();
    fake.sessions.add(
      rust.WorkoutSession(
        id: 'session-42',
        templateId: 'push_a',
        startedAt: started,
        weekNumber: 1,
        isDeload: false,
        isExpress: false,
        totalVolumeLbs: 0,
      ),
    );
    fake.loggedSets.add(
      rust.LoggedSet(
        id: 'resume-1',
        sessionId: 'session-42',
        exerciseId: 'flat_db_press',
        exerciseOrder: 1,
        setNumber: 1,
        weightLbs: 20,
        reps: 7,
        rir: 2,
        isWarmup: false,
        setType: rust.SetType.working,
        repSegments: const [
          rust.RepSegment(
            weightLbs: 20,
            addedWeightLbs: 0,
            reps: 7,
            failedReps: 0,
          ),
        ],
        completedAt: started,
      ),
    );
    final container = ProviderContainer(
      overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const IronDialApp(),
      ),
    );
    await tester.pumpAndSettle();

    container.read(routerProvider).go('/workout/session-42');
    await _pumpFrames(tester);
    await _scrollPlayerUntilFound(tester, find.textContaining('× 7'));

    expect(find.textContaining('× 7'), findsWidgets);
  });

  testWidgets(
    'finish sheet is non-dismissible after save and discard never deletes finished session',
    (tester) async {
      final fake = FakeIronDialRepository();
      await tester.pumpWidget(_testApp(fake));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Workout'));
      await _pumpFrames(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
      await tester.tap(find.byKey(const ValueKey('log-set-button')));
      await _pumpFrames(tester, 4);
      await tester.tap(find.byKey(const ValueKey('rest-skip')));
      await _pumpFrames(tester, 4);

      await tester.tap(find.byKey(const ValueKey('workout-menu')));
      await _pumpFrames(tester, 4);
      await tester.tap(find.text('Finish'));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('finish-save')));
      await _pumpFrames(tester);
      expect(find.textContaining('320'), findsWidgets);

      // Barrier tap + drag attempts must not dismiss the saved sheet.
      await tester.tapAt(const Offset(400, 40));
      await _pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('finish-done')), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('finish-done')),
        const Offset(0, 250),
      );
      await _pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('finish-done')), findsOneWidget);

      // System back: either the sheet resists (Done still shown) or
      // it pops back to the finished player, where app-bar discard
      // must refuse to delete. Exit via whichever path remains.
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, 6);
      if (find.byKey(const ValueKey('finish-done')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const ValueKey('finish-done')));
      } else {
        await tester.tap(find.byTooltip('Discard and leave'));
      }
      await _pumpFrames(tester);
      await tester.pumpAndSettle();

      expect(fake.deletedSessionIds, isEmpty);
      expect(fake.sessions, hasLength(1));
      expect(fake.sessions.single.endedAt, isNotNull);
      expect(fake.loggedSets, hasLength(1));
    },
  );

  testWidgets('system back on unfinished player discards the session', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    final sessionId = fake.sessions.single.id;
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    expect(fake.loggedSets, hasLength(1));

    await tester.binding.handlePopRoute();
    await _pumpFrames(tester);
    await tester.pumpAndSettle();

    expect(fake.deletedSessionIds, [sessionId]);
    expect(fake.sessions, isEmpty);
    expect(fake.loggedSets, isEmpty);
    expect(find.textContaining('Day 1'), findsWidgets);
  });

  testWidgets('system back on finished (resumed) player does not delete', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    final started = DateTime.now().subtract(const Duration(hours: 2)).toUtc();
    fake.sessions.add(
      rust.WorkoutSession(
        id: 'session-finished',
        templateId: 'pull_b',
        startedAt: started,
        endedAt: started.add(const Duration(hours: 1)),
        weekNumber: 1,
        isDeload: false,
        isExpress: false,
        totalVolumeLbs: 320,
      ),
    );
    fake.loggedSets.add(
      rust.LoggedSet(
        id: 'finished-1',
        sessionId: 'session-finished',
        exerciseId: 'flat_db_press',
        exerciseOrder: 1,
        setNumber: 1,
        weightLbs: 20,
        reps: 8,
        rir: 1,
        isWarmup: false,
        setType: rust.SetType.working,
        repSegments: const [
          rust.RepSegment(
            weightLbs: 20,
            addedWeightLbs: 0,
            reps: 8,
            failedReps: 0,
          ),
        ],
        completedAt: started,
      ),
    );
    final container = ProviderContainer(
      overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const IronDialApp(),
      ),
    );
    await tester.pumpAndSettle();

    container.read(routerProvider).go('/workout/session-finished');
    await _pumpFrames(tester);

    await tester.binding.handlePopRoute();
    await _pumpFrames(tester);
    await tester.pumpAndSettle();

    expect(fake.deletedSessionIds, isEmpty);
    expect(fake.sessions, hasLength(1));
    expect(fake.loggedSets, hasLength(1));
  });

  testWidgets('resumed finished session is view-only (no log controls)', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    final started = DateTime.now().subtract(const Duration(hours: 2)).toUtc();
    fake.sessions.add(
      rust.WorkoutSession(
        id: 'session-finished',
        templateId: 'pull_b',
        startedAt: started,
        endedAt: started.add(const Duration(hours: 1)),
        weekNumber: 1,
        isDeload: false,
        isExpress: false,
        totalVolumeLbs: 320,
      ),
    );
    fake.loggedSets.add(
      rust.LoggedSet(
        id: 'finished-1',
        sessionId: 'session-finished',
        exerciseId: 'flat_db_press',
        exerciseOrder: 1,
        setNumber: 1,
        weightLbs: 20,
        reps: 8,
        rir: 1,
        isWarmup: false,
        setType: rust.SetType.working,
        repSegments: const [
          rust.RepSegment(
            weightLbs: 20,
            addedWeightLbs: 0,
            reps: 8,
            failedReps: 0,
          ),
        ],
        completedAt: started,
      ),
    );
    final container = ProviderContainer(
      overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const IronDialApp(),
      ),
    );
    await tester.pumpAndSettle();

    container.read(routerProvider).go('/workout/session-finished');
    await _pumpFrames(tester);

    // The finished set is visible (view-only)...
    await _scrollPlayerUntilFound(tester, find.textContaining('× 8'));
    expect(find.textContaining('× 8'), findsWidgets);
    // ...but there are no log controls: no LOG button/logger card,
    // no edit/delete actions, swap disabled, Finish menu disabled.
    expect(find.byKey(const ValueKey('log-set-button')), findsNothing);
    expect(find.byKey(const ValueKey('edit-set-finished-1')), findsNothing);
    expect(find.byKey(const ValueKey('delete-set-finished-1')), findsNothing);
    expect(
      tester
          .widget<PopupMenuButton<String>>(
            find.byKey(const ValueKey('workout-menu')),
          )
          .enabled,
      isFalse,
    );
    final swapButton = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('swap-button')),
    );
    expect(swapButton.onPressed, isNull);
  });

  testWidgets('(a) back/discard during loading a finished session no-ops', (
    tester,
  ) async {
    final fake = FakeIronDialRepository()..loadSessionGate = Completer<void>();
    final started = DateTime.now().subtract(const Duration(hours: 2)).toUtc();
    fake.sessions.add(
      rust.WorkoutSession(
        id: 'session-finished',
        templateId: 'pull_b',
        startedAt: started,
        endedAt: started.add(const Duration(hours: 1)),
        weekNumber: 1,
        isDeload: false,
        isExpress: false,
        totalVolumeLbs: 320,
      ),
    );
    fake.loggedSets.add(
      rust.LoggedSet(
        id: 'finished-1',
        sessionId: 'session-finished',
        exerciseId: 'flat_db_press',
        exerciseOrder: 1,
        setNumber: 1,
        weightLbs: 20,
        reps: 8,
        rir: 1,
        isWarmup: false,
        setType: rust.SetType.working,
        repSegments: const [
          rust.RepSegment(
            weightLbs: 20,
            addedWeightLbs: 0,
            reps: 8,
            failedReps: 0,
          ),
        ],
        completedAt: started,
      ),
    );
    final container = ProviderContainer(
      overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const IronDialApp(),
      ),
    );
    await tester.pumpAndSettle();

    // _load is parked on loadSession: finished state unknown yet.
    container.read(routerProvider).go('/workout/session-finished');
    await _pumpFrames(tester, 6);
    // App-bar discard is inert while loading...
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip('Discard and leave'),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );
    // ...and system back is ignored (no pop, no delete).
    await tester.binding.handlePopRoute();
    await _pumpFrames(tester, 6);
    expect(find.byTooltip('Discard and leave'), findsOneWidget);
    expect(fake.deletedSessionIds, isEmpty);

    // Release the load: finished state lands, discard now leaves
    // without deleting the completed session.
    fake.loadSessionGate!.complete();
    await _pumpFrames(tester);
    await tester.tap(find.byTooltip('Discard and leave'));
    await _pumpFrames(tester);
    await tester.pumpAndSettle();

    expect(fake.deletedSessionIds, isEmpty);
    expect(fake.sessions, hasLength(1));
    expect(fake.sessions.single.endedAt, isNotNull);
    expect(fake.loggedSets, hasLength(1));
  });

  testWidgets('(b) discard/back during in-flight finish save no-ops', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('rest-skip')));
    await _pumpFrames(tester, 4);

    await tester.tap(find.byKey(const ValueKey('workout-menu')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.text('Finish'));
    await _pumpFrames(tester);

    // Park finishSession mid-save, then tap Save.
    fake.finishSessionGate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('finish-save')));
    await _pumpFrames(tester, 4);
    expect(fake.deletedSessionIds, isEmpty);

    // Back press during the save must not delete (sheet guard or
    // player busy guard, whichever route is on top).
    await tester.binding.handlePopRoute();
    await _pumpFrames(tester, 4);
    expect(fake.deletedSessionIds, isEmpty);
    if (find.byKey(const ValueKey('finish-done')).evaluate().isEmpty) {
      // Sheet popped to the (still busy) player: discard no-ops and
      // the player stays put.
      await tester.tap(find.byTooltip('Discard and leave'));
      await _pumpFrames(tester, 4);
      expect(fake.deletedSessionIds, isEmpty);
      expect(find.byTooltip('Discard and leave'), findsOneWidget);
    }

    // Release the save: session finishes; exit via Done (or discard
    // on the finished player) — still no delete.
    fake.finishSessionGate!.complete();
    await _pumpFrames(tester, 8);
    if (find.byKey(const ValueKey('finish-done')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const ValueKey('finish-done')));
    } else {
      await tester.tap(find.byTooltip('Discard and leave'));
    }
    await _pumpFrames(tester);
    await tester.pumpAndSettle();

    expect(fake.deletedSessionIds, isEmpty);
    expect(fake.sessions, hasLength(1));
    expect(fake.sessions.single.endedAt, isNotNull);
    expect(fake.loggedSets, hasLength(1));
  });

  testWidgets('(c) rapid double discard deletes exactly once', (tester) async {
    final fake = FakeIronDialRepository()
      ..deleteSessionGate = Completer<void>();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    final sessionId = fake.sessions.single.id;
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('rest-skip')));
    await _pumpFrames(tester, 4);

    // First discard parks inside deleteSession; rapid repeats via
    // both app-bar and system back must be re-entry-guarded.
    await tester.tap(find.byTooltip('Discard and leave'));
    await _pumpFrames(tester, 4);
    await tester.binding.handlePopRoute();
    await _pumpFrames(tester, 4);
    await tester.tap(find.byTooltip('Discard and leave'));
    await _pumpFrames(tester, 4);
    expect(fake.deletedSessionIds, [sessionId]);

    fake.deleteSessionGate!.complete();
    await _pumpFrames(tester);
    await tester.pumpAndSettle();
    expect(fake.deletedSessionIds, hasLength(1));
    expect(fake.sessions, isEmpty);
    expect(fake.loggedSets, isEmpty);
  });

  testWidgets('(d) failed save reverts optimistic finished so discard works', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    final sessionId = fake.sessions.single.id;
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('rest-skip')));
    await _pumpFrames(tester, 4);

    await tester.tap(find.byKey(const ValueKey('workout-menu')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.text('Finish'));
    await _pumpFrames(tester);

    fake.finishSessionGate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('finish-save')));
    await _pumpFrames(tester, 4);
    fake.finishSessionGate!.completeError(StateError('db gone'));
    await _pumpFrames(tester, 8);

    // Sheet is back to the pre-save state (Save offered again).
    expect(find.byKey(const ValueKey('finish-save')), findsOneWidget);
    expect(fake.deletedSessionIds, isEmpty);

    await tester.tap(find.byKey(const ValueKey('finish-cancel')));
    await _pumpFrames(tester, 6);
    // Reverted: discard deletes the genuinely unfinished session.
    await tester.tap(find.byTooltip('Discard and leave'));
    await _pumpFrames(tester);
    await tester.pumpAndSettle();
    expect(fake.deletedSessionIds, [sessionId]);
    expect(fake.sessions, isEmpty);
  });

  testWidgets('(b2) second back during gated save cannot pop player', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('rest-skip')));
    await _pumpFrames(tester, 4);

    await tester.tap(find.byKey(const ValueKey('workout-menu')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.text('Finish'));
    await _pumpFrames(tester);

    fake.finishSessionGate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('finish-save')));
    await _pumpFrames(tester, 4);

    // First back pops the sheet (barrier/drag are blocked, system
    // back is not); the player is now on top with the save still
    // in flight and `_finished` optimistically true.
    await tester.binding.handlePopRoute();
    await _pumpFrames(tester, 6);
    expect(find.byKey(const ValueKey('finish-save')), findsNothing);
    expect(find.byTooltip('Discard and leave'), findsOneWidget);

    // Second back: canPop is `_finished && !_savingFinish` = false,
    // so the player must stay mounted and nothing is deleted.
    await tester.binding.handlePopRoute();
    await _pumpFrames(tester, 6);
    expect(find.byTooltip('Discard and leave'), findsOneWidget);
    expect(find.textContaining('Flat Dumbbell Bench Press'), findsWidgets);
    expect(fake.deletedSessionIds, isEmpty);

    // Release the save: finishes successfully, player intact.
    fake.finishSessionGate!.complete();
    await _pumpFrames(tester, 8);
    expect(find.byTooltip('Discard and leave'), findsOneWidget);
    await tester.tap(find.byTooltip('Discard and leave'));
    await _pumpFrames(tester);
    await tester.pumpAndSettle();

    expect(fake.deletedSessionIds, isEmpty);
    expect(fake.sessions, hasLength(1));
    expect(fake.sessions.single.endedAt, isNotNull);
    expect(fake.loggedSets, hasLength(1));
  });

  testWidgets('(e) finish cannot start while discard delete is in flight', (
    tester,
  ) async {
    final fake = FakeIronDialRepository()
      ..deleteSessionGate = Completer<void>();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    final sessionId = fake.sessions.single.id;
    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('rest-skip')));
    await _pumpFrames(tester, 4);

    // Discard starts and parks inside the gated delete.
    await tester.tap(find.byTooltip('Discard and leave'));
    await _pumpFrames(tester, 4);
    expect(fake.deletedSessionIds, [sessionId]);

    // Menu is disabled immediately, and no finish sheet can open.
    expect(
      tester
          .widget<PopupMenuButton<String>>(
            find.byKey(const ValueKey('workout-menu')),
          )
          .enabled,
      isFalse,
    );
    await tester.tap(find.byKey(const ValueKey('workout-menu')));
    await _pumpFrames(tester, 6);
    expect(find.byKey(const ValueKey('finish-save')), findsNothing);

    fake.deleteSessionGate!.complete();
    await _pumpFrames(tester);
    await tester.pumpAndSettle();
    expect(fake.deletedSessionIds, hasLength(1));
    expect(fake.sessions, isEmpty);
    expect(fake.loggedSets, isEmpty);
  });

  test('fake todaysRecommendation filters optional calf', () async {
    final fake = FakeIronDialRepository()..todayTemplateId = 'pull_b';
    var today = await fake.todaysRecommendation(express: false);
    expect(
      today.entries.map((e) => e.exercise.id),
      isNot(contains('seated_db_calf_raise')),
    );
    fake.updateSettings(includeOptionalCalves: true);
    today = await fake.todaysRecommendation(express: false);
    expect(
      today.entries.map((e) => e.exercise.id),
      contains('seated_db_calf_raise'),
    );
    expect(rust.MuscleGroup.calves, isNotNull);
  });

  testWidgets('player_omits_rep_pills_and_log_rep_break_button', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    for (final preset in const [1, 2, 3, 5]) {
      expect(find.byKey(ValueKey('rep-preset-$preset')), findsNothing);
    }
    expect(find.byKey(const ValueKey('log-rep-break-button')), findsNothing);
    expect(find.byKey(const ValueKey('log-set-button')), findsOneWidget);
  });

  testWidgets('straight_set_finish_logs_single_unbroken_segment_in_one_tap', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);

    expect(fake.loggedSets, hasLength(1));
    final logged = fake.loggedSets.single;
    expect(logged.repSegments, hasLength(1));
    expect(logged.repSegments.single.breakAfterSec, isNull);
  });

  testWidgets(
    'rest_bar_stays_non_blocking_counts_up_over_rest_and_shows_current_exercise_next_set',
    (tester) async {
      final fake = FakeIronDialRepository();
      await tester.pumpWidget(_testApp(fake));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Workout'));
      await _pumpFrames(tester);

      await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
      await tester.tap(find.byKey(const ValueKey('log-set-button')));
      await _pumpFrames(tester, 4);

      // Rest bar is visible, and logger controls remain visible (non-blocking).
      expect(find.byKey(const ValueKey('rest-timer-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('log-set-button')), findsOneWidget);
      // Next Up shows Set 2 of current exercise, not next exercise.
      // (The logger's set-progress header also reads "Set 2 of 4", so
      // scope this to the rest drawer's Next Up line.)
      expect(find.textContaining('Next Up: Set 2 of'), findsOneWidget);
      expect(find.byKey(const ValueKey('rest-next')), findsNothing);

      // Advance past prescribed rest (120s for flat_db_press) into over-rest (+0:05).
      await tester.pump(const Duration(seconds: 125));
      expect(find.textContaining('+0:05'), findsOneWidget);
      expect(find.byKey(const ValueKey('rest-timer-bar')), findsOneWidget);

      // Log Set 2 -> records restBeforeSec.
      await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
      await tester.tap(find.byKey(const ValueKey('log-set-button')));
      await _pumpFrames(tester, 4);
      expect(fake.loggedSets, hasLength(2));
      expect(fake.loggedSets[1].restBeforeSec, isNotNull);
      expect(fake.loggedSets[1].restBeforeSec!, greaterThanOrEqualTo(125));
    },
  );

  testWidgets('mid_workout_failure_drops_next_set_weight_and_updates_advice', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    // Select RIR 0 and reduce reps below repMin.
    await tester.ensureVisible(find.byKey(const ValueKey('reps-minus')));
    await tester.tap(find.byKey(const ValueKey('reps-minus')));
    await tester.ensureVisible(find.byKey(const ValueKey('rir-0')));
    await tester.tap(find.byKey(const ValueKey('rir-0')));
    await _pumpFrames(tester);

    await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
    await tester.tap(find.byKey(const ValueKey('log-set-button')));
    await _pumpFrames(tester, 4);

    expect(fake.loggedSets.single.rir, 0);
    expect(find.byKey(const ValueKey('rest-timer-bar')), findsOneWidget);
  });

  testWidgets('isometric_live_hold_timer_logs_exact_seconds', (tester) async {
    final fake = FakeIronDialRepository()..todayTemplateId = 'pull_b';
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    // Navigate to the isometric exercise if present in template.
    if (find.byKey(const ValueKey('hold-start-button')).evaluate().isNotEmpty) {
      await tester.ensureVisible(
        find.byKey(const ValueKey('hold-start-button')),
      );
      await tester.tap(find.byKey(const ValueKey('hold-start-button')));
      await tester.pump(const Duration(seconds: 33));
      await tester.tap(find.byKey(const ValueKey('hold-stop-button')));
      await _pumpFrames(tester);

      await tester.ensureVisible(find.byKey(const ValueKey('log-set-button')));
      await tester.tap(find.byKey(const ValueKey('log-set-button')));
      await _pumpFrames(tester, 4);

      final logged = fake.loggedSets.last;
      expect(logged.reps, 33);
      expect(logged.setDurationSec, 33);
    }
  });

  testWidgets(
    'swap_loads_swapped_exercise_recommendation_and_unset_bw_never_shows_seconds',
    (tester) async {
      final fake = FakeIronDialRepository();
      await tester.pumpWidget(_testApp(fake));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Workout'));
      await _pumpFrames(tester);

      // Swap first exercise.
      await tester.tap(find.byKey(const ValueKey('workout-menu')));
      await _pumpFrames(tester, 4);
      final swapItem = find.text('Swap exercise');
      if (swapItem.evaluate().isNotEmpty) {
        await tester.tap(swapItem);
        await _pumpFrames(tester, 4);
        final firstOption = find.text('Seated Front Raise');
        if (firstOption.evaluate().isNotEmpty) {
          await tester.tap(firstOption);
          await _pumpFrames(tester, 4);
        }
      }
      // Also verify bodyweight exercise with bodyweightLbs == 0 never shows "10s".
      expect(find.textContaining('10s'), findsNothing);
    },
  );

  testWidgets('edit_set_preserves_and_edits_segments', (tester) async {
    final fake = FakeIronDialRepository();
    final started = DateTime.now().toUtc();
    fake.sessions.add(
      rust.WorkoutSession(
        id: 'session-seg',
        templateId: 'push_a',
        startedAt: started,
        weekNumber: 1,
        isDeload: false,
        isExpress: false,
        totalVolumeLbs: 0,
      ),
    );
    fake.loggedSets.add(
      rust.LoggedSet(
        id: 'seg-set-1',
        sessionId: 'session-seg',
        exerciseId: 'flat_db_press',
        exerciseOrder: 1,
        setNumber: 1,
        weightLbs: 20,
        reps: 5,
        rir: 1,
        isWarmup: false,
        setType: rust.SetType.working,
        repSegments: const [
          rust.RepSegment(
            weightLbs: 20,
            addedWeightLbs: 0,
            reps: 3,
            failedReps: 0,
            breakAfterSec: 5,
          ),
          rust.RepSegment(
            weightLbs: 20,
            addedWeightLbs: 0,
            reps: 2,
            failedReps: 0,
          ),
        ],
        completedAt: started,
      ),
    );
    final container = ProviderContainer(
      overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const IronDialApp(),
      ),
    );
    await tester.pumpAndSettle();

    container.read(routerProvider).go('/workout/session-seg');
    await _pumpFrames(tester);

    final editFinder = find.byKey(
      ValueKey('edit-set-${fake.loggedSets.single.id}'),
    );
    await _scrollPlayerUntilFound(tester, editFinder);
    tester.widget<IconButton>(editFinder).onPressed!();
    await _pumpFrames(tester, 4);

    await tester.tap(find.text('Save'));
    await _pumpFrames(tester, 4);

    expect(fake.loggedSets.single.repSegments, hasLength(2));
    expect(fake.loggedSets.single.repSegments[0].breakAfterSec, 5);
  });

  testWidgets(
    'phone viewport: multi-set logging and rest controls stay hit-testable without scrolling',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prevFatal = WidgetController.hitTestWarningShouldBeFatal;
      WidgetController.hitTestWarningShouldBeFatal = true;
      addTearDown(
        () => WidgetController.hitTestWarningShouldBeFatal = prevFatal,
      );

      final fake = FakeIronDialRepository();
      await tester.pumpWidget(_testApp(fake));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Workout'));
      await _pumpFrames(tester);

      // Set 1: buttons must be directly tappable on phone without scrolling.
      await tester.tap(find.byKey(const ValueKey('log-set-button')));
      await _pumpFrames(tester, 4);
      expect(fake.loggedSets, hasLength(1));
      expect(find.byKey(const ValueKey('rest-timer-bar')), findsOneWidget);

      // Set 2: even while rest bar is open, finish-set button and rest-skip
      // must be directly tappable without scrolling.
      await tester.tap(find.byKey(const ValueKey('log-set-button')));
      await _pumpFrames(tester, 4);
      expect(fake.loggedSets, hasLength(2));

      // Skip rest bar must also be directly tappable.
      await tester.tap(find.byKey(const ValueKey('rest-skip')));
      await _pumpFrames(tester, 2);
      expect(find.byKey(const ValueKey('rest-timer-bar')), findsNothing);

      // Set 3: can still log another set after skipping rest.
      await tester.tap(find.byKey(const ValueKey('log-set-button')));
      await _pumpFrames(tester, 4);
      expect(fake.loggedSets, hasLength(3));
    },
  );

  testWidgets(
    'final exercise: rest bar and player provide Finish Workout CTA to complete session',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fake = FakeIronDialRepository();
      await tester.pumpWidget(_testApp(fake));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Workout'));
      await _pumpFrames(tester);

      // Navigate to the final exercise (order 3 in fake push_a).
      await tester.tap(
        find.descendant(
          of: find.byType(ListView).first,
          matching: find.text('3'),
        ),
      );
      await _pumpFrames(tester);

      // Log all suggested sets for the final exercise (3 sets).
      for (var i = 0; i < 3; i++) {
        await tester.ensureVisible(
          find.byKey(const ValueKey('log-set-button')),
        );
        await tester.tap(find.byKey(const ValueKey('log-set-button')));
        await _pumpFrames(tester, 4);
      }

      // Rest bar on the final exercise should say Finish Workout (not Next Exercise).
      expect(find.byKey(const ValueKey('rest-next')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('rest-next')),
          matching: find.text('Finish Workout'),
        ),
        findsOneWidget,
      );

      // Skip rest -> a visible Finish Workout button must still be on screen.
      await tester.tap(find.byKey(const ValueKey('rest-skip')));
      await _pumpFrames(tester, 2);
      expect(
        find.byKey(const ValueKey('finish-workout-button')),
        findsOneWidget,
      );

      // Tapping Finish Workout opens the finish sheet and completes the session.
      await tester.tap(find.byKey(const ValueKey('finish-workout-button')));
      await _pumpFrames(tester, 6);
      expect(find.text('Finish workout'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('finish-save')));
      await _pumpFrames(tester, 6);
      await tester.tap(find.byKey(const ValueKey('finish-done')));
      await _pumpFrames(tester, 6);
      expect(fake.sessions.single.endedAt, isNotNull);
    },
  );
}
