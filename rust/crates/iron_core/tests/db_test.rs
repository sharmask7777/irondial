use chrono::{DateTime, Utc};
use iron_core::db::{IronDb, IronDbError, SessionDetail};
use iron_core::models::{
    LoggedSet, SplitMode, UserSettings, WeightUnit, WorkoutSession,
    DEFAULT_POWERBELL_INCREMENTS_LBS,
};
use iron_core::seed;
use std::collections::HashSet;
use std::path::PathBuf;

fn ts(s: &str) -> DateTime<Utc> {
    DateTime::parse_from_rfc3339(s).unwrap().with_timezone(&Utc)
}

fn temp_db_path(tag: &str) -> PathBuf {
    std::env::temp_dir().join(format!(
        "irondial-db-test-{tag}-{}.sqlite",
        uuid::Uuid::new_v4()
    ))
}

fn cleanup(path: &PathBuf) {
    let _ = std::fs::remove_file(path);
    for suffix in ["-wal", "-shm", "-journal"] {
        let _ = std::fs::remove_file(format!("{}{}", path.display(), suffix));
    }
}

fn raw_count(path: &PathBuf, sql: &str) -> i64 {
    let conn = rusqlite::Connection::open(path).unwrap();
    conn.query_row(sql, [], |row| row.get::<_, i64>(0)).unwrap()
}

fn raw_names(path: &PathBuf, kind: &str) -> HashSet<String> {
    let conn = rusqlite::Connection::open(path).unwrap();
    let mut stmt = conn
        .prepare("SELECT name FROM sqlite_master WHERE type = ?1")
        .unwrap();
    let rows = stmt
        .query_map([kind], |row| row.get::<_, String>(0))
        .unwrap();
    rows.map(|row| row.unwrap()).collect()
}

fn raw_columns(path: &PathBuf, table: &str) -> Vec<String> {
    let conn = rusqlite::Connection::open(path).unwrap();
    let mut stmt = conn
        .prepare(&format!("PRAGMA table_info({table})"))
        .unwrap();
    let rows = stmt.query_map([], |row| row.get::<_, String>(1)).unwrap();
    rows.map(|row| row.unwrap()).collect()
}

fn sample_session() -> WorkoutSession {
    WorkoutSession {
        id: "session-test-1".to_string(),
        template_id: "push_a".to_string(),
        started_at: ts("2026-12-14T10:00:00Z"),
        ended_at: None,
        week_number: 2,
        is_deload: false,
        is_express: false,
        total_volume_lbs: 0.0,
        perceived_fatigue: None,
        notes: None,
    }
}

fn sample_sets() -> Vec<LoggedSet> {
    vec![
        LoggedSet {
            id: "set-1".to_string(),
            session_id: "session-test-1".to_string(),
            exercise_id: "flat_db_press".to_string(),
            swapped_from_id: None,
            exercise_order: 1,
            set_number: 1,
            weight_lbs: 10.0,
            reps: 10,
            rir: 2,
            is_warmup: true,
            completed_at: ts("2026-12-14T10:05:00Z"),
        },
        // Swapped set: floor_press_db performed instead of flat_db_press.
        LoggedSet {
            id: "set-2".to_string(),
            session_id: "session-test-1".to_string(),
            exercise_id: "floor_press_db".to_string(),
            swapped_from_id: Some("flat_db_press".to_string()),
            exercise_order: 1,
            set_number: 2,
            weight_lbs: 25.0,
            reps: 10,
            rir: 1,
            is_warmup: false,
            completed_at: ts("2026-12-14T10:10:00Z"),
        },
        LoggedSet {
            id: "set-3".to_string(),
            session_id: "session-test-1".to_string(),
            exercise_id: "chest_dips".to_string(),
            swapped_from_id: None,
            exercise_order: 2,
            set_number: 1,
            weight_lbs: 154.5,
            reps: 12,
            rir: 1,
            is_warmup: false,
            completed_at: ts("2026-12-14T10:15:00Z"),
        },
    ]
}

#[test]
fn test_schema_tables_and_indexes_exist_per_spec_5_2() {
    let path = temp_db_path("schema");
    let db = IronDb::open(&path).unwrap();
    // migrate() must be safely re-runnable.
    db.migrate().unwrap();
    db.migrate().unwrap();
    drop(db);

    let tables = raw_names(&path, "table");
    for expected in [
        "schema_migrations",
        "user_settings",
        "exercises",
        "workout_templates",
        "workout_sessions",
        "logged_sets",
    ] {
        assert!(tables.contains(expected), "missing table {expected}");
    }

    let indexes = raw_names(&path, "index");
    for expected in [
        "idx_sessions_started_at",
        "idx_sets_session_id",
        "idx_sets_exercise_completed",
    ] {
        assert!(indexes.contains(expected), "missing index {expected}");
    }

    assert_eq!(
        raw_columns(&path, "workout_sessions"),
        vec![
            "id",
            "template_id",
            "started_at",
            "ended_at",
            "week_number",
            "is_deload",
            "is_express",
            "total_volume_lbs",
            "perceived_fatigue",
            "notes"
        ],
        "workout_sessions columns must match SPEC §5.2 exactly"
    );
    assert_eq!(
        raw_columns(&path, "logged_sets"),
        vec![
            "id",
            "session_id",
            "exercise_id",
            "swapped_from_id",
            "exercise_order",
            "set_number",
            "weight_lbs",
            "reps",
            "rir",
            "is_warmup",
            "completed_at"
        ],
        "logged_sets columns must match SPEC §5.2 exactly"
    );
    assert_eq!(
        raw_count(
            &path,
            "SELECT COUNT(*) FROM schema_migrations WHERE version = 1"
        ),
        1,
        "migration version 1 must be recorded exactly once after re-running migrate()"
    );
    cleanup(&path);
}

#[test]
fn test_seed_idempotency() {
    // SPEC §7: seed twice -> exact expected row counts, zero duplicates.
    let path = temp_db_path("seed-idempotency");
    let db = IronDb::open(&path).unwrap();
    db.seed_idempotent().unwrap();
    db.seed_idempotent().unwrap();

    let exercises = db.list_exercises().unwrap();
    assert_eq!(
        exercises.len(),
        28,
        "28 seeded exercises (23 programmed + 5 swaps)"
    );
    let templates = db.list_templates().unwrap();
    assert_eq!(templates.len(), 7, "7 seeded templates (4-day + 3-day)");

    // Verify the actual rows in the SQLite file, not just the API views.
    assert_eq!(raw_count(&path, "SELECT COUNT(*) FROM exercises"), 28);
    assert_eq!(
        raw_count(&path, "SELECT COUNT(DISTINCT id) FROM exercises"),
        28,
        "exercise ids must be duplicate-free after seeding twice"
    );
    assert_eq!(
        raw_count(&path, "SELECT COUNT(*) FROM workout_templates"),
        7
    );
    assert_eq!(
        raw_count(&path, "SELECT COUNT(DISTINCT id) FROM workout_templates"),
        7,
        "template ids must be duplicate-free after seeding twice"
    );

    let catalog = seed::all_exercises();
    let expected_ids: HashSet<&str> = catalog.iter().map(|e| e.id.as_str()).collect();
    let stored_ids: HashSet<&str> = exercises.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(stored_ids, expected_ids);
    drop(db);
    cleanup(&path);
}

#[test]
fn test_list_exercises_and_templates_match_seed_catalog() {
    let path = temp_db_path("catalog");
    let db = IronDb::open(&path).unwrap();

    let exercises = db.list_exercises().unwrap();
    let catalog = seed::all_exercises();
    let expected_ids: Vec<&str> = catalog.iter().map(|e| e.id.as_str()).collect();
    let stored_ids: Vec<&str> = exercises.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(stored_ids, expected_ids);
    assert_eq!(
        serde_json::to_string(&exercises).unwrap(),
        serde_json::to_string(&seed::all_exercises()).unwrap()
    );

    let templates = db.list_templates().unwrap();
    assert_eq!(
        serde_json::to_string(&templates).unwrap(),
        serde_json::to_string(&seed::templates()).unwrap()
    );

    let push_a = db.get_template("push_a").unwrap();
    assert_eq!(push_a.title, "Push A");
    assert_eq!(push_a.split_mode, SplitMode::FourDay);
    let press = db.get_exercise("flat_db_press").unwrap();
    assert_eq!(press.name, "Flat Dumbbell Bench Press");

    let err = db.get_template("no-such-template").unwrap_err();
    assert!(
        matches!(err, IronDbError::TemplateNotFound { .. }),
        "{err:?}"
    );
    let err = db.get_exercise("no-such-exercise").unwrap_err();
    assert!(
        matches!(err, IronDbError::ExerciseNotFound { .. }),
        "{err:?}"
    );
    drop(db);
    cleanup(&path);
}

#[test]
fn test_crud_session_roundtrip() {
    let path = temp_db_path("crud-roundtrip");
    let session = sample_session();
    let sets = sample_sets();
    let ended_at = ts("2026-12-14T11:00:00Z");

    {
        let db = IronDb::open(&path).unwrap();
        db.create_session(&session).unwrap();
        for set in &sets {
            db.log_set(set).unwrap();
        }
        db.finish_session(&session.id, ended_at, 1250.5, Some(3), Some("felt strong"))
            .unwrap();
    }

    let mut expected_session = session.clone();
    expected_session.ended_at = Some(ended_at);
    expected_session.total_volume_lbs = 1250.5;
    expected_session.perceived_fatigue = Some(3);
    expected_session.notes = Some("felt strong".to_string());
    let expected = SessionDetail {
        session: expected_session.clone(),
        sets: sets.clone(),
    };

    // Reopen the same file: everything must reload exactly equal.
    let db = IronDb::open(&path).unwrap();
    let loaded = db.load_session(&session.id).unwrap();
    assert_eq!(loaded, expected);
    assert_eq!(
        loaded.sets[1].swapped_from_id,
        Some("flat_db_press".to_string())
    );
    assert_eq!(db.list_sessions().unwrap(), vec![expected_session]);
    assert_eq!(db.list_sets(&session.id).unwrap(), sets);
    drop(db);
    cleanup(&path);
}

#[test]
fn test_settings_roundtrip_and_default_when_unset() {
    let path = temp_db_path("settings");
    let custom = UserSettings {
        unit: WeightUnit::Kg,
        bodyweight_lbs: 154.5,
        split_mode: SplitMode::ThreeDay,
        express_mode_default: true,
        include_optional_calves: true,
        deload_frequency_weeks: 4,
        haptics_enabled: false,
        sound_enabled: false,
        rest_compound_sec: 90,
        rest_isolation_sec: 45,
        dial_increments_lbs: vec![5.0, 10.0, 15.0],
    };

    {
        let db = IronDb::open(&path).unwrap();
        assert_eq!(
            db.get_settings().unwrap(),
            UserSettings::default(),
            "no saved row must yield UserSettings::default()"
        );
        db.save_settings(&custom).unwrap();
        assert_eq!(db.get_settings().unwrap(), custom);
    }

    let db = IronDb::open(&path).unwrap();
    assert_eq!(
        db.get_settings().unwrap(),
        custom,
        "settings must survive reopen"
    );
    drop(db);
    cleanup(&path);
}

#[test]
fn test_settings_blob_missing_field_uses_defaults() {
    // Decision (pinned here): UserSettings deserialization is resilient via
    // serde(default) at the container level — a stored JSON blob that is
    // missing newer fields still loads, filling them from Default.
    let path = temp_db_path("settings-partial");
    let db = IronDb::open(&path).unwrap();
    db.save_settings(&UserSettings::default()).unwrap();

    // Simulate an older blob written before the trailing fields existed.
    let partial_blob = r#"{
        "unit": "Kg",
        "bodyweight_lbs": 180.0,
        "split_mode": "ThreeDay",
        "express_mode_default": true,
        "include_optional_calves": true,
        "deload_frequency_weeks": 4
    }"#;
    {
        let conn = rusqlite::Connection::open(&path).unwrap();
        conn.execute(
            "UPDATE user_settings SET json_blob = ?1 WHERE id = 1",
            [partial_blob],
        )
        .unwrap();
    }

    let loaded = db.get_settings().unwrap();
    assert_eq!(loaded.unit, WeightUnit::Kg);
    assert_eq!(loaded.bodyweight_lbs, 180.0);
    assert_eq!(loaded.split_mode, SplitMode::ThreeDay);
    assert!(loaded.express_mode_default);
    assert!(loaded.include_optional_calves);
    assert_eq!(loaded.deload_frequency_weeks, 4);
    // Missing fields fall back to UserSettings::default() values.
    assert!(loaded.haptics_enabled);
    assert!(loaded.sound_enabled);
    assert_eq!(loaded.rest_compound_sec, 105);
    assert_eq!(loaded.rest_isolation_sec, 60);
    assert_eq!(
        loaded.dial_increments_lbs,
        DEFAULT_POWERBELL_INCREMENTS_LBS.to_vec()
    );
    drop(db);
    cleanup(&path);
}

#[test]
fn test_unknown_session_and_foreign_key_errors() {
    let path = temp_db_path("errors");
    let db = IronDb::open(&path).unwrap();

    let err = db.load_session("no-such-session").unwrap_err();
    assert!(
        matches!(err, IronDbError::SessionNotFound { .. }),
        "{err:?}"
    );

    let err = db
        .finish_session(
            "no-such-session",
            ts("2026-12-14T11:00:00Z"),
            0.0,
            None,
            None,
        )
        .unwrap_err();
    assert!(
        matches!(err, IronDbError::SessionNotFound { .. }),
        "{err:?}"
    );

    // logged_sets.session_id REFERENCES workout_sessions(id): a set for an
    // unknown session must be rejected (PRAGMA foreign_keys = ON).
    let mut orphan = sample_sets().into_iter().next().unwrap();
    orphan.session_id = "no-such-session".to_string();
    let err = db.log_set(&orphan).unwrap_err();
    assert!(matches!(err, IronDbError::Sql(_)), "{err:?}");
    drop(db);
    cleanup(&path);
}
