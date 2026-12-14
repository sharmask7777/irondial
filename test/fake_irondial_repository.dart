import 'dart:typed_data';

import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;

/// In-memory [IronDialRepository] fake: widget tests must never load
/// the native Rust library, so the app under test is always driven
/// with this override instead of the bridge-backed repository.
///
/// Behaviour mirrors the bridge rules that Task 9 UI relies on:
/// - optional planned exercises (calf raise) are filtered out of
///   [todaysRecommendation] unless `settings.includeOptionalCalves`;
/// - [swapCandidates] returns same-`swapGroupId` exercises only,
///   unless [swapCandidatesOverride] is set to deliberately wrong
///   data (used to prove the Dart layer filters defensively);
/// - warm-up sets are populated only for exercise order 1.
class FakeIronDialRepository implements IronDialRepository {
  FakeIronDialRepository() : settings = _defaultSettings;

  static const _increments = [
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
  ];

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
    dialIncrementsLbs: Float64List.fromList(_increments),
  );

  // -- Fake catalog -------------------------------------------------

  static const flatDbPress = rust.ExerciseDefinition(
    id: 'flat_db_press',
    name: 'Flat Dumbbell Bench Press',
    usesPowerbells: true,
    isCompound: true,
    benchAngle: rust.BenchAngle.flat0,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.dumbbellPerHand,
    primaryMuscles: [rust.MuscleGroup.chestMid],
    secondaryMuscles: [rust.MuscleGroup.frontDelts, rust.MuscleGroup.triceps],
    tempo: '3-1-1-0',
    formCues: ['Feet flat and relaxed; zero leg drive.'],
    swapGroupId: 'horiz_push',
    svgPoseKey: 'flat_db_press',
  );

  static const inclineDbPress = rust.ExerciseDefinition(
    id: 'incline_db_press',
    name: 'Incline Dumbbell Bench Press',
    usesPowerbells: true,
    isCompound: true,
    benchAngle: rust.BenchAngle.incline30,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.dumbbellPerHand,
    primaryMuscles: [rust.MuscleGroup.chestUpper],
    secondaryMuscles: [rust.MuscleGroup.frontDelts, rust.MuscleGroup.triceps],
    tempo: '3-1-1-0',
    formCues: ['Lock upper back into 30° pad; feet relaxed.'],
    swapGroupId: 'horiz_push',
    svgPoseKey: 'incline_db_press',
  );

  static const floorPressDb = rust.ExerciseDefinition(
    id: 'floor_press_db',
    name: 'Floor Press DB',
    usesPowerbells: true,
    isCompound: true,
    benchAngle: rust.BenchAngle.none,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.dumbbellPerHand,
    primaryMuscles: [rust.MuscleGroup.chestMid],
    secondaryMuscles: [rust.MuscleGroup.triceps],
    tempo: '3-1-1-0',
    formCues: ['Shoulder-friendly floor press.'],
    swapGroupId: 'horiz_push',
    svgPoseKey: 'floor_press_db',
  );

  static const chestDips = rust.ExerciseDefinition(
    id: 'chest_dips',
    name: 'Chest Dips (Forward Lean)',
    usesPowerbells: false,
    isCompound: true,
    benchAngle: rust.BenchAngle.none,
    dipBarHeight: rust.DipBarHeight.high93Cm,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.bodyweight,
    primaryMuscles: [rust.MuscleGroup.chestLower],
    secondaryMuscles: [rust.MuscleGroup.triceps, rust.MuscleGroup.frontDelts],
    tempo: '3-1-1-0',
    formCues: ['Cross ankles loosely behind; do not kick legs.'],
    swapGroupId: 'dip_push',
    svgPoseKey: 'chest_dips',
  );

  static const seatedLatRaise = rust.ExerciseDefinition(
    id: 'seated_lat_raise',
    name: 'Seated Lateral Raises',
    usesPowerbells: true,
    isCompound: false,
    benchAngle: rust.BenchAngle.upright85,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.dumbbellPerHand,
    primaryMuscles: [rust.MuscleGroup.sideDelts],
    secondaryMuscles: [rust.MuscleGroup.traps],
    tempo: '2-1-1-0',
    formCues: ['Stay seated upright; zero hip/knee momentum.'],
    swapGroupId: 'lat_delt',
    svgPoseKey: 'seated_lat_raise',
  );

  static const csDbRowWide = rust.ExerciseDefinition(
    id: 'cs_db_row_wide',
    name: 'Chest-Supported Wide-Grip DB Row',
    usesPowerbells: true,
    isCompound: true,
    benchAngle: rust.BenchAngle.incline30,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.dumbbellPerHand,
    primaryMuscles: [rust.MuscleGroup.upperBack, rust.MuscleGroup.rearDelts],
    secondaryMuscles: [rust.MuscleGroup.traps, rust.MuscleGroup.biceps],
    tempo: '2-1-1-0',
    formCues: ['Pull elbows wide; chest anchored to bench.'],
    swapGroupId: 'horiz_pull',
    svgPoseKey: 'cs_db_row_wide',
  );

  static const dipBarLsitHold = rust.ExerciseDefinition(
    id: 'dip_bar_lsit_hold',
    name: 'Dip Bar L-Sit / Tuck Hold',
    usesPowerbells: false,
    isCompound: false,
    benchAngle: rust.BenchAngle.none,
    dipBarHeight: rust.DipBarHeight.high93Cm,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.isometricSeconds,
    primaryMuscles: [rust.MuscleGroup.core],
    secondaryMuscles: [rust.MuscleGroup.triceps],
    tempo: 'Isometric',
    formCues: ['Depress shoulders hard; hold suspended.'],
    swapGroupId: 'core_iso',
    svgPoseKey: 'dip_bar_lsit_hold',
  );

  static const seatedDbCalfRaise = rust.ExerciseDefinition(
    id: 'seated_db_calf_raise',
    name: 'Seated DB Calf Raise',
    usesPowerbells: true,
    isCompound: false,
    benchAngle: rust.BenchAngle.flat0,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.dumbbellPerHand,
    primaryMuscles: [rust.MuscleGroup.calves],
    secondaryMuscles: [],
    tempo: '2-2-1-0',
    formCues: ['Dumbbells on mid-thigh; never on kneecaps.'],
    swapGroupId: 'calf_iso',
    svgPoseKey: 'seated_db_calf_raise',
  );

  static const catalog = <rust.ExerciseDefinition>[
    flatDbPress,
    inclineDbPress,
    floorPressDb,
    chestDips,
    seatedLatRaise,
    csDbRowWide,
    dipBarLsitHold,
    seatedDbCalfRaise,
  ];

  static rust.ExerciseDefinition exerciseById(String id) =>
      catalog.firstWhere((e) => e.id == id, orElse: () => flatDbPress);

  static const pushATemplate = rust.WorkoutTemplate(
    id: 'push_a',
    splitMode: rust.SplitMode.fourDay,
    dayOrder: 1,
    title: 'Push A',
    planned: [],
  );

  static const pullBTemplate = rust.WorkoutTemplate(
    id: 'pull_b',
    splitMode: rust.SplitMode.fourDay,
    dayOrder: 4,
    title: 'Pull B',
    planned: [],
  );

  // -- Mutable fake state --------------------------------------------

  rust.UserSettings settings;

  /// Which template [todaysRecommendation] should serve.
  String todayTemplateId = 'push_a';

  bool deloadSuggested = false;

  final List<rust.WorkoutSession> sessions = [];
  final List<rust.LoggedSet> loggedSets = [];

  /// When set, [swapCandidates] returns this verbatim (even wrong
  /// groups) so tests can prove the Dart defensive filter.
  List<rust.ExerciseDefinition>? swapCandidatesOverride;

  /// Test helper: rebuild settings with one flag flipped.
  void updateSettings({
    bool? includeOptionalCalves,
    bool? expressModeDefault,
    double? bodyweightLbs,
  }) {
    settings = rust.UserSettings(
      unit: settings.unit,
      bodyweightLbs: bodyweightLbs ?? settings.bodyweightLbs,
      splitMode: settings.splitMode,
      expressModeDefault: expressModeDefault ?? settings.expressModeDefault,
      includeOptionalCalves:
          includeOptionalCalves ?? settings.includeOptionalCalves,
      deloadFrequencyWeeks: settings.deloadFrequencyWeeks,
      hapticsEnabled: settings.hapticsEnabled,
      soundEnabled: settings.soundEnabled,
      restCompoundSec: settings.restCompoundSec,
      restIsolationSec: settings.restIsolationSec,
      dialIncrementsLbs: settings.dialIncrementsLbs,
    );
  }

  rust.TodayExerciseEntry _entry(
    int order,
    rust.ExerciseDefinition exercise, {
    required int targetSets,
    required int expressSets,
    required int repMin,
    required int repMax,
    required int restSeconds,
    bool isOptional = false,
    double suggestedWeight = 20,
    int suggestedReps = 8,
    String? badge,
    String rationale = 'Fake rationale',
    List<(double, int)> warmups = const [],
  }) {
    return rust.TodayExerciseEntry(
      exerciseOrder: order,
      planned: rust.PlannedExercise(
        exerciseId: exercise.id,
        targetSets: targetSets,
        expressSets: expressSets,
        repMin: repMin,
        repMax: repMax,
        targetRir: 1,
        restSeconds: restSeconds,
        isOptional: isOptional,
      ),
      exercise: exercise,
      recommendation: rust.NextTargetRecommendation(
        suggestedWeightLbs: suggestedWeight,
        suggestedReps: suggestedReps,
        suggestedSets: targetSets,
        badge: badge,
        rationale: rationale,
        warmupSets: warmups,
      ),
    );
  }

  List<rust.TodayExerciseEntry> _pushAEntries({required bool express}) {
    final entries = [
      _entry(
        1,
        flatDbPress,
        targetSets: 4,
        expressSets: 3,
        repMin: 8,
        repMax: 10,
        restSeconds: 120,
        suggestedWeight: 20,
        suggestedReps: 8,
        badge: 'LEVEL UP DIAL',
        rationale: 'All sets hit rep max — step up one notch.',
        warmups: const [(10.0, 10), (12.5, 5)],
      ),
      _entry(
        2,
        chestDips,
        targetSets: 3,
        expressSets: 2,
        repMin: 8,
        repMax: 12,
        restSeconds: 90,
        suggestedWeight: 180,
        suggestedReps: 8,
      ),
      _entry(
        3,
        seatedLatRaise,
        targetSets: 3,
        expressSets: 2,
        repMin: 12,
        repMax: 15,
        restSeconds: 60,
        suggestedWeight: 10,
        suggestedReps: 12,
      ),
    ];
    if (!express) return entries;
    return [
      for (final e in entries)
        rust.TodayExerciseEntry(
          exerciseOrder: e.exerciseOrder,
          planned: e.planned,
          exercise: e.exercise,
          recommendation: rust.NextTargetRecommendation(
            suggestedWeightLbs: e.recommendation.suggestedWeightLbs,
            suggestedReps: e.recommendation.suggestedReps,
            suggestedSets: e.planned.expressSets,
            badge: e.recommendation.badge,
            rationale: e.recommendation.rationale,
            warmupSets: e.recommendation.warmupSets,
          ),
        ),
    ];
  }

  List<rust.TodayExerciseEntry> _pullBEntries() {
    final all = [
      _entry(
        1,
        csDbRowWide,
        targetSets: 4,
        expressSets: 3,
        repMin: 10,
        repMax: 12,
        restSeconds: 90,
        suggestedWeight: 22.5,
        suggestedReps: 10,
        warmups: const [(10.0, 10), (15.0, 5)],
      ),
      _entry(
        2,
        dipBarLsitHold,
        targetSets: 3,
        expressSets: 2,
        repMin: 20,
        repMax: 40,
        restSeconds: 60,
        suggestedWeight: 0,
        suggestedReps: 20,
      ),
      _entry(
        3,
        seatedDbCalfRaise,
        targetSets: 3,
        expressSets: 2,
        repMin: 15,
        repMax: 20,
        restSeconds: 45,
        isOptional: true,
        suggestedWeight: 15,
        suggestedReps: 15,
      ),
    ];
    // Mirror the bridge: optional exercises hidden unless enabled.
    return [
      for (final e in all)
        if (!e.planned.isOptional || settings.includeOptionalCalves) e,
    ];
  }

  // -- Repository implementation --------------------------------------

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
    if (todayTemplateId == 'pull_b') {
      return rust.TodayWorkout(
        template: pullBTemplate,
        isExpress: express,
        isDeloadSuggested: deloadSuggested,
        entries: _pullBEntries(),
      );
    }
    return rust.TodayWorkout(
      template: pushATemplate,
      isExpress: express,
      isDeloadSuggested: deloadSuggested,
      entries: _pushAEntries(express: express),
    );
  }

  @override
  Future<List<rust.ExerciseDefinition>> listExercises() async => catalog;

  @override
  Future<rust.ExerciseDefinition> getExercise(String exerciseId) async =>
      exerciseById(exerciseId);

  @override
  Future<List<rust.WorkoutTemplate>> listTemplates() async => const [
    pushATemplate,
    pullBTemplate,
  ];

  @override
  Future<rust.WorkoutTemplate> getTemplate(String templateId) async =>
      templateId == 'pull_b' ? pullBTemplate : pushATemplate;

  @override
  Future<void> createSession(rust.WorkoutSession session) async {
    sessions.add(session);
  }

  @override
  Future<void> logSet(rust.LoggedSet set) async {
    loggedSets.add(set);
  }

  @override
  Future<rust.WorkoutSession> finishSession({
    required String sessionId,
    required DateTime endedAt,
    int? perceivedFatigue,
    String? notes,
  }) async {
    var tonnage = 0.0;
    for (final set in loggedSets.where((s) => s.sessionId == sessionId)) {
      if (set.isWarmup) continue;
      final ex = exerciseById(set.exerciseId);
      final multiplier = switch (ex.loadType) {
        rust.LoadType.dumbbellPerHand => 2.0,
        rust.LoadType.singleDumbbell => 1.0,
        rust.LoadType.bodyweight => 1.0,
        rust.LoadType.isometricSeconds => 0.0,
      };
      tonnage += set.weightLbs * set.reps * multiplier;
    }
    final startedAt = sessions
        .where((s) => s.id == sessionId)
        .map((s) => s.startedAt)
        .firstOrNull;
    return rust.WorkoutSession(
      id: sessionId,
      templateId: 'push_a',
      startedAt: startedAt ?? endedAt,
      endedAt: endedAt,
      weekNumber: 1,
      isDeload: false,
      isExpress: false,
      totalVolumeLbs: tonnage,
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
      sets: loggedSets.where((s) => s.sessionId == sessionId).toList(),
    );
  }

  @override
  Future<Map<rust.MuscleGroup, rust.RecoveryZone>> recoveryMap() async => {
    for (final group in rust.MuscleGroup.values)
      group: group == rust.MuscleGroup.chestMid
          ? rust.RecoveryZone.fatigued
          : group == rust.MuscleGroup.lats
          ? rust.RecoveryZone.recovering
          : rust.RecoveryZone.ready,
  };

  @override
  Future<Map<rust.MuscleGroup, double>> weeklyMuscleSets() async => {
    for (final group in rust.MuscleGroup.values)
      group: group == rust.MuscleGroup.chestMid ? 4.0 : 0.0,
  };

  @override
  Future<double?> best1RmForExercise(String exerciseId) async => null;

  @override
  Future<bool> shouldSuggestDeload() async => deloadSuggested;

  @override
  Future<List<rust.ExerciseDefinition>> swapCandidates(
    String exerciseId,
  ) async {
    if (swapCandidatesOverride != null) return swapCandidatesOverride!;
    final group = exerciseById(exerciseId).swapGroupId;
    return [
      for (final e in catalog)
        if (e.swapGroupId == group && e.id != exerciseId) e,
    ];
  }

  @override
  Future<List<(double, int)>> warmupSetsForFirstExercise({
    required int exerciseOrder,
    required double targetWeightLbs,
  }) async {
    if (exerciseOrder != 1) return const [];
    return const [(10.0, 10), (12.5, 5)];
  }

  @override
  Future<String> exportBackup() async => '{}';

  @override
  Future<void> importBackup(String json) async {}

  @override
  Future<String> exportCsv() async => '';
}
