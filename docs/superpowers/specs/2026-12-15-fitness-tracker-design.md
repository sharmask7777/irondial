# IronDial Fitness Tracker (Readiness-First) — Design Spec

**Status:** Approved shape (2026-12-15); builder check complete — 7 ambiguities resolved as builder rulings (as-of scoring windows, Dart-supplied local dates for streaks, trim forwarded as route param, active-days-only streak replacing dashboard streak, morning-fatigue contributor, backfill-yes/future-no, measurements upsert by (date,site)) and incorporated below.
**Research:** `.superpowers/fitness-research-apps.md`, `.superpowers/fitness-research-platforms.md` (landscape + platform feasibility).

## Intent & Why
IronDial today only knows what happened *inside* workouts (sets, RIR, session fatigue). 2025–26's winning fitness apps converged on **adaptation loops** — log → state estimate updates → next prescription changes — and **readiness scores** (overnight signals → 0–100 → colour band → today's prescription). This spec adds that loop to IronDial offline: a daily morning check-in produces an honest, deterministic readiness score in Rust that adjusts today's training through the *existing* progression/bridge machinery, plus the body-measurement diary (bodyweight trend, measurements, forgiving streaks) that leading apps pair with training logs.

## Goals
1. Daily check-in (sleep, soreness, joint pain, fatigue, bodyweight) persisted in SQLite via Rust.
2. Deterministic readiness score 0–100 with contributor breakdown; bands Drive/Brimming (≥75), Trimmed (50–74), Deload (<50) — exact names in UI: "Train as planned", "Train trimmed", "Deload recommended".
3. One-tap Apply on dashboard mapping band → existing mechanisms: Trimmed → express today + volume trim; Deload → `forceDeload`. Never silent override; joint pain = 3 forces Deload recommendation banner regardless of band arithmetic.
4. Bodyweight as time series: daily log, 7-day rolling average trend, latest entry mirrors `UserSettings.bodyweight_lbs` (progression unchanged).
5. Measurements log (chest, arm, waist, hip, thigh, calf; canonical cm).
6. Forgiving streak (check-ins and finished workouts both count; gaps bridged, §Scoring).
7. Tracker tab UI + dashboard readiness card; settings gain sleep-target only.
8. Schema v2 migration (v1 data preserved), backup schema v2 (v1 backups still import), full TDD gates (cargo/clippy/flutter/coverage/e2e unchanged green).

## Non-Goals
- No wearable/platform sync in this build (Health Connect = phase 2 spec; HealthKit blocked until paid signing exists — see research). No accounts/backend/network (preserves offline invariant). No nutrition database/logging, no photos (needs backup-format decision; future), no social/streak-leaderboards, no AI/ML model (deterministic rules only, explainable + unit-testable), no changes to knee-safety, dial, or exercise catalog.

## Constraints (binding)
- Offline-only, local SQLite via Rust; scoring in `iron_core` (pure, deterministic, `#[cfg(test)]`-pinned); bridge exposes typed results; Dart renders + collects input only.
- Backup import stays validated+atomic; invalid tracker ranges rejected (see Data).
- Existing gates must stay green: cargo test/clippy pedantic `-D warnings`, coverage ≥90 Rust / ≥82 Dart, flutter analyze/test, integration + Maestro e2e. New code in lint/coverage scope (no generated-code exemptions for hand-written tracker code).
- Dates: check-in/bodyweight keyed by **local calendar date string** `YYYY-MM-DD` supplied by the client (device timezone); `created_at` UTC timestamp stored alongside. Readiness is **as-of a date**: `compute_readiness(checkin, sessions, settings, date, as_of)` where `as_of` is an explicit instant (bridge receives it from Dart: end-of-local-day for historic dates, now for today) — mirrors `compute_muscle_recovery(sessions, now)` style and makes the 28-day chart honest (later sessions never affect past scores). *(Builder-check ruling.)*
- Windows (all anchored at `as_of`, session timestamp = `ended_at`, completed sessions only, **deload sessions excluded** from volume sums — consistent with progression history): recent-fatigue window `[as_of−24h, as_of]` inclusive; ACWR acute `[as_of−7d, as_of]`, chronic `[as_of−28d, as_of−7d)`; ACWR contributor absent when no completed session ended before `as_of−7d` (insufficient history), chronic divisor stays 4.

## Scoring (deterministic, in new `iron_core/src/tracker.rs`)
`compute_readiness(checkin: Option<DayCheckin>, sessions: &[WorkoutSession], settings: &UserSettings, date: &str, as_of: DateTime<Utc>) -> ReadinessReport { score: u8, band: ReadinessBand, contributors: Vec<Contributor{name, penalty: i32, detail: String}>, has_checkin: bool }`, base 100, each present contributor subtracts, clamp 0..=100:

| Contributor | Rule (penalty) |
|---|---|
| Sleep duration | `deficit = max(0, settings.sleep_target_minutes − sleep_minutes)`; penalty `min(30, round(30 × deficit / sleep_target_minutes))`; 0 if no check-in |
| Sleep quality (1–5) | `(5 − quality) × 4` → 0/4/8/12/16 |
| Soreness (0–3) | `soreness × 6` → 0/6/12/18 |
| Joint pain (0–3) | `joint_pain × 10` → 0/10/20/30 (heaviest; =3 also forces Deload band) |
| Recent fatigue | most recent completed (non-deload) session with `ended_at` within 24h of `as_of` **that has `perceived_fatigue` recorded** (sessions without a rating are skipped, they don't block earlier rated ones): `max(0, (fatigue − 3)) × 6` (cap 12) |
| Morning fatigue | the check-in's own `morning_fatigue` (1–5, how fatigued you feel on waking — distinct from session fatigue; field renamed to avoid the collision): `max(0, (morning_fatigue − 3)) × 4` (cap 8) *(builder-check ruling)* |
| ACWR | acute = sum `total_volume_lbs` over `[as_of−7d, as_of]`; chronic = sum over `[as_of−28d, as_of−7d)` / 4; absent if no completed session ended before `as_of−7d`; ratio `<0.8 → 5`, `0.8–1.3 → 0`, `1.3–1.5 → 8`, `>1.5 → 15` (boundaries: 0.8/1.3 fall in the lower-penalty band as written) |

Bands: score ≥75 → `Train`; 50–74 → `Trimmed`; <50 **or** joint_pain == 3 → `Deload`. No check-in today: score computed from fatigue+ACWR only, `has_checkin=false`, UI labels it partial ("estimated — no check-in today") and prompts check-in. All boundary values pinned by tests (74/75, 49/50, joint=3 override, missing-data paths, ACWR edges 0.8/1.3/1.5).

**Forgiving streak** `compute_streak(active_dates: &BTreeSet<String>, today: &str) -> u32` (Rust): walk backwards day-by-day from today; a run continues through at most **1 consecutive inactive day** (bridged); run ends at 2 consecutive inactive days; if today is inactive but yesterday active-or-bridged, streak still counts (doesn't break until tomorrow also inactive). The returned number counts **active days in the current run only** (bridged days don't increment it); a run that ended ≥2 inactive days ago returns **0**. "Active" = check-in exists OR a finished session ended that local date. Local-date derivation is **Dart's job** (it owns the timezone): Dart passes the active-date set (check-in date strings + finished sessions' `endedAt.toLocal()` dates) and today's local date string — Rust never guesses timezones. *(Builder-check rulings.)* The dashboard's existing strict session-only streak is **replaced** by this one streak (single concept; dashboard card calls the same bridge fn). Unit-tested (bridging counts active-only, double-gap → 0, today-inactive grace).

## Data Model (schema v2, `iron_core`)
New tables (created by migration v2; `schema_migrations` v1→v2 applied idempotently on open, existing rows untouched):
- `day_checkins(date TEXT PRIMARY KEY, sleep_minutes INTEGER NOT NULL, sleep_quality INTEGER NOT NULL CHECK 1..5, soreness INTEGER NOT NULL CHECK 0..3, joint_pain INTEGER NOT NULL CHECK 0..3, morning_fatigue INTEGER NOT NULL CHECK 1..5, notes TEXT, created_at TEXT NOT NULL)`
- `bodyweight_logs(date TEXT PRIMARY KEY, weight_lbs REAL NOT NULL CHECK weight_lbs > 0 AND finite, created_at TEXT NOT NULL)`
- `measurements(date TEXT NOT NULL, site TEXT NOT NULL, value_cm REAL NOT NULL CHECK > 0 finite, created_at TEXT NOT NULL, PRIMARY KEY(date, site))` — **upsert by (date, site)** (same-day corrections replace, builder-check ruling) — sites: `chest|arm|waist|hip|thigh|calf` (serde enum `MeasurementSite`, stored as its string).
Rust types in `models.rs`: `DayCheckin`, `BodyweightLog`, `Measurement`, `MeasurementSite`, `ReadinessBand {Train, Trimmed, Deload}`, `ReadinessContributor`, `ReadinessReport`. `UserSettings` gains `sleep_target_minutes: u16` (serde default 450; settings UI stepper 360–600 in 30-min steps).
DB API (`db.rs`): `upsert_checkin(checkin, today: &str)` (validates ranges + `YYYY-MM-DD` format + **future dates rejected** (`date > today` → typed error; **backfill of past dates allowed** — builder-check ruling), `get_checkin(date)`, `list_checkins(from,to)`, `log_bodyweight(date, lbs, today)` (same date rules; upserts + mirrors latest-by-date into settings `bodyweight_lbs` in same transaction), `list_bodyweight()`, `upsert_measurement`, `list_measurements(site?)`. Validation in DB layer mirrors CHECKs (typed errors, never panic).
7-day average computed in Rust: `bodyweight_trend(logs) -> Vec<(date, Option<f64> raw, f64 avg7)>` (avg over entries within trailing 7 days, days without entries carry last avg forward for charting — define exact in plan/tests).

## Bridge API (`iron_bridge`, FRB regen required)
- `log_checkin(checkin, today)`, `get_checkin(date) -> Option<DayCheckin>`, `list_checkins(from_date, to_date) -> Vec<DayCheckin>` (feeds recent-list + 28d chart without 28 calls; *(builder-check ruling)*), `log_bodyweight(date, weight_lbs, today)`, `list_bodyweight() -> Vec<BodyweightTrendPoint>`, `upsert_measurement(measurement)`, `list_measurements()`, `compute_readiness(date, as_of) -> ReadinessReport` (Dart passes local end-of-day `as_of` for historic dates, now for today; uses stored check-in + sessions + settings), `tracker_streak(active_dates: Vec<String>, today) -> u32` (dates Dart-derived, see Streak).
- `todays_recommendation(state, express, force_deload, volume_trim: bool)`: when `volume_trim`, each entry's suggested sets = `max(2, floor(suggested_sets × 0.8))`, badge suffix or rationale note appended ("Readiness trim −20%") — exact surface (badge string) fixed in plan; bridge test pins trim math incl. min-2 floor and interaction with express+deload precedence (deload > trim > normal; express applies to planned sets before trim ratio — define order in plan/tests).
- Regen via README sequence (codegen + build_runner + 4-token freezed patch), diff-clean verified by `tool/check_codegen.sh`.

## Backup (schema v2)
`BACKUP_SCHEMA_VERSION` 1→2. Export adds `bodyweight_logs`, `checkins`, `measurements` arrays. Import: accepts v1 (missing sections → empty, settings strictness unchanged) and v2 (sections required if version==2; ranges validated: sleep_quality 1–5, soreness/joint 0–3, fatigue 1–5, weights finite >0, dates parse `YYYY-MM-DD`, unique dates/ids); REPLACE semantics + atomicity unchanged. CSV unchanged (set log only; documented).

## UI (Flutter)
- **Dashboard readiness card** above hero: states — no check-in ("Morning check-in" CTA + partial estimate if computable), band colour (green/amber/red per existing recovery palette), score, top 3 contributor lines (`Sleep 6h (−14)`), Apply button when band ≠ Train. **Apply mechanics (builder-check ruling):** a one-shot `readinessApplyProvider` (like `manualDeloadProvider`) is consumed at dashboard Start; Trimmed sets the existing express override **and** a `trim` flag; Deload sets forceDeload. Both are forwarded to the player as route params (`?trim=true` alongside existing `?express=`/`?deload=`) and forwarded again into the player's re-fetch — the dashboard preview and the actual workout can never diverge. Non-today-template fallback entries ignore trim/deload (existing documented fallback behavior). Provider `readinessProvider(date)` invalidated on check-in save / session finish / settings save (T9 lesson).
- **Check-in sheet** (modal, also from Tracker tab; editing a past entry from the Tracker list reopens it for that date — backfill allowed, future dates impossible in UI): sliders/steppers ≥48dp — sleep duration (h/min stepper), quality 1–5, soreness 0–3, joint pain 0–3, morning fatigue 1–5, bodyweight field (unit-aware via existing formatter; canonical lbs stored), notes optional. Save → `logCheckin` + `logBodyweight` (if filled), pop + refresh.
- **Tracker tab** (5th tab, icon favorite_border/insights — exact icon builder's choice): streak header (flame icon + count + "bridged rest days" honesty), readiness history bar chart (28d, fl_chart, band colours), bodyweight chart (raw dots + 7d-avg line, unit-aware), measurements list grouped by site with add-dialog (site picker + value, display cm or inch by unit: kg→cm, lbs→in via 2.54 exact), recent check-ins list (tap to edit same-day).
- **Settings**: sleep target stepper (labelled "Sleep target"); existing bodyweight scalar field becomes "latest bodyweight" display sourced from logs when present (editing it logs today's entry — keep simple: settings bodyweight field calls `logBodyweight(today)`).
- Router: add `/tracker` StatefulShell branch (tabs become 5 + fullscreen player; update smoke tests).

## Testing / Acceptance
- Rust: scoring table tests (each contributor isolated + combined + boundaries + missing-data + joint override), streak bridging/break/grace, migration v1→v2 preserves sessions/settings + idempotent reopen, bodyweight mirror txn, backup v1-import + v2-roundtrip + invalid-range/multi-section rejections leave DB unchanged, trend 7d-avg math.
- Bridge: readiness + trim tests (incl. precedence), check-in/bodyweight/measurement CRUD via api.
- Dart: readiness card states (no-checkin/partial/bands/apply actions) with fake repo; check-in sheet save flows into fake + refresh; tracker charts render from fake data; settings sleep target persists; router smoke updated (5 tabs).
- E2E: extend Maestro flow 01 or add 04_tracker (check-in save → dashboard card updates) if selectors allow without new native deps; integration test optionally asserts readiness endpoint via real bridge (dashboard card visible). Coverage gates must stay ≥ thresholds (raise if new code drops below: add tests, don't lower gates without justification).
- CI unchanged jobs must pass incl. codegen drift.

## Phasing
- **Phase 1 (this spec):** manual tracker end-to-end (Rust+bridge+UI+backup v2).
- **Phase 2 (future separate spec):** Android Health Connect read (sleep/steps/weight auto-fill check-in) with permission manifest work; iOS HealthKit only after paid signing exists. Photos likewise future (backup format decision).

## Approaches Considered
- **A (chosen): Readiness-first, manual check-in, deterministic Rust scoring, platform sync phased later.** Best differentiation/effort; zero signing/store risk; reuses progression/bridge deload+express paths.
- B: Body-metrics only (weight/measurements/photos diary) — smaller, but no adaptation loop; the research says loops retain, diaries don't differentiate.
- C: Full HealthKit+Health Connect sync first — blocked on iOS signing, largest scope, and platform stores lack sets/reps semantics anyway; deferred to phase 2 (Android part) / signing-gated (iOS part).
