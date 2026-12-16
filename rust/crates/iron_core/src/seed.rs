use crate::models::{
    BenchAngle, DipBarHeight, ExerciseDefinition, KneeLoad, LoadType, MuscleGroup, PlannedExercise,
    SplitMode, WorkoutTemplate,
};

/// SPEC §3.1 prescribes RIR 1–2 for all working sets; the singular
/// `PlannedExercise.target_rir` field pins the lower bound of that range.
const TARGET_RIR: u8 = 1;

/// Explicit compound (multi-joint) classification of the seeded catalog:
/// presses, rows, dips, inverted rows, the pullover, and push-ups.
/// Everything else (raises, curls, extensions, flyes, shrugs, leg/L-sit
/// holds, calf raise, dead bug) is an isolation. This drives the
/// first-session starter weight in the progression engine (15 lb
/// compounds, 10 lb isolations; SPEC §5.3.2).
const COMPOUND_EXERCISE_IDS: &[&str] = &[
    "flat_db_press",
    "incline_db_press",
    "seated_db_ohp",
    "seated_arnold_press",
    "floor_press_db",
    "cs_db_row_neutral",
    "cs_db_row_wide",
    "inv_row_overhand",
    "inv_row_underhand",
    "chest_dips",
    "upright_tricep_dips",
    "bench_dips_supported",
    "flat_db_pullover",
    "incline_bar_pushup",
];

/// Shared safety cue appended to every knee-safe lower-body exercise.
const STOP_PAIN_CUE: &str =
    "Stop for sharp pain, swelling, locking, giving way, or worsening next-day pain.";

#[allow(clippy::too_many_arguments)]
fn def(
    id: &str,
    name: &str,
    uses_powerbells: bool,
    bench_angle: BenchAngle,
    dip_bar_height: DipBarHeight,
    load_type: LoadType,
    primary_muscles: Vec<MuscleGroup>,
    secondary_muscles: Vec<MuscleGroup>,
    tempo: &str,
    form_cue: &str,
    swap_group_id: &str,
) -> ExerciseDefinition {
    ExerciseDefinition {
        id: id.to_string(),
        name: name.to_string(),
        uses_powerbells,
        is_compound: COMPOUND_EXERCISE_IDS.contains(&id),
        bench_angle,
        dip_bar_height,
        knee_load: KneeLoad::None,
        load_type,
        primary_muscles,
        secondary_muscles,
        tempo: tempo.to_string(),
        form_cues: vec![form_cue.to_string()],
        swap_group_id: swap_group_id.to_string(),
        svg_pose_key: id.to_string(),
    }
}

/// Knee-safe lower-body definition: the primary cue plus the stop-pain cue.
#[allow(clippy::too_many_arguments)]
fn knee_safe_def(
    id: &str,
    name: &str,
    uses_powerbells: bool,
    bench_angle: BenchAngle,
    dip_bar_height: DipBarHeight,
    load_type: LoadType,
    primary_muscles: Vec<MuscleGroup>,
    secondary_muscles: Vec<MuscleGroup>,
    tempo: &str,
    form_cue: &str,
    swap_group_id: &str,
) -> ExerciseDefinition {
    let mut exercise = def(
        id,
        name,
        uses_powerbells,
        bench_angle,
        dip_bar_height,
        load_type,
        primary_muscles,
        secondary_muscles,
        tempo,
        form_cue,
        swap_group_id,
    );
    exercise.form_cues.push(STOP_PAIN_CUE.to_string());
    exercise
}

fn planned(
    exercise_id: &str,
    target_sets: u8,
    express_sets: u8,
    rep_min: u16,
    rep_max: u16,
    rest_seconds: u16,
    is_optional: bool,
) -> PlannedExercise {
    planned_with_rir(
        exercise_id,
        target_sets,
        express_sets,
        rep_min,
        rep_max,
        TARGET_RIR,
        rest_seconds,
        is_optional,
    )
}

#[allow(clippy::too_many_arguments)]
fn planned_with_rir(
    exercise_id: &str,
    target_sets: u8,
    express_sets: u8,
    rep_min: u16,
    rep_max: u16,
    target_rir: u8,
    rest_seconds: u16,
    is_optional: bool,
) -> PlannedExercise {
    PlannedExercise {
        exercise_id: exercise_id.to_string(),
        target_sets,
        express_sets,
        rep_min,
        rep_max,
        target_rir,
        rest_seconds,
        is_optional,
    }
}

/// The full seeded catalog: the 23 programmed exercises from the SPEC §3.3
/// day tables (22 non-optional plus the optional `seated_db_calf_raise`),
/// followed by the 5 swap-pool exercises and the 5 exercise rows for the
/// opt-in Lower Body (Knee-Safe) extra template (33 total). Every entry is
/// knee-safe (`KneeLoad::None`).
#[must_use]
pub fn all_exercises() -> Vec<ExerciseDefinition> {
    use BenchAngle::{Flat0, Incline30, Incline45, Upright85};
    use DipBarHeight::{High93Cm, Low79Cm, Mid86Cm};
    use LoadType::{Bodyweight, DumbbellPerHand, IsometricSeconds, SingleDumbbell};
    use MuscleGroup::{
        Biceps, Calves, ChestLower, ChestMid, ChestUpper, Core, Forearms, FrontDelts, Glutes,
        Hamstrings, Lats, Quads, RearDelts, SideDelts, Traps, Triceps, UpperBack,
    };
    vec![
        // Day 1 — push_a
        def("flat_db_press", "Flat Dumbbell Bench Press", true, Flat0, DipBarHeight::None, DumbbellPerHand, vec![ChestMid], vec![FrontDelts, Triceps], "3-1-1-0", "Feet flat and relaxed; zero leg drive.", "horiz_push"),
        def("chest_dips", "Chest Dips (Forward Lean)", false, BenchAngle::None, High93Cm, Bodyweight, vec![ChestLower], vec![Triceps, FrontDelts], "3-1-1-0", "Cross ankles loosely behind; do not kick legs to assist.", "dip_push"),
        def("seated_db_ohp", "Seated Dumbbell Overhead Press", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![FrontDelts], vec![SideDelts, Triceps], "2-0-1-0", "Press back firmly into upright pad; keep knees neutral.", "vert_push"),
        def("seated_lat_raise", "Seated Lateral Raises", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![SideDelts], vec![Traps], "2-1-1-0", "Stay seated upright; zero hip/knee momentum.", "lat_delt"),
        def("flat_db_skullcrusher", "Flat DB Skull Crushers", true, Flat0, DipBarHeight::None, DumbbellPerHand, vec![Triceps], vec![], "3-0-1-0", "Feet flat and passive; pivot strictly at elbows.", "tri_iso"),
        // Day 2 — pull_a
        def("cs_db_row_neutral", "Chest-Supported DB Row (Neutral)", true, Incline30, DipBarHeight::None, DumbbellPerHand, vec![Lats, UpperBack], vec![Biceps, RearDelts], "2-1-1-0", "Chest glued to 30° pad; shins/feet rest lightly behind.", "horiz_pull"),
        def("inv_row_overhand", "Inverted Bodyweight Row (Overhand)", false, BenchAngle::None, Mid86Cm, Bodyweight, vec![UpperBack, Lats], vec![RearDelts, Biceps], "2-1-1-0", "Legs straight, heels planted, soft micro-bend; swap to CS DB Row if knees feel tension.", "bw_pull"),
        def("flat_db_pullover", "Flat Bench DB Pullover", true, Flat0, DipBarHeight::None, SingleDumbbell, vec![Lats], vec![ChestMid, Core], "3-1-1-0", "Lie lengthwise on bench; feet flat and relaxed.", "lat_iso"),
        def("cs_rear_delt_fly", "Chest-Supported Rear Delt Flyes", true, Incline30, DipBarHeight::None, DumbbellPerHand, vec![RearDelts], vec![UpperBack], "2-1-1-0", "Prone on 30° bench; sweep elbows wide with light weight.", "rear_delt"),
        def("incline_db_curl", "Incline Dumbbell Bicep Curls", true, Incline45, DipBarHeight::None, DumbbellPerHand, vec![Biceps], vec![Forearms], "3-0-1-0", "Full back support at 45°; arms hang straight down.", "bi_iso"),
        def("dip_bar_leg_raise", "Parallel Bar Knee / Leg Raises", false, BenchAngle::None, High93Cm, Bodyweight, vec![Core], vec![], "2-1-1-0", "Suspended off floor; curl pelvis upward slowly without swinging.", "core_dyn"),
        // Day 4 — push_b
        def("incline_db_press", "Incline Dumbbell Bench Press", true, Incline30, DipBarHeight::None, DumbbellPerHand, vec![ChestUpper], vec![FrontDelts, Triceps], "3-1-1-0", "Lock upper back into 30° pad; feet relaxed on floor.", "horiz_push"),
        def("upright_tricep_dips", "Upright Triceps Dips", false, BenchAngle::None, High93Cm, Bodyweight, vec![Triceps], vec![ChestLower, FrontDelts], "3-0-1-0", "Keep torso vertical, elbows tucked; legs suspended.", "dip_push"),
        def("flat_db_fly", "Flat Dumbbell Chest Flyes", true, Flat0, DipBarHeight::None, DumbbellPerHand, vec![ChestMid], vec![FrontDelts], "3-1-1-0", "Soft elbow bend; passive lower body on flat bench.", "chest_iso"),
        def("seated_arnold_press", "Seated Arnold Press", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![FrontDelts, SideDelts], vec![Triceps], "2-0-1-0", "Rotate palms smoothly from chin to overhead; seated upright.", "vert_push"),
        def("incline_bar_pushup", "Incline Push-Ups (Hands on Bar)", false, BenchAngle::None, Low79Cm, Bodyweight, vec![ChestMid], vec![Core, Triceps], "2-0-1-0", "Rigid plank from toes; keep knees unlocked (micro-bend), zero knee flexion.", "bw_push"),
        def("seated_oh_tri_ext", "Seated Overhead DB Triceps Ext.", true, Upright85, DipBarHeight::None, SingleDumbbell, vec![Triceps], vec![], "2-1-1-0", "Cup single PowerBell overhead; keep torso braced against pad.", "tri_iso"),
        // Day 5 — pull_b
        def("cs_db_row_wide", "Chest-Supported Wide-Grip DB Row", true, Incline30, DipBarHeight::None, DumbbellPerHand, vec![UpperBack, RearDelts], vec![Traps, Biceps], "2-1-1-0", "Pull elbows 45–60° wide; chest anchored to 30° bench.", "horiz_pull"),
        def("inv_row_underhand", "Inverted Bodyweight Row (Underhand)", false, BenchAngle::None, Mid86Cm, Bodyweight, vec![Lats, Biceps], vec![UpperBack], "2-1-1-0", "Supinated grip; straight legs with soft micro-bend on heels.", "bw_pull"),
        def("seated_db_shrug", "Seated Dumbbell Shrugs", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![Traps], vec![Forearms], "2-2-1-0", "Seated on edge of bench; 2-second peak squeeze at top.", "trap_iso"),
        def("seated_hammer_curl", "Seated Dumbbell Hammer Curls", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![Biceps, Forearms], vec![], "2-1-1-0", "Neutral palms throughout; zero torso swing.", "bi_iso"),
        def("dip_bar_lsit_hold", "Dip Bar L-Sit / Tuck Hold", false, BenchAngle::None, High93Cm, IsometricSeconds, vec![Core], vec![Triceps], "Isometric", "Depress shoulders hard; hold tucked knees or straight legs suspended.", "core_iso"),
        def("seated_db_calf_raise", "Seated DB Calf Raise", true, Flat0, DipBarHeight::None, DumbbellPerHand, vec![Calves], vec![], "2-2-1-0", "Place dumbbells on mid-thigh (never on kneecaps); zero knee angle change.", "calf_iso"),
        // Built-in swap pool (not programmed in any template).
        def("floor_press_db", "Dumbbell Floor Press", true, BenchAngle::None, DipBarHeight::None, DumbbellPerHand, vec![ChestMid], vec![FrontDelts, Triceps], "3-1-1-0", "Floor-supported press; feet flat and passive, zero leg drive.", "horiz_push"),
        def("bench_dips_supported", "Supported Bench Dips", false, BenchAngle::None, Low79Cm, Bodyweight, vec![Triceps], vec![ChestLower, FrontDelts], "2-1-1-0", "Feet supported lightly on the floor; lower under control with elbows tracking back.", "dip_push"),
        def("cs_incline_curl_spider", "Chest-Supported Incline Spider Curl", true, Incline30, DipBarHeight::None, DumbbellPerHand, vec![Biceps], vec![Forearms], "3-0-1-0", "Prone on the 30° bench; arms hang straight down, strict curl with no torso swing.", "bi_iso"),
        def("seated_front_raise", "Seated Front Raise", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![FrontDelts], vec![SideDelts], "2-1-1-0", "Seated upright against the pad; raise to shoulder height with soft elbows and zero momentum.", "vert_push"),
        def("dead_bug_bench", "Dead Bug (Bench)", false, Flat0, DipBarHeight::None, Bodyweight, vec![Core], vec![], "2-1-1-0", "Supine on the flat bench; press your lower back down and extend opposite arm and leg slowly without swinging.", "core_dyn"),
        // Lower Body (Knee-Safe) extra template exercises.
        knee_safe_def("standing_hip_extension", "Standing Straight-Leg Hip Extension", true, BenchAngle::None, DipBarHeight::None, SingleDumbbell, vec![Glutes], vec![Hamstrings], "2-1-1-0", "Knee stays straight, move at the hip not the low back, squeeze glute without arching.", "hip_extension"),
        knee_safe_def("side_lying_hip_abduction", "Side-Lying Straight-Knee Hip Abduction", true, BenchAngle::None, DipBarHeight::None, SingleDumbbell, vec![Glutes], vec![], "2-1-1-0", "Working knee straight, pelvis stacked, no trunk lean/rolling back.", "hip_abduction"),
        knee_safe_def("straight_leg_raise", "Straight-Leg Raise", false, Flat0, DipBarHeight::None, Bodyweight, vec![Quads], vec![Core], "2-1-1-0", "Knee locked straight, lift from hip, slow lower, keep lower back neutral.", "quad_activation"),
        knee_safe_def("quad_set", "Quad Set (Isometric)", false, BenchAngle::None, DipBarHeight::None, IsometricSeconds, vec![Quads], vec![], "Isometric", "Press knee down toward surface, hold 5–10s at submaximal effort, knee fully straight, no breath-hold.", "quad_activation"),
        knee_safe_def("standing_calf_raise", "Standing Straight-Knee Calf Raise", true, BenchAngle::None, DipBarHeight::None, DumbbellPerHand, vec![Calves], vec![], "2-1-1-0", "Knees straight (micro-bend only), rise onto balls of feet, brief top squeeze, no bouncing.", "standing_calf_iso"),
    ]
}

fn push_a_planned() -> Vec<PlannedExercise> {
    vec![
        planned("flat_db_press", 4, 3, 8, 10, 120, false),
        planned("chest_dips", 3, 2, 8, 12, 90, false),
        planned("seated_db_ohp", 3, 2, 8, 12, 90, false),
        planned("seated_lat_raise", 3, 2, 12, 15, 60, false),
        planned("flat_db_skullcrusher", 3, 2, 10, 15, 60, false),
    ]
}

fn pull_a_planned() -> Vec<PlannedExercise> {
    vec![
        planned("cs_db_row_neutral", 4, 3, 8, 12, 90, false),
        planned("inv_row_overhand", 3, 2, 8, 12, 90, false),
        planned("flat_db_pullover", 3, 2, 10, 12, 75, false),
        planned("cs_rear_delt_fly", 3, 2, 12, 15, 60, false),
        planned("incline_db_curl", 3, 2, 10, 12, 60, false),
        planned("dip_bar_leg_raise", 3, 2, 10, 15, 60, false),
    ]
}

fn push_b_planned() -> Vec<PlannedExercise> {
    vec![
        planned("incline_db_press", 4, 3, 8, 12, 120, false),
        planned("upright_tricep_dips", 3, 2, 8, 12, 90, false),
        planned("flat_db_fly", 3, 2, 10, 15, 75, false),
        planned("seated_arnold_press", 3, 2, 10, 12, 90, false),
        planned("incline_bar_pushup", 2, 2, 10, 20, 60, false),
        planned("seated_oh_tri_ext", 3, 2, 10, 15, 60, false),
    ]
}

fn pull_b_planned() -> Vec<PlannedExercise> {
    vec![
        planned("cs_db_row_wide", 4, 3, 10, 12, 90, false),
        planned("inv_row_underhand", 3, 2, 8, 12, 90, false),
        planned("seated_db_shrug", 3, 2, 12, 15, 60, false),
        planned("seated_hammer_curl", 3, 2, 10, 12, 60, false),
        planned("dip_bar_lsit_hold", 3, 2, 20, 40, 60, false),
        // Optional, OFF by default (SPEC §3.3, Day 5 order 6).
        planned("seated_db_calf_raise", 3, 2, 15, 20, 45, true),
    ]
}

/// Compound Push B / Pull B exercises synthesized into the 3-day
/// Full Upper + Core session (isolations and the optional calf raise excluded).
const FULL_UPPER_CORE_IDS: [&str; 6] = [
    "incline_db_press",
    "cs_db_row_wide",
    "upright_tricep_dips",
    "inv_row_underhand",
    "seated_arnold_press",
    "dip_bar_lsit_hold",
];

fn lower_body_kneesafe_planned() -> Vec<PlannedExercise> {
    vec![
        planned_with_rir("standing_hip_extension", 3, 2, 10, 15, 2, 75, false),
        planned_with_rir("side_lying_hip_abduction", 3, 2, 12, 15, 2, 60, false),
        planned_with_rir("straight_leg_raise", 2, 2, 8, 12, 2, 45, false),
        planned_with_rir("quad_set", 2, 2, 5, 10, 2, 45, false),
        planned_with_rir("standing_calf_raise", 3, 2, 10, 15, 2, 60, false),
    ]
}

/// All seeded templates: the 4-day split (`push_a`, `pull_a`, `push_b`,
/// `pull_b`), the 3-day split (`push_a_3day`, `pull_a_3day`,
/// `full_upper_core`), and the opt-in extra Lower Body (Knee-Safe) session
/// (`lower_body_kneesafe`). `day_order` is the sequential training-day order
/// within each split mode; the extra template is never part of the automatic
/// rotation.
///
/// # Panics
///
/// Panics if a `full_upper_core` exercise id is not planned in Push B
/// or Pull B — a programmer error in the static seed data above.
#[must_use]
pub fn templates() -> Vec<WorkoutTemplate> {
    let push_a = push_a_planned();
    let pull_a = pull_a_planned();
    let push_b = push_b_planned();
    let pull_b = pull_b_planned();
    let lower_body_kneesafe = lower_body_kneesafe_planned();

    let push_b_and_pull_b: Vec<PlannedExercise> =
        push_b.iter().chain(pull_b.iter()).cloned().collect();
    let full_upper_core: Vec<PlannedExercise> = FULL_UPPER_CORE_IDS
        .iter()
        .map(|id| {
            push_b_and_pull_b
                .iter()
                .find(|planned| planned.exercise_id == *id)
                .unwrap_or_else(|| panic!("{id} must be planned in Push B or Pull B"))
                .clone()
        })
        .collect();

    vec![
        WorkoutTemplate {
            id: "push_a".to_string(),
            split_mode: SplitMode::FourDay,
            day_order: 1,
            title: "Push A".to_string(),
            planned: push_a.clone(),
            is_extra: false,
        },
        WorkoutTemplate {
            id: "pull_a".to_string(),
            split_mode: SplitMode::FourDay,
            day_order: 2,
            title: "Pull A + Core".to_string(),
            planned: pull_a.clone(),
            is_extra: false,
        },
        WorkoutTemplate {
            id: "push_b".to_string(),
            split_mode: SplitMode::FourDay,
            day_order: 3,
            title: "Push B".to_string(),
            planned: push_b.clone(),
            is_extra: false,
        },
        WorkoutTemplate {
            id: "pull_b".to_string(),
            split_mode: SplitMode::FourDay,
            day_order: 4,
            title: "Pull B + Core".to_string(),
            planned: pull_b.clone(),
            is_extra: false,
        },
        WorkoutTemplate {
            id: "push_a_3day".to_string(),
            split_mode: SplitMode::ThreeDay,
            day_order: 1,
            title: "Push A".to_string(),
            planned: push_a,
            is_extra: false,
        },
        WorkoutTemplate {
            id: "pull_a_3day".to_string(),
            split_mode: SplitMode::ThreeDay,
            day_order: 2,
            title: "Pull A + Core".to_string(),
            planned: pull_a,
            is_extra: false,
        },
        WorkoutTemplate {
            id: "full_upper_core".to_string(),
            split_mode: SplitMode::ThreeDay,
            day_order: 3,
            title: "Full Upper + Core".to_string(),
            planned: full_upper_core,
            is_extra: false,
        },
        WorkoutTemplate {
            id: "lower_body_kneesafe".to_string(),
            split_mode: SplitMode::FourDay,
            day_order: 1,
            title: "Lower Body (Knee-Safe)".to_string(),
            planned: lower_body_kneesafe,
            is_extra: true,
        },
    ]
}

/// SPEC §3.2 warm-up items 1–3. Item 4 (ramp-up sets on exercise 1) is
/// computed by the progression engine, not seeded here.
#[must_use]
pub fn warmup_checklist() -> Vec<String> {
    vec![
        "Arm circles — 30s forward / 30s backward.".to_string(),
        "Scapular push-ups on Dip Bar (Low 79 cm) — 12 reps.".to_string(),
        "Doorway / wall chest opener — 30s.".to_string(),
    ]
}

/// SPEC §3.2 cooldown checklist (all 3 items).
#[must_use]
pub fn cooldown_checklist() -> Vec<String> {
    vec![
        "Assisted lat stretch holding Dip Bar (High 93 cm) — 30s/side.".to_string(),
        "Seated bench thoracic rotation — 30s/side.".to_string(),
        "Wrist flexor & extensor stretch — 30s.".to_string(),
    ]
}
