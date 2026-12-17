use chrono::{DateTime, Utc};
use iron_bridge::api::{
    adapt_next_set, best_1rm_for_exercise, compute_readiness, create_session, delete_session,
    delete_set, export_backup, export_csv, finish_session, get_checkin, get_settings,
    import_backup, init_db, list_bodyweight, list_checkins, list_exercises, list_measurements,
    list_sessions, list_templates, load_session, log_bodyweight, log_checkin, log_set,
    recommendation_for_exercise, recommendation_for_template, recovery_map, save_settings,
    should_suggest_deload, swap_candidates, todays_recommendation, tracker_streak,
    training_week_state, update_set, upsert_measurement, warmup_sets_for_first_exercise,
    weekly_muscle_sets, AppState, BridgeError, TodayWorkout,
};
use iron_core::models::{
    DayCheckin, LoggedSet, Measurement, MeasurementSite, MuscleGroup, ReadinessBand, RecoveryZone,
    RepSegment, SetTarget, SetType, SplitMode, UserSettings, WeightUnit, WorkoutSession,
};
use iron_core::portability::CSV_HEADER;
use std::collections::HashSet;
use std::path::PathBuf;

fn ts(s: &str) -> DateTime<Utc> {
    DateTime::parse_from_rfc3339(s).unwrap().with_timezone(&Utc)
}

fn temp_db_path(tag: &str) -> PathBuf {
    std::env::temp_dir().join(format!(
        "irondial-bridge-test-{tag}-{}.sqlite",
        uuid::Uuid::new_v4()
    ))
}

fn cleanup(path: &PathBuf) {
    let _ = std::fs::remove_file(path);
    for suffix in ["-wal", "-shm", "-journal"] {
        let _ = std::fs::remove_file(format!("{}{}", path.display(), suffix));
    }
}

fn session(id: &str, template_id: &str, started_at: &str, week_number: u32) -> WorkoutSession {
    WorkoutSession {
        id: id.to_string(),
        template_id: template_id.to_string(),
        started_at: ts(started_at),
        ended_at: None,
        week_number,
        is_deload: false,
        is_express: false,
        total_volume_lbs: 0.0,
        perceived_fatigue: None,
        notes: None,
    }
}

#[allow(clippy::too_many_arguments)]
fn logged_set(
    id: &str,
    session_id: &str,
    exercise_id: &str,
    exercise_order: u32,
    set_number: u32,
    weight_lbs: f64,
    reps: u32,
    rir: u8,
    is_warmup: bool,
    completed_at: DateTime<Utc>,
) -> LoggedSet {
    LoggedSet {
        id: id.to_string(),
        session_id: session_id.to_string(),
        exercise_id: exercise_id.to_string(),
        swapped_from_id: None,
        exercise_order,
        set_number,
        weight_lbs,
        reps,
        rir,
        is_warmup,
        completed_at,
        set_type: if is_warmup {
            SetType::Warmup
        } else {
            SetType::Working
        },
        added_weight_lbs: None,
        rest_before_sec: None,
        set_duration_sec: None,
        rep_segments: vec![RepSegment {
            weight_lbs,
            added_weight_lbs: None,
            reps,
            failed_reps: 0,
            break_after_sec: None,
        }],
    }
}

/// Create + finish a session for `template_id` with the given sets. Bridge
/// `finish_session` computes the tonnage itself.
fn complete_session(
    state: &AppState,
    id: &str,
    template_id: &str,
    started_at: &str,
    ended_at: &str,
    sets: &[LoggedSet],
) {
    create_session(state, session(id, template_id, started_at, 1)).unwrap();
    for set in sets {
        log_set(state, set.clone()).unwrap();
    }
    finish_session(
        state,
        id.to_string(),
        ts(ended_at),
        Some(2),
        Some("done".to_string()),
    )
    .unwrap();
}

#[test]
fn test_bridge_init_seeds_and_settings_roundtrip() {
    let path = temp_db_path("init-seed-settings");
    let state = init_db(path.to_string_lossy().into_owned()).unwrap();

    assert_eq!(list_exercises(&state).unwrap().len(), 33, "33 exercises");
    assert_eq!(list_templates(&state).unwrap().len(), 8, "8 templates");
    assert_eq!(get_settings(&state).unwrap(), UserSettings::default());

    let custom = UserSettings {
        unit: WeightUnit::Kg,
        bodyweight_lbs: 180.0,
        split_mode: SplitMode::ThreeDay,
        express_mode_default: true,
        include_optional_calves: true,
        deload_frequency_weeks: 4,
        haptics_enabled: false,
        sound_enabled: false,
        rest_compound_sec: 90,
        rest_isolation_sec: 45,
        dial_increments_lbs: vec![5.0, 10.0, 15.0],
        sleep_target_minutes: 480,
        rotation_order: vec![],
        include_lower_body_day: false,
    };
    save_settings(&state, custom.clone()).unwrap();
    assert_eq!(get_settings(&state).unwrap(), custom);
    drop(state);
    cleanup(&path);
}

#[test]
fn test_bridge_create_log_finish_computes_tonnage() {
    let state = AppState::open_in_memory().unwrap();
    create_session(
        &state,
        session("s-tonnage", "push_a", "2026-12-10T10:00:00Z", 1),
    )
    .unwrap();
    // Warmup set must not count toward tonnage (core excludes warmups).
    log_set(
        &state,
        logged_set(
            "w1",
            "s-tonnage",
            "flat_db_press",
            1,
            1,
            10.0,
            10,
            2,
            true,
            ts("2026-12-10T10:05:00Z"),
        ),
    )
    .unwrap();
    for n in 1..=2u32 {
        log_set(
            &state,
            logged_set(
                &format!("p{n}"),
                "s-tonnage",
                "flat_db_press",
                1,
                n + 1,
                20.0,
                10,
                1,
                false,
                ts("2026-12-10T10:10:00Z"),
            ),
        )
        .unwrap();
    }
    log_set(
        &state,
        logged_set(
            "t1",
            "s-tonnage",
            "flat_db_skullcrusher",
            5,
            1,
            10.0,
            10,
            1,
            false,
            ts("2026-12-10T10:20:00Z"),
        ),
    )
    .unwrap();

    let finished = finish_session(
        &state,
        "s-tonnage".to_string(),
        ts("2026-12-10T11:00:00Z"),
        Some(3),
        Some("felt strong".to_string()),
    )
    .unwrap();

    // DumbbellPerHand tonnage = 2 x per-hand weight:
    // press 2 sets x (20*10*2)=800, skullcrusher 10*10*2=200, warmup 0.
    assert_eq!(finished.total_volume_lbs, 1000.0);
    assert_eq!(finished.perceived_fatigue, Some(3));
    let detail = load_session(&state, "s-tonnage".to_string()).unwrap();
    assert_eq!(detail.session, finished);
    assert_eq!(detail.sets.len(), 4);
    assert_eq!(list_sessions(&state).unwrap().len(), 1);
}

#[test]
fn test_bridge_update_delete_set_and_delete_session() {
    let state = AppState::open_in_memory().unwrap();
    create_session(
        &state,
        session("s-mut", "push_a", "2026-12-10T10:00:00Z", 1),
    )
    .unwrap();
    for n in 1..=3u32 {
        log_set(
            &state,
            logged_set(
                &format!("m{n}"),
                "s-mut",
                "flat_db_press",
                1,
                n,
                20.0,
                10,
                1,
                false,
                ts("2026-12-10T10:10:00Z"),
            ),
        )
        .unwrap();
    }

    // Edit: weight/reps/rir change, everything else stays.
    update_set(
        &state,
        "m2".to_string(),
        vec![RepSegment {
            weight_lbs: 22.5,
            added_weight_lbs: None,
            reps: 8,
            failed_reps: 0,
            break_after_sec: None,
        }],
        None,
        SetType::Working,
        2,
    )
    .unwrap();
    let detail = load_session(&state, "s-mut".to_string()).unwrap();
    assert_eq!(detail.sets.len(), 3);
    let edited = &detail.sets[1];
    assert_eq!(edited.weight_lbs, 22.5);
    assert_eq!(edited.reps, 8);
    assert_eq!(edited.rir, 2);
    assert_eq!(edited.exercise_id, "flat_db_press");
    assert_eq!(edited.set_number, 2);
    assert!(!edited.is_warmup);

    // Invalid weight surfaces as a Db BridgeError with a message.
    let err = update_set(
        &state,
        "m2".to_string(),
        vec![RepSegment {
            weight_lbs: -1.0,
            added_weight_lbs: None,
            reps: 8,
            failed_reps: 0,
            break_after_sec: None,
        }],
        None,
        SetType::Working,
        2,
    )
    .unwrap_err();
    match &err {
        iron_bridge::api::BridgeError::Db { message, .. } => {
            assert!(message.contains("weight_lbs"), "got: {message}");
        }
        other => panic!("expected BridgeError::Db, got {other:?}"),
    }
    // Unknown set id errors too.
    assert!(update_set(
        &state,
        "no-such-set".to_string(),
        vec![RepSegment {
            weight_lbs: 10.0,
            added_weight_lbs: None,
            reps: 8,
            failed_reps: 0,
            break_after_sec: None,
        }],
        None,
        SetType::Working,
        2,
    )
    .is_err());
    assert!(delete_set(&state, "no-such-set".to_string()).is_err());

    // Delete one set; survivors keep their stored set numbers.
    delete_set(&state, "m2".to_string()).unwrap();
    let detail = load_session(&state, "s-mut".to_string()).unwrap();
    assert_eq!(
        detail
            .sets
            .iter()
            .map(|s| s.id.as_str())
            .collect::<Vec<_>>(),
        vec!["m1", "m3"]
    );
    assert_eq!(detail.sets[1].set_number, 3);

    // Delete the session: sets cascade away with it.
    delete_session(&state, "s-mut".to_string()).unwrap();
    assert!(load_session(&state, "s-mut".to_string()).is_err());
    assert_eq!(list_sessions(&state).unwrap(), Vec::new());
    assert!(delete_session(&state, "s-mut".to_string()).is_err());
}

#[test]
fn test_bridge_today_first_template_warmup_gating_and_express() {
    let state = AppState::open_in_memory().unwrap();

    let today = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(today.template.id, "push_a");
    assert!(!today.is_express);
    assert!(!today.is_deload_suggested);
    assert_eq!(today.entries.len(), 5);
    // Order 1 keeps its ramp-up sets ...
    assert_eq!(today.entries[0].exercise_order, 1);
    assert_eq!(today.entries[0].recommendation.warmup_sets.len(), 2);
    // ... every later exercise has warmups cleared by the bridge, even
    // though the core engine populates them for dumbbell exercises
    // (entries[2] is seated_db_ohp).
    for entry in &today.entries[1..] {
        assert!(
            entry.recommendation.warmup_sets.is_empty(),
            "warmup sets only for order 1, got some for {}",
            entry.exercise.id
        );
    }
    assert_eq!(today.entries[0].planned.target_sets, 4);
    assert_eq!(today.entries[0].recommendation.suggested_sets, 4);

    // The gated helper applies the same rule standalone.
    assert_eq!(
        warmup_sets_for_first_exercise(&state, 1, 20.0)
            .unwrap()
            .len(),
        2
    );
    assert_eq!(
        warmup_sets_for_first_exercise(&state, 2, 20.0).unwrap(),
        Vec::new()
    );

    // Express flag: suggested sets come from express_sets.
    let express_today = todays_recommendation(&state, true, false, false).unwrap();
    assert!(express_today.is_express);
    assert_eq!(express_today.entries[0].recommendation.suggested_sets, 3);
}

#[test]
fn test_bridge_today_cycles_split_optional_calf_and_progression_history() {
    let state = AppState::open_in_memory().unwrap();

    // Complete Push A with flat_db_press at rep_max (10) and RIR >= 1:
    // the next time Push A comes around the bridge must surface the
    // core LEVEL UP DIAL recommendation (20 -> 22.5, reps reset to 8).
    let history_sets: Vec<LoggedSet> = (1..=4u32)
        .map(|n| {
            logged_set(
                &format!("pa-press-{n}"),
                "s-push-a",
                "flat_db_press",
                1,
                n,
                20.0,
                10,
                1,
                false,
                ts("2026-12-01T10:05:00Z"),
            )
        })
        .collect();
    let d6 = (Utc::now() - chrono::Duration::days(6)).to_rfc3339();
    let d6_end = (Utc::now() - chrono::Duration::days(6) + chrono::Duration::hours(1)).to_rfc3339();
    let d5 = (Utc::now() - chrono::Duration::days(5)).to_rfc3339();
    let d5_end = (Utc::now() - chrono::Duration::days(5) + chrono::Duration::hours(1)).to_rfc3339();
    let d4 = (Utc::now() - chrono::Duration::days(4)).to_rfc3339();
    let d4_end = (Utc::now() - chrono::Duration::days(4) + chrono::Duration::hours(1)).to_rfc3339();
    let d3 = (Utc::now() - chrono::Duration::days(3)).to_rfc3339();
    let d3_end = (Utc::now() - chrono::Duration::days(3) + chrono::Duration::hours(1)).to_rfc3339();
    complete_session(&state, "s-push-a", "push_a", &d6, &d6_end, &history_sets);
    let today = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(today.template.id, "pull_a", "next after Push A");

    complete_session(&state, "s-pull-a", "pull_a", &d5, &d5_end, &[]);
    complete_session(&state, "s-push-b", "push_b", &d4, &d4_end, &[]);

    // Next is Pull B. Optional seated calf raise is hidden by default ...
    let today = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(today.template.id, "pull_b");
    assert_eq!(today.entries.len(), 5);
    assert!(!today
        .entries
        .iter()
        .any(|e| e.exercise.id == "seated_db_calf_raise"));
    // ... and included when the setting is enabled.
    let mut settings = get_settings(&state).unwrap();
    settings.include_optional_calves = true;
    save_settings(&state, settings).unwrap();
    let today = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(today.entries.len(), 6);
    assert_eq!(today.entries[5].exercise.id, "seated_db_calf_raise");

    complete_session(&state, "s-pull-b", "pull_b", &d3, &d3_end, &[]);

    // Cycle wraps to Push A and progression uses the Push A history.
    let today = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(today.template.id, "push_a");
    let first = &today.entries[0].recommendation;
    assert_eq!(first.badge.as_deref(), None);
    assert_eq!(first.suggested_weight_lbs, 17.5);
    assert_eq!(first.suggested_reps, 8);
    assert_eq!(first.warmup_sets.len(), 2, "order 1 keeps warmups");
}

#[test]
fn test_bridge_today_respects_three_day_split() {
    let state = AppState::open_in_memory().unwrap();
    let mut settings = get_settings(&state).unwrap();
    settings.split_mode = SplitMode::ThreeDay;
    save_settings(&state, settings).unwrap();

    let today = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(today.template.id, "push_a_3day");

    complete_session(
        &state,
        "s-3day-1",
        "push_a_3day",
        "2026-12-01T10:00:00Z",
        "2026-12-01T11:00:00Z",
        &[],
    );
    let today = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(today.template.id, "pull_a_3day");
}

#[test]
fn test_bridge_today_force_deload_applies_deload_branch() {
    let state = AppState::open_in_memory().unwrap();

    // Push A history: flat_db_press 20 lb x10 (all at rep_max, RIR 1) —
    // the baseline next-Push-A recommendation is LEVEL UP DIAL to 22.5.
    // Cycle through the remaining templates so Push A is next again.
    let history_sets: Vec<LoggedSet> = (1..=4u32)
        .map(|n| {
            logged_set(
                &format!("fd-press-{n}"),
                "s-fd-push-a",
                "flat_db_press",
                1,
                n,
                20.0,
                10,
                1,
                false,
                ts("2026-12-01T10:05:00Z"),
            )
        })
        .collect();
    let d6 = (Utc::now() - chrono::Duration::days(6)).to_rfc3339();
    let d6_end = (Utc::now() - chrono::Duration::days(6) + chrono::Duration::hours(1)).to_rfc3339();
    let d5 = (Utc::now() - chrono::Duration::days(5)).to_rfc3339();
    let d5_end = (Utc::now() - chrono::Duration::days(5) + chrono::Duration::hours(1)).to_rfc3339();
    let d4 = (Utc::now() - chrono::Duration::days(4)).to_rfc3339();
    let d4_end = (Utc::now() - chrono::Duration::days(4) + chrono::Duration::hours(1)).to_rfc3339();
    let d3 = (Utc::now() - chrono::Duration::days(3)).to_rfc3339();
    let d3_end = (Utc::now() - chrono::Duration::days(3) + chrono::Duration::hours(1)).to_rfc3339();
    complete_session(&state, "s-fd-push-a", "push_a", &d6, &d6_end, &history_sets);
    complete_session(&state, "s-fd-pull-a", "pull_a", &d5, &d5_end, &[]);
    complete_session(&state, "s-fd-push-b", "push_b", &d4, &d4_end, &[]);
    complete_session(&state, "s-fd-pull-b", "pull_b", &d3, &d3_end, &[]);

    // Baseline (no force, no scheduled deload): progression as usual.
    let baseline = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(baseline.template.id, "push_a");
    assert!(!baseline.is_deload_suggested);
    assert_eq!(baseline.entries[0].recommendation.badge.as_deref(), None);
    assert_eq!(
        baseline.entries[0].recommendation.suggested_weight_lbs,
        17.5
    );
    assert_eq!(baseline.entries[0].recommendation.suggested_sets, 4);

    // Forced deload: the core deload branch runs — badge DELOAD, weight
    // stepped down two notches from the last working weight (20 -> 15),
    // sets reduced 40% with floor 2 (target 4 -> 2), reps at rep_min.
    let forced = todays_recommendation(&state, false, true, false).unwrap();
    assert!(forced.is_deload_suggested);
    let first = &forced.entries[0].recommendation;
    assert_eq!(first.badge.as_deref(), Some("DELOAD"));
    assert_eq!(first.suggested_weight_lbs, 15.0);
    assert_eq!(first.suggested_sets, 2);
    assert_eq!(first.suggested_reps, 8);
}

#[test]
fn test_bridge_recovery_weekly_best1rm_and_deload() {
    let state = AppState::open_in_memory().unwrap();
    assert!(!should_suggest_deload(&state).unwrap());

    let now = Utc::now();
    // Week 6 with the default 6-week frequency triggers the deload flag.
    create_session(
        &state,
        session("s-recent", "push_a", "2026-12-14T10:00:00Z", 6),
    )
    .unwrap();
    log_set(
        &state,
        logged_set(
            "r1",
            "s-recent",
            "flat_db_press",
            1,
            1,
            20.0,
            8,
            1,
            false,
            now,
        ),
    )
    .unwrap();
    finish_session(&state, "s-recent".to_string(), now, Some(2), None).unwrap();

    let recovery = recovery_map(&state).unwrap();
    assert_eq!(recovery.len(), 17, "one zone per MuscleGroup");
    assert_eq!(
        recovery[&MuscleGroup::ChestMid],
        RecoveryZone::Fatigued,
        "flat_db_press just trained ChestMid"
    );
    assert_eq!(recovery[&MuscleGroup::Calves], RecoveryZone::Ready);
    assert_eq!(recovery[&MuscleGroup::Glutes], RecoveryZone::Ready);
    assert_eq!(recovery[&MuscleGroup::Hamstrings], RecoveryZone::Ready);
    assert_eq!(recovery[&MuscleGroup::Quads], RecoveryZone::Ready);

    let weekly = weekly_muscle_sets(&state).unwrap();
    assert_eq!(weekly.len(), 17);
    assert_eq!(weekly[&MuscleGroup::ChestMid], 1.0);
    assert_eq!(weekly[&MuscleGroup::FrontDelts], 0.5);
    assert_eq!(weekly[&MuscleGroup::Glutes], 0.0);
    assert_eq!(weekly[&MuscleGroup::Hamstrings], 0.0);
    assert_eq!(weekly[&MuscleGroup::Quads], 0.0);

    let best = best_1rm_for_exercise(&state, "flat_db_press".to_string())
        .unwrap()
        .expect("one working press set");
    assert!(
        (best - 20.0 * (1.0 + 8.0 / 30.0)).abs() < 1e-9,
        "best={best}"
    );
    assert_eq!(
        best_1rm_for_exercise(&state, "chest_dips".to_string()).unwrap(),
        None,
        "no qualifying sets for chest_dips"
    );

    assert!(should_suggest_deload(&state).unwrap());
}

#[test]
fn test_bridge_swap_candidates_same_group_only() {
    let state = AppState::open_in_memory().unwrap();
    let candidates = swap_candidates(&state, "flat_db_press".to_string()).unwrap();
    let ids: HashSet<&str> = candidates.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(
        ids,
        HashSet::from(["incline_db_press", "floor_press_db"]),
        "horiz_push group minus the source exercise"
    );
    assert!(candidates.iter().all(|e| e.swap_group_id == "horiz_push"));

    // Failing op: the error must carry an inspectable `message`
    // (populated from the underlying Display) — this is the field
    // generated Dart reads on BridgeError.
    let err = swap_candidates(&state, "no-such-exercise".to_string()).unwrap_err();
    match &err {
        iron_bridge::api::BridgeError::Db { message, .. } => {
            assert!(
                message.contains("no-such-exercise"),
                "Db message should name the missing exercise, got: {message}"
            );
            assert_eq!(err.to_string(), *message, "Display is the message");
        }
        other => panic!("expected BridgeError::Db, got {other:?}"),
    }
}

#[test]
fn test_bridge_backup_roundtrip_replace_and_csv() {
    let path = temp_db_path("backup");
    let source = init_db(path.to_string_lossy().into_owned()).unwrap();
    let custom = UserSettings {
        bodyweight_lbs: 175.0,
        ..UserSettings::default()
    };
    save_settings(&source, custom.clone()).unwrap();
    complete_session(
        &source,
        "s-backup",
        "push_a",
        "2026-12-05T10:00:00Z",
        "2026-12-05T11:00:00Z",
        &[logged_set(
            "b1",
            "s-backup",
            "flat_db_press",
            1,
            1,
            20.0,
            10,
            1,
            false,
            ts("2026-12-05T10:10:00Z"),
        )],
    );

    let json = export_backup(&source).unwrap();
    assert!(json.contains("\"schema_version\": 3"), "{json}");
    let csv = export_csv(&source).unwrap();
    assert!(csv.starts_with(CSV_HEADER), "{csv}");
    assert!(csv.contains("s-backup"), "{csv}");

    // Import REPLACES: the stale session on the destination must vanish.
    let dest = AppState::open_in_memory().unwrap();
    create_session(
        &dest,
        session("s-stale", "push_a", "2026-12-01T10:00:00Z", 1),
    )
    .unwrap();
    import_backup(&dest, json).unwrap();
    assert_eq!(get_settings(&dest).unwrap(), custom);
    let sessions = list_sessions(&dest).unwrap();
    assert_eq!(sessions.len(), 1);
    assert_eq!(sessions[0].id, "s-backup");
    assert_eq!(list_exercises(&dest).unwrap().len(), 33);
    drop(source);
    cleanup(&path);
}

fn checkin(date: &str, sleep_minutes: u16) -> DayCheckin {
    DayCheckin {
        date: date.to_string(),
        sleep_minutes,
        sleep_quality: 4,
        soreness: 1,
        joint_pain: 0,
        morning_fatigue: 3,
        notes: Some("ok".to_string()),
        created_at: ts("2026-12-15T07:00:00Z"),
    }
}

#[test]
fn test_bridge_tracker_checkin_crud_range_and_validation() {
    let state = AppState::open_in_memory().unwrap();
    assert_eq!(get_checkin(&state, "2026-12-14".to_string()).unwrap(), None);
    assert_eq!(
        list_checkins(&state, "2026-12-14".to_string(), "2026-12-15".to_string()).unwrap(),
        Vec::new()
    );

    let first = checkin("2026-12-14", 420);
    log_checkin(&state, first.clone(), "2026-12-15".to_string()).unwrap();
    assert_eq!(
        get_checkin(&state, "2026-12-14".to_string()).unwrap(),
        Some(first)
    );

    let second = checkin("2026-12-15", 450);
    log_checkin(&state, second, "2026-12-15".to_string()).unwrap();

    // Same-date re-log replaces (correction), range list is chronological.
    let corrected = checkin("2026-12-14", 400);
    log_checkin(&state, corrected.clone(), "2026-12-15".to_string()).unwrap();
    let range = list_checkins(&state, "2026-12-14".to_string(), "2026-12-15".to_string()).unwrap();
    assert_eq!(range.len(), 2);
    assert_eq!(range[0], corrected);
    assert_eq!(range[1].date, "2026-12-15");

    // Future dates and out-of-range fields are rejected via the bridge.
    assert!(log_checkin(&state, checkin("2026-12-20", 420), "2026-12-15".to_string()).is_err());
    let bad = DayCheckin {
        sleep_quality: 6,
        ..checkin("2026-12-15", 420)
    };
    assert!(log_checkin(&state, bad, "2026-12-15".to_string()).is_err());
}

#[test]
fn test_bridge_tracker_bodyweight_trend_and_measurement_crud() {
    let state = AppState::open_in_memory().unwrap();
    assert_eq!(list_bodyweight(&state).unwrap(), Vec::new());
    assert_eq!(list_measurements(&state).unwrap(), Vec::new());

    let logged = log_bodyweight(
        &state,
        "2026-12-13".to_string(),
        182.0,
        "2026-12-15".to_string(),
    )
    .unwrap();
    assert_eq!(logged.date, "2026-12-13");
    assert_eq!(logged.weight_lbs, 182.0);
    log_bodyweight(
        &state,
        "2026-12-15".to_string(),
        180.0,
        "2026-12-15".to_string(),
    )
    .unwrap();
    // Backfill of an older date must not regress the settings mirror
    // (latest-by-date wins, enforced in core).
    log_bodyweight(
        &state,
        "2026-12-14".to_string(),
        181.0,
        "2026-12-15".to_string(),
    )
    .unwrap();
    assert_eq!(get_settings(&state).unwrap().bodyweight_lbs, 180.0);

    // list_bodyweight is the trend series over earliest..latest log.
    let trend = list_bodyweight(&state).unwrap();
    assert_eq!(trend.len(), 3);
    assert_eq!(trend[0].date, "2026-12-13");
    assert_eq!(trend[0].weight_lbs, Some(182.0));
    assert_eq!(trend[0].avg7_lbs, Some(182.0));
    assert_eq!(trend[1].date, "2026-12-14");
    assert_eq!(trend[1].weight_lbs, Some(181.0));
    assert_eq!(trend[1].avg7_lbs, Some(181.5));
    assert_eq!(trend[2].date, "2026-12-15");
    assert_eq!(trend[2].weight_lbs, Some(180.0));
    assert_eq!(trend[2].avg7_lbs, Some(181.0));

    assert!(log_bodyweight(
        &state,
        "2026-12-20".to_string(),
        180.0,
        "2026-12-15".to_string()
    )
    .is_err());

    // Measurements upsert by (date, site): same key replaces.
    upsert_measurement(
        &state,
        Measurement {
            date: "2026-12-15".to_string(),
            site: MeasurementSite::Waist,
            value_cm: 80.0,
            created_at: ts("2026-12-15T07:00:00Z"),
        },
    )
    .unwrap();
    upsert_measurement(
        &state,
        Measurement {
            date: "2026-12-15".to_string(),
            site: MeasurementSite::Waist,
            value_cm: 81.5,
            created_at: ts("2026-12-15T08:00:00Z"),
        },
    )
    .unwrap();
    upsert_measurement(
        &state,
        Measurement {
            date: "2026-12-15".to_string(),
            site: MeasurementSite::Chest,
            value_cm: 100.0,
            created_at: ts("2026-12-15T08:00:00Z"),
        },
    )
    .unwrap();
    let measurements = list_measurements(&state).unwrap();
    assert_eq!(measurements.len(), 2);
    assert_eq!(measurements[0].site, MeasurementSite::Chest);
    assert_eq!(measurements[0].value_cm, 100.0);
    assert_eq!(measurements[1].site, MeasurementSite::Waist);
    assert_eq!(measurements[1].value_cm, 81.5);
}

#[test]
fn test_bridge_compute_readiness_reflects_stored_checkin_and_mismatch_guard() {
    let state = AppState::open_in_memory().unwrap();
    // Penalties at the default 450-min target: sleep duration 10
    // (150-min deficit), quality 8, soreness 12, joint 10, morning
    // fatigue 4 -> score 56 (Trimmed), no sessions in play.
    let stored = DayCheckin {
        date: "2026-12-15".to_string(),
        sleep_minutes: 300,
        sleep_quality: 3,
        soreness: 2,
        joint_pain: 1,
        morning_fatigue: 4,
        notes: None,
        created_at: ts("2026-12-15T07:00:00Z"),
    };
    log_checkin(&state, stored, "2026-12-15".to_string()).unwrap();

    let report =
        compute_readiness(&state, "2026-12-15".to_string(), ts("2026-12-15T08:00:00Z")).unwrap();
    assert!(report.has_checkin);
    assert_eq!(report.score, 56);
    assert_eq!(report.band, ReadinessBand::Trimmed);
    assert_eq!(
        report.contributors.iter().map(|c| c.penalty).sum::<i32>(),
        44
    );
    assert!(report
        .contributors
        .iter()
        .any(|c| c.name == "Sleep duration"));

    // Mismatch guard (Task 1 review minor): a check-in stored for a
    // different date must never be scored as this date's check-in.
    let other_day =
        compute_readiness(&state, "2026-12-16".to_string(), ts("2026-12-16T08:00:00Z")).unwrap();
    assert!(!other_day.has_checkin);
    assert_eq!(other_day.score, 100);
    assert_eq!(other_day.band, ReadinessBand::Train);
    assert_eq!(other_day.contributors, Vec::new());
}

#[test]
fn test_bridge_tracker_streak_pure_bridge() {
    let state = AppState::open_in_memory().unwrap();
    // One bridged inactive day (14th) does not count but does not break.
    assert_eq!(
        tracker_streak(
            &state,
            vec!["2026-12-13".to_string(), "2026-12-15".to_string()],
            "2026-12-15".to_string(),
        )
        .unwrap(),
        2
    );
    // Today-inactive grace: yesterday active still counts today.
    assert_eq!(
        tracker_streak(
            &state,
            vec!["2026-12-14".to_string()],
            "2026-12-15".to_string()
        )
        .unwrap(),
        1
    );
    // Two consecutive inactive days end the run -> 0.
    assert_eq!(
        tracker_streak(
            &state,
            vec!["2026-12-12".to_string()],
            "2026-12-15".to_string()
        )
        .unwrap(),
        0
    );
}

#[test]
fn test_bridge_volume_trim_math_precedence_and_express_interaction() {
    let state = AppState::open_in_memory().unwrap();

    let baseline = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(baseline.entries[0].recommendation.suggested_sets, 4);
    assert_eq!(baseline.entries[1].recommendation.suggested_sets, 3);
    assert!(!baseline.entries[0]
        .recommendation
        .rationale
        .contains("Readiness trim"));

    // Trim: 4 -> floor(3.2) = 3, 3 -> floor(2.4) = 2; badge unchanged,
    // exact rationale suffix appended.
    let trimmed = todays_recommendation(&state, false, false, true).unwrap();
    assert_eq!(trimmed.template.id, baseline.template.id);
    assert_eq!(trimmed.entries[0].recommendation.suggested_sets, 3);
    assert_eq!(trimmed.entries[1].recommendation.suggested_sets, 2);
    for (base, trim) in baseline.entries.iter().zip(&trimmed.entries) {
        assert_eq!(trim.recommendation.badge, base.recommendation.badge);
        assert!(
            trim.recommendation
                .rationale
                .ends_with(" Readiness trim −20%."),
            "rationale: {}",
            trim.recommendation.rationale
        );
        assert!(trim
            .recommendation
            .rationale
            .starts_with(&base.recommendation.rationale));
    }

    // Express maps planned sets first (4 -> 3, 3 -> 2), then trim acts
    // on the express result: entry 0 -> floor(2.4) = 2, entry 1 hits
    // the min-2 floor (floor(1.6) = 1 -> 2).
    let express = todays_recommendation(&state, true, false, false).unwrap();
    assert_eq!(express.entries[0].recommendation.suggested_sets, 3);
    assert_eq!(express.entries[1].recommendation.suggested_sets, 2);
    let express_trimmed = todays_recommendation(&state, true, false, true).unwrap();
    assert_eq!(express_trimmed.entries[0].recommendation.suggested_sets, 2);
    assert_eq!(express_trimmed.entries[1].recommendation.suggested_sets, 2);

    // Precedence: deload > trim. Force-deload + trim is exactly the
    // deload-only result (no trim suffix, same sets/badge/rationale).
    let deload_only = todays_recommendation(&state, false, true, false).unwrap();
    let deload_trimmed = todays_recommendation(&state, false, true, true).unwrap();
    assert!(deload_trimmed.is_deload_suggested);
    for (deload, both) in deload_only.entries.iter().zip(&deload_trimmed.entries) {
        assert_eq!(
            both.recommendation.suggested_sets,
            deload.recommendation.suggested_sets
        );
        assert_eq!(both.recommendation.badge, deload.recommendation.badge);
        assert_eq!(
            both.recommendation.rationale,
            deload.recommendation.rationale
        );
        assert!(!both.recommendation.rationale.contains("Readiness trim"));
    }
}

fn assert_same_workout(left: &TodayWorkout, right: &TodayWorkout, context: &str) {
    assert_eq!(
        left.template.id, right.template.id,
        "{context}: template id"
    );
    assert_eq!(
        left.template.split_mode, right.template.split_mode,
        "{context}: split mode"
    );
    assert_eq!(
        left.template.day_order, right.template.day_order,
        "{context}: day order"
    );
    assert_eq!(
        left.template.title, right.template.title,
        "{context}: title"
    );
    assert_eq!(
        left.template.is_extra, right.template.is_extra,
        "{context}: is_extra"
    );
    assert_eq!(
        left.template.planned.len(),
        right.template.planned.len(),
        "{context}: planned len"
    );
    for (l, r) in left.template.planned.iter().zip(&right.template.planned) {
        assert_eq!(l.exercise_id, r.exercise_id, "{context}: planned id");
        assert_eq!(l.target_sets, r.target_sets, "{context}: target sets");
        assert_eq!(l.express_sets, r.express_sets, "{context}: express sets");
        assert_eq!(l.rep_min, r.rep_min, "{context}: rep min");
        assert_eq!(l.rep_max, r.rep_max, "{context}: rep max");
        assert_eq!(l.target_rir, r.target_rir, "{context}: target rir");
        assert_eq!(l.rest_seconds, r.rest_seconds, "{context}: rest seconds");
        assert_eq!(l.is_optional, r.is_optional, "{context}: is optional");
    }
    assert_eq!(left.is_express, right.is_express, "{context}: is_express");
    assert_eq!(
        left.is_deload_suggested, right.is_deload_suggested,
        "{context}: is_deload_suggested"
    );
    assert_eq!(
        left.entries.len(),
        right.entries.len(),
        "{context}: entries"
    );
    for (l, r) in left.entries.iter().zip(&right.entries) {
        assert_eq!(l.exercise_order, r.exercise_order, "{context}: order");
        assert_eq!(l.exercise.id, r.exercise.id, "{context}: exercise id");
        assert_eq!(
            l.planned.exercise_id, r.planned.exercise_id,
            "{context}: planned exercise id"
        );
        assert_eq!(
            l.recommendation.suggested_weight_lbs, r.recommendation.suggested_weight_lbs,
            "{context}: weight"
        );
        assert_eq!(
            l.recommendation.suggested_reps, r.recommendation.suggested_reps,
            "{context}: reps"
        );
        assert_eq!(
            l.recommendation.suggested_sets, r.recommendation.suggested_sets,
            "{context}: sets"
        );
        assert_eq!(
            l.recommendation.badge, r.recommendation.badge,
            "{context}: badge"
        );
        assert_eq!(
            l.recommendation.rationale, r.recommendation.rationale,
            "{context}: rationale"
        );
        assert_eq!(
            l.recommendation.warmup_sets, r.recommendation.warmup_sets,
            "{context}: warmups"
        );
    }
}

fn assert_invalid_input(result: Result<TodayWorkout, BridgeError>, context: &str) {
    match result {
        Err(BridgeError::InvalidInput { .. }) => {}
        Err(other) => panic!("{context}: expected InvalidInput, got {other:?}"),
        Ok(workout) => panic!("{context}: expected error, got {:?}", workout.template.id),
    }
}

#[test]
fn test_bridge_recommendation_for_template_selected_pull_b_uses_its_history() {
    let state = AppState::open_in_memory().unwrap();

    // Historical Pull B session: cs_db_row_wide all sets at rep_max (12)
    // with RIR 1. Selecting Pull B later must surface LEVEL UP DIAL.
    // Keep the history recent so the >14-day detraining guard does not
    // fire regardless of when the test runs.
    let now = Utc::now();
    let completed_at = now - chrono::Duration::hours(1);
    let started_at = (now - chrono::Duration::hours(2)).to_rfc3339();
    let ended_at = now.to_rfc3339();
    let history_sets: Vec<LoggedSet> = (1..=4u32)
        .map(|n| {
            logged_set(
                &format!("pb-row-{n}"),
                "s-pull-b-history",
                "cs_db_row_wide",
                1,
                n,
                20.0,
                12,
                1,
                false,
                completed_at,
            )
        })
        .collect();
    complete_session(
        &state,
        "s-pull-b-history",
        "pull_b",
        &started_at,
        &ended_at,
        &history_sets,
    );

    // Default next-up wrapped past Pull B to Push A.
    let default_today = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(default_today.template.id, "push_a");

    // Explicit Pull B returns Pull B, not the next-up template, and uses
    // Pull B's own history.
    let selected =
        recommendation_for_template(&state, "pull_b".to_string(), false, false, false).unwrap();
    assert_eq!(selected.template.id, "pull_b");
    assert!(!selected.is_express);
    assert!(!selected.is_deload_suggested);
    assert_eq!(selected.entries.len(), 5, "optional calf hidden by default");
    assert_eq!(selected.entries[0].exercise.id, "cs_db_row_wide");
    let first = &selected.entries[0].recommendation;
    assert_eq!(first.badge.as_deref(), Some("LEVEL UP DIAL"));
    assert_eq!(first.suggested_weight_lbs, 22.5);
    assert_eq!(first.suggested_reps, 10, "reset to Pull B rep_min");
    assert_eq!(first.suggested_sets, 4);
    assert_eq!(first.warmup_sets.len(), 2, "order 1 keeps warmups");
    for entry in &selected.entries[1..] {
        assert!(
            entry.recommendation.warmup_sets.is_empty(),
            "warmups only on order 1, got some for {}",
            entry.exercise.id
        );
    }

    // Optional calf filtering and express mapping also apply on the
    // selected-template path.
    let mut settings = get_settings(&state).unwrap();
    settings.include_optional_calves = true;
    save_settings(&state, settings).unwrap();
    let with_calf =
        recommendation_for_template(&state, "pull_b".to_string(), false, false, false).unwrap();
    assert_eq!(with_calf.entries.len(), 6);
    assert_eq!(with_calf.entries[5].exercise.id, "seated_db_calf_raise");

    let express =
        recommendation_for_template(&state, "pull_b".to_string(), true, false, false).unwrap();
    assert!(express.is_express);
    assert_eq!(express.entries[0].planned.target_sets, 4);
    assert_eq!(express.entries[0].recommendation.suggested_sets, 3);
}

#[test]
fn test_bridge_recommendation_for_template_matches_default_path() {
    let state = AppState::open_in_memory().unwrap();

    // Fresh state: default next-up is Push A. Every flag combination on the
    // selected-template path must match todays_recommendation exactly.
    for express in [false, true] {
        for force_deload in [false, true] {
            for volume_trim in [false, true] {
                let default =
                    todays_recommendation(&state, express, force_deload, volume_trim).unwrap();
                let selected = recommendation_for_template(
                    &state,
                    "push_a".to_string(),
                    express,
                    force_deload,
                    volume_trim,
                )
                .unwrap();
                assert_same_workout(
                    &selected,
                    &default,
                    &format!("express={express} deload={force_deload} trim={volume_trim}"),
                );
            }
        }
    }
}

#[test]
fn test_bridge_recommendation_for_template_rejects_invalid_ids_and_extra_rules() {
    let state = AppState::open_in_memory().unwrap();

    assert_invalid_input(
        recommendation_for_template(&state, "unknown_template".to_string(), false, false, false),
        "unknown id",
    );
    assert_invalid_input(
        recommendation_for_template(&state, "pull_a_3day".to_string(), false, false, false),
        "other split",
    );
    assert_invalid_input(
        recommendation_for_template(
            &state,
            "lower_body_kneesafe".to_string(),
            false,
            false,
            false,
        ),
        "disabled extra",
    );

    // Enabling the opt-in extra accepts Lower Body, including in the 3-day
    // split (the extra day is not split-filtered).
    let mut settings = get_settings(&state).unwrap();
    settings.include_lower_body_day = true;
    save_settings(&state, settings.clone()).unwrap();
    let extra = recommendation_for_template(
        &state,
        "lower_body_kneesafe".to_string(),
        false,
        false,
        false,
    )
    .unwrap();
    assert_eq!(extra.template.id, "lower_body_kneesafe");
    assert!(extra.template.is_extra);
    assert_eq!(
        extra
            .entries
            .iter()
            .map(|e| e.exercise.id.as_str())
            .collect::<Vec<_>>(),
        vec![
            "standing_hip_extension",
            "side_lying_hip_abduction",
            "straight_leg_raise",
            "quad_set",
            "standing_calf_raise",
        ]
    );
    assert_eq!(extra.entries[0].recommendation.warmup_sets.len(), 2);

    settings.split_mode = SplitMode::ThreeDay;
    settings.include_lower_body_day = true;
    save_settings(&state, settings.clone()).unwrap();
    assert_invalid_input(
        recommendation_for_template(&state, "pull_a".to_string(), false, false, false),
        "4-day template in 3-day split",
    );
    let extra_3day = recommendation_for_template(
        &state,
        "lower_body_kneesafe".to_string(),
        false,
        false,
        false,
    )
    .unwrap();
    assert_eq!(extra_3day.template.id, "lower_body_kneesafe");

    // Disabled extra is still accepted when an existing session uses it
    // (resuming a started Lower Body session after toggling off).
    settings.include_lower_body_day = false;
    save_settings(&state, settings).unwrap();
    assert_invalid_input(
        recommendation_for_template(
            &state,
            "lower_body_kneesafe".to_string(),
            false,
            false,
            false,
        ),
        "disabled extra with no session",
    );
    create_session(
        &state,
        session(
            "s-lower-started",
            "lower_body_kneesafe",
            "2026-12-05T10:00:00Z",
            1,
        ),
    )
    .unwrap();
    let resumed = recommendation_for_template(
        &state,
        "lower_body_kneesafe".to_string(),
        false,
        false,
        false,
    )
    .unwrap();
    assert_eq!(resumed.template.id, "lower_body_kneesafe");
}

fn custom_rotation_settings() -> Vec<String> {
    // Includes duplicates, unknown ids, and another split's id. Effective
    // 4-day order = pull_b, push_a, pull_a, push_b (missing appended in seed
    // order); effective 3-day order = full_upper_core, push_a_3day,
    // pull_a_3day.
    vec![
        "bogus".to_string(),
        "pull_b".to_string(),
        "push_a".to_string(),
        "full_upper_core".to_string(),
        "pull_b".to_string(),
        "push_a_3day".to_string(),
        "pull_a".to_string(),
    ]
}

#[test]
fn test_bridge_rotation_order_custom_4day_wrap() {
    let state = AppState::open_in_memory().unwrap();
    let mut settings = get_settings(&state).unwrap();
    settings.rotation_order = custom_rotation_settings();
    save_settings(&state, settings).unwrap();

    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "pull_b",
        "custom 4-day first"
    );
    complete_session(
        &state,
        "s-rot-pull-b",
        "pull_b",
        "2026-12-01T10:00:00Z",
        "2026-12-01T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "push_a",
        "custom 4-day after pull_b"
    );
    complete_session(
        &state,
        "s-rot-push-a",
        "push_a",
        "2026-12-02T10:00:00Z",
        "2026-12-02T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "pull_a",
        "custom 4-day after push_a"
    );
    complete_session(
        &state,
        "s-rot-pull-a",
        "pull_a",
        "2026-12-03T10:00:00Z",
        "2026-12-03T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "push_b",
        "missing template appended in seed order"
    );
    complete_session(
        &state,
        "s-rot-push-b",
        "push_b",
        "2026-12-04T10:00:00Z",
        "2026-12-04T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "pull_b",
        "custom 4-day wraps"
    );
}

#[test]
fn test_bridge_rotation_order_custom_3day_wrap() {
    let state = AppState::open_in_memory().unwrap();
    let mut settings = get_settings(&state).unwrap();
    settings.split_mode = SplitMode::ThreeDay;
    settings.rotation_order = custom_rotation_settings();
    save_settings(&state, settings).unwrap();

    // Completed 4-day sessions do not belong to the 3-day rotation, even
    // when started chronologically later than 3-day work.
    complete_session(
        &state,
        "s-rot-4d-push-a",
        "push_a",
        "2026-12-08T10:00:00Z",
        "2026-12-08T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "full_upper_core",
        "custom 3-day first"
    );
    complete_session(
        &state,
        "s-rot-3d-full",
        "full_upper_core",
        "2026-12-05T10:00:00Z",
        "2026-12-05T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "push_a_3day",
        "custom 3-day after full_upper_core"
    );
    complete_session(
        &state,
        "s-rot-3d-push-a",
        "push_a_3day",
        "2026-12-06T10:00:00Z",
        "2026-12-06T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "pull_a_3day",
        "custom 3-day after push_a_3day"
    );
    complete_session(
        &state,
        "s-rot-3d-pull-a",
        "pull_a_3day",
        "2026-12-07T10:00:00Z",
        "2026-12-07T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "full_upper_core",
        "custom 3-day wraps"
    );
}

#[test]
fn test_bridge_extra_and_abandoned_sessions_do_not_advance_next_up() {
    let state = AppState::open_in_memory().unwrap();
    let mut settings = get_settings(&state).unwrap();
    settings.include_lower_body_day = true;
    save_settings(&state, settings).unwrap();

    // An abandoned session (no ended_at) does not advance the rotation.
    create_session(
        &state,
        session("s-abandoned-pull-a", "pull_a", "2026-12-01T09:00:00Z", 1),
    )
    .unwrap();
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "push_a",
        "abandoned fresh session does not advance"
    );

    // A completed extra session is ignored for next-up.
    complete_session(
        &state,
        "s-extra-1",
        "lower_body_kneesafe",
        "2026-12-01T10:00:00Z",
        "2026-12-01T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "push_a",
        "completed extra does not advance"
    );

    // Completing Push A advances next-up to Pull A.
    complete_session(
        &state,
        "s-push-a",
        "push_a",
        "2026-12-02T10:00:00Z",
        "2026-12-02T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "pull_a"
    );

    // A later completed extra session still leaves next-up at Pull A.
    complete_session(
        &state,
        "s-extra-2",
        "lower_body_kneesafe",
        "2026-12-03T10:00:00Z",
        "2026-12-03T11:00:00Z",
        &[],
    );
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "pull_a",
        "completed extra after push_a does not advance"
    );

    // A later abandoned in-rotation session also leaves next-up at Pull A.
    create_session(
        &state,
        session("s-abandoned-push-b", "push_b", "2026-12-04T10:00:00Z", 1),
    )
    .unwrap();
    assert_eq!(
        todays_recommendation(&state, false, false, false)
            .unwrap()
            .template
            .id,
        "pull_a",
        "abandoned session after completion does not advance"
    );
}

#[test]
fn test_bridge_volume_trim_min_two_floor_on_push_b() {
    let state = AppState::open_in_memory().unwrap();
    complete_session(
        &state,
        "s-trim-push-a",
        "push_a",
        "2026-12-01T10:00:00Z",
        "2026-12-01T11:00:00Z",
        &[],
    );
    complete_session(
        &state,
        "s-trim-pull-a",
        "pull_a",
        "2026-12-02T10:00:00Z",
        "2026-12-02T11:00:00Z",
        &[],
    );
    let baseline = todays_recommendation(&state, false, false, false).unwrap();
    assert_eq!(baseline.template.id, "push_b");
    let pushup = &baseline.entries[4];
    assert_eq!(pushup.exercise.id, "incline_bar_pushup");
    assert_eq!(pushup.recommendation.suggested_sets, 2);

    // Plain (non-express) min-2 floor: 2 -> max(2, floor(1.6)) = 2.
    let trimmed = todays_recommendation(&state, false, false, true).unwrap();
    assert_eq!(trimmed.entries[4].recommendation.suggested_sets, 2);
    assert!(trimmed.entries[4]
        .recommendation
        .rationale
        .ends_with(" Readiness trim −20%."));
}

#[test]
fn test_bridge_log_set_auto_classifies_dropset_and_returns_it() {
    let state = AppState::open_in_memory().unwrap();
    // Prior session with 30 lb working sets on seated_db_ohp
    complete_session(
        &state,
        "s-prev-ohp",
        "push_a",
        "2026-12-01T10:00:00Z",
        "2026-12-01T11:00:00Z",
        &[
            logged_set(
                "prev-1",
                "s-prev-ohp",
                "seated_db_ohp",
                0,
                1,
                30.0,
                8,
                2,
                false,
                ts("2026-12-01T10:10:00Z"),
            ),
            logged_set(
                "prev-2",
                "s-prev-ohp",
                "seated_db_ohp",
                0,
                2,
                30.0,
                8,
                2,
                false,
                ts("2026-12-01T10:15:00Z"),
            ),
        ],
    );

    // New session: log 30x8, 30x8, then 20x10 (should auto-classify Set 3 as DropSet)
    let s2 = session("s-curr-ohp", "push_a", "2026-12-05T10:00:00Z", 1);
    create_session(&state, s2).unwrap();
    let stored1 = log_set(
        &state,
        logged_set(
            "curr-1",
            "s-curr-ohp",
            "seated_db_ohp",
            0,
            1,
            30.0,
            8,
            2,
            false,
            ts("2026-12-05T10:10:00Z"),
        ),
    )
    .unwrap();
    assert_eq!(stored1.set_type, SetType::Working);

    let stored2 = log_set(
        &state,
        logged_set(
            "curr-2",
            "s-curr-ohp",
            "seated_db_ohp",
            0,
            2,
            30.0,
            8,
            2,
            false,
            ts("2026-12-05T10:15:00Z"),
        ),
    )
    .unwrap();
    assert_eq!(stored2.set_type, SetType::Working);

    let stored3 = log_set(
        &state,
        logged_set(
            "curr-3",
            "s-curr-ohp",
            "seated_db_ohp",
            0,
            3,
            20.0,
            10,
            1,
            false,
            ts("2026-12-05T10:20:00Z"),
        ),
    )
    .unwrap();
    assert_eq!(stored3.set_type, SetType::DropSet);

    finish_session(
        &state,
        "s-curr-ohp".to_string(),
        ts("2026-12-05T11:00:00Z"),
        None,
        None,
    )
    .unwrap();

    // Next push_a recommendation should recommend 30 lb (not 20 lb)
    // Complete pull_a, push_b, pull_b or check recommendation_for_exercise directly
    let rec =
        recommendation_for_exercise(&state, "seated_db_ohp".to_string(), 0, false, false, false)
            .unwrap();
    assert!((rec.suggested_weight_lbs - 30.0).abs() < 1e-6);
}

#[test]
fn test_bridge_recommendation_for_swapped_exercise_uses_candidate_history() {
    let state = AppState::open_in_memory().unwrap();
    let recent_start = (Utc::now() - chrono::Duration::days(3)).to_rfc3339();
    let recent_end =
        (Utc::now() - chrono::Duration::days(3) + chrono::Duration::hours(1)).to_rfc3339();
    let recent_set1 = Utc::now() - chrono::Duration::days(3) + chrono::Duration::minutes(10);
    let recent_set2 = Utc::now() - chrono::Duration::days(3) + chrono::Duration::minutes(20);
    complete_session(
        &state,
        "s-swap-hist",
        "push_a",
        &recent_start,
        &recent_end,
        &[
            logged_set(
                "ohp-1",
                "s-swap-hist",
                "seated_db_ohp",
                0,
                1,
                30.0,
                8,
                2,
                false,
                recent_set1,
            ),
            logged_set(
                "fr-1",
                "s-swap-hist",
                "seated_front_raise",
                3,
                1,
                12.5,
                12,
                2,
                false,
                recent_set2,
            ),
        ],
    );

    let rec = recommendation_for_exercise(
        &state,
        "seated_front_raise".to_string(),
        0,
        false,
        false,
        false,
    )
    .unwrap();
    assert!(
        (rec.suggested_weight_lbs - 12.5).abs() < 1e-6
            || (rec.suggested_weight_lbs - 15.0).abs() < 1e-6,
        "expected candidate history weight (~12.5-15.0), got {}",
        rec.suggested_weight_lbs
    );
}

#[test]
fn test_bridge_adapt_next_set_and_training_week_state() {
    let state = AppState::open_in_memory().unwrap();
    let target = SetTarget {
        set_number: 2,
        weight_lbs: 30.0,
        added_weight_lbs: None,
        rep_min: 8,
        rep_max: 12,
        target_reps: 10,
        target_rir: 2,
        rest_seconds: 90,
        tempo: "2-0-1-0".to_string(),
    };
    // RIR 0 failure (logged 6 reps < rep_min 8 at RIR 0) -> -1 notch
    let failed_set = logged_set(
        "adapt-1",
        "s-adapt",
        "seated_db_ohp",
        0,
        1,
        30.0,
        6,
        0,
        false,
        ts("2026-12-01T10:10:00Z"),
    );
    let adj = adapt_next_set(&state, "seated_db_ohp".to_string(), target, failed_set).unwrap();
    assert!(adj.suggested_weight_lbs < 30.0);

    let week_state = training_week_state(&state).unwrap();
    assert_eq!(week_state.current_week, 1);
    assert!(!week_state.is_deload_cycle_active);
    assert_eq!(week_state.deload_sessions_completed_in_cycle, 0);
}

#[test]
fn test_bridge_update_set_preserves_segments_and_recomputes_tonnage() {
    let state = AppState::open_in_memory().unwrap();
    let s = session("s-upd-seg", "push_a", "2026-12-01T10:00:00Z", 1);
    create_session(&state, s).unwrap();
    log_set(
        &state,
        logged_set(
            "upd-1",
            "s-upd-seg",
            "seated_db_ohp",
            0,
            1,
            30.0,
            8,
            2,
            false,
            ts("2026-12-01T10:10:00Z"),
        ),
    )
    .unwrap();

    let updated = update_set(
        &state,
        "upd-1".to_string(),
        vec![
            RepSegment {
                weight_lbs: 30.0,
                added_weight_lbs: None,
                reps: 5,
                failed_reps: 0,
                break_after_sec: Some(15),
            },
            RepSegment {
                weight_lbs: 20.0,
                added_weight_lbs: None,
                reps: 5,
                failed_reps: 0,
                break_after_sec: None,
            },
        ],
        None,
        SetType::Working,
        1,
    )
    .unwrap();

    assert_eq!(updated.reps, 10);
    assert!((updated.weight_lbs - 30.0).abs() < 1e-6);
    assert_eq!(updated.rep_segments.len(), 2);
    assert_eq!(updated.rir, 1);

    let finished = finish_session(
        &state,
        "s-upd-seg".to_string(),
        ts("2026-12-01T11:00:00Z"),
        None,
        None,
    )
    .unwrap();
    // 2 dumbbells * (30*5 + 20*5) = 2 * 250 = 500 lbs
    assert!((finished.total_volume_lbs - 500.0).abs() < 1e-6);
}
