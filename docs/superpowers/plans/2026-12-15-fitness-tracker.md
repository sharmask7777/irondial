# Fitness Tracker (Readiness-First) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Implementers AND reviewers: Muse Ember 1.1 (`opencode-go/muse-ember-1.1-free`, agent `general`); reviewers are fresh sessions, never the implementer.

**Goal:** Add an offline fitness tracker to IronDial: daily check-ins → deterministic Rust readiness score that adjusts today's workout, bodyweight time-series with 7-day trend, measurements, forgiving streak — shipped behind schema-v2 migration and backup-v2.

**Architecture:** Pure scoring/persistence in `iron_core` (`tracker.rs` + `db.rs` v2 + `portability.rs` v2), thin FRB bridge additions (incl. `volume_trim` param + regen), Flutter Tracker tab + dashboard readiness card + check-in sheet. Dart owns local-date derivation; Rust owns all scoring math.

**Tech Stack:** Rust (rusqlite bundled, chrono), flutter_rust_bridge =2.13.0 (regen per README incl. freezed patch), Flutter 3.50.3/Dart 3.14 (Riverpod, fl_chart existing), Maestro e2e.

**Spec:** `docs/superpowers/specs/2026-12-15-fitness-tracker-design.md` — binding; conflicts resolve against it (incl. builder-check rulings incorporated there).

## Global Constraints
- Offline-only, no backend/accounts/network; scoring deterministic in Rust, unit-tested; Dart never computes readiness.
- Bands/scores exactly per spec table (sleep duration cap 30, quality (5−q)×4, soreness ×6, joint ×10 + joint==3 forces Deload, morning fatigue (f−3)+×4 cap 8, recent session fatigue (f−3)+×6 cap 12, ACWR 5/0/8/15 at <0.8/0.8–1.3/1.3–1.5/>1.5); clamp 0..100; ≥75 Train, 50–74 Trimmed, <50 or joint==3 Deload.
- As-of semantics: windows anchored at `as_of`, `ended_at` timestamps, completed non-deload sessions only; ACWR absent if no completed session ended before `as_of−7d`.
- Future-dated check-ins/bodyweight rejected in DB layer (`date > today`); backfill allowed. Ranges: sleep_quality/morning_fatigue 1–5, soreness/joint_pain 0–3, weights finite >0.
- Backup: export always v2; import accepts v1 (tracker sections empty) and v2 (strict range/format validation, atomic REPLACE unchanged).
- Existing gates stay green and thresholds never lowered: cargo test, clippy pedantic `-D warnings`, fmt, flutter analyze/test, coverage Rust ≥90 / Dart ≥82, integration, Maestro, codegen drift (`tool/check_codegen.sh`).
- FRB regen only via README sequence (codegen + build_runner + 4-token freezed patch), diff-clean verified.

## Review Focus
- User edits a past check-in (backfill) the night before a workout: readiness for *today* must not change (as-of semantics), but streak/history must reflect the backfill — pin with tests in Tasks 1/2.
- No check-in for several days + a workout yesterday with no fatigue rating: score must be partial-but-finite (fatigue contributor absent, not zero-penalty-assumed-good) and UI must not show a confident green — Tasks 1/6 tests pin `has_checkin=false` labeling.
- Bodyweight logged in kg mode then training next day: progression BW load must use canonical lbs latest log (≈entered kg converted), never the raw entered number — Task 5/6 formatter tests pin.
- v1 backup imported into v2 app then re-exported: exported v2 must round-trip equal tracker-empty state, sessions/settings byte-stable — Task 3 test pins.
- DST/timezone edge: workout ended 23:30 local counted that local date for streak (Dart `toLocal()`), not UTC date — Task 5 test pins date derivation helper.

---

### Task 1: Tracker domain types + scoring engine (pure Rust)
**Files:** Modify `rust/crates/iron_core/src/models.rs` (add `DayCheckin`, `BodyweightLog`, `Measurement`, `MeasurementSite{Chest,Arm,Waist,Hip,Thigh,Calf}`, `ReadinessBand{Train,Trimmed,Deload}`, `ReadinessContributor{name:String,penalty:i32,detail:String}`, `ReadinessReport{score:u8,band,contributors,has_checkin}`, `BodyweightTrendPoint{date:String,weight_lbs:Option<f64>,avg7_lbs:Option<f64>}`; add `UserSettings.sleep_target_minutes: u16` serde-default 450); Create `rust/crates/iron_core/src/tracker.rs`; Test `rust/crates/iron_core/tests/tracker_test.rs`.
**Interfaces:** Produces `compute_readiness(checkin: Option<&DayCheckin>, sessions: &[WorkoutSession], settings: &UserSettings, date: &str, as_of: DateTime<Utc>) -> ReadinessReport`, `compute_streak(active_dates: &BTreeSet<String>, today: &str) -> u32`, `bodyweight_trend(logs: &[BodyweightLog], from_date: &str, to_date: &str) -> Vec<BodyweightTrendPoint>` (one point per calendar day in range; raw = log that day if any; avg7 = mean of logs in trailing 7 days incl. today, None until first log). Consumes existing `WorkoutSession` (ended_at/is_deload/perceived_fatigue/total_volume_lbs).
- [ ] Failing tests: each contributor isolated (sleep deficit cap, quality, soreness, joint, morning fatigue, recent fatigue incl. unrated-session skip), combined score clamp 0, band boundaries 75/50, joint==3 override, no-checkin partial, ACWR absent/bands/edges, as-of isolation (later session doesn't change past date score), streak (active-only counting, 1-day bridge, 2-day break→0, today-inactive grace), trend (avg math, carry-forward).
- [ ] RED (`cargo test -p iron_core --test tracker_test`), implement per spec table verbatim, GREEN + clippy pedantic clean.
- [ ] Commit `feat(core): tracker types and readiness scoring engine`.

### Task 2: Schema v2 migration + tracker persistence
**Files:** Modify `rust/crates/iron_core/src/db.rs` (migrations v1→v2: `day_checkins`, `bodyweight_logs`, `measurements` PK(date,site) per spec DDL; CRUD below); Test `rust/crates/iron_core/tests/db_test.rs` (extend) or new `tracker_db_test.rs`.
**Interfaces:** Produces `upsert_checkin(&DayCheckin, today:&str)`, `get_checkin(date)->Option<DayCheckin>`, `list_checkins(from,to)`, `log_bodyweight(date, lbs, today)` (mirror latest into settings in same txn), `list_bodyweight()`, `upsert_measurement(&Measurement)`, `list_measurements()`. Validation: date format `YYYY-MM-DD` strict parse, `date <= today`, ranges per CHECKs, finite >0 weights — typed `IronDbError` variants, never panic.
- [ ] Failing tests: fresh DB migrates to v2; v1 DB (create via raw v1 schema or migration rollback helper in test) → open migrates, sessions/settings preserved, idempotent reopen; check-in upsert/get/list + future-date rejected + bad ranges rejected; bodyweight mirror txn (latest wins, backfill older date does NOT regress settings scalar); measurement upsert same (date,site) replaces.
- [ ] RED/GREEN + full `cargo test --workspace` + clippy. Commit `feat(core): schema v2 tracker persistence`.

### Task 3: Backup v2 (export/import compat)
**Files:** Modify `rust/crates/iron_core/src/portability.rs` (`BACKUP_SCHEMA_VERSION` 2; sections `bodyweight_logs`, `checkins`, `measurements`); Test `tests/portability_test.rs` (extend).
**Interfaces:** Consumes Task 2 lists. Import accepts schema_version 1 (sections absent → empty; v1 settings strictness unchanged) and 2 (sections required when version==2). Validation: tracker ranges/dates/finite per spec, unique checkin dates/bodyweight dates/measurement (date,site); atomic REPLACE unchanged (delete+insert in one txn incl. new tables).
- [ ] Failing tests: v2 roundtrip lossless incl tracker rows; v1 fixture → import ok, tracker empty, sessions/settings equal, re-export v2 roundtrips; invalid v2 (sleep_quality 6, soreness 4, future... format-bad date, duplicate (date,site), non-finite weight) rejected with DB unchanged; missing section under v2 rejected.
- [ ] RED/GREEN workspace + clippy. Commit `feat(core): backup schema v2 with tracker sections`.

### Task 4: Bridge API + volume_trim + FRB regen
**Files:** Modify `rust/crates/iron_bridge/src/api.rs`, `rust/crates/iron_bridge/tests/bridge_test.rs`; regenerate `lib/src/rust/*` + `frb_generated.rs`.
**Interfaces:** Produces `log_checkin(state, checkin, today)`, `get_checkin(state, date)`, `list_checkins(state, from_date, to_date)`, `log_bodyweight(state, date, weight_lbs, today)`, `list_bodyweight(state)`, `upsert_measurement(state, measurement)`, `list_measurements(state)`, `compute_readiness(state, date, as_of)`, `tracker_streak(state, active_dates, today)`; modifies `todays_recommendation(state, express, force_deload, volume_trim)` — trim applies after express set-mapping: `suggested_sets = max(2, floor(suggested_sets × 0.8))`, rationale appended `Readiness trim −20%` (badge unchanged unless deload), precedence deload > trim; bridge reads check-in for `date=today(as_of local date from caller? no — readiness computed by Dart-passed as_of; trim is caller-decided bool, bridge does not auto-read readiness)`.
- [ ] Failing bridge tests: CRUD roundtrips via api; readiness reflects stored check-in; trim math (4→3? floor(3.2)=3, 3→2, min-2 floor, precedence with force_deload=true ignoring trim, express+trim interaction).
- [ ] RED, implement, regen per README (codegen + build_runner + freezed patch), `tool/check_codegen.sh` clean, `dart analyze lib` clean. Commit `feat(bridge): tracker API and volume_trim (+ regen)`.

### Task 5: Dart repository + providers + fake
**Files:** Modify `lib/providers/repository.dart`, `lib/core/weight_format.dart` (add `cmToDisplay`/`displayToCm` helpers if absent: inch = cm/2.54), `test/fake_irondial_repository.dart`.
**Interfaces:** Repository gains Task 4 functions with Dart types (`DateTime asOf`, today string param). Helper `localDateString(DateTime)` + `activeWorkoutDates(sessions)` (finished → `endedAt.toLocal()` date) in repository.dart or core/. Providers: `readinessProvider` (family by (date, asOfIso)? keep simple: `readinessTodayProvider` + `readinessForDateProvider.family` keyed by date string computing asOf=end-of-day local), `checkinsProvider` range, `bodyweightProvider`, `measurementsProvider`, `streakProvider` (derives active dates from sessions+checkins), `readinessApplyProvider` (one-shot enum state {trim, deload} consumed at start like manualDeloadProvider). Fake implements all faithfully (scoring simplified but band-consistent: fake may compute via same formula constants — document).
- [ ] Failing widget/unit tests: localDateString/at-midnight derivation (23:30 local → same local date), streak provider with fake sessions+checkins incl DST-irrelevant string math, apply provider one-shot consumption semantics.
- [ ] RED/GREEN (flutter analyze + test). Commit `feat(app): tracker repository, providers and fake`.

### Task 6: Dashboard readiness card + check-in sheet
**Files:** Create `lib/features/tracker/checkin_sheet.dart`; Modify `lib/features/dashboard/dashboard_screen.dart`, `lib/providers/repository.dart` (providers if not done in 5 — fold here if cleaner, keep task boundaries honest in report).
**Interfaces:** Consumes Task 5 providers. Card states: no-checkin (CTA + partial label), bands + top-3 contributors, Apply (sets apply provider + express override route params `?trim=` on start — mirror `?deload=`), joint==3 warning copy. Sheet: fields per spec (sleep stepper h/min, quality/soreness/joint/morning-fatigue steppers, bodyweight unit-aware, notes), save→logCheckin+logBodyweight(today), errors surfaced via BridgeError.message.
- [ ] Failing widget tests: card renders Train/Trimmed/Deload sample states from fake, Apply Trimmed → started session route carries trim and player fetch receives volumeTrim (fake records), no-checkin CTA opens sheet, sheet save persists via fake (sleep target respected later in scoring display), joint=3 shows warning.
- [ ] RED/GREEN analyze+test. Commit `feat(app): dashboard readiness card and check-in sheet`.

### Task 7: Tracker tab + settings + streak replacement
**Files:** Create `lib/features/tracker/tracker_screen.dart`; Modify `lib/app/router.dart` (5th shell tab `/tracker`), `lib/features/settings/settings_screen.dart` (sleep target stepper; bodyweight field → log today's), dashboard weekly card (replace strict streak with tracker streak provider).
**Interfaces:** Consumes Tasks 5–6. Screen: streak header, 28d readiness bars (per-date compute_readiness with end-of-day asOf; band colors; tap day → detail sheet of contributors), bodyweight chart (raw dots + avg7 line, unit-aware), measurements grouped list + add/edit dialog (site, date=today or picked from list entry, value display-unit→cm on save), recent check-ins list (tap → sheet edit/backfill).
- [ ] Failing widget tests: tracker renders fake charts data labels, measurement add persists (fake capture, cm conversion lbs-mode inch input→cm stored), sleep target stepper saves, dashboard streak now forgiving (fake: gap day doesn't reset), 5-tab navigation smoke.
- [ ] RED/GREEN analyze+test; update app_smoke_test. Commit `feat(app): tracker tab, settings and forgiving streak`.

### Task 8: E2E + integration + full gates
**Files:** Modify `integration_test/app_flow_test.dart` (add readiness check-in step), `.maestro/04_tracker.yaml` (new flow: check-in save → dashboard card shows band), run existing flows unaffected; `CONTRIBUTING.md`/README notes if thresholds change (raise, never lower, if coverage shifts).
**Interfaces:** Consumes all prior. Maestro 04 self-contained: launch → Tracker tab → morning check-in → save → Today tab asserts readiness card/score text. Integration: real bridge check-in via UI sheet, assert dashboard card band text.
- [ ] Failing-first where feasible (new test code), then: `tool/check_all.sh --full`, integration macos run, maestro local Android (and iOS if time permits — at minimum Android local + CI), `tool/check_codegen.sh`.
- [ ] Commit `test(e2e): tracker flows and integration coverage`. Report gate table.

### Task 9: Whole-branch review + finish
- Dispatch whole-branch reviewer (Muse Ember) over `main..HEAD`; fix wave if findings; merge via PR to main (CI green incl. new Maestro flow + Release run creates v0.1.0+N with tracker).
