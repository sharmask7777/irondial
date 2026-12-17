use chrono::{DateTime, Duration, TimeZone, Utc};
use iron_core::analytics::{
    best_estimated_1rm, estimate_1rm, session_tonnage, total_hold_seconds, weekly_muscle_sets,
    weekly_muscle_sets_from_sets,
};
use iron_core::db::SessionDetail;
use iron_core::models::{
    BenchAngle, DipBarHeight, ExerciseDefinition, KneeLoad, LoadType, LoggedSet, MuscleGroup,
    RecoveryZone, RepSegment, SetType, WorkoutSession,
};
use iron_core::recovery::{compute_muscle_recovery, compute_muscle_recovery_from_sets};

const ALL_MUSCLES: [MuscleGroup; 17] = [
    MuscleGroup::ChestUpper,
    MuscleGroup::ChestMid,
    MuscleGroup::ChestLower,
    MuscleGroup::Lats,
    MuscleGroup::UpperBack,
    MuscleGroup::Traps,
    MuscleGroup::FrontDelts,
    MuscleGroup::SideDelts,
    MuscleGroup::RearDelts,
    MuscleGroup::Biceps,
    MuscleGroup::Triceps,
    MuscleGroup::Forearms,
    MuscleGroup::Core,
    MuscleGroup::Calves,
    MuscleGroup::Glutes,
    MuscleGroup::Hamstrings,
    MuscleGroup::Quads,
];

fn now() -> DateTime<Utc> {
    Utc.with_ymd_and_hms(2026, 12, 14, 10, 0, 0).unwrap()
}

fn hours_ago(hours: i64) -> DateTime<Utc> {
    now() - Duration::hours(hours)
}

fn exercise(
    id: &str,
    load_type: LoadType,
    primary: Vec<MuscleGroup>,
    secondary: Vec<MuscleGroup>,
) -> ExerciseDefinition {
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
        primary_muscles: primary,
        secondary_muscles: secondary,
        tempo: "3-1-1-0".to_string(),
        form_cues: vec!["Feet flat and relaxed; zero leg drive.".to_string()],
        swap_group_id: "horiz_push".to_string(),
        svg_pose_key: id.to_string(),
    }
}

/// A working (non-warmup) set at `completed_at`, 20 lb x 10 reps.
fn set_at(id: &str, exercise_id: &str, completed_at: DateTime<Utc>) -> LoggedSet {
    set_full(id, exercise_id, completed_at, 20.0, 10, false, None)
}

#[allow(clippy::too_many_arguments)]
fn set_full(
    id: &str,
    exercise_id: &str,
    completed_at: DateTime<Utc>,
    weight_lbs: f64,
    reps: u32,
    is_warmup: bool,
    swapped_from_id: Option<&str>,
) -> LoggedSet {
    LoggedSet {
        id: id.to_string(),
        session_id: "session-1".to_string(),
        exercise_id: exercise_id.to_string(),
        swapped_from_id: swapped_from_id.map(str::to_string),
        exercise_order: 1,
        set_number: 1,
        weight_lbs,
        reps,
        rir: 1,
        is_warmup,
        completed_at,
        set_type: if is_warmup {
            iron_core::models::SetType::Warmup
        } else {
            iron_core::models::SetType::Working
        },
        added_weight_lbs: None,
        rest_before_sec: None,
        set_duration_sec: None,
        rep_segments: Vec::new(),
    }
}

fn detail(id: &str, sets: Vec<LoggedSet>) -> SessionDetail {
    SessionDetail {
        session: WorkoutSession {
            id: id.to_string(),
            template_id: "push_a".to_string(),
            started_at: hours_ago(24 * 30),
            ended_at: Some(now()),
            week_number: 1,
            is_deload: false,
            is_express: false,
            total_volume_lbs: 0.0,
            perceived_fatigue: None,
            notes: None,
        },
        sets,
    }
}

fn press() -> ExerciseDefinition {
    exercise(
        "press",
        LoadType::DumbbellPerHand,
        vec![MuscleGroup::ChestMid],
        vec![MuscleGroup::FrontDelts, MuscleGroup::Triceps],
    )
}

fn row() -> ExerciseDefinition {
    exercise(
        "row",
        LoadType::DumbbellPerHand,
        vec![MuscleGroup::Lats],
        vec![MuscleGroup::Biceps],
    )
}

fn assert_close(actual: f64, expected: f64) {
    assert!(
        (actual - expected).abs() < 1e-9,
        "expected {expected}, got {actual}"
    );
}

#[test]
fn test_muscle_recovery_decay_zones() {
    let exercises = vec![press(), row()];
    let at = now();

    // --- Zone boundaries for a single primary set (SPEC S5.3.3) ---
    // <24h Fatigued, 24h..48h Recovering, >=48h Ready (exact bounds included).
    for (age_hours, expected) in [
        (0, RecoveryZone::Fatigued),
        (1, RecoveryZone::Fatigued),
        (23, RecoveryZone::Fatigued),
        (24, RecoveryZone::Recovering),
        (47, RecoveryZone::Recovering),
        (48, RecoveryZone::Ready),
        (49, RecoveryZone::Ready),
    ] {
        let sessions = vec![detail(
            "s1",
            vec![set_at("set-1", "press", hours_ago(age_hours))],
        )];
        let zones = compute_muscle_recovery(&sessions, &exercises, at);
        assert_eq!(
            zones[&MuscleGroup::ChestMid],
            expected,
            "primary set {age_hours}h ago"
        );
        // The returned map covers every MuscleGroup variant.
        assert_eq!(zones.len(), ALL_MUSCLES.len());
        for muscle in ALL_MUSCLES {
            assert!(zones.contains_key(&muscle), "missing {muscle:?}");
        }
    }

    // --- Untrained muscle is Ready; an empty history is all Ready ---
    let zones = compute_muscle_recovery(&[], &exercises, at);
    assert_eq!(zones.len(), ALL_MUSCLES.len());
    assert!(zones.values().all(|z| *z == RecoveryZone::Ready));

    let trained_chest_only = vec![detail("s1", vec![set_at("set-1", "press", hours_ago(1))])];
    let zones = compute_muscle_recovery(&trained_chest_only, &exercises, at);
    assert_eq!(zones[&MuscleGroup::ChestMid], RecoveryZone::Fatigued);
    assert_eq!(zones[&MuscleGroup::Calves], RecoveryZone::Ready);

    // --- Secondary 0.5 + 0.5 accumulation reaches the 1.0 threshold ---
    // Biceps is only secondary (row). Walked newest -> oldest, the stimulus
    // is the older set (30h ago) where the cumulative weight reaches 1.0,
    // so Biceps is Recovering -- not Fatigued from the 2h-old newest set.
    // Lats (primary of the same sets) reaches 1.0 at the newest set: Fatigued.
    let accumulated = vec![
        detail("s-recent", vec![set_at("set-new", "row", hours_ago(2))]),
        detail("s-older", vec![set_at("set-old", "row", hours_ago(30))]),
    ];
    let zones = compute_muscle_recovery(&accumulated, &exercises, at);
    assert_eq!(zones[&MuscleGroup::Biceps], RecoveryZone::Recovering);
    assert_eq!(zones[&MuscleGroup::Lats], RecoveryZone::Fatigued);

    // A single secondary set (0.5) never reaches 1.0: no qualifying
    // stimulus, so the muscle is Ready even though it was touched 2h ago.
    let single_secondary = vec![detail("s1", vec![set_at("set-1", "row", hours_ago(2))])];
    let zones = compute_muscle_recovery(&single_secondary, &exercises, at);
    assert_eq!(zones[&MuscleGroup::Biceps], RecoveryZone::Ready);
    assert_eq!(zones[&MuscleGroup::Lats], RecoveryZone::Fatigued);

    // --- Warmup sets are ignored ---
    let warmup_only = vec![detail(
        "s1",
        vec![set_full("w1", "press", hours_ago(1), 10.0, 10, true, None)],
    )];
    let zones = compute_muscle_recovery(&warmup_only, &exercises, at);
    assert_eq!(zones[&MuscleGroup::ChestMid], RecoveryZone::Ready);

    // A warmup 1h ago must not pull the stimulus forward from the working
    // set 30h ago.
    let warmup_plus_working = vec![detail(
        "s1",
        vec![
            set_full("w1", "press", hours_ago(1), 10.0, 10, true, None),
            set_at("set-1", "press", hours_ago(30)),
        ],
    )];
    let zones = compute_muscle_recovery(&warmup_plus_working, &exercises, at);
    assert_eq!(zones[&MuscleGroup::ChestMid], RecoveryZone::Recovering);

    // --- Sets older than the 72h scan window are ignored ---
    let stale = vec![detail("s1", vec![set_at("set-1", "press", hours_ago(73))])];
    let zones = compute_muscle_recovery(&stale, &exercises, at);
    assert_eq!(zones[&MuscleGroup::ChestMid], RecoveryZone::Ready);
}

#[test]
fn test_muscle_recovery_swapped_exercise_uses_swapped_to_definition() {
    // Planned "press" (ChestMid primary) was swapped to "dips" (Triceps
    // primary). The set records exercise_id="dips",
    // swapped_from_id=Some("press"): recovery must use the swapped-to
    // definition, so Triceps is Fatigued and ChestMid stays Ready.
    let exercises = vec![
        press(),
        exercise(
            "dips",
            LoadType::Bodyweight,
            vec![MuscleGroup::Triceps],
            vec![],
        ),
    ];
    let swapped_set = set_full(
        "set-1",
        "dips",
        hours_ago(1),
        180.0,
        10,
        false,
        Some("press"),
    );
    let sessions = vec![detail("s1", vec![swapped_set])];

    let zones = compute_muscle_recovery(&sessions, &exercises, now());

    assert_eq!(zones[&MuscleGroup::Triceps], RecoveryZone::Fatigued);
    assert_eq!(zones[&MuscleGroup::ChestMid], RecoveryZone::Ready);
}

#[test]
fn test_estimate_1rm_epley() {
    // reps == 1 returns the weight itself (not weight * (1 + 1/30)).
    assert_close(estimate_1rm(100.0, 1), 100.0);
    // Epley: weight * (1 + reps/30).
    assert_close(estimate_1rm(100.0, 10), 100.0 * (1.0 + 10.0 / 30.0));
    assert_close(estimate_1rm(100.0, 10), 133.333_333_333_333_34);
    assert_close(estimate_1rm(50.0, 5), 50.0 * (1.0 + 5.0 / 30.0));
    // No reps / no load estimate to nothing.
    assert_close(estimate_1rm(100.0, 0), 0.0);
}

#[test]
fn test_best_estimated_1rm_ignores_warmups() {
    let exercises = vec![press()];
    let sets = vec![
        // Warmup single at 100 lb must not count toward PR/history.
        set_full("w1", "press", hours_ago(1), 100.0, 1, true, None),
        set_full("s1", "press", hours_ago(1), 60.0, 1, false, None),
        set_full("s2", "press", hours_ago(1), 50.0, 10, false, None),
    ];
    let best = best_estimated_1rm(&exercises, &sets).expect("working sets present");
    // Max estimated 1RM wins, not the heaviest raw weight: 50x10 ~= 66.67.
    assert_close(best, 50.0 * (1.0 + 10.0 / 30.0));

    // Warmup-only history has no PR.
    let warmup_only = vec![set_full("w1", "press", hours_ago(1), 100.0, 1, true, None)];
    assert_eq!(best_estimated_1rm(&exercises, &warmup_only), None);
    assert_eq!(best_estimated_1rm(&exercises, &[]), None);
}

#[test]
fn test_best_estimated_1rm_skips_isometric_and_unknown() {
    // For IsometricSeconds sets `reps` stores seconds, not repetitions:
    // 180 lb x 40s must NOT produce a bogus ~420 lb estimated 1RM.
    // Sets whose exercise is absent from the catalog are skipped too.
    let exercises = vec![
        press(),
        exercise(
            "lsit",
            LoadType::IsometricSeconds,
            vec![MuscleGroup::Core],
            vec![],
        ),
    ];
    let iso_only = vec![set_full("s1", "lsit", hours_ago(1), 180.0, 40, false, None)];
    assert_eq!(best_estimated_1rm(&exercises, &iso_only), None);

    let unknown_only = vec![set_full("s2", "ghost", hours_ago(1), 200.0, 5, false, None)];
    assert_eq!(best_estimated_1rm(&exercises, &unknown_only), None);

    // Mixed with a real working set, iso/unknown sets are simply ignored.
    let mixed = vec![
        set_full("s1", "lsit", hours_ago(1), 180.0, 40, false, None),
        set_full("s2", "ghost", hours_ago(1), 200.0, 5, false, None),
        set_full("s3", "press", hours_ago(1), 50.0, 10, false, None),
    ];
    let best = best_estimated_1rm(&exercises, &mixed).expect("press working set present");
    assert_close(best, 50.0 * (1.0 + 10.0 / 30.0));
}

#[test]
fn test_session_tonnage_multipliers_and_hold_seconds() {
    let exercises = vec![
        exercise(
            "db_press",
            LoadType::DumbbellPerHand,
            vec![MuscleGroup::ChestMid],
            vec![],
        ),
        exercise(
            "pullover",
            LoadType::SingleDumbbell,
            vec![MuscleGroup::Lats],
            vec![],
        ),
        exercise(
            "dips",
            LoadType::Bodyweight,
            vec![MuscleGroup::Triceps],
            vec![],
        ),
        exercise(
            "lsit",
            LoadType::IsometricSeconds,
            vec![MuscleGroup::Core],
            vec![],
        ),
    ];
    let sets = vec![
        // DumbbellPerHand: 2x per-hand weight.
        set_full("s1", "db_press", hours_ago(1), 20.0, 10, false, None),
        // SingleDumbbell: 1x.
        set_full("s2", "pullover", hours_ago(1), 30.0, 10, false, None),
        // Bodyweight: 1x the stored bodyweight load.
        set_full("s3", "dips", hours_ago(1), 180.0, 10, false, None),
        // IsometricSeconds: 0 tonnage, tracked as hold seconds instead.
        set_full("s4", "lsit", hours_ago(1), 180.0, 40, false, None),
        set_full("s5", "lsit", hours_ago(1), 180.0, 30, false, None),
        // Unknown exercise id contributes nothing.
        set_full("s6", "ghost", hours_ago(1), 999.0, 99, false, None),
    ];

    // 20*10*2 + 30*10*1 + 180*10*1 + 0 + 0 = 400 + 300 + 1800.
    assert_close(session_tonnage(&exercises, &sets), 2500.0);
    // Hold seconds sum reps of isometric sets only (40 + 30).
    assert_eq!(total_hold_seconds(&exercises, &sets), 70);

    // Without the isometric sets no hold time accrues.
    let lifts_only: Vec<LoggedSet> = sets
        .iter()
        .filter(|s| s.exercise_id != "lsit")
        .cloned()
        .collect();
    assert_eq!(total_hold_seconds(&exercises, &lifts_only), 0);
    assert_close(session_tonnage(&exercises, &[]), 0.0);

    // Warmup sets are excluded internally (like every other analytics
    // helper), so callers can pass a session's full set list safely.
    let warmup_only = vec![set_full(
        "w1",
        "db_press",
        hours_ago(1),
        10.0,
        10,
        true,
        None,
    )];
    assert_close(session_tonnage(&exercises, &warmup_only), 0.0);
    let warmup_hold = vec![set_full("w2", "lsit", hours_ago(1), 180.0, 45, true, None)];
    assert_eq!(total_hold_seconds(&exercises, &warmup_hold), 0);
}

#[test]
fn test_new_muscle_groups_in_recovery_and_weekly_maps() {
    let exercises = vec![
        exercise(
            "hip_ext",
            LoadType::SingleDumbbell,
            vec![MuscleGroup::Glutes],
            vec![MuscleGroup::Hamstrings],
        ),
        exercise(
            "slr",
            LoadType::Bodyweight,
            vec![MuscleGroup::Quads],
            vec![MuscleGroup::Core],
        ),
    ];
    let sets = vec![
        set_at("h1", "hip_ext", hours_ago(2)),
        set_at("h2", "hip_ext", hours_ago(2)),
        set_at("q1", "slr", hours_ago(26)),
    ];
    let sessions = vec![detail("s1", sets)];

    let zones = compute_muscle_recovery(&sessions, &exercises, now());
    assert_eq!(zones.len(), 17);
    for muscle in [
        MuscleGroup::Glutes,
        MuscleGroup::Hamstrings,
        MuscleGroup::Quads,
    ] {
        assert!(zones.contains_key(&muscle), "missing {muscle:?}");
    }
    assert_eq!(zones[&MuscleGroup::Glutes], RecoveryZone::Fatigued);
    assert_eq!(zones[&MuscleGroup::Hamstrings], RecoveryZone::Fatigued);
    assert_eq!(zones[&MuscleGroup::Quads], RecoveryZone::Recovering);
    assert_eq!(zones[&MuscleGroup::Core], RecoveryZone::Ready);

    let weekly = weekly_muscle_sets(&sessions, &exercises, now());
    assert_eq!(weekly.len(), 17);
    assert_close(weekly[&MuscleGroup::Glutes], 2.0);
    assert_close(weekly[&MuscleGroup::Hamstrings], 1.0);
    assert_close(weekly[&MuscleGroup::Quads], 1.0);
    assert_close(weekly[&MuscleGroup::Core], 0.5);
}

#[test]
fn test_weekly_muscle_sets_rolling_window() {
    let exercises = vec![
        press(),
        exercise(
            "curl",
            LoadType::DumbbellPerHand,
            vec![MuscleGroup::Biceps],
            vec![MuscleGroup::Forearms],
        ),
    ];
    let sets = vec![
        set_at("p1", "press", hours_ago(1)),
        set_at("p2", "press", hours_ago(24 * 3)),
        // Exactly 7 days ago is inside the rolling window (inclusive bound).
        set_at("p3", "press", now() - Duration::days(7)),
        // 8 days ago is outside.
        set_at("p4", "press", hours_ago(24 * 8)),
        // After `now` is outside.
        set_at("p5", "press", now() + Duration::hours(1)),
        // Warmup sets are excluded from weekly working volume.
        set_full("w1", "press", hours_ago(1), 10.0, 10, true, None),
        set_at("c1", "curl", hours_ago(2)),
    ];
    let sessions = vec![detail("s1", sets)];

    let weekly = weekly_muscle_sets(&sessions, &exercises, now());

    // Every muscle is present, untrained ones at 0.0.
    assert_eq!(weekly.len(), ALL_MUSCLES.len());
    // 3 press sets inside the window: 3 * 1.0 primary.
    assert_close(weekly[&MuscleGroup::ChestMid], 3.0);
    // Secondary contributions at 0.5 each: 3 * 0.5.
    assert_close(weekly[&MuscleGroup::FrontDelts], 1.5);
    assert_close(weekly[&MuscleGroup::Triceps], 1.5);
    assert_close(weekly[&MuscleGroup::Biceps], 1.0);
    assert_close(weekly[&MuscleGroup::Forearms], 0.5);
    assert_close(weekly[&MuscleGroup::Calves], 0.0);
}

#[test]
fn test_from_sets_variants_match_session_detail_variants() {
    // The flat-set-list entry points must give identical results to the
    // SessionDetail variants on the same fixture.
    let exercises = vec![press(), row()];
    let sets = vec![
        set_at("p1", "press", hours_ago(1)),
        set_at("p2", "press", hours_ago(30)),
        set_at("r1", "row", hours_ago(2)),
    ];
    let sessions = vec![detail("s1", sets.clone())];

    // Recovery: direct expectations plus map equality with the grouped call.
    let from_sets = compute_muscle_recovery_from_sets(&sets, &exercises, now());
    let from_details = compute_muscle_recovery(&sessions, &exercises, now());
    assert_eq!(from_sets, from_details);
    assert_eq!(from_sets[&MuscleGroup::ChestMid], RecoveryZone::Fatigued);
    // FrontDelts is secondary for press: 0.5 (1h ago) + 0.5 (30h ago)
    // reaches 1.0 at the older set.
    assert_eq!(
        from_sets[&MuscleGroup::FrontDelts],
        RecoveryZone::Recovering
    );
    assert_eq!(from_sets[&MuscleGroup::Triceps], RecoveryZone::Recovering);
    assert_eq!(from_sets[&MuscleGroup::Lats], RecoveryZone::Fatigued);
    // Biceps is only secondary (one row set: 0.5 < 1.0) -> Ready.
    assert_eq!(from_sets[&MuscleGroup::Biceps], RecoveryZone::Ready);
    assert_eq!(from_sets.len(), ALL_MUSCLES.len());

    // Weekly sets: direct expectations plus map equality.
    let weekly_from_sets = weekly_muscle_sets_from_sets(&sets, &exercises, now());
    let weekly_from_details = weekly_muscle_sets(&sessions, &exercises, now());
    assert_eq!(weekly_from_sets, weekly_from_details);
    assert_close(weekly_from_sets[&MuscleGroup::ChestMid], 2.0);
    assert_close(weekly_from_sets[&MuscleGroup::FrontDelts], 1.0);
    assert_close(weekly_from_sets[&MuscleGroup::Triceps], 1.0);
    assert_close(weekly_from_sets[&MuscleGroup::Lats], 1.0);
    assert_close(weekly_from_sets[&MuscleGroup::Biceps], 0.5);
    assert_close(weekly_from_sets[&MuscleGroup::Calves], 0.0);
    assert_eq!(weekly_from_sets.len(), ALL_MUSCLES.len());
}

#[test]
fn test_session_tonnage_sums_rep_segments_for_drop_set() {
    let exercises = vec![press()];
    let mut multi_seg_set = set_full("s1", "press", hours_ago(1), 30.0, 10, false, None);
    multi_seg_set.rep_segments = vec![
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

    let mut drop_set = set_full("s2", "press", hours_ago(1), 15.0, 8, false, None);
    drop_set.set_type = SetType::DropSet;

    let mut warmup_set = set_full("s3", "press", hours_ago(1), 10.0, 10, true, None);
    warmup_set.set_type = SetType::Warmup;

    // Multi-segment: (30*5 + 20*5) * 2 = 500.0
    assert_close(session_tonnage(&exercises, &[multi_seg_set.clone()]), 500.0);

    // Multi-segment + DropSet (15*8*2 = 240.0) + Warmup (excluded) = 740.0
    assert_close(
        session_tonnage(&exercises, &[multi_seg_set, drop_set, warmup_set]),
        740.0,
    );
}

#[test]
fn test_best_estimated_1rm_evaluates_per_segment_and_skips_bodyweight_zero() {
    let bw = exercise(
        "dips",
        LoadType::Bodyweight,
        vec![MuscleGroup::ChestLower],
        vec![MuscleGroup::Triceps],
    );
    let iso = exercise(
        "plank",
        LoadType::IsometricSeconds,
        vec![MuscleGroup::Core],
        vec![],
    );
    let exercises = vec![press(), bw, iso];

    let mut multi_seg_set = set_full("s1", "press", hours_ago(1), 30.0, 10, false, None);
    multi_seg_set.rep_segments = vec![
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

    // max(estimate_1rm(30, 5), estimate_1rm(20, 5)) = max(35.0, 23.333...) = 35.0
    // (never 30 * (1 + 10/30) = 40.0)
    let best = best_estimated_1rm(&exercises, &[multi_seg_set]).unwrap();
    assert_close(best, 35.0);

    // Bodyweight with weight_lbs == 0.0 and IsometricSeconds are skipped -> None
    let bw_zero = set_full("bw1", "dips", hours_ago(1), 0.0, 12, false, None);
    let iso_set = set_full("iso1", "plank", hours_ago(1), 180.0, 45, false, None);
    assert_eq!(best_estimated_1rm(&exercises, &[bw_zero, iso_set]), None);
}

#[test]
fn test_weekly_sets_and_recovery_include_dropsets_and_exclude_warmups() {
    let exercises = vec![press()];
    let mut drop_set = set_full("d1", "press", hours_ago(2), 15.0, 10, false, None);
    drop_set.set_type = SetType::DropSet;

    let mut warmup_set = set_full("w1", "press", hours_ago(1), 10.0, 10, false, None);
    // Even if is_warmup was false, SetType::Warmup must be excluded.
    warmup_set.set_type = SetType::Warmup;

    let sets = vec![drop_set, warmup_set];
    let weekly = weekly_muscle_sets_from_sets(&sets, &exercises, now());
    assert_close(weekly[&MuscleGroup::ChestMid], 1.0);
    assert_close(weekly[&MuscleGroup::FrontDelts], 0.5);
    assert_close(weekly[&MuscleGroup::Triceps], 0.5);

    let recovery = compute_muscle_recovery_from_sets(&sets, &exercises, now());
    assert_eq!(recovery[&MuscleGroup::ChestMid], RecoveryZone::Fatigued);
    assert_eq!(recovery[&MuscleGroup::FrontDelts], RecoveryZone::Ready);
}
