use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

pub const DEFAULT_POWERBELL_INCREMENTS_LBS: [f64; 15] = [
    5.0, 7.5, 10.0, 12.5, 15.0, 17.5, 20.0, 22.5, 25.0, 30.0, 35.0, 40.0, 45.0, 50.0, 52.5,
];

pub const DIP_BAR_MAX_LOAD_LBS: f64 = 286.6; // 130 kg Decathlon TS100 limit

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum WeightUnit {
    Lbs,
    Kg,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum SplitMode {
    FourDay,
    ThreeDay,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum KneeLoad {
    None,
} // Compile-time safety guarantee for v1 catalog

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BenchAngle {
    None,
    Flat0,
    Incline30,
    Incline45,
    Upright85,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum DipBarHeight {
    None,
    Low79Cm,
    Mid86Cm,
    High93Cm,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum LoadType {
    DumbbellPerHand,
    SingleDumbbell,
    Bodyweight,
    IsometricSeconds,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum MuscleGroup {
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

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum RecoveryZone {
    Fatigued,
    Recovering,
    Ready,
} // <24h, 24-48h, >=48h

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
// Resilient deserialization (decision, pinned by db tests): the settings are
// stored as a single JSON blob in SQLite, so a blob written by an older build
// that lacks newer fields must still load. Container-level `default` fills
// any missing field from `UserSettings::default()` instead of failing.
#[serde(default)]
// User toggles and persisted regimen preferences, stored by name in the
// settings JSON blob (and mirrored to Dart by FRB); grouping booleans into
// enums/bitflags would break stored-blob compatibility for no behavior gain.
#[allow(clippy::struct_excessive_bools)]
pub struct UserSettings {
    pub unit: WeightUnit,
    pub bodyweight_lbs: f64,
    pub split_mode: SplitMode,
    pub express_mode_default: bool,
    pub include_optional_calves: bool, // default: false
    pub deload_frequency_weeks: u8,    // default: 6
    pub haptics_enabled: bool,         // default: true
    pub sound_enabled: bool,           // default: true
    pub rest_compound_sec: u16,        // default: 105
    pub rest_isolation_sec: u16,       // default: 60
    pub dial_increments_lbs: Vec<f64>, // default: DEFAULT_POWERBELL_INCREMENTS_LBS
    pub sleep_target_minutes: u16,     // default: 450
    /// Canonical preference order of non-extra rotation template IDs;
    /// empty means seed order.
    pub rotation_order: Vec<String>, // default: []
    /// Opt-in Lower Body (Knee-Safe) extra day selectable from the
    /// dashboard picker; never part of the automatic rotation.
    pub include_lower_body_day: bool, // default: false
}

impl Default for UserSettings {
    fn default() -> Self {
        Self {
            unit: WeightUnit::Lbs,
            bodyweight_lbs: 0.0,
            split_mode: SplitMode::FourDay,
            express_mode_default: false,
            include_optional_calves: false,
            deload_frequency_weeks: 6,
            haptics_enabled: true,
            sound_enabled: true,
            rest_compound_sec: 105,
            rest_isolation_sec: 60,
            dial_increments_lbs: DEFAULT_POWERBELL_INCREMENTS_LBS.to_vec(),
            sleep_target_minutes: 450,
            rotation_order: Vec::new(),
            include_lower_body_day: false,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExerciseDefinition {
    pub id: String,
    pub name: String,
    pub uses_powerbells: bool,
    /// Multi-joint compound lift (presses, rows, dips, inverted rows,
    /// pullover, push-ups): drives the 15-lb first-session starter weight
    /// in the progression engine (10 lb for isolations). `#[serde(default)]`
    /// so catalog blobs persisted before this field existed still load,
    /// as isolations (the conservative starter).
    #[serde(default)]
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

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PlannedExercise {
    pub exercise_id: String,
    pub target_sets: u8,
    pub express_sets: u8,
    pub rep_min: u16, // or seconds_min for IsometricSeconds
    pub rep_max: u16, // or seconds_max for IsometricSeconds
    pub target_rir: u8,
    pub rest_seconds: u16,
    pub is_optional: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WorkoutTemplate {
    pub id: String,
    pub split_mode: SplitMode,
    pub day_order: u8,
    pub title: String,
    pub planned: Vec<PlannedExercise>,
    /// Opt-in extra template (e.g. Lower Body (Knee-Safe)): never part of
    /// the automatic rotation or split-derived day list. `#[serde(default)]`
    /// so template blobs persisted before this field existed load as false.
    #[serde(default)]
    pub is_extra: bool,
}

/// A single workout session (SPEC §5.2 `workout_sessions` row).
/// Timestamps are UTC; in SQLite they are stored as RFC 3339 text.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WorkoutSession {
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

/// Classification of a logged set.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SetType {
    Warmup,
    #[default]
    Working,
    DropSet,
}

/// One intra-set rep cluster (supports rest-pause breaks and mid-set weight drops).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RepSegment {
    pub weight_lbs: f64,
    #[serde(default)]
    pub added_weight_lbs: Option<f64>,
    pub reps: u32,
    #[serde(default)]
    pub failed_reps: u32,
    #[serde(default)]
    pub break_after_sec: Option<u32>,
}

/// One logged set within a session (SPEC §5.2 `logged_sets` row).
/// `swapped_from_id` is `Some(original)` when a swap replaced the planned
/// exercise; `rir` is a non-negative integer (typically 0–4).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LoggedSet {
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
    #[serde(default)]
    pub set_type: SetType,
    #[serde(default)]
    pub added_weight_lbs: Option<f64>,
    #[serde(default)]
    pub rest_before_sec: Option<u32>,
    #[serde(default)]
    pub set_duration_sec: Option<u32>,
    #[serde(default)]
    pub rep_segments: Vec<RepSegment>,
}

impl LoggedSet {
    /// Returns `rep_segments` if non-empty, or synthesizes a single unbroken
    /// segment from the legacy `weight_lbs`, `added_weight_lbs`, and `reps` fields.
    #[must_use]
    pub fn effective_segments(&self) -> Vec<RepSegment> {
        if self.rep_segments.is_empty() {
            vec![RepSegment {
                weight_lbs: self.weight_lbs,
                added_weight_lbs: self.added_weight_lbs,
                reps: self.reps,
                failed_reps: 0,
                break_after_sec: None,
            }]
        } else {
            self.rep_segments.clone()
        }
    }

    /// Returns a normalized copy of `self`:
    /// - Legacy `is_warmup: true` with default `SetType::Working` becomes `SetType::Warmup`.
    /// - `is_warmup` is synced to `set_type == SetType::Warmup`.
    /// - When `rep_segments` is non-empty, `reps` is the sum of segment reps and
    ///   `weight_lbs` is `rep_segments[0].weight_lbs`.
    #[must_use]
    pub fn normalized(&self) -> Self {
        let mut out = self.clone();
        if out.is_warmup && out.set_type == SetType::Working {
            out.set_type = SetType::Warmup;
        }
        out.is_warmup = out.set_type == SetType::Warmup;
        if !out.rep_segments.is_empty() {
            out.reps = out.rep_segments.iter().map(|s| s.reps).sum();
            out.weight_lbs = out.rep_segments[0].weight_lbs;
        }
        out
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
/// Body-measurement sites; stored as the lowercase serde strings
/// (`chest`, `arm`, ...), matching the `measurements.site` values.
#[serde(rename_all = "lowercase")]
pub enum MeasurementSite {
    Chest,
    Arm,
    Waist,
    Hip,
    Thigh,
    Calf,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum ReadinessBand {
    Train,
    Trimmed,
    Deload,
}

/// One day's morning check-in, keyed by local calendar date
/// (`YYYY-MM-DD`, supplied by the client). Ranges are validated in
/// the DB layer: sleep quality / morning fatigue 1–5, soreness /
/// joint pain 0–3.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DayCheckin {
    pub date: String,
    pub sleep_minutes: u16,
    pub sleep_quality: u8,
    pub soreness: u8,
    pub joint_pain: u8,
    pub morning_fatigue: u8,
    pub notes: Option<String>,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BodyweightLog {
    pub date: String,
    pub weight_lbs: f64,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Measurement {
    pub date: String,
    pub site: MeasurementSite,
    pub value_cm: f64,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ReadinessContributor {
    pub name: String,
    pub penalty: i32,
    pub detail: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ReadinessReport {
    pub score: u8,
    pub band: ReadinessBand,
    pub contributors: Vec<ReadinessContributor>,
    pub has_checkin: bool,
}

/// One calendar day of the bodyweight trend series: the raw log that
/// day (if any) and the trailing 7-day average (carried forward over
/// gaps once a first log exists).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BodyweightTrendPoint {
    pub date: String,
    pub weight_lbs: Option<f64>,
    pub avg7_lbs: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SetTarget {
    pub set_number: u8,
    pub weight_lbs: f64,
    #[serde(default)]
    pub added_weight_lbs: Option<f64>,
    pub rep_min: u16,
    pub rep_max: u16,
    pub target_reps: u16,
    pub target_rir: u8,
    pub rest_seconds: u32,
    pub tempo: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct NextSetAdjustment {
    pub suggested_weight_lbs: f64,
    #[serde(default)]
    pub suggested_added_weight_lbs: Option<f64>,
    pub suggested_reps: u16,
    pub suggested_rest_sec: u32,
    pub advice: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NextTargetRecommendation {
    pub suggested_weight_lbs: f64,
    pub suggested_reps: u16,
    pub suggested_sets: u8,
    pub badge: Option<String>, // e.g., "LEVEL UP DIAL", "DELOAD", "CEILING TEMPO"
    pub rationale: String,
    pub warmup_sets: Vec<(f64, u16)>, // (snapped_weight_lbs, reps) for Exercise 1
    #[serde(default)]
    pub suggested_added_weight_lbs: Option<f64>,
    #[serde(default)]
    pub advice: String,
    #[serde(default)]
    pub set_targets: Vec<SetTarget>,
}
