use chrono::{TimeZone, Utc};
use iron_core::models::{
    BenchAngle, DipBarHeight, ExerciseDefinition, KneeLoad, LoadType, LoggedSet, MuscleGroup,
    PlannedExercise, RepSegment, SetTarget, SetType, SplitMode, UserSettings, WorkoutSession,
    DEFAULT_POWERBELL_INCREMENTS_LBS, DIP_BAR_MAX_LOAD_LBS,
};
use iron_core::progression::{
    adapt_next_set, auto_classify_set, recommend_next_target, should_suggest_deload,
    training_week_state, warmup_sets_for, TrainingWeekState,
};
use iron_core::seed::all_exercises;

fn ts(day: u32) -> chrono::DateTime<Utc> {
    Utc.with_ymd_and_hms(2026, 12, day, 10, 0, 0).unwrap()
}

fn exercise(id: &str, load_type: LoadType) -> ExerciseDefinition {
    let uses_powerbells = matches!(
        load_type,
        LoadType::DumbbellPerHand | LoadType::SingleDumbbell
    );
    ExerciseDefinition {
        id: id.to_string(),
        name: id.to_string(),
        uses_powerbells,
        is_compound: false,
        bench_angle: BenchAngle::Flat0,
        dip_bar_height: DipBarHeight::None,
        knee_load: KneeLoad::None,
        load_type,
        primary_muscles: vec![MuscleGroup::ChestMid],
        secondary_muscles: vec![],
        tempo: "3-1-1-0".to_string(),
        form_cues: vec!["Feet flat and relaxed; zero leg drive.".to_string()],
        swap_group_id: "horiz_push".to_string(),
        svg_pose_key: id.to_string(),
    }
}

fn planned(target_sets: u8, rep_min: u16, rep_max: u16) -> PlannedExercise {
    PlannedExercise {
        exercise_id: "press".to_string(),
        target_sets,
        express_sets: 2,
        rep_min,
        rep_max,
        target_rir: 1,
        rest_seconds: 120,
        is_optional: false,
    }
}

fn logged(
    exercise_id: &str,
    set_number: u32,
    weight_lbs: f64,
    reps: u32,
    rir: u8,
    is_warmup: bool,
) -> LoggedSet {
    LoggedSet {
        id: format!("{exercise_id}-{set_number}-{is_warmup}"),
        session_id: "prev-session".to_string(),
        exercise_id: exercise_id.to_string(),
        swapped_from_id: None,
        exercise_order: 1,
        set_number,
        weight_lbs,
        reps,
        rir,
        is_warmup,
        completed_at: ts(7),
        set_type: iron_core::models::SetType::Working,
        added_weight_lbs: None,
        rest_before_sec: None,
        set_duration_sec: None,
        rep_segments: Vec::new(),
    }
}

fn settings(bodyweight_lbs: f64) -> UserSettings {
    UserSettings {
        bodyweight_lbs,
        ..UserSettings::default()
    }
}

fn session(
    id: &str,
    week_number: u32,
    day: u32,
    perceived_fatigue: Option<u8>,
    total_volume_lbs: f64,
) -> WorkoutSession {
    session_tpl(
        id,
        "push_a",
        week_number,
        day,
        perceived_fatigue,
        total_volume_lbs,
        false,
    )
}

#[allow(clippy::too_many_arguments)]
fn session_tpl(
    id: &str,
    template_id: &str,
    week_number: u32,
    day: u32,
    perceived_fatigue: Option<u8>,
    total_volume_lbs: f64,
    is_deload: bool,
) -> WorkoutSession {
    WorkoutSession {
        id: id.to_string(),
        template_id: template_id.to_string(),
        started_at: ts(day),
        ended_at: Some(ts(day) + chrono::Duration::hours(1)),
        week_number,
        is_deload,
        is_express: false,
        total_volume_lbs,
        perceived_fatigue,
        notes: None,
    }
}

#[test]
fn test_double_progression_level_up() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let planned = planned(4, 8, 10);
    // All working sets hit rep_max (10) at RIR >= 1. The warm-up set and the
    // other-exercise set must be ignored (SPEC S5.3.2: ignore warmups).
    let history = vec![
        logged("press", 1, 10.0, 5, 0, true),
        logged("press", 1, 25.0, 10, 2, false),
        logged("press", 2, 25.0, 10, 2, false),
        logged("press", 3, 25.0, 10, 2, false),
        logged("press", 4, 25.0, 10, 2, false),
        logged("other", 5, 25.0, 1, 0, false),
    ];

    let rec = recommend_next_target(&ex, &planned, &[history], false, &settings(180.0), ts(8));

    // Exactly one dial notch up from 25.0, reps reset to rep_min.
    assert_eq!(rec.suggested_weight_lbs, 30.0);
    assert_eq!(rec.suggested_reps, 8);
    assert_eq!(rec.suggested_sets, 4);
    assert_eq!(rec.badge.as_deref(), Some("LEVEL UP DIAL"));
    // Warm-ups for the Exercise-1 target of 30.0 lbs.
    assert_eq!(rec.warmup_sets, vec![(12.5, 10), (20.0, 5)]);
}

#[test]
fn test_ceiling_rule_at_52_5_lbs() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let planned = planned(4, 8, 10);
    let history = vec![
        logged("press", 1, 52.5, 10, 1, false),
        logged("press", 2, 52.5, 10, 2, false),
        logged("press", 3, 52.5, 10, 1, false),
        logged("press", 4, 52.5, 10, 1, false),
    ];

    let rec = recommend_next_target(&ex, &planned, &[history], false, &settings(180.0), ts(8));

    assert_eq!(rec.suggested_weight_lbs, 52.5);
    assert_eq!(rec.suggested_reps, 8);
    assert_eq!(rec.suggested_sets, 4);
    assert_eq!(rec.badge.as_deref(), Some("CEILING TEMPO"));
    assert_eq!(
        rec.rationale,
        "Max dial reached — use 4-1-1-0 tempo + 2s pause or add 1 set (max 4)"
    );
    assert!(rec.rationale.contains("4-1-1-0"));
    assert!(rec.rationale.contains("+1 set") || rec.rationale.contains("add 1 set"));
    assert!(rec.rationale.contains("max 4"));
}

#[test]
fn test_deload_drops_two_notches_and_40pct_sets() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let planned = planned(4, 8, 10);
    let history = vec![
        logged("press", 1, 25.0, 8, 1, false),
        logged("press", 2, 25.0, 8, 1, false),
    ];

    let rec = recommend_next_target(&ex, &planned, &[history], true, &settings(180.0), ts(8));

    // Two notches down: 25.0 -> 22.5 -> 20.0.
    assert_eq!(rec.suggested_weight_lbs, 20.0);
    // max(2, floor(4 * 0.6)) = max(2, 2) = 2.
    assert_eq!(rec.suggested_sets, 2);
    assert_eq!(rec.suggested_reps, 8);
    assert_eq!(rec.badge.as_deref(), Some("DELOAD"));
}

#[test]
fn test_deload_sets_floor_and_minimum_two() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let history = vec![logged("press", 1, 20.0, 8, 1, false)];

    // floor(3 * 0.6) = 1, floored up to the minimum of 2 sets.
    let rec3 = recommend_next_target(
        &ex,
        &planned(3, 8, 10),
        std::slice::from_ref(&history),
        true,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(rec3.suggested_sets, 2);
    assert_eq!(rec3.suggested_weight_lbs, 15.0); // 20.0 -> 17.5 -> 15.0
    assert_eq!(rec3.badge.as_deref(), Some("DELOAD"));

    // floor(5 * 0.6) = 3 sets.
    let rec5 = recommend_next_target(
        &ex,
        &planned(5, 8, 10),
        &[history],
        true,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(rec5.suggested_sets, 3);
}

#[test]
fn test_deload_bodyweight_keeps_bodyweight_load() {
    let ex = exercise("dips", LoadType::Bodyweight);
    let mut p = planned(3, 8, 12);
    p.exercise_id = "dips".to_string();
    let history = vec![logged("dips", 1, 180.0, 8, 1, false)];

    let rec = recommend_next_target(&ex, &p, &[history], true, &settings(180.0), ts(8));

    // No dial stepping for bodyweight; load is the (capped) bodyweight.
    assert_eq!(rec.suggested_weight_lbs, 180.0);
    assert_eq!(rec.suggested_sets, 2);
    assert_eq!(rec.badge.as_deref(), Some("DELOAD"));
}

#[test]
fn test_no_history_starter_weights_snapped_and_rationale() {
    let mut ex = exercise("press", LoadType::DumbbellPerHand);

    // Compound-flagged lift: 15 lbs — even planned at only 3 sets, the
    // flag (not the set count) drives the starter weight.
    ex.is_compound = true;
    let compound =
        recommend_next_target(&ex, &planned(3, 8, 10), &[], false, &settings(180.0), ts(8));
    assert_eq!(compound.suggested_weight_lbs, 15.0);
    assert_eq!(compound.suggested_reps, 8);
    assert_eq!(compound.suggested_sets, 3);
    assert_eq!(compound.badge, None);
    assert_eq!(
        compound.rationale,
        "First session — establish baseline at RIR 2"
    );

    // Isolation-flagged lift: 10 lbs — even planned at 4 sets. A history
    // containing only a warm-up set still counts as no history.
    ex.is_compound = false;
    let warmup_only = vec![logged("press", 1, 5.0, 10, 3, true)];
    let isolation = recommend_next_target(
        &ex,
        &planned(4, 12, 15),
        &[warmup_only],
        false,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(isolation.suggested_weight_lbs, 10.0);
    assert_eq!(isolation.suggested_reps, 12);
    assert_eq!(isolation.suggested_sets, 4);
    assert_eq!(
        isolation.rationale,
        "First session — establish baseline at RIR 2"
    );

    // Starter weights snap to a custom dial (15.0 ties 10.0/20.0 -> down).
    ex.is_compound = true;
    let mut custom = settings(180.0);
    custom.dial_increments_lbs = vec![5.0, 10.0, 20.0, 52.5];
    let snapped = recommend_next_target(&ex, &planned(4, 8, 10), &[], false, &custom, ts(8));
    assert_eq!(snapped.suggested_weight_lbs, 10.0);
}

#[test]
fn test_hold_and_recover_branch() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let planned = planned(4, 8, 10);
    // Average RIR == 0 and average reps (5) < rep_min (8): hold everything.
    let history = vec![
        logged("press", 1, 20.0, 6, 0, false),
        logged("press", 2, 20.0, 5, 0, false),
        logged("press", 3, 20.0, 4, 0, false),
    ];

    let rec = recommend_next_target(&ex, &planned, &[history], false, &settings(180.0), ts(8));

    assert_eq!(rec.suggested_weight_lbs, 20.0);
    assert_eq!(rec.suggested_reps, 4); // weakest set's reps, held
    assert_eq!(rec.suggested_sets, 4);
    assert_eq!(rec.badge.as_deref(), Some("HOLD & RECOVER"));
}

#[test]
fn test_else_branch_adds_one_rep_capped_at_rep_max() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let planned = planned(4, 8, 10);

    // Not all sets at rep_max: +1 rep on the weakest set (8 -> 9).
    let history = vec![
        logged("press", 1, 20.0, 8, 2, false),
        logged("press", 2, 20.0, 9, 1, false),
        logged("press", 3, 20.0, 9, 2, false),
    ];
    let rec = recommend_next_target(&ex, &planned, &[history], false, &settings(180.0), ts(8));
    assert_eq!(rec.suggested_weight_lbs, 20.0);
    assert_eq!(rec.suggested_reps, 9);
    assert_eq!(rec.suggested_sets, 4);
    assert_eq!(rec.badge, None);

    // Weakest set already at rep_max (but an RIR-0 set blocks level-up):
    // the +1 is capped at rep_max, staying at 10.
    let capped_history = vec![
        logged("press", 1, 20.0, 10, 0, false),
        logged("press", 2, 20.0, 10, 1, false),
        logged("press", 3, 20.0, 10, 2, false),
    ];
    let capped = recommend_next_target(
        &ex,
        &planned,
        &[capped_history],
        false,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(capped.suggested_reps, 10);
    assert_eq!(capped.badge, None);
}

#[test]
fn test_warmup_sets_snap_40_and_65_percent() {
    let defaults = &DEFAULT_POWERBELL_INCREMENTS_LBS;
    // 0.40 * 52.5 = 21.0 -> 20.0; 0.65 * 52.5 = 34.125 -> 35.0.
    assert_eq!(warmup_sets_for(52.5, defaults), vec![(20.0, 10), (35.0, 5)]);
    // 0.40 * 50.0 = 20.0; 0.65 * 50.0 = 32.5 ties 30.0/35.0 -> rounds down.
    assert_eq!(warmup_sets_for(50.0, defaults), vec![(20.0, 10), (30.0, 5)]);
    // 0.40 * 30.0 = 12.0 -> 12.5; 0.65 * 30.0 = 19.5 -> 20.0.
    assert_eq!(warmup_sets_for(30.0, defaults), vec![(12.5, 10), (20.0, 5)]);
}

#[test]
fn test_bodyweight_branch_adds_set_max_4_and_caps_load() {
    let ex = exercise("dips", LoadType::Bodyweight);
    let mut p = planned(3, 8, 12);
    p.exercise_id = "dips".to_string();
    let history = vec![
        logged("dips", 1, 180.0, 12, 1, false),
        logged("dips", 2, 180.0, 12, 2, false),
        logged("dips", 3, 180.0, 12, 1, false),
    ];

    // All sets at rep_max with RIR >= 1: +1 set (max 4), keeping the earned
    // rep_max reps on every set (no volume regression to rep_min).
    let rec = recommend_next_target(
        &ex,
        &p,
        std::slice::from_ref(&history),
        false,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(rec.suggested_weight_lbs, 180.0);
    assert_eq!(rec.suggested_sets, 4);
    assert_eq!(rec.suggested_reps, 12);
    assert!(rec.suggested_weight_lbs <= DIP_BAR_MAX_LOAD_LBS);
    assert_eq!(rec.warmup_sets, Vec::new());

    // Already at 4 planned sets: never exceeds 4 sets.
    let mut p4 = planned(4, 8, 12);
    p4.exercise_id = "dips".to_string();
    let rec4 = recommend_next_target(
        &ex,
        &p4,
        std::slice::from_ref(&history),
        false,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(rec4.suggested_sets, 4);

    // Bodyweight above the dip-bar limit is capped at 286.6, with or without
    // history.
    let capped = recommend_next_target(&ex, &p, &[history], false, &settings(300.0), ts(8));
    assert_eq!(capped.suggested_weight_lbs, DIP_BAR_MAX_LOAD_LBS);
    let capped_starter = recommend_next_target(&ex, &p, &[], false, &settings(300.0), ts(8));
    assert_eq!(capped_starter.suggested_weight_lbs, DIP_BAR_MAX_LOAD_LBS);
    assert!(capped_starter.suggested_weight_lbs <= DIP_BAR_MAX_LOAD_LBS);
}

#[test]
fn test_bodyweight_unset_guard() {
    let ex = exercise("dips", LoadType::Bodyweight);
    let mut p = planned(3, 8, 12);
    p.exercise_id = "dips".to_string();
    let history = vec![
        logged("dips", 1, 0.0, 12, 1, false),
        logged("dips", 2, 0.0, 12, 1, false),
    ];

    // bodyweight_lbs == 0.0 (unset): suggest 0.0 but say so explicitly.
    let rec = recommend_next_target(&ex, &p, &[history], false, &settings(0.0), ts(8));
    assert_eq!(rec.suggested_weight_lbs, 0.0);
    assert!(
        rec.rationale.contains("bodyweight not set"),
        "rationale: {}",
        rec.rationale
    );

    // No-history starter with unset bodyweight: baseline rationale + note.
    let starter = recommend_next_target(&ex, &p, &[], false, &settings(0.0), ts(8));
    assert_eq!(starter.suggested_weight_lbs, 0.0);
    assert_eq!(starter.suggested_reps, 8);
    assert!(starter
        .rationale
        .contains("First session — establish baseline at RIR 2"));
    assert!(
        starter.rationale.contains("bodyweight not set"),
        "rationale: {}",
        starter.rationale
    );

    // No-history starter with a set bodyweight uses it (capped).
    let set_bw = recommend_next_target(&ex, &p, &[], false, &settings(180.0), ts(8));
    assert_eq!(set_bw.suggested_weight_lbs, 180.0);
    assert_eq!(set_bw.suggested_reps, 8);
}

#[test]
fn test_isometric_branch_adds_five_seconds() {
    let ex = exercise("lsit", LoadType::IsometricSeconds);
    let mut p = planned(3, 20, 40);
    p.exercise_id = "lsit".to_string();
    let history = vec![
        logged("lsit", 1, 180.0, 40, 1, false),
        logged("lsit", 2, 180.0, 40, 2, false),
        logged("lsit", 3, 180.0, 40, 1, false),
    ];

    // All holds at seconds_max with RIR >= 1: +5s next time, sets unchanged.
    let rec = recommend_next_target(
        &ex,
        &p,
        std::slice::from_ref(&history),
        false,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(rec.suggested_weight_lbs, 180.0);
    assert_eq!(rec.suggested_reps, 45);
    assert_eq!(rec.suggested_sets, 3);
    assert!(rec.suggested_weight_lbs <= DIP_BAR_MAX_LOAD_LBS);
}

#[test]
fn test_should_suggest_deload_week_frequency() {
    let s = settings(180.0); // deload_frequency_weeks defaults to 6
    let week6 = vec![session("s1", 6, 7, Some(1), 1000.0)];
    assert!(should_suggest_deload(&week6, &s));

    let week12 = vec![session("s1", 12, 7, Some(1), 1000.0)];
    assert!(should_suggest_deload(&week12, &s));

    // Week 5 of 6 with low fatigue: no trigger.
    let week5 = vec![session("s1", 5, 7, Some(1), 1000.0)];
    assert!(!should_suggest_deload(&week5, &s));

    // A zero frequency must not panic (modulo-by-zero guard).
    let mut zero_freq = settings(180.0);
    zero_freq.deload_frequency_weeks = 0;
    assert!(!should_suggest_deload(&week6, &zero_freq));

    // No sessions at all: no trigger.
    assert!(!should_suggest_deload(&[], &s));
}

#[test]
fn test_should_suggest_deload_last_two_high_fatigue_no_progress() {
    let s = settings(180.0);
    // Ascending order on purpose: the engine considers the two most recent
    // completed sessions by start time. Week 3 avoids the week trigger.
    // Equal volume = no progress.
    let stalled = vec![
        session("s1", 3, 1, Some(4), 1000.0),
        session("s2", 3, 8, Some(5), 1000.0),
    ];
    assert!(should_suggest_deload(&stalled, &s));

    // Declining volume = no progress either.
    let declining = vec![
        session("s1", 3, 1, Some(5), 1000.0),
        session("s2", 3, 8, Some(4), 900.0),
    ];
    assert!(should_suggest_deload(&declining, &s));

    // Volume still progressing: no trigger despite high fatigue.
    let progressing = vec![
        session("s1", 3, 1, Some(4), 1000.0),
        session("s2", 3, 8, Some(5), 1200.0),
    ];
    assert!(!should_suggest_deload(&progressing, &s));

    // Only one high-fatigue session: no trigger.
    let one_high = vec![
        session("s1", 3, 1, Some(2), 1000.0),
        session("s2", 3, 8, Some(5), 1000.0),
    ];
    assert!(!should_suggest_deload(&one_high, &s));

    // A single session, however fatigued: no trigger.
    let single = vec![session("s1", 3, 1, Some(5), 1000.0)];
    assert!(!should_suggest_deload(&single, &s));
}

#[test]
fn test_no_history_starter_uses_seed_compound_classification() {
    // First-session starter weight follows the explicit compound
    // classification in the seed catalog, not the planned set count:
    // every lift below is planned at 3 sets, yet compounds start at
    // 15.0 lbs and isolations at 10.0 lbs.
    fn starter_weight(id: &str) -> f64 {
        let ex = all_exercises()
            .into_iter()
            .find(|e| e.id == id)
            .unwrap_or_else(|| panic!("{id} must be in the seed catalog"));
        let mut p = planned(3, 8, 12);
        p.exercise_id = id.to_string();
        recommend_next_target(&ex, &p, &[], false, &settings(180.0), ts(8)).suggested_weight_lbs
    }

    for id in [
        "flat_db_press",
        "seated_db_ohp",
        "cs_db_row_neutral",
        "flat_db_pullover",
        "incline_db_press",
        "seated_arnold_press",
        "cs_db_row_wide",
        "floor_press_db",
    ] {
        assert_eq!(starter_weight(id), 15.0, "compound starter for {id}");
    }
    for id in [
        "seated_lat_raise",
        "flat_db_skullcrusher",
        "cs_rear_delt_fly",
        "incline_db_curl",
        "flat_db_fly",
        "seated_db_shrug",
        "seated_hammer_curl",
        "seated_db_calf_raise",
        "cs_incline_curl_spider",
        "seated_front_raise",
    ] {
        assert_eq!(starter_weight(id), 10.0, "isolation starter for {id}");
    }
}

#[test]
fn test_should_suggest_deload_skips_deload_sessions() {
    let s = settings(180.0); // week 3 avoids the week-frequency trigger

    // The low-volume deload session in between must be skipped: the last
    // two non-deload sessions are both high-fatigue at equal volume.
    let stalled_around_deload = vec![
        session_tpl("s1", "push_a", 3, 1, Some(4), 1000.0, false),
        session_tpl("s2", "push_a", 3, 8, Some(5), 100.0, true),
        session_tpl("s3", "push_a", 3, 15, Some(5), 1000.0, false),
    ];
    assert!(should_suggest_deload(&stalled_around_deload, &s));

    // ...and a high-volume deload session in between must not manufacture
    // a stall either: vs the prior non-deload session volume progressed.
    let progressing_around_deload = vec![
        session_tpl("s1", "push_a", 3, 1, Some(4), 1000.0, false),
        session_tpl("s2a", "push_a", 3, 8, Some(5), 5000.0, true),
        session_tpl("s2b", "pull_a", 3, 9, Some(5), 5000.0, true),
        session_tpl("s2c", "push_b", 3, 10, Some(5), 5000.0, true),
        session_tpl("s2d", "pull_b", 3, 11, Some(5), 5000.0, true),
        session_tpl("s3", "push_a", 3, 15, Some(5), 1200.0, false),
    ];
    assert!(!should_suggest_deload(&progressing_around_deload, &s));
}

#[test]
fn test_should_suggest_deload_compares_same_template_only() {
    let s = settings(180.0); // week 3 avoids the week-frequency trigger

    // Latest push_a (1000) stalled vs the prior push_a (1200) even though
    // the intervening pull_a session was lower (800).
    let stalled_same_template = vec![
        session_tpl("s1", "push_a", 3, 1, Some(4), 1200.0, false),
        session_tpl("s2", "pull_a", 3, 8, Some(5), 800.0, false),
        session_tpl("s3", "push_a", 3, 15, Some(5), 1000.0, false),
    ];
    assert!(should_suggest_deload(&stalled_same_template, &s));

    // Latest push_a (1000) progressed vs the prior push_a (900) even
    // though the intervening pull_a session was higher (1500).
    let progressing_same_template = vec![
        session_tpl("s1", "push_a", 3, 1, Some(4), 900.0, false),
        session_tpl("s2", "pull_a", 3, 8, Some(5), 1500.0, false),
        session_tpl("s3", "push_a", 3, 15, Some(5), 1000.0, false),
    ];
    assert!(!should_suggest_deload(&progressing_same_template, &s));

    // No prior session of the latest template at all: no comparison, no
    // trigger, however fatigued the other-template session was.
    let first_of_template = vec![
        session_tpl("s1", "pull_a", 3, 1, Some(5), 1000.0, false),
        session_tpl("s2", "push_a", 3, 8, Some(5), 900.0, false),
    ];
    assert!(!should_suggest_deload(&first_of_template, &s));
}

#[test]
fn test_deload_does_not_retrigger_after_completed_deload() {
    let s = settings(180.0); // week 3 avoids the week-frequency trigger

    // A genuine stall: two high-fatigue same-template sessions with no
    // progress suggests a deload...
    let stalled = vec![
        session_tpl("s1", "push_a", 3, 1, Some(5), 1000.0, false),
        session_tpl("s2", "push_a", 3, 8, Some(5), 900.0, false),
    ];
    assert!(should_suggest_deload(&stalled, &s));

    // ...the user completes that full deload rotation (4 sessions on FourDay)...
    let mut after_deload = stalled.clone();
    after_deload.push(session_tpl("s3a", "push_a", 3, 15, Some(2), 500.0, true));
    after_deload.push(session_tpl("s3b", "pull_a", 3, 16, Some(2), 500.0, true));
    after_deload.push(session_tpl("s3c", "push_b", 3, 17, Some(2), 500.0, true));
    after_deload.push(session_tpl("s3d", "pull_b", 3, 18, Some(2), 500.0, true));

    // ...and the pre-deload stalled pair must not re-trigger the fatigue
    // branch on the next check (the week branch is unaffected).
    assert!(!should_suggest_deload(&after_deload, &s));

    // Once a NEWER non-deload session is logged and stalls again vs the
    // prior same-template session, the fatigue branch may suggest again.
    let mut stalled_again = after_deload.clone();
    stalled_again.push(session_tpl("s4", "push_a", 4, 22, Some(5), 850.0, false));
    assert!(should_suggest_deload(&stalled_again, &s));
}

#[test]
fn test_ignores_dropsets_and_uses_modal_top_weight_instead_of_last_set() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let p = planned(3, 8, 10);
    let mut drop = logged("press", 4, 20.0, 12, 0, false);
    drop.set_type = SetType::DropSet;
    let history = vec![
        logged("press", 1, 35.0, 9, 1, false),
        logged("press", 2, 35.0, 9, 1, false),
        logged("press", 3, 35.0, 8, 1, false),
        drop,
    ];

    let rec = recommend_next_target(
        &ex,
        &p,
        std::slice::from_ref(&history),
        false,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(rec.suggested_weight_lbs, 35.0);

    // Also verify auto_classify_set tags a lighter trailing set as DropSet.
    let prior = vec![
        logged("press", 1, 35.0, 9, 1, false),
        logged("press", 2, 35.0, 9, 1, false),
    ];
    let mut candidate = logged("press", 3, 20.0, 12, 0, false);
    auto_classify_set(&mut candidate, &prior);
    assert_eq!(candidate.set_type, SetType::DropSet);
}

#[test]
fn test_requires_full_target_sets_before_level_up() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let p = planned(4, 8, 10);
    let history = vec![logged("press", 1, 25.0, 10, 2, false)];

    let rec = recommend_next_target(
        &ex,
        &p,
        std::slice::from_ref(&history),
        false,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(rec.suggested_weight_lbs, 25.0);
    assert_ne!(rec.badge.as_deref(), Some("LEVEL UP DIAL"));
}

#[test]
fn test_mid_set_weight_drop_credits_top_prefix_only() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let p = planned(3, 8, 10);
    let mut s1 = logged("press", 1, 30.0, 10, 1, false);
    s1.rep_segments = vec![
        RepSegment {
            weight_lbs: 30.0,
            added_weight_lbs: None,
            reps: 5,
            failed_reps: 0,
            break_after_sec: Some(10),
        },
        RepSegment {
            weight_lbs: 20.0,
            added_weight_lbs: None,
            reps: 5,
            failed_reps: 0,
            break_after_sec: None,
        },
    ];
    let mut s2 = s1.clone();
    s2.set_number = 2;
    let mut s3 = s1.clone();
    s3.set_number = 3;

    let rec = recommend_next_target(&ex, &p, &[vec![s1, s2, s3]], false, &settings(180.0), ts(8));
    assert_eq!(rec.suggested_weight_lbs, 30.0);
    assert_ne!(rec.badge.as_deref(), Some("LEVEL UP DIAL"));
}

#[test]
fn test_intra_set_breaks_hold_weight_with_consolidate_advice() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let p = planned(3, 8, 10);
    let mut s1 = logged("press", 1, 25.0, 10, 1, false);
    s1.rep_segments = vec![
        RepSegment {
            weight_lbs: 25.0,
            added_weight_lbs: None,
            reps: 6,
            failed_reps: 0,
            break_after_sec: Some(15),
        },
        RepSegment {
            weight_lbs: 25.0,
            added_weight_lbs: None,
            reps: 4,
            failed_reps: 0,
            break_after_sec: None,
        },
    ];
    let mut s2 = s1.clone();
    s2.set_number = 2;
    let mut s3 = s1.clone();
    s3.set_number = 3;

    let rec = recommend_next_target(&ex, &p, &[vec![s1, s2, s3]], false, &settings(180.0), ts(8));
    assert_eq!(rec.suggested_weight_lbs, 25.0);
    assert!(
        rec.advice.to_lowercase().contains("unbroken")
            || rec.advice.to_lowercase().contains("break"),
        "expected unbroken consolidation advice, got: {}",
        rec.advice
    );
}

#[test]
fn test_rest_above_150pct_holds_weight_and_short_rest_avoids_stall() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let mut p = planned(3, 8, 10);
    p.rest_seconds = 90;

    // Long rest (> 135s) at rep_max holds weight.
    let mut long_rest_sets = vec![
        logged("press", 1, 25.0, 10, 2, false),
        logged("press", 2, 25.0, 10, 2, false),
        logged("press", 3, 25.0, 10, 2, false),
    ];
    for s in &mut long_rest_sets {
        s.rest_before_sec = Some(150);
    }
    let rec_long =
        recommend_next_target(&ex, &p, &[long_rest_sets], false, &settings(180.0), ts(8));
    assert_eq!(rec_long.suggested_weight_lbs, 25.0);
    assert!(rec_long.advice.to_lowercase().contains("rest"));

    // Short rest (< 63s) with RIR 0 and reps < rep_min avoids HOLD & RECOVER.
    let mut short_rest_sets = vec![
        logged("press", 1, 25.0, 9, 0, false),
        logged("press", 2, 25.0, 7, 0, false),
        logged("press", 3, 25.0, 6, 0, false),
    ];
    for s in &mut short_rest_sets {
        s.rest_before_sec = Some(50);
    }
    let rec_short =
        recommend_next_target(&ex, &p, &[short_rest_sets], false, &settings(180.0), ts(8));
    assert_ne!(rec_short.badge.as_deref(), Some("HOLD & RECOVER"));
}

#[test]
fn test_per_set_targets_reflect_natural_fatigue_and_adaptive_sets() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let p = planned(3, 8, 10);

    // [10, 9, 8] -> per-set targets [10, 10, 9] (advancing lagging sets, not flattening Set 1).
    let history = vec![
        logged("press", 1, 25.0, 10, 1, false),
        logged("press", 2, 25.0, 9, 1, false),
        logged("press", 3, 25.0, 8, 1, false),
    ];
    let rec = recommend_next_target(
        &ex,
        &p,
        std::slice::from_ref(&history),
        false,
        &settings(180.0),
        ts(8),
    );
    let target_reps: Vec<u16> = rec.set_targets.iter().map(|t| t.target_reps).collect();
    assert_eq!(target_reps, vec![10, 10, 9]);

    // avg_rir >= 2 across all sets ramps suggested_sets +1 (up to 5).
    let high_rir = vec![
        logged("press", 1, 25.0, 9, 2, false),
        logged("press", 2, 25.0, 9, 2, false),
        logged("press", 3, 25.0, 8, 3, false),
    ];
    let rec_ramp = recommend_next_target(&ex, &p, &[high_rir], false, &settings(180.0), ts(8));
    assert_eq!(rec_ramp.suggested_sets, 4);

    // avg_rir == 0 with >30% drop-off trims -1 set (floor 2).
    let crashed = vec![
        logged("press", 1, 25.0, 10, 0, false),
        logged("press", 2, 25.0, 8, 0, false),
        logged("press", 3, 25.0, 6, 0, false),
    ];
    let rec_trim = recommend_next_target(&ex, &p, &[crashed], false, &settings(180.0), ts(8));
    assert_eq!(rec_trim.suggested_sets, 2);
}

#[test]
fn test_large_dial_jump_requires_rir2_or_two_sessions() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let p = planned(3, 8, 10);

    // 25 -> 30 is a 20% jump. 1 session at RIR 1 holds at 25.0.
    let s1 = vec![
        logged("press", 1, 25.0, 10, 1, false),
        logged("press", 2, 25.0, 10, 1, false),
        logged("press", 3, 25.0, 10, 1, false),
    ];
    let rec_one = recommend_next_target(
        &ex,
        &p,
        std::slice::from_ref(&s1),
        false,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(rec_one.suggested_weight_lbs, 25.0);

    // 2 consecutive qualifying sessions at 25.0 -> bumps to 30.0.
    let rec_two = recommend_next_target(&ex, &p, &[s1.clone(), s1], false, &settings(180.0), ts(8));
    assert_eq!(rec_two.suggested_weight_lbs, 30.0);
}

#[test]
fn test_ceiling_52_5_progresses_through_tiers_across_sessions() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let p = planned(3, 8, 10);
    let qualifying = vec![
        logged("press", 1, 52.5, 10, 1, false),
        logged("press", 2, 52.5, 10, 1, false),
        logged("press", 3, 52.5, 10, 1, false),
    ];

    let t1 = recommend_next_target(
        &ex,
        &p,
        std::slice::from_ref(&qualifying),
        false,
        &settings(180.0),
        ts(8),
    );
    let t2 = recommend_next_target(
        &ex,
        &p,
        &[qualifying.clone(), qualifying.clone()],
        false,
        &settings(180.0),
        ts(8),
    );
    let t3 = recommend_next_target(
        &ex,
        &p,
        &[qualifying.clone(), qualifying.clone(), qualifying.clone()],
        false,
        &settings(180.0),
        ts(8),
    );
    let t4 = recommend_next_target(
        &ex,
        &p,
        &[
            qualifying.clone(),
            qualifying.clone(),
            qualifying.clone(),
            qualifying,
        ],
        false,
        &settings(180.0),
        ts(8),
    );

    assert!(t1.set_targets.iter().all(|t| t.tempo.contains("4-1-1-0")));
    assert!(t2.set_targets.iter().all(|t| t.tempo.contains("2s pause")));
    assert!(t3.set_targets.iter().all(|t| t.rep_max > p.rep_max));
    assert_eq!(t4.suggested_sets, 4);
    assert_ne!(t1.advice, t2.advice);
    assert_ne!(t2.advice, t3.advice);
    assert_ne!(t3.advice, t4.advice);
}

#[test]
fn test_bodyweight_added_load_persisted_and_progressed() {
    let ex = exercise("dips", LoadType::Bodyweight);
    let p = planned(4, 8, 10);

    let mut s1 = logged("dips", 1, 180.0, 10, 1, false);
    s1.added_weight_lbs = Some(10.0);
    let mut s2 = s1.clone();
    s2.set_number = 2;
    let mut s3 = s1.clone();
    s3.set_number = 3;
    let mut s4 = s1.clone();
    s4.set_number = 4;

    let rec = recommend_next_target(
        &ex,
        &p,
        &[vec![s1, s2, s3, s4]],
        false,
        &settings(180.0),
        ts(8),
    );
    assert_eq!(rec.suggested_added_weight_lbs, Some(12.5));
}

#[test]
fn test_detraining_after_14_days_steps_down_one_notch() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let p = planned(3, 8, 10);
    // logged() uses ts(7); now = ts(22) is 15 days later (> 14 days).
    let history = vec![
        logged("press", 1, 30.0, 9, 1, false),
        logged("press", 2, 30.0, 9, 1, false),
        logged("press", 3, 30.0, 9, 1, false),
    ];

    let rec = recommend_next_target(&ex, &p, &[history], false, &settings(180.0), ts(22));
    assert_eq!(rec.suggested_weight_lbs, 25.0);
    assert_ne!(rec.advice, "");
}

#[test]
fn test_adapt_next_set_auto_drops_on_failure_and_adds_rest_on_breaks() {
    let ex = exercise("press", LoadType::DumbbellPerHand);
    let next_target = SetTarget {
        set_number: 2,
        weight_lbs: 25.0,
        added_weight_lbs: None,
        rep_min: 8,
        rep_max: 10,
        target_reps: 9,
        target_rir: 1,
        rest_seconds: 90,
        tempo: "3-1-1-0".to_string(),
    };

    // RIR 0 strictly below rep_min -> -1 dial notch (25.0 -> 22.5).
    let failed = logged("press", 1, 25.0, 6, 0, false);
    let adj_fail = adapt_next_set(&ex, &next_target, &failed, &settings(180.0));
    assert_eq!(adj_fail.suggested_weight_lbs, 22.5);
    assert_ne!(adj_fail.advice, "");

    // Intra-set breaks while hitting >= rep_min -> keep weight, +30s rest.
    let mut broken = logged("press", 1, 25.0, 9, 1, false);
    broken.rep_segments = vec![
        RepSegment {
            weight_lbs: 25.0,
            added_weight_lbs: None,
            reps: 5,
            failed_reps: 0,
            break_after_sec: Some(15),
        },
        RepSegment {
            weight_lbs: 25.0,
            added_weight_lbs: None,
            reps: 4,
            failed_reps: 0,
            break_after_sec: None,
        },
    ];
    let adj_break = adapt_next_set(&ex, &next_target, &broken, &settings(180.0));
    assert_eq!(adj_break.suggested_weight_lbs, 25.0);
    assert_eq!(adj_break.suggested_rest_sec, 120);
    assert_ne!(adj_break.advice, "");
}

#[test]
fn test_deload_uses_training_weeks_and_stays_active_for_full_rotation() {
    let mut s = settings(180.0);
    s.split_mode = SplitMode::FourDay;
    s.deload_frequency_weeks = 6;

    // 24 completed non-deload sessions = 6 training weeks on FourDay -> triggers deload.
    let mut sessions: Vec<WorkoutSession> = (1..=24)
        .map(|i| {
            session(
                &format!("s{i}"),
                ((i - 1) / 4) + 1,
                (i % 28) + 1,
                Some(3),
                1000.0,
            )
        })
        .collect();
    assert!(should_suggest_deload(&sessions, &s));

    // 1 completed deload session -> rotation_length is 4, so deload stays active.
    sessions.push(session_tpl("d1", "push_a", 7, 26, Some(2), 500.0, true));
    let state_partial: TrainingWeekState = training_week_state(&sessions, &s);
    assert!(state_partial.is_deload_cycle_active);
    assert_eq!(state_partial.deload_sessions_completed_in_cycle, 1);
    assert_eq!(state_partial.rotation_length, 4);
    assert!(should_suggest_deload(&sessions, &s));

    // Completing all 4 deload sessions resets current_week == 1 and should_suggest_deload == false.
    sessions.push(session_tpl("d2", "pull_a", 7, 27, Some(2), 500.0, true));
    sessions.push(session_tpl("d3", "push_b", 7, 28, Some(2), 500.0, true));
    sessions.push(session_tpl("d4", "pull_b", 7, 29, Some(2), 500.0, true));
    let state_done = training_week_state(&sessions, &s);
    assert!(!state_done.is_deload_cycle_active);
    assert_eq!(state_done.current_week, 1);
    assert!(!should_suggest_deload(&sessions, &s));
}
