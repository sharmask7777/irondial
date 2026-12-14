import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/app/router.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;

/// In-memory [IronDialRepository] fake: widget tests must never load
/// the native Rust library, so the app under test is always driven
/// with this override instead of the bridge-backed repository.
class FakeIronDialRepository implements IronDialRepository {
  static final _defaultSettings = rust.UserSettings(
    unit: rust.WeightUnit.lbs,
    bodyweightLbs: 180,
    splitMode: rust.SplitMode.fourDay,
    expressModeDefault: false,
    includeOptionalCalves: false,
    deloadFrequencyWeeks: 6,
    hapticsEnabled: true,
    soundEnabled: true,
    restCompoundSec: 105,
    restIsolationSec: 60,
    dialIncrementsLbs: Float64List.fromList(const [
      5.0,
      7.5,
      10.0,
      12.5,
      15.0,
      17.5,
      20.0,
      22.5,
      25.0,
      30.0,
      35.0,
      40.0,
      45.0,
      50.0,
      52.5,
    ]),
  );

  static const _exercise = rust.ExerciseDefinition(
    id: 'fake_exercise',
    name: 'Fake Exercise',
    usesPowerbells: true,
    isCompound: true,
    benchAngle: rust.BenchAngle.flat0,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.dumbbellPerHand,
    primaryMuscles: [rust.MuscleGroup.chestMid],
    secondaryMuscles: [],
    tempo: '2-1-1-0',
    formCues: [],
    swapGroupId: 'fake_group',
    svgPoseKey: 'fake',
  );

  rust.UserSettings settings = _defaultSettings;
  final List<rust.WorkoutSession> sessions = [];

  @override
  Future<rust.UserSettings> getSettings() async => settings;

  @override
  Future<void> saveSettings(rust.UserSettings newSettings) async {
    settings = newSettings;
  }

  @override
  Future<rust.TodayWorkout> todaysRecommendation({
    required bool express,
  }) async {
    return rust.TodayWorkout(
      template: const rust.WorkoutTemplate(
        id: 'push_a',
        splitMode: rust.SplitMode.fourDay,
        dayOrder: 1,
        title: 'Push A',
        planned: [],
      ),
      isExpress: express,
      isDeloadSuggested: false,
      entries: const [],
    );
  }

  @override
  Future<List<rust.ExerciseDefinition>> listExercises() async => [_exercise];

  @override
  Future<rust.ExerciseDefinition> getExercise(String exerciseId) async =>
      _exercise;

  @override
  Future<List<rust.WorkoutTemplate>> listTemplates() async => const [];

  @override
  Future<rust.WorkoutTemplate> getTemplate(String templateId) async =>
      const rust.WorkoutTemplate(
        id: 'push_a',
        splitMode: rust.SplitMode.fourDay,
        dayOrder: 1,
        title: 'Push A',
        planned: [],
      );

  @override
  Future<void> createSession(rust.WorkoutSession session) async {
    sessions.add(session);
  }

  @override
  Future<void> logSet(rust.LoggedSet set) async {}

  @override
  Future<rust.WorkoutSession> finishSession({
    required String sessionId,
    required DateTime endedAt,
    int? perceivedFatigue,
    String? notes,
  }) async {
    return rust.WorkoutSession(
      id: sessionId,
      templateId: 'push_a',
      startedAt: endedAt,
      endedAt: endedAt,
      weekNumber: 1,
      isDeload: false,
      isExpress: false,
      totalVolumeLbs: 0,
      perceivedFatigue: perceivedFatigue,
      notes: notes,
    );
  }

  @override
  Future<List<rust.WorkoutSession>> listSessions() async => List.of(sessions);

  @override
  Future<rust.SessionDetail> loadSession(String sessionId) async {
    return rust.SessionDetail(
      session: sessions.firstWhere((s) => s.id == sessionId),
      sets: const [],
    );
  }

  @override
  Future<Map<rust.MuscleGroup, rust.RecoveryZone>> recoveryMap() async => {
    for (final group in rust.MuscleGroup.values) group: rust.RecoveryZone.ready,
  };

  @override
  Future<Map<rust.MuscleGroup, double>> weeklyMuscleSets() async => {
    for (final group in rust.MuscleGroup.values) group: 0.0,
  };

  @override
  Future<double?> best1RmForExercise(String exerciseId) async => null;

  @override
  Future<bool> shouldSuggestDeload() async => false;

  @override
  Future<List<rust.ExerciseDefinition>> swapCandidates(
    String exerciseId,
  ) async => const [];

  @override
  Future<List<(double, int)>> warmupSetsForFirstExercise({
    required int exerciseOrder,
    required double targetWeightLbs,
  }) async => const [];

  @override
  Future<String> exportBackup() async => '{}';

  @override
  Future<void> importBackup(String json) async {}

  @override
  Future<String> exportCsv() async => '';
}

Widget _testApp(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    child: const IronDialApp(),
  );
}

void main() {
  testWidgets('app boots with fake repository and switches tabs', (
    tester,
  ) async {
    await tester.pumpWidget(_testApp(FakeIronDialRepository()));
    await tester.pumpAndSettle();

    expect(find.text('Today dashboard placeholder'), findsOneWidget);

    await tester.tap(find.text('Analytics'));
    await tester.pumpAndSettle();
    expect(find.text('Analytics placeholder'), findsOneWidget);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('History placeholder'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Settings placeholder'), findsOneWidget);

    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('Today dashboard placeholder'), findsOneWidget);
  });

  testWidgets('workout route is full-screen with session id', (tester) async {
    final container = ProviderContainer(
      overrides: [
        ironDialRepositoryProvider.overrideWithValue(FakeIronDialRepository()),
      ],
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
    await tester.pumpAndSettle();

    expect(find.text('Workout session placeholder'), findsOneWidget);
    expect(find.text('Session: session-42'), findsOneWidget);
    // Full-screen: no bottom navigation bar on this route.
    expect(find.text('Analytics'), findsNothing);

    await tester.tap(find.text('Back to Today'));
    await tester.pumpAndSettle();
    expect(find.text('Today dashboard placeholder'), findsOneWidget);
  });
}
