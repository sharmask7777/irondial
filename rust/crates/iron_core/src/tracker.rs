//! Fitness-tracker scoring: morning-check-in readiness, forgiving
//! streak, and the bodyweight 7-day trend (design spec §Scoring).
//!
//! All functions are pure and deterministic. Readiness is as-of an
//! explicit instant: every session window is anchored at `as_of` and
//! keyed on `ended_at`, so later sessions never change a past date's
//! score. Only completed (ended), non-deload sessions count, matching
//! the progression history rules. The `date` argument identifies the
//! check-in day being scored; Dart derives local dates and `as_of`.

use crate::models::{
    BodyweightLog, BodyweightTrendPoint, DayCheckin, ReadinessBand, ReadinessContributor,
    ReadinessReport, UserSettings, WorkoutSession,
};
use chrono::{DateTime, Duration, NaiveDate, Utc};
use std::collections::{BTreeMap, BTreeSet};

/// A contributor is present in the report only when its penalty is
/// positive; a zero penalty carries no signal for the UI breakdown.
fn contributor(name: &str, penalty: i32, detail: String) -> Option<ReadinessContributor> {
    if penalty > 0 {
        Some(ReadinessContributor {
            name: name.to_string(),
            penalty,
            detail,
        })
    } else {
        None
    }
}

fn sleep_duration_contributor(
    checkin: &DayCheckin,
    settings: &UserSettings,
) -> Option<ReadinessContributor> {
    // min(30, round(30 * deficit / target)); integer form of the
    // rounding is floor(30*deficit/target + 0.5).
    let target = i32::from(settings.sleep_target_minutes);
    let deficit = (target - i32::from(checkin.sleep_minutes)).max(0);
    let penalty = if target > 0 {
        ((60 * deficit + target) / (2 * target)).min(30)
    } else {
        0
    };
    contributor(
        "Sleep duration",
        penalty,
        format!(
            "{} of {} min slept",
            checkin.sleep_minutes, settings.sleep_target_minutes
        ),
    )
}

fn checkin_contributors(
    checkin: &DayCheckin,
    settings: &UserSettings,
) -> Vec<ReadinessContributor> {
    // Spec-table order, morning fatigue handled separately because
    // the recent-fatigue contributor sorts between the two groups.
    let quality_penalty = i32::from(5u8.saturating_sub(checkin.sleep_quality)) * 4;
    [
        sleep_duration_contributor(checkin, settings),
        contributor(
            "Sleep quality",
            quality_penalty,
            format!("sleep quality {}/5", checkin.sleep_quality),
        ),
        contributor(
            "Soreness",
            i32::from(checkin.soreness) * 6,
            format!("soreness {}/3", checkin.soreness),
        ),
        contributor(
            "Joint pain",
            i32::from(checkin.joint_pain) * 10,
            format!("joint pain {}/3", checkin.joint_pain),
        ),
    ]
    .into_iter()
    .flatten()
    .collect()
}

fn recent_fatigue_contributor(
    sessions: &[WorkoutSession],
    as_of: DateTime<Utc>,
) -> Option<ReadinessContributor> {
    // Most recent rated completed non-deload session ended within
    // [as_of-24h, as_of]; unrated sessions are skipped, not blockers.
    let window_start = as_of - Duration::hours(24);
    let recent_rated = sessions
        .iter()
        .filter(|s| !s.is_deload)
        .filter_map(|s| {
            s.ended_at
                .filter(|ended| *ended >= window_start && *ended <= as_of)
                .and_then(|ended| s.perceived_fatigue.map(|f| (s, ended, f)))
        })
        .max_by(|a, b| a.1.cmp(&b.1).then_with(|| a.0.id.cmp(&b.0.id)))?;
    let penalty = (i32::from(recent_rated.2.saturating_sub(3)) * 6).min(12);
    contributor(
        "Recent fatigue",
        penalty,
        format!("last session fatigue {}", recent_rated.2),
    )
}

fn morning_fatigue_contributor(checkin: &DayCheckin) -> Option<ReadinessContributor> {
    // max(0, f - 3) * 4, cap 8.
    let penalty = (i32::from(checkin.morning_fatigue.saturating_sub(3)) * 4).min(8);
    contributor(
        "Morning fatigue",
        penalty,
        format!("morning fatigue {}/5", checkin.morning_fatigue),
    )
}

fn acwr_contributor(
    sessions: &[WorkoutSession],
    as_of: DateTime<Utc>,
) -> Option<ReadinessContributor> {
    // Acute [as_of-7d, as_of], chronic [as_of-28d, as_of-7d) / 4.
    // Absent when no completed session ended before as_of-7d.
    let acute_start = as_of - Duration::days(7);
    let chronic_start = as_of - Duration::days(28);
    let mut acute_volume = 0.0_f64;
    let mut chronic_volume = 0.0_f64;
    let mut has_history = false;
    for session in sessions.iter().filter(|s| !s.is_deload) {
        let Some(ended) = session.ended_at else {
            continue;
        };
        if ended < acute_start {
            has_history = true;
        }
        if ended >= chronic_start && ended < acute_start {
            chronic_volume += session.total_volume_lbs;
        } else if ended >= acute_start && ended <= as_of {
            acute_volume += session.total_volume_lbs;
        }
    }
    if !has_history {
        return None;
    }
    let chronic_avg = chronic_volume / 4.0;
    let ratio = acute_volume / chronic_avg;
    // Boundaries 0.8 / 1.3 / 1.5 fall in the lower-penalty band.
    let penalty = if chronic_avg == 0.0 {
        if acute_volume > 0.0 {
            15
        } else {
            0
        }
    } else if ratio < 0.8 {
        5
    } else if ratio <= 1.3 {
        0
    } else if ratio <= 1.5 {
        8
    } else {
        15
    };
    contributor(
        "ACWR",
        penalty,
        format!("acute-to-chronic workload ratio {ratio:.2}"),
    )
}

/// Readiness score for `date` as of `as_of`: base 100 minus each
/// present contributor's penalty, clamped to 0..=100. Score >= 75 is
/// `Train`, 50–74 is `Trimmed`, below 50 (or joint pain == 3) is
/// `Deload`. With no check-in the score is computed from the recent
/// fatigue and ACWR contributors only, with `has_checkin = false`.
#[must_use]
pub fn compute_readiness(
    checkin: Option<&DayCheckin>,
    sessions: &[WorkoutSession],
    settings: &UserSettings,
    _date: &str,
    as_of: DateTime<Utc>,
) -> ReadinessReport {
    let mut contributors: Vec<ReadinessContributor> = Vec::new();
    if let Some(checkin) = checkin {
        contributors.extend(checkin_contributors(checkin, settings));
    }
    contributors.extend(recent_fatigue_contributor(sessions, as_of));
    if let Some(checkin) = checkin {
        contributors.extend(morning_fatigue_contributor(checkin));
    }
    contributors.extend(acwr_contributor(sessions, as_of));

    let total_penalty: i32 = contributors.iter().map(|c| c.penalty).sum();
    let clamped = (100 - total_penalty).clamp(0, 100);
    let score = u8::try_from(clamped).unwrap_or(0);
    let joint_forces_deload = checkin.is_some_and(|c| c.joint_pain == 3);
    let band = if joint_forces_deload || score < 50 {
        ReadinessBand::Deload
    } else if score < 75 {
        ReadinessBand::Trimmed
    } else {
        ReadinessBand::Train
    };

    ReadinessReport {
        score,
        band,
        contributors,
        has_checkin: checkin.is_some(),
    }
}

fn parse_date(date: &str) -> Option<NaiveDate> {
    NaiveDate::parse_from_str(date, "%Y-%m-%d").ok()
}

/// Forgiving streak: walk backwards day-by-day from `today` (a local
/// `YYYY-MM-DD` string supplied by the caller). A run continues
/// through at most one consecutive inactive day (bridged) and counts
/// active days only; two consecutive inactive days end the run, and
/// a run ended that way returns 0. An inactive today does not break
/// the run yet (it is the single bridgable day).
#[must_use]
pub fn compute_streak(active_dates: &BTreeSet<String>, today: &str) -> u32 {
    let Some(mut current) = parse_date(today) else {
        return 0;
    };
    let mut count = 0_u32;
    let mut consecutive_inactive = 0_u32;
    loop {
        if active_dates.contains(&current.format("%Y-%m-%d").to_string()) {
            count += 1;
            consecutive_inactive = 0;
        } else {
            consecutive_inactive += 1;
            if consecutive_inactive >= 2 {
                break;
            }
        }
        let Some(previous) = current.checked_sub_signed(Duration::days(1)) else {
            break;
        };
        current = previous;
    }
    count
}

fn trailing_mean(by_date: &BTreeMap<NaiveDate, f64>, end: NaiveDate) -> Option<f64> {
    let start = end.checked_sub_signed(Duration::days(6)).unwrap_or(end);
    let mut sum = 0.0_f64;
    let mut n = 0_u32;
    for weight in by_date.range(start..=end).map(|(_, w)| *w) {
        sum += weight;
        n += 1;
    }
    if n == 0 {
        None
    } else {
        Some(sum / f64::from(n))
    }
}

/// One trend point per calendar day in `[from_date, to_date]`: the
/// raw log that day (if any) and the mean of logs in the trailing
/// 7 days including that day. The average is `None` until the first
/// log, then the last displayed average carries forward unchanged
/// over later gaps. Duplicate
/// log dates resolve to the last entry; logs after `to_date` are
/// ignored. An invalid or reversed range yields no points.
#[must_use]
pub fn bodyweight_trend(
    logs: &[BodyweightLog],
    from_date: &str,
    to_date: &str,
) -> Vec<BodyweightTrendPoint> {
    let (Some(from), Some(to)) = (parse_date(from_date), parse_date(to_date)) else {
        return Vec::new();
    };
    if from > to {
        return Vec::new();
    }
    let mut by_date: BTreeMap<NaiveDate, f64> = BTreeMap::new();
    for log_entry in logs {
        if let Some(date) = parse_date(&log_entry.date) {
            by_date.insert(date, log_entry.weight_lbs);
        }
    }

    // The average displayed on the day before the range seeds the
    // carry: the fresh trailing mean that day, or — when its window
    // had already emptied — the value carried forward from the last
    // day with a non-empty window (last log date + 6 days).
    let mut carry = from.checked_sub_signed(Duration::days(1)).and_then(|prev| {
        trailing_mean(&by_date, prev).or_else(|| {
            by_date
                .range(..=prev)
                .next_back()
                .and_then(|(&last_log, _)| {
                    let last_nonempty = last_log
                        .checked_add_signed(Duration::days(6))
                        .unwrap_or(last_log);
                    trailing_mean(&by_date, last_nonempty)
                })
        })
    });

    let mut points = Vec::new();
    let mut current = from;
    loop {
        // Sequential carry: a non-empty window shows its fresh mean;
        // an empty window reuses the previous day's displayed average
        // unchanged (never a recomputation at an earlier date).
        if let Some(fresh) = trailing_mean(&by_date, current) {
            carry = Some(fresh);
        }
        points.push(BodyweightTrendPoint {
            date: current.format("%Y-%m-%d").to_string(),
            weight_lbs: by_date.get(&current).copied(),
            avg7_lbs: carry,
        });
        if current == to {
            break;
        }
        let Some(next) = current.checked_add_signed(Duration::days(1)) else {
            break;
        };
        current = next;
    }
    points
}
