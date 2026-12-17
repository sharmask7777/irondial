//! CLI-Anything-*pattern* harness over `iron_core` (Task 14, ADAPT).
//!
//! CLI-Anything (HKUDS) generates Python/Click agent-driveable CLIs that
//! wrap GUI applications' real backends. `IronDial` is not adopted into
//! that generator (see `docs/adr/cli-anything-adapt.md`): its backend is
//! already a typed Rust library (`iron_core`), so there is no GUI backend
//! to wrap and no Python surface to generate. This example adapts only
//! the *pattern*: a deterministic, scriptable, grep-able CLI flow over
//! the real backend, smoke-verified by `tool/cli_harness_smoke.sh`.
//!
//! Flow: open (migrate + seed) -> verify seeded `push_a` template ->
//! create session -> log two sets -> finish -> export JSON backup +
//! CSV set log (written next to the DB) -> print a stable summary.
//!
//! Usage: `cargo run --example cli_harness -p iron_core -- <db-path>`
//! The DB path must be fresh (or the harness session ids collide):
//! `tool/cli_harness_smoke.sh` always passes a `mktemp` path.

use chrono::{DateTime, TimeZone, Utc};
use iron_core::db::IronDb;
use iron_core::models::{LoggedSet, WorkoutSession};
use iron_core::portability::{export_backup, export_csv, BACKUP_SCHEMA_VERSION};
use std::error::Error;
use std::path::PathBuf;

fn ts(hour: u32, minute: u32) -> DateTime<Utc> {
    // Fixed timestamps keep the harness output deterministic.
    Utc.with_ymd_and_hms(2026, 12, 14, hour, minute, 0)
        .single()
        .expect("fixed harness timestamp must be unambiguous")
}

fn main() -> Result<(), Box<dyn Error>> {
    let Some(db_path) = std::env::args().nth(1) else {
        eprintln!("usage: cli_harness <db-path>");
        std::process::exit(2);
    };
    let db_path = PathBuf::from(&db_path);

    // Open migrates + seeds the catalog idempotently (28 exercises,
    // 7 templates); verify the seeded template the flow builds on.
    let db = IronDb::open(&db_path)?;
    let template = db.get_template("push_a")?;
    assert_eq!(template.title, "Push A");
    let first_exercise = template
        .planned
        .first()
        .map_or("", |planned| planned.exercise_id.as_str());
    assert_eq!(first_exercise, "flat_db_press");

    let session = WorkoutSession {
        id: "cli-harness-session".to_string(),
        template_id: template.id.clone(),
        started_at: ts(10, 0),
        ended_at: None,
        week_number: 1,
        is_deload: false,
        is_express: false,
        total_volume_lbs: 0.0,
        perceived_fatigue: None,
        notes: None,
    };
    db.create_session(&session)?;

    let sets = [
        LoggedSet {
            id: "cli-harness-set-1".to_string(),
            session_id: session.id.clone(),
            exercise_id: "flat_db_press".to_string(),
            swapped_from_id: None,
            exercise_order: 1,
            set_number: 1,
            weight_lbs: 25.0,
            reps: 10,
            rir: 1,
            is_warmup: false,
            completed_at: ts(10, 5),
            set_type: iron_core::models::SetType::Working,
            added_weight_lbs: None,
            rest_before_sec: None,
            set_duration_sec: None,
            rep_segments: Vec::new(),
        },
        LoggedSet {
            id: "cli-harness-set-2".to_string(),
            session_id: session.id.clone(),
            exercise_id: "flat_db_press".to_string(),
            swapped_from_id: None,
            exercise_order: 1,
            set_number: 2,
            weight_lbs: 25.0,
            reps: 8,
            rir: 2,
            is_warmup: false,
            completed_at: ts(10, 10),
            set_type: iron_core::models::SetType::Working,
            added_weight_lbs: None,
            rest_before_sec: None,
            set_duration_sec: None,
            rep_segments: Vec::new(),
        },
    ];
    for set in &sets {
        db.log_set(set)?;
    }
    // Volume the app bridge would persist: sum(weight * reps) = 450.
    let total_volume_lbs: f64 = sets
        .iter()
        .map(|set| set.weight_lbs * f64::from(set.reps))
        .sum();
    db.finish_session(
        &session.id,
        ts(10, 45),
        total_volume_lbs,
        Some(3),
        Some("cli-harness"),
    )?;

    // Reload through the typed API before exporting anything.
    let detail = db.load_session(&session.id)?;
    assert!(detail.session.ended_at.is_some());
    assert_eq!(detail.sets.len(), sets.len());

    let backup_json = export_backup(&db)?;
    let csv = export_csv(&db)?;
    let backup_path = format!("{}.backup.json", db_path.display());
    let csv_path = format!("{}.sets.csv", db_path.display());
    std::fs::write(&backup_path, &backup_json)?;
    std::fs::write(&csv_path, &csv)?;

    println!("irondial-cli-harness: ok");
    println!("template={} title={}", template.id, template.title);
    println!("session={} sets={}", session.id, detail.sets.len());
    println!("total_volume_lbs={total_volume_lbs}");
    println!("fatigue=3");
    println!(
        "backup_schema_version={BACKUP_SCHEMA_VERSION} backup_bytes={} csv_rows={}",
        backup_json.len(),
        csv.lines().count() - 1,
    );
    println!("backup_path={backup_path}");
    println!("csv_path={csv_path}");
    Ok(())
}
