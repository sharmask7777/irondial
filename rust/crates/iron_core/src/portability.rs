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
//!    sessions: [{ session, sets }] }` with `schema_version == 1`.
//!
//! # Import semantics: REPLACE, validated, atomic
//!
//! Import is a **replace**, not a merge: on success the backup's sessions,
//! settings, exercises and templates wholly replace whatever the database
//! held (existing rows are deleted, then the backup's rows inserted, in a
//! single transaction). The backup is fully validated *before* anything is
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
//! sections, `schema_version` must be present and equal to
//! [`BACKUP_SCHEMA_VERSION`], `exported_at` must be a valid RFC 3339
//! timestamp, and the settings object must contain every `UserSettings`
//! field (checked by key set before the tolerant deserialize). Every
//! exercise's `knee_load` must be the string `"None"` — the only variant
//! of `KneeLoad`, so any other value (or a missing field) is rejected.
//! Sets must reference the session they are grouped under, ids must be
//! unique within their section, and every weight-like number (settings
//! bodyweight and dial increments, session volume, set weights) must be
//! finite.

use crate::db::{IronDb, IronDbError};
use crate::models::{
    ExerciseDefinition, KneeLoad, LoggedSet, UserSettings, WorkoutSession, WorkoutTemplate,
};
use chrono::{DateTime, SecondsFormat, Utc};
use rusqlite::params;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashSet;

/// Backup format version written by `export_backup` and required by
/// `import_backup`.
pub const BACKUP_SCHEMA_VERSION: u32 = 1;

/// Exact header line of the flat CSV set log produced by `export_csv`.
/// Column order: session context first (`session_id`, session timestamps,
/// `template_id`), then the set fields (`exercise_id`, `swapped_from_id`,
/// ordering numbers, load/reps/RIR, warmup flag, completion time), then
/// the session-level flags repeated on every row (`is_deload`,
/// `is_express`, `perceived_fatigue`) so each flat row is self-contained
/// for spreadsheet pivots.
pub const CSV_HEADER: &str = "session_id,started_at,ended_at,template_id,exercise_id,\
     swapped_from_id,exercise_order,set_number,weight_lbs,reps,rir,is_warmup,\
     completed_at,is_deload,is_express,perceived_fatigue";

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
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct BackupSession {
    session: WorkoutSession,
    sets: Vec<LoggedSet>,
}

const REQUIRED_TOP_LEVEL_FIELDS: [&str; 6] = [
    "schema_version",
    "exported_at",
    "settings",
    "exercises",
    "templates",
    "sessions",
];

/// Every `UserSettings` field from backup schema v1; a backup settings
/// object missing any of these is a truncated backup, not an old blob
/// (see module docs).
const REQUIRED_SETTINGS_FIELDS: [&str; 11] = [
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

/// Settings fields added after backup schema v1 (the fitness tracker
/// added `sleep_target_minutes`). Allowed in a backup but not required,
/// so backups exported before the field existed still import (serde
/// fills the default); the backup-v2 task version-gates this.
const OPTIONAL_SETTINGS_FIELDS: [&str; 1] = ["sleep_target_minutes"];

/// Serialize the whole database (settings, catalog, templates and every
/// session with its sets) as pretty versioned JSON. See module docs for
/// the shape; `exported_at` is the export time.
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
    };
    Ok(serde_json::to_string_pretty(&backup)?)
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

/// Clear sessions/settings/exercises/templates and insert the backup's
/// rows. Must run inside a transaction (see `import_backup`). Settings,
/// sessions and sets go through the typed `IronDb` writers; exercises and
/// templates are inserted as JSON blobs (the same storage `seed_catalog`
/// uses) because `IronDb` exposes no catalog writers.
fn replace_all(db: &IronDb, backup: &Backup) -> PortabilityResult<()> {
    let conn = db.connection();
    // logged_sets first: its FK references workout_sessions.
    conn.execute_batch(
        "DELETE FROM logged_sets; \
         DELETE FROM workout_sessions; \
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
    Ok(())
}

fn parse_and_validate_backup(json: &str) -> PortabilityResult<Backup> {
    let value: Value = serde_json::from_str(json)?;
    let top = value
        .as_object()
        .ok_or_else(|| invalid("backup top level must be a JSON object"))?;

    // Required sections present, no unknown sections.
    let missing: Vec<&str> = REQUIRED_TOP_LEVEL_FIELDS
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
        .filter(|key| !REQUIRED_TOP_LEVEL_FIELDS.contains(key))
        .collect();
    if !unknown.is_empty() {
        return Err(invalid(format!(
            "backup has unknown section(s): {}",
            unknown.join(", ")
        )));
    }

    match top["schema_version"].as_u64() {
        Some(version) if version == u64::from(BACKUP_SCHEMA_VERSION) => {}
        other => {
            return Err(PortabilityError::UnsupportedSchemaVersion {
                found: other.map_or_else(
                    || top["schema_version"].to_string(),
                    |version| version.to_string(),
                ),
                expected: BACKUP_SCHEMA_VERSION,
            });
        }
    }

    let exported_at = top["exported_at"]
        .as_str()
        .and_then(|text| DateTime::parse_from_rfc3339(text).ok());
    if exported_at.is_none() {
        return Err(invalid(
            "backup exported_at must be an RFC 3339 timestamp string",
        ));
    }

    // Settings must be complete: UserSettings deserialization is tolerant
    // (#[serde(default)] for old DB blobs), so check the key set first —
    // a missing field in a backup means a truncated backup.
    let settings = top["settings"]
        .as_object()
        .ok_or_else(|| invalid("backup settings must be a JSON object"))?;
    let missing_settings: Vec<&str> = REQUIRED_SETTINGS_FIELDS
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
        .filter(|key| {
            !REQUIRED_SETTINGS_FIELDS.contains(key) && !OPTIONAL_SETTINGS_FIELDS.contains(key)
        })
        .collect();
    if !unknown_settings.is_empty() {
        return Err(invalid(format!(
            "backup settings has unknown field(s): {}",
            unknown_settings.join(", ")
        )));
    }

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

/// Post-deserialize checks over the typed backup: finite weights, unique
/// ids, and set→session referential integrity within the backup.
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
            if !set.weight_lbs.is_finite() {
                return Err(invalid(format!(
                    "set {} has a non-finite weight_lbs",
                    set.id
                )));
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
/// render as empty fields. Fields containing commas, quotes or newlines
/// are quoted per RFC 4180.
///
/// # Errors
///
/// Returns a [`PortabilityError`] if reading the database,
/// serializing the backup/CSV, or parsing/validating an imported
/// backup fails.
pub fn export_csv(db: &IronDb) -> PortabilityResult<String> {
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
