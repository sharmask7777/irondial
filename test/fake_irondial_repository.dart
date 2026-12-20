import 'dart:async';
import 'dart:typed_data';

import 'package:irondial/core/regimen.dart';
import 'package:irondial/core/tracker_dates.dart';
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
/// - warm-up sets are populated only for exercise order 1;
/// - tracker methods store check-ins / bodyweight / measurements in
///   memory and implement the same readiness penalty formula and
///   streak port as the Rust core (see the tracker section at the
///   bottom of this file) so bands/contributors stay consistent.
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
    sleepTargetMinutes: 450,
    rotationOrder: const [],
    includeLowerBodyDay: false,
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

  static const standingHipExtension = rust.ExerciseDefinition(
    id: 'standing_hip_extension',
    name: 'Standing Straight-Leg Hip Extension',
    usesPowerbells: true,
    isCompound: false,
    benchAngle: rust.BenchAngle.none,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.singleDumbbell,
    primaryMuscles: [rust.MuscleGroup.glutes],
    secondaryMuscles: [rust.MuscleGroup.hamstrings],
    tempo: '2-1-1-0',
    formCues: [
      'Knee stays straight, move at the hip not the low back, squeeze '
          'glute without arching.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening '
          'next-day pain.',
    ],
    swapGroupId: 'hip_extension',
    svgPoseKey: 'standing_hip_extension',
  );

  static const sideLyingHipAbduction = rust.ExerciseDefinition(
    id: 'side_lying_hip_abduction',
    name: 'Side-Lying Straight-Knee Hip Abduction',
    usesPowerbells: true,
    isCompound: false,
    benchAngle: rust.BenchAngle.none,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.singleDumbbell,
    primaryMuscles: [rust.MuscleGroup.glutes],
    secondaryMuscles: [],
    tempo: '2-1-1-0',
    formCues: [
      'Working knee straight, pelvis stacked, no trunk lean/rolling back.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening '
          'next-day pain.',
    ],
    swapGroupId: 'hip_abduction',
    svgPoseKey: 'side_lying_hip_abduction',
  );

  static const straightLegRaise = rust.ExerciseDefinition(
    id: 'straight_leg_raise',
    name: 'Straight-Leg Raise',
    usesPowerbells: false,
    isCompound: false,
    benchAngle: rust.BenchAngle.flat0,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.bodyweight,
    primaryMuscles: [rust.MuscleGroup.quads],
    secondaryMuscles: [rust.MuscleGroup.core],
    tempo: '2-1-1-0',
    formCues: [
      'Knee locked straight, lift from hip, slow lower, keep lower back '
          'neutral.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening '
          'next-day pain.',
    ],
    swapGroupId: 'quad_activation',
    svgPoseKey: 'straight_leg_raise',
  );

  static const quadSet = rust.ExerciseDefinition(
    id: 'quad_set',
    name: 'Quad Set (Isometric)',
    usesPowerbells: false,
    isCompound: false,
    benchAngle: rust.BenchAngle.none,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.isometricSeconds,
    primaryMuscles: [rust.MuscleGroup.quads],
    secondaryMuscles: [],
    tempo: 'Isometric',
    formCues: [
      'Press knee down toward surface, hold 5–10s at submaximal effort, '
          'knee fully straight, no breath-hold.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening '
          'next-day pain.',
    ],
    swapGroupId: 'quad_activation',
    svgPoseKey: 'quad_set',
  );

  static const standingCalfRaise = rust.ExerciseDefinition(
    id: 'standing_calf_raise',
    name: 'Standing Straight-Knee Calf Raise',
    usesPowerbells: true,
    isCompound: false,
    benchAngle: rust.BenchAngle.none,
    dipBarHeight: rust.DipBarHeight.none,
    kneeLoad: rust.KneeLoad.none,
    loadType: rust.LoadType.dumbbellPerHand,
    primaryMuscles: [rust.MuscleGroup.calves],
    secondaryMuscles: [],
    tempo: '2-1-1-0',
    formCues: [
      'Knees straight (micro-bend only), rise onto balls of feet, brief '
          'top squeeze, no bouncing.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening '
          'next-day pain.',
    ],
    swapGroupId: 'standing_calf_iso',
    svgPoseKey: 'standing_calf_raise',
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
    standingHipExtension,
    sideLyingHipAbduction,
    straightLegRaise,
    quadSet,
    standingCalfRaise,
  ];

  static rust.ExerciseDefinition exerciseById(String id) =>
      catalog.firstWhere((e) => e.id == id, orElse: () => flatDbPress);

  static const _pushAPlanned = <rust.PlannedExercise>[
    rust.PlannedExercise(
      exerciseId: 'flat_db_press',
      targetSets: 4,
      expressSets: 3,
      repMin: 8,
      repMax: 10,
      targetRir: 1,
      restSeconds: 120,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'chest_dips',
      targetSets: 3,
      expressSets: 2,
      repMin: 8,
      repMax: 12,
      targetRir: 1,
      restSeconds: 90,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'seated_lat_raise',
      targetSets: 3,
      expressSets: 2,
      repMin: 12,
      repMax: 15,
      targetRir: 1,
      restSeconds: 60,
      isOptional: false,
    ),
  ];

  static const _pullAPlanned = <rust.PlannedExercise>[
    rust.PlannedExercise(
      exerciseId: 'cs_db_row_wide',
      targetSets: 4,
      expressSets: 3,
      repMin: 8,
      repMax: 12,
      targetRir: 1,
      restSeconds: 90,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'seated_lat_raise',
      targetSets: 3,
      expressSets: 2,
      repMin: 12,
      repMax: 15,
      targetRir: 1,
      restSeconds: 60,
      isOptional: false,
    ),
  ];

  static const _pullBPlanned = <rust.PlannedExercise>[
    rust.PlannedExercise(
      exerciseId: 'cs_db_row_wide',
      targetSets: 4,
      expressSets: 3,
      repMin: 10,
      repMax: 12,
      targetRir: 1,
      restSeconds: 90,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'dip_bar_lsit_hold',
      targetSets: 3,
      expressSets: 2,
      repMin: 20,
      repMax: 40,
      targetRir: 1,
      restSeconds: 60,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'seated_db_calf_raise',
      targetSets: 3,
      expressSets: 2,
      repMin: 15,
      repMax: 20,
      targetRir: 1,
      restSeconds: 45,
      isOptional: true,
    ),
  ];

  /// Subset of the canonical 3-day Full Upper + Core compounds that exist
  /// in the fake catalog (Rust seed order: incline press, wide row,
  /// triceps dips, underhand row, Arnold press, L-sit hold).
  static const _fullUpperCorePlanned = <rust.PlannedExercise>[
    rust.PlannedExercise(
      exerciseId: 'incline_db_press',
      targetSets: 4,
      expressSets: 3,
      repMin: 8,
      repMax: 12,
      targetRir: 1,
      restSeconds: 120,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'cs_db_row_wide',
      targetSets: 4,
      expressSets: 3,
      repMin: 10,
      repMax: 12,
      targetRir: 1,
      restSeconds: 90,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'dip_bar_lsit_hold',
      targetSets: 3,
      expressSets: 2,
      repMin: 20,
      repMax: 40,
      targetRir: 1,
      restSeconds: 60,
      isOptional: false,
    ),
  ];

  static const _lowerBodyPlanned = <rust.PlannedExercise>[
    rust.PlannedExercise(
      exerciseId: 'standing_hip_extension',
      targetSets: 3,
      expressSets: 2,
      repMin: 10,
      repMax: 15,
      targetRir: 2,
      restSeconds: 75,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'side_lying_hip_abduction',
      targetSets: 3,
      expressSets: 2,
      repMin: 12,
      repMax: 15,
      targetRir: 2,
      restSeconds: 60,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'straight_leg_raise',
      targetSets: 2,
      expressSets: 2,
      repMin: 8,
      repMax: 12,
      targetRir: 2,
      restSeconds: 45,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'quad_set',
      targetSets: 2,
      expressSets: 2,
      repMin: 5,
      repMax: 10,
      targetRir: 2,
      restSeconds: 45,
      isOptional: false,
    ),
    rust.PlannedExercise(
      exerciseId: 'standing_calf_raise',
      targetSets: 3,
      expressSets: 2,
      repMin: 10,
      repMax: 15,
      targetRir: 2,
      restSeconds: 60,
      isOptional: false,
    ),
  ];

  static const pushATemplate = rust.WorkoutTemplate(
    id: 'push_a',
    splitMode: rust.SplitMode.fourDay,
    dayOrder: 1,
    title: 'Push A',
    planned: _pushAPlanned,
    isExtra: false,
  );

  static const pullBTemplate = rust.WorkoutTemplate(
    id: 'pull_b',
    splitMode: rust.SplitMode.fourDay,
    dayOrder: 4,
    title: 'Pull B',
    planned: _pullBPlanned,
    isExtra: false,
  );

  static const pullATemplate = rust.WorkoutTemplate(
    id: 'pull_a',
    splitMode: rust.SplitMode.fourDay,
    dayOrder: 2,
    title: 'Pull A',
    planned: _pullAPlanned,
    isExtra: false,
  );

  static const pushBTemplate = rust.WorkoutTemplate(
    id: 'push_b',
    splitMode: rust.SplitMode.fourDay,
    dayOrder: 3,
    title: 'Push B',
    planned: _pushAPlanned,
    isExtra: false,
  );

  /// Canonical 3-day split templates (matching Rust seed ids/titles/
  /// dayOrder; planned data reuses the fake 4-day lists where available).
  static const pushA3DayTemplate = rust.WorkoutTemplate(
    id: 'push_a_3day',
    splitMode: rust.SplitMode.threeDay,
    dayOrder: 1,
    title: 'Push A',
    planned: _pushAPlanned,
    isExtra: false,
  );

  static const pullA3DayTemplate = rust.WorkoutTemplate(
    id: 'pull_a_3day',
    splitMode: rust.SplitMode.threeDay,
    dayOrder: 2,
    title: 'Pull A + Core',
    planned: _pullAPlanned,
    isExtra: false,
  );

  static const fullUpperCoreTemplate = rust.WorkoutTemplate(
    id: 'full_upper_core',
    splitMode: rust.SplitMode.threeDay,
    dayOrder: 3,
    title: 'Full Upper + Core',
    planned: _fullUpperCorePlanned,
    isExtra: false,
  );

  /// Opt-in extra Lower Body (Knee-Safe) session; never part of the
  /// automatic rotation and hidden from the picker unless enabled.
  static const lowerBodyTemplate = rust.WorkoutTemplate(
    id: 'lower_body_kneesafe',
    splitMode: rust.SplitMode.fourDay,
    dayOrder: 1,
    title: 'Lower Body (Knee-Safe)',
    planned: _lowerBodyPlanned,
    isExtra: true,
  );

  static const _allTemplates = <rust.WorkoutTemplate>[
    pushATemplate,
    pullATemplate,
    pushBTemplate,
    pullBTemplate,
    pushA3DayTemplate,
    pullA3DayTemplate,
    fullUpperCoreTemplate,
    lowerBodyTemplate,
  ];

  /// 4-day cycle used after a session is finished (mirrors the
  /// bridge's next-template rule): push_a→pull_a→push_b→pull_b→push_a.
  static String nextTemplateIdAfter(String templateId) => switch (templateId) {
    'push_a' => 'pull_a',
    'pull_a' => 'push_b',
    'push_b' => 'pull_b',
    'pull_b' => 'push_a',
    _ => 'push_a',
  };

  // -- Mutable fake state --------------------------------------------

  rust.UserSettings settings;

  /// Which template [todaysRecommendation] should serve.
  String todayTemplateId = 'push_a';

  bool deloadSuggested = false;

  final List<rust.WorkoutSession> sessions = [];
  final List<rust.LoggedSet> loggedSets = [];

  /// Tracker stores, keyed by local date (measurements by
  /// `(date, site)`): written by the tracker repository methods,
  /// readable for seeding/assertions in tests.
  final Map<String, rust.DayCheckin> checkinsByDate = {};
  final Map<String, rust.BodyweightLog> bodyweightLogsByDate = {};
  final Map<String, rust.Measurement> measurementsByKey = {};

  /// Every `volumeTrim` flag passed to [todaysRecommendation], in
  /// call order (trim-wiring assertions for Task 6 dashboard tests).
  final List<bool> recordedVolumeTrims = [];

  /// Every `forceDeload` flag passed to [todaysRecommendation], in
  /// call order (deload-wiring assertions for Task 6).
  final List<bool> recordedForceDeloads = [];

  /// Every `express` flag passed to [todaysRecommendation], in call
  /// order (stale-apply express-override assertions).
  final List<bool> recordedExpresses = [];

  /// Every template id passed to [recommendationForTemplate], in call
  /// order (dashboard selected-template assertions).
  final List<String> recordedTemplateIds = [];

  /// When set, [logCheckin] throws this (Task 6 sheet error-path
  /// tests, e.g. a typed `BridgeError`).
  Object? logCheckinErrorToThrow;

  /// When set, [computeReadiness] throws this (Task 6 readiness
  /// card error/retry tests).
  Object? computeReadinessErrorToThrow;

  /// Every [computeReadiness] call count (Task 7 settings-save
  /// invalidation tests: saving settings must re-fetch readiness).
  int computeReadinessCalls = 0;

  /// Every `(date, asOf)` passed to [computeReadiness], in call
  /// order (Task 7 fix round 1: distinguish today-now calls from
  /// historic end-of-day family calls per date).
  final List<(String, DateTime)> readinessCalls = [];

  /// Every session id passed to [deleteSession] (call recording for
  /// discard-guard tests; recorded even when the delete then fails).
  final List<String> deletedSessionIds = [];

  /// Race-test gates: when set, the matching repository call awaits
  /// this completer before proceeding (complete it — optionally
  /// with an error — to release the call).
  Completer<void>? loadSessionGate;
  Completer<void>? finishSessionGate;
  Completer<void>? deleteSessionGate;

  /// When set, [swapCandidates] returns this verbatim (even wrong
  /// groups) so tests can prove the Dart defensive filter.
  List<rust.ExerciseDefinition>? swapCandidatesOverride;

  // -- Task 10 capture/config state ----------------------------------

  /// Every settings object passed to [saveSettings], in call order.
  final List<rust.UserSettings> savedSettingsHistory = [];

  /// When non-null, [weeklyMuscleSets] returns this verbatim (groups
  /// absent from the map read as 0.0 in the UI).
  Map<rust.MuscleGroup, double>? weeklyMuscleSetsOverride;

  /// Per-exercise bridge best-1RM values for [best1RmForExercise].
  final Map<String, double> best1RmByExercise = {};

  int exportBackupCalls = 0;
  int exportCsvCalls = 0;
  int importBackupCalls = 0;
  int getSettingsCalls = 0;
  int listExercisesCalls = 0;
  int listTemplatesCalls = 0;
  int loadSessionCalls = 0;
  String? lastImportJson;

  /// When set, [getSettings] awaits it (tests hold the post-import
  /// reload open to observe the Save guard).
  Completer<void>? getSettingsGate;

  /// When set, [getSettings] throws this (after counting the call), so
  /// tests can drive the Settings error view and its recovery.
  Object? getSettingsErrorToThrow;

  /// When set, [importBackup] awaits it (tests observe the busy state
  /// while the REPLACE import is in flight).
  Completer<void>? importBackupGate;

  /// When set, [importBackup] throws this (after counting the call).
  Object? importErrorToThrow;

  /// Test helper: rebuild settings with selected fields overridden.
  void updateSettings({
    bool? includeOptionalCalves,
    bool? expressModeDefault,
    double? bodyweightLbs,
    rust.WeightUnit? unit,
    rust.SplitMode? splitMode,
    List<String>? rotationOrder,
    bool? includeLowerBodyDay,
  }) {
    settings = rust.UserSettings(
      unit: unit ?? settings.unit,
      bodyweightLbs: bodyweightLbs ?? settings.bodyweightLbs,
      splitMode: splitMode ?? settings.splitMode,
      expressModeDefault: expressModeDefault ?? settings.expressModeDefault,
      includeOptionalCalves:
          includeOptionalCalves ?? settings.includeOptionalCalves,
      deloadFrequencyWeeks: settings.deloadFrequencyWeeks,
      hapticsEnabled: settings.hapticsEnabled,
      soundEnabled: settings.soundEnabled,
      restCompoundSec: settings.restCompoundSec,
      restIsolationSec: settings.restIsolationSec,
      dialIncrementsLbs: settings.dialIncrementsLbs,
      sleepTargetMinutes: settings.sleepTargetMinutes,
      rotationOrder: rotationOrder ?? settings.rotationOrder,
      includeLowerBodyDay: includeLowerBodyDay ?? settings.includeLowerBodyDay,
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
    int targetRir = 1,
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
        targetRir: targetRir,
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
        advice: '',
        setTargets: const [],
      ),
    );
  }

  List<rust.TodayExerciseEntry> _pushAEntries() {
    return [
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
  }

  List<rust.TodayExerciseEntry> _pullAEntries() {
    return [
      _entry(
        1,
        csDbRowWide,
        targetSets: 4,
        expressSets: 3,
        repMin: 8,
        repMax: 12,
        restSeconds: 90,
        suggestedWeight: 22.5,
        suggestedReps: 8,
        warmups: const [(10.0, 10), (15.0, 5)],
      ),
      _entry(
        2,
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

  List<rust.TodayExerciseEntry> _fullUpperCoreEntries() {
    return [
      _entry(
        1,
        inclineDbPress,
        targetSets: 4,
        expressSets: 3,
        repMin: 8,
        repMax: 12,
        restSeconds: 120,
        suggestedWeight: 20,
        suggestedReps: 8,
        warmups: const [(10.0, 10), (12.5, 5)],
      ),
      _entry(
        2,
        csDbRowWide,
        targetSets: 4,
        expressSets: 3,
        repMin: 10,
        repMax: 12,
        restSeconds: 90,
        suggestedWeight: 22.5,
        suggestedReps: 10,
      ),
      _entry(
        3,
        dipBarLsitHold,
        targetSets: 3,
        expressSets: 2,
        repMin: 20,
        repMax: 40,
        restSeconds: 60,
        suggestedWeight: 0,
        suggestedReps: 20,
      ),
    ];
  }

  List<rust.TodayExerciseEntry> _lowerBodyEntries() {
    return [
      _entry(
        1,
        standingHipExtension,
        targetSets: 3,
        expressSets: 2,
        repMin: 10,
        repMax: 15,
        targetRir: 2,
        restSeconds: 75,
        suggestedWeight: 10,
        suggestedReps: 10,
        warmups: const [(5.0, 10), (7.5, 5)],
      ),
      _entry(
        2,
        sideLyingHipAbduction,
        targetSets: 3,
        expressSets: 2,
        repMin: 12,
        repMax: 15,
        targetRir: 2,
        restSeconds: 60,
        suggestedWeight: 10,
        suggestedReps: 12,
      ),
      _entry(
        3,
        straightLegRaise,
        targetSets: 2,
        expressSets: 2,
        repMin: 8,
        repMax: 12,
        targetRir: 2,
        restSeconds: 45,
        suggestedWeight: 0,
        suggestedReps: 8,
      ),
      _entry(
        4,
        quadSet,
        targetSets: 2,
        expressSets: 2,
        repMin: 5,
        repMax: 10,
        targetRir: 2,
        restSeconds: 45,
        suggestedWeight: 0,
        suggestedReps: 5,
      ),
      _entry(
        5,
        standingCalfRaise,
        targetSets: 3,
        expressSets: 2,
        repMin: 10,
        repMax: 15,
        targetRir: 2,
        restSeconds: 60,
        suggestedWeight: 10,
        suggestedReps: 10,
      ),
    ];
  }

  /// Express set mapping: suggested sets become each planned entry's
  /// `expressSets`; weight/reps/badge/warm-ups are preserved.
  List<rust.TodayExerciseEntry> _applyExpress(
    List<rust.TodayExerciseEntry> entries,
    bool express,
  ) {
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
            advice: e.recommendation.advice,
            setTargets: e.recommendation.setTargets,
          ),
        ),
    ];
  }

  // -- Repository implementation --------------------------------------

  @override
  Future<rust.UserSettings> getSettings() async {
    getSettingsCalls++;
    await getSettingsGate?.future;
    final error = getSettingsErrorToThrow;
    if (error != null) throw error;
    return settings;
  }

  @override
  Future<void> saveSettings(rust.UserSettings newSettings) async {
    savedSettingsHistory.add(newSettings);
    settings = newSettings;
  }

  /// Snap [weight] to the nearest notch of the settings dial
  /// (ties keep the first/best match, like the core snapper's
  /// strict-less scan).
  double _snapDial(double weight) {
    final increments = settings.dialIncrementsLbs.isEmpty
        ? _increments
        : settings.dialIncrementsLbs.toList();
    var best = increments.first;
    var bestDistance = (weight - best).abs();
    for (final notch in increments.skip(1)) {
      final distance = (weight - notch).abs();
      if (distance < bestDistance) {
        best = notch;
        bestDistance = distance;
      }
    }
    return best;
  }

  /// Core deload-branch transform (simplified but faithful): badge
  /// DELOAD, sets `max(2, floor(0.6 * baseSets))`, reps at rep_min,
  /// dumbbell weight stepped down two dial notches from the snapped
  /// base suggestion (bodyweight/isometric weight unchanged).
  /// Order-1 warm-ups are recomputed from the deloaded weight
  /// (40%/65% snapped), mirroring core `warmup_sets_for`.
  rust.TodayExerciseEntry _deloadEntry(rust.TodayExerciseEntry entry) {
    final exercise = entry.exercise;
    final dumbbell =
        exercise.loadType == rust.LoadType.dumbbellPerHand ||
        exercise.loadType == rust.LoadType.singleDumbbell;
    final increments = settings.dialIncrementsLbs.isEmpty
        ? _increments
        : settings.dialIncrementsLbs.toList();
    var weight = entry.recommendation.suggestedWeightLbs;
    if (dumbbell) {
      final snapped = _snapDial(weight);
      var index = increments.indexOf(snapped);
      if (index < 0) index = 0;
      final lowered = index - 2 < 0 ? 0 : index - 2;
      weight = increments[lowered];
    }
    final baseSets = entry.recommendation.suggestedSets;
    final reduced = (baseSets * 0.6).floor();
    var warmups = entry.recommendation.warmupSets;
    if (dumbbell && entry.exerciseOrder == 1) {
      warmups = [(_snapDial(weight * 0.4), 10), (_snapDial(weight * 0.65), 5)];
    }
    return rust.TodayExerciseEntry(
      exerciseOrder: entry.exerciseOrder,
      planned: entry.planned,
      exercise: exercise,
      recommendation: rust.NextTargetRecommendation(
        suggestedWeightLbs: weight,
        suggestedReps: entry.planned.repMin,
        suggestedSets: reduced < 2 ? 2 : reduced,
        badge: 'DELOAD',
        rationale: dumbbell
            ? 'Deload — dropped two dial notches and reduced sets by 40% (minimum 2 sets).'
            : 'Deload — reduced sets by 40% (minimum 2 sets); bodyweight load unchanged.',
        warmupSets: warmups,
        advice: '',
        setTargets: const [],
      ),
    );
  }

  /// Volume-trim transform (mirrors the bridge): sets
  /// `max(2, floor(suggestedSets × 0.8))` (integer form `sets*4~/5`),
  /// exact rationale suffix appended, badge/weight/reps unchanged.
  /// Applied by [todaysRecommendation] only when deload is not
  /// effective (precedence deload > trim, like the bridge).
  rust.TodayExerciseEntry _trimEntry(rust.TodayExerciseEntry entry) {
    final baseSets = entry.recommendation.suggestedSets;
    final trimmed = baseSets * 4 ~/ 5;
    return rust.TodayExerciseEntry(
      exerciseOrder: entry.exerciseOrder,
      planned: entry.planned,
      exercise: entry.exercise,
      recommendation: rust.NextTargetRecommendation(
        suggestedWeightLbs: entry.recommendation.suggestedWeightLbs,
        suggestedReps: entry.recommendation.suggestedReps,
        suggestedSets: trimmed < 2 ? 2 : trimmed,
        badge: entry.recommendation.badge,
        rationale: '${entry.recommendation.rationale} Readiness trim −20%.',
        warmupSets: entry.recommendation.warmupSets,
        advice: entry.recommendation.advice,
        setTargets: entry.recommendation.setTargets,
      ),
    );
  }

  rust.WorkoutTemplate? _findTemplate(String templateId) {
    for (final template in _allTemplates) {
      if (template.id == templateId) return template;
    }
    return null;
  }

  rust.WorkoutTemplate _templateOrPushA(String templateId) =>
      _findTemplate(templateId) ?? pushATemplate;

  List<rust.TodayExerciseEntry> _entriesForTemplate(
    rust.WorkoutTemplate template, {
    required bool express,
  }) {
    switch (template.id) {
      case 'pull_b':
        return _applyExpress(_pullBEntries(), express);
      case 'pull_a':
        return _applyExpress(_pullAEntries(), express);
      case 'push_b':
        return _applyExpress(_pushAEntries(), express);
      case 'push_a_3day':
        return _applyExpress(_pushAEntries(), express);
      case 'pull_a_3day':
        return _applyExpress(_pullAEntries(), express);
      case 'full_upper_core':
        return _applyExpress(_fullUpperCoreEntries(), express);
      case 'lower_body_kneesafe':
        return _applyExpress(_lowerBodyEntries(), express);
      default:
        return _applyExpress(_pushAEntries(), express);
    }
  }

  /// Shared recommendation builder mirroring the bridge's flag chain:
  /// express set mapping, optional-calf filtering, warm-up gating for
  /// order 1, then deload (`scheduled || forced`) or volume trim with
  /// deload > trim precedence.
  rust.TodayWorkout _buildWorkout(
    rust.WorkoutTemplate template, {
    required bool express,
    required bool forceDeload,
    required bool volumeTrim,
  }) {
    // Effective deload mirrors the bridge: scheduled || forced.
    // Unlike the real core (starter branch wins with no history),
    // the fake always applies the transform so widget tests can
    // observe deload entries without seeding history.
    final effectiveDeload = deloadSuggested || forceDeload;
    final built = rust.TodayWorkout(
      template: template,
      isExpress: express,
      isDeloadSuggested: effectiveDeload,
      entries: _entriesForTemplate(template, express: express),
    );
    if (effectiveDeload) {
      // Deload wins over trim entirely (bridge precedence rule).
      return rust.TodayWorkout(
        template: built.template,
        isExpress: built.isExpress,
        isDeloadSuggested: true,
        entries: [for (final entry in built.entries) _deloadEntry(entry)],
      );
    }
    if (!volumeTrim) return built;
    return rust.TodayWorkout(
      template: built.template,
      isExpress: built.isExpress,
      isDeloadSuggested: built.isDeloadSuggested,
      entries: [for (final entry in built.entries) _trimEntry(entry)],
    );
  }

  @override
  Future<rust.TodayWorkout> todaysRecommendation({
    required bool express,
    bool forceDeload = false,
    bool volumeTrim = false,
  }) async {
    recordedVolumeTrims.add(volumeTrim);
    recordedForceDeloads.add(forceDeload);
    recordedExpresses.add(express);
    // Next-up mirrors the bridge: effective rotation for the active
    // split (custom rotation_order or seed order), then the template
    // after the most recent completed session in the rotation (wrap).
    // Abandoned and extra sessions never advance the pointer. With no
    // completed history, [todayTemplateId] is the fake's test hook.
    var rotation = orderedRotationTemplates(
      templates: _allTemplates,
      splitMode: settings.splitMode,
      rotationOrder: settings.rotationOrder,
    );
    if (rotation.isEmpty) {
      rotation = orderedRotationTemplates(
        templates: _allTemplates,
        splitMode: rust.SplitMode.fourDay,
        rotationOrder: settings.rotationOrder,
      );
    }
    var templateId = todayTemplateId;
    // Without history, honor the [todayTemplateId] test hook only when it
    // belongs to the active split's rotation; otherwise use next-up
    // (e.g. 3-day split defaults to `push_a_3day`, not 4-day `push_a`).
    if (rotation.isNotEmpty &&
        rotation.every((template) => template.id != templateId)) {
      templateId = rotation.first.id;
    }
    final finished = sessions.where((s) => s.endedAt != null).toList()
      ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    if (finished.isNotEmpty && rotation.isNotEmpty) {
      rust.WorkoutSession? latestInRotation;
      for (final session in finished) {
        if (rotation.any((t) => t.id == session.templateId)) {
          latestInRotation = session;
        }
      }
      if (latestInRotation == null) {
        templateId = rotation.first.id;
      } else {
        final index = rotation.indexWhere(
          (t) => t.id == latestInRotation!.templateId,
        );
        templateId = rotation[(index + 1) % rotation.length].id;
      }
    }
    return _buildWorkout(
      _templateOrPushA(templateId),
      express: express,
      forceDeload: forceDeload,
      volumeTrim: volumeTrim,
    );
  }

  @override
  Future<rust.TodayWorkout> recommendationForTemplate({
    required String templateId,
    required bool express,
    bool forceDeload = false,
    bool volumeTrim = false,
  }) async {
    recordedTemplateIds.add(templateId);
    recordedVolumeTrims.add(volumeTrim);
    recordedForceDeloads.add(forceDeload);
    recordedExpresses.add(express);
    final template = _findTemplate(templateId);
    if (template == null) {
      throw rust.BridgeError.invalidInput(
        message: 'unknown template id $templateId',
      );
    }
    if (template.isExtra) {
      final hasExistingSession = sessions.any(
        (session) => session.templateId == templateId,
      );
      if (!settings.includeLowerBodyDay && !hasExistingSession) {
        throw rust.BridgeError.invalidInput(
          message:
              'extra template $templateId is disabled: enable the Lower '
              'Body day or resume an existing session',
        );
      }
    } else if (template.splitMode != settings.splitMode) {
      throw rust.BridgeError.invalidInput(
        message:
            'template $templateId belongs to split mode '
            '${template.splitMode.name}, not active split mode '
            '${settings.splitMode.name}',
      );
    }
    return _buildWorkout(
      template,
      express: express,
      forceDeload: forceDeload,
      volumeTrim: volumeTrim,
    );
  }

  @override
  Future<List<rust.ExerciseDefinition>> listExercises() async {
    listExercisesCalls++;
    return catalog;
  }

  @override
  Future<rust.ExerciseDefinition> getExercise(String exerciseId) async =>
      exerciseById(exerciseId);

  @override
  Future<List<rust.WorkoutTemplate>> listTemplates() async {
    listTemplatesCalls++;
    return _allTemplates;
  }

  @override
  Future<rust.WorkoutTemplate> getTemplate(String templateId) async =>
      _templateOrPushA(templateId);

  @override
  Future<void> createSession(rust.WorkoutSession session) async {
    sessions.add(session);
  }

  @override
  Future<rust.LoggedSet> logSet(rust.LoggedSet set) async {
    loggedSets.add(set);
    return set;
  }

  @override
  Future<rust.LoggedSet> updateSet({
    required String setId,
    required List<rust.RepSegment> repSegments,
    double? addedWeightLbs,
    required rust.SetType setType,
    required int rir,
  }) async {
    if (repSegments.isEmpty) {
      throw ArgumentError('repSegments must not be empty');
    }
    final index = loggedSets.indexWhere((s) => s.id == setId);
    if (index < 0) throw StateError('logged set not found: $setId');
    final old = loggedSets[index];
    final totalReps = repSegments.fold<int>(0, (sum, s) => sum + s.reps);
    final updated = rust.LoggedSet(
      id: old.id,
      sessionId: old.sessionId,
      exerciseId: old.exerciseId,
      swappedFromId: old.swappedFromId,
      exerciseOrder: old.exerciseOrder,
      setNumber: old.setNumber,
      weightLbs: repSegments.first.weightLbs,
      reps: totalReps,
      rir: rir,
      isWarmup: old.isWarmup,
      completedAt: old.completedAt,
      setType: setType,
      addedWeightLbs: addedWeightLbs,
      restBeforeSec: old.restBeforeSec,
      setDurationSec: old.setDurationSec,
      repSegments: repSegments,
    );
    loggedSets[index] = updated;
    return updated;
  }

  @override
  Future<rust.NextTargetRecommendation> recommendationForExercise({
    required String exerciseId,
    required int exerciseOrder,
    required bool express,
    required bool forceDeload,
    required bool volumeTrim,
  }) async {
    return rust.NextTargetRecommendation(
      suggestedWeightLbs: 25.0,
      suggestedReps: 10,
      suggestedSets: express ? 2 : 3,
      badge: null,
      rationale: 'Fake recommendation for $exerciseId',
      warmupSets: exerciseOrder == 1 ? [(10.0, 10), (17.5, 5)] : const [],
      suggestedAddedWeightLbs: null,
      advice: '',
      setTargets: const [],
    );
  }

  @override
  Future<rust.NextSetAdjustment> adaptNextSet({
    required String exerciseId,
    required rust.SetTarget nextTarget,
    required rust.LoggedSet loggedSet,
  }) async {
    return rust.NextSetAdjustment(
      suggestedWeightLbs: nextTarget.weightLbs,
      suggestedAddedWeightLbs: nextTarget.addedWeightLbs,
      suggestedReps: nextTarget.targetReps,
      suggestedRestSec: nextTarget.restSeconds,
      advice: '',
    );
  }

  @override
  Future<rust.TrainingWeekState> trainingWeekState() async {
    return const rust.TrainingWeekState(
      currentWeek: 1,
      isDeloadCycleActive: false,
      deloadSessionsCompletedInCycle: 0,
      rotationLength: 4,
    );
  }

  @override
  Future<void> deleteSet(String setId) async {
    final removed = loggedSets.where((s) => s.id == setId).length;
    if (removed == 0) throw StateError('logged set not found: $setId');
    loggedSets.removeWhere((s) => s.id == setId);
  }

  @override
  Future<void> deleteSession(String sessionId) async {
    deletedSessionIds.add(sessionId);
    await deleteSessionGate?.future;
    final removed = sessions.where((s) => s.id == sessionId).length;
    if (removed == 0) throw StateError('session not found: $sessionId');
    sessions.removeWhere((s) => s.id == sessionId);
    loggedSets.removeWhere((s) => s.sessionId == sessionId);
  }

  @override
  Future<rust.WorkoutSession> finishSession({
    required String sessionId,
    required DateTime endedAt,
    int? perceivedFatigue,
    String? notes,
  }) async {
    await finishSessionGate?.future;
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
    final existingIndex = sessions.indexWhere((s) => s.id == sessionId);
    final existing = existingIndex >= 0 ? sessions[existingIndex] : null;
    final finished = rust.WorkoutSession(
      id: sessionId,
      templateId: existing?.templateId ?? 'push_a',
      startedAt: existing?.startedAt ?? endedAt,
      endedAt: endedAt,
      weekNumber: existing?.weekNumber ?? 1,
      isDeload: existing?.isDeload ?? false,
      isExpress: existing?.isExpress ?? false,
      totalVolumeLbs: tonnage,
      perceivedFatigue: perceivedFatigue,
      notes: notes,
    );
    // Persist as finished so [todaysRecommendation] advances, like
    // the real bridge's next-template rule.
    if (existingIndex >= 0) {
      sessions[existingIndex] = finished;
    } else {
      sessions.add(finished);
    }
    return finished;
  }

  @override
  Future<List<rust.WorkoutSession>> listSessions() async => List.of(sessions);

  @override
  Future<rust.SessionDetail> loadSession(String sessionId) async {
    loadSessionCalls++;
    await loadSessionGate?.future;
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
  Future<Map<rust.MuscleGroup, double>> weeklyMuscleSets() async =>
      weeklyMuscleSetsOverride ??
      {
        for (final group in rust.MuscleGroup.values)
          group: group == rust.MuscleGroup.chestMid ? 4.0 : 0.0,
      };

  @override
  Future<double?> best1RmForExercise(String exerciseId) async =>
      best1RmByExercise[exerciseId];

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
  Future<String> exportBackup() async {
    exportBackupCalls++;
    return '{"format":"irondial-test-backup"}';
  }

  @override
  Future<void> importBackup(String json) async {
    importBackupCalls++;
    lastImportJson = json;
    await importBackupGate?.future;
    final error = importErrorToThrow;
    if (error != null) throw error;
  }

  @override
  Future<String> exportCsv() async {
    exportCsvCalls++;
    return 'id,weight_lbs,reps\n1,20,8\n';
  }

  // -- Fitness tracker (in-memory; mirrors bridge/core behaviour) ----
  //
  // Fidelity notes: validation failures throw [ArgumentError] where
  // the real bridge surfaces a typed DB error (the fake's existing
  // style); date-format validation is limited to the future-date
  // rule (string comparison on `YYYY-MM-DD`); the readiness scoring
  // below is a Dart port of the Rust core formula (same constants,
  // contributor order/details and band thresholds) — keep in sync
  // with `rust/crates/iron_core/src/tracker.rs`. `trackerStreak`
  // delegates to the shared Dart port in tracker_dates.dart.

  void _validateNotFuture(String date, String today) {
    if (date.compareTo(today) > 0) {
      throw ArgumentError('date $date is after today $today');
    }
  }

  @override
  Future<void> logCheckin(rust.DayCheckin checkin, String today) async {
    final error = logCheckinErrorToThrow;
    if (error != null) throw error;
    _validateNotFuture(checkin.date, today);
    if (checkin.sleepQuality < 1 ||
        checkin.sleepQuality > 5 ||
        checkin.morningFatigue < 1 ||
        checkin.morningFatigue > 5 ||
        checkin.soreness < 0 ||
        checkin.soreness > 3 ||
        checkin.jointPain < 0 ||
        checkin.jointPain > 3 ||
        checkin.sleepMinutes < 0) {
      throw ArgumentError('check-in field out of range');
    }
    checkinsByDate[checkin.date] = checkin;
  }

  @override
  Future<rust.DayCheckin?> getCheckin(String date) async {
    final stored = checkinsByDate[date];
    // Mismatch guard, mirroring the bridge: a row whose date field
    // differs from the requested date reads as absent.
    if (stored == null || stored.date != date) return null;
    return stored;
  }

  @override
  Future<List<rust.DayCheckin>> listCheckins(
    String fromDate,
    String toDate,
  ) async {
    if (fromDate.compareTo(toDate) > 0) {
      throw ArgumentError('fromDate $fromDate is after toDate $toDate');
    }
    final result = [
      for (final checkin in checkinsByDate.values)
        if (checkin.date.compareTo(fromDate) >= 0 &&
            checkin.date.compareTo(toDate) <= 0)
          checkin,
    ]..sort((a, b) => a.date.compareTo(b.date));
    return result;
  }

  @override
  Future<rust.BodyweightLog> logBodyweight(
    String date,
    double weightLbs,
    String today,
  ) async {
    _validateNotFuture(date, today);
    if (!weightLbs.isFinite || weightLbs <= 0) {
      throw ArgumentError('weight_lbs must be finite and > 0');
    }
    final log = rust.BodyweightLog(
      date: date,
      weightLbs: weightLbs,
      createdAt: DateTime.now().toUtc(),
    );
    bodyweightLogsByDate[date] = log;
    // Mirror the latest-by-date weight into settings, like the core
    // transaction (backfills never regress the scalar).
    final dates = bodyweightLogsByDate.keys.toList()..sort();
    final latest = bodyweightLogsByDate[dates.last]!;
    settings = rust.UserSettings(
      unit: settings.unit,
      bodyweightLbs: latest.weightLbs,
      splitMode: settings.splitMode,
      expressModeDefault: settings.expressModeDefault,
      includeOptionalCalves: settings.includeOptionalCalves,
      deloadFrequencyWeeks: settings.deloadFrequencyWeeks,
      hapticsEnabled: settings.hapticsEnabled,
      soundEnabled: settings.soundEnabled,
      restCompoundSec: settings.restCompoundSec,
      restIsolationSec: settings.restIsolationSec,
      dialIncrementsLbs: settings.dialIncrementsLbs,
      sleepTargetMinutes: settings.sleepTargetMinutes,
      rotationOrder: settings.rotationOrder,
      includeLowerBodyDay: settings.includeLowerBodyDay,
    );
    return log;
  }

  @override
  Future<List<rust.BodyweightTrendPoint>> listBodyweight() async {
    if (bodyweightLogsByDate.isEmpty) return const [];
    final dates = bodyweightLogsByDate.keys.toList()..sort();
    final first = _parseFakeDate(dates.first);
    final last = _parseFakeDate(dates.last);
    var carry = 0.0; // placeholder; replaced on the first logged day
    var hasCarry = false;
    final points = <rust.BodyweightTrendPoint>[];
    var current = first;
    while (true) {
      final windowStart = current.subtract(const Duration(days: 6));
      var sum = 0.0;
      var count = 0;
      for (final dateStr in dates) {
        final day = _parseFakeDate(dateStr);
        if (!day.isBefore(windowStart) && !day.isAfter(current)) {
          sum += bodyweightLogsByDate[dateStr]!.weightLbs;
          count += 1;
        }
      }
      if (count > 0) {
        carry = sum / count;
        hasCarry = true;
      }
      final currentStr = _formatFakeDate(current);
      points.add(
        rust.BodyweightTrendPoint(
          date: currentStr,
          weightLbs: bodyweightLogsByDate[currentStr]?.weightLbs,
          avg7Lbs: hasCarry ? carry : null,
        ),
      );
      if (current == last) break;
      current = current.add(const Duration(days: 1));
    }
    return points;
  }

  DateTime _parseFakeDate(String dateStr) {
    final parts = dateStr.split('-').map(int.parse).toList();
    return DateTime.utc(parts[0], parts[1], parts[2]);
  }

  String _formatFakeDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  @override
  Future<void> upsertMeasurement(rust.Measurement measurement) async {
    if (!measurement.valueCm.isFinite || measurement.valueCm <= 0) {
      throw ArgumentError('value_cm must be finite and > 0');
    }
    measurementsByKey['${measurement.date}|${measurement.site.name}'] =
        measurement;
  }

  @override
  Future<List<rust.Measurement>> listMeasurements() async {
    // Core orders by date ASC, site ASC (site string).
    final result = measurementsByKey.values.toList()
      ..sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        if (byDate != 0) return byDate;
        return a.site.name.compareTo(b.site.name);
      });
    return result;
  }

  rust.ReadinessContributor? _fakeContributor(
    String name,
    int penalty,
    String detail,
  ) {
    if (penalty <= 0) return null;
    return rust.ReadinessContributor(
      name: name,
      penalty: penalty,
      detail: detail,
    );
  }

  @override
  Future<rust.ReadinessReport> computeReadiness(
    String date,
    DateTime asOf,
  ) async {
    computeReadinessCalls++;
    readinessCalls.add((date, asOf));
    final error = computeReadinessErrorToThrow;
    if (error != null) throw error;
    final checkin = await getCheckin(date);
    final contributors = <rust.ReadinessContributor>[];
    void add(rust.ReadinessContributor? contributor) {
      if (contributor != null) contributors.add(contributor);
    }

    if (checkin != null) {
      final target = settings.sleepTargetMinutes;
      final deficit = (target - checkin.sleepMinutes) > 0
          ? target - checkin.sleepMinutes
          : 0;
      final sleepPenalty = target > 0
          ? ((60 * deficit + target) ~/ (2 * target) > 30
                ? 30
                : (60 * deficit + target) ~/ (2 * target))
          : 0;
      add(
        _fakeContributor(
          'Sleep duration',
          sleepPenalty,
          '${checkin.sleepMinutes} of $target min slept',
        ),
      );
      add(
        _fakeContributor(
          'Sleep quality',
          (checkin.sleepQuality >= 5 ? 0 : 5 - checkin.sleepQuality) * 4,
          '${checkin.sleepQuality}/5',
        ),
      );
      add(
        _fakeContributor(
          'Soreness',
          checkin.soreness * 6,
          '${checkin.soreness}/3',
        ),
      );
      add(
        _fakeContributor(
          'Joint pain',
          checkin.jointPain * 10,
          '${checkin.jointPain}/3',
        ),
      );
    }

    // Recent fatigue: most recent rated, completed, non-deload
    // session ended within [asOf-24h, asOf] (ties by session id).
    final windowStart = asOf.subtract(const Duration(hours: 24));
    rust.WorkoutSession? recentSession;
    DateTime? recentEnded;
    for (final session in sessions) {
      if (session.isDeload || session.perceivedFatigue == null) continue;
      final ended = session.endedAt;
      if (ended == null || ended.isBefore(windowStart) || ended.isAfter(asOf)) {
        continue;
      }
      if (recentEnded == null ||
          ended.isAfter(recentEnded) ||
          (ended == recentEnded &&
              session.id.compareTo(recentSession!.id) > 0)) {
        recentSession = session;
        recentEnded = ended;
      }
    }
    if (recentSession != null) {
      final fatigue = recentSession.perceivedFatigue!;
      final over = fatigue - 3 > 0 ? fatigue - 3 : 0;
      final penalty = over * 6 > 12 ? 12 : over * 6;
      add(
        _fakeContributor(
          'Recent fatigue',
          penalty,
          'last session fatigue $fatigue',
        ),
      );
    }

    if (checkin != null) {
      final over = checkin.morningFatigue - 3 > 0
          ? checkin.morningFatigue - 3
          : 0;
      final penalty = over * 4 > 8 ? 8 : over * 4;
      add(
        _fakeContributor(
          'Morning fatigue',
          penalty,
          '${checkin.morningFatigue}/5',
        ),
      );
    }

    // ACWR: acute [asOf-7d, asOf] vs chronic [asOf-28d, asOf-7d)/4;
    // absent with no completed session ended before asOf-7d.
    final acuteStart = asOf.subtract(const Duration(days: 7));
    final chronicStart = asOf.subtract(const Duration(days: 28));
    var acuteVolume = 0.0;
    var chronicVolume = 0.0;
    var hasHistory = false;
    for (final session in sessions) {
      if (session.isDeload) continue;
      final ended = session.endedAt;
      if (ended == null) continue;
      if (ended.isBefore(acuteStart)) hasHistory = true;
      if (!ended.isBefore(chronicStart) && ended.isBefore(acuteStart)) {
        chronicVolume += session.totalVolumeLbs;
      } else if (!ended.isBefore(acuteStart) && !ended.isAfter(asOf)) {
        acuteVolume += session.totalVolumeLbs;
      }
    }
    if (hasHistory) {
      final chronicAvg = chronicVolume / 4;
      final int penalty;
      if (chronicAvg == 0) {
        penalty = acuteVolume > 0 ? 15 : 0;
      } else {
        final ratio = acuteVolume / chronicAvg;
        penalty = ratio < 0.8
            ? 5
            : ratio <= 1.3
            ? 0
            : ratio <= 1.5
            ? 8
            : 15;
      }
      final ratioText = chronicAvg == 0
          ? 'inf'
          : (acuteVolume / chronicAvg).toStringAsFixed(2);
      add(_fakeContributor('ACWR', penalty, 'ratio $ratioText'));
    }

    var totalPenalty = 0;
    for (final contributor in contributors) {
      totalPenalty += contributor.penalty;
    }
    final score = (100 - totalPenalty).clamp(0, 100);
    final band = (checkin != null && checkin.jointPain == 3) || score < 50
        ? rust.ReadinessBand.deload
        : score < 75
        ? rust.ReadinessBand.trimmed
        : rust.ReadinessBand.train;
    return rust.ReadinessReport(
      score: score,
      band: band,
      contributors: contributors,
      hasCheckin: checkin != null,
    );
  }

  @override
  Future<int> trackerStreak(List<String> activeDates, String today) async {
    return computeStreak(activeDates.toSet(), today);
  }
}
