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
//! - **Next workout** ([`todays_recommendation`]): effective rotation is
//!   the non-extra templates for the current `split_mode`: when
//!   `settings.rotation_order` is non-empty, its IDs are filtered to the
//!   active split (unknown IDs and duplicates ignored) and any missing
//!   active-split templates are appended in seed `(day_order, id)` order;
//!   otherwise seed `(day_order, id)` order is used. The next template
//!   follows the most recently *started completed* (`ended_at.is_some()`)
//!   session whose template belongs to that effective rotation; with no
//!   such history it is the first template of the rotation. The cycle
//!   wraps around (Pull B -> Push A). Opt-in extra templates (the Lower
//!   Body (Knee-Safe) day) are never part of this automatic rotation, and
//!   completed extra sessions never advance it. Unfinished/abandoned
//!   sessions (`ended_at == None`) never advance it either.
//! - **Selected template** ([`recommendation_for_template`]): resolves the
//!   requested template and runs the same entry builder as
//!   [`todays_recommendation`] (progression history, deload, express set
//!   mapping, optional-calf filtering, order-1 warm-up gating, readiness
//!   volume trim). Unknown IDs, non-extra templates of a split other than
//!   the active `settings.split_mode`, and extra templates while
//!   `settings.include_lower_body_day == false` unless an existing session
//!   already uses that template ID (resuming a started Lower Body session
//!   after toggling the option off) are rejected with
//!   [`BridgeError::InvalidInput`]. Enabled extra templates are accepted in
//!   either split.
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
//! - **Volume trim**: when the caller passes `volume_trim = true` and
//!   deload is *not* effective, each entry's
//!   `recommendation.suggested_sets` (already express-mapped by the
//!   core engine) becomes `max(2, floor(suggested_sets × 0.8))` and
//!   `" Readiness trim −20%."` is appended to its rationale; the badge
//!   is unchanged. Precedence is deload > trim: an effective deload
//!   ignores trim entirely (deload math already applied). Trim is a
//!   caller-decided flag (e.g. from the readiness band) — the bridge
//!   never reads readiness itself here.
//! - **Readiness**: [`compute_readiness`] fetches the stored check-in
//!   for `date`, guarding that its `date` field equals the requested
//!   date (a mismatched row is treated as no check-in), then calls
//!   core scoring with the stored sessions and settings. Dates are
//!   Dart-derived local `YYYY-MM-DD` strings; `as_of` is the
//!   Dart-passed instant (now for today, end-of-local-day for
//!   historic dates).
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
    BenchAngle, BodyweightLog, BodyweightTrendPoint, DayCheckin, DipBarHeight, ExerciseDefinition,
    KneeLoad, LoadType, LoggedSet, Measurement, MeasurementSite, MuscleGroup, NextSetAdjustment,
    NextTargetRecommendation, PlannedExercise, ReadinessBand, ReadinessContributor,
    ReadinessReport, RecoveryZone, RepSegment, SetTarget, SetType, SplitMode, UserSettings,
    WeightUnit, WorkoutSession, WorkoutTemplate,
};
use iron_core::portability::{
    export_backup as core_export_backup, export_csv as core_export_csv,
    import_backup as core_import_backup, PortabilityError,
};
pub use iron_core::progression::TrainingWeekState;
use iron_core::progression::{
    adapt_next_set as core_adapt_next_set, auto_classify_set, recommend_next_target,
    should_suggest_deload as core_should_suggest_deload,
    training_week_state as core_training_week_state, warmup_sets_for as core_warmup_sets_for,
};
use iron_core::recovery::compute_muscle_recovery;
use iron_core::tracker::{
    bodyweight_trend as core_bodyweight_trend, compute_readiness as core_compute_readiness,
    compute_streak as core_compute_streak,
};
use std::collections::{BTreeSet, HashMap};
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
    Glutes,
    Hamstrings,
    Quads,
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
    pub rotation_order: Vec<String>,
    pub include_lower_body_day: bool,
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
    pub is_extra: bool,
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

#[frb(mirror(SetType))]
pub enum _SetTypeMirror {
    Warmup,
    Working,
    DropSet,
}

#[frb(mirror(RepSegment))]
pub struct _RepSegmentMirror {
    pub weight_lbs: f64,
    pub added_weight_lbs: Option<f64>,
    pub reps: u32,
    pub failed_reps: u32,
    pub break_after_sec: Option<u32>,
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
    pub set_type: SetType,
    pub added_weight_lbs: Option<f64>,
    pub rest_before_sec: Option<u32>,
    pub set_duration_sec: Option<u32>,
    pub rep_segments: Vec<RepSegment>,
}

#[frb(mirror(SetTarget))]
pub struct _SetTargetMirror {
    pub set_number: u8,
    pub weight_lbs: f64,
    pub added_weight_lbs: Option<f64>,
    pub rep_min: u16,
    pub rep_max: u16,
    pub target_reps: u16,
    pub target_rir: u8,
    pub rest_seconds: u32,
    pub tempo: String,
}

#[frb(mirror(NextSetAdjustment))]
pub struct _NextSetAdjustmentMirror {
    pub suggested_weight_lbs: f64,
    pub suggested_added_weight_lbs: Option<f64>,
    pub suggested_reps: u16,
    pub suggested_rest_sec: u32,
    pub advice: String,
}

#[frb(mirror(TrainingWeekState))]
pub struct _TrainingWeekStateMirror {
    pub current_week: u32,
    pub is_deload_cycle_active: bool,
    pub deload_sessions_completed_in_cycle: u32,
    pub rotation_length: u32,
}

#[frb(mirror(NextTargetRecommendation))]
pub struct _NextTargetRecommendationMirror {
    pub suggested_weight_lbs: f64,
    pub suggested_reps: u16,
    pub suggested_sets: u8,
    pub badge: Option<String>,
    pub rationale: String,
    pub warmup_sets: Vec<(f64, u16)>,
    pub suggested_added_weight_lbs: Option<f64>,
    pub advice: String,
    pub set_targets: Vec<SetTarget>,
}

#[frb(mirror(MeasurementSite))]
pub enum _MeasurementSiteMirror {
    Chest,
    Arm,
    Waist,
    Hip,
    Thigh,
    Calf,
}

#[frb(mirror(ReadinessBand))]
pub enum _ReadinessBandMirror {
    Train,
    Trimmed,
    Deload,
}

#[frb(mirror(DayCheckin))]
pub struct _DayCheckinMirror {
    pub date: String,
    pub sleep_minutes: u16,
    pub sleep_quality: u8,
    pub soreness: u8,
    pub joint_pain: u8,
    pub morning_fatigue: u8,
    pub notes: Option<String>,
    pub created_at: DateTime<Utc>,
}

#[frb(mirror(BodyweightLog))]
pub struct _BodyweightLogMirror {
    pub date: String,
    pub weight_lbs: f64,
    pub created_at: DateTime<Utc>,
}

#[frb(mirror(Measurement))]
pub struct _MeasurementMirror {
    pub date: String,
    pub site: MeasurementSite,
    pub value_cm: f64,
    pub created_at: DateTime<Utc>,
}

#[frb(mirror(ReadinessContributor))]
pub struct _ReadinessContributorMirror {
    pub name: String,
    pub penalty: i32,
    pub detail: String,
}

#[frb(mirror(ReadinessReport))]
pub struct _ReadinessReportMirror {
    pub score: u8,
    pub band: ReadinessBand,
    pub contributors: Vec<ReadinessContributor>,
    pub has_checkin: bool,
}

#[frb(mirror(BodyweightTrendPoint))]
pub struct _BodyweightTrendPointMirror {
    pub date: String,
    pub weight_lbs: Option<f64>,
    pub avg7_lbs: Option<f64>,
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

/// Result of [`todays_recommendation`] or
/// [`recommendation_for_template`]: the chosen template plus
/// per-exercise recommendations.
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

/// Non-extra templates of the active split in effective rotation order:
/// IDs from `settings.rotation_order` (filtered to the active split,
/// unknown IDs and duplicates ignored) followed by any active-split
/// templates missing from it in seed `(day_order, id)` order; seed order
/// when `rotation_order` is empty.
fn effective_rotation(db: &IronDb, settings: &UserSettings) -> BridgeResult<Vec<WorkoutTemplate>> {
    let mut active: Vec<WorkoutTemplate> = db
        .list_templates()?
        .into_iter()
        .filter(|template| !template.is_extra && template.split_mode == settings.split_mode)
        .collect();
    active.sort_by(|a, b| a.day_order.cmp(&b.day_order).then_with(|| a.id.cmp(&b.id)));
    let mut rotation = Vec::with_capacity(active.len());
    for id in &settings.rotation_order {
        if let Some(index) = active.iter().position(|template| template.id == *id) {
            rotation.push(active.remove(index));
        }
    }
    rotation.extend(active);
    Ok(rotation)
}

fn next_template(
    db: &IronDb,
    settings: &UserSettings,
    sessions: &[WorkoutSession],
) -> BridgeResult<WorkoutTemplate> {
    let templates = effective_rotation(db, settings)?;
    if templates.is_empty() {
        return Err(BridgeError::invalid_input(format!(
            "no templates seeded for split mode {:?}",
            settings.split_mode
        )));
    }
    // Sessions arrive most-recently-started first (list_sessions order).
    // Match against the effective rotation, so completed extra sessions and
    // abandoned (`ended_at == None`) sessions never advance the pointer.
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

/// All completed non-deload sessions (details are most-recently-started
/// first) containing a working set for `exercise_id`, newest first.
fn history_sessions_for(details: &[SessionDetail], exercise_id: &str) -> Vec<Vec<LoggedSet>> {
    details
        .iter()
        .filter(|detail| {
            detail.session.ended_at.is_some()
                && !detail.session.is_deload
                && detail
                    .sets
                    .iter()
                    .any(|set| !set.is_warmup && set.exercise_id == exercise_id)
        })
        .map(|detail| detail.sets.clone())
        .collect()
}

fn resolve_template(
    db: &IronDb,
    settings: &UserSettings,
    sessions: &[WorkoutSession],
    template_id: &str,
) -> BridgeResult<WorkoutTemplate> {
    let template = db
        .list_templates()?
        .into_iter()
        .find(|template| template.id == template_id)
        .ok_or_else(|| BridgeError::invalid_input(format!("unknown template id {template_id}")))?;
    if template.is_extra {
        let has_existing_session = sessions
            .iter()
            .any(|session| session.template_id == template_id);
        if !settings.include_lower_body_day && !has_existing_session {
            return Err(BridgeError::invalid_input(format!(
                "extra template {template_id} is disabled: enable the Lower Body day or resume an existing session"
            )));
        }
    } else if template.split_mode != settings.split_mode {
        return Err(BridgeError::invalid_input(format!(
            "template {template_id} belongs to split mode {:?}, not active split mode {:?}",
            template.split_mode, settings.split_mode
        )));
    }
    Ok(template)
}

fn todays_recommendation_impl(
    db: &IronDb,
    express: bool,
    force_deload: bool,
    volume_trim: bool,
) -> BridgeResult<TodayWorkout> {
    let settings = db.get_settings()?;
    let sessions = db.list_sessions()?;
    let template = next_template(db, &settings, &sessions)?;
    build_recommendation(
        db,
        &settings,
        &sessions,
        template,
        express,
        force_deload,
        volume_trim,
    )
}

fn recommendation_for_template_impl(
    db: &IronDb,
    template_id: &str,
    express: bool,
    force_deload: bool,
    volume_trim: bool,
) -> BridgeResult<TodayWorkout> {
    let settings = db.get_settings()?;
    let sessions = db.list_sessions()?;
    let template = resolve_template(db, &settings, &sessions, template_id)?;
    build_recommendation(
        db,
        &settings,
        &sessions,
        template,
        express,
        force_deload,
        volume_trim,
    )
}

fn build_recommendation(
    db: &IronDb,
    settings: &UserSettings,
    sessions: &[WorkoutSession],
    template: WorkoutTemplate,
    express: bool,
    force_deload: bool,
    volume_trim: bool,
) -> BridgeResult<TodayWorkout> {
    let catalog = db.list_exercises()?;
    let details = load_all_session_details(db)?;
    // Effective deload: the scheduled suggestion OR the caller's
    // manual override (Settings "Start Deload Week").
    let is_deload_suggested = core_should_suggest_deload(sessions, settings) || force_deload;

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
        let history = history_sessions_for(&details, &planned.exercise_id);
        let mut effective_planned = planned.clone();
        if express {
            effective_planned.target_sets = planned.express_sets;
        }
        let mut recommendation = recommend_next_target(
            &exercise,
            &effective_planned,
            &history,
            is_deload_suggested,
            settings,
            Utc::now(),
        );
        // Warm-ups exist only for the first planned exercise (SPEC §3.2).
        if exercise_order != 1 {
            recommendation.warmup_sets.clear();
        }
        // Volume trim (readiness-driven): applied to the core result
        // (already express-mapped), but only when deload is not
        // effective — precedence deload > trim, and deload math has
        // already reduced the sets. Integer form of
        // max(2, floor(suggested_sets × 0.8)); badge unchanged.
        if volume_trim && !is_deload_suggested {
            let trimmed = (u16::from(recommendation.suggested_sets) * 4 / 5).max(2);
            let trimmed_u8 = u8::try_from(trimmed).unwrap_or(u8::MAX);
            recommendation.suggested_sets = trimmed_u8;
            recommendation.set_targets.truncate(usize::from(trimmed_u8));
            recommendation.rationale.push_str(" Readiness trim −20%.");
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
/// the progression engine (see module docs); `volume_trim` is the
/// caller-decided readiness trim (see module docs: applied after
/// the express set-mapping, ignored when deload is effective);
/// see also the next-template, optional-exercise, deload, history,
/// and warm-up rules.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn todays_recommendation(
    state: &AppState,
    express: bool,
    force_deload: bool,
    volume_trim: bool,
) -> BridgeResult<TodayWorkout> {
    let db = state.lock_db()?;
    todays_recommendation_impl(&db, express, force_deload, volume_trim)
}

/// Recommendation for an explicitly selected template (dashboard day
/// picker). Rejects unknown IDs, non-extra templates of a split other
/// than the active `settings.split_mode`, and extra templates unless
/// `settings.include_lower_body_day` is true or an existing session
/// already uses that template ID (see module docs). Uses the same
/// progression-history, deload, express, trim, optional-calf, and
/// warm-up-gating behavior as [`todays_recommendation`].
///
/// # Errors
///
/// Returns [`BridgeError::InvalidInput`] for an unknown, other-split, or
/// disabled extra template; other failures surface like
/// [`todays_recommendation`].
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn recommendation_for_template(
    state: &AppState,
    template_id: String,
    express: bool,
    force_deload: bool,
    volume_trim: bool,
) -> BridgeResult<TodayWorkout> {
    let db = state.lock_db()?;
    recommendation_for_template_impl(&db, &template_id, express, force_deload, volume_trim)
}

/// Stored check-in for `date`, with the mismatch guard: a check-in
/// whose own `date` field differs from the requested date is treated
/// as absent (defensive — the DB lookup is already keyed by date,
/// but scoring must never credit another day's check-in; Task 1
/// review minor).
fn checkin_for_date(db: &IronDb, date: &str) -> BridgeResult<Option<DayCheckin>> {
    Ok(db.get_checkin(date)?.filter(|checkin| checkin.date == date))
}

// ---------------------------------------------------------------------
// Fitness-tracker API (check-ins, bodyweight, measurements,
// readiness, streak) — SPEC §Bridge API. Validation (ranges, date
// format, future dates) is enforced in iron_core's DB layer and
// surfaces as BridgeError::Db.
// ---------------------------------------------------------------------

/// Insert-or-replace the morning check-in for `checkin.date`.
/// `today` is the caller's local `YYYY-MM-DD`; future-dated and
/// out-of-range check-ins are rejected by core.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn log_checkin(state: &AppState, checkin: DayCheckin, today: String) -> BridgeResult<()> {
    Ok(state.lock_db()?.upsert_checkin(&checkin, &today)?)
}

/// The stored check-in for local date `date` (`YYYY-MM-DD`), or
/// `None` when no check-in was logged for it.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn get_checkin(state: &AppState, date: String) -> BridgeResult<Option<DayCheckin>> {
    Ok(state.lock_db()?.get_checkin(&date)?)
}

/// All check-ins in the inclusive range `from_date..=to_date`
/// (`YYYY-MM-DD`), oldest first. Feeds the recent list and the
/// readiness history chart without one call per day.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn list_checkins(
    state: &AppState,
    from_date: String,
    to_date: String,
) -> BridgeResult<Vec<DayCheckin>> {
    Ok(state.lock_db()?.list_checkins(&from_date, &to_date)?)
}

/// Log (upsert) one day's bodyweight in canonical lbs for local
/// date `date` (`YYYY-MM-DD`); `today` bounds future dates. Core
/// mirrors the latest-by-date weight into `UserSettings` in the
/// same transaction. Returns the stored log.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn log_bodyweight(
    state: &AppState,
    date: String,
    weight_lbs: f64,
    today: String,
) -> BridgeResult<BodyweightLog> {
    Ok(state.lock_db()?.log_bodyweight(&date, weight_lbs, &today)?)
}

/// Bodyweight trend series: one [`BodyweightTrendPoint`] per
/// calendar day from the earliest to the latest stored log (raw
/// weight that day plus the trailing 7-day average, carried
/// forward over gaps by core). Empty when nothing is logged.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn list_bodyweight(state: &AppState) -> BridgeResult<Vec<BodyweightTrendPoint>> {
    let db = state.lock_db()?;
    let logs = db.list_bodyweight()?;
    match (logs.first(), logs.last()) {
        (Some(first), Some(last)) => Ok(core_bodyweight_trend(&logs, &first.date, &last.date)),
        _ => Ok(Vec::new()),
    }
}

/// Insert-or-replace one body measurement, keyed by
/// `(date, site)` (a same-day correction replaces the value).
/// `value_cm` is canonical centimetres.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn upsert_measurement(state: &AppState, measurement: Measurement) -> BridgeResult<()> {
    Ok(state.lock_db()?.upsert_measurement(&measurement)?)
}

/// All measurements, ordered by date then site.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
pub fn list_measurements(state: &AppState) -> BridgeResult<Vec<Measurement>> {
    Ok(state.lock_db()?.list_measurements()?)
}

/// Readiness report for local date `date` (`YYYY-MM-DD`) as of the
/// caller-supplied instant `as_of` (now for today; end-of-local-day
/// for historic dates). Uses the stored check-in for `date`
/// (mismatch-guarded — see `checkin_for_date`), the stored sessions,
/// and the current settings.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState`
/// lock, or the underlying `iron_core` operation failed).
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn compute_readiness(
    state: &AppState,
    date: String,
    as_of: DateTime<Utc>,
) -> BridgeResult<ReadinessReport> {
    let db = state.lock_db()?;
    let settings = db.get_settings()?;
    let sessions = db.list_sessions()?;
    let checkin = checkin_for_date(&db, &date)?;
    Ok(core_compute_readiness(
        checkin.as_ref(),
        &sessions,
        &settings,
        &date,
        as_of,
    ))
}

/// Forgiving tracker streak over Dart-derived active local dates
/// (`YYYY-MM-DD` strings: check-in dates plus finished sessions'
/// local end dates) as of `today`. Pure core scoring — no DB access,
/// so `state` is unused and kept for the uniform FRB signature; the
/// result type is the shared [`BridgeResult`] and never errors.
///
/// # Errors
///
/// Never errors in practice: pure scoring has no failure path (an
/// unparseable `today` scores 0). The [`BridgeResult`] wrapper exists
/// only for the uniform FRB entry-point signature.
// FRB entry point: generated glue passes owned values, so
// taking references would break the generated bindings.
#[allow(clippy::needless_pass_by_value)]
pub fn tracker_streak(
    state: &AppState,
    active_dates: Vec<String>,
    today: String,
) -> BridgeResult<u32> {
    let _ = state;
    let active: BTreeSet<String> = active_dates.into_iter().collect();
    Ok(core_compute_streak(&active, &today))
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
pub fn log_set(state: &AppState, mut set: LoggedSet) -> BridgeResult<LoggedSet> {
    let db = state.lock_db()?;
    let detail = db.load_session(&set.session_id)?;
    let prior_working: Vec<LoggedSet> = detail
        .sets
        .into_iter()
        .filter(|s| {
            s.exercise_id == set.exercise_id && !s.is_warmup && s.set_type == SetType::Working
        })
        .collect();
    auto_classify_set(&mut set, &prior_working);
    db.log_set(&set)?;
    Ok(set)
}

/// Edit one logged set's segments, added weight, set type, and RIR.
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
    rep_segments: Vec<RepSegment>,
    added_weight_lbs: Option<f64>,
    set_type: SetType,
    rir: u8,
) -> BridgeResult<LoggedSet> {
    Ok(state.lock_db()?.update_set_segments(
        &set_id,
        &rep_segments,
        added_weight_lbs,
        set_type,
        rir,
    )?)
}

/// Compute a fresh [`NextTargetRecommendation`] for a specific exercise
/// (e.g., when swapping an exercise mid-workout) using its own history.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState` lock,
/// unknown exercise, or underlying `iron_core` failure).
#[allow(clippy::needless_pass_by_value)]
pub fn recommendation_for_exercise(
    state: &AppState,
    exercise_id: String,
    exercise_order: u32,
    express: bool,
    force_deload: bool,
    volume_trim: bool,
) -> BridgeResult<NextTargetRecommendation> {
    let db = state.lock_db()?;
    let settings = db.get_settings()?;
    let catalog = db.list_exercises()?;
    let sessions = db.list_sessions()?;
    let details = load_all_session_details(&db)?;
    let is_deload_suggested = core_should_suggest_deload(&sessions, &settings) || force_deload;
    let template = next_template(&db, &settings, &sessions)?;

    let exercise = catalog
        .iter()
        .find(|e| e.id == exercise_id)
        .cloned()
        .ok_or_else(|| {
            BridgeError::invalid_input(format!("exercise {exercise_id} is not in the catalog"))
        })?;

    let planned = template
        .planned
        .iter()
        .find(|p| p.exercise_id == exercise_id)
        .cloned()
        .unwrap_or_else(|| PlannedExercise {
            exercise_id: exercise.id.clone(),
            target_sets: 3,
            express_sets: 2,
            rep_min: 8,
            rep_max: 12,
            rest_seconds: 90,
            target_rir: 2,
            is_optional: false,
        });

    let mut effective_planned = planned;
    if express {
        effective_planned.target_sets = effective_planned.express_sets;
    }
    let history = history_sessions_for(&details, &exercise_id);
    let mut recommendation = recommend_next_target(
        &exercise,
        &effective_planned,
        &history,
        is_deload_suggested,
        &settings,
        Utc::now(),
    );
    if exercise_order != 1 {
        recommendation.warmup_sets.clear();
    }
    if volume_trim && !is_deload_suggested {
        let trimmed = (u16::from(recommendation.suggested_sets) * 4 / 5).max(2);
        let trimmed_u8 = u8::try_from(trimmed).unwrap_or(u8::MAX);
        recommendation.suggested_sets = trimmed_u8;
        recommendation.set_targets.truncate(usize::from(trimmed_u8));
        recommendation.rationale.push_str(" Readiness trim −20%.");
    }
    Ok(recommendation)
}

/// Adapt the next set's target weight/reps/rest based on the just-logged set.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState` lock,
/// unknown exercise, or underlying `iron_core` failure).
#[allow(clippy::needless_pass_by_value)]
pub fn adapt_next_set(
    state: &AppState,
    exercise_id: String,
    next_target: SetTarget,
    logged_set: LoggedSet,
) -> BridgeResult<NextSetAdjustment> {
    let db = state.lock_db()?;
    let settings = db.get_settings()?;
    let catalog = db.list_exercises()?;
    let exercise = catalog
        .iter()
        .find(|e| e.id == exercise_id)
        .cloned()
        .ok_or_else(|| {
            BridgeError::invalid_input(format!("exercise {exercise_id} is not in the catalog"))
        })?;
    Ok(core_adapt_next_set(
        &exercise,
        &next_target,
        &logged_set,
        &settings,
    ))
}

/// Compute the current training-week and deload-rotation state.
///
/// # Errors
///
/// Returns a [`BridgeError`] on failure (a poisoned `AppState` lock or
/// underlying `iron_core` failure).
pub fn training_week_state(state: &AppState) -> BridgeResult<TrainingWeekState> {
    let db = state.lock_db()?;
    let settings = db.get_settings()?;
    let sessions = db.list_sessions()?;
    Ok(core_training_week_state(&sessions, &settings))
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
