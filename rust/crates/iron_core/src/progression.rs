//! Adaptive double-progression, mid-workout adaptation, and full-rotation deload engine.

use std::collections::HashMap;

use chrono::{DateTime, Utc};

use crate::dial::{sanitize_increments, snap_to_dial, step_dial};
use crate::models::{
    ExerciseDefinition, LoadType, LoggedSet, NextSetAdjustment, NextTargetRecommendation,
    PlannedExercise, SetTarget, SetType, SplitMode, UserSettings, WorkoutSession,
    DIP_BAR_MAX_LOAD_LBS,
};

const FIRST_SESSION_RATIONALE: &str = "First session — establish baseline at RIR 2";
const CEILING_RATIONALE: &str =
    "Max dial reached — use 4-1-1-0 tempo + 2s pause or add 1 set (max 4)";
const BODYWEIGHT_NOT_SET_NOTE: &str =
    "; bodyweight not set — enter your bodyweight in Settings to establish a baseline load";

/// Training-week and deload-rotation state derived from completed sessions.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrainingWeekState {
    pub current_week: u32,
    pub is_deload_cycle_active: bool,
    pub deload_sessions_completed_in_cycle: u32,
    pub rotation_length: u32,
}

/// Ramp-up sets for Exercise 1: `[snap(0.40 * target), 10 reps]` and
/// `[snap(0.65 * target), 5 reps]` (SPEC §3.2 / §5.3.2).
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
    #[allow(clippy::cast_possible_truncation, clippy::cast_sign_loss)]
    let reduced = reduced.clamp(0.0, f64::from(u8::MAX)) as u8;
    reduced.max(2)
}

fn capped_reps(reps: u32, rep_max: u16) -> u16 {
    u16::try_from(reps.min(u32::from(rep_max))).unwrap_or(rep_max)
}

fn top_weight_of(set: &LoggedSet) -> f64 {
    let segs = set.effective_segments();
    segs.first().map_or(set.weight_lbs, |s| s.weight_lbs)
}

/// Auto-tags `SetType::DropSet` when a non-warmup set's top weight is strictly
/// below the session's established working weight for the same exercise.
pub fn auto_classify_set(set: &mut LoggedSet, prior_working_sets: &[LoggedSet]) {
    if set.is_warmup || set.set_type == SetType::Warmup {
        return;
    }
    let prior_weights: Vec<f64> = prior_working_sets
        .iter()
        .filter(|s| !s.is_warmup && s.set_type == SetType::Working && s.exercise_id == set.exercise_id)
        .map(top_weight_of)
        .collect();
    if let Some(established) = modal_weight(&prior_weights) {
        if top_weight_of(set) + 1e-6 < established {
            set.set_type = SetType::DropSet;
        }
    }
}

fn modal_weight(weights: &[f64]) -> Option<f64> {
    if weights.is_empty() {
        return None;
    }
    let mut counts: HashMap<i64, (usize, f64)> = HashMap::new();
    for &w in weights {
        #[allow(clippy::cast_possible_truncation)]
        let key = (w * 100.0).round() as i64;
        counts
            .entry(key)
            .and_modify(|(c, _)| *c += 1)
            .or_insert((1, w));
    }
    counts
        .into_values()
        .max_by(|(c1, w1), (c2, w2)| c1.cmp(c2).then_with(|| w1.total_cmp(w2)))
        .map(|(_, w)| w)
}

struct EvaluatedSet {
    top_weight_lbs: f64,
    added_weight_lbs: Option<f64>,
    top_prefix_reps: u32,
    has_breaks: bool,
    rir: u8,
    rest_before_sec: Option<u32>,
    completed_at: DateTime<Utc>,
}

struct SessionWorkingStats {
    sets: Vec<EvaluatedSet>,
    working_weight_lbs: f64,
    added_weight_lbs: Option<f64>,
    min_reps: u32,
    avg_reps: f64,
    avg_rir: f64,
    avg_rest_sec: Option<f64>,
    rep_dropoff_pct: f64,
    any_breaks: bool,
    all_at_rep_max_rir_at_least_1: bool,
    latest_completed_at: DateTime<Utc>,
}

fn extract_session_working_stats(
    exercise: &ExerciseDefinition,
    planned: &PlannedExercise,
    session_sets: &[LoggedSet],
) -> Option<SessionWorkingStats> {
    let mut working: Vec<&LoggedSet> = session_sets
        .iter()
        .filter(|s| {
            !s.is_warmup
                && s.set_type == SetType::Working
                && s.exercise_id == exercise.id
        })
        .collect();
    if working.is_empty() {
        return None;
    }
    working.sort_by_key(|s| (s.set_number, s.completed_at));

    let evaluated: Vec<EvaluatedSet> = working
        .iter()
        .map(|s| {
            let segs = s.effective_segments();
            let top_w = segs.first().map_or(s.weight_lbs, |seg| seg.weight_lbs);
            let top_prefix_reps: u32 = segs
                .iter()
                .take_while(|seg| (seg.weight_lbs - top_w).abs() < 1e-6)
                .map(|seg| seg.reps)
                .sum();
            let added = segs
                .first()
                .and_then(|seg| seg.added_weight_lbs)
                .or(s.added_weight_lbs);
            EvaluatedSet {
                top_weight_lbs: top_w,
                added_weight_lbs: added,
                top_prefix_reps,
                has_breaks: segs.len() > 1,
                rir: s.rir,
                rest_before_sec: s.rest_before_sec,
                completed_at: s.completed_at,
            }
        })
        .collect();

    let weights: Vec<f64> = evaluated.iter().map(|e| e.top_weight_lbs).collect();
    let working_weight_lbs = modal_weight(&weights)?;
    let added_weight_lbs = evaluated.iter().find_map(|e| e.added_weight_lbs);
    let min_reps = evaluated.iter().map(|e| e.top_prefix_reps).min()?;

    #[allow(clippy::cast_precision_loss)]
    let count = evaluated.len() as f64;
    let avg_reps = evaluated
        .iter()
        .map(|e| f64::from(e.top_prefix_reps))
        .sum::<f64>()
        / count;
    let avg_rir = evaluated.iter().map(|e| f64::from(e.rir)).sum::<f64>() / count;

    let rest_values: Vec<f64> = evaluated
        .iter()
        .filter_map(|e| e.rest_before_sec.map(f64::from))
        .collect();
    let avg_rest_sec = if rest_values.is_empty() {
        None
    } else {
        #[allow(clippy::cast_precision_loss)]
        Some(rest_values.iter().sum::<f64>() / rest_values.len() as f64)
    };

    let first_reps = evaluated.first().map_or(0, |e| e.top_prefix_reps);
    let last_reps = evaluated.last().map_or(0, |e| e.top_prefix_reps);
    let rep_dropoff_pct = if first_reps > 0 && last_reps < first_reps {
        f64::from(first_reps - last_reps) / f64::from(first_reps)
    } else {
        0.0
    };

    let any_breaks = evaluated.iter().any(|e| e.has_breaks);
    let rep_max = u32::from(planned.rep_max);
    let all_at_rep_max_rir_at_least_1 = evaluated.len() >= usize::from(planned.target_sets)
        && evaluated
            .iter()
            .all(|e| e.top_prefix_reps >= rep_max && e.rir >= 1);
    let latest_completed_at = evaluated.iter().map(|e| e.completed_at).max()?;

    Some(SessionWorkingStats {
        sets: evaluated,
        working_weight_lbs,
        added_weight_lbs,
        min_reps,
        avg_reps,
        avg_rir,
        avg_rest_sec,
        rep_dropoff_pct,
        any_breaks,
        all_at_rep_max_rir_at_least_1,
        latest_completed_at,
    })
}

#[allow(clippy::too_many_arguments)]
fn build_set_targets(
    count: u8,
    weight_lbs: f64,
    added_weight_lbs: Option<f64>,
    rep_min: u16,
    rep_max: u16,
    per_set_reps: &[u16],
    planned: &PlannedExercise,
    tempo: &str,
) -> Vec<SetTarget> {
    (0..count)
        .map(|i| {
            let target_reps = per_set_reps
                .get(usize::from(i))
                .copied()
                .unwrap_or(rep_min)
                .clamp(rep_min, rep_max);
            SetTarget {
                set_number: i + 1,
                weight_lbs,
                added_weight_lbs,
                rep_min,
                rep_max,
                target_reps,
                target_rir: planned.target_rir,
                rest_seconds: u32::from(planned.rest_seconds),
                tempo: tempo.to_string(),
            }
        })
        .collect()
}

#[allow(clippy::too_many_arguments)]
fn build_recommendation(
    suggested_weight_lbs: f64,
    suggested_added_weight_lbs: Option<f64>,
    suggested_reps: u16,
    suggested_sets: u8,
    badge: Option<&str>,
    rationale: String,
    advice: String,
    set_targets: Vec<SetTarget>,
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
        suggested_added_weight_lbs,
        advice,
        set_targets,
    }
}

fn consecutive_qualifying_sessions(
    all_stats: &[SessionWorkingStats],
    target_weight: f64,
) -> usize {
    all_stats
        .iter()
        .take_while(|s| {
            s.all_at_rep_max_rir_at_least_1
                && !s.any_breaks
                && (s.working_weight_lbs - target_weight).abs() < 1e-6
        })
        .count()
}

/// Recommend the next target for one exercise using multi-session history and `now`.
#[must_use]
#[allow(clippy::too_many_lines)]
pub fn recommend_next_target(
    exercise: &ExerciseDefinition,
    planned: &PlannedExercise,
    history_sessions: &[Vec<LoggedSet>],
    is_deload: bool,
    settings: &UserSettings,
    now: DateTime<Utc>,
) -> NextTargetRecommendation {
    let increments = &settings.dial_increments_lbs;
    let dumbbell = is_dumbbell(exercise);

    let all_stats: Vec<SessionWorkingStats> = history_sessions
        .iter()
        .filter_map(|sess| extract_session_working_stats(exercise, planned, sess))
        .collect();

    let Some(stats) = all_stats.first() else {
        if dumbbell {
            let starter = if exercise.is_compound { 15.0 } else { 10.0 };
            let w = snap_to_dial(starter, increments);
            let reps = vec![planned.rep_min; usize::from(planned.target_sets)];
            let targets = build_set_targets(
                planned.target_sets,
                w,
                None,
                planned.rep_min,
                planned.rep_max,
                &reps,
                planned,
                &exercise.tempo,
            );
            return build_recommendation(
                w,
                None,
                planned.rep_min,
                planned.target_sets,
                None,
                FIRST_SESSION_RATIONALE.to_string(),
                String::new(),
                targets,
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
        let reps = vec![planned.rep_min; usize::from(planned.target_sets)];
        let targets = build_set_targets(
            planned.target_sets,
            weight,
            None,
            planned.rep_min,
            planned.rep_max,
            &reps,
            planned,
            &exercise.tempo,
        );
        return build_recommendation(
            weight,
            None,
            planned.rep_min,
            planned.target_sets,
            None,
            rationale,
            String::new(),
            targets,
            increments,
            false,
        );
    };

    if is_deload {
        let sets = deload_sets(planned.target_sets);
        let (weight, rationale) = if dumbbell {
            (
                step_dial(stats.working_weight_lbs, -2, increments),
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
        let reps = vec![planned.rep_min; usize::from(sets)];
        let targets = build_set_targets(
            sets,
            weight,
            stats.added_weight_lbs,
            planned.rep_min,
            planned.rep_max,
            &reps,
            planned,
            &exercise.tempo,
        );
        return build_recommendation(
            weight,
            stats.added_weight_lbs,
            planned.rep_min,
            sets,
            Some("DELOAD"),
            rationale,
            "Deload session — focus on crisp technique and recovery.".to_string(),
            targets,
            increments,
            dumbbell,
        );
    }

    // Detraining guard: > 14 days since last session for this exercise.
    let days_since_last = (now - stats.latest_completed_at).num_days();
    if days_since_last > 14 {
        if dumbbell {
            let w = step_dial(stats.working_weight_lbs, -1, increments);
            let reps = vec![planned.rep_min; usize::from(planned.target_sets)];
            let targets = build_set_targets(
                planned.target_sets,
                w,
                None,
                planned.rep_min,
                planned.rep_max,
                &reps,
                planned,
                &exercise.tempo,
            );
            let advice = format!(
                "Over {days_since_last} days since last session — stepped down 1 dial notch to {w} lb to ease back in."
            );
            return build_recommendation(
                w,
                None,
                planned.rep_min,
                planned.target_sets,
                None,
                advice.clone(),
                advice,
                targets,
                increments,
                true,
            );
        }
        let (weight, _) = bodyweight_load(settings);
        let sets = planned.target_sets.saturating_sub(1).max(2);
        let reps = vec![planned.rep_min; usize::from(sets)];
        let targets = build_set_targets(
            sets,
            weight,
            stats.added_weight_lbs,
            planned.rep_min,
            planned.rep_max,
            &reps,
            planned,
            &exercise.tempo,
        );
        let advice = format!(
            "Over {days_since_last} days since last session — reduced to {sets} sets to ease back in."
        );
        return build_recommendation(
            weight,
            stats.added_weight_lbs,
            planned.rep_min,
            sets,
            None,
            advice.clone(),
            advice,
            targets,
            increments,
            false,
        );
    }

    if dumbbell {
        return dumbbell_recommendation(exercise, planned, &all_stats, increments);
    }
    bodyweight_recommendation(exercise, planned, stats, settings, increments)
}

#[allow(clippy::too_many_lines)]
fn dumbbell_recommendation(
    exercise: &ExerciseDefinition,
    planned: &PlannedExercise,
    all_stats: &[SessionWorkingStats],
    increments: &[f64],
) -> NextTargetRecommendation {
    let stats = &all_stats[0];
    let snapped_last = snap_to_dial(stats.working_weight_lbs, increments);
    let dial_max = sanitize_increments(increments.to_vec())
        .into_iter()
        .last()
        .unwrap_or(snapped_last);

    let long_rest = stats
        .avg_rest_sec
        .is_some_and(|r| r > f64::from(planned.rest_seconds) * 1.5);
    let short_rest = stats
        .avg_rest_sec
        .is_some_and(|r| r < f64::from(planned.rest_seconds) * 0.7);

    if stats.all_at_rep_max_rir_at_least_1 {
        if stats.any_breaks {
            let advice = format!(
                "Keep {snapped_last} lb — aim for {} unbroken reps without mid-set breaks.",
                planned.rep_max
            );
            let reps = vec![planned.rep_max; usize::from(planned.target_sets)];
            let targets = build_set_targets(
                planned.target_sets,
                snapped_last,
                None,
                planned.rep_min,
                planned.rep_max,
                &reps,
                planned,
                &exercise.tempo,
            );
            return build_recommendation(
                snapped_last,
                None,
                planned.rep_max,
                planned.target_sets,
                None,
                advice.clone(),
                advice,
                targets,
                increments,
                true,
            );
        }

        if long_rest {
            let advice = format!(
                "Hit {} reps, but rest ran long — hold {snapped_last} lb and keep rest near {}s.",
                planned.rep_max, planned.rest_seconds
            );
            let reps = vec![planned.rep_max; usize::from(planned.target_sets)];
            let targets = build_set_targets(
                planned.target_sets,
                snapped_last,
                None,
                planned.rep_min,
                planned.rep_max,
                &reps,
                planned,
                &exercise.tempo,
            );
            return build_recommendation(
                snapped_last,
                None,
                planned.rep_max,
                planned.target_sets,
                None,
                advice.clone(),
                advice,
                targets,
                increments,
                true,
            );
        }

        if snapped_last < dial_max {
            let next_w = step_dial(stats.working_weight_lbs, 1, increments);
            let jump_pct = (next_w - snapped_last) / snapped_last.max(1.0);
            let is_large_or_iso = jump_pct >= 0.20 || !exercise.is_compound;
            let consecutive = consecutive_qualifying_sessions(all_stats, snapped_last);

            if is_large_or_iso && stats.avg_rir < 2.0 && consecutive < 2 {
                let advice = format!(
                    "Solid {} reps — hit RIR 2+ or 1 more qualifying session before jumping to {next_w} lb.",
                    planned.rep_max
                );
                let reps = vec![planned.rep_max; usize::from(planned.target_sets)];
                let targets = build_set_targets(
                    planned.target_sets,
                    snapped_last,
                    None,
                    planned.rep_min,
                    planned.rep_max,
                    &reps,
                    planned,
                    &exercise.tempo,
                );
                return build_recommendation(
                    snapped_last,
                    None,
                    planned.rep_max,
                    planned.target_sets,
                    None,
                    advice.clone(),
                    advice,
                    targets,
                    increments,
                    true,
                );
            }

            let reps = vec![planned.rep_min; usize::from(planned.target_sets)];
            let targets = build_set_targets(
                planned.target_sets,
                next_w,
                None,
                planned.rep_min,
                planned.rep_max,
                &reps,
                planned,
                &exercise.tempo,
            );
            let rationale = format!(
                "All working sets hit rep_max {} reps at RIR >= 1 — level up one dial notch.",
                planned.rep_max
            );
            return build_recommendation(
                next_w,
                None,
                planned.rep_min,
                planned.target_sets,
                Some("LEVEL UP DIAL"),
                rationale.clone(),
                rationale,
                targets,
                increments,
                true,
            );
        }

        // Ceiling progression at dial_max (52.5 lb)
        let tier = consecutive_qualifying_sessions(all_stats, snapped_last).clamp(1, 5);
        let (tempo, rep_max_eff, sets_eff, advice) = match tier {
            1 => (
                "4-1-1-0".to_string(),
                planned.rep_max,
                planned.target_sets,
                "Ceiling Tier 1: use 4-1-1-0 tempo.".to_string(),
            ),
            2 => (
                "4-1-1-0 + 2s pause".to_string(),
                planned.rep_max,
                planned.target_sets,
                "Ceiling Tier 2: 4-1-1-0 tempo with 2s pause.".to_string(),
            ),
            3 => (
                "4-1-1-0 + 2s pause".to_string(),
                planned.rep_max.saturating_add(2),
                planned.target_sets,
                format!(
                    "Ceiling Tier 3: expanded rep target to {} reps.",
                    planned.rep_max.saturating_add(2)
                ),
            ),
            4 => (
                "4-1-1-0 + 2s pause".to_string(),
                planned.rep_max.saturating_add(2),
                planned.target_sets.saturating_add(1).min(5),
                "Ceiling Tier 4: added 1 set at max dial.".to_string(),
            ),
            _ => (
                "4-1-1-0 + 2s pause".to_string(),
                planned.rep_max.saturating_add(4),
                planned.target_sets.saturating_add(1).min(5),
                "Ceiling Tier 5: use deliberate rest-pause cluster density.".to_string(),
            ),
        };
        let reps = vec![planned.rep_min; usize::from(sets_eff)];
        let targets = build_set_targets(
            sets_eff,
            snapped_last,
            None,
            planned.rep_min,
            rep_max_eff,
            &reps,
            planned,
            &tempo,
        );
        return build_recommendation(
            snapped_last,
            None,
            planned.rep_min,
            sets_eff,
            Some("CEILING TEMPO"),
            CEILING_RATIONALE.to_string(),
            advice,
            targets,
            increments,
            true,
        );
    }

    if stats.avg_rir == 0.0 && stats.avg_reps < f64::from(planned.rep_min) && !short_rest {
        let rep = capped_reps(stats.min_reps, planned.rep_max);
        let reps = vec![rep; usize::from(planned.target_sets)];
        let targets = build_set_targets(
            planned.target_sets,
            snapped_last,
            None,
            planned.rep_min,
            planned.rep_max,
            &reps,
            planned,
            &exercise.tempo,
        );
        let rationale =
            "Average RIR 0 and reps below rep_min — hold weight and reps to recover.".to_string();
        return build_recommendation(
            snapped_last,
            None,
            rep,
            planned.target_sets,
            Some("HOLD & RECOVER"),
            rationale.clone(),
            rationale,
            targets,
            increments,
            true,
        );
    }

    // Adaptive sets
    let suggested_sets = if stats.sets.len() >= usize::from(planned.target_sets)
        && stats.avg_rir >= 2.0
    {
        planned.target_sets.saturating_add(1).min(5)
    } else if stats.avg_rir == 0.0 && stats.rep_dropoff_pct > 0.30 {
        planned.target_sets.saturating_sub(1).max(2)
    } else {
        planned.target_sets
    };

    // Per-set progressive targets
    let per_set_reps: Vec<u16> = (0..usize::from(suggested_sets))
        .map(|i| {
            if let Some(s) = stats.sets.get(i) {
                let can_advance = s.rir >= 1 && !s.has_breaks && !long_rest;
                let next = if can_advance {
                    s.top_prefix_reps.saturating_add(1)
                } else {
                    s.top_prefix_reps
                };
                capped_reps(next, planned.rep_max)
            } else {
                capped_reps(stats.min_reps.saturating_add(1), planned.rep_max)
            }
        })
        .collect();

    let suggested_reps = capped_reps(stats.min_reps.saturating_add(1), planned.rep_max);
    let targets = build_set_targets(
        suggested_sets,
        snapped_last,
        None,
        planned.rep_min,
        planned.rep_max,
        &per_set_reps,
        planned,
        &exercise.tempo,
    );
    let advice = if short_rest {
        format!(
            "Rest ran short — take full {}s rest and aim for clean reps.",
            planned.rest_seconds
        )
    } else {
        "Add 1 rep to the weakest set at the same weight.".to_string()
    };

    build_recommendation(
        snapped_last,
        None,
        suggested_reps,
        suggested_sets,
        None,
        "Add 1 rep to the weakest set at the same weight.".to_string(),
        advice,
        targets,
        increments,
        true,
    )
}

fn bodyweight_recommendation(
    exercise: &ExerciseDefinition,
    planned: &PlannedExercise,
    stats: &SessionWorkingStats,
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
    let mut suggested_added = stats.added_weight_lbs;

    let (reps, sets, badge, rationale) = if stats.all_at_rep_max_rir_at_least_1 {
        if isometric {
            let reps = u16::try_from(stats.min_reps.saturating_add(5)).unwrap_or(u16::MAX);
            (
                reps,
                planned.target_sets,
                None,
                format!(
                    "All holds reached the seconds ceiling at RIR >= 1 — add 5s or slow the tempo to 4-1-1-0{note}."
                ),
            )
        } else if stats.sets.len() >= 4 {
            let max_added = (DIP_BAR_MAX_LOAD_LBS - weight).max(0.0);
            suggested_added = Some((stats.added_weight_lbs.unwrap_or(0.0) + 2.5).min(max_added));
            (
                planned.rep_min,
                planned.target_sets,
                Some("LEVEL UP LOAD"),
                format!("Completed 4 sets at rep_max — add +2.5 lb external load{note}."),
            )
        } else {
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

    let per_set = vec![reps; usize::from(sets)];
    let targets = build_set_targets(
        sets,
        weight,
        suggested_added,
        planned.rep_min,
        planned.rep_max,
        &per_set,
        planned,
        &exercise.tempo,
    );

    build_recommendation(
        weight,
        suggested_added,
        reps,
        sets,
        badge,
        rationale.clone(),
        rationale,
        targets,
        increments,
        false,
    )
}

/// Mid-workout Set `k+1` adjustment after logging Set `k`.
#[must_use]
pub fn adapt_next_set(
    exercise: &ExerciseDefinition,
    next_target: &SetTarget,
    logged_set: &LoggedSet,
    settings: &UserSettings,
) -> NextSetAdjustment {
    let increments = &settings.dial_increments_lbs;
    let dumbbell = is_dumbbell(exercise);
    let segs = logged_set.effective_segments();

    if logged_set.rir == 0 && logged_set.reps < u32::from(next_target.rep_min) {
        if dumbbell {
            let new_weight = step_dial(next_target.weight_lbs, -1, increments);
            return NextSetAdjustment {
                suggested_weight_lbs: new_weight,
                suggested_added_weight_lbs: next_target.added_weight_lbs,
                suggested_reps: next_target.target_reps,
                suggested_rest_sec: next_target.rest_seconds,
                advice: format!(
                    "Hit failure early — dropped Set {} to {new_weight} lb to keep clean reps.",
                    next_target.set_number
                ),
            };
        }
        let new_added = next_target
            .added_weight_lbs
            .map(|a| (a - 2.5).max(0.0));
        return NextSetAdjustment {
            suggested_weight_lbs: next_target.weight_lbs,
            suggested_added_weight_lbs: new_added,
            suggested_reps: next_target.target_reps,
            suggested_rest_sec: next_target.rest_seconds,
            advice: format!(
                "Hit failure early — reduced Set {} added load to keep clean reps.",
                next_target.set_number
            ),
        };
    }

    if segs.len() > 1 && logged_set.reps >= u32::from(next_target.rep_min) {
        let new_rest = next_target.rest_seconds.saturating_add(30);
        return NextSetAdjustment {
            suggested_weight_lbs: next_target.weight_lbs,
            suggested_added_weight_lbs: next_target.added_weight_lbs,
            suggested_reps: next_target.target_reps,
            suggested_rest_sec: new_rest,
            advice: format!(
                "Needed mid-set breaks — take +30s rest before Set {}.",
                next_target.set_number
            ),
        };
    }

    NextSetAdjustment {
        suggested_weight_lbs: next_target.weight_lbs,
        suggested_added_weight_lbs: next_target.added_weight_lbs,
        suggested_reps: next_target.target_reps,
        suggested_rest_sec: next_target.rest_seconds,
        advice: String::new(),
    }
}

/// Computes completed training weeks and full-rotation deload cycle state.
#[must_use]
pub fn training_week_state(
    sessions: &[WorkoutSession],
    settings: &UserSettings,
) -> TrainingWeekState {
    let rotation_length = if settings.split_mode == SplitMode::ThreeDay {
        3
    } else {
        4
    };

    let mut completed: Vec<&WorkoutSession> = sessions
        .iter()
        .filter(|s| s.ended_at.is_some())
        .collect();
    completed.sort_by(|a, b| {
        a.started_at
            .cmp(&b.started_at)
            .then_with(|| a.week_number.cmp(&b.week_number))
            .then_with(|| a.id.cmp(&b.id))
    });

    let mut non_deload_since_reset: u32 = 0;
    let mut deload_in_cycle: u32 = 0;
    let mut in_deload_cycle = false;

    for s in completed {
        if s.is_deload {
            in_deload_cycle = true;
            deload_in_cycle += 1;
            if deload_in_cycle >= rotation_length {
                in_deload_cycle = false;
                deload_in_cycle = 0;
                non_deload_since_reset = 0;
            }
        } else {
            non_deload_since_reset += 1;
        }
    }

    TrainingWeekState {
        current_week: non_deload_since_reset / rotation_length + 1,
        is_deload_cycle_active: in_deload_cycle,
        deload_sessions_completed_in_cycle: deload_in_cycle,
        rotation_length,
    }
}

/// Deload auto-trigger (SPEC §5.3.4 + full-rotation deload).
#[must_use]
pub fn should_suggest_deload(sessions: &[WorkoutSession], settings: &UserSettings) -> bool {
    let state = training_week_state(sessions, settings);
    if state.is_deload_cycle_active {
        return true;
    }

    let frequency = u32::from(settings.deload_frequency_weeks);
    if frequency > 0 {
        // Count non-deload sessions since last completed deload cycle
        let mut completed: Vec<&WorkoutSession> = sessions
            .iter()
            .filter(|s| s.ended_at.is_some())
            .collect();
        completed.sort_by(|a, b| {
            a.started_at
                .cmp(&b.started_at)
                .then_with(|| a.week_number.cmp(&b.week_number))
                .then_with(|| a.id.cmp(&b.id))
        });
        let mut non_deload_since_reset: u32 = 0;
        let mut deload_in_cycle: u32 = 0;
        for s in &completed {
            if s.is_deload {
                deload_in_cycle += 1;
                if deload_in_cycle >= state.rotation_length {
                    deload_in_cycle = 0;
                    non_deload_since_reset = 0;
                }
            } else {
                non_deload_since_reset += 1;
            }
        }
        if non_deload_since_reset >= frequency * state.rotation_length {
            return true;
        }
        if let Some(current_week) = sessions.iter().map(|s| s.week_number).max() {
            if current_week > 0
                && current_week % frequency == 0
                && deload_in_cycle == 0
                && !sessions.iter().any(|s| s.ended_at.is_some() && s.is_deload)
            {
                return true;
            }
        }
    }

    let mut completed_non_deload: Vec<&WorkoutSession> = sessions
        .iter()
        .filter(|session| session.ended_at.is_some() && !session.is_deload)
        .collect();
    completed_non_deload.sort_by(|a, b| {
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
    if let Some(latest) = completed_non_deload.first() {
        let deload_completed_after_latest = sessions
            .iter()
            .filter(|session| session.ended_at.is_some() && session.is_deload)
            .map(|session| session.started_at)
            .max()
            .is_some_and(|deload_started_at| latest.started_at <= deload_started_at);
        if !deload_completed_after_latest {
            if let Some(previous) = completed_non_deload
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
