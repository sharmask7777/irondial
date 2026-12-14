//! 1RM, tonnage and weekly-volume analytics (SPEC §5.3.5).
//!
//! # Contract for bridge callers (Task 7)
//!
//! ```text
//! estimate_1rm(weight_lbs: f64, reps: u32) -> f64
//! best_estimated_1rm(sets: &[LoggedSet]) -> Option<f64>
//! session_tonnage(exercises: &[ExerciseDefinition], sets: &[LoggedSet]) -> f64
//! total_hold_seconds(exercises: &[ExerciseDefinition], sets: &[LoggedSet]) -> u32
//! weekly_muscle_sets(
//!     sessions: &[SessionDetail], exercises: &[ExerciseDefinition], now: DateTime<Utc>,
//! ) -> HashMap<MuscleGroup, f64>            // always one entry per MuscleGroup variant
//! weekly_muscle_sets_from_sets(           // same over a flat &[LoggedSet]
//!     sets: &[LoggedSet], exercises: &[ExerciseDefinition], now: DateTime<Utc>,
//! ) -> HashMap<MuscleGroup, f64>
//! ```
//!
//! Warmup policy (a deliberate, documented decision where SPEC §5.3.5 is
//! silent):
//! - `best_estimated_1rm` **ignores warmup sets** internally, so PR/history
//!   callers can pass a session's full set list for one exercise safely.
//! - `weekly_muscle_sets` excludes warmup sets (SPEC §3.2: ramp-ups are
//!   "excluded from weekly working volume").
//! - `session_tonnage` / `total_hold_seconds` sum **every set passed in**,
//!   warmups included, exactly as the §5.3.5 formula states. Callers that
//!   want working-set tonnage should pre-filter warmups out.
//!
//! Definitions are resolved by each set's `exercise_id` (the exercise
//! actually performed, swapped-to included). Sets whose exercise is not in
//! the provided catalog contribute 0 to tonnage, hold seconds and weekly
//! volume.

use crate::db::SessionDetail;
use crate::models::{ExerciseDefinition, LoadType, LoggedSet, MuscleGroup};
use crate::recovery::{exercise_lookup, muscle_weight, ALL_MUSCLE_GROUPS};
use chrono::{DateTime, Duration, Utc};
use std::collections::HashMap;

/// Estimated one-rep max via the Epley formula (SPEC §5.3.5):
/// `weight * (1 + reps / 30)`, with `reps == 1` returning `weight` itself.
///
/// Guard: `reps == 0`, a non-positive or non-finite weight estimates to
/// `0.0` — a set with no reps performed carries no 1RM information, and
/// the bare formula would misleadingly return the full weight.
pub fn estimate_1rm(weight_lbs: f64, reps: u32) -> f64 {
    if reps == 0 || !weight_lbs.is_finite() || weight_lbs <= 0.0 {
        return 0.0;
    }
    if reps == 1 {
        return weight_lbs;
    }
    weight_lbs * (1.0 + f64::from(reps) / 30.0)
}

/// Best (maximum) estimated 1RM across the given sets, **ignoring warmup
/// sets**. Pass one exercise's sets (a whole session's list is fine if it
/// holds a single exercise) for a per-exercise PR; the maximum is over
/// estimated 1RM, so a lighter high-rep set can beat a heavier single.
/// Returns `None` when no working set has a positive estimate.
pub fn best_estimated_1rm(sets: &[LoggedSet]) -> Option<f64> {
    sets.iter()
        .filter(|set| !set.is_warmup)
        .map(|set| estimate_1rm(set.weight_lbs, set.reps))
        .filter(|estimate| *estimate > 0.0)
        .reduce(f64::max)
}

fn tonnage_multiplier(load_type: LoadType) -> f64 {
    match load_type {
        // `weight_lbs` is stored per hand, so both dumbbells count.
        LoadType::DumbbellPerHand => 2.0,
        LoadType::SingleDumbbell | LoadType::Bodyweight => 1.0,
        // Tracked separately as hold seconds (see `total_hold_seconds`).
        LoadType::IsometricSeconds => 0.0,
    }
}

/// Session tonnage: `sum(weight_lbs * reps * multiplier)` over every set
/// passed in (SPEC §5.3.5). Isometric sets contribute 0 here; their
/// duration is reported by `total_hold_seconds`. Sets with an unknown
/// exercise, or a non-finite/negative weight, contribute 0. Warmup
/// filtering is the caller's choice — see the module docs.
pub fn session_tonnage(exercises: &[ExerciseDefinition], sets: &[LoggedSet]) -> f64 {
    let by_id = exercise_lookup(exercises);
    sets.iter()
        .map(|set| {
            let Some(exercise) = by_id.get(set.exercise_id.as_str()) else {
                return 0.0;
            };
            if !set.weight_lbs.is_finite() || set.weight_lbs < 0.0 {
                return 0.0;
            }
            set.weight_lbs * f64::from(set.reps) * tonnage_multiplier(exercise.load_type)
        })
        .sum()
}

/// Total isometric hold time in seconds: for `IsometricSeconds` sets the
/// logged `reps` field stores the hold duration in seconds. Sums every
/// set passed in (warmup filtering is the caller's choice, as in
/// `session_tonnage`); unknown exercises contribute 0.
pub fn total_hold_seconds(exercises: &[ExerciseDefinition], sets: &[LoggedSet]) -> u32 {
    let by_id = exercise_lookup(exercises);
    sets.iter().fold(0u32, |total, set| {
        let is_hold = by_id
            .get(set.exercise_id.as_str())
            .is_some_and(|exercise| exercise.load_type == LoadType::IsometricSeconds);
        if is_hold {
            total.saturating_add(set.reps)
        } else {
            total
        }
    })
}

/// Weighted sets per muscle over the rolling 7 days ending at `now`
/// (primary 1.0, secondary 0.5, warmups excluded; SPEC §5.3.5). The
/// window is inclusive, `[now - 7 days, now]`; sets dated after `now`
/// are ignored. The returned map always contains every `MuscleGroup`
/// variant (0.0 when untrained in the window).
pub fn weekly_muscle_sets(
    sessions: &[SessionDetail],
    exercises: &[ExerciseDefinition],
    now: DateTime<Utc>,
) -> HashMap<MuscleGroup, f64> {
    let sets: Vec<&LoggedSet> = sessions
        .iter()
        .flat_map(|detail| detail.sets.iter())
        .collect();
    weekly_muscle_sets_from_set_refs(&sets, exercises, now)
}

/// Weekly weighted sets from a flat set list. See `weekly_muscle_sets`.
pub fn weekly_muscle_sets_from_sets(
    sets: &[LoggedSet],
    exercises: &[ExerciseDefinition],
    now: DateTime<Utc>,
) -> HashMap<MuscleGroup, f64> {
    let refs: Vec<&LoggedSet> = sets.iter().collect();
    weekly_muscle_sets_from_set_refs(&refs, exercises, now)
}

fn weekly_muscle_sets_from_set_refs(
    sets: &[&LoggedSet],
    exercises: &[ExerciseDefinition],
    now: DateTime<Utc>,
) -> HashMap<MuscleGroup, f64> {
    let by_id = exercise_lookup(exercises);
    let window_start = now - Duration::days(7);
    let mut weekly: HashMap<MuscleGroup, f64> = ALL_MUSCLE_GROUPS
        .iter()
        .map(|muscle| (*muscle, 0.0))
        .collect();

    for set in sets {
        if set.is_warmup || set.completed_at < window_start || set.completed_at > now {
            continue;
        }
        let Some(exercise) = by_id.get(set.exercise_id.as_str()) else {
            continue;
        };
        for muscle in ALL_MUSCLE_GROUPS {
            if let Some(weight) = muscle_weight(exercise, muscle) {
                *weekly.entry(muscle).or_insert(0.0) += weight;
            }
        }
    }
    weekly
}
