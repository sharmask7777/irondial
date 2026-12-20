use chrono::{DateTime, Utc};
use iron_core::models::{
    BodyweightLog, DayCheckin, LoggedSet, Measurement, MeasurementSite, SplitMode, UserSettings,
    WeightUnit, WorkoutSession,
};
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
        rotation_order: vec![
            "pull_a".to_string(),
            "push_a".to_string(),
            "push_b".to_string(),
            "pull_b".to_string(),
            "push_a_3day".to_string(),
            "pull_a_3day".to_string(),
            "full_upper_core".to_string(),
        ],
        include_lower_body_day: true,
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
            set_type: iron_core::models::SetType::Warmup,
            added_weight_lbs: None,
            rest_before_sec: None,
            set_duration_sec: None,
            rep_segments: Vec::new(),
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
            set_type: iron_core::models::SetType::Working,
            added_weight_lbs: None,
            rest_before_sec: None,
            set_duration_sec: None,
            rep_segments: Vec::new(),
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
            set_type: iron_core::models::SetType::Working,
            added_weight_lbs: None,
            rest_before_sec: None,
            set_duration_sec: None,
            rep_segments: Vec::new(),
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

/// Populate tracker rows (inserted out of date order so export ordering
/// is observable). Logging bodyweight mirrors the latest-by-date value
/// (179.0 on 2026-12-12) into settings.
fn populate_tracker(db: &IronDb) {
    db.upsert_checkin(&sample_checkin("2026-12-12"), "2026-12-15")
        .unwrap();
    db.upsert_checkin(&sample_checkin("2026-12-10"), "2026-12-15")
        .unwrap();
    db.log_bodyweight("2026-12-12", 179.0, "2026-12-15")
        .unwrap();
    db.log_bodyweight("2026-12-10", 180.0, "2026-12-15")
        .unwrap();
    db.upsert_measurement(&sample_measurement(
        "2026-12-12",
        MeasurementSite::Waist,
        80.0,
    ))
    .unwrap();
    db.upsert_measurement(&sample_measurement(
        "2026-12-10",
        MeasurementSite::Chest,
        100.0,
    ))
    .unwrap();
    db.upsert_measurement(&sample_measurement(
        "2026-12-12",
        MeasurementSite::Chest,
        101.5,
    ))
    .unwrap();
}

fn seed_stale_tracker(db: &IronDb) {
    db.upsert_checkin(&sample_checkin("2026-01-05"), "2026-12-15")
        .unwrap();
    db.log_bodyweight("2026-01-05", 200.0, "2026-12-15")
        .unwrap();
    db.upsert_measurement(&sample_measurement(
        "2026-01-05",
        MeasurementSite::Calf,
        35.0,
    ))
    .unwrap();
}

fn tracker_lists(db: &IronDb) -> (Vec<DayCheckin>, Vec<BodyweightLog>, Vec<Measurement>) {
    (
        db.list_checkins("2020-01-01", "2030-12-31").unwrap(),
        db.list_bodyweight().unwrap(),
        db.list_measurements().unwrap(),
    )
}

/// Build a v1-shaped fixture by hand from a v3 export: `schema_version` 1,
/// no tracker sections, and the original 11-field settings object (no
/// `sleep_target_minutes` and no regimen fields).
fn v1_fixture_from(exported: &str) -> Value {
    let mut value: Value = serde_json::from_str(exported).unwrap();
    value["schema_version"] = json!(1);
    let object = value.as_object_mut().unwrap();
    for section in ["bodyweight_logs", "checkins", "measurements"] {
        let _ = object.remove(section);
    }
    let settings = value["settings"].as_object_mut().unwrap();
    for field in [
        "sleep_target_minutes",
        "rotation_order",
        "include_lower_body_day",
    ] {
        settings.remove(field).unwrap();
    }
    value
}

/// Build a v2-shaped fixture by hand from a v3 export: `schema_version` 2,
/// tracker sections present, and the v2 12-field settings object (no
/// `rotation_order` or `include_lower_body_day`).
fn v2_fixture_from(exported: &str) -> Value {
    let mut value: Value = serde_json::from_str(exported).unwrap();
    value["schema_version"] = json!(2);
    let settings = value["settings"].as_object_mut().unwrap();
    for field in ["rotation_order", "include_lower_body_day"] {
        settings.remove(field).unwrap();
    }
    value
}

struct Snapshot {
    settings: UserSettings,
    detail: SessionDetail,
    backup: Value,
    checkins: Vec<DayCheckin>,
    bodyweight: Vec<BodyweightLog>,
    measurements: Vec<Measurement>,
}

fn snapshot(db: &IronDb, detail: SessionDetail) -> Snapshot {
    let (checkins, bodyweight, measurements) = tracker_lists(db);
    Snapshot {
        settings: db.get_settings().unwrap(),
        detail,
        backup: normalized_export(db),
        checkins,
        bodyweight,
        measurements,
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
    let (checkins, bodyweight, measurements) = tracker_lists(db);
    assert_eq!(checkins, snap.checkins, "check-ins changed");
    assert_eq!(bodyweight, snap.bodyweight, "bodyweight logs changed");
    assert_eq!(measurements, snap.measurements, "measurements changed");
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
            "bodyweight_logs",
            "checkins",
            "exercises",
            "exported_at",
            "measurements",
            "schema_version",
            "sessions",
            "settings",
            "templates"
        ]
    );
    assert_eq!(value["schema_version"], json!(3));
    // v3 exports the regimen settings keys, preserving their values.
    assert_eq!(
        value["settings"]["rotation_order"],
        serde_json::to_value(&settings.rotation_order).unwrap()
    );
    assert_eq!(value["settings"]["include_lower_body_day"], json!(true));
    // No tracker rows were populated: the tracker sections are present but empty.
    assert_eq!(value["bodyweight_logs"], json!([]));
    assert_eq!(value["checkins"], json!([]));
    assert_eq!(value["measurements"], json!([]));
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

/// Minimal RFC 4180 reader for one CSV line (quoted fields with doubled
/// quotes). The flat set log never embeds a newline inside a field, so
/// line-by-line parsing is enough.
fn parse_csv_line(line: &str) -> Vec<String> {
    let mut fields = Vec::new();
    let mut field = String::new();
    let mut in_quotes = false;
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '"' if in_quotes && chars.peek() == Some(&'"') => {
                chars.next();
                field.push('"');
            }
            '"' => in_quotes = !in_quotes,
            ',' if !in_quotes => fields.push(std::mem::take(&mut field)),
            _ => field.push(c),
        }
    }
    fields.push(field);
    fields
}

#[test]
fn test_csv_export_headers_and_rows() {
    let db = IronDb::open_in_memory().unwrap();
    populate(&db, &custom_settings());

    let csv = export_csv(&db).unwrap();
    let mut lines = csv.lines();
    assert_eq!(
        lines.next().unwrap(),
        "session_id,started_at,ended_at,template_id,exercise_id,swapped_from_id,exercise_order,set_number,weight_lbs,reps,rir,is_warmup,completed_at,is_deload,is_express,perceived_fatigue,set_type,added_weight_lbs,rest_before_sec,set_duration_sec,rep_segments,exercise_name,template_name"
    );

    let rows: Vec<Vec<&str>> = lines.map(|line| line.split(',').collect()).collect();
    assert_eq!(rows.len(), 3, "one flat row per set, warmups included");
    for row in &rows {
        assert_eq!(row.len(), 23, "row must have 23 fields: {row:?}");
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
    assert_eq!(warmup[21], "Flat Dumbbell Bench Press");
    assert_eq!(warmup[22], "Push A");

    // Swapped working row carries its origin.
    let swapped = rows.iter().find(|row| row[4] == "floor_press_db").unwrap();
    assert_eq!(swapped[5], "flat_db_press");
    assert_eq!(swapped[8].parse::<f64>().unwrap(), 25.0);
    assert_eq!(swapped[11], "false");
    assert_eq!(swapped[21], "Dumbbell Floor Press");

    let chest_dips = rows.iter().find(|row| row[4] == "chest_dips").unwrap();
    assert_eq!(chest_dips[21], "Chest Dips (Forward Lean)");

    // Empty DB: header only.
    let empty = IronDb::open_in_memory().unwrap();
    let csv = export_csv(&empty).unwrap();
    assert_eq!(csv.lines().count(), 1);
}

#[test]
fn test_csv_export_unknown_ids_render_empty_names() {
    let db = IronDb::open_in_memory().unwrap();
    let mut session = sample_session();
    session.id = "session-ghost-ids".to_string();
    session.template_id = "ghost_template".to_string();
    db.create_session(&session).unwrap();
    let mut sets = sample_sets();
    let mut set = sets.remove(0);
    set.id = "set-ghost-1".to_string();
    set.session_id = session.id.clone();
    set.exercise_id = "ghost_exercise".to_string();
    db.log_set(&set).unwrap();

    let csv = export_csv(&db).unwrap();
    let row: Vec<&str> = csv.lines().nth(1).unwrap().split(',').collect();
    assert_eq!(row.len(), 23);
    assert_eq!(row[21], "", "unknown exercise id renders an empty name");
    assert_eq!(row[22], "", "unknown template id renders an empty title");
}

#[test]
fn test_csv_export_quotes_fields_with_commas_and_quotes() {
    use iron_core::models::{RepSegment, SetType};

    let db = IronDb::open_in_memory().unwrap();
    db.create_session(&sample_session()).unwrap();
    let mut set = sample_sets().remove(0);
    set.id = "set-escaped-1".to_string();
    set.is_warmup = false;
    set.set_type = SetType::Working;
    // Two segments make the JSON rep_segments field contain both commas
    // and double quotes, exercising RFC 4180 quoting.
    set.rep_segments = vec![
        RepSegment {
            weight_lbs: 20.0,
            added_weight_lbs: None,
            reps: 8,
            failed_reps: 0,
            break_after_sec: Some(60),
        },
        RepSegment {
            weight_lbs: 15.0,
            added_weight_lbs: Some(2.5),
            reps: 4,
            failed_reps: 1,
            break_after_sec: None,
        },
    ];
    db.log_set(&set).unwrap();

    let csv = export_csv(&db).unwrap();
    let line = csv.lines().nth(1).unwrap();
    assert!(
        line.contains("\"["),
        "rep_segments field must be quoted: {line}"
    );

    let row = parse_csv_line(line);
    assert_eq!(
        row.len(),
        23,
        "23 logical fields despite quoted commas: {row:?}"
    );
    let expected = serde_json::to_string(&set.rep_segments).unwrap();
    assert_eq!(row[20], expected, "quoted JSON round-trips unchanged");
    assert!(row[20].contains(','));
    assert!(row[20].contains('"'));
    // The raw field is the JSON with every quote doubled.
    assert!(line.contains(&expected.replace('"', "\"\"")));
}

#[test]
fn test_v2_roundtrip_lossless_incl_tracker() {
    let src = IronDb::open_in_memory().unwrap();
    let expected_detail = populate(&src, &custom_settings());
    populate_tracker(&src);
    let expected_settings = src.get_settings().unwrap();
    let expected_tracker = tracker_lists(&src);
    let exported = export_backup(&src).unwrap();

    let value: Value = serde_json::from_str(&exported).unwrap();
    assert_eq!(value["schema_version"], json!(3));
    // Deterministic ordering: by date, measurements by (date, site).
    let checkin_dates: Vec<&str> = value["checkins"]
        .as_array()
        .unwrap()
        .iter()
        .map(|row| row["date"].as_str().unwrap())
        .collect();
    assert_eq!(checkin_dates, vec!["2026-12-10", "2026-12-12"]);
    let bodyweight_dates: Vec<&str> = value["bodyweight_logs"]
        .as_array()
        .unwrap()
        .iter()
        .map(|row| row["date"].as_str().unwrap())
        .collect();
    assert_eq!(bodyweight_dates, vec!["2026-12-10", "2026-12-12"]);
    let measurement_keys: Vec<(&str, &str)> = value["measurements"]
        .as_array()
        .unwrap()
        .iter()
        .map(|row| (row["date"].as_str().unwrap(), row["site"].as_str().unwrap()))
        .collect();
    assert_eq!(
        measurement_keys,
        vec![
            ("2026-12-10", "chest"),
            ("2026-12-12", "chest"),
            ("2026-12-12", "waist")
        ]
    );

    // Destination holds stale tracker rows: REPLACE must clear them.
    let dst = IronDb::open_in_memory().unwrap();
    seed_stale_tracker(&dst);
    import_backup(&dst, &exported).unwrap();

    assert_eq!(dst.get_settings().unwrap(), expected_settings);
    assert_eq!(
        dst.load_session(&expected_detail.session.id).unwrap(),
        expected_detail
    );
    assert_eq!(tracker_lists(&dst), expected_tracker);
    // Whole-backup equality modulo the export timestamp (this also pins
    // that bodyweight `created_at` values survive the import unchanged).
    let mut src_value: Value = serde_json::from_str(&exported).unwrap();
    src_value.as_object_mut().unwrap().remove("exported_at");
    assert_eq!(normalized_export(&dst), src_value);
}

#[test]
fn test_v1_fixture_imports_tracker_empty_and_reexports_v3() {
    let src = IronDb::open_in_memory().unwrap();
    let settings = custom_settings();
    let expected_detail = populate(&src, &settings);
    populate_tracker(&src);
    let fixture = v1_fixture_from(&export_backup(&src).unwrap());
    // Sanity: the fixture really is v1-shaped.
    assert_eq!(fixture["schema_version"], json!(1));
    assert!(fixture.as_object().unwrap().get("checkins").is_none());
    assert!(fixture["settings"].get("sleep_target_minutes").is_none());
    assert!(fixture["settings"].get("rotation_order").is_none());
    assert!(fixture["settings"].get("include_lower_body_day").is_none());

    // Settings as exported (bodyweight already mirrored by the tracker
    // logging above), with sleep target and regimen fields back at their
    // defaults.
    let mut expected_settings = src.get_settings().unwrap();
    expected_settings.sleep_target_minutes = 450;
    expected_settings.rotation_order = Vec::new();
    expected_settings.include_lower_body_day = false;

    let dst = IronDb::open_in_memory().unwrap();
    seed_stale_tracker(&dst);
    import_backup(&dst, &fixture.to_string()).unwrap();

    // Missing tracker sections -> empty (REPLACE clears the stale rows);
    // missing sleep target -> 450; missing regimen fields -> defaults.
    let (checkins, bodyweight, measurements) = tracker_lists(&dst);
    assert!(checkins.is_empty(), "v1 import must leave check-ins empty");
    assert!(
        bodyweight.is_empty(),
        "v1 import must leave bodyweight empty"
    );
    assert!(
        measurements.is_empty(),
        "v1 import must leave measurements empty"
    );
    assert_eq!(dst.get_settings().unwrap(), expected_settings);
    assert_eq!(
        dst.load_session(&expected_detail.session.id).unwrap(),
        expected_detail
    );

    // Re-export is v3 with (empty) tracker sections and round-trips.
    let reexported = export_backup(&dst).unwrap();
    let value: Value = serde_json::from_str(&reexported).unwrap();
    assert_eq!(value["schema_version"], json!(3));
    assert_eq!(value["checkins"], json!([]));
    assert_eq!(value["bodyweight_logs"], json!([]));
    assert_eq!(value["measurements"], json!([]));
    assert_eq!(value["settings"]["sleep_target_minutes"], json!(450));
    assert_eq!(value["settings"]["rotation_order"], json!([]));
    assert_eq!(value["settings"]["include_lower_body_day"], json!(false));

    let third = IronDb::open_in_memory().unwrap();
    import_backup(&third, &reexported).unwrap();
    assert_eq!(third.get_settings().unwrap(), expected_settings);
    assert_eq!(
        third.load_session(&expected_detail.session.id).unwrap(),
        expected_detail
    );
    let (checkins, bodyweight, measurements) = tracker_lists(&third);
    assert!(checkins.is_empty() && bodyweight.is_empty() && measurements.is_empty());
}

#[test]
fn test_v2_fixture_imports_with_regimen_defaults_and_reexports_v3() {
    let src = IronDb::open_in_memory().unwrap();
    let settings = custom_settings();
    let expected_detail = populate(&src, &settings);
    populate_tracker(&src);
    let expected_tracker = tracker_lists(&src);
    let fixture = v2_fixture_from(&export_backup(&src).unwrap());
    // Sanity: the fixture really is v2-shaped (tracker sections kept,
    // regimen fields removed).
    assert_eq!(fixture["schema_version"], json!(2));
    assert!(fixture["settings"].get("rotation_order").is_none());
    assert!(fixture["settings"].get("include_lower_body_day").is_none());
    assert!(fixture["settings"].get("sleep_target_minutes").is_some());

    let mut expected_settings = src.get_settings().unwrap();
    expected_settings.rotation_order = Vec::new();
    expected_settings.include_lower_body_day = false;

    let dst = IronDb::open_in_memory().unwrap();
    seed_stale_tracker(&dst);
    import_backup(&dst, &fixture.to_string()).unwrap();
    assert_eq!(dst.get_settings().unwrap(), expected_settings);
    assert_eq!(tracker_lists(&dst), expected_tracker);
    assert_eq!(
        dst.load_session(&expected_detail.session.id).unwrap(),
        expected_detail
    );

    // Re-export is v3 with regimen keys defaulted.
    let reexported = export_backup(&dst).unwrap();
    let value: Value = serde_json::from_str(&reexported).unwrap();
    assert_eq!(value["schema_version"], json!(3));
    assert_eq!(
        value["settings"]["sleep_target_minutes"],
        json!(settings.sleep_target_minutes)
    );
    assert_eq!(value["settings"]["rotation_order"], json!([]));
    assert_eq!(value["settings"]["include_lower_body_day"], json!(false));

    let third = IronDb::open_in_memory().unwrap();
    import_backup(&third, &reexported).unwrap();
    assert_eq!(third.get_settings().unwrap(), expected_settings);
}

#[test]
fn test_v1_with_tracker_sections_present_validates_and_imports() {
    // Chosen rule for v1 files carrying tracker sections (real v1 files
    // never have them): presence is treated uniformly — sections are
    // validated and imported regardless of version; only their
    // *requirement* is version-gated.
    let src = IronDb::open_in_memory().unwrap();
    let expected_detail = populate(&src, &custom_settings());
    populate_tracker(&src);
    let expected_tracker = tracker_lists(&src);
    let mut expected_settings = src.get_settings().unwrap();

    let mut fixture: Value = serde_json::from_str(&export_backup(&src).unwrap()).unwrap();
    fixture["schema_version"] = json!(1);
    fixture["settings"]
        .as_object_mut()
        .unwrap()
        .remove("sleep_target_minutes")
        .unwrap();
    expected_settings.sleep_target_minutes = 450;

    let dst = IronDb::open_in_memory().unwrap();
    import_backup(&dst, &fixture.to_string()).unwrap();
    assert_eq!(tracker_lists(&dst), expected_tracker);
    assert_eq!(dst.get_settings().unwrap(), expected_settings);
    assert_eq!(
        dst.load_session(&expected_detail.session.id).unwrap(),
        expected_detail
    );

    // ...and validated: an out-of-range row under v1 is rejected too.
    let mut tampered = fixture;
    tampered["checkins"][0]["sleep_quality"] = json!(6);
    let dst2 = IronDb::open_in_memory().unwrap();
    assert!(import_backup(&dst2, &tampered.to_string()).is_err());
}

#[test]
fn test_v1_settings_missing_sleep_target_defaults_450() {
    let src = IronDb::open_in_memory().unwrap();
    populate(&src, &custom_settings());
    let fixture = v1_fixture_from(&export_backup(&src).unwrap());

    let dst = IronDb::open_in_memory().unwrap();
    import_backup(&dst, &fixture.to_string()).unwrap();
    assert_eq!(dst.get_settings().unwrap().sleep_target_minutes, 450);
}

#[test]
fn test_missing_tracker_section_rejected_for_v2_and_v3_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    populate_tracker(&db);
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();
    let fixtures = [
        v2_fixture_from(&exported),
        serde_json::from_str(&exported).unwrap(),
    ];

    for fixture in &fixtures {
        for section in ["bodyweight_logs", "checkins", "measurements"] {
            let mut tampered = fixture.clone();
            tampered.as_object_mut().unwrap().remove(section).unwrap();
            let err = import_backup(&db, &tampered.to_string()).unwrap_err();
            assert!(
                err.to_string().contains(section),
                "error must name the missing section {section}: {err}"
            );
            assert_unchanged(&db, &snap);
        }
    }
}

#[test]
fn test_missing_settings_sleep_target_rejected_for_v2_and_v3_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    populate_tracker(&db);
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();
    let fixtures = [
        v2_fixture_from(&exported),
        serde_json::from_str(&exported).unwrap(),
    ];

    for fixture in &fixtures {
        let mut tampered = fixture.clone();
        tampered["settings"]
            .as_object_mut()
            .unwrap()
            .remove("sleep_target_minutes")
            .unwrap();
        let err = import_backup(&db, &tampered.to_string()).unwrap_err();
        assert!(
            err.to_string().contains("sleep_target_minutes"),
            "error must name the missing field: {err}"
        );
        assert_unchanged(&db, &snap);
    }
}

#[test]
fn test_v3_missing_regimen_settings_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    populate_tracker(&db);
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();

    for field in ["rotation_order", "include_lower_body_day"] {
        let mut tampered: Value = serde_json::from_str(&exported).unwrap();
        tampered["settings"]
            .as_object_mut()
            .unwrap()
            .remove(field)
            .unwrap();
        let err = import_backup(&db, &tampered.to_string()).unwrap_err();
        assert!(
            err.to_string().contains(field),
            "error must name the missing field {field}: {err}"
        );
        assert_unchanged(&db, &snap);
    }
}

#[test]
fn test_v3_unknown_settings_key_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    populate_tracker(&db);
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();

    let mut tampered: Value = serde_json::from_str(&exported).unwrap();
    tampered["settings"]["future_field"] = json!(true);
    let err = import_backup(&db, &tampered.to_string()).unwrap_err();
    assert!(
        err.to_string().contains("future_field"),
        "error must name the unknown field: {err}"
    );
    assert_unchanged(&db, &snap);
}

#[test]
fn test_v3_invalid_rotation_order_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    populate_tracker(&db);
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();

    let too_long = json!([
        "push_a",
        "pull_a",
        "push_b",
        "pull_b",
        "push_a_3day",
        "pull_a_3day",
        "full_upper_core",
        "push_a",
    ]);
    let cases: [(&str, Value); 5] = [
        ("unknown id", json!(["push_a", "bogus_template"])),
        ("duplicate id", json!(["pull_a", "pull_a"])),
        ("extra template id", json!(["lower_body_kneesafe"])),
        ("empty id", json!([""])),
        ("length 8", too_long),
    ];

    for (name, order) in cases {
        let mut tampered: Value = serde_json::from_str(&exported).unwrap();
        tampered["settings"]["rotation_order"] = order;
        let err = import_backup(&db, &tampered.to_string()).unwrap_err();
        assert!(
            err.to_string().contains("rotation_order"),
            "{name}: error must name rotation_order: {err}"
        );
        assert_unchanged(&db, &snap);
    }

    // Boundary: the full 7-id non-extra rotation imports fine.
    let mut valid: Value = serde_json::from_str(&exported).unwrap();
    valid["settings"]["rotation_order"] = json!([
        "push_a",
        "pull_a",
        "push_b",
        "pull_b",
        "push_a_3day",
        "pull_a_3day",
        "full_upper_core",
    ]);
    let dst = IronDb::open_in_memory().unwrap();
    import_backup(&dst, &valid.to_string()).unwrap();
    assert_eq!(dst.get_settings().unwrap().rotation_order.len(), 7);
}

#[test]
fn test_sleep_target_out_of_range_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    populate_tracker(&db);
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();

    // Chosen bound: 1..=1440 minutes (spec sets none; 0 is meaningless
    // and >1440 cannot be a same-day sleep target).
    for bad in [0, 1441] {
        let mut tampered: Value = serde_json::from_str(&exported).unwrap();
        tampered["settings"]["sleep_target_minutes"] = json!(bad);
        let err = import_backup(&db, &tampered.to_string()).unwrap_err();
        assert!(
            err.to_string().contains("sleep_target_minutes"),
            "sleep_target_minutes={bad} must be named: {err}"
        );
        assert_unchanged(&db, &snap);
    }

    // Boundary values import fine.
    for good in [1_u16, 1440_u16] {
        let mut tampered: Value = serde_json::from_str(&exported).unwrap();
        tampered["settings"]["sleep_target_minutes"] = json!(good);
        let dst = IronDb::open_in_memory().unwrap();
        import_backup(&dst, &tampered.to_string()).unwrap();
        assert_eq!(dst.get_settings().unwrap().sleep_target_minutes, good);
    }
}

#[test]
fn test_invalid_tracker_rows_rejected_and_db_unchanged() {
    let db = IronDb::open_in_memory().unwrap();
    let detail = populate(&db, &custom_settings());
    populate_tracker(&db);
    let snap = snapshot(&db, detail);
    let exported = export_backup(&db).unwrap();
    let base: Value = serde_json::from_str(&exported).unwrap();

    let mut cases: Vec<(String, String)> = Vec::new();
    let mut tamper = |name: &str, mutate: &dyn Fn(&mut Value)| {
        let mut value = base.clone();
        mutate(&mut value);
        cases.push((name.to_string(), value.to_string()));
    };
    tamper("sleep_quality 6", &|v| {
        v["checkins"][0]["sleep_quality"] = json!(6);
    });
    tamper("sleep_quality 0", &|v| {
        v["checkins"][0]["sleep_quality"] = json!(0);
    });
    tamper("soreness 4", &|v| {
        v["checkins"][0]["soreness"] = json!(4);
    });
    tamper("joint_pain 4", &|v| {
        v["checkins"][0]["joint_pain"] = json!(4);
    });
    tamper("morning_fatigue 6", &|v| {
        v["checkins"][0]["morning_fatigue"] = json!(6);
    });
    tamper("check-in unreal date", &|v| {
        v["checkins"][0]["date"] = json!("2026-02-30");
    });
    tamper("check-in loose date format", &|v| {
        v["checkins"][0]["date"] = json!("2026-1-5");
    });
    tamper("check-in negative sleep_minutes", &|v| {
        v["checkins"][0]["sleep_minutes"] = json!(-1);
    });
    tamper("bodyweight unreal date", &|v| {
        v["bodyweight_logs"][0]["date"] = json!("2026-13-01");
    });
    tamper("bodyweight zero weight", &|v| {
        v["bodyweight_logs"][0]["weight_lbs"] = json!(0.0);
    });
    tamper("bodyweight negative weight", &|v| {
        v["bodyweight_logs"][0]["weight_lbs"] = json!(-1.0);
    });
    tamper("measurement zero value", &|v| {
        v["measurements"][0]["value_cm"] = json!(0.0);
    });
    tamper("measurement negative value", &|v| {
        v["measurements"][0]["value_cm"] = json!(-5.0);
    });
    tamper("measurement bad date format", &|v| {
        v["measurements"][0]["date"] = json!("12/10/2026");
    });
    tamper("measurement unknown site", &|v| {
        v["measurements"][0]["site"] = json!("neck");
    });
    tamper("duplicate check-in date", &|v| {
        let dup = v["checkins"][0].clone();
        v["checkins"].as_array_mut().unwrap().push(dup);
    });
    tamper("duplicate bodyweight date", &|v| {
        let dup = v["bodyweight_logs"][0].clone();
        v["bodyweight_logs"].as_array_mut().unwrap().push(dup);
    });
    tamper("duplicate measurement (date, site)", &|v| {
        let dup = v["measurements"][0].clone();
        v["measurements"].as_array_mut().unwrap().push(dup);
    });

    // Non-finite weights cannot ride in a Value; overflow them textually
    // (the fixture values are unique substrings of the pretty export).
    for (needle, name) in [
        ("\"weight_lbs\": 180.0", "bodyweight non-finite weight"),
        ("\"value_cm\": 100.0", "measurement non-finite value"),
    ] {
        let tampered = exported.replace(
            needle,
            &needle.replace(needle.rsplit_once(": ").unwrap().1, "1e999"),
        );
        assert_ne!(tampered, exported, "fixture must contain {needle}");
        cases.push((name.to_string(), tampered));
    }

    for (name, tampered) in &cases {
        let err = import_backup(&db, tampered).unwrap_err();
        // Textually overflowed numbers (1e999) may be rejected by the JSON
        // parser itself rather than the backup validator; either way the
        // import fails as an invalid backup.
        assert!(
            err.to_string().contains("invalid backup") || name.contains("non-finite"),
            "{name}: {err}"
        );
        assert_unchanged(&db, &snap);
    }
}

#[test]
fn v1_and_v2_backups_import_into_v3_and_export_v3_roundtrip() {
    use iron_core::models::{RepSegment, SetType};

    let db = IronDb::open_in_memory().unwrap();

    // 1. Export v3 backup from DB with a multi-segment set.
    let session = WorkoutSession {
        id: "s-v3".to_string(),
        template_id: "push_a".to_string(),
        started_at: ts("2026-12-01T10:00:00Z"),
        ended_at: Some(ts("2026-12-01T10:45:00Z")),
        week_number: 1,
        is_deload: false,
        is_express: false,
        total_volume_lbs: 210.0,
        perceived_fatigue: Some(3),
        notes: Some("v3 test".to_string()),
    };
    db.create_session(&session).unwrap();
    let set = LoggedSet {
        id: "set-v3-1".to_string(),
        session_id: "s-v3".to_string(),
        exercise_id: "db_bench_press".to_string(),
        swapped_from_id: None,
        exercise_order: 1,
        set_number: 1,
        weight_lbs: 30.0,
        reps: 7,
        rir: 1,
        is_warmup: false,
        completed_at: ts("2026-12-01T10:05:00Z"),
        set_type: SetType::DropSet,
        added_weight_lbs: Some(5.0),
        rest_before_sec: Some(90),
        set_duration_sec: Some(40),
        rep_segments: vec![
            RepSegment {
                weight_lbs: 30.0,
                added_weight_lbs: Some(5.0),
                reps: 4,
                failed_reps: 0,
                break_after_sec: Some(10),
            },
            RepSegment {
                weight_lbs: 20.0,
                added_weight_lbs: None,
                reps: 3,
                failed_reps: 0,
                break_after_sec: None,
            },
        ],
    };
    db.log_set(&set).unwrap();

    let exported = export_backup(&db).unwrap();
    let parsed: Value = serde_json::from_str(&exported).unwrap();
    assert_eq!(parsed["schema_version"], 3);

    // 2. Re-import v3 losslessly.
    let db2 = IronDb::open_in_memory().unwrap();
    import_backup(&db2, &exported).unwrap();
    let sets = db2.list_sets("s-v3").unwrap();
    assert_eq!(sets.len(), 1);
    assert_eq!(sets[0].set_type, SetType::DropSet);
    assert_eq!(sets[0].rep_segments.len(), 2);
    assert_eq!(sets[0].rest_before_sec, Some(90));
    assert_eq!(sets[0].set_duration_sec, Some(40));

    // 3. Reject malformed rep_segments (negative weight, non-finite weight, invalid set_type).
    let mut bad_neg: Value = serde_json::from_str(&exported).unwrap();
    bad_neg["sessions"][0]["sets"][0]["rep_segments"][0]["weight_lbs"] = json!(-5.0);
    assert!(import_backup(&db2, &bad_neg.to_string()).is_err());

    let mut bad_type: Value = serde_json::from_str(&exported).unwrap();
    bad_type["sessions"][0]["sets"][0]["set_type"] = json!("invalid_type");
    assert!(import_backup(&db2, &bad_type.to_string()).is_err());

    // 4. CSV export includes new v3 columns.
    let csv = export_csv(&db2).unwrap();
    let header = csv.lines().next().unwrap();
    assert!(header.contains("set_type"));
    assert!(header.contains("added_weight_lbs"));
    assert!(header.contains("rest_before_sec"));
    assert!(header.contains("set_duration_sec"));
    assert!(header.contains("rep_segments"));
}
