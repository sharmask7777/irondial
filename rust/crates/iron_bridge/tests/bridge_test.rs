use chrono::{DateTime, Utc};
use iron_bridge::api::{
    best_1rm_for_exercise, create_session, delete_session, delete_set, export_backup, export_csv,
    finish_session, get_settings, import_backup, init_db, list_exercises, list_sessions,
    list_templates, load_session, log_set, recovery_map, save_settings, should_suggest_deload,
    swap_candidates, todays_recommendation, update_set, warmup_sets_for_first_exercise,
    weekly_muscle_sets, AppState,
};
use iron_core::models::{
    LoggedSet, MuscleGroup, RecoveryZone, SplitMode, UserSettings, WeightUnit, WorkoutSession,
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

    assert_eq!(list_exercises(&state).unwrap().len(), 28, "28 exercises");
    assert_eq!(list_templates(&state).unwrap().len(), 7, "7 templates");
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
    update_set(&state, "m2".to_string(), 22.5, 8, 2).unwrap();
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
    let err = update_set(&state, "m2".to_string(), -1.0, 8, 2).unwrap_err();
    match &err {
        iron_bridge::api::BridgeError::Db { message, .. } => {
            assert!(message.contains("weight_lbs"), "got: {message}");
        }
        other => panic!("expected BridgeError::Db, got {other:?}"),
    }
    // Unknown set id errors too.
    assert!(update_set(&state, "no-such-set".to_string(), 10.0, 8, 2).is_err());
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

    let today = todays_recommendation(&state, false, false).unwrap();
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
    let express_today = todays_recommendation(&state, true, false).unwrap();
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
    complete_session(
        &state,
        "s-push-a",
        "push_a",
        "2026-12-01T10:00:00Z",
        "2026-12-01T11:00:00Z",
        &history_sets,
    );
    let today = todays_recommendation(&state, false, false).unwrap();
    assert_eq!(today.template.id, "pull_a", "next after Push A");

    complete_session(
        &state,
        "s-pull-a",
        "pull_a",
        "2026-12-02T10:00:00Z",
        "2026-12-02T11:00:00Z",
        &[],
    );
    complete_session(
        &state,
        "s-push-b",
        "push_b",
        "2026-12-03T10:00:00Z",
        "2026-12-03T11:00:00Z",
        &[],
    );

    // Next is Pull B. Optional seated calf raise is hidden by default ...
    let today = todays_recommendation(&state, false, false).unwrap();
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
    let today = todays_recommendation(&state, false, false).unwrap();
    assert_eq!(today.entries.len(), 6);
    assert_eq!(today.entries[5].exercise.id, "seated_db_calf_raise");

    complete_session(
        &state,
        "s-pull-b",
        "pull_b",
        "2026-12-04T10:00:00Z",
        "2026-12-04T11:00:00Z",
        &[],
    );

    // Cycle wraps to Push A and progression uses the Push A history.
    let today = todays_recommendation(&state, false, false).unwrap();
    assert_eq!(today.template.id, "push_a");
    let first = &today.entries[0].recommendation;
    assert_eq!(first.badge.as_deref(), Some("LEVEL UP DIAL"));
    assert_eq!(first.suggested_weight_lbs, 22.5);
    assert_eq!(first.suggested_reps, 8);
    assert_eq!(first.warmup_sets.len(), 2, "order 1 keeps warmups");
}

#[test]
fn test_bridge_today_respects_three_day_split() {
    let state = AppState::open_in_memory().unwrap();
    let mut settings = get_settings(&state).unwrap();
    settings.split_mode = SplitMode::ThreeDay;
    save_settings(&state, settings).unwrap();

    let today = todays_recommendation(&state, false, false).unwrap();
    assert_eq!(today.template.id, "push_a_3day");

    complete_session(
        &state,
        "s-3day-1",
        "push_a_3day",
        "2026-12-01T10:00:00Z",
        "2026-12-01T11:00:00Z",
        &[],
    );
    let today = todays_recommendation(&state, false, false).unwrap();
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
    complete_session(
        &state,
        "s-fd-push-a",
        "push_a",
        "2026-12-01T10:00:00Z",
        "2026-12-01T11:00:00Z",
        &history_sets,
    );
    complete_session(
        &state,
        "s-fd-pull-a",
        "pull_a",
        "2026-12-02T10:00:00Z",
        "2026-12-02T11:00:00Z",
        &[],
    );
    complete_session(
        &state,
        "s-fd-push-b",
        "push_b",
        "2026-12-03T10:00:00Z",
        "2026-12-03T11:00:00Z",
        &[],
    );
    complete_session(
        &state,
        "s-fd-pull-b",
        "pull_b",
        "2026-12-04T10:00:00Z",
        "2026-12-04T11:00:00Z",
        &[],
    );

    // Baseline (no force, no scheduled deload): progression as usual.
    let baseline = todays_recommendation(&state, false, false).unwrap();
    assert_eq!(baseline.template.id, "push_a");
    assert!(!baseline.is_deload_suggested);
    assert_eq!(
        baseline.entries[0].recommendation.badge.as_deref(),
        Some("LEVEL UP DIAL")
    );
    assert_eq!(
        baseline.entries[0].recommendation.suggested_weight_lbs,
        22.5
    );
    assert_eq!(baseline.entries[0].recommendation.suggested_sets, 4);

    // Forced deload: the core deload branch runs — badge DELOAD, weight
    // stepped down two notches from the last working weight (20 -> 15),
    // sets reduced 40% with floor 2 (target 4 -> 2), reps at rep_min.
    let forced = todays_recommendation(&state, false, true).unwrap();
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
    assert_eq!(recovery.len(), 14, "one zone per MuscleGroup");
    assert_eq!(
        recovery[&MuscleGroup::ChestMid],
        RecoveryZone::Fatigued,
        "flat_db_press just trained ChestMid"
    );
    assert_eq!(recovery[&MuscleGroup::Calves], RecoveryZone::Ready);

    let weekly = weekly_muscle_sets(&state).unwrap();
    assert_eq!(weekly.len(), 14);
    assert_eq!(weekly[&MuscleGroup::ChestMid], 1.0);
    assert_eq!(weekly[&MuscleGroup::FrontDelts], 0.5);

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
    assert!(json.contains("\"schema_version\": 1"), "{json}");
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
    assert_eq!(list_exercises(&dest).unwrap().len(), 28);
    drop(source);
    cleanup(&path);
}
