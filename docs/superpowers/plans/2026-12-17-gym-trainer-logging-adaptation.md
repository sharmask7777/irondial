# Gym-Trainer Logging & Adaptive Coaching Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Upgrade IronDial from a flat set-summary logger into a responsive gym trainer with one-tap rep/burst + intra-set break logging (Option A), non-blocking over-rest tracking, auto-detected drop sets, per-segment analytics, mid-workout Set `k+1` adaptation, full-rotation deloads, and session-to-session progression across weights, reps, and sets.

**Architecture:** Extend `iron_core` (`models`, `db` `SCHEMA_V3`, `portability` v3, `analytics`, `recovery`, `progression`) so all persistence, drop-set classification, per-segment math, mid-workout adaptation (`adapt_next_set`), and training-week deload logic live deterministically in Rust. Expose typed structs and endpoints through `iron_bridge` (`api.rs` + FRB regen + 4-token `freezed` patch) and `IronDialRepository`, then upgrade `WorkoutPlayerScreen`, `RestTimerDrawer`, `HistoryScreen`, and `DashboardScreen` to render the Option A flow, single trainer advice banner, live isometric hold timer, and swap/bodyweight fixes.

**Tech Stack:** Rust (`iron_core`, `iron_bridge`, `rusqlite`, `serde`, `chrono`), Flutter/Dart (`flutter_riverpod`, `flutter_rust_bridge` 2.13.0, `freezed`), SQLite (`SCHEMA_V3`).

**Spec:** [docs/superpowers/specs/2026-12-17-gym-trainer-logging-adaptation-design.md](file:///Users/shaleensharma/workplace/gemini_ws/irondial/.worktrees/feat-gym-trainer-experience/docs/superpowers/specs/2026-12-17-gym-trainer-logging-adaptation-design.md)

## Global Constraints

- Offline-only, local SQLite via Rust; all progression, mid-workout adaptation, analytics, and validation logic live in `iron_core`, typed results cross `iron_bridge`, and Dart renders UI and collects input only.
- `KneeLoad::None` stays the only variant on `ExerciseDefinition.knee_load`; no changes to seeded exercise catalog or equipment profile (PowerBells `5–52.5 lbs`, bench, TS100 dip bar).
- Dip-bar total load remains capped/warned at `DIP_BAR_MAX_LOAD_LBS` (`286.6 lbs`).
- `SCHEMA_V3` migration must preserve all `v1`/`v2` rows without data loss; `portability.rs` must remain atomic/validated and accept `v1`, `v2`, and `v3` backups.
- Quality gates (`tool/check_all.sh --full`, `tool/check_codegen.sh`, Rust `clippy --all-targets -- -D warnings`, `flutter analyze`, coverage thresholds) must remain green.
- After any `flutter_rust_bridge_codegen generate` / `build_runner` run, re-apply the 4-token `freezed` patch in `lib/src/rust/api.freezed.dart` (remove `final` from the four `BridgeError_*` factory constructors).

## Review Focus

1. **Legacy `v1`/`v2` data with empty `rep_segments`:** Progression, analytics (`session_tonnage`, `best_estimated_1rm`), `update_set`, and UI set formatting must treat `rep_segments.is_empty()` identically to 1 unbroken segment `{ weight_lbs, added_weight_lbs, reps, failed_reps: 0, break_after_sec: None }` without panics or zeroing out sets.
2. **Bodyweight exercises with unset `bodyweight_lbs == 0.0`:** `WorkoutPlayerScreen`, `HistoryScreen._setLine`, and `analytics.rs` must branch on `LoadType::IsometricSeconds` vs. `LoadType::Bodyweight`—never `weight_lbs == 0.0`—so dips/push-ups never render as `"10s"`.
3. **Mid-set weight drops (`[30 lb × 5, 20 lb × 5]`) and trailing drop sets:** `best_estimated_1rm` and `setIsPR` must compute per-segment Epley 1RM (`max(35.0, 23.33) = 35.0`, never `30 × (1 + 10/30) = 40.0`), and progression must credit only the top-weight opening prefix without bumping on total reps or regressing to `20 lb`.
4. **Trailing intra-set break timer & timer lifecycle on `FINISH SET → NEXT SET` / `Discard`:** Finishing a set must discard any unfollowed trailing intra-set break clock (no phantom `break_after_sec` on the last segment), and switching exercises or discarding must cancel active break/hold/rest timers cleanly.
5. **Partial deload rotation (`1` of `N` deload sessions completed):** `should_suggest_deload` must stay `true` across all `rotation_length` sessions in the active split (`4` on `FourDay`, `3` on `ThreeDay`) and reset cleanly to Week 1 (`false`) once the full deload rotation finishes without re-triggering on pre-deload stalled sessions.

---

### Task 1: Domain Models, `SCHEMA_V3` Migration & Backup Portability (`iron_core`)

**Files:**
- Modify: `rust/crates/iron_core/src/models.rs`
- Modify: `rust/crates/iron_core/src/lib.rs`
- Modify: `rust/crates/iron_core/src/db.rs`
- Modify: `rust/crates/iron_core/src/portability.rs`
- Test: `rust/crates/iron_core/tests/models_test.rs`
- Test: `rust/crates/iron_core/tests/db_test.rs`
- Test: `rust/crates/iron_core/tests/portability_test.rs`

**Interfaces:**
- Produces (`iron_core::models`):
  - `pub enum SetType { Warmup, Working, DropSet }` (`#[serde(rename_all = "snake_case")]`, `#[derive(Default)]` -> `Working`, serializing as `"warmup"`, `"working"`, `"drop_set"`).
  - `pub struct RepSegment { pub weight_lbs: f64, pub added_weight_lbs: Option<f64>, pub reps: u32, pub failed_reps: u32, pub break_after_sec: Option<u32> }`
  - `pub struct LoggedSet` extended with `#[serde(default)]` fields: `pub set_type: SetType`, `pub added_weight_lbs: Option<f64>`, `pub rest_before_sec: Option<u32>`, `pub set_duration_sec: Option<u32>`, `pub rep_segments: Vec<RepSegment>`, plus helper `pub fn effective_segments(&self) -> Vec<RepSegment>`.
  - `pub struct SetTarget { pub set_number: u8, pub weight_lbs: f64, pub added_weight_lbs: Option<f64>, pub rep_min: u16, pub rep_max: u16, pub target_reps: u16, pub target_rir: u8, pub rest_seconds: u32, pub tempo: String }`
  - `pub struct NextSetAdjustment { pub suggested_weight_lbs: f64, pub suggested_added_weight_lbs: Option<f64>, pub suggested_reps: u16, pub suggested_rest_sec: u32, pub advice: String }`
  - `pub struct NextTargetRecommendation` extended with `pub suggested_added_weight_lbs: Option<f64>`, `pub advice: String`, `pub set_targets: Vec<SetTarget>`.
- Produces (`iron_core::db::IronDb`):
  - `MIGRATION_V3: i64 = 3` (`ALTER TABLE logged_sets ADD COLUMN ...` for `set_type`, `added_weight_lbs`, `rest_before_sec`, `set_duration_sec`, `rep_segments_json`).
  - `pub fn update_set_segments(&self, set_id: &str, rep_segments: &[RepSegment], added_weight_lbs: Option<f64>, set_type: SetType, rir: u8) -> IronDbResult<LoggedSet>` (keeps legacy `update_set` intact for existing callers/tests and returns the updated `LoggedSet`).

- [ ] **Step 1: Write failing tests in `models_test.rs`, `db_test.rs`, and `portability_test.rs`**

Add tests pinning:
- `legacy_logged_set_json_without_v3_fields_deserializes_with_effective_segments`: deserializing a v1/v2 `LoggedSet` JSON string populates `set_type == Working` (or `Warmup` when `is_warmup: true`), empty `rep_segments`, and `effective_segments()` returns 1 unbroken `RepSegment { weight_lbs: 30.0, added_weight_lbs: None, reps: 8, failed_reps: 0, break_after_sec: None }`.
- `v2_to_v3_migration_preserves_sets_and_persists_segments_and_rest`: opens a v2 DB, runs `migrate()`, inserts a multi-segment set (`rep_segments` `[25 lb × 3 (break 12s), 25 lb × 2]`, `rest_before_sec: Some(95)`, `set_duration_sec: Some(42)`, `added_weight_lbs: Some(10.0)`), reopens DB, and asserts all v3 fields survive round-trip and `update_set` recomputes `weight_lbs` and `reps` from edited `rep_segments` without wiping breaks.
- `v1_and_v2_backups_import_into_v3_and_export_v3_roundtrip`: imports existing v1/v2 backup fixtures cleanly, rejects malformed `rep_segments` (non-finite weight, negative weight, invalid `set_type`), exports `schema_version == 3`, and re-imports losslessly; `export_csv` includes `set_type`, `added_weight_lbs`, `rest_before_sec`, `set_duration_sec`, and `rep_segments`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml -p iron_core --tests`
Expected: FAIL (missing `SetType`, `RepSegment`, `SetTarget`, `NextSetAdjustment`, and v3 columns).

- [ ] **Step 3: Implement model additions in `models.rs` and re-export in `lib.rs`**

Add `SetType`, `RepSegment`, `SetTarget`, `NextSetAdjustment`, extend `LoggedSet` (with `effective_segments(&self) -> Vec<RepSegment>` and `normalized(&self)` keeping `is_warmup == (set_type == SetType::Warmup)` and syncing `weight_lbs`/`reps` when `rep_segments` is non-empty), and extend `NextTargetRecommendation`. Use `#[serde(default)]` on all new `LoggedSet` / `NextTargetRecommendation` fields so legacy JSON deserializes cleanly.

- [ ] **Step 4: Implement `MIGRATION_V3` and SQLite CRUD updates in `db.rs`**

Add `MIGRATION_V3 = 3` adding `set_type TEXT NOT NULL DEFAULT 'working'`, `added_weight_lbs REAL`, `rest_before_sec INTEGER`, `set_duration_sec INTEGER`, and `rep_segments_json TEXT NOT NULL DEFAULT '[]'` to `logged_sets`. Handle `set_type` consistency on `log_set` (`is_warmup` synced to `set_type == SetType::Warmup`; if `rep_segments` is non-empty, derive `reps` sum and `weight_lbs` from `rep_segments[0]`). Add `update_set_segments` (recomputing `weight_lbs` and `reps` atomically from `rep_segments`, preserving `exercise_id`, `set_number`, and `Warmup` immutability, and returning the updated `LoggedSet`).

- [ ] **Step 5: Implement backup `schema_version == 3` in `portability.rs`**

Bump `export_backup` to `schema_version: 3`; allow `schema_version` `1 | 2 | 3` in `import_backup`; validate `rep_segments` weights (finite, `>= 0.0`), `added_weight_lbs` (finite, `>= 0.0`), and `set_type` consistency; extend `export_csv` columns.

- [ ] **Step 6: Run `iron_core` tests to verify Task 1 passes**

Run: `cargo test --manifest-path rust/Cargo.toml -p iron_core`
Expected: PASS across `models_test`, `db_test`, `portability_test`, and all existing tests.

- [ ] **Step 7: Commit**

```bash
git add rust/crates/iron_core/src/models.rs rust/crates/iron_core/src/lib.rs rust/crates/iron_core/src/db.rs rust/crates/iron_core/src/portability.rs rust/crates/iron_core/tests/
git commit -m "feat(core): add rep segments, rest persistence, and schema v3 migration"
```

---

### Task 2: Per-Segment Analytics & Muscle Recovery (`iron_core`)

**Files:**
- Modify: `rust/crates/iron_core/src/analytics.rs`
- Modify: `rust/crates/iron_core/src/recovery.rs`
- Test: `rust/crates/iron_core/tests/recovery_analytics_test.rs`

**Interfaces:**
- Consumes: `LoggedSet::effective_segments()`, `SetType`, `LoadType` from `iron_core::models`.
- Preserves public signatures of `estimate_1rm`, `best_estimated_1rm`, `session_tonnage`, `total_hold_seconds`, `weekly_muscle_sets_from_sets`, `compute_muscle_recovery_from_sets`.

- [ ] **Step 1: Write failing tests in `recovery_analytics_test.rs`**

Add tests pinning:
- `test_session_tonnage_sums_rep_segments_for_drop_set`: `[30.0 lb × 5, 20.0 lb × 5]` on `DumbbellPerHand` (`×2`) yields `(30*5 + 20*5) * 2 = 500.0` (not `30*10*2 = 600.0`), and a trailing `SetType::DropSet` counts toward tonnage while `SetType::Warmup` is excluded.
- `test_best_estimated_1rm_evaluates_per_segment_and_skips_bodyweight_zero`: `[30.0 lb × 5, 20.0 lb × 5]` returns `estimate_1rm(30.0, 5) = 35.0` (never `30 × (1 + 10/30) = 40.0`); `Bodyweight` sets with `weight_lbs == 0.0` never crash or fake 1RM, and `IsometricSeconds` sets are skipped.
- `test_weekly_sets_and_recovery_include_dropsets_and_exclude_warmups`: `DropSet` counts as `1.0` primary / `0.5` secondary muscle set and triggers fatigue decay; `Warmup` is excluded.

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml -p iron_core --test recovery_analytics_test`
Expected: FAIL (currently multiplies flat `set.weight_lbs * set.reps`).

- [ ] **Step 3: Update `analytics.rs` and `recovery.rs` to iterate `effective_segments()` and check `set_type != SetType::Warmup`**

In `session_tonnage`, iterate `set.effective_segments()` and sum `seg.weight_lbs * f64::from(seg.reps) * multiplier`. In `best_estimated_1rm`, iterate `set.effective_segments()`, skip `seg.weight_lbs <= 0.0 || seg.reps == 0` and `IsometricSeconds`, and take max `estimate_1rm(seg.weight_lbs, seg.reps)`. In `weekly_muscle_sets_from_sets` and `compute_muscle_recovery_from_sets`, skip `set.set_type == SetType::Warmup || set.is_warmup`.

- [ ] **Step 4: Run tests to verify Task 2 passes**

Run: `cargo test --manifest-path rust/Cargo.toml -p iron_core --test recovery_analytics_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add rust/crates/iron_core/src/analytics.rs rust/crates/iron_core/src/recovery.rs rust/crates/iron_core/tests/recovery_analytics_test.rs
git commit -m "feat(core): compute tonnage, 1RM, and recovery per rep segment"
```

---

### Task 3: Adaptive Coaching Engine, `adapt_next_set`, & Full-Rotation Deload (`iron_core::progression`)

**Files:**
- Modify: `rust/crates/iron_core/src/progression.rs`
- Modify: `rust/crates/iron_core/src/lib.rs`
- Test: `rust/crates/iron_core/tests/progression_test.rs`

**Interfaces:**
- Consumes: `LoggedSet`, `RepSegment`, `SetType`, `SetTarget`, `NextSetAdjustment`, `NextTargetRecommendation`, `WorkoutSession`, `UserSettings`, `ExerciseDefinition`, `PlannedExercise` from `iron_core::models`.
- Produces (`iron_core::progression` & re-exported in `iron_core::lib`):
  - `pub struct TrainingWeekState { pub current_week: u32, pub is_deload_cycle_active: bool, pub deload_sessions_completed_in_cycle: u32, pub rotation_length: u32 }`
  - `pub fn recommend_next_target(exercise: &ExerciseDefinition, planned: &PlannedExercise, history_sessions: &[Vec<LoggedSet>], is_deload: bool, settings: &UserSettings, now: DateTime<Utc>) -> NextTargetRecommendation` *(Note: `history_sessions` ordered most-recent completed non-deload session first; each inner `Vec<LoggedSet>` is one session's sets).*
  - `pub fn adapt_next_set(exercise: &ExerciseDefinition, next_target: &SetTarget, logged_set: &LoggedSet, settings: &UserSettings) -> NextSetAdjustment`
  - `pub fn training_week_state(sessions: &[WorkoutSession], settings: &UserSettings) -> TrainingWeekState`
  - `pub fn should_suggest_deload(sessions: &[WorkoutSession], settings: &UserSettings) -> bool`
  - `pub fn auto_classify_set(set: &mut LoggedSet, prior_working_sets: &[LoggedSet])` (auto-tags `SetType::DropSet` when a non-warmup set's top weight is strictly below the session's established working weight for the same exercise).

- [ ] **Step 1: Write failing tests in `progression_test.rs`**

Update existing tests to the new `recommend_next_target` signature (passing `&[history]` + `now`) and add tests pinning every spec rule:
- `test_ignores_dropsets_and_uses_modal_top_weight_instead_of_last_set`: `Set 1–3: 35 lb × 9,9,8` + `Set 4: 20 lb × 12` (`DropSet`) keeps `suggested_weight_lbs == 35.0` (not `20.0`).
- `test_requires_full_target_sets_before_level_up`: 1 logged set of `10 @ RIR 1` on a `4`-set exercise does NOT bump weight.
- `test_mid_set_weight_drop_credits_top_prefix_only`: `[30 lb × 5, 20 lb × 5]` does not count as `10` unbroken reps at `30 lb`.
- `test_intra_set_breaks_hold_weight_with_consolidate_advice`: `6 + [15s] + 4 = 10` holds weight at `25.0` and emits unbroken-consolidation `advice`.
- `test_rest_above_150pct_holds_weight_and_short_rest_avoids_stall`: `rest_before_sec == 150` on `90s` planned holds weight; `rest_before_sec == 50` avoids `HOLD & RECOVER`.
- `test_per_set_targets_reflect_natural_fatigue_and_adaptive_sets`: `[10, 9, 8]` produces `set_targets` `[10, 10, 9]` (not `[9, 9, 9]`); `avg_rir >= 2` across all sets ramps `suggested_sets` `+1` (up to `5`); `avg_rir == 0` with `>30%` drop-off trims `-1` set (floor `2`).
- `test_large_dial_jump_requires_rir2_or_two_sessions`: `25 -> 30 lb` (`20%` jump) holds after 1 session at `RIR 1`, bumps after 2 consecutive sessions or `RIR >= 2`.
- `test_ceiling_52_5_progresses_through_tiers_across_sessions`: consecutive qualifying sessions at `52.5 lb` advance `4-1-1-0` -> `+2s pause` -> expanded `rep_max + 2..4` -> `+1 set` -> cluster density, changing `advice` and `set_targets` at each tier.
- `test_bodyweight_added_load_persisted_and_progressed`: `added_weight_lbs: Some(10.0)` carries forward (`suggested_added_weight_lbs == Some(10.0)`), and `4 × rep_max @ RIR >= 1` suggests `+2.5 lb` (clamped at `DIP_BAR_MAX_LOAD_LBS`).
- `test_detraining_after_14_days_steps_down_one_notch`: session `15` days before `now` steps down `-1` dial notch (or `-1` set on bodyweight) with ease-in `advice`.
- `test_adapt_next_set_auto_drops_on_failure_and_adds_rest_on_breaks`: `RIR 0` with `reps < rep_min` steps Set `k+1` weight `-1` dial notch (`-2.5 lb` added load for bodyweight); `rep_segments.len() > 1` with `reps >= rep_min` keeps weight and adds `+30s` `suggested_rest_sec` with single-line `advice`.
- `test_deload_uses_training_weeks_and_stays_active_for_full_rotation`: `24` completed non-deload sessions (`FourDay`) triggers deload; `1` completed `is_deload` session keeps `should_suggest_deload == true`; completing all `4` deload sessions resets `current_week == 1` and `should_suggest_deload == false`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml -p iron_core --test progression_test`
Expected: FAIL.

- [ ] **Step 3: Implement the upgraded progression, `adapt_next_set`, `auto_classify_set`, `training_week_state`, and `should_suggest_deload` in `progression.rs`**

Structure `progression.rs` cleanly into focused private helpers:
- `extract_session_working_stats` (top-weight prefix evaluation for `rep_segments`, modal working weight, set completion ratio, rest ratio, rep drop-off %, ceiling qualification).
- `build_set_targets` (per-set progressive rep/tempo targets + adaptive `suggested_sets` + single concise `advice` string).
- `ceiling_tier_for_history` (pure multi-session count at `dial_max`).
- `bodyweight_recommendation` (reads `added_weight_lbs`, progresses reps -> sets up to 4 -> `+2.5/+5 lb` added load).
- `adapt_next_set` (mid-workout Set `k+1` weight drop `-1` notch on `RIR 0 < rep_min`, or `+30s` rest on intra-set breaks).
- `training_week_state` & `should_suggest_deload` (`rotation_length = if ThreeDay { 3 } else { 4 }`; full deload rotation completion tracking).

- [ ] **Step 4: Run tests to verify Task 3 passes**

Run: `cargo test --manifest-path rust/Cargo.toml -p iron_core`
Expected: PASS across all `iron_core` unit and integration tests.

- [ ] **Step 5: Commit**

```bash
git add rust/crates/iron_core/src/progression.rs rust/crates/iron_core/src/lib.rs rust/crates/iron_core/tests/progression_test.rs
git commit -m "feat(core): add adaptive progression, adapt_next_set, and full-rotation deload"
```

---

### Task 4: Bridge Facade, FRB Codegen, `IronDialRepository`, & Fake Repository

**Files:**
- Modify: `rust/crates/iron_bridge/src/api.rs`
- Modify: `rust/crates/iron_bridge/src/lib.rs`
- Regenerate: `rust/crates/iron_bridge/src/frb_generated.rs`, `lib/src/rust/*` (with 4-token `freezed` patch on `lib/src/rust/api.freezed.dart`)
- Modify: `lib/providers/repository.dart`
- Modify: `test/fake_irondial_repository.dart`
- Test: `rust/crates/iron_bridge/tests/bridge_test.rs`

**Interfaces:**
- Consumes: `iron_core` models, `db`, `progression` (`recommend_next_target`, `adapt_next_set`, `auto_classify_set`, `training_week_state`, `TrainingWeekState`).
- Produces (`iron_bridge::api` & `IronDialRepository`):
  - `pub fn log_set(state: &AppState, mut set: LoggedSet) -> BridgeResult<LoggedSet>` (runs `auto_classify_set` against prior session working sets for that exercise, persists, and returns the stored `LoggedSet` so Dart sees its classified `set_type`).
  - `pub fn update_set(state: &AppState, set_id: String, rep_segments: Vec<RepSegment>, added_weight_lbs: Option<f64>, set_type: SetType, rir: u8) -> BridgeResult<LoggedSet>`
  - `pub fn recommendation_for_exercise(state: &AppState, exercise_id: String, exercise_order: u32, express: bool, force_deload: bool, volume_trim: bool) -> BridgeResult<NextTargetRecommendation>` (solves the swap weight bug!)
  - `pub fn adapt_next_set(state: &AppState, exercise_id: String, next_target: SetTarget, logged_set: LoggedSet) -> BridgeResult<NextSetAdjustment>`
  - `pub fn training_week_state(state: &AppState) -> BridgeResult<TrainingWeekState>`
  - Updated `todays_recommendation_impl`: passes multi-session history (`history_sessions_for(&details, &planned.exercise_id)`) and `Utc::now()` to `recommend_next_target`, applies `volume_trim` across `set_targets` + `suggested_sets` (`>= 2`), and preserves exercise-1 warmup gating.

- [ ] **Step 1: Write failing tests in `rust/crates/iron_bridge/tests/bridge_test.rs`**

Add tests pinning:
- `test_bridge_log_set_auto_classifies_dropset_and_returns_it`: logging `30×8, 30×8` then `20×10` returns `set_type == DropSet` on Set 3 and `todays_recommendation` recommends `30 lb` (not `20 lb`).
- `test_bridge_recommendation_for_swapped_exercise_uses_candidate_history`: swapping to `seated_front_raise` fetches its own `12.5 lb` history instead of `30 lb` from `seated_db_ohp`.
- `test_bridge_adapt_next_set_and_training_week_state`: `adapt_next_set` returns `-1` notch on `RIR 0` failure, and `training_week_state` reports training weeks + remaining deload rotation status.
- `test_bridge_update_set_preserves_segments_and_recomputes_tonnage`: editing segments updates `reps`, `weight_lbs`, and `finish_session` tonnage.

- [ ] **Step 2: Run bridge tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml -p iron_bridge`
Expected: FAIL.

- [ ] **Step 3: Implement FRB mirrors, updated endpoints, and new endpoints in `rust/crates/iron_bridge/src/api.rs` and `lib.rs`**

Add `#[frb(mirror(...))]` for `SetType`, `RepSegment`, `SetTarget`, `NextSetAdjustment`, `TrainingWeekState`, and update mirrors for `LoggedSet` and `NextTargetRecommendation`. Wire `history_sessions_for(&details, exercise_id)` (all completed non-deload sessions containing a `Working` set for `exercise_id`, newest first), `auto_classify_set` in `log_set`, `db.update_set_segments(...)` inside `api::update_set`, `recommendation_for_exercise`, `adapt_next_set`, and `training_week_state`.

- [ ] **Step 4: Run FRB codegen + `build_runner` + apply the 4-token `freezed` patch**

Run:
```sh
export PATH="$HOME/flutter/bin:$HOME/.cargo/bin:$PATH"
flutter_rust_bridge_codegen generate
dart run build_runner build --delete-conflicting-outputs
```
Edit `lib/src/rust/api.freezed.dart` to remove `final` from the 4 `BridgeError_*` factory constructors (`BridgeError_Db`, `BridgeError_Portability`, `BridgeError_LockPoisoned`, `BridgeError_InvalidInput`).

- [ ] **Step 5: Update `lib/providers/repository.dart` and `test/fake_irondial_repository.dart`**

Update `IronDialRepository`, `RustIronDialRepository`, and `FakeIronDialRepository` to implement `logSet` returning `LoggedSet`, segment-aware `updateSet`, `recommendationForExercise`, `adaptNextSet`, and `trainingWeekState`. Fix all existing Dart call sites if any signature changed so `dart analyze` compiles cleanly.

- [ ] **Step 6: Verify Rust bridge tests and `dart analyze`**

Run:
```sh
export PATH="$HOME/flutter/bin:$HOME/.cargo/bin:$PATH"
cargo test --manifest-path rust/Cargo.toml
dart analyze lib test
```
Expected: Rust tests PASS and `dart analyze` reports zero issues on `api.dart`, `repository.dart`, `fake_irondial_repository.dart`.

- [ ] **Step 7: Commit**

```bash
git add rust/crates/iron_bridge/ lib/src/rust/ lib/providers/repository.dart test/fake_irondial_repository.dart
git commit -m "feat(bridge): expose segment logging, adapt_next_set, and training week APIs"
```

---

### Task 5: Option A Rep/Break Logger, Live Hold Timer, Non-Blocking Rest Bar & Swap/Bodyweight Fixes (`WorkoutPlayerScreen` & `RestTimerDrawer`)

**Files:**
- Modify: `lib/widgets/rest_timer_drawer.dart`
- Modify: `lib/features/workout_player/workout_player_screen.dart`
- Test: `test/dashboard_player_test.dart`
- Test: `test/task10_screens_test.dart`

**Interfaces:**
- Consumes: `IronDialRepository` (`logSet`, `updateSet`, `recommendationForExercise`, `adaptNextSet`), `SetTarget`, `RepSegment`, `SetType`, `NextSetAdjustment`.
- Produces:
  - Updated `RestTimerDrawer` supporting non-blocking rest bar mode, over-rest count-up past `0:00` (chime + haptic once at `0:00`, then `+0:01`, `+0:15`…), `elapsedSeconds` reporting, and conditional `onNext` visibility only on final set.
  - Updated `WorkoutPlayerScreen` implementing Option A in-set timeline + pre-filled `(Weight, Reps)` entry + `1/2/3/5` quick presets + `LOG REP(S) & START BREAK` + `FINISH SET → NEXT SET` + single `advice` banner + live isometric stopwatch + swap recommendation lookup + segment-aware `_openEditSet`.

- [ ] **Step 1: Write failing widget tests in `test/dashboard_player_test.dart` and `test/task10_screens_test.dart`**

Add tests pinning:
- `option_a_logs_rep_segments_with_intra_set_break_and_discards_trailing_clock`: tapping `LOG REP(S) & START BREAK` twice with simulated time gap between them shows the timeline chips `[25 lb × 3] · ⏱ Ns · [25 lb × 2]`, starts the break counter, and tapping `FINISH SET → NEXT SET` saves `repSegments` with `breakAfterSec` on segment 1 and `null` on segment 2.
- `straight_set_finish_logs_single_unbroken_segment_in_one_tap`: tapping `FINISH SET → NEXT SET` directly without intra-set taps logs 1 unbroken `RepSegment`.
- `rest_bar_stays_non_blocking_counts_up_over_rest_and_shows_current_exercise_next_set`: after Set 1 of 4, `"Next Up"` shows Set 2 of the *current* exercise (not next exercise), `PowerBellDial`/rep controls stay visible, timer counts into `+0:05` after `0:00` without auto-dismissing, and Set 2 records `restBeforeSec`.
- `mid_workout_failure_drops_next_set_weight_and_updates_advice`: logging Set 1 at `RIR 0` below `repMin` updates Set 2's pre-filled weight `-1` dial notch and displays the new one-line `advice`.
- `isometric_live_hold_timer_logs_exact_seconds`: `Start Hold` -> advance clock `33s` -> `Stop` sets `33s` and logs `33` reps with `setDurationSec: 33`.
- `swap_loads_swapped_exercise_recommendation_and_unset_bw_never_shows_seconds`: swapping `seated_db_ohp` -> `seated_front_raise` calls `recommendationForExercise('seated_front_raise')` and updates pre-filled weight; bodyweight exercise with `bodyweightLbs == 0` renders `BW + 0 lb` (never `"10s"`).
- `edit_set_preserves_and_edits_segments`: opening `_openEditSet` on a multi-segment set lets you adjust segment reps without erasing breaks and calls `updateSet`.

- [ ] **Step 2: Run Flutter tests to verify they fail**

Run: `export PATH="$HOME/flutter/bin:$PATH" && flutter test test/dashboard_player_test.dart test/task10_screens_test.dart`
Expected: FAIL.

- [ ] **Step 3: Upgrade `lib/widgets/rest_timer_drawer.dart`**

Keep chime/haptic once when `_remaining` hits `0`, then switch to `_overtimeSeconds++` (`+0:01`, …) instead of calling `onComplete` to auto-dismiss. Expose `elapsedRestSeconds` (`(durationSeconds - _remaining).max(0) + _overtimeSeconds`, adjusting cleanly when `-15s`/`+15s` is pressed) and support compact non-blocking bar presentation + `showNextExerciseButton` flag.

- [ ] **Step 4: Upgrade `lib/features/workout_player/workout_player_screen.dart`**

Implement:
1. Per-exercise active-set state: `_activeSegmentsByIndex`, `_intraBreakStartedAt`, `_intraBreakTimer` (`Timer.periodic` 1s), `_restStartedAt`, `_liveHoldStartedAt` (for `IsometricSeconds`). Cancel all timers in `dispose()`, on exercise switch, and on `Discard`.
2. Pre-fill Set `k`'s initial weight, reps, RIR, and `advice` from `entry.recommendation.setTargets[k]` (falling back to `suggestedWeightLbs` / `suggestedReps`).
3. Option A controls: timeline strip of `RepSegment` chips + live `Break: 0:XX` chip, Weight stepper/dial trigger, Reps stepper + `1 / 2 / 3 / 5` preset chips, RIR pills, primary `LOG REP(S) & START BREAK`, and `FINISH SET → NEXT SET` (stamping `restBeforeSec`, `setDurationSec`, discarding trailing intra-break clock, calling `logSet`, then `adaptNextSet` to pre-fill Set `k+1` and update `advice`).
4. Keep logger controls visible during rest (`!_finished`), render compact `RestTimerDrawer`, fix `_nextUpTextFor` to show Set `k+1 of Y` until final set, fix `_applySwap` via `recommendationForExercise`, fix `_loadLastLines` to match `exerciseId` directly, fix `weightLbs == 0` display check using `LoadType.isometricSeconds`, and make `_openEditSet` segment-aware.

- [ ] **Step 5: Run Flutter tests to verify Task 5 passes**

Run: `export PATH="$HOME/flutter/bin:$PATH" && flutter test test/dashboard_player_test.dart test/task10_screens_test.dart`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add lib/widgets/rest_timer_drawer.dart lib/features/workout_player/workout_player_screen.dart test/dashboard_player_test.dart test/task10_screens_test.dart
git commit -m "feat(player): add Option A rep/break logger, non-blocking rest bar, and live coaching"
```

---

### Task 6: History Per-Segment PRs, Dashboard Training-Week Alignment & Full Quality Gates

**Files:**
- Modify: `lib/features/history/history_screen.dart`
- Modify: `lib/features/dashboard/dashboard_screen.dart`
- Test: `test/task10_screens_test.dart`
- Test: `test/task6_readiness_test.dart`

**Interfaces:**
- Consumes: `IronDialRepository.trainingWeekState()`, `LoggedSet.repSegments`, `SetType`, `LoadType`.

- [ ] **Step 1: Write failing tests in `test/task10_screens_test.dart` and `test/task6_readiness_test.dart`**

Add tests pinning:
- `history_set_is_pr_uses_per_segment_1rm_and_formats_multi_segment_and_bw_zero`: `[30 lb × 5, 20 lb × 5]` with `priorBest: 36.0` is NOT marked `PR` (segment max is `35.0`); `Bodyweight` set with `weightLbs == 0` formats as `BW × 10 (RIR 1)` rather than `10s`; multi-segment sets format with break annotations (`25 lb × 3 + 2 (12s break)` or `30 lb × 5 → 20 lb × 5`).
- `dashboard_uses_training_week_state_instead_of_calendar_days`: a 21-day gap after 2 completed sessions shows `Week 1 of 6` (not `Week 4 of 6`), and started sessions record `trainingWeekState.currentWeek` as `weekNumber`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `export PATH="$HOME/flutter/bin:$PATH" && flutter test test/task10_screens_test.dart test/task6_readiness_test.dart`
Expected: FAIL.

- [ ] **Step 3: Update `history_screen.dart` and `dashboard_screen.dart`**

- In `HistoryScreen`: pass `ExerciseDefinition` (for `loadType`) into `_setLine` so only `LoadType.isometricSeconds` formats `Ns`, format multi-segment / drop sets cleanly, and update `setIsPR` to evaluate `weight * (1 + reps / 30)` across each `RepSegment` (falling back to flat `(set.weightLbs, set.reps)` when `repSegments` is empty).
- In `DashboardScreen`: fetch `trainingWeekState()` via repository provider for the mesocycle week badge and `WorkoutSession.weekNumber` (keeping `mesocycleDisplayWeek` helper clean and updated).

- [ ] **Step 4: Run full project quality & coverage gates**

Run:
```sh
export PATH="$HOME/flutter/bin:$HOME/.cargo/bin:$PATH"
./tool/check_codegen.sh
./tool/check_all.sh --full
```
Expected: All Rust unit/integration tests, clippy pedantic, Rust coverage (>=90%), Dart analyze, Dart tests, and Dart coverage (>=84%) PASS with zero warnings or diff on codegen.

- [ ] **Step 5: Commit**

```bash
git add lib/features/history/history_screen.dart lib/features/dashboard/dashboard_screen.dart test/task10_screens_test.dart test/task6_readiness_test.dart
git commit -m "feat(ui): align history per-segment PRs and dashboard training weeks"
```
