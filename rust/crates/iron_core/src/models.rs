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
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum RecoveryZone {
    Fatigued,
    Recovering,
    Ready,
} // <24h, 24-48h, >=48h

#[derive(Debug, Clone, Serialize, Deserialize)]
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
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExerciseDefinition {
    pub id: String,
    pub name: String,
    pub uses_powerbells: bool,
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
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NextTargetRecommendation {
    pub suggested_weight_lbs: f64,
    pub suggested_reps: u16,
    pub suggested_sets: u8,
    pub badge: Option<String>, // e.g., "LEVEL UP DIAL", "DELOAD", "CEILING TEMPO"
    pub rationale: String,
    pub warmup_sets: Vec<(f64, u16)>, // (snapped_weight_lbs, reps) for Exercise 1
}
