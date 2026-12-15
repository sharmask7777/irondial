//! FRB facade over `iron_core` (SPEC §4.1/§4.3, §5).
//!
//! # Ownership & locking
//!
//! [`AppState`] owns the single [`IronDb`] behind a [`Mutex`]. `IronDb`
//! wraps a `rusqlite::Connection`, which is `Send` but **not** `Sync`, so
//! the database must never be shared by reference across threads without
//! the lock: every public function in this module locks the mutex for the
//! duration of one `iron_core` call (or one composed bridge operation
//! built from `&IronDb` helpers), and maps a poisoned lock to
//! [`BridgeError::LockPoisoned`] instead of panicking. Internal helpers
//! take `&IronDb` so a composed operation never re-locks.
//!
//! # FRB / codegen notes
//!
//! These are plain `pub fn`s in `crate::api` — the module
//! `flutter_rust_bridge.yaml` points the v2 codegen at
//! (`rust_input: crate::api`). The only `#[frb(...)]` attributes used
//! are the `mirror` placeholder definitions below for `iron_core`
//! types (FRB v2 cannot inspect another crate's types; without
//! mirrors they would cross to Dart as opaque handles). Core domain
//! types (`UserSettings`, `ExerciseDefinition`, …) are otherwise
//! passed through unchanged so Dart mirrors the Rust models in
//! SPEC §5.1; `BridgeError` variants are struct-style with an
//! inspectable `message: String` field, so generated Dart exception
//! subclasses expose the failure text (see the enum's docs).
//!
//! # Bridge-owned decisions (documented for Dart callers)
//!
//! - **Next workout** ([`todays_recommendation`]): templates for the
//!   current `split_mode` are ordered by `day_order`. The next template
//!   follows the most recently *started completed* (`ended_at.is_some()`)
//!   session whose template belongs to the current split; with no such
//!   history it is the first template of the split. The cycle wraps
//!   around (Pull B -> Push A).
//! - **Optional calf raise**: planned exercises flagged `is_optional`
//!   are skipped entirely unless `settings.include_optional_calves`.
//! - **Express**: when the caller passes `express = true`, the bridge
//!   feeds the core progression engine an effective planned exercise
//!   whose `target_sets` is replaced by `express_sets`, so starter,
//!   deload-floor, and bodyweight +1-set branches all compute from the
//!   express base instead of the standard one. The entry still reports
//!   the template's original `planned` values. Callers should default
//!   the toggle from `settings.express_mode_default`.
//! - **Deload**: recommendations are computed with
//!   `is_deload = should_suggest_deload(sessions, settings) || force_deload`
//!   — the scheduled flag (the same one [`should_suggest_deload`]
//!   exposes) OR the caller's manual "Start Deload Week" override —
//!   and the effective flag is surfaced as
//!   `TodayWorkout::is_deload_suggested`. (With no per-exercise
//!   history the core engine's starter branch still wins, per core
//!   SPEC order.)
//! - **History**: for each planned exercise, history is the full logged
//!   set list (in logged order, as returned by `IronDb::list_sets`:
//!   exercise order, set number, completion time) of the most recent
//!   completed non-deload session containing a working
//!   (non-warmup) set for that exercise. The core engine defensively
//!   re-filters to non-warmup sets of the exercise.
//! - **Warm-up gating**: the core engine populates `warmup_sets` on
//!   every dumbbell recommendation. The bridge clears them for every
//!   entry except exercise order 1 (the first planned exercise), per
//!   SPEC §3.2 item 4 / §5.3.2. [`warmup_sets_for_first_exercise`]
//!   applies the same gate standalone.
//! - **Finish tonnage**: [`finish_session`] computes `total_volume_lbs`
//!   itself via `analytics::session_tonnage` with the **full** exercise
//!   catalog and the session's full set list (tonnage excludes warmup
//!   sets internally in core; do not pre-filter expecting gross volume)
//!   and returns the finished session so Dart sees the computed value.
//! - **Recovery / weekly sets**: computed with the full catalog and
//!   `now = Utc::now()` at call time.
//! - **Best 1RM**: the bridge passes the full catalog and pre-filters
//!   sets to the requested exercise; core additionally skips warmup and
//!   isometric sets internally.
//! - **Swap candidates**: catalog entries sharing the source exercise's
//!   `swap_group_id`, excluding the source exercise itself.
//! - **Set/session mutations**: [`update_set`] edits only
//!   weight/reps/RIR (exercise, warmup flag, and set number are
//!   immutable — see core), [`delete_set`] removes one set without
//!   renumbering survivors, and [`delete_session`] removes a session
//!   with its sets via FK cascade (player Discard).
//! - **Import is REPLACE**: [`import_backup`] wholly replaces the
//!   database contents (see `iron_core::portability`). The Dart caller
//!   MUST confirm with the user before calling it; there is no undo.

use chrono::{DateTime, Utc};
use iron_core::analytics::{
    best_estimated_1rm as core_best_estimated_1rm, session_tonnage as core_session_tonnage,
    weekly_muscle_sets as core_weekly_muscle_sets,
};
use iron_core::db::{IronDb, IronDbError};
// External (iron_core) types used in the public signatures are
// re-exported from this module: FRB v2 requires that for its
// mirroring feature (see the mirror definitions below), which turns
// them into real Dart structs/enums instead of opaque handles.
use flutter_rust_bridge::frb;
pub use iron_core::db::SessionDetail;
pub use iron_core::models::{
    BenchAngle, DipBarHeight, ExerciseDefinition, KneeLoad, LoadType, LoggedSet, MuscleGroup,
    NextTargetRecommendation, PlannedExercise, RecoveryZone, SplitMode, UserSettings, WeightUnit,
    WorkoutSession, WorkoutTemplate,
};
use iron_core::portability::{
    export_backup as core_export_backup, export_csv as core_export_csv,
    import_backup as core_import_backup, PortabilityError,
};
use iron_core::progression::{
    recommend_next_target, should_suggest_deload as core_should_suggest_deload,
    warmup_sets_for as core_warmup_sets_for,
};
use iron_core::recovery::compute_muscle_recovery;
use std::collections::HashMap;
use std::sync::{Mutex, MutexGuard};

// ---------------------------------------------------------------------
// FRB mirror definitions for iron_core types (codegen-time only)
// ---------------------------------------------------------------------
//
// FRB v2 cannot inspect structs/enums defined in another crate, so
// without these placeholders every iron_core type crosses to Dart as
// an empty opaque handle (unreadable fields, unconstructable). Each
// placeholder below repeats the original definition exactly;
// generated Rust converts field-by-field, so any drift from
// `iron_core` surfaces as a compile error in `frb_generated.rs`
// rather than silent skew. The placeholder types themselves are
// never constructed by hand-written code.

#[frb(mirror(WeightUnit))]
pub enum _WeightUnitMirror {
    Lbs,
    Kg,
}

#[frb(mirror(SplitMode))]
pub enum _SplitModeMirror {
    FourDay,
    ThreeDay,
}

#[frb(mirror(KneeLoad))]
pub enum _KneeLoadMirror {
    None,
}

#[frb(mirror(BenchAngle))]
pub enum _BenchAngleMirror {
    None,
    Flat0,
    Incline30,
    Incline45,
    Upright85,
}

#[frb(mirror(DipBarHeight))]
pub enum _DipBarHeightMirror {
    None,
    Low79Cm,
    Mid86Cm,
    High93Cm,
}

#[frb(mirror(LoadType))]
pub enum _LoadTypeMirror {
    DumbbellPerHand,
    SingleDumbbell,
    Bodyweight,
    IsometricSeconds,
}

#[frb(mirror(MuscleGroup))]
pub enum _MuscleGroupMirror {
    ChestUpper,
    ChestMid,
    ChestLower,
    Lats,
    UpperBack,
    Traps,
    FrontDelts,
    SideDelts,
    RearDelts,
    Biceps,
    Triceps,
    Forearms,
    Core,
    Calves,
}

#[frb(mirror(RecoveryZone))]
pub enum _RecoveryZoneMirror {
    Fatigued,
    Recovering,
    Ready,
}

#[frb(mirror(UserSettings))]
pub struct _UserSettingsMirror {
    pub unit: WeightUnit,
    pub bodyweight_lbs: f64,
    pub split_mode: SplitMode,
    pub express_mode_default: bool,
    pub include_optional_calves: bool,
    pub deload_frequency_weeks: u8,
    pub haptics_enabled: bool,
    pub sound_enabled: bool,
    pub rest_compound_sec: u16,
    pub rest_isolation_sec: u16,
    pub dial_increments_lbs: Vec<f64>,
    pub sleep_target_minutes: u16,
}

#[frb(mirror(ExerciseDefinition))]
pub struct _ExerciseDefinitionMirror {
    pub id: String,
    pub name: String,
    pub uses_powerbells: bool,
    pub is_compound: bool,
    pub bench_angle: BenchAngle,
    pub dip_bar_height: DipBarHeight,
    pub knee_load: KneeLoad,
    pub load_type: LoadType,
    pub primary_muscles: Vec<MuscleGroup>,
    pub secondary_muscles: Vec<MuscleGroup>,
    pub tempo: String,
    pub form_cues: Vec<String>,
    pub swap_group_id: String,
    pub svg_pose_key: String,
}

#[frb(mirror(PlannedExercise))]
pub struct _PlannedExerciseMirror {
    pub exercise_id: String,
    pub target_sets: u8,
    pub express_sets: u8,
    pub rep_min: u16,
    pub rep_max: u16,
    pub target_rir: u8,
    pub rest_seconds: u16,
    pub is_optional: bool,
}

#[frb(mirror(WorkoutTemplate))]
pub struct _WorkoutTemplateMirror {
    pub id: String,
    pub split_mode: SplitMode,
    pub day_order: u8,
    pub title: String,
    pub planned: Vec<PlannedExercise>,
}

#[frb(mirror(WorkoutSession))]
pub struct _WorkoutSessionMirror {
    pub id: String,
    pub template_id: String,
    pub started_at: DateTime<Utc>,
    pub ended_at: Option<DateTime<Utc>>,
    pub week_number: u32,
    pub is_deload: bool,
    pub is_express: bool,
    pub total_volume_lbs: f64,
    pub perceived_fatigue: Option<u8>,
    pub notes: Option<String>,
}

#[frb(mirror(LoggedSet))]
pub struct _LoggedSetMirror {
    pub id: String,
    pub session_id: String,
    pub exercise_id: String,
    pub swapped_from_id: Option<String>,
    pub exercise_order: u32,
    pub set_number: u32,
    pub weight_lbs: f64,
    pub reps: u32,
    pub rir: u8,
    pub is_warmup: bool,
    pub completed_at: DateTime<Utc>,
}

#[frb(mirror(NextTargetRecommendation))]
pub struct _NextTargetRecommendationMirror {
    pub suggested_weight_lbs: f64,
    pub suggested_reps: u16,
    pub suggested_sets: u8,
    pub badge: Option<String>,
    pub rationale: String,
    pub warmup_sets: Vec<(f64, u16)>,
}

#[frb(mirror(SessionDetail))]
pub struct _SessionDetailMirror {
    pub session: WorkoutSession,
    pub sets: Vec<LoggedSet>,
}

/// Errors crossing the bridge. `LockPoisoned` replaces the panic a
/// poisoned mutex would otherwise cause; `InvalidInput` covers
/// bridge-level validation (e.g. a template exercise missing from the
/// catalog).
///
/// Every variant is struct-style and carries a `message: String`
/// field populated from the underlying error's `Display` (with the
/// variant's context prefix) at construction time. `message` is what
/// generated Dart reads on the exception — without it `BridgeError`
/// crossed to Dart as a field-less opaque handle. `Display` for the
/// enum is exactly `message`.
///
/// The typed inner errors (`IronDbError` / `PortabilityError`) are
/// deliberately **not** stored as payloads: they embed
/// `rusqlite::Error` and other types FRB cannot translate, and
/// carrying them makes codegen classify the whole enum as opaque in
/// Dart again (verified — the `message` field then disappears from
/// the generated bindings). Their full `Display` text, including
/// nested context, is preserved in `message`, and the variant kind
/// (`Db` vs `Portability` vs …) is retained for Rust matching.
#[derive(Debug, thiserror::Error)]
pub enum BridgeError {
    #[error("{message}")]
    Db { message: String },
    #[error("{message}")]
    Portability { message: String },
    #[error("{message}")]
    LockPoisoned { message: String },
    #[error("{message}")]
    InvalidInput { message: String },
}

impl From<IronDbError> for BridgeError {
    fn from(source: IronDbError) -> Self {
        Self::Db {
            message: format!("database error: {source}"),
        }
    }
}

impl From<PortabilityError> for BridgeError {
    fn from(source: PortabilityError) -> Self {
        Self::Portability {
            message: format!("portability error: {source}"),
        }
    }
}

impl BridgeError {
    fn lock_poisoned(detail: impl std::fmt::Display) -> Self {
        Self::LockPoisoned {
            message: format!("AppState lock poisoned: {detail}"),
        }
    }

    fn invalid_input(detail: impl std::fmt::Display) -> Self {
        Self::InvalidInput {
            message: format!("invalid input: {detail}"),
        }
    }
}

pub type BridgeResult<T> = Result<T, BridgeError>;

/// Handle owning the database. Construct via [`init_db`] /
/// [`AppState::open`] (file-backed, for Dart) or
/// [`AppState::open_in_memory`] (tests). See module docs for locking.
pub struct AppState {
    db: Mutex<IronDb>,
}

impl AppState {
    /// Open (creating + seeding if needed) the database at `path`.
    /// Takes a `String` (not a generic `Path`) so FRB codegen can
    /// generate this method for Dart as well as [`init_db`].
    ///
    /// # Errors
    ///
    /// Returns a [`BridgeError`] on failure (a poisoned `AppState`
    /// lock, or the underlying `iron_core` operation failed).
    pub fn open(path: String) -> BridgeResult<Self> {
        Ok(Self {
            db: Mutex::new(IronDb::open(path)?),
        })
    }

    /// Open a migrated + seeded in-memory database. For tests and
    /// previews; the Dart app uses the file-backed [`init_db`].
    ///
    /// # Errors
    ///
    /// Returns a [`BridgeError`] on failure (a poisoned `AppState`
    /// lock, or the underlying `iron_core` operation failed).
    pub fn open_in_memory() -> BridgeResult<Self> {
        Ok(Self {
            db: Mutex::new(IronDb::open_in_memory()?),
        })
    }

    fn lock_db(&self) -> BridgeResult<MutexGuard<'_, IronDb>> {
        self.db
            .lock()
            .map_err(|poisoned| BridgeError::lock_poisoned(poisoned.to_string()))
    }
}

/// One planned exercise of today's workout with its core exercise
/// definition and progression recommendation (warm-ups already gated:
/// populated only for `exercise_order == 1`).
#[derive(Debug, Clone)]
pub struct TodayExerciseEntry {
    /// 1-based position in the template's planned list (before optional
    /// filtering), so order 1 is the first planned exercise.
    pub exercise_order: u32,
    /// The template's planned entry, unchanged (standard + express set
    /// counts). The effective express/deload set count is in
    /// `recommendation.suggested_sets`.
    pub planned: PlannedExercise,
    pub exercise: ExerciseDefinition,
    pub recommendation: NextTargetRecommendation,
}

/// Result of [`todays_recommendation`]: the next template for the
/// user's split plus per-exercise recommendations.
#[derive(Debug, Clone)]
pub struct TodayWorkout {
    pub template: WorkoutTemplate,
    /// Echo of the caller's express toggle.
    pub is_express: bool,
    /// `should_suggest_deload(sessions, settings)` at call time; the
    /// recommendations were computed with this as the deload flag.
    pub is_deload_suggested: bool,
    pub entries: Vec<TodayExerciseEntry>,
}

// ---------------------------------------------------------------------
// Internal helpers (take &IronDb; never lock)
// ---------------------------------------------------------------------

fn load_all_session_details(db: &IronDb) -> BridgeResult<Vec<SessionDetail>> {
    let mut details = Vec::new();
    for session in db.list_sessions()? {
        details.push(db.load_session(&session.id)?);
    }
    Ok(details)
}

fn next_template(
    db: &IronDb,
    settings: &UserSettings,
    sessions: &[WorkoutSession],
) -> BridgeResult<WorkoutTemplate> {
    let mut templates: Vec<WorkoutTemplate> = db
        .list_templates()?
        .into_iter()
        .filter(|template| template.split_mode == settings.split_mode)
        .collect();
    templates.sort_by(|a, b| a.day_order.cmp(&b.day_order).then_with(|| a.id.cmp(&b.id)));
    if templates.is_empty() {
        return Err(BridgeError::invalid_input(format!(
            "no templates seeded for split mode {:?}",
            settings.split_mode
        )));
    }
    // Sessions arrive most-recently-started first (list_sessions order).
    let latest_completed = sessions
        .iter()
        .filter(|session| session.ended_at.is_some())
        .find(|session| templates.iter().any(|t| t.id == session.template_id));
    let template = match latest_completed {
        None => templates[0].clone(),
        Some(session) => {
            let index = templates
                .iter()
                .position(|t| t.id == session.template_id)
                .expect("filtered above");
            templates[(index + 1) % templates.len()].clone()
        }
    };
    Ok(template)
}

/// Logged-order sets of the most recent completed non-deload session
/// (details are most-recently-started first) with a working set for
/// the exercise; empty when there is no such history.
fn history_sets_for(details: &[SessionDetail], exercise_id: &str) -> Vec<LoggedSet> {
    for detail in details {
        if detail.session.ended_at.is_none() || detail.session.is_deload {
            continue;
        }
        let has_working = detail
            .sets
            .iter()
            .any(|set| !set.is_warmup && set.exercise_id == exercise_id);
        if has_working {
            return detail.sets.clone();
        }
    }
    Vec::new()
}

fn todays_recommendation_impl(
    db: &IronDb,
    express: bool,
    force_deload: bool,
) -> BridgeResult<TodayWorkout> {
    let settings = db.get_settings()?;
    let catalog = db.list_exercises()?;
    let sessions = db.list_sessions()?;
    let details = load_all_session_details(db)?;
    // Effective deload: the scheduled suggestion OR the caller's
    // manual override (Settings "Start Deload Week").
    let is_deload_suggested = core_should_suggest_deload(&sessions, &settings) || force_deload;
    let template = next_template(db, &settings, &sessions)?;

    let mut entries = Vec::new();
    for (index, planned) in template.planned.iter().enumerate() {
        // Index into one template's planned list (a handful of
        // exercises); cannot approach u32::MAX.
        #[allow(clippy::cast_possible_truncation)]
        let exercise_order = index as u32 + 1;
        if planned.is_optional && !settings.include_optional_calves {
            continue;
        }
        let exercise = catalog
            .iter()
            .find(|exercise| exercise.id == planned.exercise_id)
            .cloned()
            .ok_or_else(|| {
                BridgeError::invalid_input(format!(
                    "template {} plans exercise {} which is not in the catalog",
                    template.id, planned.exercise_id
                ))
            })?;
        let history = history_sets_for(&details, &planned.exercise_id);
        let mut effective_planned = planned.clone();
        if express {
            effective_planned.target_sets = planned.express_sets;
        }
        let mut recommendation = recommend_next_target(
            &exercise,
            &effective_planned,
            &history,
            is_deload_suggested,
            &settings,
        );
        // Warm-ups exist only for the first planned exercise (SPEC §3.2).
        if exercise_order != 1 {
            recommendation.warmup_sets.clear();
        }
        entries.push(TodayExerciseEntry {
            exercise_order,
            planned: planned.clone(),
            exercise,
            recommendation,
        });
    }

    Ok(TodayWorkout {
        template,
        is_express: express,
        is_deload_suggested,
        entries,
    })
}

// ---------------------------------------------------------------------
// Public FRB-facing API (Dart surface; see task-7-report.md for the
// signature table)
// ---------------------------------------------------------------------

/// Open (creating + seeding if needed) the database at `path` and
/// return the owning handle. This is the Dart entry point.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn init_db(path: String) -> BridgeResult<AppState> {
    AppState::open(path)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn get_settings(state: &AppState) -> BridgeResult<UserSettings> {
    Ok(state.lock_db()?.get_settings()?)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn save_settings(state: &AppState, settings: UserSettings) -> BridgeResult<()> {
    Ok(state.lock_db()?.save_settings(&settings)?)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn list_exercises(state: &AppState) -> BridgeResult<Vec<ExerciseDefinition>> {
    Ok(state.lock_db()?.list_exercises()?)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn get_exercise(state: &AppState, exercise_id: String) -> BridgeResult<ExerciseDefinition> {
    Ok(state.lock_db()?.get_exercise(&exercise_id)?)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn list_templates(state: &AppState) -> BridgeResult<Vec<WorkoutTemplate>> {
    Ok(state.lock_db()?.list_templates()?)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn get_template(state: &AppState, template_id: String) -> BridgeResult<WorkoutTemplate> {
    Ok(state.lock_db()?.get_template(&template_id)?)
}

/// Next-workout helper data for the dashboard. `express` is the
/// caller's express toggle (default it from
/// `settings.express_mode_default`); `force_deload` is the manual
/// "Start Deload Week" override, OR'd into the deload flag fed to
/// the progression engine (see module docs); see also the
/// next-template, optional-exercise, deload, history, and warm-up
/// rules.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn todays_recommendation(
    state: &AppState,
    express: bool,
    force_deload: bool,
) -> BridgeResult<TodayWorkout> {
    let db = state.lock_db()?;
    todays_recommendation_impl(&db, express, force_deload)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn create_session(state: &AppState, session: WorkoutSession) -> BridgeResult<()> {
    Ok(state.lock_db()?.create_session(&session)?)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn log_set(state: &AppState, set: LoggedSet) -> BridgeResult<()> {
    Ok(state.lock_db()?.log_set(&set)?)
}

/// Edit one logged set's weight/reps/RIR (SPEC §6.2 "1-tap edit").
/// Exercise, warmup flag, and set number are immutable (enforced in
/// core). Core validation errors (non-finite/negative weight,
/// unknown set id) surface as [`BridgeError::Db`] with the message.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn update_set(
    state: &AppState,
    set_id: String,
    weight_lbs: f64,
    reps: u32,
    rir: u8,
) -> BridgeResult<()> {
    Ok(state
        .lock_db()?
        .update_set(&set_id, weight_lbs, reps, rir)?)
}

/// Delete one logged set (SPEC §6.2 "1-tap delete"). Surviving sets
/// keep their stored `set_number` values (no renumbering in the DB).
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn delete_set(state: &AppState, set_id: String) -> BridgeResult<()> {
    Ok(state.lock_db()?.delete_set(&set_id)?)
}

/// Delete a session together with all of its logged sets (FK
/// cascade). Used by the player's Discard action for a just-created
/// session.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn delete_session(state: &AppState, session_id: String) -> BridgeResult<()> {
    Ok(state.lock_db()?.delete_session(&session_id)?)
}

/// Finish a session, computing `total_volume_lbs` in the bridge via
/// core `session_tonnage` over the full catalog (warm-ups excluded
/// internally). Returns the finished session row.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn finish_session(
    state: &AppState,
    session_id: String,
    ended_at: DateTime<Utc>,
    perceived_fatigue: Option<u8>,
    notes: Option<String>,
) -> BridgeResult<WorkoutSession> {
    let db = state.lock_db()?;
    // Existence check first: list_sets alone would return empty for an
    // unknown session instead of erroring.
    db.load_session(&session_id)?;
    let catalog = db.list_exercises()?;
    let sets = db.list_sets(&session_id)?;
    let total_volume_lbs = core_session_tonnage(&catalog, &sets);
    db.finish_session(
        &session_id,
        ended_at,
        total_volume_lbs,
        perceived_fatigue,
        notes.as_deref(),
    )?;
    Ok(db.load_session(&session_id)?.session)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn list_sessions(state: &AppState) -> BridgeResult<Vec<WorkoutSession>> {
    Ok(state.lock_db()?.list_sessions()?)
}

///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn load_session(state: &AppState, session_id: String) -> BridgeResult<SessionDetail> {
    Ok(state.lock_db()?.load_session(&session_id)?)
}

/// Muscle recovery zones (always one entry per `MuscleGroup`),
/// computed with the full catalog at `now = Utc::now()`.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn recovery_map(state: &AppState) -> BridgeResult<HashMap<MuscleGroup, RecoveryZone>> {
    let db = state.lock_db()?;
    let catalog = db.list_exercises()?;
    let details = load_all_session_details(&db)?;
    Ok(compute_muscle_recovery(&details, &catalog, Utc::now()))
}

/// Weighted sets per muscle over the rolling 7 days ending now
/// (always one entry per `MuscleGroup`), full catalog.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn weekly_muscle_sets(state: &AppState) -> BridgeResult<HashMap<MuscleGroup, f64>> {
    let db = state.lock_db()?;
    let catalog = db.list_exercises()?;
    let details = load_all_session_details(&db)?;
    Ok(core_weekly_muscle_sets(&details, &catalog, Utc::now()))
}

/// Best estimated 1RM (Epley) for one exercise over all logged
/// history. Passes the full catalog to core and pre-filters sets to
/// the exercise; core skips warmup/isometric sets. `None` when no
/// qualifying working set exists.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn best_1rm_for_exercise(state: &AppState, exercise_id: String) -> BridgeResult<Option<f64>> {
    let db = state.lock_db()?;
    let catalog = db.list_exercises()?;
    let details = load_all_session_details(&db)?;
    let sets: Vec<LoggedSet> = details
        .into_iter()
        .flat_map(|detail| detail.sets)
        .filter(|set| set.exercise_id == exercise_id)
        .collect();
    Ok(core_best_estimated_1rm(&catalog, &sets))
}

/// Deload auto-trigger flag (week multiple or two stalled high-fatigue
/// sessions), delegating to core `should_suggest_deload`.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn should_suggest_deload(state: &AppState) -> BridgeResult<bool> {
    let db = state.lock_db()?;
    let sessions = db.list_sessions()?;
    let settings = db.get_settings()?;
    Ok(core_should_suggest_deload(&sessions, &settings))
}

/// Full versioned JSON backup of the database as a string.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn export_backup(state: &AppState) -> BridgeResult<String> {
    let db = state.lock_db()?;
    Ok(core_export_backup(&db)?)
}

/// Restore a backup exported by [`export_backup`].
///
/// **REPLACE semantics**: on success the backup's sessions, settings,
/// exercises, and templates wholly replace the current database
/// contents; data not in the backup is discarded. The caller MUST
/// confirm with the user before calling this — there is no undo.
/// Validation failures leave the database unchanged (core guarantees
/// atomicity).
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn import_backup(state: &AppState, json: String) -> BridgeResult<()> {
    let db = state.lock_db()?;
    Ok(core_import_backup(&db, &json)?)
}

/// Flat CSV set log (header + one row per logged set, warmups
/// included) as a string.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn export_csv(state: &AppState) -> BridgeResult<String> {
    let db = state.lock_db()?;
    Ok(core_export_csv(&db)?)
}

/// Exercises the user may swap in for `exercise_id`: same
/// `swap_group_id` in the catalog, excluding the exercise itself.
/// Errors if the source exercise is not in the catalog.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn swap_candidates(
    state: &AppState,
    exercise_id: String,
) -> BridgeResult<Vec<ExerciseDefinition>> {
    let db = state.lock_db()?;
    let source = db.get_exercise(&exercise_id)?;
    Ok(db
        .list_exercises()?
        .into_iter()
        .filter(|exercise| {
            exercise.swap_group_id == source.swap_group_id && exercise.id != source.id
        })
        .collect())
}

/// Ramp-up sets for a would-be first exercise: core
/// `warmup_sets_for` when `exercise_order == 1`, empty otherwise.
/// Uses the settings' dial increments. This is the standalone form
/// of the gating [`todays_recommendation`] applies per entry.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn warmup_sets_for_first_exercise(
    state: &AppState,
    exercise_order: u32,
    target_weight_lbs: f64,
) -> BridgeResult<Vec<(f64, u16)>> {
    if exercise_order != 1 {
        return Ok(Vec::new());
    }
    let db = state.lock_db()?;
    let settings = db.get_settings()?;
    Ok(core_warmup_sets_for(
        target_weight_lbs,
        &settings.dial_increments_lbs,
    ))
}
