import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/tracker_dates.dart';
import '../src/rust/api.dart' as rust;
import 'clock.dart';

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
  /// [volumeTrim] is the one-shot readiness Trimmed apply: after
  /// the express set mapping, sets become
  /// `max(2, floor(suggestedSets × 0.8))` with a rationale suffix
  /// (badge unchanged); ignored entirely when deload is effective
  /// (precedence deload > trim). Defaults false for existing callers.
  Future<rust.TodayWorkout> todaysRecommendation({
    required bool express,
    bool forceDeload = false,
    bool volumeTrim = false,
  });

  /// Recommendation for an explicitly selected template (dashboard
  /// day picker). Uses the same progression-history, deload, express,
  /// trim, optional-calf, and warm-up-gating behavior as
  /// [todaysRecommendation]. The bridge rejects unknown ids, templates
  /// of another split, and extra templates unless enabled or already
  /// used by an existing session.
  Future<rust.TodayWorkout> recommendationForTemplate({
    required String templateId,
    required bool express,
    bool forceDeload = false,
    bool volumeTrim = false,
  });

  Future<List<rust.ExerciseDefinition>> listExercises();

  Future<rust.ExerciseDefinition> getExercise(String exerciseId);

  Future<List<rust.WorkoutTemplate>> listTemplates();

  Future<rust.WorkoutTemplate> getTemplate(String templateId);

  Future<void> createSession(rust.WorkoutSession session);

  Future<rust.LoggedSet> logSet(rust.LoggedSet set);

  /// Edit one set's segments, added weight, set type, and RIR.
  /// Exercise, warmup flag, and set number are immutable in the core.
  Future<rust.LoggedSet> updateSet({
    required String setId,
    required List<rust.RepSegment> repSegments,
    double? addedWeightLbs,
    required rust.SetType setType,
    required int rir,
  });

  Future<rust.NextTargetRecommendation> recommendationForExercise({
    required String exerciseId,
    required int exerciseOrder,
    required bool express,
    required bool forceDeload,
    required bool volumeTrim,
  });

  Future<rust.NextSetAdjustment> adaptNextSet({
    required String exerciseId,
    required rust.SetTarget nextTarget,
    required rust.LoggedSet loggedSet,
  });

  Future<rust.TrainingWeekState> trainingWeekState();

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

  // -- Fitness tracker (Task 4 bridge surface) -----------------------
  // Dates are local `YYYY-MM-DD` strings (see tracker_dates.dart);
  // [today] is supplied by the caller so future-date validation
  // happens against the caller's local today.

  /// Upsert one day's morning check-in (same-date correction
  /// replaces). Future dates / out-of-range fields are rejected by
  /// the core.
  Future<void> logCheckin(rust.DayCheckin checkin, String today);

  /// The stored check-in for [date], or null when none was logged.
  Future<rust.DayCheckin?> getCheckin(String date);

  /// Check-ins in the inclusive range `fromDate..=toDate`,
  /// chronological.
  Future<List<rust.DayCheckin>> listCheckins(String fromDate, String toDate);

  /// Log (upsert by date) a bodyweight entry in lbs; the core also
  /// mirrors the latest-by-date weight into settings. Returns the
  /// stored log.
  Future<rust.BodyweightLog> logBodyweight(
    String date,
    double weightLbs,
    String today,
  );

  /// Bodyweight trend series (one point per calendar day from the
  /// earliest to the latest log: raw weight that day + trailing-7
  /// average carried forward), not raw logs.
  Future<List<rust.BodyweightTrendPoint>> listBodyweight();

  /// Upsert one body measurement by `(date, site)`.
  Future<void> upsertMeasurement(rust.Measurement measurement);

  /// All measurements, ordered by date then site.
  Future<List<rust.Measurement>> listMeasurements();

  /// Readiness score for local [date] as of [asOf] (now for today,
  /// end-of-day for historic dates), from the stored check-in plus
  /// recent-workload contributors.
  Future<rust.ReadinessReport> computeReadiness(String date, DateTime asOf);

  /// Forgiving tracker streak over local-date strings: bridged
  /// single inactive days don't count, two in a row end the run.
  Future<int> trackerStreak(List<String> activeDates, String today);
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
    bool volumeTrim = false,
  }) => rust.todaysRecommendation(
    state: _state,
    express: express,
    forceDeload: forceDeload,
    volumeTrim: volumeTrim,
  );

  @override
  Future<rust.TodayWorkout> recommendationForTemplate({
    required String templateId,
    required bool express,
    bool forceDeload = false,
    bool volumeTrim = false,
  }) => rust.recommendationForTemplate(
    state: _state,
    templateId: templateId,
    express: express,
    forceDeload: forceDeload,
    volumeTrim: volumeTrim,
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
  Future<rust.LoggedSet> logSet(rust.LoggedSet set) =>
      rust.logSet(state: _state, set_: set);

  @override
  Future<rust.LoggedSet> updateSet({
    required String setId,
    required List<rust.RepSegment> repSegments,
    double? addedWeightLbs,
    required rust.SetType setType,
    required int rir,
  }) => rust.updateSet(
    state: _state,
    setId: setId,
    repSegments: repSegments,
    addedWeightLbs: addedWeightLbs,
    setType: setType,
    rir: rir,
  );

  @override
  Future<rust.NextTargetRecommendation> recommendationForExercise({
    required String exerciseId,
    required int exerciseOrder,
    required bool express,
    required bool forceDeload,
    required bool volumeTrim,
  }) => rust.recommendationForExercise(
    state: _state,
    exerciseId: exerciseId,
    exerciseOrder: exerciseOrder,
    express: express,
    forceDeload: forceDeload,
    volumeTrim: volumeTrim,
  );

  @override
  Future<rust.NextSetAdjustment> adaptNextSet({
    required String exerciseId,
    required rust.SetTarget nextTarget,
    required rust.LoggedSet loggedSet,
  }) => rust.adaptNextSet(
    state: _state,
    exerciseId: exerciseId,
    nextTarget: nextTarget,
    loggedSet: loggedSet,
  );

  @override
  Future<rust.TrainingWeekState> trainingWeekState() =>
      rust.trainingWeekState(state: _state);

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

  @override
  Future<void> logCheckin(rust.DayCheckin checkin, String today) =>
      rust.logCheckin(state: _state, checkin: checkin, today: today);

  @override
  Future<rust.DayCheckin?> getCheckin(String date) =>
      rust.getCheckin(state: _state, date: date);

  @override
  Future<List<rust.DayCheckin>> listCheckins(String fromDate, String toDate) =>
      rust.listCheckins(state: _state, fromDate: fromDate, toDate: toDate);

  @override
  Future<rust.BodyweightLog> logBodyweight(
    String date,
    double weightLbs,
    String today,
  ) => rust.logBodyweight(
    state: _state,
    date: date,
    weightLbs: weightLbs,
    today: today,
  );

  @override
  Future<List<rust.BodyweightTrendPoint>> listBodyweight() =>
      rust.listBodyweight(state: _state);

  @override
  Future<void> upsertMeasurement(rust.Measurement measurement) =>
      rust.upsertMeasurement(state: _state, measurement: measurement);

  @override
  Future<List<rust.Measurement>> listMeasurements() =>
      rust.listMeasurements(state: _state);

  @override
  Future<rust.ReadinessReport> computeReadiness(String date, DateTime asOf) =>
      rust.computeReadiness(state: _state, date: date, asOf: asOf);

  @override
  Future<int> trackerStreak(List<String> activeDates, String today) =>
      rust.trackerStreak(state: _state, activeDates: activeDates, today: today);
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

/// All seeded workout templates (including the opt-in extra lower-body
/// template) for the dashboard picker and Settings → Regimen editor.
final templatesProvider = FutureProvider<List<rust.WorkoutTemplate>>((ref) {
  return ref.watch(ironDialRepositoryProvider).listTemplates();
});

/// Full exercise catalog for picker freshness mapping.
final exercisesProvider = FutureProvider<List<rust.ExerciseDefinition>>((ref) {
  return ref.watch(ironDialRepositoryProvider).listExercises();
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
/// (locally overridden) flags — the dashboard Express toggle,
/// manual-deload queue, readiness Trimmed apply, and one-shot selected
/// template id re-fetch through this family keyed by the
/// `(express, forceDeload, volumeTrim, selectedTemplateId?)` record so
/// the dashboard preview and the started workout can never diverge.
///
/// A null [selectedTemplateId] calls [IronDialRepository.todaysRecommendation]
/// (default next-up); a non-null id calls
/// [IronDialRepository.recommendationForTemplate].
final todaysRecommendationExpressProvider =
    FutureProvider.family<rust.TodayWorkout, (bool, bool, bool, String?)>((
      ref,
      flags,
    ) {
      final (express, forceDeload, volumeTrim, templateId) = flags;
      final repository = ref.watch(ironDialRepositoryProvider);
      if (templateId == null) {
        return repository.todaysRecommendation(
          express: express,
          forceDeload: forceDeload,
          volumeTrim: volumeTrim,
        );
      }
      return repository.recommendationForTemplate(
        templateId: templateId,
        express: express,
        forceDeload: forceDeload,
        volumeTrim: volumeTrim,
      );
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

// -- Fitness tracker providers (Task 5) -------------------------------

/// Readiness for the local today, computed as of now. Invalidated
/// when a check-in is saved (and on session finish / settings save,
/// per spec §UI), so the dashboard card never goes stale.
final readinessTodayProvider = FutureProvider<rust.ReadinessReport>((ref) {
  final now = ref.watch(nowProvider)();
  return ref
      .watch(ironDialRepositoryProvider)
      .computeReadiness(localDateString(now), now);
});

/// Readiness for any local date string, computed as of that day's
/// local end-of-day so later sessions never change a past score.
final readinessForDateProvider =
    FutureProvider.family<rust.ReadinessReport, String>((ref, date) {
      return ref
          .watch(ironDialRepositoryProvider)
          .computeReadiness(date, endOfLocalDay(date));
    });

/// Check-ins for the last 28 local days, oldest first (recent list +
/// history chart source).
final recentCheckinsProvider = FutureProvider<List<rust.DayCheckin>>((ref) {
  final now = ref.watch(nowProvider)();
  final from = localDateString(DateTime(now.year, now.month, now.day - 27));
  return ref
      .watch(ironDialRepositoryProvider)
      .listCheckins(from, localDateString(now));
});

/// Bodyweight trend series (raw daily points + trailing-7 average)
/// for the Tracker tab chart.
final bodyweightTrendProvider = FutureProvider<List<rust.BodyweightTrendPoint>>(
  (ref) {
    return ref.watch(ironDialRepositoryProvider).listBodyweight();
  },
);

/// All body measurements, grouped by the UI by site.
final measurementsProvider = FutureProvider<List<rust.Measurement>>((ref) {
  return ref.watch(ironDialRepositoryProvider).listMeasurements();
});

/// Forgiving tracker streak: active dates are finished workouts
/// ([sessionsProvider] via [activeWorkoutDates]) plus every stored
/// check-in date (fetched over the full range so a long check-in-only
/// run is not capped at 28 days). Refreshes whenever sessions
/// refresh; check-in saves invalidate it alongside
/// [recentCheckinsProvider] / the readiness providers.
final streakProvider = FutureProvider<int>((ref) async {
  final repository = ref.watch(ironDialRepositoryProvider);
  final sessions = await ref.watch(sessionsProvider.future);
  final today = localDateString(ref.watch(nowProvider)());
  final checkins = await repository.listCheckins('0001-01-01', today);
  final activeDates = {
    ...activeWorkoutDates(sessions),
    for (final checkin in checkins) checkin.date,
  };
  return repository.trackerStreak(activeDates.toList(), today);
});

/// One-shot readiness apply queued from the dashboard readiness
/// card's Apply button, mirroring [manualDeloadProvider]: consumed
/// (read once, reset to null) when the next workout starts from the
/// dashboard — `trim` forwards `volumeTrim: true` (plus the express
/// override), `deload` forwards `forceDeload: true`, and both are
/// passed to the player so preview and workout never diverge.
enum ReadinessApply { trim, deload }

final readinessApplyProvider = StateProvider<ReadinessApply?>((ref) => null);
