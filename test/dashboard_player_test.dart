import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;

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
    // First exercise rest is 120s.
    expect(find.text('2:00'), findsOneWidget);
    expect(find.textContaining('Next Up'), findsWidgets);
    expect(find.textContaining('Chest Dips'), findsWidgets);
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
    expect(find.textContaining('Day 1'), findsWidgets);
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
}
