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
            set_type: iron_core::models::SetType::Warmup,
            added_weight_lbs: None,
            rest_before_sec: None,
            set_duration_sec: None,
            rep_segments: Vec::new(),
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
            set_type: iron_core::models::SetType::Working,
            added_weight_lbs: None,
            rest_before_sec: None,
            set_duration_sec: None,
            rep_segments: Vec::new(),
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
            set_type: iron_core::models::SetType::Working,
            added_weight_lbs: None,
            rest_before_sec: None,
            set_duration_sec: None,
            rep_segments: Vec::new(),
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
            "completed_at",
            "set_type",
            "added_weight_lbs",
            "rest_before_sec",
            "set_duration_sec",
            "rep_segments_json"
        ],
        "logged_sets columns must match SPEC §5.2 + SCHEMA_V3"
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
        33,
        "33 seeded exercises (23 programmed + 5 swaps + 5 knee-safe lower body)"
    );
    let templates = db.list_templates().unwrap();
    assert_eq!(
        templates.len(),
        8,
        "8 seeded templates (4-day + 3-day + extra lower body)"
    );

    // Verify the actual rows in the SQLite file, not just the API views.
    assert_eq!(raw_count(&path, "SELECT COUNT(*) FROM exercises"), 33);
    assert_eq!(
        raw_count(&path, "SELECT COUNT(DISTINCT id) FROM exercises"),
        33,
        "exercise ids must be duplicate-free after seeding twice"
    );
    assert_eq!(
        raw_count(&path, "SELECT COUNT(*) FROM workout_templates"),
        8
    );
    assert_eq!(
        raw_count(&path, "SELECT COUNT(DISTINCT id) FROM workout_templates"),
        8,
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
        sets: sets.iter().map(LoggedSet::normalized).collect(),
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
fn test_finish_twice_second_errors_and_first_values_unchanged() {
    let path = temp_db_path("finish-twice");
    let db = IronDb::open(&path).unwrap();
    db.create_session(&sample_session()).unwrap();

    let first_ended_at = ts("2026-12-14T11:00:00Z");
    db.finish_session(
        "session-test-1",
        first_ended_at,
        1250.5,
        Some(3),
        Some("felt strong"),
    )
    .unwrap();

    // Second finish (different values) must be rejected...
    let err = db
        .finish_session(
            "session-test-1",
            ts("2026-12-14T12:00:00Z"),
            9999.0,
            Some(5),
            Some("overwrite attempt"),
        )
        .unwrap_err();
    assert!(
        matches!(err, IronDbError::AlreadyFinished { .. }),
        "{err:?}"
    );

    // ...and the first finish's values stay untouched.
    let loaded = db.load_session("session-test-1").unwrap().session;
    assert_eq!(loaded.ended_at, Some(first_ended_at));
    assert_eq!(loaded.total_volume_lbs, 1250.5);
    assert_eq!(loaded.perceived_fatigue, Some(3));
    assert_eq!(loaded.notes.as_deref(), Some("felt strong"));

    // Unknown id is a distinct not-found error.
    let err = db
        .finish_session(
            "no-such-session",
            ts("2026-12-14T12:00:00Z"),
            0.0,
            None,
            None,
        )
        .unwrap_err();
    assert!(
        matches!(err, IronDbError::SessionNotFound { .. }),
        "{err:?}"
    );
    drop(db);
    cleanup(&path);
}

#[test]
fn test_update_set_roundtrip_keeps_exercise_and_warmup() {
    let path = temp_db_path("update-set");
    let db = IronDb::open(&path).unwrap();
    db.create_session(&sample_session()).unwrap();
    for set in sample_sets() {
        db.log_set(&set).unwrap();
    }

    // Edit a working set: only weight/reps/rir change; exercise,
    // warmup flag and set_number stay immutable.
    db.update_set("set-2", 30.0, 12, 0).unwrap();
    // Warmup sets are editable too, but remain warmups.
    db.update_set("set-1", 12.5, 8, 3).unwrap();

    let loaded = db.list_sets("session-test-1").unwrap();
    assert_eq!(loaded.len(), 3);
    let edited = &loaded[1];
    assert_eq!(edited.weight_lbs, 30.0);
    assert_eq!(edited.reps, 12);
    assert_eq!(edited.rir, 0);
    assert_eq!(edited.exercise_id, "floor_press_db");
    assert_eq!(edited.swapped_from_id.as_deref(), Some("flat_db_press"));
    assert_eq!(edited.set_number, 2);
    assert!(!edited.is_warmup);
    let warmup = &loaded[0];
    assert_eq!(warmup.weight_lbs, 12.5);
    assert_eq!(warmup.reps, 8);
    assert_eq!(warmup.rir, 3);
    assert!(warmup.is_warmup, "is_warmup is immutable via update_set");

    // Validation: finite, non-negative weight only.
    for bad_weight in [-1.0, f64::NAN, f64::INFINITY] {
        let err = db.update_set("set-2", bad_weight, 10, 1).unwrap_err();
        assert!(
            matches!(err, IronDbError::InvalidInput(_)),
            "weight {bad_weight}: {err:?}"
        );
    }
    // Rejected updates leave the stored set untouched.
    assert_eq!(db.list_sets("session-test-1").unwrap()[1].weight_lbs, 30.0);

    let err = db.update_set("no-such-set", 10.0, 10, 1).unwrap_err();
    assert!(matches!(err, IronDbError::SetNotFound { .. }), "{err:?}");
    drop(db);
    cleanup(&path);
}

#[test]
fn test_delete_set_roundtrip() {
    let path = temp_db_path("delete-set");
    let db = IronDb::open(&path).unwrap();
    db.create_session(&sample_session()).unwrap();
    for set in sample_sets() {
        db.log_set(&set).unwrap();
    }

    db.delete_set("set-2").unwrap();
    let loaded = db.list_sets("session-test-1").unwrap();
    assert_eq!(
        loaded.iter().map(|s| s.id.as_str()).collect::<Vec<_>>(),
        vec!["set-1", "set-3"]
    );

    // Deleting again (or an unknown id) is an error, not a no-op.
    let err = db.delete_set("set-2").unwrap_err();
    assert!(matches!(err, IronDbError::SetNotFound { .. }), "{err:?}");
    drop(db);
    cleanup(&path);
}

#[test]
fn test_delete_session_cascades_sets() {
    let path = temp_db_path("delete-session");
    let db = IronDb::open(&path).unwrap();
    db.create_session(&sample_session()).unwrap();
    for set in sample_sets() {
        db.log_set(&set).unwrap();
    }
    // A second session whose sets must survive.
    let mut other = sample_session();
    other.id = "session-test-2".to_string();
    db.create_session(&other).unwrap();
    let mut other_set = sample_sets().into_iter().next().unwrap();
    other_set.id = "set-other".to_string();
    other_set.session_id = "session-test-2".to_string();
    db.log_set(&other_set).unwrap();

    db.delete_session("session-test-1").unwrap();

    let err = db.load_session("session-test-1").unwrap_err();
    assert!(
        matches!(err, IronDbError::SessionNotFound { .. }),
        "{err:?}"
    );
    // FK ON DELETE CASCADE (PRAGMA foreign_keys = ON at open): no
    // orphaned sets remain for the deleted session.
    assert_eq!(db.list_sets("session-test-1").unwrap(), Vec::new());
    assert_eq!(db.list_sets("session-test-2").unwrap().len(), 1);
    assert_eq!(db.list_sessions().unwrap().len(), 1);

    let err = db.delete_session("session-test-1").unwrap_err();
    assert!(
        matches!(err, IronDbError::SessionNotFound { .. }),
        "{err:?}"
    );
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
        sleep_target_minutes: 480,
        rotation_order: vec![],
        include_lower_body_day: false,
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
    assert_eq!(loaded.rotation_order, Vec::<String>::new());
    assert!(!loaded.include_lower_body_day);
    drop(db);
    cleanup(&path);
}

#[test]
fn test_settings_blob_missing_regimen_fields_loads_defaults() {
    // A DB blob written by the pre-regimen build has all 12 earlier
    // settings fields but no `rotation_order` / `include_lower_body_day`;
    // those load from Default while the saved values are preserved.
    let path = temp_db_path("settings-pre-regimen");
    let db = IronDb::open(&path).unwrap();
    db.save_settings(&UserSettings::default()).unwrap();

    let pre_regimen_blob = r#"{
        "unit": "Kg",
        "bodyweight_lbs": 180.0,
        "split_mode": "ThreeDay",
        "express_mode_default": true,
        "include_optional_calves": true,
        "deload_frequency_weeks": 4,
        "haptics_enabled": false,
        "sound_enabled": false,
        "rest_compound_sec": 90,
        "rest_isolation_sec": 45,
        "dial_increments_lbs": [5.0, 10.0, 15.0],
        "sleep_target_minutes": 480
    }"#;
    {
        let conn = rusqlite::Connection::open(&path).unwrap();
        conn.execute(
            "UPDATE user_settings SET json_blob = ?1 WHERE id = 1",
            [pre_regimen_blob],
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
    assert!(!loaded.haptics_enabled);
    assert!(!loaded.sound_enabled);
    assert_eq!(loaded.rest_compound_sec, 90);
    assert_eq!(loaded.rest_isolation_sec, 45);
    assert_eq!(loaded.dial_increments_lbs, vec![5.0, 10.0, 15.0]);
    assert_eq!(loaded.sleep_target_minutes, 480);
    assert_eq!(loaded.rotation_order, Vec::<String>::new());
    assert!(!loaded.include_lower_body_day);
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

#[test]
#[allow(clippy::too_many_lines)]
fn v2_to_v3_migration_preserves_sets_and_persists_segments_and_rest() {
    use iron_core::models::{RepSegment, SetType};

    let path = temp_db_path("v2-to-v3");
    cleanup(&path);

    // Create a v2 database with a legacy logged_sets row (no v3 columns).
    {
        let conn = rusqlite::Connection::open(&path).unwrap();
        conn.execute_batch(
            "CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL);
             INSERT INTO schema_migrations (version, applied_at) VALUES (1, '2026-12-01T00:00:00Z');
             INSERT INTO schema_migrations (version, applied_at) VALUES (2, '2026-12-01T00:00:00Z');
             CREATE TABLE user_settings (id INTEGER PRIMARY KEY CHECK (id = 1), json_blob TEXT NOT NULL, updated_at TEXT NOT NULL);
             CREATE TABLE exercises (id TEXT PRIMARY KEY, json_blob TEXT NOT NULL);
             CREATE TABLE workout_templates (id TEXT PRIMARY KEY, split_mode TEXT NOT NULL, day_order INTEGER NOT NULL, title TEXT NOT NULL, json_blob TEXT NOT NULL);
             CREATE TABLE workout_sessions (
                 id TEXT PRIMARY KEY,
                 template_id TEXT NOT NULL,
                 started_at TEXT NOT NULL,
                 ended_at TEXT,
                 week_number INTEGER NOT NULL,
                 is_deload INTEGER NOT NULL,
                 is_express INTEGER NOT NULL,
                 total_volume_lbs REAL NOT NULL,
                 perceived_fatigue INTEGER,
                 notes TEXT
             );
             CREATE TABLE logged_sets (
                 id TEXT PRIMARY KEY,
                 session_id TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
                 exercise_id TEXT NOT NULL,
                 swapped_from_id TEXT,
                 exercise_order INTEGER NOT NULL,
                 set_number INTEGER NOT NULL,
                 weight_lbs REAL NOT NULL,
                 reps INTEGER NOT NULL,
                 rir INTEGER NOT NULL,
                 is_warmup INTEGER NOT NULL,
                 completed_at TEXT NOT NULL
             );
             CREATE TABLE day_checkins (
                 date TEXT PRIMARY KEY,
                 sleep_minutes INTEGER NOT NULL,
                 sleep_quality INTEGER NOT NULL,
                 soreness INTEGER NOT NULL,
                 joint_pain INTEGER NOT NULL,
                 morning_fatigue INTEGER NOT NULL,
                 notes TEXT,
                 created_at TEXT NOT NULL
             );
             CREATE TABLE bodyweight_logs (
                 date TEXT PRIMARY KEY,
                 weight_lbs REAL NOT NULL,
                 created_at TEXT NOT NULL
             );
             CREATE TABLE measurements (
                 date TEXT NOT NULL,
                 site TEXT NOT NULL,
                 value_cm REAL NOT NULL,
                 created_at TEXT NOT NULL,
                 PRIMARY KEY (date, site)
             );
             INSERT INTO workout_sessions (id, template_id, started_at, ended_at, week_number, is_deload, is_express, total_volume_lbs, perceived_fatigue, notes)
             VALUES ('s-v2', 'push_a', '2026-12-01T10:00:00Z', '2026-12-01T10:45:00Z', 1, 0, 0, 240.0, 3, '');
             INSERT INTO logged_sets (id, session_id, exercise_id, swapped_from_id, exercise_order, set_number, weight_lbs, reps, rir, is_warmup, completed_at)
             VALUES ('set-v2', 's-v2', 'db_bench_press', NULL, 1, 1, 30.0, 8, 2, 0, '2026-12-01T10:05:00Z');",
        )
        .unwrap();
    }

    // Open with IronDb::open (runs migrate() to v3).
    {
        let db = IronDb::open(&path).unwrap();
        let sets = db.list_sets("s-v2").unwrap();
        assert_eq!(sets.len(), 1);
        assert_eq!(sets[0].set_type, SetType::Working);
        assert_eq!(sets[0].rep_segments, [] as [RepSegment; 0]);

        // Insert a multi-segment set with rest_before_sec, set_duration_sec, added_weight_lbs.
        let multi_set = LoggedSet {
            id: "set-v3".to_string(),
            session_id: "s-v2".to_string(),
            exercise_id: "ts100_dips".to_string(),
            swapped_from_id: None,
            exercise_order: 2,
            set_number: 2,
            weight_lbs: 25.0,
            reps: 5,
            rir: 1,
            is_warmup: false,
            completed_at: ts("2026-12-01T10:08:00Z"),
            set_type: SetType::Working,
            added_weight_lbs: Some(10.0),
            rest_before_sec: Some(95),
            set_duration_sec: Some(42),
            rep_segments: vec![
                RepSegment {
                    weight_lbs: 25.0,
                    added_weight_lbs: Some(10.0),
                    reps: 3,
                    failed_reps: 0,
                    break_after_sec: Some(12),
                },
                RepSegment {
                    weight_lbs: 25.0,
                    added_weight_lbs: Some(10.0),
                    reps: 2,
                    failed_reps: 1,
                    break_after_sec: None,
                },
            ],
        };
        db.log_set(&multi_set).unwrap();

        // Update segments and verify weight_lbs/reps recompute without wiping breaks.
        let updated = db
            .update_set_segments(
                "set-v3",
                &[
                    RepSegment {
                        weight_lbs: 30.0,
                        added_weight_lbs: Some(15.0),
                        reps: 4,
                        failed_reps: 0,
                        break_after_sec: Some(15),
                    },
                    RepSegment {
                        weight_lbs: 25.0,
                        added_weight_lbs: Some(10.0),
                        reps: 3,
                        failed_reps: 0,
                        break_after_sec: None,
                    },
                ],
                Some(15.0),
                SetType::DropSet,
                0,
            )
            .unwrap();
        assert_eq!(updated.weight_lbs, 30.0);
        assert_eq!(updated.reps, 7);
        assert_eq!(updated.set_type, SetType::DropSet);
        assert_eq!(updated.rep_segments[0].break_after_sec, Some(15));
    }

    // Reopen DB and verify all v3 fields survive round-trip.
    {
        let db = IronDb::open(&path).unwrap();
        let sets = db.list_sets("s-v2").unwrap();
        let s3 = sets.iter().find(|s| s.id == "set-v3").unwrap();
        assert_eq!(s3.weight_lbs, 30.0);
        assert_eq!(s3.reps, 7);
        assert_eq!(s3.set_type, SetType::DropSet);
        assert_eq!(s3.added_weight_lbs, Some(15.0));
        assert_eq!(s3.rest_before_sec, Some(95));
        assert_eq!(s3.set_duration_sec, Some(42));
        assert_eq!(s3.rep_segments.len(), 2);
        assert_eq!(s3.rep_segments[0].break_after_sec, Some(15));
    }

    cleanup(&path);
}
