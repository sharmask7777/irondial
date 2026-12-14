use crate::models::DEFAULT_POWERBELL_INCREMENTS_LBS;

const DIAL_MIN_LBS: f64 = 5.0;
const DIAL_MAX_LBS: f64 = 52.5;
const LBS_TO_KG: f64 = 0.45359237;

/// Drops non-finite/non-positive values, clamps the rest to the physical
/// dial range [5.0, 52.5] lbs, then sorts and dedupes. An input with no
/// usable values falls back to the default PowerBell increments.
pub fn sanitize_increments(increments: Vec<f64>) -> Vec<f64> {
    let mut cleaned: Vec<f64> = increments
        .into_iter()
        .filter(|value| value.is_finite() && *value > 0.0)
        .map(|value| value.clamp(DIAL_MIN_LBS, DIAL_MAX_LBS))
        .collect();
    cleaned.sort_by(f64::total_cmp);
    cleaned.dedup();
    if cleaned.is_empty() {
        DEFAULT_POWERBELL_INCREMENTS_LBS.to_vec()
    } else {
        cleaned
    }
}

/// Snaps `weight` to the nearest sanitized dial increment. Ties round
/// down (the lower increment wins); weights outside the dial clamp to
/// the nearest end. NaN snaps to the minimum (safest dial notch) and
/// +/-infinity clamp to the maximum/minimum respectively.
pub fn snap_to_dial(weight: f64, increments: &[f64]) -> f64 {
    let sanitized = sanitize_increments(increments.to_vec());
    snap_to_sanitized(weight, &sanitized)
}

fn snap_to_sanitized(weight: f64, sanitized: &[f64]) -> f64 {
    let mut candidates = sanitized.iter().copied();
    let Some(first) = candidates.next() else {
        return DEFAULT_POWERBELL_INCREMENTS_LBS[0];
    };
    if weight.is_nan() || weight == f64::NEG_INFINITY {
        return first;
    }
    if weight == f64::INFINITY {
        return sanitized.last().copied().unwrap_or(first);
    }
    let mut best = first;
    let mut best_distance = (weight - best).abs();
    for candidate in candidates {
        let distance = (weight - candidate).abs();
        if distance < best_distance {
            best = candidate;
            best_distance = distance;
        }
    }
    best
}

/// Snaps `current` to the dial, then moves `delta` notches, clamped at
/// both ends of the dial.
pub fn step_dial(current: f64, delta: i32, increments: &[f64]) -> f64 {
    let sanitized = sanitize_increments(increments.to_vec());
    let snapped = snap_to_sanitized(current, &sanitized);
    let Some(index) = sanitized.iter().position(|value| *value == snapped) else {
        return snapped;
    };
    let last = sanitized.len() as i64 - 1;
    let target = (index as i64 + i64::from(delta)).clamp(0, last);
    sanitized.get(target as usize).copied().unwrap_or(snapped)
}

/// Converts canonical lbs storage to the kg display value, rounded to
/// the nearest 0.5 kg.
pub fn lbs_to_display_kg(lbs: f64) -> f64 {
    ((lbs * LBS_TO_KG) * 2.0).round() / 2.0
}
