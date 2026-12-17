//! 1RM, tonnage and weekly-volume analytics (SPEC §5.3.5).
//!
//! # Contract for bridge callers (Task 7)
//!
//! ```text
//! estimate_1rm(weight_lbs: f64, reps: u32) -> f64
//! best_estimated_1rm(exercises: &[ExerciseDefinition], sets: &[LoggedSet]) -> Option<f64>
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
//! Warmup policy: **every** analytics helper excludes warmup sets
//! internally (`is_warmup == true`), matching recovery/progression and
//! SPEC §3.2 ("excluded from weekly working volume"). Bridge callers can
//! therefore pass a session's full set list safely — no pre-filtering.
//!
//! Definitions are resolved by each set's `exercise_id` (the exercise
//! actually performed, swapped-to included). Sets whose exercise is not
//! in the provided catalog contribute nothing to any result here.
//! `best_estimated_1rm` additionally skips `IsometricSeconds` sets: for
//! those, `reps` stores hold seconds, so an Epley estimate would be
//! garbage (e.g. a 180 lb / 40 s hold would read as ~420 lb).

use crate::db::SessionDetail;
use crate::models::{ExerciseDefinition, LoadType, LoggedSet, MuscleGroup, SetType};
use crate::recovery::{exercise_lookup, muscle_weight, ALL_MUSCLE_GROUPS};
use chrono::{DateTime, Duration, Utc};
use std::collections::HashMap;

/// Estimated one-rep max via the Epley formula (SPEC §5.3.5):
/// `weight * (1 + reps / 30)`, with `reps == 1` returning `weight` itself.
///
/// Guard: `reps == 0`, a non-positive or non-finite weight estimates to
/// `0.0` — a set with no reps performed carries no 1RM information, and
/// the bare formula would misleadingly return the full weight.
#[must_use]
pub fn estimate_1rm(weight_lbs: f64, reps: u32) -> f64 {
    if reps == 0 || !weight_lbs.is_finite() || weight_lbs <= 0.0 {
        return 0.0;
    }
    if reps == 1 {
        return weight_lbs;
    }
    weight_lbs * (1.0 + f64::from(reps) / 30.0)
}

fn is_warmup_set(set: &LoggedSet) -> bool {
    set.is_warmup || set.set_type == SetType::Warmup
}

/// Best (maximum) estimated 1RM across the given sets, **ignoring warmup
/// sets, `IsometricSeconds` sets (whose `reps` field stores seconds, not
/// repetitions), and sets whose exercise is not in `exercises`**. Pass
/// one exercise's sets (a whole session's list is fine if it holds a
/// single exercise) for a per-exercise PR; the maximum is over estimated
/// 1RM, so a lighter high-rep set can beat a heavier single. Returns
/// `None` when no qualifying working set has a positive estimate.
pub fn best_estimated_1rm(exercises: &[ExerciseDefinition], sets: &[LoggedSet]) -> Option<f64> {
    let by_id = exercise_lookup(exercises);
    sets.iter()
        .filter(|set| !is_warmup_set(set))
        .filter_map(|set| {
            let exercise = by_id.get(set.exercise_id.as_str())?;
            if exercise.load_type == LoadType::IsometricSeconds {
                return None;
            }
            Some(set.effective_segments())
        })
        .flatten()
        .filter(|seg| seg.weight_lbs.is_finite() && seg.weight_lbs > 0.0 && seg.reps > 0)
        .map(|seg| estimate_1rm(seg.weight_lbs, seg.reps))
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

/// Session tonnage: `sum(weight_lbs * reps * multiplier)` over the
/// **working (non-warmup)** sets (SPEC §5.3.5). Isometric sets contribute
/// 0 here; their duration is reported by `total_hold_seconds`. Warmup
/// sets, sets with an unknown exercise, and sets with a
/// non-finite/negative weight contribute 0.
#[must_use]
pub fn session_tonnage(exercises: &[ExerciseDefinition], sets: &[LoggedSet]) -> f64 {
    let by_id = exercise_lookup(exercises);
    sets.iter()
        .filter(|set| !is_warmup_set(set))
        .map(|set| {
            let Some(exercise) = by_id.get(set.exercise_id.as_str()) else {
                return 0.0;
            };
            let multiplier = tonnage_multiplier(exercise.load_type);
            set.effective_segments()
                .into_iter()
                .filter(|seg| seg.weight_lbs.is_finite() && seg.weight_lbs >= 0.0)
                .map(|seg| seg.weight_lbs * f64::from(seg.reps) * multiplier)
                .sum::<f64>()
        })
        .sum()
}

/// Total isometric hold time in seconds: for `IsometricSeconds` sets the
/// logged `reps` field stores the hold duration in seconds. Sums the
/// working (non-warmup) isometric sets; warmup sets and unknown
/// exercises contribute 0.
#[must_use]
pub fn total_hold_seconds(exercises: &[ExerciseDefinition], sets: &[LoggedSet]) -> u32 {
    let by_id = exercise_lookup(exercises);
    sets.iter().fold(0u32, |total, set| {
        let is_hold = !is_warmup_set(set)
            && by_id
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
#[must_use]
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
#[must_use]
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
        if is_warmup_set(set) || set.completed_at < window_start || set.completed_at > now {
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
