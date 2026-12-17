pub mod analytics;
pub mod db;
pub mod dial;
pub mod models;
pub mod portability;
pub mod progression;
pub mod recovery;
pub mod seed;
pub mod tracker;

pub use analytics::{
    best_estimated_1rm, estimate_1rm, session_tonnage, total_hold_seconds, weekly_muscle_sets,
    weekly_muscle_sets_from_sets,
};
pub use db::{IronDb, IronDbError, IronDbResult, SessionDetail};
pub use dial::{lbs_to_display_kg, sanitize_increments, snap_to_dial, step_dial};
pub use models::{
    BenchAngle, BodyweightLog, BodyweightTrendPoint, DayCheckin, DipBarHeight, ExerciseDefinition,
    KneeLoad, LoadType, LoggedSet, Measurement, MeasurementSite, MuscleGroup, NextSetAdjustment,
    NextTargetRecommendation, PlannedExercise, ReadinessBand, ReadinessContributor,
    ReadinessReport, RecoveryZone, RepSegment, SetTarget, SetType, SplitMode, UserSettings,
    WeightUnit, WorkoutSession, WorkoutTemplate, DEFAULT_POWERBELL_INCREMENTS_LBS,
    DIP_BAR_MAX_LOAD_LBS,
};
pub use portability::{
    export_backup, export_csv, import_backup, PortabilityError, PortabilityResult,
    BACKUP_SCHEMA_VERSION, CSV_HEADER,
};
pub use progression::{
    adapt_next_set, auto_classify_set, recommend_next_target, should_suggest_deload,
    training_week_state, warmup_sets_for, TrainingWeekState,
};
pub use recovery::{compute_muscle_recovery, compute_muscle_recovery_from_sets, ALL_MUSCLE_GROUPS};
pub use seed::{all_exercises, cooldown_checklist, templates, warmup_checklist};
pub use tracker::{bodyweight_trend, compute_readiness, compute_streak};
