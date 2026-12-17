//! Double-progression and deload engine (SPEC §5.3.2 and §5.3.4).
//!
//! # History contract
//!
//! `recommend_next_target` takes `history_sets`: the logged sets for the
//! exercise from its most recent previous completed (non-deload) session —
//! e.g. `IronDb::list_sets(previous_session_id)` for that session, either
//! pre-filtered to the exercise or as the session's full set list. The
//! engine defensively keeps only non-warmup sets whose `exercise_id`
//! matches `exercise.id`, so warm-up sets and sets for other exercises
//! (including ones swapped in) never influence the recommendation.
//! "Last weight" is the weight of the final working set (highest
//! `set_number`, latest `completed_at` wins ties); "min reps" is the
//! fewest reps across the working sets.

use crate::dial::{sanitize_increments, snap_to_dial, step_dial};
use crate::models::{
    ExerciseDefinition, LoadType, LoggedSet, NextTargetRecommendation, PlannedExercise,
    UserSettings, WorkoutSession, DIP_BAR_MAX_LOAD_LBS,
};

const FIRST_SESSION_RATIONALE: &str = "First session — establish baseline at RIR 2";
const CEILING_RATIONALE: &str =
    "Max dial reached — use 4-1-1-0 tempo + 2s pause or add 1 set (max 4)";
const BODYWEIGHT_NOT_SET_NOTE: &str =
    "; bodyweight not set — enter your bodyweight in Settings to establish a baseline load";

/// Ramp-up sets for Exercise 1: `[snap(0.40 * target), 10 reps]` and
/// `[snap(0.65 * target), 5 reps]` (SPEC §3.2 / §5.3.2). Snapping follows
/// the dial rules (ties round down, ends clamp), so any target — including
/// non-finite values — yields on-dial warm-up weights.
///
/// Only the first exercise of a session uses these; callers ignore the
/// recommendation's `warmup_sets` for every other exercise.
#[must_use]
pub fn warmup_sets_for(target_weight_lbs: f64, increments: &[f64]) -> Vec<(f64, u16)> {
    vec![
        (snap_to_dial(0.40 * target_weight_lbs, increments), 10),
        (snap_to_dial(0.65 * target_weight_lbs, increments), 5),
    ]
}

fn is_dumbbell(exercise: &ExerciseDefinition) -> bool {
    matches!(
        exercise.load_type,
        LoadType::DumbbellPerHand | LoadType::SingleDumbbell
    )
}

/// Bodyweight load for dip-bar/bodyweight recommendations. An unset
/// (`0.0`, non-finite, or negative) bodyweight is never trusted: the
/// returned weight is `0.0` with `false`, and callers must say the
/// bodyweight is not set instead of silently presenting 0 as a load.
/// A set bodyweight is capped at `DIP_BAR_MAX_LOAD_LBS` (286.6 lbs), so a
/// recommendation can never suggest a total load above the dip-bar limit.
fn bodyweight_load(settings: &UserSettings) -> (f64, bool) {
    let bodyweight = settings.bodyweight_lbs;
    if bodyweight.is_finite() && bodyweight > 0.0 {
        (bodyweight.min(DIP_BAR_MAX_LOAD_LBS), true)
    } else {
        (0.0, false)
    }
}

fn deload_sets(target_sets: u8) -> u8 {
    let reduced = (f64::from(target_sets) * 0.6).floor();
    // Clamped to [0, u8::MAX] on the previous line, so the truncation
    // and sign-loss the cast lints warn about cannot occur.
    #[allow(clippy::cast_possible_truncation, clippy::cast_sign_loss)]
    let reduced = reduced.clamp(0.0, f64::from(u8::MAX)) as u8;
    reduced.max(2)
}

fn capped_reps(reps: u32, rep_max: u16) -> u16 {
    u16::try_from(reps.min(u32::from(rep_max))).unwrap_or(rep_max)
}

/// Aggregates over the previous session's working sets for this exercise.
struct WorkingStats {
    last_weight_lbs: f64,
    min_reps: u32,
    avg_reps: f64,
    avg_rir: f64,
    all_at_rep_max_rir_at_least_1: bool,
}

fn working_stats(
    exercise: &ExerciseDefinition,
    planned: &PlannedExercise,
    history_sets: &[LoggedSet],
) -> Option<WorkingStats> {
    let working: Vec<&LoggedSet> = history_sets
        .iter()
        .filter(|set| !set.is_warmup && set.exercise_id == exercise.id)
        .collect();
    if working.is_empty() {
        return None;
    }
    let last = working
        .iter()
        .max_by_key(|set| (set.set_number, set.completed_at))?;
    let min_reps = working.iter().map(|set| set.reps).min()?;
    // In-memory set count; cannot approach f64's 2^53 exact-integer
    // limit (the Vec itself would be exabytes long first).
    #[allow(clippy::cast_precision_loss)]
    let count = working.len() as f64;
    let avg_reps = working.iter().map(|set| f64::from(set.reps)).sum::<f64>() / count;
    let avg_rir = working.iter().map(|set| f64::from(set.rir)).sum::<f64>() / count;
    let rep_max = u32::from(planned.rep_max);
    let all_at_rep_max_rir_at_least_1 = working
        .iter()
        .all(|set| set.reps >= rep_max && set.rir >= 1);
    Some(WorkingStats {
        last_weight_lbs: last.weight_lbs,
        min_reps,
        avg_reps,
        avg_rir,
        all_at_rep_max_rir_at_least_1,
    })
}

fn build(
    suggested_weight_lbs: f64,
    suggested_reps: u16,
    suggested_sets: u8,
    badge: Option<&str>,
    rationale: String,
    increments: &[f64],
    dumbbell: bool,
) -> NextTargetRecommendation {
    NextTargetRecommendation {
        suggested_weight_lbs,
        suggested_reps,
        suggested_sets,
        badge: badge.map(str::to_string),
        rationale,
        warmup_sets: if dumbbell {
            warmup_sets_for(suggested_weight_lbs, increments)
        } else {
            Vec::new()
        },
        suggested_added_weight_lbs: None,
        advice: String::new(),
        set_targets: Vec::new(),
    }
}

/// Recommend the next target for one exercise (SPEC §5.3.2, branches in
/// SPEC order: no-history starter, deload, dumbbell progression,
/// bodyweight/isometric progression).
///
/// `planned.exercise_id` is expected to equal `exercise.id`; history is
/// matched against `exercise.id`. Isometric exercises read `rep_min` /
/// `rep_max` as seconds (`planned.rep_max` is the seconds ceiling for
/// the HOLD comparison, while a levelled-up hold adds 5 seconds).
#[must_use]
pub fn recommend_next_target(
    exercise: &ExerciseDefinition,
    planned: &PlannedExercise,
    history_sets: &[LoggedSet],
    is_deload: bool,
    settings: &UserSettings,
) -> NextTargetRecommendation {
    let increments = &settings.dial_increments_lbs;
    let dumbbell = is_dumbbell(exercise);
    let stats = working_stats(exercise, planned, history_sets);

    // No-history branch: conservative starter (or bodyweight), at rep_min.
    let Some(stats) = stats else {
        if dumbbell {
            // Explicit compound classification on the exercise (seeded in
            // seed.rs): 15 lbs for compounds, 10 lbs for isolations.
            let starter = if exercise.is_compound { 15.0 } else { 10.0 };
            return build(
                snap_to_dial(starter, increments),
                planned.rep_min,
                planned.target_sets,
                None,
                FIRST_SESSION_RATIONALE.to_string(),
                increments,
                true,
            );
        }
        let (weight, bodyweight_set) = bodyweight_load(settings);
        let rationale = if bodyweight_set {
            FIRST_SESSION_RATIONALE.to_string()
        } else {
            format!("{FIRST_SESSION_RATIONALE}{BODYWEIGHT_NOT_SET_NOTE}")
        };
        return build(
            weight,
            planned.rep_min,
            planned.target_sets,
            None,
            rationale,
            increments,
            false,
        );
    };

    // Deload branch (requires a previous working weight to step down from;
    // with no history the starter branch above already returned).
    if is_deload {
        let (weight, rationale) = if dumbbell {
            (
                step_dial(stats.last_weight_lbs, -2, increments),
                "Deload — dropped two dial notches and reduced sets by 40% (minimum 2 sets)."
                    .to_string(),
            )
        } else {
            let (weight, bodyweight_set) = bodyweight_load(settings);
            let mut rationale =
                "Deload — reduced sets by 40% (minimum 2 sets); bodyweight load unchanged."
                    .to_string();
            if !bodyweight_set {
                rationale.push_str(BODYWEIGHT_NOT_SET_NOTE);
            }
            (weight, rationale)
        };
        return build(
            weight,
            planned.rep_min,
            deload_sets(planned.target_sets),
            Some("DELOAD"),
            rationale,
            increments,
            dumbbell,
        );
    }

    if dumbbell {
        return dumbbell_recommendation(planned, &stats, increments);
    }
    bodyweight_recommendation(exercise, planned, &stats, settings, increments)
}

fn dumbbell_recommendation(
    planned: &PlannedExercise,
    stats: &WorkingStats,
    increments: &[f64],
) -> NextTargetRecommendation {
    let snapped_last = snap_to_dial(stats.last_weight_lbs, increments);
    let dial_max = sanitize_increments(increments.to_vec())
        .into_iter()
        .last()
        .unwrap_or(snapped_last);

    if stats.all_at_rep_max_rir_at_least_1 {
        if snapped_last < dial_max {
            return build(
                step_dial(stats.last_weight_lbs, 1, increments),
                planned.rep_min,
                planned.target_sets,
                Some("LEVEL UP DIAL"),
                format!(
                    "All working sets hit rep_max {} reps at RIR >= 1 — level up one dial notch.",
                    planned.rep_max
                ),
                increments,
                true,
            );
        }
        return build(
            snapped_last,
            planned.rep_min,
            planned.target_sets,
            Some("CEILING TEMPO"),
            CEILING_RATIONALE.to_string(),
            increments,
            true,
        );
    }

    if stats.avg_rir == 0.0 && stats.avg_reps < f64::from(planned.rep_min) {
        return build(
            snapped_last,
            capped_reps(stats.min_reps, planned.rep_max),
            planned.target_sets,
            Some("HOLD & RECOVER"),
            "Average RIR 0 and reps below rep_min — hold weight and reps to recover.".to_string(),
            increments,
            true,
        );
    }

    build(
        snapped_last,
        capped_reps(stats.min_reps.saturating_add(1), planned.rep_max),
        planned.target_sets,
        None,
        "Add 1 rep to the weakest set at the same weight.".to_string(),
        increments,
        true,
    )
}

fn bodyweight_recommendation(
    exercise: &ExerciseDefinition,
    planned: &PlannedExercise,
    stats: &WorkingStats,
    settings: &UserSettings,
    increments: &[f64],
) -> NextTargetRecommendation {
    let (weight, bodyweight_set) = bodyweight_load(settings);
    let note = if bodyweight_set {
        ""
    } else {
        BODYWEIGHT_NOT_SET_NOTE
    };
    let isometric = exercise.load_type == LoadType::IsometricSeconds;

    let (reps, sets, badge, rationale) = if stats.all_at_rep_max_rir_at_least_1 {
        if isometric {
            // Holds progress by duration: +5s on the weakest hold.
            let reps = u16::try_from(stats.min_reps.saturating_add(5)).unwrap_or(u16::MAX);
            (
                reps,
                planned.target_sets,
                None,
                format!(
                    "All holds reached the seconds ceiling at RIR >= 1 — add 5s or slow the tempo to 4-1-1-0{note}."
                ),
            )
        } else {
            // Adding a set keeps the earned rep_max reps on every set —
            // resetting to rep_min would regress total volume (3x12 -> 4x8).
            (
                planned.rep_max,
                planned.target_sets.saturating_add(1).min(4),
                None,
                format!(
                    "All working sets hit rep_max at RIR >= 1 — add 1 set (max 4) or slow the tempo to 4-1-1-0{note}."
                ),
            )
        }
    } else if stats.avg_rir == 0.0 && stats.avg_reps < f64::from(planned.rep_min) {
        (
            capped_reps(stats.min_reps, planned.rep_max),
            planned.target_sets,
            Some("HOLD & RECOVER"),
            format!("Average RIR 0 and reps below rep_min — hold reps to recover{note}."),
        )
    } else {
        (
            capped_reps(stats.min_reps.saturating_add(1), planned.rep_max),
            planned.target_sets,
            None,
            format!("Add 1 rep to the weakest set{note}."),
        )
    };

    build(weight, reps, sets, badge, rationale, increments, false)
}

/// Deload auto-trigger (SPEC §5.3.4).
///
/// Returns `true` when the current week (the highest `week_number` among
/// `sessions`) is a multiple of `settings.deload_frequency_weeks`, or when
/// the most recent completed non-deload session and the most recent prior
/// completed non-deload session of the same template both have
/// `perceived_fatigue >= 4` with no progress between them. Deload sessions
/// are skipped when selecting that pair (their reduced volume would fake
/// a stall or mask one), but the pair only counts if the latest non-deload
/// session is newer than the most recent completed deload session —
/// otherwise a completed deload would leave its pre-deload stalled pair in
/// place and re-trigger every week until a new non-deload session lands.
/// Sessions of other templates are not compared
/// (different workouts have incomparable volumes). A session carries no
/// per-set data, so its `total_volume_lbs` is the progress signal: the
/// latest session's volume must not exceed the prior same-template one's.
/// Input order does not matter; a zero deload frequency disables the week
/// branch instead of dividing by zero.
#[must_use]
pub fn should_suggest_deload(sessions: &[WorkoutSession], settings: &UserSettings) -> bool {
    let frequency = u32::from(settings.deload_frequency_weeks);
    if frequency > 0 {
        if let Some(current_week) = sessions.iter().map(|s| s.week_number).max() {
            if current_week > 0 && current_week % frequency == 0 {
                return true;
            }
        }
    }

    let mut completed: Vec<&WorkoutSession> = sessions
        .iter()
        .filter(|session| session.ended_at.is_some() && !session.is_deload)
        .collect();
    completed.sort_by(|a, b| {
        b.started_at
            .cmp(&a.started_at)
            .then_with(|| b.week_number.cmp(&a.week_number))
            .then_with(|| a.id.cmp(&b.id))
    });
    let fatigued = |session: &WorkoutSession| {
        session
            .perceived_fatigue
            .is_some_and(|fatigue| fatigue >= 4)
    };
    if let Some(latest) = completed.first() {
        // A deload completed at or after the latest non-deload session
        // already answered this stall: do not re-suggest via fatigue.
        let deload_completed_after_latest = sessions
            .iter()
            .filter(|session| session.ended_at.is_some() && session.is_deload)
            .map(|session| session.started_at)
            .max()
            .is_some_and(|deload_started_at| latest.started_at <= deload_started_at);
        if !deload_completed_after_latest {
            if let Some(previous) = completed
                .iter()
                .skip(1)
                .find(|session| session.template_id == latest.template_id)
            {
                if fatigued(latest)
                    && fatigued(previous)
                    && latest.total_volume_lbs <= previous.total_volume_lbs
                {
                    return true;
                }
            }
        }
    }
    false
}
