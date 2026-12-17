//! Muscle recovery calculator (SPEC §5.3.3).
//!
//! # Contract for bridge callers (Task 7)
//!
//! ```text
//! compute_muscle_recovery(
//!     sessions: &[SessionDetail],          // IronDb list_sessions + list_sets per session
//!     exercises: &[ExerciseDefinition],    // IronDb::list_exercises() / seed::all_exercises()
//!     now: DateTime<Utc>,
//! ) -> HashMap<MuscleGroup, RecoveryZone>  // always one entry per MuscleGroup variant
//! ```
//!
//! `compute_muscle_recovery_from_sets` is the same computation over a flat
//! `&[LoggedSet]` for callers that already hold a set list.
//!
//! Semantics (exactly SPEC §5.3.3):
//! - Only non-warmup sets completed in the past 72 hours are scanned; the
//!   window is inclusive, `[now - 72h, now]`. Sets dated after `now` are
//!   ignored.
//! - Per muscle, sets are walked newest -> oldest accumulating weights
//!   (1.0 when the muscle is primary for the set's exercise, 0.5 when
//!   secondary). The first set at which the cumulative weight reaches at
//!   least 1.0 is the most recent qualifying stimulus, and that set's
//!   `completed_at` is the stimulus time. If the cumulative weight never
//!   reaches 1.0 inside the window there is no qualifying stimulus.
//! - Zones from the stimulus time: `< 24h` Fatigued, `24h..<48h`
//!   Recovering, `>= 48h` or no qualifying stimulus Ready.
//! - The exercise definition is resolved by the set's `exercise_id` — the
//!   exercise actually performed. A swapped set therefore trains the
//!   swapped-to exercise's muscles, not the planned one's
//!   (`swapped_from_id` is informational only here).
//! - Sets whose `exercise_id` is not in `exercises` contribute nothing.

use crate::db::SessionDetail;
use crate::models::{ExerciseDefinition, LoggedSet, MuscleGroup, RecoveryZone, SetType};
use chrono::{DateTime, Duration, Utc};
use std::collections::HashMap;

/// Every `MuscleGroup` variant, in declaration order. Recovery and
/// weekly-volume results always contain an entry for each of these.
pub const ALL_MUSCLE_GROUPS: [MuscleGroup; 17] = [
    MuscleGroup::ChestUpper,
    MuscleGroup::ChestMid,
    MuscleGroup::ChestLower,
    MuscleGroup::Lats,
    MuscleGroup::UpperBack,
    MuscleGroup::Traps,
    MuscleGroup::FrontDelts,
    MuscleGroup::SideDelts,
    MuscleGroup::RearDelts,
    MuscleGroup::Biceps,
    MuscleGroup::Triceps,
    MuscleGroup::Forearms,
    MuscleGroup::Core,
    MuscleGroup::Calves,
    MuscleGroup::Glutes,
    MuscleGroup::Hamstrings,
    MuscleGroup::Quads,
];

/// Primary sets weigh 1.0, secondary sets 0.5 (SPEC §5.3.3). A muscle
/// listed as both primary and secondary weighs as primary.
pub(crate) fn muscle_weight(exercise: &ExerciseDefinition, muscle: MuscleGroup) -> Option<f64> {
    if exercise.primary_muscles.contains(&muscle) {
        Some(1.0)
    } else if exercise.secondary_muscles.contains(&muscle) {
        Some(0.5)
    } else {
        None
    }
}

/// Index the catalog by exercise id. Duplicate ids (not expected from the
/// seed/DB) resolve to the last definition seen.
pub(crate) fn exercise_lookup(
    exercises: &[ExerciseDefinition],
) -> HashMap<&str, &ExerciseDefinition> {
    exercises.iter().map(|ex| (ex.id.as_str(), ex)).collect()
}

fn zone_for_stimulus(stimulus_at: Option<DateTime<Utc>>, now: DateTime<Utc>) -> RecoveryZone {
    let Some(stimulus_at) = stimulus_at else {
        return RecoveryZone::Ready;
    };
    let elapsed = now.signed_duration_since(stimulus_at);
    if elapsed < Duration::hours(24) {
        RecoveryZone::Fatigued
    } else if elapsed < Duration::hours(48) {
        RecoveryZone::Recovering
    } else {
        RecoveryZone::Ready
    }
}

/// Muscle recovery from grouped session details, as loaded from `IronDb`
/// (`list_sessions` + `list_sets` per session). See module docs.
#[must_use]
pub fn compute_muscle_recovery(
    sessions: &[SessionDetail],
    exercises: &[ExerciseDefinition],
    now: DateTime<Utc>,
) -> HashMap<MuscleGroup, RecoveryZone> {
    let sets: Vec<&LoggedSet> = sessions
        .iter()
        .flat_map(|detail| detail.sets.iter())
        .collect();
    compute_muscle_recovery_from_set_refs(&sets, exercises, now)
}

/// Muscle recovery from a flat set list. See module docs.
#[must_use]
pub fn compute_muscle_recovery_from_sets(
    sets: &[LoggedSet],
    exercises: &[ExerciseDefinition],
    now: DateTime<Utc>,
) -> HashMap<MuscleGroup, RecoveryZone> {
    let refs: Vec<&LoggedSet> = sets.iter().collect();
    compute_muscle_recovery_from_set_refs(&refs, exercises, now)
}

fn compute_muscle_recovery_from_set_refs(
    sets: &[&LoggedSet],
    exercises: &[ExerciseDefinition],
    now: DateTime<Utc>,
) -> HashMap<MuscleGroup, RecoveryZone> {
    let by_id = exercise_lookup(exercises);
    let window_start = now - Duration::hours(72);

    // Non-warmup sets inside the inclusive 72h scan window, newest first.
    // The id tie-break only makes equal timestamps deterministic; it
    // cannot change the stimulus time.
    let mut eligible: Vec<&LoggedSet> = sets
        .iter()
        .copied()
        .filter(|set| {
            !set.is_warmup
                && set.set_type != SetType::Warmup
                && set.completed_at >= window_start
                && set.completed_at <= now
        })
        .collect();
    eligible.sort_by(|a, b| {
        b.completed_at
            .cmp(&a.completed_at)
            .then_with(|| a.id.cmp(&b.id))
    });

    let mut zones = HashMap::with_capacity(ALL_MUSCLE_GROUPS.len());
    for muscle in ALL_MUSCLE_GROUPS {
        let mut cumulative = 0.0;
        let mut stimulus_at = None;
        for set in &eligible {
            let Some(exercise) = by_id.get(set.exercise_id.as_str()) else {
                continue;
            };
            let Some(weight) = muscle_weight(exercise, muscle) else {
                continue;
            };
            cumulative += weight;
            if cumulative >= 1.0 {
                stimulus_at = Some(set.completed_at);
                break;
            }
        }
        zones.insert(muscle, zone_for_stimulus(stimulus_at, now));
    }
    zones
}
