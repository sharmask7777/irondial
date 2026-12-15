use chrono::{DateTime, Utc};
use iron_core::models::{LoggedSet, SplitMode, UserSettings, WeightUnit, WorkoutSession};
use iron_core::portability::{export_backup, export_csv, import_backup};
use iron_core::{IronDb, SessionDetail};
use serde_json::{json, Value};

fn ts(s: &str) -> DateTime<Utc> {
    DateTime::parse_from_rfc3339(s).unwrap().with_timezone(&Utc)
}

fn custom_settings() -> UserSettings {
    UserSettings {
        unit: WeightUnit::Kg,
        bodyweight_lbs: 181.5,
        split_mode: SplitMode::ThreeDay,
        express_mode_default: true,
        include_optional_calves: true,
        deload_frequency_weeks: 4,
        haptics_enabled: false,
        sound_enabled: false,
        rest_compound_sec: 90,
        rest_isolation_sec: 45,
        dial_increments_lbs: vec![5.0, 12.5, 52.5],
        sleep_target_minutes: 480,
    }
}

fn sample_session() -> WorkoutSession {
    WorkoutSession {
        id: "session-export-1".to_string(),
        template_id: "push_a".to_string(),
        started_at: ts("2026-12-14T10:00:00Z"),
        ended_at: None,
        week_number: 2,
        is_deload: false,
        is_express: true,
        total_volume_lbs: 0.0,
        perceived_fatigue: None,
        notes: None,
    }
}

fn sample_sets() -> Vec<LoggedSet> {
    vec![
        LoggedSet {
            id: "set-warmup-1".to_string(),
            session_id: "session-export-1".to_string(),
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
        LoggedSet {
            id: "set-work-1".to_string(),
            session_id: "session-export-1".to_string(),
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
            id: "set-work-2".to_string(),
            session_id: "session-export-1".to_string(),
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

/// Populate `db` with custom settings plus one finished session (warmup +
/// swapped working set + bodyweight set). Returns the expected detail.
fn populate(db: &IronDb, settings: &UserSettings) -> SessionDetail {
    db.save_settings(settings).unwrap();
    let session = sample_session();
    db.create_session(&session).unwrap();
    for set in sample_sets() {
        db.log_set(&set).unwrap();
    }
    db.finish_session(
        &session.id,
        ts("2026-12-14T11:00:00Z"),
        1250.5,
        Some(3),
        Some("felt strong"),
    )
    .unwrap();

    let mut expected_session = session;
    expected_session.ended_at = Some(ts("2026-12-14T11:00:00Z"));
    expected_session.total_volume_lbs = 1250.5;
    expected_session.perceived_fatigue = Some(3);
    expected_session.notes = Some("felt strong".to_string());
    SessionDetail {
        session: expected_session,
        sets: sample_sets(),
    }
}

/// Exported backup as a JSON value with `exported_at` removed, so two exports
/// of identical data compare equal despite differing export timestamps.
fn normalized_export(db: &IronDb) -> Value {
    let mut value: Value = serde_json::from_str(&export_backup(db).unwrap()).unwrap();
    value
        .as_object_mut()
        .unwrap()
        .remove("exported_at")
        .unwrap();
    value
}

struct Snapshot {
    settings: UserSettings,
    detail: SessionDetail,
    backup: Value,
}

fn snapshot(db: &IronDb, detail: SessionDetail) -> Snapshot {
    Snapshot {
        settings: db.get_settings().unwrap(),
        detail,
        backup: normalized_export(db),
    }
}

fn assert_unchanged(db: &IronDb, snap: &Snapshot) {
    assert_eq!(
        db.get_settings().unwrap(),
        snap.settings,
        "settings changed"
    );
    assert_eq!(
        db.load_session(&snap.detail.session.id).unwrap(),
        snap.detail,
        "session changed"
    );
    assert_eq!(
        normalized_export(db),
        snap.backup,
        "backup content changed after rejected import"
    );
}

#[test]
fn test_json_backup_restore_lossless() {
    let src = IronDb::open_in_memory().unwrap();
    let settings = custom_settings();
    let expected = populate(&src, &settings);
    let exported = export_backup(&src).unwrap();

    // Backup shape: exactly the documented top-level sections (compared as
    // a set — serde_json's default Value map does not preserve key order).
    let value: Value = serde_json::from_str(&exported).unwrap();
    let mut keys: Vec<&str> = value
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    keys.sort_unstable();
    assert_eq!(
        keys,
        vec![
            "exercises",
            "exported_at",
            "schema_version",
            "sessions",
            "settings",
            "templates"
        ]
    );
    assert_eq!(value["schema_version"], json!(1));
    assert!(value["exported_at"].is_string());
    let entry = &value["sessions"][0];
    assert!(
        entry.get("session").is_some(),
        "session entry needs `session`"
    );
    assert!(entry.get("sets").is_some(), "session entry needs `sets`");

    // Wipe-equivalent: a brand-new (seeded) DB, then import.
    let dst = IronDb::open_in_memory().unwrap();
    import_backup(&dst, &exported).unwrap();

    assert_eq!(dst.get_settings().unwrap(), settings);
    assert_eq!(dst.load_session(&expected.session.id).unwrap(), expected);
    assert_eq!(
        serde_json::to_string(&dst.list_exercises().unwrap()).unwrap(),
        serde_json::to_string(&src.list_exercises().unwrap()).unwrap()
    );
    assert_eq!(
        serde_json::to_string(&dst.list_templates().unwrap()).unwrap(),
        serde_json::to_string(&src.list_templates().unwrap()).unwrap()
    );

    // Whole-backup equality modulo the export timestamp.
    let mut src_value: Value = serde_json::from_str(&exported).unwrap();
    src_value.as_object_mut().unwrap().remove("exported_at");
    assert_eq!(normalized_export(&dst), src_value);
}

#[test]
fn test_import_replaces_existing_data() {
    let src = IronDb::open_in_memory().unwrap();
    let settings = custom_settings();
    let expected = populate(&src, &settings);
    let exported = export_backup(&src).unwrap();

    // Destination already holds unrelated data: REPLACE semantics must clear
    // it (sessions/settings/exercises/templates are wholesale replaced).
    let dst = IronDb::open_in_memory().unwrap();
    let mut stale_session = sample_session();
    stale_session.id = "session-stale".to_string();
    dst.create_session(&stale_session).unwrap();
    dst.save_settings(&UserSettings::default()).unwrap();

    import_backup(&dst, &exported).unwrap();

    assert!(dst.load_session("session-stale").is_err());
    assert_eq!(dst.get_settings().unwrap(), settings);
    let ids: Vec<String> = dst
        .list_sessions()
        .unwrap()
        .into_iter()
        .map(|s| s.id)
        .collect();
    assert_eq!(ids, vec![expected.session.id]);
}

#[test]
fn test_corrupt_json_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    let snap = snapshot(&db, detail);

    let err = import_backup(&db, "{ this is not json !!!").unwrap_err();
    assert!(err.to_string().contains("JSON"), "{err}");
    assert_unchanged(&db, &snap);
}

#[test]
fn test_wrong_or_missing_schema_version_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();

    // Wrong version value.
    let mut wrong: Value = serde_json::from_str(&exported).unwrap();
    wrong["schema_version"] = json!(999);
    assert!(import_backup(&db, &wrong.to_string()).is_err());
    assert_unchanged(&db, &snap);

    // Missing schema_version entirely.
    let mut missing: Value = serde_json::from_str(&exported).unwrap();
    missing.as_object_mut().unwrap().remove("schema_version");
    assert!(import_backup(&db, &missing.to_string()).is_err());
    assert_unchanged(&db, &snap);

    // Missing a required section.
    let mut truncated: Value = serde_json::from_str(&exported).unwrap();
    truncated.as_object_mut().unwrap().remove("sessions");
    assert!(import_backup(&db, &truncated.to_string()).is_err());
    assert_unchanged(&db, &snap);
}

#[test]
fn test_truncated_settings_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();

    // UserSettings has #[serde(default)] for DB blobs, but a backup must be
    // complete: dropping one settings field must be rejected, not defaulted.
    let mut truncated: Value = serde_json::from_str(&exported).unwrap();
    truncated["settings"]
        .as_object_mut()
        .unwrap()
        .remove("rest_compound_sec");
    let err = import_backup(&db, &truncated.to_string()).unwrap_err();
    assert!(
        err.to_string().contains("rest_compound_sec"),
        "error must name the missing field: {err}"
    );
    assert_unchanged(&db, &snap);
}

#[test]
fn test_knee_load_tampered_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();

    // Every exercise must carry KneeLoad::None; any other variant is invalid.
    let mut tampered: Value = serde_json::from_str(&exported).unwrap();
    tampered["exercises"][0]["knee_load"] = json!("High");
    assert!(import_backup(&db, &tampered.to_string()).is_err());
    assert_unchanged(&db, &snap);

    // Missing knee_load is likewise rejected (no silent default).
    let mut missing: Value = serde_json::from_str(&exported).unwrap();
    missing["exercises"][0]
        .as_object_mut()
        .unwrap()
        .remove("knee_load");
    assert!(import_backup(&db, &missing.to_string()).is_err());
    assert_unchanged(&db, &snap);
}

#[test]
fn test_unknown_session_ref_in_set_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();

    let mut tampered: Value = serde_json::from_str(&exported).unwrap();
    tampered["sessions"][0]["sets"][0]["session_id"] = json!("ghost-session");
    let err = import_backup(&db, &tampered.to_string()).unwrap_err();
    assert!(err.to_string().contains("ghost-session"), "{err}");
    assert_unchanged(&db, &snap);
}

#[test]
fn test_non_finite_weight_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();

    // 1e999 overflows f64; whether the JSON parser or the finite check
    // rejects it, the import must fail and leave the DB untouched.
    let tampered = exported.replace("\"weight_lbs\": 10.0", "\"weight_lbs\": 1e999");
    assert_ne!(
        tampered, exported,
        "fixture weight must be present to tamper"
    );
    assert!(import_backup(&db, &tampered).is_err());
    assert_unchanged(&db, &snap);
}

#[test]
fn test_csv_export_headers_and_rows() {
    let db = IronDb::open_in_memory().unwrap();
    populate(&db, &custom_settings());

    let csv = export_csv(&db).unwrap();
    let mut lines = csv.lines();
    assert_eq!(
        lines.next().unwrap(),
        "session_id,started_at,ended_at,template_id,exercise_id,swapped_from_id,exercise_order,set_number,weight_lbs,reps,rir,is_warmup,completed_at,is_deload,is_express,perceived_fatigue"
    );

    let rows: Vec<Vec<&str>> = lines.map(|line| line.split(',').collect()).collect();
    assert_eq!(rows.len(), 3, "one flat row per set, warmups included");
    for row in &rows {
        assert_eq!(row.len(), 16, "row must have 16 fields: {row:?}");
        assert_eq!(row[0], "session-export-1");
        assert_eq!(row[2], "2026-12-14T11:00:00Z");
        assert_eq!(row[3], "push_a");
        assert_eq!(row[13], "false", "is_deload");
        assert_eq!(row[14], "true", "is_express");
        assert_eq!(row[15], "3", "perceived_fatigue repeated per row");
    }

    // Warmup row is present in the flat log (CSV keeps warmups; analytics
    // excludes them, the raw log must not).
    let warmup = rows.iter().find(|row| row[11] == "true").unwrap();
    assert_eq!(warmup[4], "flat_db_press");
    assert_eq!(warmup[5], "", "no swap origin on the warmup row");
    assert_eq!(warmup[8].parse::<f64>().unwrap(), 10.0);

    // Swapped working row carries its origin.
    let swapped = rows.iter().find(|row| row[4] == "floor_press_db").unwrap();
    assert_eq!(swapped[5], "flat_db_press");
    assert_eq!(swapped[8].parse::<f64>().unwrap(), 25.0);
    assert_eq!(swapped[11], "false");

    // Empty DB: header only.
    let empty = IronDb::open_in_memory().unwrap();
    let csv = export_csv(&empty).unwrap();
    assert_eq!(csv.lines().count(), 1);
}
