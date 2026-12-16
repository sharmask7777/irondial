use iron_core::models::{
    BenchAngle, DipBarHeight, ExerciseDefinition, KneeLoad, LoadType, MuscleGroup, SplitMode,
    WorkoutTemplate,
};
use iron_core::seed::{all_exercises, cooldown_checklist, templates, warmup_checklist};
use std::collections::{HashMap, HashSet};

fn by_id<'a>(exercises: &'a [ExerciseDefinition], id: &str) -> &'a ExerciseDefinition {
    exercises
        .iter()
        .find(|e| e.id == id)
        .unwrap_or_else(|| panic!("exercise {id} must exist in catalog"))
}

fn template_by_id<'a>(templates: &'a [WorkoutTemplate], id: &str) -> &'a WorkoutTemplate {
    templates
        .iter()
        .find(|t| t.id == id)
        .unwrap_or_else(|| panic!("template {id} must exist"))
}

#[test]
fn test_seed_catalog_deterministic() {
    // Scope note: this is an IN-MEMORY determinism check on the seed catalog
    // functions only (same input -> same catalog, unique ids). It does NOT
    // exercise SQLite. The DB-level proof required by SPEC §7
    // (`test_seed_idempotency`: seed twice into a temp SQLite file -> exact
    // row counts, zero duplicates) lives in `tests/db_test.rs`.
    let first_exercises = all_exercises();
    let second_exercises = all_exercises();
    // SPEC §3.3 tables list 23 programmed rows: 22 non-optional exercises plus
    // the optional seated_db_calf_raise. With the 5 swap-pool exercises and
    // the 5 knee-safe lower-body exercises the catalog therefore holds 33
    // unique definitions.
    assert_eq!(first_exercises.len(), 33);
    assert_eq!(second_exercises.len(), 33);
    let first_ids: Vec<&str> = first_exercises.iter().map(|e| e.id.as_str()).collect();
    let second_ids: Vec<&str> = second_exercises.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(first_ids, second_ids);
    let unique: HashSet<&str> = first_ids.iter().copied().collect();
    assert_eq!(unique.len(), 33, "exercise ids must be unique");

    let first_templates = templates();
    let second_templates = templates();
    assert_eq!(first_templates.len(), 8);
    assert_eq!(second_templates.len(), 8);
    assert_eq!(
        serde_json::to_string(&first_templates).unwrap(),
        serde_json::to_string(&second_templates).unwrap()
    );
    let template_ids: Vec<&str> = first_templates.iter().map(|t| t.id.as_str()).collect();
    let unique_templates: HashSet<&str> = template_ids.iter().copied().collect();
    assert_eq!(unique_templates.len(), 8, "template ids must be unique");
}

#[test]
fn test_compound_classification_matches_explicit_compound_set() {
    // Compounds: presses, rows, dips, inverted rows, pullover, push-ups.
    // Isolations (raises, curls, extensions, flyes, shrugs, holds, calf
    // raise, dead bug) must be false — this drives the 15 lb vs 10 lb
    // first-session starter in the progression engine (SPEC §5.3.2).
    let exercises = all_exercises();
    let actual: HashSet<&str> = exercises
        .iter()
        .filter(|e| e.is_compound)
        .map(|e| e.id.as_str())
        .collect();
    let expected: HashSet<&str> = [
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
    ]
    .into_iter()
    .collect();
    assert_eq!(actual, expected);
}

#[test]
fn test_knee_safety_invariant() {
    for exercise in all_exercises() {
        assert_eq!(
            exercise.knee_load,
            KneeLoad::None,
            "{} must carry KneeLoad::None",
            exercise.id
        );
    }
}

#[test]
fn test_all_spec_exercise_ids_exist() {
    let exercises = all_exercises();
    let expected_ids = [
        // push_a
        "flat_db_press",
        "chest_dips",
        "seated_db_ohp",
        "seated_lat_raise",
        "flat_db_skullcrusher",
        // pull_a
        "cs_db_row_neutral",
        "inv_row_overhand",
        "flat_db_pullover",
        "cs_rear_delt_fly",
        "incline_db_curl",
        "dip_bar_leg_raise",
        // push_b
        "incline_db_press",
        "upright_tricep_dips",
        "flat_db_fly",
        "seated_arnold_press",
        "incline_bar_pushup",
        "seated_oh_tri_ext",
        // pull_b
        "cs_db_row_wide",
        "inv_row_underhand",
        "seated_db_shrug",
        "seated_hammer_curl",
        "dip_bar_lsit_hold",
        "seated_db_calf_raise",
        // swap pool
        "floor_press_db",
        "bench_dips_supported",
        "cs_incline_curl_spider",
        "seated_front_raise",
        "dead_bug_bench",
        // lower body (knee-safe) extra template
        "standing_hip_extension",
        "side_lying_hip_abduction",
        "straight_leg_raise",
        "quad_set",
        "standing_calf_raise",
    ];
    let actual_ids: HashSet<&str> = exercises.iter().map(|e| e.id.as_str()).collect();
    let expected_set: HashSet<&str> = expected_ids.iter().copied().collect();
    assert_eq!(actual_ids, expected_set);
}

#[test]
fn test_swap_groups_match_spec() {
    let exercises = all_exercises();
    let expected: HashMap<&str, &str> = [
        ("flat_db_press", "horiz_push"),
        ("chest_dips", "dip_push"),
        ("seated_db_ohp", "vert_push"),
        ("seated_lat_raise", "lat_delt"),
        ("flat_db_skullcrusher", "tri_iso"),
        ("cs_db_row_neutral", "horiz_pull"),
        ("inv_row_overhand", "bw_pull"),
        ("flat_db_pullover", "lat_iso"),
        ("cs_rear_delt_fly", "rear_delt"),
        ("incline_db_curl", "bi_iso"),
        ("dip_bar_leg_raise", "core_dyn"),
        ("incline_db_press", "horiz_push"),
        ("upright_tricep_dips", "dip_push"),
        ("flat_db_fly", "chest_iso"),
        ("seated_arnold_press", "vert_push"),
        ("incline_bar_pushup", "bw_push"),
        ("seated_oh_tri_ext", "tri_iso"),
        ("cs_db_row_wide", "horiz_pull"),
        ("inv_row_underhand", "bw_pull"),
        ("seated_db_shrug", "trap_iso"),
        ("seated_hammer_curl", "bi_iso"),
        ("dip_bar_lsit_hold", "core_iso"),
        ("seated_db_calf_raise", "calf_iso"),
        ("floor_press_db", "horiz_push"),
        ("bench_dips_supported", "dip_push"),
        ("cs_incline_curl_spider", "bi_iso"),
        ("seated_front_raise", "vert_push"),
        ("dead_bug_bench", "core_dyn"),
        ("standing_hip_extension", "hip_extension"),
        ("side_lying_hip_abduction", "hip_abduction"),
        ("straight_leg_raise", "quad_activation"),
        ("quad_set", "quad_activation"),
        ("standing_calf_raise", "standing_calf_iso"),
    ]
    .into_iter()
    .collect();
    assert_eq!(expected.len(), 33);
    for (id, group) in expected {
        assert_eq!(
            by_id(&exercises, id).swap_group_id,
            group,
            "swap group for {id}"
        );
    }
}

#[test]
fn test_swap_groups_fresh_for_knee_safe_lower_body() {
    let exercises = all_exercises();
    // The seated (knee-flexed) calf raise stays in its old group and the
    // standing straight-knee calf raise never shares it.
    assert_eq!(
        by_id(&exercises, "seated_db_calf_raise").swap_group_id,
        "calf_iso"
    );
    assert_ne!(
        by_id(&exercises, "standing_calf_raise").swap_group_id,
        "calf_iso"
    );
    assert_eq!(
        by_id(&exercises, "standing_hip_extension").swap_group_id,
        "hip_extension"
    );
    assert_eq!(
        by_id(&exercises, "side_lying_hip_abduction").swap_group_id,
        "hip_abduction"
    );
    // SLR and quad set intentionally swap with each other.
    assert_eq!(
        by_id(&exercises, "straight_leg_raise").swap_group_id,
        "quad_activation"
    );
    assert_eq!(
        by_id(&exercises, "quad_set").swap_group_id,
        "quad_activation"
    );
}

#[test]
fn test_knee_safe_lower_body_exercises_match_spec() {
    use BenchAngle::{Flat0, None};
    use LoadType::*;
    use MuscleGroup::*;
    const STOP_PAIN_CUE: &str =
        "Stop for sharp pain, swelling, locking, giving way, or worsening next-day pain.";
    // (id, name, uses_powerbells, bench, dip, load, primary, secondary, tempo, primary_cue, swap_group)
    #[allow(clippy::type_complexity)]
    let expected: Vec<(
        &str,
        &str,
        bool,
        BenchAngle,
        DipBarHeight,
        LoadType,
        Vec<MuscleGroup>,
        Vec<MuscleGroup>,
        &str,
        &str,
        &str,
    )> = vec![
        ("standing_hip_extension", "Standing Straight-Leg Hip Extension", true, BenchAngle::None, DipBarHeight::None, SingleDumbbell, vec![Glutes], vec![Hamstrings], "2-1-1-0", "Knee stays straight, move at the hip not the low back, squeeze glute without arching.", "hip_extension"),
        ("side_lying_hip_abduction", "Side-Lying Straight-Knee Hip Abduction", true, None, DipBarHeight::None, SingleDumbbell, vec![Glutes], vec![], "2-1-1-0", "Working knee straight, pelvis stacked, no trunk lean/rolling back.", "hip_abduction"),
        ("straight_leg_raise", "Straight-Leg Raise", false, Flat0, DipBarHeight::None, Bodyweight, vec![Quads], vec![Core], "2-1-1-0", "Knee locked straight, lift from hip, slow lower, keep lower back neutral.", "quad_activation"),
        ("quad_set", "Quad Set (Isometric)", false, None, DipBarHeight::None, IsometricSeconds, vec![Quads], vec![], "Isometric", "Press knee down toward surface, hold 5–10s at submaximal effort, knee fully straight, no breath-hold.", "quad_activation"),
        ("standing_calf_raise", "Standing Straight-Knee Calf Raise", true, None, DipBarHeight::None, DumbbellPerHand, vec![Calves], vec![], "2-1-1-0", "Knees straight (micro-bend only), rise onto balls of feet, brief top squeeze, no bouncing.", "standing_calf_iso"),
    ];
    assert_eq!(expected.len(), 5);
    let exercises = all_exercises();
    for (id, name, uses, bench, dip, load, primary, secondary, tempo, cue, swap) in expected {
        let e = by_id(&exercises, id);
        assert_eq!(e.name, name, "name for {id}");
        assert_eq!(e.uses_powerbells, uses, "uses_powerbells for {id}");
        assert_eq!(e.bench_angle, bench, "bench_angle for {id}");
        assert_eq!(e.dip_bar_height, dip, "dip_bar_height for {id}");
        assert_eq!(e.load_type, load, "load_type for {id}");
        assert_eq!(e.knee_load, KneeLoad::None, "knee_load for {id}");
        assert!(!e.is_compound, "is_compound for {id}");
        assert_eq!(e.primary_muscles, primary, "primary_muscles for {id}");
        assert_eq!(e.secondary_muscles, secondary, "secondary_muscles for {id}");
        assert_eq!(e.tempo, tempo, "tempo for {id}");
        assert_eq!(e.swap_group_id, swap, "swap_group_id for {id}");
        assert_eq!(e.svg_pose_key, id, "svg_pose_key for {id}");
        assert_eq!(
            e.form_cues,
            vec![cue.to_string(), STOP_PAIN_CUE.to_string()],
            "form_cues for {id}"
        );
    }
}

#[test]
fn test_programmed_exercise_details_match_spec() {
    use BenchAngle::None;
    use BenchAngle::*;
    use DipBarHeight::*;
    use LoadType::*;
    use MuscleGroup::*;
    // (id, name, uses_powerbells, bench, dip, load, primary, secondary, tempo, form_cue)
    #[allow(clippy::type_complexity)]
    let expected: Vec<(
        &str,
        &str,
        bool,
        BenchAngle,
        DipBarHeight,
        LoadType,
        Vec<MuscleGroup>,
        Vec<MuscleGroup>,
        &str,
        &str,
    )> = vec![
        ("flat_db_press", "Flat Dumbbell Bench Press", true, Flat0, DipBarHeight::None, DumbbellPerHand, vec![ChestMid], vec![FrontDelts, Triceps], "3-1-1-0", "Feet flat and relaxed; zero leg drive."),
        ("chest_dips", "Chest Dips (Forward Lean)", false, None, High93Cm, Bodyweight, vec![ChestLower], vec![Triceps, FrontDelts], "3-1-1-0", "Cross ankles loosely behind; do not kick legs to assist."),
        ("seated_db_ohp", "Seated Dumbbell Overhead Press", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![FrontDelts], vec![SideDelts, Triceps], "2-0-1-0", "Press back firmly into upright pad; keep knees neutral."),
        ("seated_lat_raise", "Seated Lateral Raises", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![SideDelts], vec![Traps], "2-1-1-0", "Stay seated upright; zero hip/knee momentum."),
        ("flat_db_skullcrusher", "Flat DB Skull Crushers", true, Flat0, DipBarHeight::None, DumbbellPerHand, vec![Triceps], vec![], "3-0-1-0", "Feet flat and passive; pivot strictly at elbows."),
        ("cs_db_row_neutral", "Chest-Supported DB Row (Neutral)", true, Incline30, DipBarHeight::None, DumbbellPerHand, vec![Lats, UpperBack], vec![Biceps, RearDelts], "2-1-1-0", "Chest glued to 30° pad; shins/feet rest lightly behind."),
        ("inv_row_overhand", "Inverted Bodyweight Row (Overhand)", false, None, Mid86Cm, Bodyweight, vec![UpperBack, Lats], vec![RearDelts, Biceps], "2-1-1-0", "Legs straight, heels planted, soft micro-bend; swap to CS DB Row if knees feel tension."),
        ("flat_db_pullover", "Flat Bench DB Pullover", true, Flat0, DipBarHeight::None, SingleDumbbell, vec![Lats], vec![ChestMid, Core], "3-1-1-0", "Lie lengthwise on bench; feet flat and relaxed."),
        ("cs_rear_delt_fly", "Chest-Supported Rear Delt Flyes", true, Incline30, DipBarHeight::None, DumbbellPerHand, vec![RearDelts], vec![UpperBack], "2-1-1-0", "Prone on 30° bench; sweep elbows wide with light weight."),
        ("incline_db_curl", "Incline Dumbbell Bicep Curls", true, Incline45, DipBarHeight::None, DumbbellPerHand, vec![Biceps], vec![Forearms], "3-0-1-0", "Full back support at 45°; arms hang straight down."),
        ("dip_bar_leg_raise", "Parallel Bar Knee / Leg Raises", false, None, High93Cm, Bodyweight, vec![Core], vec![], "2-1-1-0", "Suspended off floor; curl pelvis upward slowly without swinging."),
        ("incline_db_press", "Incline Dumbbell Bench Press", true, Incline30, DipBarHeight::None, DumbbellPerHand, vec![ChestUpper], vec![FrontDelts, Triceps], "3-1-1-0", "Lock upper back into 30° pad; feet relaxed on floor."),
        ("upright_tricep_dips", "Upright Triceps Dips", false, None, High93Cm, Bodyweight, vec![Triceps], vec![ChestLower, FrontDelts], "3-0-1-0", "Keep torso vertical, elbows tucked; legs suspended."),
        ("flat_db_fly", "Flat Dumbbell Chest Flyes", true, Flat0, DipBarHeight::None, DumbbellPerHand, vec![ChestMid], vec![FrontDelts], "3-1-1-0", "Soft elbow bend; passive lower body on flat bench."),
        ("seated_arnold_press", "Seated Arnold Press", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![FrontDelts, SideDelts], vec![Triceps], "2-0-1-0", "Rotate palms smoothly from chin to overhead; seated upright."),
        ("incline_bar_pushup", "Incline Push-Ups (Hands on Bar)", false, None, Low79Cm, Bodyweight, vec![ChestMid], vec![Core, Triceps], "2-0-1-0", "Rigid plank from toes; keep knees unlocked (micro-bend), zero knee flexion."),
        ("seated_oh_tri_ext", "Seated Overhead DB Triceps Ext.", true, Upright85, DipBarHeight::None, SingleDumbbell, vec![Triceps], vec![], "2-1-1-0", "Cup single PowerBell overhead; keep torso braced against pad."),
        ("cs_db_row_wide", "Chest-Supported Wide-Grip DB Row", true, Incline30, DipBarHeight::None, DumbbellPerHand, vec![UpperBack, RearDelts], vec![Traps, Biceps], "2-1-1-0", "Pull elbows 45–60° wide; chest anchored to 30° bench."),
        ("inv_row_underhand", "Inverted Bodyweight Row (Underhand)", false, None, Mid86Cm, Bodyweight, vec![Lats, Biceps], vec![UpperBack], "2-1-1-0", "Supinated grip; straight legs with soft micro-bend on heels."),
        ("seated_db_shrug", "Seated Dumbbell Shrugs", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![Traps], vec![Forearms], "2-2-1-0", "Seated on edge of bench; 2-second peak squeeze at top."),
        ("seated_hammer_curl", "Seated Dumbbell Hammer Curls", true, Upright85, DipBarHeight::None, DumbbellPerHand, vec![Biceps, Forearms], vec![], "2-1-1-0", "Neutral palms throughout; zero torso swing."),
        ("dip_bar_lsit_hold", "Dip Bar L-Sit / Tuck Hold", false, None, High93Cm, IsometricSeconds, vec![Core], vec![Triceps], "Isometric", "Depress shoulders hard; hold tucked knees or straight legs suspended."),
        ("seated_db_calf_raise", "Seated DB Calf Raise", true, Flat0, DipBarHeight::None, DumbbellPerHand, vec![Calves], vec![], "2-2-1-0", "Place dumbbells on mid-thigh (never on kneecaps); zero knee angle change."),
    ];
    assert_eq!(expected.len(), 23);
    let exercises = all_exercises();
    for (id, name, uses, bench, dip, load, primary, secondary, tempo, cue) in expected {
        let e = by_id(&exercises, id);
        assert_eq!(e.name, name, "name for {id}");
        assert_eq!(e.uses_powerbells, uses, "uses_powerbells for {id}");
        assert_eq!(e.bench_angle, bench, "bench_angle for {id}");
        assert_eq!(e.dip_bar_height, dip, "dip_bar_height for {id}");
        assert_eq!(e.load_type, load, "load_type for {id}");
        assert_eq!(e.primary_muscles, primary, "primary_muscles for {id}");
        assert_eq!(e.secondary_muscles, secondary, "secondary_muscles for {id}");
        assert_eq!(e.tempo, tempo, "tempo for {id}");
        assert_eq!(e.form_cues, vec![cue.to_string()], "form_cues for {id}");
        assert_eq!(e.svg_pose_key, id, "svg_pose_key for {id}");
    }
}

#[test]
fn test_swap_pool_equipment_matches_spec() {
    let exercises = all_exercises();

    let floor = by_id(&exercises, "floor_press_db");
    assert_eq!(floor.bench_angle, BenchAngle::None);
    assert_eq!(floor.dip_bar_height, DipBarHeight::None);
    assert!(floor.uses_powerbells);
    assert_eq!(floor.load_type, LoadType::DumbbellPerHand);
    assert_eq!(floor.primary_muscles, vec![MuscleGroup::ChestMid]);

    let dips = by_id(&exercises, "bench_dips_supported");
    assert_eq!(dips.bench_angle, BenchAngle::None);
    assert_eq!(dips.dip_bar_height, DipBarHeight::Low79Cm);
    assert!(!dips.uses_powerbells);
    assert_eq!(dips.load_type, LoadType::Bodyweight);

    let spider = by_id(&exercises, "cs_incline_curl_spider");
    assert_eq!(spider.bench_angle, BenchAngle::Incline30);
    assert_eq!(spider.dip_bar_height, DipBarHeight::None);
    assert!(spider.uses_powerbells);
    assert_eq!(spider.primary_muscles, vec![MuscleGroup::Biceps]);

    let raise = by_id(&exercises, "seated_front_raise");
    assert_eq!(raise.bench_angle, BenchAngle::Upright85);
    assert!(raise.uses_powerbells);
    assert_eq!(raise.primary_muscles, vec![MuscleGroup::FrontDelts]);

    let dead_bug = by_id(&exercises, "dead_bug_bench");
    assert_eq!(dead_bug.bench_angle, BenchAngle::Flat0);
    assert!(!dead_bug.uses_powerbells);
    assert_eq!(dead_bug.load_type, LoadType::Bodyweight);
    assert_eq!(dead_bug.primary_muscles, vec![MuscleGroup::Core]);
}

fn assert_planned(template_id: &str, expected: &[(&str, u8, u8, u16, u16, u16, bool)]) {
    let all = templates();
    let template = template_by_id(&all, template_id);
    let actual: Vec<(&str, u8, u8, u16, u16, u16, bool)> = template
        .planned
        .iter()
        .map(|p| {
            (
                p.exercise_id.as_str(),
                p.target_sets,
                p.express_sets,
                p.rep_min,
                p.rep_max,
                p.rest_seconds,
                p.is_optional,
            )
        })
        .collect();
    assert_eq!(actual, expected, "planned prescription for {template_id}");
    for p in &template.planned {
        // SPEC §3.1 prescribes RIR 1-2 for all working sets; seed pins RIR 1.
        assert_eq!(p.target_rir, 1, "target_rir for {}", p.exercise_id);
        assert!(
            p.express_sets <= p.target_sets,
            "express sets for {}",
            p.exercise_id
        );
        assert!(p.rep_min <= p.rep_max, "rep range for {}", p.exercise_id);
    }
}

#[test]
fn test_planned_prescriptions_match_spec() {
    assert_planned(
        "push_a",
        &[
            ("flat_db_press", 4, 3, 8, 10, 120, false),
            ("chest_dips", 3, 2, 8, 12, 90, false),
            ("seated_db_ohp", 3, 2, 8, 12, 90, false),
            ("seated_lat_raise", 3, 2, 12, 15, 60, false),
            ("flat_db_skullcrusher", 3, 2, 10, 15, 60, false),
        ],
    );
    assert_planned(
        "pull_a",
        &[
            ("cs_db_row_neutral", 4, 3, 8, 12, 90, false),
            ("inv_row_overhand", 3, 2, 8, 12, 90, false),
            ("flat_db_pullover", 3, 2, 10, 12, 75, false),
            ("cs_rear_delt_fly", 3, 2, 12, 15, 60, false),
            ("incline_db_curl", 3, 2, 10, 12, 60, false),
            ("dip_bar_leg_raise", 3, 2, 10, 15, 60, false),
        ],
    );
    assert_planned(
        "push_b",
        &[
            ("incline_db_press", 4, 3, 8, 12, 120, false),
            ("upright_tricep_dips", 3, 2, 8, 12, 90, false),
            ("flat_db_fly", 3, 2, 10, 15, 75, false),
            ("seated_arnold_press", 3, 2, 10, 12, 90, false),
            ("incline_bar_pushup", 2, 2, 10, 20, 60, false),
            ("seated_oh_tri_ext", 3, 2, 10, 15, 60, false),
        ],
    );
    assert_planned(
        "pull_b",
        &[
            ("cs_db_row_wide", 4, 3, 10, 12, 90, false),
            ("inv_row_underhand", 3, 2, 8, 12, 90, false),
            ("seated_db_shrug", 3, 2, 12, 15, 60, false),
            ("seated_hammer_curl", 3, 2, 10, 12, 60, false),
            ("dip_bar_lsit_hold", 3, 2, 20, 40, 60, false),
            ("seated_db_calf_raise", 3, 2, 15, 20, 45, true),
        ],
    );
}

#[test]
fn test_seated_calf_raise_is_optional() {
    let all = templates();
    let pull_b = template_by_id(&all, "pull_b");
    let calf = pull_b
        .planned
        .iter()
        .find(|p| p.exercise_id == "seated_db_calf_raise")
        .expect("calf raise must be planned in pull_b");
    assert!(calf.is_optional);
    // It is the only optional planned exercise in any template.
    for template in &all {
        for planned in &template.planned {
            assert_eq!(
                planned.is_optional,
                template.id == "pull_b" && planned.exercise_id == "seated_db_calf_raise",
                "{} in {} optional flag",
                planned.exercise_id,
                template.id
            );
        }
    }
}

#[test]
fn test_lower_body_kneesafe_template_matches_spec() {
    type PlannedRow<'a> = (&'a str, u8, u8, u16, u16, u8, u16, bool);
    let all = templates();
    let template = template_by_id(&all, "lower_body_kneesafe");
    assert_eq!(template.title, "Lower Body (Knee-Safe)");
    assert!(template.is_extra);
    assert_eq!(template.split_mode, SplitMode::FourDay);
    assert_eq!(template.day_order, 1);

    // (exercise_id, target_sets, express_sets, rep_min, rep_max, target_rir, rest_seconds, is_optional)
    let expected: Vec<PlannedRow> = vec![
        ("standing_hip_extension", 3, 2, 10, 15, 2, 75, false),
        ("side_lying_hip_abduction", 3, 2, 12, 15, 2, 60, false),
        ("straight_leg_raise", 2, 2, 8, 12, 2, 45, false),
        ("quad_set", 2, 2, 5, 10, 2, 45, false),
        ("standing_calf_raise", 3, 2, 10, 15, 2, 60, false),
    ];
    let actual: Vec<PlannedRow> = template
        .planned
        .iter()
        .map(|p| {
            (
                p.exercise_id.as_str(),
                p.target_sets,
                p.express_sets,
                p.rep_min,
                p.rep_max,
                p.target_rir,
                p.rest_seconds,
                p.is_optional,
            )
        })
        .collect();
    assert_eq!(actual, expected);

    // The optional seated (knee-flexed) calf raise stays out of this template.
    assert!(
        !template
            .planned
            .iter()
            .any(|p| p.exercise_id == "seated_db_calf_raise"),
        "seated_db_calf_raise must not be in lower_body_kneesafe"
    );

    // All seven existing templates remain non-extra; only Lower Body is extra.
    for t in &all {
        assert_eq!(
            t.is_extra,
            t.id == "lower_body_kneesafe",
            "is_extra for {}",
            t.id
        );
    }
}

#[test]
fn test_template_day_orders_and_split_modes() {
    let all = templates();
    let ids: Vec<&str> = all.iter().map(|t| t.id.as_str()).collect();
    assert_eq!(
        ids,
        vec![
            "push_a",
            "pull_a",
            "push_b",
            "pull_b",
            "push_a_3day",
            "pull_a_3day",
            "full_upper_core",
            "lower_body_kneesafe"
        ]
    );

    let four_day: Vec<(&str, u8, &str)> = all
        .iter()
        .filter(|t| t.split_mode == SplitMode::FourDay && !t.is_extra)
        .map(|t| (t.id.as_str(), t.day_order, t.title.as_str()))
        .collect();
    assert_eq!(
        four_day,
        vec![
            ("push_a", 1, "Push A"),
            ("pull_a", 2, "Pull A + Core"),
            ("push_b", 3, "Push B"),
            ("pull_b", 4, "Pull B + Core"),
        ]
    );

    let three_day: Vec<(&str, u8, &str)> = all
        .iter()
        .filter(|t| t.split_mode == SplitMode::ThreeDay && !t.is_extra)
        .map(|t| (t.id.as_str(), t.day_order, t.title.as_str()))
        .collect();
    assert_eq!(
        three_day,
        vec![
            ("push_a_3day", 1, "Push A"),
            ("pull_a_3day", 2, "Pull A + Core"),
            ("full_upper_core", 3, "Full Upper + Core"),
        ]
    );

    // 3-day Push A / Pull A reuse the 4-day prescriptions verbatim.
    let push_a = template_by_id(&all, "push_a");
    let push_a_3 = template_by_id(&all, "push_a_3day");
    assert_eq!(
        serde_json::to_string(&push_a.planned).unwrap(),
        serde_json::to_string(&push_a_3.planned).unwrap()
    );
    let pull_a = template_by_id(&all, "pull_a");
    let pull_a_3 = template_by_id(&all, "pull_a_3day");
    assert_eq!(
        serde_json::to_string(&pull_a.planned).unwrap(),
        serde_json::to_string(&pull_a_3.planned).unwrap()
    );
}

#[test]
fn test_three_day_full_upper_core_synthesized_from_push_b_pull_b_compounds() {
    assert_planned(
        "full_upper_core",
        &[
            ("incline_db_press", 4, 3, 8, 12, 120, false),
            ("cs_db_row_wide", 4, 3, 10, 12, 90, false),
            ("upright_tricep_dips", 3, 2, 8, 12, 90, false),
            ("inv_row_underhand", 3, 2, 8, 12, 90, false),
            ("seated_arnold_press", 3, 2, 10, 12, 90, false),
            ("dip_bar_lsit_hold", 3, 2, 20, 40, 60, false),
        ],
    );

    let all = templates();
    let full = template_by_id(&all, "full_upper_core");
    let push_b = template_by_id(&all, "push_b");
    let pull_b = template_by_id(&all, "pull_b");
    let source_ids: HashSet<&str> = push_b
        .planned
        .iter()
        .chain(pull_b.planned.iter())
        .map(|p| p.exercise_id.as_str())
        .collect();
    for planned in &full.planned {
        assert!(
            source_ids.contains(planned.exercise_id.as_str()),
            "{} must come from Push B / Pull B",
            planned.exercise_id
        );
    }
    // Isolations and the optional calf raise are not compounds: excluded.
    for excluded in [
        "flat_db_fly",
        "incline_bar_pushup",
        "seated_oh_tri_ext",
        "seated_db_shrug",
        "seated_hammer_curl",
        "seated_db_calf_raise",
    ] {
        assert!(
            !full.planned.iter().any(|p| p.exercise_id == excluded),
            "{excluded} must not be in Full Upper + Core"
        );
    }
}

#[test]
fn test_templates_reference_only_catalog_exercises_and_exclude_swap_pool() {
    let exercises = all_exercises();
    let catalog: HashSet<&str> = exercises.iter().map(|e| e.id.as_str()).collect();
    let swap_pool = [
        "floor_press_db",
        "bench_dips_supported",
        "cs_incline_curl_spider",
        "seated_front_raise",
        "dead_bug_bench",
    ];
    for template in templates() {
        assert!(
            !template.planned.is_empty(),
            "{} must not be empty",
            template.id
        );
        for planned in &template.planned {
            assert!(
                catalog.contains(planned.exercise_id.as_str()),
                "{} references unknown exercise {}",
                template.id,
                planned.exercise_id
            );
            assert!(
                !swap_pool.contains(&planned.exercise_id.as_str()),
                "swap-pool {} must not be programmed in {}",
                planned.exercise_id,
                template.id
            );
        }
    }
}

#[test]
fn test_warmup_and_cooldown_checklists() {
    // Warm-up items 1-3 only per SPEC §3.2; ramp-up sets are computed in Task 4.
    assert_eq!(
        warmup_checklist(),
        vec![
            "Arm circles — 30s forward / 30s backward.".to_string(),
            "Scapular push-ups on Dip Bar (Low 79 cm) — 12 reps.".to_string(),
            "Doorway / wall chest opener — 30s.".to_string(),
        ]
    );
    assert_eq!(
        cooldown_checklist(),
        vec![
            "Assisted lat stretch holding Dip Bar (High 93 cm) — 30s/side.".to_string(),
            "Seated bench thoracic rotation — 30s/side.".to_string(),
            "Wrist flexor & extensor stretch — 30s.".to_string(),
        ]
    );
}

#[test]
fn test_workout_template_serde_roundtrip() {
    let all = templates();
    for template in &all {
        let json = serde_json::to_string(template).unwrap();
        let decoded: WorkoutTemplate = serde_json::from_str(&json).unwrap();
        assert_eq!(serde_json::to_string(&decoded).unwrap(), json);
        assert_eq!(decoded.id, template.id);
        assert_eq!(decoded.split_mode, template.split_mode);
        assert_eq!(decoded.day_order, template.day_order);
        assert_eq!(decoded.title, template.title);
        assert_eq!(decoded.planned.len(), template.planned.len());
        assert_eq!(decoded.is_extra, template.is_extra);
    }
}
