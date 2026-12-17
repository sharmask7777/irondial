use crate::models::{
    BodyweightLog, DayCheckin, ExerciseDefinition, LoggedSet, Measurement, MeasurementSite,
    RepSegment, SetType, UserSettings, WorkoutSession, WorkoutTemplate,
};
use crate::seed;
use chrono::{DateTime, NaiveDate, SecondsFormat, Utc};
use rusqlite::{params, Connection, OptionalExtension, Row};
use std::path::Path;

#[derive(Debug, thiserror::Error)]
pub enum IronDbError {
    #[error("SQLite error: {0}")]
    Sql(#[from] rusqlite::Error),
    #[error("JSON error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("timestamp parse error: {0}")]
    Timestamp(#[from] chrono::ParseError),
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("session not found: {id}")]
    SessionNotFound { id: String },
    #[error("session already finished: {id}")]
    AlreadyFinished { id: String },
    #[error("template not found: {id}")]
    TemplateNotFound { id: String },
    #[error("exercise not found: {id}")]
    ExerciseNotFound { id: String },
    #[error("logged set not found: {id}")]
    SetNotFound { id: String },
    #[error("invalid input: {0}")]
    InvalidInput(String),
    #[error("corrupt data in database: {0}")]
    CorruptData(String),
}

pub type IronDbResult<T> = Result<T, IronDbError>;

/// A session together with its logged sets, in logged order.
#[derive(Debug, Clone, PartialEq)]
pub struct SessionDetail {
    pub session: WorkoutSession,
    pub sets: Vec<LoggedSet>,
}

const MIGRATION_V1: i64 = 1;
const MIGRATION_V2: i64 = 2;
const MIGRATION_V3: i64 = 3;
const SCHEMA_V3: &str = "
ALTER TABLE logged_sets ADD COLUMN set_type TEXT NOT NULL DEFAULT 'working';
ALTER TABLE logged_sets ADD COLUMN added_weight_lbs REAL;
ALTER TABLE logged_sets ADD COLUMN rest_before_sec INTEGER;
ALTER TABLE logged_sets ADD COLUMN set_duration_sec INTEGER;
ALTER TABLE logged_sets ADD COLUMN rep_segments_json TEXT NOT NULL DEFAULT '[]';
";

/// SPEC §5.2 schema. `idx_sets_exercise_completed` covers
/// `(exercise_id, completed_at)` — the lookup the progression/recovery
/// engines use ("last time this exercise was performed").
const SCHEMA_V1: &str = "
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
";

/// Schema v2 (fitness tracker): daily check-ins, bodyweight time
/// series, and body measurements. Dates are local calendar strings
/// (`YYYY-MM-DD`) supplied by the client; `created_at` is UTC text.
/// The CHECKs mirror the DB-layer validation ranges.
const SCHEMA_V2: &str = "
CREATE TABLE IF NOT EXISTS day_checkins(
    date TEXT PRIMARY KEY,
    sleep_minutes INTEGER NOT NULL,
    sleep_quality INTEGER NOT NULL CHECK (sleep_quality BETWEEN 1 AND 5),
    soreness INTEGER NOT NULL CHECK (soreness BETWEEN 0 AND 3),
    joint_pain INTEGER NOT NULL CHECK (joint_pain BETWEEN 0 AND 3),
    morning_fatigue INTEGER NOT NULL CHECK (morning_fatigue BETWEEN 1 AND 5),
    notes TEXT,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS bodyweight_logs(
    date TEXT PRIMARY KEY,
    weight_lbs REAL NOT NULL CHECK (weight_lbs > 0),
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS measurements(
    date TEXT NOT NULL,
    site TEXT NOT NULL,
    value_cm REAL NOT NULL CHECK (value_cm > 0),
    created_at TEXT NOT NULL,
    PRIMARY KEY(date, site)
);
";

const SESSION_COLUMNS: &str = "id, template_id, started_at, ended_at, week_number, \
    is_deload, is_express, total_volume_lbs, perceived_fatigue, notes";
const SET_COLUMNS: &str = "id, session_id, exercise_id, swapped_from_id, exercise_order, \
    set_number, weight_lbs, reps, rir, is_warmup, completed_at, set_type, added_weight_lbs, \
    rest_before_sec, set_duration_sec, rep_segments_json";
const CHECKIN_COLUMNS: &str = "date, sleep_minutes, sleep_quality, soreness, \
    joint_pain, morning_fatigue, notes, created_at";
const BODYWEIGHT_COLUMNS: &str = "date, weight_lbs, created_at";
const MEASUREMENT_COLUMNS: &str = "date, site, value_cm, created_at";

/// SQLite persistence layer (SPEC §5.2).
///
/// Every method takes `&self`; all writes are single statements (seeding and
/// migration run inside explicit batches/transactions). `open` runs
/// migrations and the idempotent boot seed, so a freshly opened database is
/// immediately usable; calling `migrate()` / `seed_idempotent()` again is a
/// no-op result-wise.
pub struct IronDb {
    conn: Connection,
}

impl IronDb {
    /// Open (creating if needed) the database at `path`, migrate it, and seed
    /// the exercise/template catalog idempotently (SPEC §5.2: "seeded
    /// idempotently on boot"). Missing parent directories are created.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn open(path: impl AsRef<Path>) -> IronDbResult<Self> {
        let path = path.as_ref();
        if let Some(parent) = path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)?;
            }
        }
        let conn = Connection::open(path)?;
        Self::from_connection(conn)
    }

    /// Open an in-memory database (migrated and seeded like `open`).
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn open_in_memory() -> IronDbResult<Self> {
        Self::from_connection(Connection::open_in_memory()?)
    }

    fn from_connection(conn: Connection) -> IronDbResult<Self> {
        conn.execute_batch("PRAGMA foreign_keys = ON;")?;
        let db = Self { conn };
        db.migrate()?;
        db.seed_idempotent()?;
        Ok(db)
    }

    /// Raw connection access for advanced callers/tests that need queries
    /// outside the typed API.
    pub fn connection(&self) -> &Connection {
        &self.conn
    }

    /// Apply pending schema migrations sequentially (v1, then v2),
    /// recording each applied version in `schema_migrations`.
    /// Idempotent: a database already at the current version is left
    /// untouched, and re-running after a partial application completes
    /// only the missing steps (every DDL statement uses `IF NOT EXISTS`
    /// and existing rows are never modified).
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn migrate(&self) -> IronDbResult<()> {
        self.conn.execute_batch(
            "CREATE TABLE IF NOT EXISTS schema_migrations( \
                 version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL );",
        )?;
        let current: i64 = self.conn.query_row(
            "SELECT COALESCE(MAX(version), 0) FROM schema_migrations",
            [],
            |row| row.get(0),
        )?;
        if current < MIGRATION_V1 {
            self.apply_migration(MIGRATION_V1, SCHEMA_V1)?;
        }
        if current < MIGRATION_V2 {
            self.apply_migration(MIGRATION_V2, SCHEMA_V2)?;
        }
        if current < MIGRATION_V3 {
            self.apply_migration(MIGRATION_V3, SCHEMA_V3)?;
        }
        Ok(())
    }

    fn apply_migration(&self, version: i64, ddl: &str) -> IronDbResult<()> {
        self.conn.execute_batch(ddl)?;
        self.conn.execute(
            "INSERT OR IGNORE INTO schema_migrations(version, applied_at) VALUES (?1, ?2)",
            params![version, format_ts(&Utc::now())],
        )?;
        Ok(())
    }

    /// Insert-or-update the seeded catalog (28 exercises, 7 templates).
    /// Running this any number of times leaves exactly one row per id.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn seed_idempotent(&self) -> IronDbResult<()> {
        self.migrate()?;
        self.conn.execute_batch("BEGIN")?;
        let result = self.seed_catalog();
        match result {
            Ok(()) => {
                self.conn.execute_batch("COMMIT")?;
                Ok(())
            }
            Err(err) => {
                let _ = self.conn.execute_batch("ROLLBACK");
                Err(err)
            }
        }
    }

    fn seed_catalog(&self) -> IronDbResult<()> {
        for exercise in seed::all_exercises() {
            let blob = serde_json::to_string(&exercise)?;
            self.conn.execute(
                "INSERT INTO exercises(id, json_blob) VALUES (?1, ?2) \
                 ON CONFLICT(id) DO UPDATE SET json_blob = excluded.json_blob",
                params![exercise.id, blob],
            )?;
        }
        for template in seed::templates() {
            let blob = serde_json::to_string(&template)?;
            self.conn.execute(
                "INSERT INTO workout_templates(id, split_mode, day_order, title, json_blob) \
                 VALUES (?1, ?2, ?3, ?4, ?5) \
                 ON CONFLICT(id) DO UPDATE SET split_mode = excluded.split_mode, \
                     day_order = excluded.day_order, title = excluded.title, \
                     json_blob = excluded.json_blob",
                params![
                    template.id,
                    format!("{:?}", template.split_mode),
                    i64::from(template.day_order),
                    template.title,
                    blob,
                ],
            )?;
        }
        Ok(())
    }

    /// Settings for the single-row table; `UserSettings::default()` when no
    /// row has been saved yet. Blobs missing newer fields load via
    /// `#[serde(default)]` on `UserSettings` (see models.rs).
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn get_settings(&self) -> IronDbResult<UserSettings> {
        let blob = self
            .conn
            .query_row(
                "SELECT json_blob FROM user_settings WHERE id = 1",
                [],
                |row| row.get::<_, String>(0),
            )
            .optional()?;
        match blob {
            Some(blob) => Ok(serde_json::from_str(&blob)?),
            None => Ok(UserSettings::default()),
        }
    }

    /// Insert-or-update the single settings row (id = 1).
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn save_settings(&self, settings: &UserSettings) -> IronDbResult<()> {
        let blob = serde_json::to_string(settings)?;
        self.conn.execute(
            "INSERT INTO user_settings(id, json_blob, updated_at) VALUES (1, ?1, ?2) \
             ON CONFLICT(id) DO UPDATE SET json_blob = excluded.json_blob, \
                 updated_at = excluded.updated_at",
            params![blob, format_ts(&Utc::now())],
        )?;
        Ok(())
    }

    /// Insert a new session row as given (caller supplies id/timestamps).
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn create_session(&self, session: &WorkoutSession) -> IronDbResult<()> {
        self.conn.execute(
            &format!(
                "INSERT INTO workout_sessions({SESSION_COLUMNS}) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)"
            ),
            params![
                session.id,
                session.template_id,
                format_ts(&session.started_at),
                session.ended_at.as_ref().map(format_ts),
                i64::from(session.week_number),
                i64::from(session.is_deload),
                i64::from(session.is_express),
                session.total_volume_lbs,
                session.perceived_fatigue.map(i64::from),
                session.notes,
            ],
        )?;
        Ok(())
    }

    /// Insert one logged set. Fails if the id already exists or the parent
    /// session does not exist (foreign key).
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn log_set(&self, set: &LoggedSet) -> IronDbResult<()> {
        let normalized = set.normalized();
        let set_type_str = match normalized.set_type {
            SetType::Warmup => "warmup",
            SetType::Working => "working",
            SetType::DropSet => "drop_set",
        };
        let rep_segments_json = serde_json::to_string(&normalized.rep_segments)?;
        self.conn.execute(
            &format!(
                "INSERT INTO logged_sets({SET_COLUMNS}) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16)"
            ),
            params![
                normalized.id,
                normalized.session_id,
                normalized.exercise_id,
                normalized.swapped_from_id,
                i64::from(normalized.exercise_order),
                i64::from(normalized.set_number),
                normalized.weight_lbs,
                i64::from(normalized.reps),
                i64::from(normalized.rir),
                i64::from(normalized.is_warmup),
                format_ts(&normalized.completed_at),
                set_type_str,
                normalized.added_weight_lbs,
                normalized.rest_before_sec.map(i64::from),
                normalized.set_duration_sec.map(i64::from),
                rep_segments_json,
            ],
        )?;
        Ok(())
    }

    /// Mark a session finished: set `ended_at`, `total_volume_lbs`,
    /// `perceived_fatigue`, and `notes`. Errors with
    /// [`IronDbError::SessionNotFound`] if the session is unknown and
    /// with [`IronDbError::AlreadyFinished`] if it was already
    /// finished (the UPDATE only matches `ended_at IS NULL` rows, so
    /// a second finish can never overwrite the first finish's values).
    #[allow(clippy::too_many_arguments)]
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn finish_session(
        &self,
        session_id: &str,
        ended_at: DateTime<Utc>,
        total_volume_lbs: f64,
        perceived_fatigue: Option<u8>,
        notes: Option<&str>,
    ) -> IronDbResult<()> {
        let changed = self.conn.execute(
            "UPDATE workout_sessions SET ended_at = ?1, total_volume_lbs = ?2, \
                 perceived_fatigue = ?3, notes = ?4 \
             WHERE id = ?5 AND ended_at IS NULL",
            params![
                format_ts(&ended_at),
                total_volume_lbs,
                perceived_fatigue.map(i64::from),
                notes,
                session_id,
            ],
        )?;
        if changed == 0 {
            // Distinguish unknown id from an already-finished session.
            let exists: Option<i64> = self
                .conn
                .query_row(
                    "SELECT 1 FROM workout_sessions WHERE id = ?1",
                    params![session_id],
                    |row| row.get(0),
                )
                .optional()?;
            return Err(match exists {
                Some(_) => IronDbError::AlreadyFinished {
                    id: session_id.to_string(),
                },
                None => IronDbError::SessionNotFound {
                    id: session_id.to_string(),
                },
            });
        }
        Ok(())
    }

    /// Edit one logged set's `weight_lbs`/`reps`/`rir` (SPEC §6.2
    /// "1-tap edit" on the player). `weight_lbs` must be finite and
    /// non-negative (`reps` is unsigned by type). Everything else —
    /// exercise id, `is_warmup`, set number, order, timestamps — is
    /// immutable through this API: the UPDATE touches only the three
    /// editable columns. Errors on unknown set ids.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn update_set(
        &self,
        set_id: &str,
        weight_lbs: f64,
        reps: u32,
        rir: u8,
    ) -> IronDbResult<()> {
        if !weight_lbs.is_finite() || weight_lbs < 0.0 {
            return Err(IronDbError::InvalidInput(format!(
                "weight_lbs must be finite and >= 0, got {weight_lbs}"
            )));
        }
        let changed = self.conn.execute(
            "UPDATE logged_sets SET weight_lbs = ?1, reps = ?2, rir = ?3 \
             WHERE id = ?4",
            params![weight_lbs, i64::from(reps), i64::from(rir), set_id],
        )?;
        if changed == 0 {
            return Err(IronDbError::SetNotFound {
                id: set_id.to_string(),
            });
        }
        Ok(())
    }

    /// Update a logged set's `rep_segments`, `added_weight_lbs`, `set_type`, and `rir`,
    /// recomputing `weight_lbs` and `reps` atomically from `rep_segments`.
    /// Preserves `exercise_id`, `set_number`, and `Warmup` immutability.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if `rep_segments` is empty, any weight is
    /// non-finite or negative, or `set_id` is not found.
    pub fn update_set_segments(
        &self,
        set_id: &str,
        rep_segments: &[RepSegment],
        added_weight_lbs: Option<f64>,
        set_type: SetType,
        rir: u8,
    ) -> IronDbResult<LoggedSet> {
        if rep_segments.is_empty() {
            return Err(IronDbError::InvalidInput(
                "rep_segments must not be empty".to_string(),
            ));
        }
        for seg in rep_segments {
            if !seg.weight_lbs.is_finite() || seg.weight_lbs < 0.0 {
                return Err(IronDbError::InvalidInput(format!(
                    "segment weight_lbs must be finite and >= 0, got {}",
                    seg.weight_lbs
                )));
            }
            if let Some(added) = seg.added_weight_lbs {
                if !added.is_finite() || added < 0.0 {
                    return Err(IronDbError::InvalidInput(format!(
                        "segment added_weight_lbs must be finite and >= 0, got {added}"
                    )));
                }
            }
        }
        if let Some(added) = added_weight_lbs {
            if !added.is_finite() || added < 0.0 {
                return Err(IronDbError::InvalidInput(format!(
                    "added_weight_lbs must be finite and >= 0, got {added}"
                )));
            }
        }

        let existing: LoggedSet = self
            .conn
            .query_row(
                &format!("SELECT {SET_COLUMNS} FROM logged_sets WHERE id = ?1"),
                params![set_id],
                |row| Ok(set_from_row(row)),
            )
            .optional()?
            .transpose()?
            .ok_or_else(|| IronDbError::SetNotFound {
                id: set_id.to_string(),
            })?;

        let effective_type = if existing.is_warmup {
            SetType::Warmup
        } else {
            set_type
        };
        let is_warmup = effective_type == SetType::Warmup;
        let set_type_str = match effective_type {
            SetType::Warmup => "warmup",
            SetType::Working => "working",
            SetType::DropSet => "drop_set",
        };
        let weight_lbs = rep_segments[0].weight_lbs;
        let reps: u32 = rep_segments.iter().map(|s| s.reps).sum();
        let rep_segments_json = serde_json::to_string(rep_segments)?;

        self.conn.execute(
            "UPDATE logged_sets \
             SET weight_lbs = ?1, reps = ?2, rir = ?3, set_type = ?4, is_warmup = ?5, \
                 added_weight_lbs = ?6, rep_segments_json = ?7 \
             WHERE id = ?8",
            params![
                weight_lbs,
                i64::from(reps),
                i64::from(rir),
                set_type_str,
                i64::from(is_warmup),
                added_weight_lbs,
                rep_segments_json,
                set_id,
            ],
        )?;

        Ok(LoggedSet {
            weight_lbs,
            reps,
            rir,
            is_warmup,
            set_type: effective_type,
            added_weight_lbs,
            rep_segments: rep_segments.to_vec(),
            ..existing
        })
    }

    /// Delete one logged set by id. Errors on unknown set ids.
    /// `set_number` values of surviving sets are not renumbered.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn delete_set(&self, set_id: &str) -> IronDbResult<()> {
        let changed = self
            .conn
            .execute("DELETE FROM logged_sets WHERE id = ?1", params![set_id])?;
        if changed == 0 {
            return Err(IronDbError::SetNotFound {
                id: set_id.to_string(),
            });
        }
        Ok(())
    }


    /// Delete a session and (via `ON DELETE CASCADE`, with
    /// `PRAGMA foreign_keys = ON` set at open) all of its logged sets.
    /// Errors on unknown session ids.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn delete_session(&self, session_id: &str) -> IronDbResult<()> {
        let changed = self.conn.execute(
            "DELETE FROM workout_sessions WHERE id = ?1",
            params![session_id],
        )?;
        if changed == 0 {
            return Err(IronDbError::SessionNotFound {
                id: session_id.to_string(),
            });
        }
        Ok(())
    }

    /// Load one session plus its sets (ordered by exercise, set number, time).
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn load_session(&self, id: &str) -> IronDbResult<SessionDetail> {
        let session = self.load_session_row(id)?;
        let sets = self.list_sets(id)?;
        Ok(SessionDetail { session, sets })
    }

    fn load_session_row(&self, id: &str) -> IronDbResult<WorkoutSession> {
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {SESSION_COLUMNS} FROM workout_sessions WHERE id = ?1"
        ))?;
        let mut rows = stmt.query(params![id])?;
        match rows.next()? {
            Some(row) => session_from_row(row),
            None => Err(IronDbError::SessionNotFound { id: id.to_string() }),
        }
    }

    /// All sessions, most recently started first.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn list_sessions(&self) -> IronDbResult<Vec<WorkoutSession>> {
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {SESSION_COLUMNS} FROM workout_sessions \
             ORDER BY started_at DESC, id ASC"
        ))?;
        let mut rows = stmt.query([])?;
        let mut sessions = Vec::new();
        while let Some(row) = rows.next()? {
            sessions.push(session_from_row(row)?);
        }
        Ok(sessions)
    }

    /// Sets for one session, ordered by `exercise_order`, `set_number`,
    /// then `completed_at`.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn list_sets(&self, session_id: &str) -> IronDbResult<Vec<LoggedSet>> {
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {SET_COLUMNS} FROM logged_sets WHERE session_id = ?1 \
             ORDER BY exercise_order ASC, set_number ASC, completed_at ASC, id ASC"
        ))?;
        let mut rows = stmt.query(params![session_id])?;
        let mut sets = Vec::new();
        while let Some(row) = rows.next()? {
            sets.push(set_from_row(row)?);
        }
        Ok(sets)
    }

    /// The seeded exercise catalog, in seed (insertion) order.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn list_exercises(&self) -> IronDbResult<Vec<ExerciseDefinition>> {
        let mut stmt = self
            .conn
            .prepare("SELECT json_blob FROM exercises ORDER BY rowid ASC")?;
        let mut rows = stmt.query([])?;
        let mut exercises = Vec::new();
        while let Some(row) = rows.next()? {
            let blob: String = row.get(0)?;
            exercises.push(serde_json::from_str(&blob)?);
        }
        Ok(exercises)
    }

    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn get_exercise(&self, id: &str) -> IronDbResult<ExerciseDefinition> {
        let blob = self
            .conn
            .query_row(
                "SELECT json_blob FROM exercises WHERE id = ?1",
                params![id],
                |row| row.get::<_, String>(0),
            )
            .optional()?;
        match blob {
            Some(blob) => Ok(serde_json::from_str(&blob)?),
            None => Err(IronDbError::ExerciseNotFound { id: id.to_string() }),
        }
    }

    /// The seeded templates, in seed (insertion) order.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn list_templates(&self) -> IronDbResult<Vec<WorkoutTemplate>> {
        let mut stmt = self
            .conn
            .prepare("SELECT json_blob FROM workout_templates ORDER BY rowid ASC")?;
        let mut rows = stmt.query([])?;
        let mut templates = Vec::new();
        while let Some(row) = rows.next()? {
            let blob: String = row.get(0)?;
            templates.push(serde_json::from_str(&blob)?);
        }
        Ok(templates)
    }

    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn get_template(&self, id: &str) -> IronDbResult<WorkoutTemplate> {
        let blob = self
            .conn
            .query_row(
                "SELECT json_blob FROM workout_templates WHERE id = ?1",
                params![id],
                |row| row.get::<_, String>(0),
            )
            .optional()?;
        match blob {
            Some(blob) => Ok(serde_json::from_str(&blob)?),
            None => Err(IronDbError::TemplateNotFound { id: id.to_string() }),
        }
    }

    /// Insert-or-replace one day's check-in (keyed by `date`).
    /// Validates the strict `YYYY-MM-DD` format, rejects future dates
    /// (`date > today`; backfilling past dates is allowed), and checks
    /// the ranges mirrored by the DDL CHECKs: sleep quality and
    /// morning fatigue 1–5, soreness and joint pain 0–3.
    /// `sleep_minutes` is unsigned, so it is `>= 0` by type.
    ///
    /// # Errors
    ///
    /// Returns [`IronDbError::InvalidInput`] for malformed/future
    /// dates or out-of-range fields, and [`IronDbError`] for database
    /// failures or corrupt stored data.
    pub fn upsert_checkin(&self, checkin: &DayCheckin, today: &str) -> IronDbResult<()> {
        validate_checkin(checkin, today)?;
        self.conn.execute(
            &format!(
                "INSERT INTO day_checkins({CHECKIN_COLUMNS}) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8) \
                 ON CONFLICT(date) DO UPDATE SET \
                     sleep_minutes = excluded.sleep_minutes, \
                     sleep_quality = excluded.sleep_quality, \
                     soreness = excluded.soreness, \
                     joint_pain = excluded.joint_pain, \
                     morning_fatigue = excluded.morning_fatigue, \
                     notes = excluded.notes, \
                     created_at = excluded.created_at"
            ),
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
        Ok(())
    }

    /// Load the check-in for one local date (`YYYY-MM-DD`), or `None`
    /// when no check-in was stored for it.
    ///
    /// # Errors
    ///
    /// Returns [`IronDbError::InvalidInput`] for a malformed date, and
    /// [`IronDbError`] for database failures or corrupt stored data.
    pub fn get_checkin(&self, date: &str) -> IronDbResult<Option<DayCheckin>> {
        parse_local_date(date, "date")?;
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {CHECKIN_COLUMNS} FROM day_checkins WHERE date = ?1"
        ))?;
        let mut rows = stmt.query(params![date])?;
        match rows.next()? {
            Some(row) => Ok(Some(checkin_from_row(row)?)),
            None => Ok(None),
        }
    }

    /// Check-ins in the inclusive range `from_date..=to_date`,
    /// oldest first.
    ///
    /// # Errors
    ///
    /// Returns [`IronDbError::InvalidInput`] for malformed dates or a
    /// reversed range, and [`IronDbError`] for database failures or
    /// corrupt stored data.
    pub fn list_checkins(&self, from_date: &str, to_date: &str) -> IronDbResult<Vec<DayCheckin>> {
        let from = parse_local_date(from_date, "from_date")?;
        let to = parse_local_date(to_date, "to_date")?;
        if from > to {
            return Err(IronDbError::InvalidInput(format!(
                "from_date {from_date} must not be after to_date {to_date}"
            )));
        }
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {CHECKIN_COLUMNS} FROM day_checkins \
             WHERE date >= ?1 AND date <= ?2 ORDER BY date ASC"
        ))?;
        let mut rows = stmt.query(params![from_date, to_date])?;
        let mut checkins = Vec::new();
        while let Some(row) = rows.next()? {
            checkins.push(checkin_from_row(row)?);
        }
        Ok(checkins)
    }

    /// Upsert one bodyweight log and mirror the latest-by-date weight
    /// into `UserSettings.bodyweight_lbs`, in a single transaction.
    /// "Latest" means the maximum `date` in the table after the
    /// upsert, so backfilling or editing an older date never regresses
    /// the settings scalar. Same date rules as [`Self::upsert_checkin`];
    /// `weight_lbs` must be finite and `> 0`.
    ///
    /// # Errors
    ///
    /// Returns [`IronDbError::InvalidInput`] for malformed/future
    /// dates or non-finite/non-positive weights, and [`IronDbError`]
    /// for database failures or corrupt stored data.
    pub fn log_bodyweight(
        &self,
        date: &str,
        weight_lbs: f64,
        today: &str,
    ) -> IronDbResult<BodyweightLog> {
        validate_date_not_future(date, today)?;
        validate_positive_finite(weight_lbs, "weight_lbs")?;
        let log = BodyweightLog {
            date: date.to_string(),
            weight_lbs,
            created_at: Utc::now(),
        };
        self.conn.execute_batch("BEGIN")?;
        let result = self.log_bodyweight_in_txn(&log);
        match result {
            Ok(()) => {
                self.conn.execute_batch("COMMIT")?;
                Ok(log)
            }
            Err(err) => {
                let _ = self.conn.execute_batch("ROLLBACK");
                Err(err)
            }
        }
    }

    fn log_bodyweight_in_txn(&self, log: &BodyweightLog) -> IronDbResult<()> {
        self.conn.execute(
            "INSERT INTO bodyweight_logs(date, weight_lbs, created_at) \
             VALUES (?1, ?2, ?3) \
             ON CONFLICT(date) DO UPDATE SET \
                 weight_lbs = excluded.weight_lbs, \
                 created_at = excluded.created_at",
            params![log.date, log.weight_lbs, format_ts(&log.created_at)],
        )?;
        // Mirror by max date (not by the row just written) so a
        // backfilled older date cannot regress the scalar.
        let latest: f64 = self.conn.query_row(
            "SELECT weight_lbs FROM bodyweight_logs ORDER BY date DESC LIMIT 1",
            [],
            |row| row.get(0),
        )?;
        let mut settings = self.get_settings()?;
        settings.bodyweight_lbs = latest;
        self.save_settings(&settings)
    }

    /// All bodyweight logs, oldest first.
    ///
    /// # Errors
    ///
    /// Returns [`IronDbError`] for database failures or corrupt
    /// stored data.
    pub fn list_bodyweight(&self) -> IronDbResult<Vec<BodyweightLog>> {
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {BODYWEIGHT_COLUMNS} FROM bodyweight_logs ORDER BY date ASC"
        ))?;
        let mut rows = stmt.query([])?;
        let mut logs = Vec::new();
        while let Some(row) = rows.next()? {
            logs.push(bodyweight_from_row(row)?);
        }
        Ok(logs)
    }

    /// Insert-or-replace one measurement (keyed by `(date, site)`):
    /// a same-day correction for the same site replaces the stored
    /// value. The date must be a strict `YYYY-MM-DD` string and
    /// `value_cm` finite and `> 0`. (No `today` argument: the caller
    /// owns recency; only the format is validated here.)
    ///
    /// # Errors
    ///
    /// Returns [`IronDbError::InvalidInput`] for a malformed date or a
    /// non-finite/non-positive value, and [`IronDbError`] for database
    /// failures or corrupt stored data.
    pub fn upsert_measurement(&self, measurement: &Measurement) -> IronDbResult<()> {
        parse_local_date(&measurement.date, "date")?;
        validate_positive_finite(measurement.value_cm, "value_cm")?;
        self.conn.execute(
            &format!(
                "INSERT INTO measurements({MEASUREMENT_COLUMNS}) \
                 VALUES (?1, ?2, ?3, ?4) \
                 ON CONFLICT(date, site) DO UPDATE SET \
                     value_cm = excluded.value_cm, \
                     created_at = excluded.created_at"
            ),
            params![
                measurement.date,
                site_to_str(measurement.site),
                measurement.value_cm,
                format_ts(&measurement.created_at),
            ],
        )?;
        Ok(())
    }

    /// All measurements, ordered by date then site.
    ///
    /// # Errors
    ///
    /// Returns [`IronDbError`] for database failures or corrupt
    /// stored data (including an unrecognised stored site string).
    pub fn list_measurements(&self) -> IronDbResult<Vec<Measurement>> {
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {MEASUREMENT_COLUMNS} FROM measurements \
             ORDER BY date ASC, site ASC"
        ))?;
        let mut rows = stmt.query([])?;
        let mut measurements = Vec::new();
        while let Some(row) = rows.next()? {
            measurements.push(measurement_from_row(row)?);
        }
        Ok(measurements)
    }
}

fn format_ts(ts: &DateTime<Utc>) -> String {
    ts.to_rfc3339_opts(SecondsFormat::Nanos, true)
}

fn parse_ts(value: &str) -> IronDbResult<DateTime<Utc>> {
    Ok(DateTime::parse_from_rfc3339(value)?.with_timezone(&Utc))
}

fn u32_from_i64(value: i64, column: &str) -> IronDbResult<u32> {
    u32::try_from(value).map_err(|_| IronDbError::CorruptData(format!("{column} = {value}")))
}

fn u8_from_i64(value: i64, column: &str) -> IronDbResult<u8> {
    u8::try_from(value).map_err(|_| IronDbError::CorruptData(format!("{column} = {value}")))
}

fn u16_from_i64(value: i64, column: &str) -> IronDbResult<u16> {
    u16::try_from(value).map_err(|_| IronDbError::CorruptData(format!("{column} = {value}")))
}

/// Strict `YYYY-MM-DD` parse: exactly ten bytes (`####-##-##`, digits
/// elsewhere) that form a real calendar date and round-trip through
/// formatting, so lax inputs like `2026-1-5` or `2026-02-30` fail.
fn parse_local_date(value: &str, field: &str) -> IronDbResult<NaiveDate> {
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
        Some(date) if date.format("%Y-%m-%d").to_string() == value => Ok(date),
        _ => Err(IronDbError::InvalidInput(format!(
            "{field} must be a valid YYYY-MM-DD date, got {value:?}"
        ))),
    }
}

fn validate_date_not_future(date: &str, today: &str) -> IronDbResult<()> {
    let date = parse_local_date(date, "date")?;
    let today = parse_local_date(today, "today")?;
    if date > today {
        return Err(IronDbError::InvalidInput(format!(
            "date {date} must not be after today {today}"
        )));
    }
    Ok(())
}

fn validate_checkin(checkin: &DayCheckin, today: &str) -> IronDbResult<()> {
    validate_date_not_future(&checkin.date, today)?;
    // sleep_minutes is u16 (hence >= 0) and the spec sets no upper
    // CHECK for it, so only the bounded fields are range-checked.
    if !(1..=5).contains(&checkin.sleep_quality) {
        return Err(IronDbError::InvalidInput(format!(
            "sleep_quality must be in 1..=5, got {}",
            checkin.sleep_quality
        )));
    }
    if !(1..=5).contains(&checkin.morning_fatigue) {
        return Err(IronDbError::InvalidInput(format!(
            "morning_fatigue must be in 1..=5, got {}",
            checkin.morning_fatigue
        )));
    }
    if checkin.soreness > 3 {
        return Err(IronDbError::InvalidInput(format!(
            "soreness must be in 0..=3, got {}",
            checkin.soreness
        )));
    }
    if checkin.joint_pain > 3 {
        return Err(IronDbError::InvalidInput(format!(
            "joint_pain must be in 0..=3, got {}",
            checkin.joint_pain
        )));
    }
    Ok(())
}

fn validate_positive_finite(value: f64, field: &str) -> IronDbResult<()> {
    if !value.is_finite() || value <= 0.0 {
        return Err(IronDbError::InvalidInput(format!(
            "{field} must be finite and > 0, got {value}"
        )));
    }
    Ok(())
}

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

fn site_from_str(value: &str) -> IronDbResult<MeasurementSite> {
    match value {
        "chest" => Ok(MeasurementSite::Chest),
        "arm" => Ok(MeasurementSite::Arm),
        "waist" => Ok(MeasurementSite::Waist),
        "hip" => Ok(MeasurementSite::Hip),
        "thigh" => Ok(MeasurementSite::Thigh),
        "calf" => Ok(MeasurementSite::Calf),
        other => Err(IronDbError::CorruptData(format!(
            "unknown measurement site {other:?}"
        ))),
    }
}

fn session_from_row(row: &Row) -> IronDbResult<WorkoutSession> {
    let id: String = row.get(0)?;
    let template_id: String = row.get(1)?;
    let started_at: String = row.get(2)?;
    let ended_at: Option<String> = row.get(3)?;
    let week_number: i64 = row.get(4)?;
    let is_deload: i64 = row.get(5)?;
    let is_express: i64 = row.get(6)?;
    let total_volume_lbs: f64 = row.get(7)?;
    let perceived_fatigue: Option<i64> = row.get(8)?;
    let notes: Option<String> = row.get(9)?;
    Ok(WorkoutSession {
        id,
        template_id,
        started_at: parse_ts(&started_at)?,
        ended_at: ended_at.as_deref().map(parse_ts).transpose()?,
        week_number: u32_from_i64(week_number, "week_number")?,
        is_deload: is_deload != 0,
        is_express: is_express != 0,
        total_volume_lbs,
        perceived_fatigue: perceived_fatigue
            .map(|value| u8_from_i64(value, "perceived_fatigue"))
            .transpose()?,
        notes,
    })
}

fn set_from_row(row: &Row) -> IronDbResult<LoggedSet> {
    let id: String = row.get(0)?;
    let session_id: String = row.get(1)?;
    let exercise_id: String = row.get(2)?;
    let swapped_from_id: Option<String> = row.get(3)?;
    let exercise_order: i64 = row.get(4)?;
    let set_number: i64 = row.get(5)?;
    let weight_lbs: f64 = row.get(6)?;
    let reps: i64 = row.get(7)?;
    let rir: i64 = row.get(8)?;
    let is_warmup: i64 = row.get(9)?;
    let completed_at: String = row.get(10)?;
    let set_type_str: String = row.get(11)?;
    let added_weight_lbs: Option<f64> = row.get(12)?;
    let rest_before_sec: Option<i64> = row.get(13)?;
    let set_duration_sec: Option<i64> = row.get(14)?;
    let rep_segments_json: String = row.get(15)?;

    let is_warmup_bool = is_warmup != 0;
    let set_type = match set_type_str.as_str() {
        "warmup" => SetType::Warmup,
        "drop_set" => SetType::DropSet,
        _ => {
            if is_warmup_bool {
                SetType::Warmup
            } else {
                SetType::Working
            }
        }
    };
    let rep_segments: Vec<RepSegment> = serde_json::from_str(&rep_segments_json)?;

    Ok(LoggedSet {
        id,
        session_id,
        exercise_id,
        swapped_from_id,
        exercise_order: u32_from_i64(exercise_order, "exercise_order")?,
        set_number: u32_from_i64(set_number, "set_number")?,
        weight_lbs,
        reps: u32_from_i64(reps, "reps")?,
        rir: u8_from_i64(rir, "rir")?,
        is_warmup: is_warmup_bool,
        completed_at: parse_ts(&completed_at)?,
        set_type,
        added_weight_lbs,
        rest_before_sec: rest_before_sec
            .map(|v| u32_from_i64(v, "rest_before_sec"))
            .transpose()?,
        set_duration_sec: set_duration_sec
            .map(|v| u32_from_i64(v, "set_duration_sec"))
            .transpose()?,
        rep_segments,
    })
}

fn checkin_from_row(row: &Row) -> IronDbResult<DayCheckin> {
    let date: String = row.get(0)?;
    let sleep_minutes: i64 = row.get(1)?;
    let sleep_quality: i64 = row.get(2)?;
    let soreness: i64 = row.get(3)?;
    let joint_pain: i64 = row.get(4)?;
    let morning_fatigue: i64 = row.get(5)?;
    let notes: Option<String> = row.get(6)?;
    let created_at: String = row.get(7)?;
    Ok(DayCheckin {
        date,
        sleep_minutes: u16_from_i64(sleep_minutes, "sleep_minutes")?,
        sleep_quality: u8_from_i64(sleep_quality, "sleep_quality")?,
        soreness: u8_from_i64(soreness, "soreness")?,
        joint_pain: u8_from_i64(joint_pain, "joint_pain")?,
        morning_fatigue: u8_from_i64(morning_fatigue, "morning_fatigue")?,
        notes,
        created_at: parse_ts(&created_at)?,
    })
}

fn bodyweight_from_row(row: &Row) -> IronDbResult<BodyweightLog> {
    let date: String = row.get(0)?;
    let weight_lbs: f64 = row.get(1)?;
    let created_at: String = row.get(2)?;
    Ok(BodyweightLog {
        date,
        weight_lbs,
        created_at: parse_ts(&created_at)?,
    })
}

fn measurement_from_row(row: &Row) -> IronDbResult<Measurement> {
    let date: String = row.get(0)?;
    let site: String = row.get(1)?;
    let value_cm: f64 = row.get(2)?;
    let created_at: String = row.get(3)?;
    Ok(Measurement {
        date,
        site: site_from_str(&site)?,
        value_cm,
        created_at: parse_ts(&created_at)?,
    })
}
