use crate::models::{ExerciseDefinition, LoggedSet, UserSettings, WorkoutSession, WorkoutTemplate};
use crate::seed;
use chrono::{DateTime, SecondsFormat, Utc};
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

const MIGRATION_VERSION: i64 = 1;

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

const SESSION_COLUMNS: &str = "id, template_id, started_at, ended_at, week_number, \
    is_deload, is_express, total_volume_lbs, perceived_fatigue, notes";
const SET_COLUMNS: &str = "id, session_id, exercise_id, swapped_from_id, exercise_order, \
    set_number, weight_lbs, reps, rir, is_warmup, completed_at";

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

    /// Apply the §5.2 schema (idempotent) and record migration version 1.
    ///
    /// # Errors
    ///
    /// Returns an [`IronDbError`] if the database operation fails
    /// (open/migrate errors, SQLite constraint violations, unknown
    /// session/set/exercise/template ids, or corrupt stored data).
    pub fn migrate(&self) -> IronDbResult<()> {
        self.conn.execute_batch(SCHEMA_V1)?;
        self.conn.execute(
            "INSERT OR IGNORE INTO schema_migrations(version, applied_at) VALUES (?1, ?2)",
            params![MIGRATION_VERSION, format_ts(&Utc::now())],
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
        self.conn.execute(
            &format!(
                "INSERT INTO logged_sets({SET_COLUMNS}) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)"
            ),
            params![
                set.id,
                set.session_id,
                set.exercise_id,
                set.swapped_from_id,
                i64::from(set.exercise_order),
                i64::from(set.set_number),
                set.weight_lbs,
                i64::from(set.reps),
                i64::from(set.rir),
                i64::from(set.is_warmup),
                format_ts(&set.completed_at),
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
        is_warmup: is_warmup != 0,
        completed_at: parse_ts(&completed_at)?,
    })
}
