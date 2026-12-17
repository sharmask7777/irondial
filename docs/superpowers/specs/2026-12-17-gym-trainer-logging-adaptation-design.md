# IronDial Gym-Trainer Logging & Adaptive Coaching — Design Spec

**Status:** Ready for Approval (2026-12-17) — builder check complete; all user decisions and design calls incorporated.
**Worktree / Branch:** `.worktrees/feat-gym-trainer-experience` (`feat/gym-trainer-experience`)
**Research Basis:** Certified Strength & Conditioning Specialist (CSCS) codebase audit via `gym-specialist` subagent; interactive design walkthrough with the user.

---

## 1. Intent & Why

Today IronDial functions like a rigid set-summary notebook paired with a brittle single-step progression check:
- Inside a set, users can only record one total `reps` integer and `rir`, with no way to log individual reps/clusters, weight changes within a set, or the breaks taken between reps.
- Between sets, `RestTimerDrawer` hides the logger, auto-closes at `0:00` (losing over-rest visibility), shows the *next exercise* even between Set 1 and Set 2, and discards actual rest duration.
- Between workouts, `recommend_next_target` looks only at the previous session's *last* set weight and logged set count, prescribes one flat rep count across all sets, ignores rest density and intra-set breaks, never adapts dumbbell set counts upward/downward, forgets added load on bodyweight moves, loops endlessly at the `52.5 lb` ceiling, and has swap/deload/isometric UX bugs.

The user wants an experience that feels like training with a real gym coach:
1. **Easy intra-set rep & break logging (Option A):** Log weight and rep(s) with pre-filled defaults, trigger a live **break counter** before the next rep/burst, repeat effortlessly, or tap **Finish Set → Next Set**.
2. **Low-clutter guidance:** Subsequent workouts **prefill the suggested weights, reps, and sets**, and display **one concise piece of trainer advice** on what to do.
3. **Responsive mid-workout & recovery coaching:** Automatically adapt Set 2+ weights/rests after a tough Set 1, auto-detect lighter drop sets without corrupting working-weight progression, and run deloads as a full split rotation.
4. **Same home-gym scope:** Stay within IronDial's existing home-gym equipment (Cube Club PowerBells `5–52.5 lbs`, adjustable bench, Decathlon TS100 dip bar) and `KneeLoad::None` exercise catalog while fixing the coaching and player bugs discovered in the audit.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
1. **Rep-by-rep / cluster-by-cluster logging with intra-set breaks:** Within any working set, the user can log `(weight, reps)` entries one rep or small burst at a time, automatically timing the break before the next rep/burst, with one-tap repeat using pre-filled values and a clear `Finish Set → Next Set` action.
2. **Fast straight-set parity:** If the user completes a set unbroken (no intra-set breaks), logging the set takes the same single tap without extra ceremony.
3. **Accurate inter-set rest tracking & non-blocking UX:** Keep weight/rep controls accessible during rest, fix `"Next Up"` to show the upcoming set of the current exercise until the final set, count *up* past `0:00` into over-rest until the next set begins, and persist actual `rest_before_sec`.
4. **Live timer for isometric holds:** Replace static `-5s/+5s` stepping on `LoadType::IsometricSeconds` with a live hold stopwatch (`Start Hold` / `Stop`) alongside manual fine-tuning (`±1s`/`±5s`).
5. **Real-trainer adaptation across weight, reps, and sets (both session-to-session and mid-workout):** `recommend_next_target` and a new `adapt_next_set` core/bridge API adapt per-set rep targets, working weight (including `-1` notch auto-drop mid-workout on `RIR 0` failure), and `suggested_sets` based on unbroken vs. broken-up reps, completed vs. planned sets, actual rest duration, RIR, readiness, detraining gaps, and `52.5 lb` ceiling stages—surfacing **one clear trainer cue** (`advice`) per exercise.
6. **Automatic lighter drop-set detection & accurate per-segment analytics:** Lighter mid-set drops or trailing drop sets are auto-detected (no extra UI toggle), excluded from progression top-weight regressions, and evaluated accurately per-segment in `session_tonnage`, `best_estimated_1rm`, `weekly_muscle_sets`, `compute_muscle_recovery`, and `HistoryScreen` PR badges.
7. **Bug fixes surfaced by audit:**
   - Swapping an exercise computes `recommend_next_target` for the swapped exercise (not the original exercise's weight) and stops leaking swapped sets into the original exercise's `"Last:"` summary.
   - Bodyweight exercises separate `bodyweight_lbs` from `added_weight_lbs` in storage and progression, and never render as isometric seconds (`"10s"`) when `bodyweight_lbs == 0`.
   - Deload scheduling counts completed non-deload sessions (training weeks, not calendar days since earliest session), aligns `DashboardScreen` `"Week X of Y"` (`rawMesocycleWeek`) and `WorkoutSession.week_number` to training weeks, and runs deload across a full split rotation before resetting.

### Non-Goals
- No changes to the seeded exercise catalog, muscle groups, or equipment profile (PowerBells, bench, dip bar remain unchanged).
- No wearable/heart-rate sync, cloud accounts, or network features (offline-only invariant stays intact).
- No free-form custom split builder or user-created exercises.
- No multi-paragraph analytics dashboards inside the workout player—keep the player focused on pre-filled entries + **one** trainer cue per exercise.

### Anti-Goals (What Would Make This a Failure)
- **High gym-floor friction:** Requiring extra toggles (like manual Drop Set switches), modal forms, or re-typing weight/reps on every rep.
- **Phantom weight bumps or regressions:** Bumping weight because a user logged 1 partial set, rested 4 minutes on a 90-second prescription, or needed intra-set breaks to reach `rep_max`; or dropping next week's working weight because of a lighter burnout drop set.
- **Inflated 1RM / PR artifacts:** Multiplying first-segment top weight by summed drop-set reps (`30 lb × 10` instead of `30 lb × 5 + 20 lb × 5`).
- **Breaking existing history:** Old `SCHEMA_V1`/`SCHEMA_V2` workouts, sets, and backups must continue loading and exporting cleanly.

---

## 3. Binding Constraints

- **Offline-first Rust core + typed FRB bridge:** All progression, mid-workout adaptation, analytics, and persistence live in `rust/crates/iron_core`; `rust/crates/iron_bridge` exposes typed structs/endpoints via Flutter Rust Bridge; Dart (`lib/`) renders UI and collects input only.
- **Safety invariant:** `KneeLoad::None` remains the only variant on `ExerciseDefinition.knee_load`. Dip-bar total load remains capped/warned at `DIP_BAR_MAX_LOAD_LBS` (`286.6 lbs`).
- **Backwards-compatible DB & Backup:** DB migration (`SCHEMA_V3`) must preserve all `v1`/`v2` rows without data loss. Backup import must remain atomic/validated and accept `v1`, `v2`, and new `v3` backups.
- **Quality gates:** `cargo test`, `cargo clippy`, `flutter analyze`, `flutter test`, and existing codegen/coverage standards must stay green.

---

## 4. What Was Decided vs. Design Calls

### 4.1 In-Workout Logging Flow (User-Selected: Option A — Quick Entry + Auto Break)

During an active working set on `WorkoutPlayerScreen`:
1. **Top Exercise & Set Header:** Shows `Exercise Name · Set X of Y`, target range (e.g. `Target: 8–10`), and **one concise trainer advice banner** (populated from `advice` on `NextTargetRecommendation`, updated dynamically by `adapt_next_set` after each logged set).
2. **In-Set Timeline Strip:** Displays entries logged so far in the *current* set as compact chips, e.g.:
   `[25 lb × 3] · ⏱ 12s · [25 lb × 2] · [Break: 0:08…]`
3. **Quick-Fill Entry Controls (always visible, pre-filled):**
   - **Weight:** Pre-filled from the previous entry in this set (or Set `k`'s `SetTarget` for Set `k`). Adjustable via quick `− / +` steppers or tapping to open the `PowerBellDial` (or `Added load` stepper for bodyweight).
   - **Reps:** Pre-filled (defaults to `1` after an intra-set burst is logged, or `SetTarget.target_reps` before the first burst; quick-preset chips `1 rep`, `2 reps`, `3 reps`, `5 reps`, plus `− / +` steppers).
   - **Effort (RIR):** Compact `0 / 1 / 2 / 3+` pills (applied to the set on finish; defaults to `SetTarget.target_rir`).
4. **Two Primary Actions (Thumb Zone):**
   - **`LOG REP(S) & START BREAK`** *(primary amber CTA)*:
     - Appends a `RepSegment` with the current `(weight_lbs, added_weight_lbs, reps)`.
     - If an intra-set break timer was already running, stamps that elapsed `break_after_sec` onto the *previous* `RepSegment`.
     - Immediately starts/resets the live intra-set break counter (`0:00`, `0:01`, …) for the gap before the next rep/burst.
     - Keeps Weight and Reps pre-filled so repeating another rep/burst is **1 tap**.
   - **`FINISH SET → NEXT SET`** *(secondary prominent button)*:
     - If intra-set segments exist, closes the set with all logged `rep_segments` (discarding any trailing break clock running after the final burst).
     - If *no* intra-set segments were logged yet, acts as a **1-tap straight-set log** with 1 unbroken `RepSegment` (`break_after_sec: None`).
     - Auto-classifies `set_type` (`Working` vs. `DropSet`) per §4.4.1 before persisting via `log_set` (stamping `rest_before_sec` from the inter-set rest clock, if any).
     - Calls `adapt_next_set` via the Rust bridge to compute any updated `SetTarget` + one-line `advice` for Set `k+1`, and opens the between-set rest state.
5. **Isometric Holds (`LoadType::IsometricSeconds`):**
   - Shows a live hold stopwatch (`Start Hold` → ticks `0:01`, `0:02`… with chime/haptic at target seconds → `Stop`) plus `±1s` / `±5s` adjustment before `FINISH SET → NEXT SET`.
6. **Editing a Logged Set (`_openEditSet` / `update_set`) *(Author/Builder call)*:**
   - Extend `update_set` in `db.rs` / `api.rs` and `IronDialRepository` to accept updated `rep_segments`, `added_weight_lbs`, `set_type`, and `rir` (recomputing top-level `weight_lbs` and `reps` from `rep_segments` consistently).
   - In `_openEditSet`: when `rep_segments.len() <= 1`, show the clean single-row editor (plus `added_weight_lbs` for bodyweight); when `rep_segments.len() > 1`, show each segment row (`weight`, `reps`, `break_after_sec`) so edits never silently discard logged intra-set breaks.

### 4.2 Between-Set Rest Experience (Updated `RestTimerDrawer` / Bar)

- **Non-blocking layout:** Keep weight/rep controls accessible during rest by rendering a compact **Rest Bar** above the logger card rather than hiding controls (`!_showRest`).
- **Over-rest count-up:** When prescribed `rest_seconds` hits `0:00`, chime + haptic fire once, and the timer switches to **over-rest count-up** (`+0:01`, `+0:15`…) rather than auto-dismissing. Total elapsed inter-set rest is stamped as `rest_before_sec` on the next logged set.
- **Accurate `"Next Up"` & `Next Exercise` CTA:**
  - While `loggedWorkingSetsForExercise < suggestedSets`, `"Next Up"` displays `"Next Up: Set ${nextSet} of $suggestedSets · ${exercise.name} · ${targetWeight} × ${targetReps}"`, and hides the `Next Exercise` CTA (leaving exercise switching to the top nav/skip).
  - After the final planned set of the exercise, `"Next Up"` previews the next exercise (`_entries[_index + 1]`) and shows `Next Exercise`.

### 4.3 Domain, Persistence & Analytics Model (`iron_core` + `SCHEMA_V3`)

1. **`SetType` enum** (stored on `logged_sets`; `is_warmup` remains synced as `set_type == SetType::Warmup`):
   - `Warmup`, `Working`, `DropSet`
2. **`RepSegment` struct** (stored in `rep_segments_json` TEXT column on `logged_sets` in `SCHEMA_V3`):
   ```rust
   pub struct RepSegment {
       pub weight_lbs: f64,
       pub added_weight_lbs: Option<f64>,
       pub reps: u32,
       pub failed_reps: u32,           // default 0
       pub break_after_sec: Option<u32>,
   }
   ```
   - `LoggedSet.reps` = sum of `segment.reps` across `rep_segments`.
   - `LoggedSet.weight_lbs` = first (top/working) segment's `weight_lbs`.
3. **New fields on `LoggedSet` (with `#[serde(default)]` for `v1`/`v2` compatibility):**
   - `set_type: SetType` (defaults to `Warmup` if `is_warmup`, else `Working`)
   - `added_weight_lbs: Option<f64>` (separates belt/DB load from `settings.bodyweight_lbs`)
   - `rest_before_sec: Option<u32>` (`None` for Set 1 of an exercise)
   - `set_duration_sec: Option<u32>`
   - `rep_segments: Vec<RepSegment>` (empty on legacy `v1`/`v2` rows; helpers treat empty as 1 unbroken segment `{ weight_lbs, added_weight_lbs, reps, failed_reps: 0, break_after_sec: None }`)
4. **Per-segment Analytics, Recovery & PRs *(Author/Builder call)*:**
   - `session_tonnage`: sums `seg.weight_lbs * seg.reps * multiplier` across `rep_segments` for all non-warmup sets (both `Working` and `DropSet` count toward volume).
   - `best_estimated_1rm` & `HistoryScreen.setIsPR`: evaluates `estimate_1rm(seg.weight_lbs, seg.reps)` per `RepSegment` (never multiplying first-segment top weight by summed drop-set reps!).
   - `weekly_muscle_sets` & `compute_muscle_recovery`: count non-warmup sets (`Working` and `DropSet`) uniformly as training stress.
   - `HistoryScreen._setLine` & `WorkoutPlayerScreen` set chips: check `exercise.loadType == LoadType.isometricSeconds` instead of `set.weightLbs == 0` so unset bodyweight never prints `"10s"`. For multi-segment sets, format concisely (e.g. `25 lb × 3 + 2 (12s break)` or `30×5 → 20×5`).
5. **`SetTarget` & upgraded `NextTargetRecommendation`:**
   - `SetTarget { set_number: u8, weight_lbs: f64, added_weight_lbs: Option<f64>, rep_min: u16, rep_max: u16, target_reps: u16, target_rir: u8, rest_seconds: u32, tempo: String }`.
   - Keep `suggested_weight_lbs`, `suggested_reps`, `suggested_sets`, `badge`, `rationale`, `warmup_sets` on `NextTargetRecommendation` (populated from `set_targets[0]` for backwards compatibility) and add `suggested_added_weight_lbs: Option<f64>`, `advice: String` (single concise trainer sentence), and `set_targets: Vec<SetTarget>`.
6. **Portability (`SCHEMA_V3` & Backup v3) *(Author/Builder call)*:**
   - SQLite `MIGRATION_V3` adds `set_type`, `added_weight_lbs`, `rest_before_sec`, `set_duration_sec`, `rep_segments_json` to `logged_sets` with safe defaults (`ALTER TABLE`).
   - `portability.rs` exports `schema_version == 3` and validates/imports `v1`, `v2`, and `v3` backups atomically.

### 4.4 Adaptive Coaching Engine (`iron_core::progression` & `iron_bridge::api`)

Update `recommend_next_target` (and `iron_bridge`) to accept **multi-session completed non-deload history** for the active `exercise_id` plus `now: DateTime<Utc>`, and add a new FRB endpoint `adapt_next_set` for mid-workout Set `k+1` adjustments.

1. **Auto-Detected Lighter Drop Sets (User Decision: Auto-detect, no UI toggle):**
   - **Whole-set drop set:** If a user logs an extra set after meeting working-set pattern or logs a working set whose top weight is strictly below the session's established working weight (e.g., `< working_weight_lbs`), auto-classify `set_type = SetType::DropSet` so it counts toward volume/tonnage/recovery but is excluded from progression's working-weight checks.
   - **Mid-set weight drop (`[30 lb × 5, 20 lb × 5]`):** Keep the set as `Working` if its opening segment is at working weight, but progression evaluates only the **top-weight unbroken prefix** (`30 lb × 5`) so the user gets full credit for top-weight work without falsely bumping or dropping weight due to the trailing drop segment.
2. **Qualifying Working Sets & Top Weight:**
   - Only consider `SetType::Working` sets matching `exercise.id` (ignoring `Warmup`, `DropSet`, and `swapped_from_id` mismatches).
   - Working weight = modal/Set-1 working weight (never `last.weight_lbs`).
   - Weight level-up requires completing at least `planned.target_sets` working sets.
3. **Unbroken vs. Clustered / Rest-Pause Evaluation:**
   - If `rep_max` was reached only by using intra-set breaks (`rep_segments.len() > 1`), hold weight and advise consolidating breaks (e.g. *"Keep 25 lb — aim for 10 unbroken reps without mid-set breaks."*).
4. **Rest-Aware Progression Gating:**
   - If average recorded `rest_before_sec > planned.rest_seconds * 1.5`, hold weight and advise hitting the reps within target rest (*"Hit 10 reps, but rest ran long — hold 25 lb and keep rest near 90s."*).
   - If average recorded `rest_before_sec < planned.rest_seconds * 0.7` and reps dropped across sets, hold without stall penalty and advise taking full rest.
5. **Per-Set Rep Targets & Adaptive `suggested_sets`:**
   - Generate realistic per-set targets in `set_targets` allowing natural fatigue drop-off across sets (e.g. `10, 9, 9` instead of flattening Set 1 down to `min_reps + 1`), advancing lagging sets `+1` when `RIR >= 1`, unbroken, and within target rest.
   - **Adaptive sets:** Ramp `+1` set (max `min(planned.target_sets + 1, 5)`) when completing all target sets at `avg_rir >= 2` or at `52.5 lb` ceiling volume progression; trim `-1` set (floor `2`) on readiness `volume_trim` or prior-session `avg_rir == 0` with `>30%` rep drop-off from Set 1 to final set.
6. **Step-Size & Exercise-Aware Level-Up:**
   - On large dial jumps (`>= 20%`, e.g., `25 -> 30 lb`) or isolation moves, require `avg_rir >= 2` OR two consecutive qualifying sessions at `rep_max` before bumping.
7. **True `52.5 lb` Ceiling Progression *(Author/Builder call: pure multi-session history inference, no extra UI/DB confirmation)*:**
   - Infer ceiling tier by counting consecutive qualifying sessions completed at `dial_max` (`52.5 lb`) at/above target reps:
     - Tier 1 (`4-1-1-0` tempo) → Tier 2 (`4-1-1-0` + `2s` pause) → Tier 3 (expanded `SetTarget.rep_max` / `target_reps` by `+2` up to `+4` reps above `planned.rep_max`) → Tier 4 (`+1` set up to `5`) → Tier 5 (deliberate rest-pause/cluster density).
   - Surface the exact current tier in `SetTarget.tempo` / `rep_max` / `suggested_sets` and the single `advice` string.
8. **Bodyweight + Added Load Progression:**
   - Persist and read `added_weight_lbs` independently of `settings.bodyweight_lbs`. Progress reps → sets (up to `4`) → suggest `+2.5 lb` (or `+5 lb`) `added_weight_lbs` once `4 × rep_max @ RIR >= 1` is completed cleanly (within `DIP_BAR_MAX_LOAD_LBS`).
9. **Mid-Workout Adaptation (`adapt_next_set`) (User Decision: Auto-drop `-1` notch on failure):**
   - Exposed from `iron_core` via `iron_bridge` and called after logging Set `k`:
     - If Set `k` hit `RIR 0` strictly below `rep_min`, **automatically step Set `k+1`'s pre-filled weight down by `-1` dial notch** (`step_dial(..., -1, increments)` or `-2.5 lb` added load for bodyweight) and emit one-line advice (*"Hit failure early — dropped Set 2 to 22.5 lb to keep clean reps."*).
     - If Set `k` required intra-set breaks (`rep_segments.len() > 1`) while still hitting `>= rep_min`, keep weight steady for Set `k+1`, suggest `+30s` rest on the Rest Bar, and emit one-line advice (*"Needed mid-set breaks — take +30s rest before Set 2."*).
10. **Full-Rotation Deload Best Practices, Training-Week Alignment & Swaps (User Decision: Full deload rotation):**
    - **Training-week counter (`DashboardScreen` & `WorkoutSession.week_number`) *(Author/Builder call)*:** Replace calendar-day `rawMesocycleWeek` with completed training weeks since the last finished deload rotation (`completed_non_deload_sessions_since_deload / rotation_length + 1`), so a 3-week break never falsely jumps to Week 6.
    - **Full-rotation deload cycle:** `should_suggest_deload` triggers after `6` completed training weeks (i.e. `6 × rotation_length` completed non-deload sessions since last deload, e.g. `24` sessions on 4-day, `18` on 3-day), or after 2 consecutive high-fatigue stalled sessions, OR manual `Start Deload Week`. Once a deload rotation starts (first `is_deload` session or manual `Start Deload Week`), deload stays active across **one full split rotation** (`rotation_length` completed `is_deload` sessions, e.g. 4 workouts on 4-day / 3 on 3-day, covering Push A / Pull A / Push B / Pull B) before resetting the mesocycle counter back to Week 1. (Users can still toggle deload off early in Settings if desired.)
    - **Detraining guard:** If `> 14 days` since last session for that exercise, step down `-1` dial notch (or `-1` set on bodyweight) and advise easing back in.
    - **Swap fix:** Pre-compute or fetch `recommend_next_target` for the swapped `exercise_id` on `_applySwap` and remove `swapped_from_id` matching from `"Last:"` history display.

---

## 5. What Is Left to the Builder

- Exact SQLite `ALTER TABLE` statements in `SCHEMA_V3` and `portability.rs` v3 schema validation rules.
- Exact Flutter widget composition and animations inside `WorkoutPlayerScreen` and `RestTimerDrawer` (matching `theme.dart` and `>=48dp` targets).
- Exact heuristic thresholds where tunable (e.g., exact rep-drop threshold `30%` for trim, exact `52.5 lb` tier session thresholds), covered by deterministic unit tests in `progression_test.rs` and `bridge_test.rs`.
- FRB codegen regeneration, `FakeIronDialRepository` updates, and updating/adding Rust + Flutter tests.
