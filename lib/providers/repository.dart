import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../src/rust/api.dart' as rust;

/// Dart-side data access for IronDial (SPEC §4.2 `lib/providers/`).
///
/// [IronDialRepository] mirrors the generated FRB bindings in
/// `lib/src/rust/api.dart` (Task 7) without the `AppState` handle:
/// the real implementation ([RustIronDialRepository]) owns the state
/// opened via the bridge's `initDb`, and tests override
/// [ironDialRepositoryProvider] with a fake so widget tests never load
/// the native library.
///
/// Method names match the generated top-level functions
/// (`getSettings`, `todaysRecommendation`, `best1RmForExercise`,
/// `warmupSetsForFirstExercise`, …) so call sites read the same
/// against either layer.
abstract interface class IronDialRepository {
  Future<rust.UserSettings> getSettings();

  Future<void> saveSettings(rust.UserSettings settings);

  /// Next scheduled workout; [express] defaults (in callers) from
  /// `settings.expressModeDefault`, per the bridge contract.
  /// [forceDeload] is the manual "Start Deload Week" override: the
  /// bridge ORs it into the deload flag fed to the progression
  /// engine (entries get the DELOAD badge / −2 notches / −40% sets
  /// where history exists) and surfaces it as `isDeloadSuggested`.
  Future<rust.TodayWorkout> todaysRecommendation({
    required bool express,
    bool forceDeload = false,
  });

  Future<List<rust.ExerciseDefinition>> listExercises();

  Future<rust.ExerciseDefinition> getExercise(String exerciseId);

  Future<List<rust.WorkoutTemplate>> listTemplates();

  Future<rust.WorkoutTemplate> getTemplate(String templateId);

  Future<void> createSession(rust.WorkoutSession session);

  Future<void> logSet(rust.LoggedSet set);

  /// Edit one set's weight/reps/RIR. Exercise, warmup flag, and set
  /// number are immutable in the core.
  Future<void> updateSet({
    required String setId,
    required double weightLbs,
    required int reps,
    required int rir,
  });

  /// Delete one logged set. Survivors keep stored set numbers.
  Future<void> deleteSet(String setId);

  /// Delete a session and all its sets (player Discard).
  Future<void> deleteSession(String sessionId);

  /// Finishes a session; tonnage is computed by the Rust bridge.
  Future<rust.WorkoutSession> finishSession({
    required String sessionId,
    required DateTime endedAt,
    int? perceivedFatigue,
    String? notes,
  });

  Future<List<rust.WorkoutSession>> listSessions();

  Future<rust.SessionDetail> loadSession(String sessionId);

  Future<Map<rust.MuscleGroup, rust.RecoveryZone>> recoveryMap();

  Future<Map<rust.MuscleGroup, double>> weeklyMuscleSets();

  /// Best estimated 1RM (Epley), or null when nothing qualifies.
  Future<double?> best1RmForExercise(String exerciseId);

  Future<bool> shouldSuggestDeload();

  /// Same-`swapGroupId` exercises excluding [exerciseId] itself.
  Future<List<rust.ExerciseDefinition>> swapCandidates(String exerciseId);

  /// Ramp-up sets, populated only for `exerciseOrder == 1`.
  Future<List<(double, int)>> warmupSetsForFirstExercise({
    required int exerciseOrder,
    required double targetWeightLbs,
  });

  /// Full versioned JSON backup of the database.
  Future<String> exportBackup();

  /// REPLACE semantics: the backup wholly replaces the database.
  /// Callers MUST confirm with the user first — there is no undo.
  Future<void> importBackup(String json);

  /// Flat CSV set log (header + one row per logged set).
  Future<String> exportCsv();
}

/// [IronDialRepository] backed by the real Rust bridge.
///
/// Holds the opaque `AppState` handle returned by `initDb` (the Dart
/// entry point per Task 7; deliberately not `AppState.open`).
class RustIronDialRepository implements IronDialRepository {
  RustIronDialRepository(this._state);

  /// Opens (creating + seeding if needed) the database at [path] and
  /// wraps the resulting handle. [path] comes from `path_provider`
  /// in `main()`.
  static Future<RustIronDialRepository> open(String path) async {
    return RustIronDialRepository(await rust.initDb(path: path));
  }

  final rust.AppState _state;

  @override
  Future<rust.UserSettings> getSettings() => rust.getSettings(state: _state);

  @override
  Future<void> saveSettings(rust.UserSettings settings) =>
      rust.saveSettings(state: _state, settings: settings);

  @override
  Future<rust.TodayWorkout> todaysRecommendation({
    required bool express,
    bool forceDeload = false,
  }) => rust.todaysRecommendation(
    state: _state,
    express: express,
    forceDeload: forceDeload,
    // Tracker Task 5 exposes volumeTrim on this interface; until
    // then forward false (pre-tracker behavior) to the bridge.
    volumeTrim: false,
  );

  @override
  Future<List<rust.ExerciseDefinition>> listExercises() =>
      rust.listExercises(state: _state);

  @override
  Future<rust.ExerciseDefinition> getExercise(String exerciseId) =>
      rust.getExercise(state: _state, exerciseId: exerciseId);

  @override
  Future<List<rust.WorkoutTemplate>> listTemplates() =>
      rust.listTemplates(state: _state);

  @override
  Future<rust.WorkoutTemplate> getTemplate(String templateId) =>
      rust.getTemplate(state: _state, templateId: templateId);

  @override
  Future<void> createSession(rust.WorkoutSession session) =>
      rust.createSession(state: _state, session: session);

  @override
  Future<void> logSet(rust.LoggedSet set) =>
      rust.logSet(state: _state, set_: set);

  @override
  Future<void> updateSet({
    required String setId,
    required double weightLbs,
    required int reps,
    required int rir,
  }) => rust.updateSet(
    state: _state,
    setId: setId,
    weightLbs: weightLbs,
    reps: reps,
    rir: rir,
  );

  @override
  Future<void> deleteSet(String setId) =>
      rust.deleteSet(state: _state, setId: setId);

  @override
  Future<void> deleteSession(String sessionId) =>
      rust.deleteSession(state: _state, sessionId: sessionId);

  @override
  Future<rust.WorkoutSession> finishSession({
    required String sessionId,
    required DateTime endedAt,
    int? perceivedFatigue,
    String? notes,
  }) => rust.finishSession(
    state: _state,
    sessionId: sessionId,
    endedAt: endedAt,
    perceivedFatigue: perceivedFatigue,
    notes: notes,
  );

  @override
  Future<List<rust.WorkoutSession>> listSessions() =>
      rust.listSessions(state: _state);

  @override
  Future<rust.SessionDetail> loadSession(String sessionId) =>
      rust.loadSession(state: _state, sessionId: sessionId);

  @override
  Future<Map<rust.MuscleGroup, rust.RecoveryZone>> recoveryMap() =>
      rust.recoveryMap(state: _state);

  @override
  Future<Map<rust.MuscleGroup, double>> weeklyMuscleSets() =>
      rust.weeklyMuscleSets(state: _state);

  @override
  Future<double?> best1RmForExercise(String exerciseId) =>
      rust.best1RmForExercise(state: _state, exerciseId: exerciseId);

  @override
  Future<bool> shouldSuggestDeload() => rust.shouldSuggestDeload(state: _state);

  @override
  Future<List<rust.ExerciseDefinition>> swapCandidates(String exerciseId) =>
      rust.swapCandidates(state: _state, exerciseId: exerciseId);

  @override
  Future<List<(double, int)>> warmupSetsForFirstExercise({
    required int exerciseOrder,
    required double targetWeightLbs,
  }) => rust.warmupSetsForFirstExercise(
    state: _state,
    exerciseOrder: exerciseOrder,
    targetWeightLbs: targetWeightLbs,
  );

  @override
  Future<String> exportBackup() => rust.exportBackup(state: _state);

  @override
  Future<void> importBackup(String json) =>
      rust.importBackup(state: _state, json: json);

  @override
  Future<String> exportCsv() => rust.exportCsv(state: _state);
}

/// The one repository instance for the app.
///
/// `main()` overrides this with the real bridge-backed repository
/// after `RustLib.init()` + DB open; widget tests override it with a
/// fake. Reading it without either override is a programming error,
/// so the default throws instead of silently touching native code.
final ironDialRepositoryProvider = Provider<IronDialRepository>((ref) {
  throw StateError(
    'ironDialRepositoryProvider must be overridden (see main() and tests)',
  );
});

/// Current user settings from the repository.
final settingsProvider = FutureProvider<rust.UserSettings>((ref) {
  return ref.watch(ironDialRepositoryProvider).getSettings();
});

/// Today's recommended workout, defaulting the express toggle from
/// settings per the bridge contract (Task 7). A queued manual
/// deload ([manualDeloadProvider]) is forwarded as `forceDeload`.
final todaysRecommendationProvider = FutureProvider<rust.TodayWorkout>((
  ref,
) async {
  final repository = ref.watch(ironDialRepositoryProvider);
  final settings = await repository.getSettings();
  return repository.todaysRecommendation(
    express: settings.expressModeDefault,
    forceDeload: ref.watch(manualDeloadProvider),
  );
});

/// Same as [todaysRecommendationProvider] but with explicit
/// (locally overridden) flags — the dashboard Express toggle and
/// manual-deload queue re-fetch through this family keyed by the
/// `(express, forceDeload)` record.
final todaysRecommendationExpressProvider =
    FutureProvider.family<rust.TodayWorkout, (bool, bool)>((ref, flags) {
      final (express, forceDeload) = flags;
      return ref
          .watch(ironDialRepositoryProvider)
          .todaysRecommendation(express: express, forceDeload: forceDeload);
    });

/// All past sessions, newest first as returned by the bridge.
final sessionsProvider = FutureProvider<List<rust.WorkoutSession>>((ref) {
  return ref.watch(ironDialRepositoryProvider).listSessions();
});

/// Muscle recovery zones for the dashboard heatmap (Task 9).
final recoveryMapProvider =
    FutureProvider<Map<rust.MuscleGroup, rust.RecoveryZone>>((ref) {
      return ref.watch(ironDialRepositoryProvider).recoveryMap();
    });

/// One-shot manual deload override set from the Settings
/// "Start Deload Week" button. While queued, recommendation fetches
/// pass `forceDeload: true` to the bridge (real deload progression:
/// −2 dial notches, −40% sets, DELOAD badge — see
/// `todaysRecommendation`), and the next workout started from the
/// dashboard is created with `isDeload: true` (and passed to the
/// player as `?deload=true`); consuming it at session creation
/// resets this to false.
final manualDeloadProvider = StateProvider<bool>((ref) => false);

/// Rolling 7-day weighted sets per muscle (Task 9/10).
final weeklyMuscleSetsProvider = FutureProvider<Map<rust.MuscleGroup, double>>((
  ref,
) {
  return ref.watch(ironDialRepositoryProvider).weeklyMuscleSets();
});
