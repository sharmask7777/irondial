//! Schema v2 migration + tracker persistence tests (Task 2): the v2
//! tracker tables, v1 -> v2 migration preserving v1 data, check-in /
//! bodyweight / measurement CRUD with DB-layer validation, and the
//! bodyweight latest-by-date mirror into `settings.bodyweight_lbs`.

use chrono::{DateTime, Utc};
use iron_core::db::{IronDb, IronDbError};
use iron_core::models::{BodyweightLog, DayCheckin, Measurement, MeasurementSite, UserSettings};
use std::collections::HashSet;
use std::path::PathBuf;

const TODAY: &str = "2026-12-15";

/// The v1 schema exactly as a v1 build created it. Used to build a
/// genuine pre-migration database file, which `IronDb::open` must then
/// migrate to v2 without losing rows.
const SCHEMA_V1_RAW: &str = "
CREATE TABLE IF NOT EXISTS schema_migrations(
    version INTEGER PRIMARY KEY,
    applied_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS user_settings(
    id INTEGER PRIMARY KEY CHECK (id = 1),
    json_blob TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS exercises(
    id TEXT PRIMARY KEY,
    json_blob TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS workout_templates(
    id TEXT PRIMARY KEY,
    split_mode TEXT NOT NULL,
    day_order INTEGER NOT NULL,
    title TEXT NOT NULL,
    json_blob TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS workout_sessions(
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
CREATE TABLE IF NOT EXISTS logged_sets(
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
CREATE INDEX IF NOT EXISTS idx_sessions_started_at
    ON workout_sessions(started_at);
CREATE INDEX IF NOT EXISTS idx_sets_session_id
    ON logged_sets(session_id);
CREATE INDEX IF NOT EXISTS idx_sets_exercise_completed
    ON logged_sets(exercise_id, completed_at);
INSERT INTO schema_migrations(version, applied_at)
VALUES (1, '2026-12-01T00:00:00.000000000Z');
";

fn ts(s: &str) -> DateTime<Utc> {
    DateTime::parse_from_rfc3339(s).unwrap().with_timezone(&Utc)
}

fn temp_db_path(tag: &str) -> PathBuf {
    std::env::temp_dir().join(format!(
        "irondial-tracker-db-test-{tag}-{}.sqlite",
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

fn raw_sql(path: &PathBuf, sql: &str) -> Result<usize, rusqlite::Error> {
    let conn = rusqlite::Connection::open(path).unwrap();
    conn.execute_batch(sql)?;
    Ok(0)
}

fn sample_checkin(date: &str) -> DayCheckin {
    DayCheckin {
        date: date.to_string(),
        sleep_minutes: 420,
        sleep_quality: 4,
        soreness: 1,
        joint_pain: 0,
        morning_fatigue: 2,
        notes: Some("slept okay".to_string()),
        created_at: ts("2026-12-15T06:30:00Z"),
    }
}

fn sample_measurement(date: &str, site: MeasurementSite, value_cm: f64) -> Measurement {
    Measurement {
        date: date.to_string(),
        site,
        value_cm,
        created_at: ts("2026-12-15T06:35:00Z"),
    }
}

#[test]
fn fresh_db_migrates_to_schema_v2() {
    let path = temp_db_path("fresh-v2");
    let db = IronDb::open(&path).unwrap();
    // migrate() must be safely re-runnable at v2 too.
    db.migrate().unwrap();
    db.migrate().unwrap();
    drop(db);

    let tables = raw_names(&path, "table");
    for expected in ["day_checkins", "bodyweight_logs", "measurements"] {
        assert!(tables.contains(expected), "missing v2 table {expected}");
    }
    assert_eq!(
        raw_columns(&path, "day_checkins"),
        vec![
            "date",
            "sleep_minutes",
            "sleep_quality",
            "soreness",
            "joint_pain",
            "morning_fatigue",
            "notes",
            "created_at"
        ],
        "day_checkins columns must match the spec DDL"
    );
    assert_eq!(
        raw_columns(&path, "bodyweight_logs"),
        vec!["date", "weight_lbs", "created_at"],
        "bodyweight_logs columns must match the spec DDL"
    );
    assert_eq!(
        raw_columns(&path, "measurements"),
        vec!["date", "site", "value_cm", "created_at"],
        "measurements columns must match the spec DDL"
    );
    for version in [1, 2] {
        assert_eq!(
            raw_count(
                &path,
                &format!("SELECT COUNT(*) FROM schema_migrations WHERE version = {version}")
            ),
            1,
            "migration version {version} must be recorded exactly once"
        );
    }

    // The DDL CHECKs themselves must reject out-of-range rows.
    let bad_checkin = raw_sql(
        &path,
        "INSERT INTO day_checkins(date, sleep_minutes, sleep_quality, soreness, \
         joint_pain, morning_fatigue, notes, created_at) VALUES \
         ('2026-12-15', 420, 9, 1, 0, 2, NULL, '2026-12-15T06:30:00Z');",
    );
    assert!(bad_checkin.is_err(), "sleep_quality CHECK must reject 9");
    let bad_weight = raw_sql(
        &path,
        "INSERT INTO bodyweight_logs(date, weight_lbs, created_at) VALUES \
         ('2026-12-15', -1.0, '2026-12-15T06:30:00Z');",
    );
    assert!(bad_weight.is_err(), "weight CHECK must reject -1.0");
    // measurements PK is (date, site): a duplicate pair is rejected raw.
    raw_sql(
        &path,
        "INSERT INTO measurements(date, site, value_cm, created_at) VALUES \
         ('2026-12-15', 'chest', 100.0, '2026-12-15T06:35:00Z');",
    )
    .unwrap();
    let dup = raw_sql(
        &path,
        "INSERT INTO measurements(date, site, value_cm, created_at) VALUES \
         ('2026-12-15', 'chest', 101.0, '2026-12-15T06:35:00Z');",
    );
    assert!(
        dup.is_err(),
        "measurements PK(date, site) must reject duplicates"
    );
    cleanup(&path);
}

#[test]
fn v1_to_v2_migration_preserves_sessions_and_settings() {
    let path = temp_db_path("v1-to-v2");
    let custom_settings = UserSettings {
        bodyweight_lbs: 181.5,
        sleep_target_minutes: 480,
        ..UserSettings::default()
    };

    // Build a genuine v1 database file with raw SQL only.
    {
        let conn = rusqlite::Connection::open(&path).unwrap();
        conn.execute_batch(SCHEMA_V1_RAW).unwrap();
        conn.execute(
            "INSERT INTO user_settings(id, json_blob, updated_at) VALUES (1, ?1, ?2)",
            rusqlite::params![
                serde_json::to_string(&custom_settings).unwrap(),
                "2026-12-01T00:00:00.000000000Z"
            ],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO workout_sessions(id, template_id, started_at, ended_at, \
             week_number, is_deload, is_express, total_volume_lbs, \
             perceived_fatigue, notes) VALUES \
             ('session-v1', 'push_a', '2026-12-01T10:00:00.000000000Z', \
             '2026-12-01T11:00:00.000000000Z', 1, 0, 0, 1000.0, 3, 'v1 row')",
            [],
        )
        .unwrap();
    }

    // Opening through IronDb applies v2 sequentially and preserves v1 rows.
    {
        let db = IronDb::open(&path).unwrap();
        assert_eq!(db.get_settings().unwrap(), custom_settings);
        let sessions = db.list_sessions().unwrap();
        assert_eq!(sessions.len(), 1);
        assert_eq!(sessions[0].id, "session-v1");
        assert_eq!(sessions[0].notes.as_deref(), Some("v1 row"));

        let checkin = sample_checkin("2026-12-14");
        db.upsert_checkin(&checkin, TODAY).unwrap();
        assert_eq!(db.get_checkin("2026-12-14").unwrap(), Some(checkin));
    }

    // Idempotent reopen: versions recorded once each, data intact.
    let db = IronDb::open(&path).unwrap();
    assert_eq!(db.get_settings().unwrap(), custom_settings);
    assert_eq!(db.list_sessions().unwrap().len(), 1);
    assert_eq!(db.list_checkins("2026-12-01", TODAY).unwrap().len(), 1);
    drop(db);
    for version in [1, 2] {
        assert_eq!(
            raw_count(
                &path,
                &format!("SELECT COUNT(*) FROM schema_migrations WHERE version = {version}")
            ),
            1,
            "migration version {version} recorded exactly once after reopen"
        );
    }
    cleanup(&path);
}

#[test]
fn checkin_upsert_get_list_roundtrip() {
    let db = IronDb::open_in_memory().unwrap();

    let first = sample_checkin("2026-12-10");
    let third = sample_checkin("2026-12-12");
    db.upsert_checkin(&first, TODAY).unwrap();
    db.upsert_checkin(&third, TODAY).unwrap();

    assert_eq!(db.get_checkin("2026-12-10").unwrap(), Some(first.clone()));
    assert_eq!(db.get_checkin("2026-12-11").unwrap(), None);
    // Chronological order, inclusive bounds.
    assert_eq!(
        db.list_checkins("2026-12-01", TODAY).unwrap(),
        vec![first.clone(), third.clone()]
    );
    assert_eq!(
        db.list_checkins("2026-12-11", "2026-12-12").unwrap(),
        vec![third.clone()]
    );
    assert_eq!(
        db.list_checkins("2026-12-10", "2026-12-10").unwrap(),
        vec![first.clone()],
        "single-day range is inclusive on both ends"
    );

    // Upserting the same date replaces, never duplicates.
    let mut edited = first.clone();
    edited.sleep_minutes = 300;
    edited.soreness = 3;
    edited.notes = None;
    db.upsert_checkin(&edited, TODAY).unwrap();
    assert_eq!(db.get_checkin("2026-12-10").unwrap(), Some(edited.clone()));
    assert_eq!(db.list_checkins("2026-12-01", TODAY).unwrap().len(), 2);

    // Boundary values are accepted.
    let mut boundary = sample_checkin(TODAY);
    boundary.sleep_quality = 1;
    boundary.morning_fatigue = 5;
    boundary.soreness = 0;
    boundary.joint_pain = 3;
    db.upsert_checkin(&boundary, TODAY).unwrap();
    assert_eq!(db.get_checkin(TODAY).unwrap(), Some(boundary));
}

#[test]
fn checkin_rejects_future_bad_format_and_bad_ranges() {
    let db = IronDb::open_in_memory().unwrap();

    // Future dates are rejected (backfill of past dates is fine elsewhere).
    let future = sample_checkin("2026-12-16");
    let err = db.upsert_checkin(&future, TODAY).unwrap_err();
    assert!(matches!(err, IronDbError::InvalidInput(_)), "{err:?}");
    assert_eq!(db.get_checkin("2026-12-16").unwrap(), None);

    // Bad formats for the check-in date itself.
    for bad in [
        "2026-12-1",
        "12/15/2026",
        "2026-13-01",
        "2026-02-30",
        "",
        "20261215",
    ] {
        let mut bad_checkin = sample_checkin(bad);
        bad_checkin.date = bad.to_string();
        let err = db.upsert_checkin(&bad_checkin, TODAY).unwrap_err();
        assert!(
            matches!(err, IronDbError::InvalidInput(_)),
            "date {bad:?}: {err:?}"
        );
    }

    // A malformed `today` is rejected too (never silently compared).
    let err = db
        .upsert_checkin(&sample_checkin("2026-12-15"), "15-12-2026")
        .unwrap_err();
    assert!(matches!(err, IronDbError::InvalidInput(_)), "{err:?}");

    // Range violations mirroring the DDL CHECKs.
    let mut mutations: Vec<DayCheckin> = Vec::new();
    for quality in [0_u8, 6] {
        let mut c = sample_checkin(TODAY);
        c.sleep_quality = quality;
        mutations.push(c);
    }
    for fatigue in [0_u8, 6] {
        let mut c = sample_checkin(TODAY);
        c.morning_fatigue = fatigue;
        mutations.push(c);
    }
    for soreness in [4_u8, 255] {
        let mut c = sample_checkin(TODAY);
        c.soreness = soreness;
        mutations.push(c);
    }
    let mut joint = sample_checkin(TODAY);
    joint.joint_pain = 4;
    mutations.push(joint);
    for bad in mutations {
        let err = db.upsert_checkin(&bad, TODAY).unwrap_err();
        assert!(
            matches!(err, IronDbError::InvalidInput(_)),
            "{bad:?}: {err:?}"
        );
    }
    assert_eq!(
        db.get_checkin(TODAY).unwrap(),
        None,
        "rejected check-ins must not be stored"
    );

    // Reads validate their date arguments instead of guessing.
    let err = db.get_checkin("not-a-date").unwrap_err();
    assert!(matches!(err, IronDbError::InvalidInput(_)), "{err:?}");
    for (from, to) in [
        ("2026-13-01", TODAY),
        (TODAY, "bogus"),
        ("2026-12-15", "2026-12-01"),
    ] {
        let err = db.list_checkins(from, to).unwrap_err();
        assert!(
            matches!(err, IronDbError::InvalidInput(_)),
            "{from}..{to}: {err:?}"
        );
    }
}

#[test]
fn bodyweight_mirror_latest_by_date_wins_and_backfill_no_regress() {
    let db = IronDb::open_in_memory().unwrap();
    db.save_settings(&UserSettings::default()).unwrap();

    db.log_bodyweight("2026-12-10", 180.0, TODAY).unwrap();
    assert_eq!(db.get_settings().unwrap().bodyweight_lbs, 180.0);

    db.log_bodyweight("2026-12-12", 179.0, TODAY).unwrap();
    assert_eq!(db.get_settings().unwrap().bodyweight_lbs, 179.0);

    // Backfilling an older date must NOT regress the settings scalar.
    db.log_bodyweight("2026-12-11", 185.0, TODAY).unwrap();
    assert_eq!(db.get_settings().unwrap().bodyweight_lbs, 179.0);
    db.log_bodyweight("2026-12-01", 190.0, TODAY).unwrap();
    assert_eq!(db.get_settings().unwrap().bodyweight_lbs, 179.0);

    // Editing the latest date's weight moves the mirror to the new value.
    db.log_bodyweight("2026-12-12", 178.0, TODAY).unwrap();
    assert_eq!(db.get_settings().unwrap().bodyweight_lbs, 178.0);

    // Editing an older date still leaves the mirror alone.
    db.log_bodyweight("2026-12-10", 175.0, TODAY).unwrap();
    assert_eq!(db.get_settings().unwrap().bodyweight_lbs, 178.0);

    // Chronological list: 4 distinct dates, latest editing replaced in place.
    let logs = db.list_bodyweight().unwrap();
    let dates: Vec<&str> = logs.iter().map(|log| log.date.as_str()).collect();
    assert_eq!(
        dates,
        vec!["2026-12-01", "2026-12-10", "2026-12-11", "2026-12-12"]
    );
    let weights: Vec<f64> = logs.iter().map(|log| log.weight_lbs).collect();
    assert_eq!(weights, vec![190.0, 175.0, 185.0, 178.0]);
}

#[test]
fn bodyweight_rejects_future_bad_format_and_nonpositive_weights() {
    let db = IronDb::open_in_memory().unwrap();
    db.log_bodyweight("2026-12-14", 180.0, TODAY).unwrap();

    for (date, weight) in [
        ("2026-12-16", 180.0), // future
        ("2026-2-3", 180.0),   // bad format
        (TODAY, 0.0),
        (TODAY, -5.0),
        (TODAY, f64::NAN),
        (TODAY, f64::INFINITY),
    ] {
        let err = db.log_bodyweight(date, weight, TODAY).unwrap_err();
        assert!(
            matches!(err, IronDbError::InvalidInput(_)),
            "{date} {weight}: {err:?}"
        );
    }
    let err = db.log_bodyweight(TODAY, 180.0, "2026/12/15").unwrap_err();
    assert!(matches!(err, IronDbError::InvalidInput(_)), "{err:?}");

    // Nothing was stored and the mirror still reflects the one valid log.
    let logs = db.list_bodyweight().unwrap();
    assert_eq!(logs.len(), 1);
    assert_eq!(logs[0].date, "2026-12-14");
    assert_eq!(db.get_settings().unwrap().bodyweight_lbs, 180.0);
}

#[test]
fn measurement_upsert_replaces_same_date_and_site() {
    let db = IronDb::open_in_memory().unwrap();

    let chest = sample_measurement("2026-12-10", MeasurementSite::Chest, 100.0);
    let waist = sample_measurement("2026-12-10", MeasurementSite::Waist, 90.0);
    let later_chest = sample_measurement("2026-12-11", MeasurementSite::Chest, 101.0);
    db.upsert_measurement(&chest).unwrap();
    db.upsert_measurement(&waist).unwrap();
    db.upsert_measurement(&later_chest).unwrap();
    assert_eq!(
        db.list_measurements().unwrap(),
        vec![chest.clone(), waist.clone(), later_chest.clone()]
    );

    // Same (date, site) replaces the value (and created_at) in place.
    let mut corrected = chest.clone();
    corrected.value_cm = 99.5;
    corrected.created_at = ts("2026-12-15T07:00:00Z");
    db.upsert_measurement(&corrected).unwrap();
    let logs = db.list_measurements().unwrap();
    assert_eq!(
        logs.len(),
        3,
        "upsert must not duplicate a (date, site) pair"
    );
    assert_eq!(logs[0], corrected);

    // Every site round-trips through its stored string.
    for site in [
        MeasurementSite::Chest,
        MeasurementSite::Arm,
        MeasurementSite::Waist,
        MeasurementSite::Hip,
        MeasurementSite::Thigh,
        MeasurementSite::Calf,
    ] {
        let m = sample_measurement("2026-12-12", site, 50.0);
        db.upsert_measurement(&m).unwrap();
        assert!(db.list_measurements().unwrap().contains(&m), "{m:?}");
    }
}

#[test]
fn measurement_rejects_bad_dates_and_nonpositive_values() {
    let db = IronDb::open_in_memory().unwrap();
    db.upsert_measurement(&sample_measurement(
        "2026-12-10",
        MeasurementSite::Arm,
        35.0,
    ))
    .unwrap();

    for bad in [
        sample_measurement("2026-2-10", MeasurementSite::Arm, 35.0),
        sample_measurement("not-a-date", MeasurementSite::Arm, 35.0),
        sample_measurement("2026-12-10", MeasurementSite::Arm, 0.0),
        sample_measurement("2026-12-10", MeasurementSite::Arm, -1.0),
        sample_measurement("2026-12-10", MeasurementSite::Arm, f64::NAN),
        sample_measurement("2026-12-10", MeasurementSite::Arm, f64::INFINITY),
    ] {
        let err = db.upsert_measurement(&bad).unwrap_err();
        assert!(
            matches!(err, IronDbError::InvalidInput(_)),
            "{bad:?}: {err:?}"
        );
    }

    let logs = db.list_measurements().unwrap();
    assert_eq!(logs.len(), 1, "rejected measurements must not be stored");
    assert_eq!(logs[0].value_cm, 35.0);
}

#[test]
fn tracker_rows_survive_reopen() {
    let path = temp_db_path("tracker-reopen");
    let checkin = sample_checkin("2026-12-14");
    let measurement = sample_measurement("2026-12-14", MeasurementSite::Waist, 88.5);
    {
        let db = IronDb::open(&path).unwrap();
        db.upsert_checkin(&checkin, TODAY).unwrap();
        let logged: BodyweightLog = db.log_bodyweight(TODAY, 182.0, TODAY).unwrap();
        assert_eq!(logged.date, TODAY);
        assert_eq!(logged.weight_lbs, 182.0);
        db.upsert_measurement(&measurement).unwrap();
    }
    let db = IronDb::open(&path).unwrap();
    assert_eq!(db.get_checkin("2026-12-14").unwrap(), Some(checkin));
    assert_eq!(db.list_measurements().unwrap(), vec![measurement]);
    let logs = db.list_bodyweight().unwrap();
    assert_eq!(logs.len(), 1);
    assert_eq!(logs[0].weight_lbs, 182.0);
    assert_eq!(db.get_settings().unwrap().bodyweight_lbs, 182.0);
    drop(db);
    cleanup(&path);
}
