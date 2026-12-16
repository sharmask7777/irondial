# IronDial Configurable Regimen & Knee-Safe Lower Body — Design Spec

**Status:** Draft (2026-12-16) — awaiting user approval; neutral research validation complete; builder check complete (5 ambiguities ruled and incorporated below).
**Research:** two independent neutral research reports (split/rotation evidence & app practice; knee-safe lower-body review) — findings and sources summarized under "Research Validation" below.

## Intent & Why

IronDial's regimen is currently rigid: `todays_recommendation` mechanically picks the template after the most recently completed session in the active split (`push_a → pull_a → push_b → pull_b`, or the 3-day sequence), wrapping around, and the only configuration is the 4-Day / 3-Day split toggle. If the user did pushing muscles yesterday (in-app or outside the app) and the dashboard offers Push A, there is no way to pivot to Pull today; Pull B can be started only through the workout player's degraded template fallback (no progression history, no deload/express/trim), and there is no lower-body option at all.

Research verdict: a fixed A→B→C→D rotation is a coverage convenience, not a physiological requirement; flexible day selection is acceptable. Every comparable app lets users pick/reorder/skip days manually, separates the rotation pointer from calendar dates, and keeps warnings non-blocking. The literal "zero loaded knee flexion" safety rule means IronDial cannot honestly offer a "Leg Day" (loaded quadriceps/hamstring training needs knee flexion), but it can offer an opt-in **Lower Body (Knee-Safe)** session for hips/glutes/calves and low-load quad activation, clearly labeled as not a leg day or rehab substitute.

This spec adds:
1. a per-session **Change workout** day picker on the dashboard, with real bridge recommendations for any chosen template and non-blocking fresh-muscle hints;
2. a persisted, reorderable rotation order and an opt-in **Lower Body (Knee-Safe)** extra day in Settings → Regimen;
3. the five new knee-safe exercises, template, muscle groups, guides and licensed diagrams that the optional day requires.

## Goals

1. From the dashboard hero, the user can pick any day in the active rotation (and the enabled extra Lower Body day) for today. The hero, estimated duration, exercise list and started workout all show the chosen template.
2. Selecting a non-default day calls the Rust recommendation engine with that template ID, so progression history, deload, express set-mapping, readiness volume-trim, optional-calf filtering and warm-up gating are identical to the default path. The Dart-only "Template plan (no progression history)" fallback is removed.
3. Completing a session logs the chosen template ID; the next-up template becomes the one after the most recent completed **in-rotation** template (wrap). Extra Lower Body sessions never advance the rotation. Unfinished/discarded sessions do not advance it.
4. Choosing a day is a one-session override (ephemeral UI state, not persisted); the default remains "Next up" unless the user picked another day. After starting (or cancelling/resetting), the dashboard returns to next-up.
5. Day picker shows each day's last-completed recency and a lightweight freshness hint from the existing recovery map (worst zone of the template's primary muscles). A selected day whose primary muscles are Fatigued/Recovering shows a non-blocking heads-up (e.g., "Chest trained <24h ago — Pull may feel fresher."). Never a hard block and never a new 0–100 recovery score.
6. Settings → Regimen lets the user reorder the active split's rotation days and toggle **Lower Body (Knee-Safe)** (default OFF, opt-in extra, never auto-scheduled). Reordering persists across app restarts and backups.
7. Lower Body (Knee-Safe) contains five seeded knee-safe exercises (`knee_load: None`): standing hip extension, side-lying hip abduction, straight-leg raise, quad set (isometric), standing straight-knee calf raise. It is clearly labeled and carries the disclaimer: avoids loaded knee flexion; does not train quads/hamstrings through range; not a leg day or rehab substitute. Existing Pull B/3-day templates are unchanged; `seated_db_calf_raise` remains an optional Pull B exercise.
8. All existing quality gates stay green: cargo test/clippy pedantic, Rust coverage ≥90%, Dart coverage ≥ current threshold (raise if needed, never lower), flutter analyze/test, integration test, Maestro e2e, codegen diff-clean, asset provenance gate.

## Non-Goals

- No free-form custom day/template builder, no arbitrary split creation, no user-created exercise library, no per-exercise reordering inside a template (1-tap swaps remain the mechanism).
- No Fitbod-style automatic recovery-generated workouts or modeled 0–100 recovery percentages.
- No hard prohibition on consecutive same-focus days; warnings are guidance only.
- No "leg day" branding, no loaded knee flexion/shear/impact exercises, no claim that the Lower Body session replaces clinician-guided quad/hamstring rehab.
- No skip-without-completing pointer state in this build (choosing another day covers the pivot; explicit skip can be a future addition).
- No persistence of the one-session pick across restart; only the rotation order and the Lower Body opt-in toggle persist.
- No wearable sync, accounts, or network; offline-only invariant unchanged.
- No changes to deload math, progression formulas, RIR/tempo semantics, dial increments, or the knee-safety constraint itself.

## Research Validation (neutral reviewers, 2026-12-16)

**Split/rotation & app practice — moderate evidence overall:**
- Training each muscle ≥2×/week beats 1×/week when volume is equated (Schoenfeld 2016 meta-analysis, https://pubmed.ncbi.nlm.nih.gov/27102172 ; SBS reanalysis notes the direct-hypertrophy subanalysis was non-significant, https://www.strongerbyscience.com/frequency-muscle/).
- Direct studies show no meaningful difference between consecutive and non-consecutive training days in strength/body composition (Yang 2018, https://pmc.ncbi.nlm.nih.gov/articles/PMC6015912/ ; SBS 2025, https://www.strongerbyscience.com/training-back-to-back/). Recovery is volume/failure-dependent, not a fixed 48–72h rule. Consecutive same-focus days may affect next-day performance/joint tolerance; evidence for a hard ban is weak. Recommendation: inform, don't block.
- App practices: Hevy Trainer supports reorder + explicit skip (https://help.hevyapp.com/hc/en-us/articles/45794847303319-How-to-View-Reorder-or-Skip-Your-Trainer-Workouts); Strong supports skip/reorder (https://strongandfit.app/help/app/skip-program-workout , https://help.strongapp.io/article/111-how-can-i-rearrange-my-routines); RP Hypertrophy requires order but allows skipping/moving days (https://help.rpstrength.com/hc/en-us/articles/43864772559383-Missing-A-Day-of-Training); Fitbod is recovery-generated and lets users swap split day/muscles (https://help.fitbod.me/hc/en-us/articles/38318585683991-Customizing-Today-s-Workout); Boostcamp allows schedule/start-day flexibility (https://www.boostcamp.app/custom-program). Convergent practice: separate rotation pointer from dates; completion advances the pointer; reorder is a persistent preference; manual pivot is high value, custom builders are over-engineering for now.
- Progressions/history are per exercise ID, so changing day order doesn't corrupt history; deload stays driven by week count/fatigue, not template order; rolling 7-day weekly volume targets remain the right check.

**Knee-safe lower body — moderate confidence on feasibility/limitations, low certainty on exact dose:**
- Under a literal zero-loaded-knee-flexion rule, hip thrusts and glute/hamstring bridges fail (knee is statically bent under load; hip thrust peak knee-extensor moment is comparable to deadlift, https://journals.plos.org/plosone/article?id=10.1371/journal.pone.0249307). Wall sits also fail (patellofemoral compression rises with flexion, https://pubmed.ncbi.nlm.nih.gov/19276845/). Seated calf raise is a knee-flexed borderline exception; standing straight-knee calf raise is preferred for the new template.
- Compatible: standing/prone straight-leg hip extension (knee extended, low knee load), side-lying/standing straight-knee hip abduction, quad sets (isometric full extension, standard early rehab exercise, https://www.orthoinfo.org/staying-healthy/fitness--exercise/knee-exercises/), straight-leg raises (knee locked extended; low-load activation, https://pubmed.ncbi.nlm.nih.gov/434132/), standing straight-knee calf raise.
- Honest limitation: quadriceps and knee-flexor hamstrings are not trained through range; quads get only low-load isometric/activation work. Label **Lower Body (Knee-Safe)**, opt-in, never default rotation, include the disclaimer and "stop for sharp pain, swelling, locking, giving way, or worsening next-day pain" cue.
- App pattern: Fitbod's Swap lets users choose another split day/muscles; Strong/Hevy allow custom exercise/day handling, but injury constraints are guidance, not enforcement.

## Constraints (binding)

- Offline-only, local SQLite via Rust; deterministic scoring/selection logic in `iron_core`, bridge exposes typed results; Dart renders and collects input only.
- `KneeLoad::None` stays the only compiler-level variant; every new exercise uses it. No exercise may introduce loaded knee flexion, shear, or impact.
- Dates/timezones remain Dart-supplied local dates; rotation is based on completed sessions, not calendar schedule inference.
- Backup import remains validated + atomic. Any new `UserSettings` fields require a backup schema bump (v3) while keeping v1/v2 backups importable with defaults for new fields.
- Existing gates stay green; new hand-written code is in lint/coverage scope; generated code stays diff-clean via README regen sequence (including the 4-token freezed patch).

## Data Model

### Settings (`UserSettings`, serde JSON blob, `#[serde(default)]` compatibility)
- `rotation_order: Vec<String>` — default `[]` = seed order. Stores a canonical preference order of non-extra rotation template IDs (all splits). Effective order for the active split = IDs from `rotation_order` filtered to that split (unknown ids ignored, duplicates ignored) followed by any active-split templates missing from it in seed `(day_order, id)` order. Reordering in Settings writes the full canonical list for all non-extra seeded templates, preserving the other split's relative order.
- `include_lower_body_day: bool` — default `false`. When true, the Lower Body (Knee-Safe) extra template is selectable from the dashboard picker; it is never part of the automatic rotation.
- *(Builder-check ruling #5)* `SplitMode` stays two-valued (`FourDay`, `ThreeDay`) and is never `Extra`. `WorkoutTemplate` gains `is_extra: bool` with `#[serde(default)]` (old template blobs/backups deserialize as `false`); the Lower Body template is seeded with `is_extra: true` and `split_mode: FourDay` (ignored by split/rotation filters because `is_extra` excludes it). Settings and backup validation continue to accept only `FourDay`/`ThreeDay` in `split_mode`.

### Muscle groups (`MuscleGroup`, `ALL_MUSCLE_GROUPS`)
Append `Glutes`, `Hamstrings`, `Quads` after `Calves` (existing serialized names unchanged; enum order appended for Dart). `ALL_MUSCLE_GROUPS` grows 14 → 17; recovery/weekly analytics always include them. Dart `muscleGroupLabel`, body SVG regions (front quads; back glutes/hamstrings), analytics targets add inferred ranges `Glutes (8,12)`, `Hamstrings (8,12)`, `Quads (8,12)` with an on-screen note in Analytics that the knee-safe program intentionally does not load quads through range (under-target quads is informational, not a failure).

### Exercises (`seed.rs`, ids new; all `KneeLoad::None`, `is_compound: false`)
1. `standing_hip_extension` — Standing Straight-Leg Hip Extension; single PowerBell behind the working knee, hand on bench for support; primary `Glutes`, secondary `Hamstrings`; SingleDumbbell; tempo `2-1-1-0`; cue: knee stays straight, move at the hip not the low back, squeeze glute without arching.
2. `side_lying_hip_abduction` — Side-Lying Straight-Knee Hip Abduction; single PowerBell on outer thigh (light); primary `Glutes`; SingleDumbbell; tempo `2-1-1-0`; cue: working knee straight, pelvis stacked, no trunk lean/rolling back.
3. `straight_leg_raise` — Straight-Leg Raise; bodyweight, supine on flat bench/floor; primary `Quads`, secondary `Core`; Bodyweight; tempo `2-1-1-0`; cue: knee locked straight, lift from hip, slow lower, keep lower back neutral.
4. `quad_set` — Quad Set (Isometric); bodyweight, knee fully extended, towel under knee optional; primary `Quads`; IsometricSeconds; tempo `Isometric`; cue: press knee down toward surface, hold 5–10s at submaximal effort, knee fully straight, no breath-hold.
5. `standing_calf_raise` — Standing Straight-Knee Calf Raise; PowerBells at sides, standing tall; primary `Calves`; DumbbellPerHand; tempo `2-1-1-0`; cue: knees straight (micro-bend only), rise onto balls of feet, brief top squeeze, no bouncing.

Swap groups *(builder-check ruling #1)*: `standing_hip_extension` uses a fresh `hip_extension` group, `side_lying_hip_abduction` a fresh `hip_abduction` group, and `standing_calf_raise` a fresh `standing_calf_iso` group (deliberately NOT `calf_iso`, so the knee-flexed `seated_db_calf_raise` can never appear in a Lower Body swap sheet and standing calf cannot leak into Pull B swaps). `straight_leg_raise` and `quad_set` share a fresh `quad_activation` group because both are intrinsic knee-safe quad activation swaps. Existing swap groups are unchanged.

Each exercise needs a complete Dart guide (`kExerciseGuides`) and licensed start/end SVG pair in provenance (original authored or verified Everkinetic CC BY-SA; budget still ≤2.5 MB), update `expectedIds` in tests (28 → 33), provenance CSV/ATTRIBUTION, and seed tests. No skeleton-pose entry required for the 5 new exercises (they use the existing SVG crossfade fallback).

### Template (`seed.rs`)
One seeded template with `is_extra: true`:
- id `lower_body_kneesafe`, split_mode `FourDay` (stored, ignored by rotation/picker split filters), is_extra `true`, day_order 1, title `Lower Body (Knee-Safe)`.
- planned (in order, 5 exercises, target RIR 2, express sets floor 2):
  1. `standing_hip_extension` 3/2 sets × 10–15/leg, rest 75s
  2. `side_lying_hip_abduction` 3/2 sets × 12–15/side, rest 60s
  3. `straight_leg_raise` 2/2 sets × 8–12/side, rest 45s
  4. `quad_set` 2/2 sets × 5–10s hold, rest 45s
  5. `standing_calf_raise` 3/2 sets × 10–15, rest 60s
- `seated_db_calf_raise` is NOT folded into this template (kept as the existing Pull B optional exercise).
- Seed now holds 33 exercises and 8 templates (7 existing + 1 extra); `seed_idempotent` upserts new rows into existing databases on next open without migration.

### Backup (schema v3)
`BACKUP_SCHEMA_VERSION` 2 → 3. Export includes the two new settings fields/key in JSON. Import accepts v1, v2, v3:
- v1/v2 settings keep their existing required key sets (new fields default: `rotation_order: []`, `include_lower_body_day: false`).
- v3 requires all 14 settings fields; unknown fields rejected as before.
- Validate `rotation_order`: entries must be non-empty strings referring to known non-extra seeded template IDs, no duplicates, length ≤ known non-extra template count; otherwise typed invalid-backup error, atomic reject (DB unchanged).
- v1/v2 backups still import their settings without new-field errors.

## Bridge API (`iron_bridge`, FRB regen)

- Add `pub fn recommendation_for_template(state: &AppState, template_id: String, express: bool, force_deload: bool, volume_trim: bool) -> BridgeResult<TodayWorkout>`.
  - Loads template by id; rejects unknown id, templates of another split not matching `settings.split_mode`, and `is_extra` templates unless `settings.include_lower_body_day == true` OR an existing session in the DB already uses that template id *(builder-check ruling #4: resuming a started Lower Body session still loads after the toggle is turned off)* (typed `BridgeError::InvalidInput`).
  - Shares one internal implementation with `todays_recommendation` for entries: progression history per exercise, deload flag (`should_suggest_deload || force_deload`), express mapping, optional-calf filtering, warm-up gating for exercise order 1, and readiness volume trim with deload > trim precedence.
  - `todays_recommendation` signature/behavior stays backwards-compatible for existing callers and tests.
- Update `next_template`/rotation helper:
  - Effective rotation = non-extra templates matching the active split ordered by `settings.rotation_order` (filtered/append-missing as above) else seed order.
  - Next template = template after the most recent completed session whose template_id is in the effective rotation (wrap); no such session → rotation[0]. Completed `is_extra` sessions (Lower Body) are ignored and never advance the rotation.
- Keep optional-calf, express/deload/trim, history, recovery/weekly rules unchanged; new muscle groups automatically appear in recovery/weekly maps.
- Regen via README sequence (FRB codegen + build_runner + freezed 4-token patch); `tool/check_codegen.sh` must pass.

## UI (Flutter)

### Dashboard hero + day picker
- Hero card keeps existing title/duration/equipment/deload/express/Start. Add a `Change workout` action (48dp, key `change-workout`) and a subtle status line: `Next up: Pull A + Core` when default, or `Changed for today: Push B · Reset` when overridden (Reset returns to next-up).
- Tapping opens a modal bottom sheet (`WorkoutPickerSheet`):
  - **Rotation** section lists active split days in effective order. Each tile shows calendar day label/title (existing `calendarDayLabel` behavior; new extra has no day number), last-completed recency (`Never` / `Today` / `Yesterday` / `N days ago` from completed sessions), a freshness chip derived from worst recovery zone among the template's planned primary muscles (`Fresh` / `Recovering` / `Fatigued`), and a `Next up` chip on the computed next-up template. Current selection is checked/highlighted.
  - **Extra** section appears only when `include_lower_body_day` is true: one `Lower Body (Knee-Safe)` tile with the disclaimer "Avoids loaded knee flexion; does not train quads/hamstrings through range; not a leg day or rehab substitute" and a note that it does not advance rotation.
  - Selecting a tile closes the sheet and sets ephemeral `_selectedTemplateId` (nullable). Tapping Reset in the hero (or the Next up tile label) clears it.
  - Non-blocking heads-up: appears whenever the displayed template (default next-up or overridden) has any primary muscle in `Recovering` or `Fatigued` — truthful even on the default card *(builder-check ruling #2)*. Primary muscles = union of `primary_muscles` over non-optional planned exercises (optional Pull B calf excluded). Hero shows an amber info line naming the worst-zone muscle and zone-bucketed recency from the existing recovery map only ("Chest trained <24h ago — Pull A may recover better. You can still start." for Fatigued; "<48h ago" for Recovering); no new timestamp API. Start is never disabled.
- Dashboard watches a recommendation family keyed by `(express, forceDeload, volumeTrim, selectedTemplateId?)`; selected id calls `recommendationForTemplate`, default calls `todaysRecommendation`. Invalid transient selections (e.g., split changed while offstage) reset to null rather than showing a stale error.
- Starting a workout persists the chosen `template.id` in the session (unchanged session creation code), clears the one-shot selection on start, and existing finish/discard refresh invalidation stays; unfinished/discarded sessions do not advance rotation.

### Workout player
- Pass `templateId` from dashboard as today. Player loads recommendations via `recommendationForTemplate(templateId)` when a template id is present, else `todaysRecommendation`; remove `_fallbackEntries` and its "Template plan (no progression history)" placeholder path so preview and session always match (progression, deload, trim, express, warm-ups). Errors surface in the existing error state.
- Lower Body selected: show the same disclaimer line under the title / setup card; no other player changes.

### Settings → Regimen
- Keep 4-Day / 3-Day segmented control.
- Add **Rotation order** list for the active split: rows with day label/title and up/down arrow buttons (48dp, disabled at ends, keys) editing local state; persisted on existing Save via `rotation_order` (full canonical list preserving other split order). Add `Reset order` action (default seed order for active split). Explain rotation advances when a session is completed.
- Add **Lower Body (Knee-Safe)** toggle (default OFF) with the disclaimer subtitle. Persisted via `include_lower_body_day`; appears in dashboard picker only when ON.
- Update optional calf label to note `(knee-flexed, opt-in)` for accuracy; behavior unchanged.
- Settings save invalidates recommendation providers as today so split/order/toggle changes reflect on dashboard.

### Providers / repository
- `IronDialRepository` gains `recommendationForTemplate({required String templateId, required bool express, required bool forceDeload, required bool volumeTrim})`; Rust repository calls new bridge fn; test fakes implement it (reusing fake data logic and recording calls).
- Add `templatesProvider` / `exercisesProvider` (or reuse existing list calls) for picker and freshness mapping; extend recommendation provider family key to include nullable template id; update all invalidations.

## Testing / Acceptance

- **Rust core:** new seed assertions (33 exercises, 8 templates, all `KneeLoad::None`, lower body ids/order/targets/swap groups, no seated calf in lower body; updated guide/provenance ids); `MuscleGroup` 17 entries + recovery/weekly tests with new groups + serde names; template `is_extra` round-trip and default-false on old blobs; deload/progression histories unaffected by template order.
- **Rust portability/DB:** v3 export/roundtrip; v1 & v2 imports default new settings fields; v3 missing field/unknown field/invalid `rotation_order` (unknown id, duplicate, too long) reject atomically; settings JSON blob missing new fields loads defaults; existing DB reopen idempotently adds 5 exercises + 1 template.
- **Bridge:** `recommendation_for_template` for every split/ex extra template including progression history (LEVEL UP badge on chosen Pull B), deload/express/trim precedence, warm-up gating, optional calf, rejected invalid/other-split/disabled-extra ids, and allowed extra when a prior session uses it; rotation order honored for 4-day and 3-day, wrapping, custom order persisted in settings, completed extra session does not advance rotation, abandoned session doesn't advance; `todays_recommendation` existing tests remain green. Extra sessions remain ordinary sessions for readiness/streak/consistency/analytics (no special weighting/exclusion) *(builder-check ruling #3)*.
- **Dart unit/widget:** rotation order effective-order helper; freshness/warning helper; picker lists ordered days, next-up chip, last done labels, extra hidden unless toggle on, selecting day changes provider arg and hero; Reset clears; warning shown but Start enabled; lower body disclaimer visible; settings reorder/toggle saved via fake repository; player uses selected-template recommendation (no fallback) and logs chosen templateId; new muscle labels/targets/SVG regions; exercise guide coverage 33 ids; provenance CSV/asset gate includes new pairs.
- **E2E/integration:** extend Maestro dashboard or add `06_regimen.yaml` (launch → Change workout → pick Pull A / enable lower if feasible → Start → assert title → finish/back → next-up advanced); integration test asserts chosen-template flow through real bridge. Update CI e2e flow lists.
- **Gates:** `tool/check_all.sh --full`, `tool/check_codegen.sh`, asset gate, flutter analyze/test, cargo test/clippy pedantic; coverage thresholds held or improved; no lowering gates.

## Phasing (implementation plan order)

1. Core model/data: MuscleGroup additions, new exercises + template + seed tests, settings fields + backup v3 + tests.
2. Bridge: selected-template recommendation, rotation order, extra-session semantics, codegen + tests.
3. Dart data layer: repository/provider additions + fakes.
4. Dashboard picker + freshness warnings + hero selection/reset.
5. Player selected-template path (remove naive fallback) + lower-body disclaimer.
6. Settings Regimen reorder/toggle + labels.
7. Guides/assets/provenance for 5 exercises; test/E2E coverage; full gates.

## Approaches Considered

- **A (chosen): Manual day picker + real bridge recommendations for the chosen template + persisted rotation order + opt-in Lower Body (Knee-Safe) extra.** Directly solves the "did push yesterday, pivot to pull/lower" case, follows app consensus (pick/reorder/advance on completion), keeps rotation deterministic and explainable, and honors the knee rule honestly without pretending to offer a leg day.
- **B: Add more split presets only (e.g., PPL/Upper-Lower templates).** More templates but still rigid rotation; doesn't let the user pivot today without knowing their own split; adds more volume/deload/seed surface without solving the actual complaint. Rejected.
- **C: Fully recovery-driven next workout (Fitbod-style).** Would pick fresh muscles automatically, but overstates the precision of 48–72h zones, conflicts with deterministic explainable behavior and user expectations of a fixed split, and is much larger scope. Rejected; only use existing recovery map for non-blocking hints.
- **D: Hard-block consecutive same-focus days / call it Leg Day.** Evidence for hard spacing bans is weak and removing user autonomy is worse UX; "Leg Day" would overpromise since quads/hamstrings cannot be loaded under the knee constraint. Rejected; opt-in honestly labeled Lower Body with disclaimer instead.
