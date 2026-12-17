use iron_core::dial::{lbs_to_display_kg, sanitize_increments, snap_to_dial, step_dial};
use iron_core::models::{
    BenchAngle, DipBarHeight, ExerciseDefinition, KneeLoad, LoadType, MuscleGroup,
    NextTargetRecommendation, PlannedExercise, SplitMode, UserSettings, WeightUnit,
    WorkoutTemplate, DEFAULT_POWERBELL_INCREMENTS_LBS, DIP_BAR_MAX_LOAD_LBS,
};

#[test]
fn default_increments_are_exactly_the_specified_15() {
    assert_eq!(
        DEFAULT_POWERBELL_INCREMENTS_LBS,
        [5.0, 7.5, 10.0, 12.5, 15.0, 17.5, 20.0, 22.5, 25.0, 30.0, 35.0, 40.0, 45.0, 50.0, 52.5]
    );
    assert_eq!(DEFAULT_POWERBELL_INCREMENTS_LBS.len(), 15);
}

#[test]
fn dip_bar_max_load_is_130kg_in_lbs() {
    assert_eq!(DIP_BAR_MAX_LOAD_LBS, 286.6);
}

#[test]
fn snap_ties_round_down() {
    // 27.5 is the midpoint of 25.0 and 30.0.
    assert_eq!(snap_to_dial(27.5, &DEFAULT_POWERBELL_INCREMENTS_LBS), 25.0);
    // 6.25 is the midpoint of 5.0 and 7.5.
    assert_eq!(snap_to_dial(6.25, &DEFAULT_POWERBELL_INCREMENTS_LBS), 5.0);
}

#[test]
fn snap_picks_nearest_increment() {
    assert_eq!(snap_to_dial(26.0, &DEFAULT_POWERBELL_INCREMENTS_LBS), 25.0);
    assert_eq!(snap_to_dial(28.0, &DEFAULT_POWERBELL_INCREMENTS_LBS), 30.0);
    assert_eq!(snap_to_dial(7.4, &DEFAULT_POWERBELL_INCREMENTS_LBS), 7.5);
    assert_eq!(snap_to_dial(52.5, &DEFAULT_POWERBELL_INCREMENTS_LBS), 52.5);
}

#[test]
fn snap_clamps_below_and_above_the_dial() {
    assert_eq!(snap_to_dial(0.0, &DEFAULT_POWERBELL_INCREMENTS_LBS), 5.0);
    assert_eq!(snap_to_dial(2.0, &DEFAULT_POWERBELL_INCREMENTS_LBS), 5.0);
    assert_eq!(snap_to_dial(100.0, &DEFAULT_POWERBELL_INCREMENTS_LBS), 52.5);
}

#[test]
fn snap_nonfinite_weights_do_not_panic() {
    assert_eq!(
        snap_to_dial(f64::NAN, &DEFAULT_POWERBELL_INCREMENTS_LBS),
        5.0
    );
    assert_eq!(
        snap_to_dial(f64::INFINITY, &DEFAULT_POWERBELL_INCREMENTS_LBS),
        52.5
    );
    assert_eq!(
        snap_to_dial(f64::NEG_INFINITY, &DEFAULT_POWERBELL_INCREMENTS_LBS),
        5.0
    );
}

#[test]
fn snap_empty_increments_uses_defaults() {
    assert_eq!(snap_to_dial(27.5, &[]), 25.0);
    assert_eq!(snap_to_dial(28.0, &[]), 30.0);
}

#[test]
fn snap_unsorted_increments_still_snaps_to_nearest() {
    assert_eq!(snap_to_dial(27.5, &[30.0, 5.0, 25.0]), 25.0);
    assert_eq!(snap_to_dial(29.0, &[30.0, 5.0, 25.0]), 30.0);
}

#[test]
fn step_moves_one_notch_in_each_direction() {
    assert_eq!(step_dial(25.0, 1, &DEFAULT_POWERBELL_INCREMENTS_LBS), 30.0);
    assert_eq!(step_dial(50.0, 1, &DEFAULT_POWERBELL_INCREMENTS_LBS), 52.5);
    assert_eq!(step_dial(30.0, -1, &DEFAULT_POWERBELL_INCREMENTS_LBS), 25.0);
}

#[test]
fn step_clamps_at_both_ends() {
    assert_eq!(step_dial(52.5, 1, &DEFAULT_POWERBELL_INCREMENTS_LBS), 52.5);
    assert_eq!(step_dial(5.0, -1, &DEFAULT_POWERBELL_INCREMENTS_LBS), 5.0);
    assert_eq!(step_dial(5.0, 99, &DEFAULT_POWERBELL_INCREMENTS_LBS), 52.5);
    assert_eq!(step_dial(52.5, -99, &DEFAULT_POWERBELL_INCREMENTS_LBS), 5.0);
}

#[test]
fn step_multiple_notches() {
    // Deload drops two notches: 25.0 -> 20.0.
    assert_eq!(step_dial(25.0, -2, &DEFAULT_POWERBELL_INCREMENTS_LBS), 20.0);
    assert_eq!(step_dial(5.0, 2, &DEFAULT_POWERBELL_INCREMENTS_LBS), 10.0);
    assert_eq!(step_dial(25.0, 0, &DEFAULT_POWERBELL_INCREMENTS_LBS), 25.0);
}

#[test]
fn step_snaps_off_dial_current_first() {
    // 27.5 ties down to 25.0, then +1 -> 30.0.
    assert_eq!(step_dial(27.5, 1, &DEFAULT_POWERBELL_INCREMENTS_LBS), 30.0);
    // 28.0 snaps to 30.0, then +1 -> 35.0.
    assert_eq!(step_dial(28.0, 1, &DEFAULT_POWERBELL_INCREMENTS_LBS), 35.0);
}

#[test]
fn step_empty_increments_uses_defaults() {
    assert_eq!(step_dial(25.0, 1, &[]), 30.0);
}

#[test]
fn sanitize_empty_returns_defaults() {
    assert_eq!(
        sanitize_increments(Vec::new()),
        DEFAULT_POWERBELL_INCREMENTS_LBS.to_vec()
    );
}

#[test]
fn sanitize_sorts_and_dedupes() {
    assert_eq!(
        sanitize_increments(vec![30.0, 5.0, 25.0, 5.0, 30.0, 25.0]),
        vec![5.0, 25.0, 30.0]
    );
}

#[test]
fn sanitize_clamps_to_dial_range() {
    assert_eq!(sanitize_increments(vec![1.0, 100.0]), vec![5.0, 52.5]);
    // Duplicates created by clamping are removed too.
    assert_eq!(
        sanitize_increments(vec![1.0, 2.0, 100.0, 999.0]),
        vec![5.0, 52.5]
    );
}

#[test]
fn sanitize_drops_nonfinite_and_nonpositive() {
    assert_eq!(
        sanitize_increments(vec![f64::NAN, -3.0, 0.0, f64::INFINITY, 12.5]),
        vec![12.5]
    );
    assert_eq!(
        sanitize_increments(vec![f64::NAN, -1.0]),
        DEFAULT_POWERBELL_INCREMENTS_LBS.to_vec()
    );
}

#[test]
fn lbs_to_display_kg_rounds_to_nearest_half() {
    assert_eq!(lbs_to_display_kg(0.0), 0.0);
    assert_eq!(lbs_to_display_kg(5.0), 2.5); // 2.26796185 kg
    assert_eq!(lbs_to_display_kg(10.0), 4.5); // 4.5359237 kg
    assert_eq!(lbs_to_display_kg(25.0), 11.5); // 11.33980925 kg
    assert_eq!(lbs_to_display_kg(52.5), 24.0); // 23.813599425 kg
}

#[test]
fn user_settings_default_matches_spec_comments() {
    let s = UserSettings::default();
    assert_eq!(s.unit, WeightUnit::Lbs);
    assert_eq!(s.bodyweight_lbs, 0.0);
    assert_eq!(s.split_mode, SplitMode::FourDay);
    assert!(!s.express_mode_default);
    assert!(!s.include_optional_calves);
    assert_eq!(s.deload_frequency_weeks, 6);
    assert!(s.haptics_enabled);
    assert!(s.sound_enabled);
    assert_eq!(s.rest_compound_sec, 105);
    assert_eq!(s.rest_isolation_sec, 60);
    assert_eq!(
        s.dial_increments_lbs,
        DEFAULT_POWERBELL_INCREMENTS_LBS.to_vec()
    );
    assert_eq!(s.sleep_target_minutes, 450);
    assert_eq!(s.rotation_order, Vec::<String>::new());
    assert!(!s.include_lower_body_day);
}

#[test]
fn user_settings_serde_roundtrip() {
    let s = UserSettings {
        unit: WeightUnit::Kg,
        bodyweight_lbs: 154.3,
        split_mode: SplitMode::ThreeDay,
        express_mode_default: true,
        include_optional_calves: true,
        deload_frequency_weeks: 4,
        haptics_enabled: false,
        sound_enabled: false,
        rest_compound_sec: 90,
        rest_isolation_sec: 45,
        dial_increments_lbs: vec![5.0, 10.0],
        sleep_target_minutes: 480,
        rotation_order: vec!["pull_a".to_string(), "push_a".to_string()],
        include_lower_body_day: true,
    };
    let json = serde_json::to_string(&s).unwrap();
    let decoded: UserSettings = serde_json::from_str(&json).unwrap();
    assert_eq!(serde_json::to_string(&decoded).unwrap(), json);
    assert_eq!(decoded.unit, WeightUnit::Kg);
    assert_eq!(decoded.split_mode, SplitMode::ThreeDay);
    assert_eq!(decoded.rotation_order, vec!["pull_a", "push_a"]);
    assert!(decoded.include_lower_body_day);
}

#[test]
fn user_settings_legacy_json_defaults_new_regimen_fields() {
    let mut value: serde_json::Value =
        serde_json::from_str(&serde_json::to_string(&UserSettings::default()).unwrap()).unwrap();
    let object = value.as_object_mut().unwrap();
    object.remove("rotation_order").unwrap();
    object.remove("include_lower_body_day").unwrap();
    let decoded: UserSettings = serde_json::from_str(&value.to_string()).unwrap();
    assert_eq!(decoded.rotation_order, Vec::<String>::new());
    assert!(!decoded.include_lower_body_day);
}

#[test]
fn muscle_group_new_variants_append_and_serialize() {
    assert_eq!(
        serde_json::to_string(&MuscleGroup::Glutes).unwrap(),
        "\"Glutes\""
    );
    assert_eq!(
        serde_json::to_string(&MuscleGroup::Hamstrings).unwrap(),
        "\"Hamstrings\""
    );
    assert_eq!(
        serde_json::to_string(&MuscleGroup::Quads).unwrap(),
        "\"Quads\""
    );
    // Existing serialized names are unchanged.
    assert_eq!(
        serde_json::to_string(&MuscleGroup::Calves).unwrap(),
        "\"Calves\""
    );
}

#[test]
fn workout_template_is_extra_roundtrip_and_legacy_json_defaults_false() {
    let template = WorkoutTemplate {
        id: "lower_body_kneesafe".to_string(),
        split_mode: SplitMode::FourDay,
        day_order: 1,
        title: "Lower Body (Knee-Safe)".to_string(),
        planned: Vec::new(),
        is_extra: true,
    };
    let json = serde_json::to_string(&template).unwrap();
    let decoded: WorkoutTemplate = serde_json::from_str(&json).unwrap();
    assert_eq!(serde_json::to_string(&decoded).unwrap(), json);
    assert!(decoded.is_extra);

    // A legacy template blob without `is_extra` loads as false.
    let mut legacy: serde_json::Value = serde_json::from_str(&json).unwrap();
    legacy.as_object_mut().unwrap().remove("is_extra").unwrap();
    let decoded_legacy: WorkoutTemplate = serde_json::from_str(&legacy.to_string()).unwrap();
    assert!(!decoded_legacy.is_extra);
    assert_eq!(decoded_legacy.id, "lower_body_kneesafe");
}

#[test]
fn exercise_definition_serde_roundtrip_and_knee_load_none() {
    let e = ExerciseDefinition {
        id: "flat_db_press".to_string(),
        name: "Flat Dumbbell Bench Press".to_string(),
        uses_powerbells: true,
        is_compound: true,
        bench_angle: BenchAngle::Flat0,
        dip_bar_height: DipBarHeight::None,
        knee_load: KneeLoad::None,
        load_type: LoadType::DumbbellPerHand,
        primary_muscles: vec![MuscleGroup::ChestMid],
        secondary_muscles: vec![MuscleGroup::FrontDelts, MuscleGroup::Triceps],
        tempo: "3-1-1-0".to_string(),
        form_cues: vec!["Feet flat and relaxed; zero leg drive.".to_string()],
        swap_group_id: "horiz_push".to_string(),
        svg_pose_key: "flat_db_press".to_string(),
    };
    let json = serde_json::to_string(&e).unwrap();
    let decoded: ExerciseDefinition = serde_json::from_str(&json).unwrap();
    assert_eq!(serde_json::to_string(&decoded).unwrap(), json);
    assert_eq!(decoded.knee_load, KneeLoad::None);
    assert_eq!(decoded.bench_angle, BenchAngle::Flat0);
    assert!(decoded.is_compound);

    // A legacy blob written before `is_compound` existed (field absent)
    // still loads, defaulting to false (isolation).
    let mut legacy: serde_json::Value = serde_json::from_str(&json).unwrap();
    legacy
        .as_object_mut()
        .unwrap()
        .remove("is_compound")
        .unwrap();
    let decoded_legacy: ExerciseDefinition = serde_json::from_str(&legacy.to_string()).unwrap();
    assert!(!decoded_legacy.is_compound);
    assert_eq!(decoded_legacy.id, "flat_db_press");
}

#[test]
fn planned_and_recommendation_serde_roundtrip() {
    let p = PlannedExercise {
        exercise_id: "flat_db_press".to_string(),
        target_sets: 4,
        express_sets: 3,
        rep_min: 8,
        rep_max: 10,
        target_rir: 1,
        rest_seconds: 120,
        is_optional: false,
    };
    let json = serde_json::to_string(&p).unwrap();
    let decoded: PlannedExercise = serde_json::from_str(&json).unwrap();
    assert_eq!(serde_json::to_string(&decoded).unwrap(), json);
    assert_eq!(decoded.exercise_id, "flat_db_press");

    let r = NextTargetRecommendation {
        suggested_weight_lbs: 30.0,
        suggested_reps: 8,
        suggested_sets: 4,
        badge: Some("LEVEL UP DIAL".to_string()),
        rationale: "All sets hit rep_max at RIR >= 1.".to_string(),
        warmup_sets: vec![(12.5, 10), (20.0, 5)],
        suggested_added_weight_lbs: None,
        advice: String::new(),
        set_targets: Vec::new(),
    };
    let json = serde_json::to_string(&r).unwrap();
    let decoded: NextTargetRecommendation = serde_json::from_str(&json).unwrap();
    assert_eq!(serde_json::to_string(&decoded).unwrap(), json);
    assert_eq!(decoded.warmup_sets, vec![(12.5, 10), (20.0, 5)]);
}

#[test]
fn root_reexports_dial_and_models() {
    use iron_core::{snap_to_dial as root_snap, UserSettings as RootSettings};
    assert_eq!(root_snap(27.5, &DEFAULT_POWERBELL_INCREMENTS_LBS), 25.0);
    let _ = RootSettings::default();
}

#[test]
fn legacy_logged_set_json_without_v3_fields_deserializes_with_effective_segments() {
    use iron_core::models::{LoggedSet, RepSegment, SetType};

    let legacy_working_json = r#"{
        "id": "set-1",
        "session_id": "sess-1",
        "exercise_id": "db_bench_press",
        "swapped_from_id": null,
        "exercise_order": 1,
        "set_number": 1,
        "weight_lbs": 30.0,
        "reps": 8,
        "rir": 2,
        "is_warmup": false,
        "completed_at": "2026-12-01T10:00:00Z"
    }"#;
    let working: LoggedSet = serde_json::from_str(legacy_working_json).unwrap();
    let normalized_working = working.normalized();
    assert_eq!(normalized_working.set_type, SetType::Working);
    assert_eq!(normalized_working.rep_segments, [] as [RepSegment; 0]);
    assert_eq!(
        normalized_working.effective_segments(),
        vec![RepSegment {
            weight_lbs: 30.0,
            added_weight_lbs: None,
            reps: 8,
            failed_reps: 0,
            break_after_sec: None,
        }]
    );

    let legacy_warmup_json = r#"{
        "id": "set-2",
        "session_id": "sess-1",
        "exercise_id": "db_bench_press",
        "swapped_from_id": null,
        "exercise_order": 1,
        "set_number": 1,
        "weight_lbs": 15.0,
        "reps": 10,
        "rir": 4,
        "is_warmup": true,
        "completed_at": "2026-12-01T09:55:00Z"
    }"#;
    let warmup: LoggedSet = serde_json::from_str(legacy_warmup_json).unwrap();
    let normalized_warmup = warmup.normalized();
    assert_eq!(normalized_warmup.set_type, SetType::Warmup);
    assert!(normalized_warmup.is_warmup);
}
