use chrono::{DateTime, Duration, TimeZone, Utc};
use iron_core::models::{
    BodyweightLog, DayCheckin, Measurement, MeasurementSite, ReadinessBand, ReadinessContributor,
    ReadinessReport, UserSettings, WorkoutSession,
};
use iron_core::tracker::{bodyweight_trend, compute_readiness, compute_streak};
use std::collections::BTreeSet;

fn as_of() -> DateTime<Utc> {
    Utc.with_ymd_and_hms(2026, 12, 15, 8, 0, 0).unwrap()
}

/// A "perfect" check-in: every contributor penalty is 0.
fn perfect_checkin() -> DayCheckin {
    DayCheckin {
        date: "2026-12-15".to_string(),
        sleep_minutes: 450,
        sleep_quality: 5,
        soreness: 0,
        joint_pain: 0,
        morning_fatigue: 2,
        notes: None,
        created_at: Utc.with_ymd_and_hms(2026, 12, 15, 6, 30, 0).unwrap(),
    }
}

fn settings() -> UserSettings {
    UserSettings::default()
}

#[allow(clippy::too_many_arguments)]
fn session(
    id: &str,
    ended_at: Option<DateTime<Utc>>,
    volume: f64,
    fatigue: Option<u8>,
    is_deload: bool,
) -> WorkoutSession {
    WorkoutSession {
        id: id.to_string(),
        template_id: "push_a".to_string(),
        started_at: ended_at.map_or_else(as_of, |e| e - Duration::hours(1)),
        ended_at,
        week_number: 1,
        is_deload,
        is_express: false,
        total_volume_lbs: volume,
        perceived_fatigue: fatigue,
        notes: None,
    }
}

fn contributor<'a>(report: &'a ReadinessReport, name: &str) -> Option<&'a ReadinessContributor> {
    report.contributors.iter().find(|c| c.name == name)
}

fn penalty(report: &ReadinessReport, name: &str) -> i32 {
    contributor(report, name).map_or(0, |c| c.penalty)
}

fn readiness(checkin: Option<&DayCheckin>, sessions: &[WorkoutSession]) -> ReadinessReport {
    compute_readiness(checkin, sessions, &settings(), "2026-12-15", as_of())
}

fn acwr_report(acute_volume: f64, chronic_volume: f64) -> ReadinessReport {
    let sessions = vec![
        session(
            "chronic",
            Some(as_of() - Duration::days(14)),
            chronic_volume,
            None,
            false,
        ),
        session(
            "acute",
            Some(as_of() - Duration::days(3)),
            acute_volume,
            None,
            false,
        ),
    ];
    readiness(Some(&perfect_checkin()), &sessions)
}

// ---------------------------------------------------------------------
// Baseline: perfect check-in, no sessions
// ---------------------------------------------------------------------

#[test]
fn perfect_checkin_scores_100_train_with_no_contributors() {
    let report = readiness(Some(&perfect_checkin()), &[]);
    assert_eq!(report.score, 100);
    assert_eq!(report.band, ReadinessBand::Train);
    assert!(report.has_checkin);
    assert_eq!(report.contributors.len(), 0);
}

#[test]
fn root_reexports_tracker_functions() {
    let report = iron_core::compute_readiness(
        Some(&perfect_checkin()),
        &[],
        &settings(),
        "2026-12-15",
        as_of(),
    );
    assert_eq!(report.score, 100);
    assert_eq!(iron_core::compute_streak(&BTreeSet::new(), "2026-12-15"), 0);
    let points = iron_core::bodyweight_trend(&[], "2026-12-15", "2026-12-15");
    assert_eq!(points.len(), 1);
    assert_eq!(points[0].avg7_lbs, None);
}

// ---------------------------------------------------------------------
// Sleep duration: min(30, round(30 * deficit / target))
// ---------------------------------------------------------------------

#[test]
fn sleep_duration_deficit_penalty() {
    let mut c = perfect_checkin();
    c.sleep_minutes = 150; // deficit 300 of 450 -> round(30*300/450)=20
    let report = readiness(Some(&c), &[]);
    assert_eq!(penalty(&report, "Sleep duration"), 20);
    assert_eq!(report.score, 80);
}

#[test]
fn sleep_duration_penalty_caps_at_30() {
    let mut c = perfect_checkin();
    c.sleep_minutes = 0; // deficit 450 -> 30 exactly (cap boundary)
    let report = readiness(Some(&c), &[]);
    assert_eq!(penalty(&report, "Sleep duration"), 30);
    assert_eq!(report.score, 70);

    // Deficit cannot exceed target here, but a target smaller than the
    // deficit formula still caps: target 360, sleep 0 -> 30.
    let mut custom = settings();
    custom.sleep_target_minutes = 360;
    let report = compute_readiness(Some(&c), &[], &custom, "2026-12-15", as_of());
    assert_eq!(penalty(&report, "Sleep duration"), 30);
}

#[test]
fn sleep_duration_rounds_to_nearest() {
    let mut c = perfect_checkin();
    c.sleep_minutes = 367; // deficit 83 -> 30*83/450 = 5.53 -> 6
    let report = readiness(Some(&c), &[]);
    assert_eq!(penalty(&report, "Sleep duration"), 6);

    c.sleep_minutes = 368; // deficit 82 -> 5.47 -> 5
    let report = readiness(Some(&c), &[]);
    assert_eq!(penalty(&report, "Sleep duration"), 5);
}

#[test]
fn sleep_at_or_above_target_has_no_penalty() {
    let mut c = perfect_checkin();
    c.sleep_minutes = 600;
    let report = readiness(Some(&c), &[]);
    assert_eq!(penalty(&report, "Sleep duration"), 0);
    assert_eq!(report.score, 100);
}

#[test]
fn sleep_duration_uses_settings_target() {
    let mut c = perfect_checkin();
    c.sleep_minutes = 180;
    let mut custom = settings();
    custom.sleep_target_minutes = 360; // deficit 180 -> 30*180/360 = 15
    let report = compute_readiness(Some(&c), &[], &custom, "2026-12-15", as_of());
    assert_eq!(penalty(&report, "Sleep duration"), 15);
    assert_eq!(report.score, 85);
}

// ---------------------------------------------------------------------
// Sleep quality: (5 - quality) * 4
// ---------------------------------------------------------------------

#[test]
fn sleep_quality_table() {
    for (quality, expected_penalty) in [(5, 0), (4, 4), (3, 8), (2, 12), (1, 16)] {
        let mut c = perfect_checkin();
        c.sleep_quality = quality;
        let report = readiness(Some(&c), &[]);
        assert_eq!(
            penalty(&report, "Sleep quality"),
            expected_penalty,
            "quality {quality}"
        );
        assert_eq!(report.score, u8::try_from(100 - expected_penalty).unwrap());
    }
}

// ---------------------------------------------------------------------
// Soreness: soreness * 6
// ---------------------------------------------------------------------

#[test]
fn soreness_table() {
    for (soreness, expected_penalty) in [(0, 0), (1, 6), (2, 12), (3, 18)] {
        let mut c = perfect_checkin();
        c.soreness = soreness;
        let report = readiness(Some(&c), &[]);
        assert_eq!(
            penalty(&report, "Soreness"),
            expected_penalty,
            "soreness {soreness}"
        );
    }
}

// ---------------------------------------------------------------------
// Joint pain: joint * 10, and == 3 forces Deload
// ---------------------------------------------------------------------

#[test]
fn joint_pain_table() {
    for (joint, expected_penalty) in [(0, 0), (1, 10), (2, 20), (3, 30)] {
        let mut c = perfect_checkin();
        c.joint_pain = joint;
        let report = readiness(Some(&c), &[]);
        assert_eq!(
            penalty(&report, "Joint pain"),
            expected_penalty,
            "joint {joint}"
        );
    }
}

#[test]
fn joint_pain_3_forces_deload_band_even_when_score_is_trimmed_range() {
    let mut c = perfect_checkin();
    c.joint_pain = 3; // penalty 30 -> score 70, which alone would be Trimmed
    let report = readiness(Some(&c), &[]);
    assert_eq!(report.score, 70);
    assert_eq!(report.band, ReadinessBand::Deload);
}

#[test]
fn joint_pain_below_3_does_not_force_deload() {
    let mut c = perfect_checkin();
    c.joint_pain = 2; // penalty 20 -> score 80 Train
    let report = readiness(Some(&c), &[]);
    assert_eq!(report.score, 80);
    assert_eq!(report.band, ReadinessBand::Train);
}

// ---------------------------------------------------------------------
// Morning fatigue: max(0, f - 3) * 4, cap 8
// ---------------------------------------------------------------------

#[test]
fn morning_fatigue_table() {
    for (fatigue, expected_penalty) in [(1, 0), (2, 0), (3, 0), (4, 4), (5, 8)] {
        let mut c = perfect_checkin();
        c.morning_fatigue = fatigue;
        let report = readiness(Some(&c), &[]);
        assert_eq!(
            penalty(&report, "Morning fatigue"),
            expected_penalty,
            "morning fatigue {fatigue}"
        );
    }
}

// ---------------------------------------------------------------------
// Recent fatigue: most recent rated completed non-deload session
// within [as_of-24h, as_of]: max(0, f-3)*6 cap 12; unrated skipped
// ---------------------------------------------------------------------

#[test]
fn recent_fatigue_table() {
    for (fatigue, expected_penalty) in [(1, 0), (3, 0), (4, 6), (5, 12)] {
        let sessions = vec![session(
            "s1",
            Some(as_of() - Duration::hours(12)),
            1000.0,
            Some(fatigue),
            false,
        )];
        let report = readiness(Some(&perfect_checkin()), &sessions);
        assert_eq!(
            penalty(&report, "Recent fatigue"),
            expected_penalty,
            "fatigue {fatigue}"
        );
    }
}

#[test]
fn recent_fatigue_skips_unrated_sessions() {
    // Most recent session has no rating; it must not block the earlier
    // rated session.
    let sessions = vec![
        session(
            "rated",
            Some(as_of() - Duration::hours(12)),
            1000.0,
            Some(5),
            false,
        ),
        session(
            "unrated",
            Some(as_of() - Duration::hours(2)),
            1000.0,
            None,
            false,
        ),
    ];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert_eq!(penalty(&report, "Recent fatigue"), 12);
    assert_eq!(report.score, 88);
}

#[test]
fn recent_fatigue_window_is_inclusive_at_24h() {
    let sessions = vec![session(
        "edge",
        Some(as_of() - Duration::hours(24)),
        1000.0,
        Some(5),
        false,
    )];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert_eq!(penalty(&report, "Recent fatigue"), 12);
}

#[test]
fn recent_fatigue_outside_24h_window_is_absent() {
    let sessions = vec![session(
        "old",
        Some(as_of() - Duration::hours(24) - Duration::seconds(1)),
        1000.0,
        Some(5),
        false,
    )];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert_eq!(penalty(&report, "Recent fatigue"), 0);
    assert!(contributor(&report, "Recent fatigue").is_none());
}

#[test]
fn recent_fatigue_ignores_deload_and_uncompleted_and_future_sessions() {
    let sessions = vec![
        session(
            "deload-rated",
            Some(as_of() - Duration::hours(2)),
            1000.0,
            Some(5),
            true,
        ),
        session("uncompleted", None, 1000.0, Some(5), false),
        session(
            "future",
            Some(as_of() + Duration::hours(2)),
            1000.0,
            Some(5),
            false,
        ),
        session(
            "rated",
            Some(as_of() - Duration::hours(10)),
            1000.0,
            Some(4),
            false,
        ),
    ];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    // Deload excluded from consideration; earlier rated non-deload counts.
    assert_eq!(penalty(&report, "Recent fatigue"), 6);
}

#[test]
fn recent_fatigue_uses_most_recent_rated_session_not_max() {
    let sessions = vec![
        session(
            "older-worse",
            Some(as_of() - Duration::hours(20)),
            1000.0,
            Some(5),
            false,
        ),
        session(
            "newer-better",
            Some(as_of() - Duration::hours(3)),
            1000.0,
            Some(4),
            false,
        ),
    ];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert_eq!(penalty(&report, "Recent fatigue"), 6);
}

// ---------------------------------------------------------------------
// ACWR: acute [as_of-7d, as_of], chronic [as_of-28d, as_of-7d)/4;
// absent if no completed session ended before as_of-7d;
// <0.8 -> 5, 0.8..=1.3 -> 0, (1.3, 1.5] -> 8, >1.5 -> 15
// ---------------------------------------------------------------------

#[test]
fn acwr_bands_and_edges() {
    // Chronic sum 4000 -> chronic avg 1000 (divisor stays 4).
    let cases: [(f64, i32, u8); 7] = [
        (790.0, 5, 95),   // 0.79 -> 5
        (800.0, 0, 100),  // 0.8 boundary -> lower-penalty band (0)
        (1000.0, 0, 100), // 1.0 -> 0
        (1300.0, 0, 100), // 1.3 boundary -> lower-penalty band (0)
        (1310.0, 8, 92),  // 1.31 -> 8
        (1500.0, 8, 92),  // 1.5 boundary -> lower-penalty band (8)
        (1510.0, 15, 85), // 1.51 -> 15
    ];
    for (acute, expected_penalty, expected_score) in cases {
        let report = acwr_report(acute, 4000.0);
        assert_eq!(penalty(&report, "ACWR"), expected_penalty, "acute {acute}");
        assert_eq!(report.score, expected_score, "acute {acute}");
    }
}

#[test]
fn acwr_absent_without_history_before_7d_ago() {
    // Huge acute load but no completed session ended before as_of-7d:
    // contributor absent, not a spike.
    let sessions = vec![session(
        "acute-only",
        Some(as_of() - Duration::days(2)),
        100_000.0,
        None,
        false,
    )];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert!(contributor(&report, "ACWR").is_none());
    assert_eq!(report.score, 100);
}

#[test]
fn acwr_session_exactly_7d_ago_is_acute_not_history() {
    // Exactly at as_of-7d: acute window start (inclusive), and NOT
    // "before as_of-7d", so alone it does not make ACWR present.
    let sessions = vec![session(
        "edge",
        Some(as_of() - Duration::days(7)),
        100_000.0,
        None,
        false,
    )];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert!(contributor(&report, "ACWR").is_none());
    assert_eq!(report.score, 100);
}

#[test]
fn acwr_session_at_28d_ago_counts_in_chronic_window() {
    let sessions = vec![
        session(
            "chronic-edge",
            Some(as_of() - Duration::days(28)),
            4000.0,
            None,
            false,
        ),
        session(
            "acute",
            Some(as_of() - Duration::days(3)),
            1000.0,
            None,
            false,
        ),
    ];
    // Chronic avg 1000, acute 1000 -> ratio 1.0 -> penalty 0.
    // (If the -28d session were excluded, chronic would be 0 and the
    // penalty would be 15.)
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert_eq!(penalty(&report, "ACWR"), 0);
    assert_eq!(report.score, 100);
}

#[test]
fn acwr_excludes_deload_sessions_from_sums_and_history() {
    // Deload-only history does not make ACWR present.
    let sessions = vec![
        session(
            "deload-chronic",
            Some(as_of() - Duration::days(14)),
            4000.0,
            None,
            true,
        ),
        session(
            "acute",
            Some(as_of() - Duration::days(3)),
            1500.0,
            None,
            false,
        ),
    ];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert!(contributor(&report, "ACWR").is_none());

    // Deload acute volume excluded from the acute sum.
    let sessions = vec![
        session(
            "chronic",
            Some(as_of() - Duration::days(14)),
            4000.0,
            None,
            false,
        ),
        session(
            "acute",
            Some(as_of() - Duration::days(3)),
            1000.0,
            None,
            false,
        ),
        session(
            "deload-acute",
            Some(as_of() - Duration::days(2)),
            100_000.0,
            None,
            true,
        ),
    ];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert_eq!(penalty(&report, "ACWR"), 0);
    assert_eq!(report.score, 100);
}

#[test]
fn acwr_ignores_uncompleted_sessions() {
    let sessions = vec![
        session("in-progress", None, 4000.0, None, false),
        session(
            "acute",
            Some(as_of() - Duration::days(3)),
            100_000.0,
            None,
            false,
        ),
    ];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert!(contributor(&report, "ACWR").is_none());
}

#[test]
fn acwr_present_when_history_ended_before_7d_ago_even_outside_28d_window() {
    // Presence rule is literal: any completed session ended before
    // as_of-7d. Its volume is outside the chronic window, so chronic
    // avg is 0 and any acute load is a spike (>1.5).
    let sessions = vec![
        session(
            "ancient",
            Some(as_of() - Duration::days(60)),
            1000.0,
            None,
            false,
        ),
        session(
            "acute",
            Some(as_of() - Duration::days(3)),
            1500.0,
            None,
            false,
        ),
    ];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert_eq!(penalty(&report, "ACWR"), 15);
}

#[test]
fn acwr_zero_acute_load_gets_low_ratio_penalty() {
    // History present, no acute load: ratio 0 -> <0.8 band (5).
    let sessions = vec![session(
        "chronic",
        Some(as_of() - Duration::days(14)),
        4000.0,
        None,
        false,
    )];
    let report = readiness(Some(&perfect_checkin()), &sessions);
    assert_eq!(penalty(&report, "ACWR"), 5);
    assert_eq!(report.score, 95);
}

// ---------------------------------------------------------------------
// Bands, clamp, combined, no-checkin, as-of isolation
// ---------------------------------------------------------------------

#[test]
fn band_boundaries_75_and_50() {
    // Score 75 (penalty 25: sleep 75m -> deficit 375 -> 25).
    let mut c = perfect_checkin();
    c.sleep_minutes = 75;
    let report = readiness(Some(&c), &[]);
    assert_eq!(report.score, 75);
    assert_eq!(report.band, ReadinessBand::Train);

    // Score 74 (penalty 26: sleep 60m -> deficit 390 -> 26).
    c.sleep_minutes = 60;
    let report = readiness(Some(&c), &[]);
    assert_eq!(report.score, 74);
    assert_eq!(report.band, ReadinessBand::Trimmed);

    // Score 50 (penalty 50: sleep 0 -> 30, joint 2 -> 20).
    c.sleep_minutes = 0;
    c.joint_pain = 2;
    let report = readiness(Some(&c), &[]);
    assert_eq!(report.score, 50);
    assert_eq!(report.band, ReadinessBand::Trimmed);

    // Score 49 (penalty 51: sleep 75m -> 25, joint 2 -> 20, soreness 1 -> 6).
    let mut c = perfect_checkin();
    c.sleep_minutes = 75;
    c.joint_pain = 2;
    c.soreness = 1;
    let report = readiness(Some(&c), &[]);
    assert_eq!(report.score, 49);
    assert_eq!(report.band, ReadinessBand::Deload);
}

#[test]
fn combined_penalties_clamp_at_zero() {
    let mut c = perfect_checkin();
    c.sleep_minutes = 0; // 30
    c.sleep_quality = 1; // 16
    c.soreness = 3; // 18
    c.joint_pain = 3; // 30
    c.morning_fatigue = 5; // 8
    let sessions = vec![session(
        "recent",
        Some(as_of() - Duration::hours(5)),
        1000.0,
        Some(5), // 12
        false,
    )];
    let report = readiness(Some(&c), &sessions);
    let total: i32 = report.contributors.iter().map(|x| x.penalty).sum();
    assert!(total > 100, "total penalty {total} should exceed 100");
    assert_eq!(report.score, 0);
    assert_eq!(report.band, ReadinessBand::Deload);
}

#[test]
fn contributors_follow_spec_table_order_and_omit_zero_penalties() {
    let mut c = perfect_checkin();
    c.sleep_minutes = 150; // 20
    c.sleep_quality = 3; // 8
    c.soreness = 1; // 6
    c.joint_pain = 1; // 10
    c.morning_fatigue = 4; // 4
    let sessions = vec![
        session(
            "chronic",
            Some(as_of() - Duration::days(14)),
            4000.0,
            None,
            false,
        ),
        session(
            "recent",
            Some(as_of() - Duration::hours(3)),
            510.0,
            Some(4),
            false,
        ),
    ];
    // Recent session is also acute volume: acute 510, chronic avg 1000
    // -> ratio 0.51 -> ACWR 5. Recent fatigue 6.
    let report = readiness(Some(&c), &sessions);
    let names: Vec<&str> = report
        .contributors
        .iter()
        .map(|x| x.name.as_str())
        .collect();
    assert_eq!(
        names,
        vec![
            "Sleep duration",
            "Sleep quality",
            "Soreness",
            "Joint pain",
            "Recent fatigue",
            "Morning fatigue",
            "ACWR",
        ]
    );
    assert_eq!(report.score, 100 - (20 + 8 + 6 + 10 + 6 + 4 + 5));
}

#[test]
fn contributor_details_do_not_repeat_the_name() {
    let mut c = perfect_checkin();
    c.sleep_quality = 3;
    c.soreness = 1;
    c.joint_pain = 2;
    c.morning_fatigue = 4;
    let report = readiness(Some(&c), &[]);
    assert!(
        !report.contributors.is_empty(),
        "expected contributors for a full check-in"
    );
    for contributor in &report.contributors {
        let name = contributor.name.to_lowercase();
        let detail = contributor.detail.to_lowercase();
        assert!(
            !detail.contains(&name),
            "{} repeats its name in detail {:?}",
            contributor.name,
            contributor.detail
        );
    }
}

#[test]
fn no_checkin_partial_uses_fatigue_and_acwr_only() {
    let report = readiness(None, &[]);
    assert!(!report.has_checkin);
    assert_eq!(report.score, 100);
    assert_eq!(report.band, ReadinessBand::Train);
    assert_eq!(report.contributors.len(), 0);

    let sessions = vec![session(
        "recent",
        Some(as_of() - Duration::hours(4)),
        1000.0,
        Some(5),
        false,
    )];
    let report = readiness(None, &sessions);
    assert!(!report.has_checkin);
    assert_eq!(penalty(&report, "Recent fatigue"), 12);
    assert_eq!(penalty(&report, "Sleep duration"), 0);
    assert!(contributor(&report, "Sleep duration").is_none());
    assert!(contributor(&report, "Joint pain").is_none());
    assert_eq!(report.score, 88);
}

#[test]
fn later_sessions_do_not_change_past_as_of_score() {
    // Baseline: a rated session 12h before as_of.
    let baseline = vec![session(
        "before",
        Some(as_of() - Duration::hours(12)),
        1000.0,
        Some(4),
        false,
    )];
    let with_later = vec![
        session(
            "before",
            Some(as_of() - Duration::hours(12)),
            1000.0,
            Some(4),
            false,
        ),
        session(
            "after",
            Some(as_of() + Duration::days(2)),
            100_000.0,
            Some(5),
            false,
        ),
    ];
    let c = perfect_checkin();
    let before = readiness(Some(&c), &baseline);
    let after = readiness(Some(&c), &with_later);
    assert_eq!(before.score, after.score);
    assert_eq!(before.band, after.band);
    assert_eq!(
        before
            .contributors
            .iter()
            .map(|x| (x.name.clone(), x.penalty))
            .collect::<Vec<_>>(),
        after
            .contributors
            .iter()
            .map(|x| (x.name.clone(), x.penalty))
            .collect::<Vec<_>>()
    );
    assert_eq!(before.score, 94); // only the before-as_of fatigue counts
}

#[test]
fn has_checkin_true_only_with_checkin() {
    assert!(readiness(Some(&perfect_checkin()), &[]).has_checkin);
    assert!(!readiness(None, &[]).has_checkin);
}

// ---------------------------------------------------------------------
// Models: sleep target default + serde, MeasurementSite strings
// ---------------------------------------------------------------------

#[test]
fn sleep_target_defaults_to_450() {
    assert_eq!(settings().sleep_target_minutes, 450);
}

#[test]
fn legacy_settings_without_sleep_target_load_with_default_450() {
    let json = serde_json::to_string(&settings()).unwrap();
    let mut value: serde_json::Value = serde_json::from_str(&json).unwrap();
    value
        .as_object_mut()
        .unwrap()
        .remove("sleep_target_minutes")
        .unwrap();
    let decoded: UserSettings = serde_json::from_str(&value.to_string()).unwrap();
    assert_eq!(decoded.sleep_target_minutes, 450);
}

#[test]
fn sleep_target_roundtrips() {
    let mut s = settings();
    s.sleep_target_minutes = 480;
    let json = serde_json::to_string(&s).unwrap();
    let decoded: UserSettings = serde_json::from_str(&json).unwrap();
    assert_eq!(decoded.sleep_target_minutes, 480);
}

#[test]
fn measurement_site_serde_uses_lowercase_site_strings() {
    let cases = [
        (MeasurementSite::Chest, "chest"),
        (MeasurementSite::Arm, "arm"),
        (MeasurementSite::Waist, "waist"),
        (MeasurementSite::Hip, "hip"),
        (MeasurementSite::Thigh, "thigh"),
        (MeasurementSite::Calf, "calf"),
    ];
    for (site, text) in cases {
        assert_eq!(serde_json::to_string(&site).unwrap(), format!("\"{text}\""));
        let decoded: MeasurementSite = serde_json::from_str(&format!("\"{text}\"")).unwrap();
        assert_eq!(decoded, site);
    }
}

#[test]
fn tracker_models_serde_roundtrip() {
    let checkin = perfect_checkin();
    let json = serde_json::to_string(&checkin).unwrap();
    let decoded: DayCheckin = serde_json::from_str(&json).unwrap();
    assert_eq!(decoded.date, checkin.date);
    assert_eq!(decoded.sleep_minutes, checkin.sleep_minutes);
    assert_eq!(decoded.morning_fatigue, checkin.morning_fatigue);
    assert_eq!(decoded.created_at, checkin.created_at);

    let log = BodyweightLog {
        date: "2026-12-15".to_string(),
        weight_lbs: 181.5,
        created_at: checkin.created_at,
    };
    let json = serde_json::to_string(&log).unwrap();
    let decoded: BodyweightLog = serde_json::from_str(&json).unwrap();
    assert_eq!(decoded.weight_lbs, log.weight_lbs);
    assert_eq!(decoded.date, log.date);

    let measurement = Measurement {
        date: "2026-12-15".to_string(),
        site: MeasurementSite::Waist,
        value_cm: 84.0,
        created_at: checkin.created_at,
    };
    let json = serde_json::to_string(&measurement).unwrap();
    let decoded: Measurement = serde_json::from_str(&json).unwrap();
    assert_eq!(decoded.site, MeasurementSite::Waist);
    assert_eq!(decoded.value_cm, 84.0);
}

// ---------------------------------------------------------------------
// Forgiving streak: at most 1 bridged inactive day, counts active only
// ---------------------------------------------------------------------

fn dates(list: &[&str]) -> BTreeSet<String> {
    list.iter().map(|s| (*s).to_string()).collect()
}

#[test]
fn streak_empty_is_zero() {
    assert_eq!(compute_streak(&dates(&[]), "2026-12-15"), 0);
}

#[test]
fn streak_today_only_is_one() {
    assert_eq!(compute_streak(&dates(&["2026-12-15"]), "2026-12-15"), 1);
}

#[test]
fn streak_consecutive_days_count_all() {
    let active = dates(&["2026-12-13", "2026-12-14", "2026-12-15"]);
    assert_eq!(compute_streak(&active, "2026-12-15"), 3);
}

#[test]
fn streak_bridges_one_inactive_day_but_counts_active_only() {
    // Today active, yesterday inactive (bridged), then two active.
    let active = dates(&["2026-12-13", "2026-12-12", "2026-12-15"]);
    assert_eq!(compute_streak(&active, "2026-12-15"), 3);
}

#[test]
fn streak_today_inactive_grace_keeps_run() {
    // Today inactive, yesterday active: run not yet broken.
    let active = dates(&["2026-12-14", "2026-12-13"]);
    assert_eq!(compute_streak(&active, "2026-12-15"), 2);
}

#[test]
fn streak_breaks_after_two_inactive_days_returning_zero() {
    // Today and yesterday inactive: a run ending there returns 0.
    let active = dates(&["2026-12-13"]);
    assert_eq!(compute_streak(&active, "2026-12-15"), 0);
}

#[test]
fn streak_double_gap_mid_run_ends_run_at_gap() {
    // Today active, then 2 inactive days: older active days not counted.
    let active = dates(&["2026-12-15", "2026-12-12", "2026-12-11"]);
    assert_eq!(compute_streak(&active, "2026-12-15"), 1);
}

#[test]
fn streak_today_inactive_then_bridge_counts_active_only() {
    // Today inactive (grace/bridge), 14th active, 13th inactive
    // (bridged), 12th active, 11th+10th inactive break. Active: 14, 12.
    let active = dates(&["2026-12-14", "2026-12-12"]);
    assert_eq!(compute_streak(&active, "2026-12-15"), 2);
}

#[test]
fn streak_crosses_month_boundary() {
    let active = dates(&["2026-11-29", "2026-11-30", "2026-12-01"]);
    assert_eq!(compute_streak(&active, "2026-12-01"), 3);
}

#[test]
fn streak_ignores_future_dates() {
    let active = dates(&["2026-12-15", "2026-12-16", "2026-12-17"]);
    assert_eq!(compute_streak(&active, "2026-12-15"), 1);
}

#[test]
fn streak_invalid_today_is_zero_not_panic() {
    assert_eq!(compute_streak(&dates(&["2026-12-15"]), "not-a-date"), 0);
    assert_eq!(compute_streak(&dates(&["garbage"]), "2026-12-15"), 0);
}

// ---------------------------------------------------------------------
// Bodyweight trend: one point per day, raw that day, avg7 trailing
// 7 days incl today, None until first log, then carried forward
// ---------------------------------------------------------------------

fn log(date: &str, weight_lbs: f64) -> BodyweightLog {
    BodyweightLog {
        date: date.to_string(),
        weight_lbs,
        created_at: Utc.with_ymd_and_hms(2026, 12, 1, 8, 0, 0).unwrap(),
    }
}

fn point<'a>(
    points: &'a [iron_core::models::BodyweightTrendPoint],
    date: &str,
) -> &'a iron_core::models::BodyweightTrendPoint {
    points.iter().find(|p| p.date == date).unwrap()
}

#[test]
fn trend_empty_logs_gives_none_points_per_day() {
    let points = bodyweight_trend(&[], "2026-12-13", "2026-12-15");
    assert_eq!(points.len(), 3);
    for p in &points {
        assert_eq!(p.weight_lbs, None);
        assert_eq!(p.avg7_lbs, None);
    }
    assert_eq!(points[0].date, "2026-12-13");
    assert_eq!(points[2].date, "2026-12-15");
}

#[test]
fn trend_avg7_math_over_trailing_window() {
    let logs = vec![
        log("2026-12-13", 180.0),
        log("2026-12-14", 182.0),
        log("2026-12-15", 184.0),
    ];
    let points = bodyweight_trend(&logs, "2026-12-13", "2026-12-15");
    assert_eq!(point(&points, "2026-12-13").weight_lbs, Some(180.0));
    assert_eq!(point(&points, "2026-12-13").avg7_lbs, Some(180.0));
    assert_eq!(point(&points, "2026-12-14").avg7_lbs, Some(181.0));
    assert_eq!(point(&points, "2026-12-15").avg7_lbs, Some(182.0));
    assert_eq!(point(&points, "2026-12-15").weight_lbs, Some(184.0));
}

#[test]
fn trend_window_is_trailing_7_days_inclusive() {
    let logs = vec![log("2026-12-03", 70.0), log("2026-12-09", 200.0)];
    // Dec 9 window [Dec 3, Dec 9] includes both: (70+200)/2 = 135.
    let points = bodyweight_trend(&logs, "2026-12-08", "2026-12-10");
    assert_eq!(point(&points, "2026-12-08").avg7_lbs, Some(70.0));
    assert_eq!(point(&points, "2026-12-09").avg7_lbs, Some(135.0));
    // Dec 10 window [Dec 4, Dec 10] excludes Dec 3.
    assert_eq!(point(&points, "2026-12-10").avg7_lbs, Some(200.0));
    assert_eq!(point(&points, "2026-12-10").weight_lbs, None);
}

#[test]
fn trend_carries_last_avg_forward_over_gaps() {
    let logs = vec![log("2026-12-01", 180.0)];
    let points = bodyweight_trend(&logs, "2026-12-01", "2026-12-15");
    assert_eq!(points.len(), 15);
    // Long after the 7-day window has emptied, avg carries forward.
    assert_eq!(point(&points, "2026-12-15").avg7_lbs, Some(180.0));
    assert_eq!(point(&points, "2026-12-15").weight_lbs, None);
    assert_eq!(point(&points, "2026-12-08").avg7_lbs, Some(180.0));
}

#[test]
fn trend_none_until_first_log() {
    let logs = vec![log("2026-12-14", 190.0)];
    let points = bodyweight_trend(&logs, "2026-12-13", "2026-12-15");
    assert_eq!(point(&points, "2026-12-13").avg7_lbs, None);
    assert_eq!(point(&points, "2026-12-14").avg7_lbs, Some(190.0));
    assert_eq!(point(&points, "2026-12-15").avg7_lbs, Some(190.0));
}

#[test]
fn trend_uses_logs_before_range_start() {
    // Log before the range but inside the trailing window counts.
    let logs = vec![log("2026-12-12", 100.0), log("2026-12-13", 110.0)];
    let points = bodyweight_trend(&logs, "2026-12-13", "2026-12-13");
    assert_eq!(points[0].avg7_lbs, Some(105.0));

    // Log long before the range (outside window) carries forward.
    let logs = vec![log("2026-12-01", 120.0)];
    let points = bodyweight_trend(&logs, "2026-12-13", "2026-12-15");
    assert_eq!(point(&points, "2026-12-13").avg7_lbs, Some(120.0));
    assert_eq!(point(&points, "2026-12-13").weight_lbs, None);
}

#[test]
fn trend_handles_unsorted_logs_and_ignores_logs_after_range() {
    let logs = vec![
        log("2026-12-20", 999.0),
        log("2026-12-14", 182.0),
        log("2026-12-13", 180.0),
    ];
    let points = bodyweight_trend(&logs, "2026-12-13", "2026-12-15");
    assert_eq!(point(&points, "2026-12-14").avg7_lbs, Some(181.0));
    // Dec 15: window excludes the Dec 20 future-relative-to-range log.
    assert_eq!(point(&points, "2026-12-15").avg7_lbs, Some(181.0));
}

#[test]
fn trend_carries_last_displayed_avg_not_recomputed_at_last_log() {
    // Dec 1=180, Dec 3=190. As Dec 1 ages out of the window the fresh
    // average rises to 190 (Dec 8/9); once the window empties (Dec 10)
    // the last *displayed* average (190) carries forward unchanged —
    // it must not jump back to the mean at the last log date (185).
    let logs = vec![log("2026-12-01", 180.0), log("2026-12-03", 190.0)];
    let points = bodyweight_trend(&logs, "2026-12-01", "2026-12-15");
    assert_eq!(point(&points, "2026-12-03").avg7_lbs, Some(185.0));
    assert_eq!(point(&points, "2026-12-07").avg7_lbs, Some(185.0));
    assert_eq!(point(&points, "2026-12-08").avg7_lbs, Some(190.0));
    assert_eq!(point(&points, "2026-12-09").avg7_lbs, Some(190.0));
    assert_eq!(point(&points, "2026-12-10").avg7_lbs, Some(190.0));
    assert_eq!(point(&points, "2026-12-10").weight_lbs, None);
    assert_eq!(point(&points, "2026-12-15").avg7_lbs, Some(190.0));
}

#[test]
fn trend_pre_range_gap_carries_last_displayed_avg_into_range() {
    // Logs before the range: Nov 20=180, Nov 22=190. By Nov 27 the
    // Nov 20 log has aged out, so the displayed average is 190; the
    // window empties Nov 29 and that 190 (not the 185 mean at the
    // last log date, Nov 22) carries into and through the range.
    let logs = vec![log("2026-11-20", 180.0), log("2026-11-22", 190.0)];
    let points = bodyweight_trend(&logs, "2026-11-28", "2026-12-02");
    assert_eq!(point(&points, "2026-11-28").avg7_lbs, Some(190.0));
    assert_eq!(point(&points, "2026-11-29").avg7_lbs, Some(190.0));
    assert_eq!(point(&points, "2026-11-29").weight_lbs, None);
    assert_eq!(point(&points, "2026-12-02").avg7_lbs, Some(190.0));
}

#[test]
fn trend_pre_range_long_gap_carries_last_displayed_avg() {
    // Last log Nov 3; its window empties Nov 10, after which the
    // displayed average (190, the Nov 3 log alone once Nov 1 aged
    // out) carries forward indefinitely — including into a range
    // that starts long afterwards.
    let logs = vec![log("2026-11-01", 180.0), log("2026-11-03", 190.0)];
    let points = bodyweight_trend(&logs, "2026-11-20", "2026-11-22");
    assert_eq!(point(&points, "2026-11-20").avg7_lbs, Some(190.0));
    assert_eq!(point(&points, "2026-11-20").weight_lbs, None);
    assert_eq!(point(&points, "2026-11-22").avg7_lbs, Some(190.0));
}

#[test]
fn trend_invalid_or_reversed_range_is_empty() {
    let logs = vec![log("2026-12-13", 180.0)];
    assert_eq!(bodyweight_trend(&logs, "2026-12-15", "2026-12-13").len(), 0);
    assert_eq!(bodyweight_trend(&logs, "bad", "2026-12-13").len(), 0);
    assert_eq!(bodyweight_trend(&logs, "2026-12-13", "bad").len(), 0);
}
