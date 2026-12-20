//! Portability: versioned JSON backup/restore and flat CSV set log
//! (SPEC §6.4 "validated restore", §5).
//!
//! # Contract for bridge callers (Task 7)
//!
//! ```text
//! export_backup(db: &IronDb) -> PortabilityResult<String>
//! import_backup(db: &IronDb, json: &str) -> PortabilityResult<()>
//! export_csv(db: &IronDb) -> PortabilityResult<String>
//! ```
//!
//! Backup JSON shape (field order is the serialization order):
//! `{ schema_version, exported_at, settings, exercises, templates,
//!    sessions: [{ session, sets }], bodyweight_logs, checkins,
//!    measurements }`. Export always writes `schema_version == 3`;
//! import additionally accepts versions 1 and 2 (see version gating below).
//!
//! # Import semantics: REPLACE, validated, atomic
//!
//! Import is a **replace**, not a merge: on success the backup's sessions,
//! settings, exercises, templates and tracker rows (check-ins, bodyweight
//! logs, measurements) wholly replace whatever the database held (existing
//! rows are deleted, then the backup's rows inserted, in a single
//! transaction). The backup is fully validated *before* anything is
//! written, and the write itself runs in one transaction that rolls back on
//! any error, so a rejected or failed import leaves the database logically
//! unchanged. Callers must confirm with the user before importing, because
//! data not in the backup is discarded.
//!
//! Reseed note: `import_backup` does not reseed — it inserts exactly the
//! backup's catalog. However, `IronDb::open` (boot) re-upserts the canonical
//! seed catalog over same-id exercises/templates via `seed_idempotent`, so
//! reopening the database afterwards overwrites backup catalog rows whose
//! ids collide with seeded ids (custom-id rows survive; sessions, sets and
//! settings are never touched by seeding). Backups exported from a normally
//! seeded database are unaffected because their catalog already matches the
//! seed.
//!
//! # Strictness (Task 3 review ruling)
//!
//! `UserSettings` deserializes tolerantly (`#[serde(default)]`) so older
//! *database blobs* missing newer fields still load. A *backup* is held to
//! a stricter standard so truncated files are never silently accepted:
//! the top level must be an object containing exactly the required
//! sections, `schema_version` must be present and be 1, 2 or 3,
//! `exported_at` must be a valid RFC 3339 timestamp, and the settings
//! object must contain every field required by its backup version
//! (checked by key set before the tolerant deserialize). Every exercise's
//! `knee_load` must be the string `"None"` — the only variant of `KneeLoad`,
//! so any other value (or a missing field) is rejected. Sets must reference
//! the session they are grouped under, ids must be unique within their
//! section, and every weight-like number (settings bodyweight and dial
//! increments, session volume, set weights) must be finite.
//!
//! # Version gating (v1 vs v2 vs v3)
//!
//! - **Tracker sections** (`bodyweight_logs`, `checkins`, `measurements`):
//!   required under schema v2 and v3 (a missing section is a truncated
//!   backup). Under v1 they are optional — absent means empty — but if a
//!   v1 file carries any of them they are validated and imported exactly
//!   like v2/v3 sections (presence is treated uniformly; only the
//!   requirement is version-gated). Real v1 files never carry them.
//! - **Settings**: v1 requires the original 11 fields;
//!   `sleep_target_minutes` is optional under v1 (absent fills the serde
//!   default 450 on import). v2 requires all 12 fields, including
//!   `sleep_target_minutes`. v3 requires all 14, adding `rotation_order`
//!   and `include_lower_body_day`; under v1/v2 those two are optional
//!   accepted keys (absent fills the serde defaults `[]` / `false`, while
//!   present values are preserved). Unknown settings fields are rejected
//!   under every version. Whenever `sleep_target_minutes` is present (any
//!   version) it must be in `1..=1440` — a same-day sleep target; 0 or
//!   anything above 1440 is rejected as an invalid backup.
//!   `rotation_order`, whenever non-empty (any version), must contain only
//!   known non-extra seeded template ids, with no duplicates and length at
//!   most the known non-extra template count (7).
//! - **Tracker rows** (every version, whenever present): dates must be
//!   strict, real-calendar `YYYY-MM-DD`; sleep quality and morning
//!   fatigue in 1–5; soreness and joint pain in 0–3; bodyweight and
//!   measurement values finite and `> 0`; check-in dates, bodyweight
//!   dates and measurement `(date, site)` pairs unique within their
//!   section. Backup import applies no *future-date* rejection (unlike
//!   the DB-layer log APIs): the backup carries no client-supplied
//!   "today", and its local dates are client-timezone based, so only
//!   format/reality of the date is enforced here.
//!
//! Tracker rows are inserted verbatim on import (including each row's
//! `created_at`): bodyweight import deliberately does **not** re-mirror
//! the latest log into `settings.bodyweight_lbs` the way
//! `IronDb::log_bodyweight` does — the backed-up settings scalar is
//! preserved exactly as exported, so a v3 round-trip is lossless.

use crate::db::{IronDb, IronDbError};
use crate::models::{
    BodyweightLog, DayCheckin, ExerciseDefinition, KneeLoad, LoggedSet, Measurement,
    MeasurementSite, UserSettings, WorkoutSession, WorkoutTemplate,
};
use chrono::{DateTime, NaiveDate, SecondsFormat, Utc};
use rusqlite::params;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use std::collections::{HashMap, HashSet};

/// Backup format version written by `export_backup` (v3 adds rep segments,
/// rest persistence, and the regimen settings fields `rotation_order` and
/// `include_lower_body_day`). Import additionally accepts versions 1 and 2
/// (tracker sections optional and settings without `sleep_target_minutes`
/// under v1; regimen fields defaulted under v1/v2 — see module docs).
pub const BACKUP_SCHEMA_VERSION: u32 = 3;

/// Older backup versions still accepted by `import_backup`.
const BACKUP_SCHEMA_VERSION_V1: u32 = 1;
const BACKUP_SCHEMA_VERSION_V2: u32 = 2;

/// Accepted range for `UserSettings.sleep_target_minutes` in a backup:
/// a same-day sleep target, so at least one minute and at most a full
/// day. (The spec bounds no value; 0 is meaningless and >1440 cannot be
/// a one-day target, so both are rejected as invalid backups.)
const SLEEP_TARGET_MIN_MINUTES: u16 = 1;
const SLEEP_TARGET_MAX_MINUTES: u16 = 1440;

/// Exact header line of the flat CSV set log produced by `export_csv`.
/// Column order: session context first (`session_id`, session timestamps,
/// `template_id`), then the set fields (`exercise_id`, `swapped_from_id`,
/// ordering numbers, load/reps/RIR, warmup flag, completion time), then
/// the session-level flags repeated on every row (`is_deload`,
/// `is_express`, `perceived_fatigue`) so each flat row is self-contained
/// for spreadsheet pivots, and finally the catalog-resolved names
/// (`exercise_name`, `template_name`).
///
/// The format is append-only: existing columns keep their exact position
/// and meaning, so positional consumers (spreadsheets, scripts) keep
/// every index they already rely on. An id missing from the stored
/// catalog renders as an empty field (never the raw id, never a
/// placeholder).
pub const CSV_HEADER: &str = "session_id,started_at,ended_at,template_id,exercise_id,\
     swapped_from_id,exercise_order,set_number,weight_lbs,reps,rir,is_warmup,\
     completed_at,is_deload,is_express,perceived_fatigue,\
     set_type,added_weight_lbs,rest_before_sec,set_duration_sec,rep_segments,\
     exercise_name,template_name";

#[derive(Debug, thiserror::Error)]
pub enum PortabilityError {
    #[error("database error: {0}")]
    Db(#[from] IronDbError),
    #[error("SQLite error: {0}")]
    Sql(#[from] rusqlite::Error),
    #[error("JSON error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("invalid backup: {0}")]
    InvalidBackup(String),
    #[error("unsupported backup schema_version: {found} (expected {expected})")]
    UnsupportedSchemaVersion { found: String, expected: u32 },
}

pub type PortabilityResult<T> = Result<T, PortabilityError>;

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Backup {
    schema_version: u32,
    exported_at: DateTime<Utc>,
    settings: UserSettings,
    exercises: Vec<ExerciseDefinition>,
    templates: Vec<WorkoutTemplate>,
    sessions: Vec<BackupSession>,
    // Tracker sections (schema v2). `#[serde(default)]` lets a v1 backup
    // without them deserialize to empty vecs; `parse_and_validate_backup`
    // enforces their presence under v2/v3 by key set before deserializing.
    #[serde(default)]
    bodyweight_logs: Vec<BodyweightLog>,
    #[serde(default)]
    checkins: Vec<DayCheckin>,
    #[serde(default)]
    measurements: Vec<Measurement>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct BackupSession {
    session: WorkoutSession,
    sets: Vec<LoggedSet>,
}

/// Top-level sections present in every backup version (v1, v2 and v3).
const BASE_TOP_LEVEL_FIELDS: [&str; 6] = [
    "schema_version",
    "exported_at",
    "settings",
    "exercises",
    "templates",
    "sessions",
];

/// Tracker sections added by backup schema v2: required under v2,
/// optional (absent = empty) under v1.
const TRACKER_TOP_LEVEL_FIELDS: [&str; 3] = ["bodyweight_logs", "checkins", "measurements"];

/// Every top-level section name a backup may carry (v1 base sections
/// plus the v2 tracker sections); anything else is unknown/rejected.
const ALL_TOP_LEVEL_FIELDS: [&str; 9] = [
    "schema_version",
    "exported_at",
    "settings",
    "exercises",
    "templates",
    "sessions",
    "bodyweight_logs",
    "checkins",
    "measurements",
];

/// Every `UserSettings` field from backup schema v1; a backup settings
/// object missing any of these is a truncated backup, not an old blob
/// (see module docs). Under v1 `sleep_target_minutes` and the v3 regimen
/// fields are optional accepted keys.
const REQUIRED_SETTINGS_FIELDS_V1: [&str; 11] = [
    "unit",
    "bodyweight_lbs",
    "split_mode",
    "express_mode_default",
    "include_optional_calves",
    "deload_frequency_weeks",
    "haptics_enabled",
    "sound_enabled",
    "rest_compound_sec",
    "rest_isolation_sec",
    "dial_increments_lbs",
];

/// Every `UserSettings` field required under backup schema v2: the v1
/// eleven plus the fitness tracker's `sleep_target_minutes`.
const REQUIRED_SETTINGS_FIELDS_V2: [&str; 12] = [
    "unit",
    "bodyweight_lbs",
    "split_mode",
    "express_mode_default",
    "include_optional_calves",
    "deload_frequency_weeks",
    "haptics_enabled",
    "sound_enabled",
    "rest_compound_sec",
    "rest_isolation_sec",
    "dial_increments_lbs",
    "sleep_target_minutes",
];

/// Every `UserSettings` field required under backup schema v3: the v2
/// twelve plus the configurable regimen fields `rotation_order` and
/// `include_lower_body_day`. Under v1/v2 those two are optional accepted
/// keys (absent fills the serde defaults `[]` / `false`); unknown keys
/// outside this complete field set are rejected under every version.
const REQUIRED_SETTINGS_FIELDS_V3: [&str; 14] = [
    "unit",
    "bodyweight_lbs",
    "split_mode",
    "express_mode_default",
    "include_optional_calves",
    "deload_frequency_weeks",
    "haptics_enabled",
    "sound_enabled",
    "rest_compound_sec",
    "rest_isolation_sec",
    "dial_increments_lbs",
    "sleep_target_minutes",
    "rotation_order",
    "include_lower_body_day",
];

/// Serialize the whole database (settings, catalog, templates, every
/// session with its sets, and the tracker rows) as pretty versioned
/// JSON. See module docs for the shape; `exported_at` is the export
/// time. Tracker arrays come from the DB list APIs, whose ordering is
/// deterministic: bodyweight logs and check-ins by `date`, measurements
/// by `(date, site)`.
///
/// # Errors
///
/// Returns a [`PortabilityError`] if reading the database,
/// serializing the backup/CSV, or parsing/validating an imported
/// backup fails.
pub fn export_backup(db: &IronDb) -> PortabilityResult<String> {
    let mut sessions = Vec::new();
    for session in db.list_sessions()? {
        let sets = db.list_sets(&session.id)?;
        sessions.push(BackupSession { session, sets });
    }
    let backup = Backup {
        schema_version: BACKUP_SCHEMA_VERSION,
        exported_at: Utc::now(),
        settings: db.get_settings()?,
        exercises: db.list_exercises()?,
        templates: db.list_templates()?,
        sessions,
        bodyweight_logs: db.list_bodyweight()?,
        checkins: all_checkins(db)?,
        measurements: db.list_measurements()?,
    };
    Ok(serde_json::to_string_pretty(&backup)?)
}

/// Every stored check-in, oldest first. `IronDb::list_checkins` is
/// range-bounded, so span the range actually present (MIN..=MAX date)
/// rather than assuming fixed bounds.
fn all_checkins(db: &IronDb) -> PortabilityResult<Vec<DayCheckin>> {
    let range: Option<(String, String)> =
        db.connection()
            .query_row("SELECT MIN(date), MAX(date) FROM day_checkins", [], |row| {
                let from: Option<String> = row.get(0)?;
                let to: Option<String> = row.get(1)?;
                Ok(match (from, to) {
                    (Some(from), Some(to)) => Some((from, to)),
                    _ => None,
                })
            })?;
    match range {
        Some((from, to)) => Ok(db.list_checkins(&from, &to)?),
        None => Ok(Vec::new()),
    }
}

/// Validate `json` as a backup and, only if it is fully valid, replace the
/// database contents with it inside a single transaction (REPLACE
/// semantics — see module docs). Any error leaves the database unchanged.
///
/// # Errors
///
/// Returns a [`PortabilityError`] if reading the database,
/// serializing the backup/CSV, or parsing/validating an imported
/// backup fails.
pub fn import_backup(db: &IronDb, json: &str) -> PortabilityResult<()> {
    // Phase 1: parse and validate everything before touching the DB.
    let backup = parse_and_validate_backup(json)?;

    // Phase 2: one transaction — delete all, insert the backup, commit.
    // Any failure rolls back to the pre-import state.
    let conn = db.connection();
    conn.execute_batch("BEGIN")?;
    let result = replace_all(db, &backup);
    match result {
        Ok(()) => {
            conn.execute_batch("COMMIT")?;
            Ok(())
        }
        Err(err) => {
            let _ = conn.execute_batch("ROLLBACK");
            Err(err)
        }
    }
}

/// Clear sessions/settings/exercises/templates/tracker rows and insert
/// the backup's rows. Must run inside a transaction (see
/// `import_backup`). Settings, sessions and sets go through the typed
/// `IronDb` writers; exercises and templates are inserted as JSON blobs
/// (the same storage `seed_catalog` uses) because `IronDb` exposes no
/// catalog writers. Tracker rows are inserted directly (not via the
/// `IronDb` log APIs) so each row's `created_at` is preserved verbatim
/// and bodyweight import never re-mirrors into the backed-up settings
/// scalar (see module docs).
fn replace_all(db: &IronDb, backup: &Backup) -> PortabilityResult<()> {
    let conn = db.connection();
    // logged_sets first: its FK references workout_sessions. The tracker
    // tables have no FKs, so their delete order is unconstrained.
    conn.execute_batch(
        "DELETE FROM logged_sets; \
         DELETE FROM workout_sessions; \
         DELETE FROM day_checkins; \
         DELETE FROM bodyweight_logs; \
         DELETE FROM measurements; \
         DELETE FROM user_settings; \
         DELETE FROM exercises; \
         DELETE FROM workout_templates;",
    )?;

    db.save_settings(&backup.settings)?;

    for exercise in &backup.exercises {
        let blob = serde_json::to_string(exercise)?;
        conn.execute(
            "INSERT INTO exercises(id, json_blob) VALUES (?1, ?2)",
            params![exercise.id, blob],
        )?;
    }
    for template in &backup.templates {
        let blob = serde_json::to_string(template)?;
        conn.execute(
            "INSERT INTO workout_templates(id, split_mode, day_order, title, json_blob) \
             VALUES (?1, ?2, ?3, ?4, ?5)",
            params![
                template.id,
                format!("{:?}", template.split_mode),
                i64::from(template.day_order),
                template.title,
                blob,
            ],
        )?;
    }
    for entry in &backup.sessions {
        db.create_session(&entry.session)?;
        for set in &entry.sets {
            db.log_set(set)?;
        }
    }
    for log in &backup.bodyweight_logs {
        conn.execute(
            "INSERT INTO bodyweight_logs(date, weight_lbs, created_at) \
             VALUES (?1, ?2, ?3)",
            params![log.date, log.weight_lbs, format_ts(&log.created_at)],
        )?;
    }
    for checkin in &backup.checkins {
        conn.execute(
            "INSERT INTO day_checkins(date, sleep_minutes, sleep_quality, soreness, \
             joint_pain, morning_fatigue, notes, created_at) \
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            params![
                checkin.date,
                i64::from(checkin.sleep_minutes),
                i64::from(checkin.sleep_quality),
                i64::from(checkin.soreness),
                i64::from(checkin.joint_pain),
                i64::from(checkin.morning_fatigue),
                checkin.notes,
                format_ts(&checkin.created_at),
            ],
        )?;
    }
    for measurement in &backup.measurements {
        conn.execute(
            "INSERT INTO measurements(date, site, value_cm, created_at) \
             VALUES (?1, ?2, ?3, ?4)",
            params![
                measurement.date,
                site_to_str(measurement.site),
                measurement.value_cm,
                format_ts(&measurement.created_at),
            ],
        )?;
    }
    Ok(())
}

/// Same timestamp rendering the DB layer stores (`db.rs` `format_ts`),
/// so imported tracker rows read back with identical instants.
fn format_ts(ts: &DateTime<Utc>) -> String {
    ts.to_rfc3339_opts(SecondsFormat::Nanos, true)
}

/// Same site strings the DB layer stores (`db.rs` `site_to_str`).
fn site_to_str(site: MeasurementSite) -> &'static str {
    match site {
        MeasurementSite::Chest => "chest",
        MeasurementSite::Arm => "arm",
        MeasurementSite::Waist => "waist",
        MeasurementSite::Hip => "hip",
        MeasurementSite::Thigh => "thigh",
        MeasurementSite::Calf => "calf",
    }
}

fn parse_and_validate_backup(json: &str) -> PortabilityResult<Backup> {
    let value: Value = serde_json::from_str(json)?;
    let top = value
        .as_object()
        .ok_or_else(|| invalid("backup top level must be a JSON object"))?;

    // Base sections present in every version, no unknown sections.
    // (Tracker sections are version-gated below, once the version is known.)
    validate_base_sections(top)?;
    let version = backup_schema_version(top)?;
    validate_tracker_sections_present(top, version)?;

    let exported_at = top["exported_at"]
        .as_str()
        .and_then(|text| DateTime::parse_from_rfc3339(text).ok());
    if exported_at.is_none() {
        return Err(invalid(
            "backup exported_at must be an RFC 3339 timestamp string",
        ));
    }

    validate_settings_key_set(top, version)?;

    // Knee-safety invariant on the raw JSON: every exercise must carry
    // exactly "None". Checked on the raw value so a tampered variant is
    // rejected with a clear message regardless of enum evolution; the
    // typed deserialize below enforces it again (KneeLoad has no other
    // variant, and a missing knee_load fails there).
    if let Some(exercises) = top["exercises"].as_array() {
        for exercise in exercises {
            let knee_load = exercise.get("knee_load");
            if knee_load != Some(&Value::String(format!("{:?}", KneeLoad::None))) {
                let id = exercise
                    .get("id")
                    .and_then(Value::as_str)
                    .unwrap_or("<unknown>");
                return Err(invalid(format!(
                    "exercise {id} has knee_load {knee_load:?}; every exercise must carry knee_load \"None\"",
                )));
            }
        }
    }

    let backup: Backup = serde_json::from_value(value)
        .map_err(|err| invalid(format!("backup failed strict validation: {err}")))?;

    validate_contents(&backup)?;
    Ok(backup)
}

/// Every base section (present in all backup versions) must be present,
/// and no section outside the known v1+v2 set may appear.
fn validate_base_sections(top: &Map<String, Value>) -> PortabilityResult<()> {
    let missing: Vec<&str> = BASE_TOP_LEVEL_FIELDS
        .iter()
        .filter(|field| !top.contains_key(**field))
        .copied()
        .collect();
    if !missing.is_empty() {
        return Err(invalid(format!(
            "backup missing required section(s): {}",
            missing.join(", ")
        )));
    }
    let unknown: Vec<&str> = top
        .keys()
        .map(String::as_str)
        .filter(|key| !ALL_TOP_LEVEL_FIELDS.contains(key))
        .collect();
    if !unknown.is_empty() {
        return Err(invalid(format!(
            "backup has unknown section(s): {}",
            unknown.join(", ")
        )));
    }
    Ok(())
}

/// The backup's `schema_version` as a number: 1, 2 or 3 are accepted,
/// anything else (including non-numbers) is unsupported.
fn backup_schema_version(top: &Map<String, Value>) -> PortabilityResult<u64> {
    match top["schema_version"].as_u64() {
        Some(version)
            if version == u64::from(BACKUP_SCHEMA_VERSION_V1)
                || version == u64::from(BACKUP_SCHEMA_VERSION_V2)
                || version == u64::from(BACKUP_SCHEMA_VERSION) =>
        {
            Ok(version)
        }
        other => Err(PortabilityError::UnsupportedSchemaVersion {
            found: other.map_or_else(
                || top["schema_version"].to_string(),
                |version| version.to_string(),
            ),
            expected: BACKUP_SCHEMA_VERSION,
        }),
    }
}

/// Tracker sections: required under v2 and v3; optional under v1 (absent =
/// empty — validated and imported when present, see module docs).
fn validate_tracker_sections_present(
    top: &Map<String, Value>,
    version: u64,
) -> PortabilityResult<()> {
    if version >= u64::from(BACKUP_SCHEMA_VERSION_V2) {
        let missing_tracker: Vec<&str> = TRACKER_TOP_LEVEL_FIELDS
            .iter()
            .filter(|field| !top.contains_key(**field))
            .copied()
            .collect();
        if !missing_tracker.is_empty() {
            return Err(invalid(format!(
                "backup schema_version {version} missing required section(s): {}",
                missing_tracker.join(", ")
            )));
        }
    }
    Ok(())
}

/// Settings must be complete for their backup version: `UserSettings`
/// deserialization is tolerant (#[serde(default)] for old DB blobs), so
/// check the key set first — a missing field in a backup means a
/// truncated backup. v1 requires the original 11 fields
/// (`sleep_target_minutes` optional, defaulting to 450 on import); v2
/// requires all 12; v3 requires all 14 (adding `rotation_order` and
/// `include_lower_body_day`, both optional accepted keys under v1/v2).
/// Unknown fields are rejected under every version.
fn validate_settings_key_set(top: &Map<String, Value>, version: u64) -> PortabilityResult<()> {
    let settings = top["settings"]
        .as_object()
        .ok_or_else(|| invalid("backup settings must be a JSON object"))?;
    let required_settings: &[&str] = if version == u64::from(BACKUP_SCHEMA_VERSION_V1) {
        &REQUIRED_SETTINGS_FIELDS_V1
    } else if version == u64::from(BACKUP_SCHEMA_VERSION_V2) {
        &REQUIRED_SETTINGS_FIELDS_V2
    } else {
        &REQUIRED_SETTINGS_FIELDS_V3
    };
    let missing_settings: Vec<&str> = required_settings
        .iter()
        .filter(|field| !settings.contains_key(**field))
        .copied()
        .collect();
    if !missing_settings.is_empty() {
        return Err(invalid(format!(
            "backup settings missing required field(s): {}",
            missing_settings.join(", ")
        )));
    }
    let unknown_settings: Vec<&str> = settings
        .keys()
        .map(String::as_str)
        .filter(|key| !REQUIRED_SETTINGS_FIELDS_V3.contains(key))
        .collect();
    if !unknown_settings.is_empty() {
        return Err(invalid(format!(
            "backup settings has unknown field(s): {}",
            unknown_settings.join(", ")
        )));
    }
    Ok(())
}

/// Post-deserialize checks over the typed backup: finite weights, unique
/// ids, set→session referential integrity within the backup, the
/// sleep-target bound, valid `rotation_order`, and tracker-row
/// ranges/dates/uniqueness.
fn validate_contents(backup: &Backup) -> PortabilityResult<()> {
    if !backup.settings.bodyweight_lbs.is_finite()
        || backup
            .settings
            .dial_increments_lbs
            .iter()
            .any(|weight| !weight.is_finite())
    {
        return Err(invalid(
            "backup settings contains a non-finite weight (bodyweight_lbs or dial_increments_lbs)",
        ));
    }
    if !(SLEEP_TARGET_MIN_MINUTES..=SLEEP_TARGET_MAX_MINUTES)
        .contains(&backup.settings.sleep_target_minutes)
    {
        return Err(invalid(format!(
            "backup settings sleep_target_minutes must be in {SLEEP_TARGET_MIN_MINUTES}..={SLEEP_TARGET_MAX_MINUTES}, got {}",
            backup.settings.sleep_target_minutes
        )));
    }
    validate_rotation_order(&backup.settings.rotation_order)?;
    validate_tracker_contents(backup)?;

    let mut exercise_ids = HashSet::new();
    for exercise in &backup.exercises {
        if !exercise_ids.insert(&exercise.id) {
            return Err(invalid(format!(
                "duplicate exercise id in backup: {}",
                exercise.id
            )));
        }
    }

    let mut template_ids = HashSet::new();
    for template in &backup.templates {
        if !template_ids.insert(&template.id) {
            return Err(invalid(format!(
                "duplicate template id in backup: {}",
                template.id
            )));
        }
    }

    let mut session_ids = HashSet::new();
    let mut set_ids = HashSet::new();
    for entry in &backup.sessions {
        let session = &entry.session;
        if !session.total_volume_lbs.is_finite() {
            return Err(invalid(format!(
                "session {} has a non-finite total_volume_lbs",
                session.id
            )));
        }
        if !session_ids.insert(&session.id) {
            return Err(invalid(format!(
                "duplicate session id in backup: {}",
                session.id
            )));
        }
        for set in &entry.sets {
            if !set.weight_lbs.is_finite() || set.weight_lbs < 0.0 {
                return Err(invalid(format!("set {} has an invalid weight_lbs", set.id)));
            }
            if let Some(added) = set.added_weight_lbs {
                if !added.is_finite() || added < 0.0 {
                    return Err(invalid(format!(
                        "set {} has an invalid added_weight_lbs",
                        set.id
                    )));
                }
            }
            for seg in &set.rep_segments {
                if !seg.weight_lbs.is_finite() || seg.weight_lbs < 0.0 {
                    return Err(invalid(format!(
                        "set {} has a rep_segment with invalid weight_lbs",
                        set.id
                    )));
                }
                if let Some(added) = seg.added_weight_lbs {
                    if !added.is_finite() || added < 0.0 {
                        return Err(invalid(format!(
                            "set {} has a rep_segment with invalid added_weight_lbs",
                            set.id
                        )));
                    }
                }
            }
            if set.session_id != session.id {
                return Err(invalid(format!(
                    "set {} references session {} but is grouped under session {}",
                    set.id, set.session_id, session.id
                )));
            }
            if !set_ids.insert(&set.id) {
                return Err(invalid(format!("duplicate set id in backup: {}", set.id)));
            }
        }
    }
    Ok(())
}

/// Validate `settings.rotation_order`: every entry must name a known
/// non-extra seeded template, with no duplicates and a length at most the
/// known non-extra template count. Empty ids, unknown ids and extra
/// templates (e.g. `lower_body_kneesafe`) are all rejected by the seeded
/// id membership check.
fn validate_rotation_order(order: &[String]) -> PortabilityResult<()> {
    let seeded_templates = crate::seed::templates();
    let known_ids: HashSet<&str> = seeded_templates
        .iter()
        .filter(|template| !template.is_extra)
        .map(|template| template.id.as_str())
        .collect();
    let max_len = known_ids.len();
    if order.len() > max_len {
        return Err(invalid(format!(
            "backup settings rotation_order has length {} exceeding known non-extra template count {max_len}",
            order.len()
        )));
    }
    let mut seen = HashSet::new();
    for id in order {
        if !known_ids.contains(id.as_str()) {
            return Err(invalid(format!(
                "backup settings rotation_order references unknown or extra template id {id:?}"
            )));
        }
        if !seen.insert(id.as_str()) {
            return Err(invalid(format!(
                "backup settings rotation_order contains duplicate template id {id:?}"
            )));
        }
    }
    Ok(())
}

/// Tracker-row checks (see module docs): strict real `YYYY-MM-DD`
/// dates, the DB-mirrored ranges (`sleep_minutes` is unsigned by type,
/// so `>= 0` is enforced by deserialization), finite `> 0` weights and
/// values, and uniqueness of check-in dates, bodyweight dates and
/// measurement `(date, site)` pairs.
fn validate_tracker_contents(backup: &Backup) -> PortabilityResult<()> {
    let mut checkin_dates = HashSet::new();
    for checkin in &backup.checkins {
        validate_backup_date(&checkin.date, "check-in")?;
        if !(1..=5).contains(&checkin.sleep_quality) {
            return Err(invalid(format!(
                "check-in {} has sleep_quality {} outside 1..=5",
                checkin.date, checkin.sleep_quality
            )));
        }
        if !(1..=5).contains(&checkin.morning_fatigue) {
            return Err(invalid(format!(
                "check-in {} has morning_fatigue {} outside 1..=5",
                checkin.date, checkin.morning_fatigue
            )));
        }
        if checkin.soreness > 3 {
            return Err(invalid(format!(
                "check-in {} has soreness {} outside 0..=3",
                checkin.date, checkin.soreness
            )));
        }
        if checkin.joint_pain > 3 {
            return Err(invalid(format!(
                "check-in {} has joint_pain {} outside 0..=3",
                checkin.date, checkin.joint_pain
            )));
        }
        if !checkin_dates.insert(&checkin.date) {
            return Err(invalid(format!(
                "duplicate check-in date in backup: {}",
                checkin.date
            )));
        }
    }

    let mut bodyweight_dates = HashSet::new();
    for log in &backup.bodyweight_logs {
        validate_backup_date(&log.date, "bodyweight log")?;
        if !log.weight_lbs.is_finite() || log.weight_lbs <= 0.0 {
            return Err(invalid(format!(
                "bodyweight log {} has weight_lbs {} that is not finite and > 0",
                log.date, log.weight_lbs
            )));
        }
        if !bodyweight_dates.insert(&log.date) {
            return Err(invalid(format!(
                "duplicate bodyweight date in backup: {}",
                log.date
            )));
        }
    }

    let mut measurement_keys = HashSet::new();
    for measurement in &backup.measurements {
        validate_backup_date(&measurement.date, "measurement")?;
        if !measurement.value_cm.is_finite() || measurement.value_cm <= 0.0 {
            return Err(invalid(format!(
                "measurement {}:{} has value_cm {} that is not finite and > 0",
                measurement.date,
                site_to_str(measurement.site),
                measurement.value_cm
            )));
        }
        if !measurement_keys.insert((&measurement.date, site_to_str(measurement.site))) {
            return Err(invalid(format!(
                "duplicate measurement (date, site) in backup: {}:{}",
                measurement.date,
                site_to_str(measurement.site)
            )));
        }
    }
    Ok(())
}

/// Strict `YYYY-MM-DD` check mirroring the DB layer: exactly ten bytes
/// (`####-##-##`, digits elsewhere) forming a real calendar date that
/// round-trips through formatting, so `2026-1-5` and `2026-02-30` fail.
fn validate_backup_date(value: &str, section: &str) -> PortabilityResult<()> {
    let bytes = value.as_bytes();
    let shape_ok = bytes.len() == 10
        && bytes.get(4) == Some(&b'-')
        && bytes.get(7) == Some(&b'-')
        && bytes
            .iter()
            .enumerate()
            .all(|(idx, byte)| idx == 4 || idx == 7 || byte.is_ascii_digit());
    let parsed = if shape_ok {
        NaiveDate::parse_from_str(value, "%Y-%m-%d").ok()
    } else {
        None
    };
    match parsed {
        Some(date) if date.format("%Y-%m-%d").to_string() == value => Ok(()),
        _ => Err(invalid(format!(
            "backup {section} date {value:?} must be a valid YYYY-MM-DD date"
        ))),
    }
}

fn invalid(message: impl Into<String>) -> PortabilityError {
    PortabilityError::InvalidBackup(message.into())
}

/// Flat set log for spreadsheets: one row per logged set — warmups
/// included (this is the raw log; analytics excludes warmups internally)
/// — ordered by session `started_at` ascending (ties by session id), then
/// by the sets' logged order within the session. Session-level fields
/// (`started_at`, `ended_at`, `template_id`, `is_deload`, `is_express`,
/// `perceived_fatigue`) are repeated on each of the session's rows;
/// absent optionals (`ended_at`, `swapped_from_id`, `perceived_fatigue`)
/// render as empty fields. The trailing `exercise_name` / `template_name`
/// columns resolve the opaque ids through the stored catalog
/// (`list_exercises` / `list_templates`), once per export; ids missing
/// from the catalog render empty. Fields containing commas, quotes or
/// newlines are quoted per RFC 4180.
///
/// # Errors
///
/// Returns a [`PortabilityError`] if reading the database,
/// serializing the backup/CSV, or parsing/validating an imported
/// backup fails.
pub fn export_csv(db: &IronDb) -> PortabilityResult<String> {
    let exercise_names: HashMap<String, String> = db
        .list_exercises()?
        .into_iter()
        .map(|exercise| (exercise.id, exercise.name))
        .collect();
    let template_titles: HashMap<String, String> = db
        .list_templates()?
        .into_iter()
        .map(|template| (template.id, template.title))
        .collect();

    let mut sessions = db.list_sessions()?;
    sessions.sort_by(|a, b| {
        a.started_at
            .cmp(&b.started_at)
            .then_with(|| a.id.cmp(&b.id))
    });

    let mut out = String::from(CSV_HEADER);
    for session in &sessions {
        for set in db.list_sets(&session.id)? {
            let fields = [
                session.id.clone(),
                format_ts_csv(&session.started_at),
                session.ended_at.as_ref().map_or_default(format_ts_csv),
                session.template_id.clone(),
                set.exercise_id.clone(),
                set.swapped_from_id.clone().unwrap_or_default(),
                set.exercise_order.to_string(),
                set.set_number.to_string(),
                format_weight(set.weight_lbs),
                set.reps.to_string(),
                set.rir.to_string(),
                set.is_warmup.to_string(),
                format_ts_csv(&set.completed_at),
                session.is_deload.to_string(),
                session.is_express.to_string(),
                session
                    .perceived_fatigue
                    .map_or_default(|fatigue| fatigue.to_string()),
                match set.set_type {
                    crate::models::SetType::Warmup => "warmup".to_string(),
                    crate::models::SetType::Working => "working".to_string(),
                    crate::models::SetType::DropSet => "drop_set".to_string(),
                },
                set.added_weight_lbs.map_or_default(format_weight),
                set.rest_before_sec.map_or_default(|sec| sec.to_string()),
                set.set_duration_sec.map_or_default(|sec| sec.to_string()),
                serde_json::to_string(&set.rep_segments).unwrap_or_default(),
                exercise_names
                    .get(&set.exercise_id)
                    .cloned()
                    .unwrap_or_default(),
                template_titles
                    .get(&session.template_id)
                    .cloned()
                    .unwrap_or_default(),
            ];
            out.push('\n');
            out.push_str(
                &fields
                    .iter()
                    .map(|field| escape_csv_field(field))
                    .collect::<Vec<_>>()
                    .join(","),
            );
        }
    }
    out.push('\n');
    Ok(out)
}

/// RFC 3339 with `Z` and only-as-needed fractional digits, e.g.
/// `2026-12-14T10:00:00Z` — matches the JSON backup's timestamps.
fn format_ts_csv(ts: &DateTime<Utc>) -> String {
    ts.to_rfc3339_opts(SecondsFormat::AutoSi, true)
}

/// Shortest round-trip decimal (`25.0`, `154.5`), matching JSON encoding;
/// non-finite weights (unrepresentable in JSON) fall back to `Display`.
fn format_weight(weight: f64) -> String {
    serde_json::Number::from_f64(weight)
        .map_or_else(|| weight.to_string(), |number| number.to_string())
}

fn escape_csv_field(field: &str) -> String {
    if field.contains([',', '"', '\n', '\r']) {
        format!("\"{}\"", field.replace('"', "\"\""))
    } else {
        field.to_string()
    }
}
