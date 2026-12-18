# Exercise Written Cues & Visual Diagrams Fix Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix all biomechanical, tempo, and visual-vs-written contradictions identified across the 33 exercises in `lib/core/exercise_guides.dart`, `assets/exercises/`, and `assets/exercises/provenance.csv`.

**Architecture:** Address the 3 written-cue inaccuracies in `lib/core/exercise_guides.dart` and the 2 undocumented visual mismatches (`flat_db_skullcrusher` and `dead_bug_bench`), then verify with `flutter test test/exercise_guides_test.dart` and SVG/widget rendering checks.

**Tech Stack:** Flutter / Dart (`lib/core/exercise_guides.dart`, `lib/widgets/exercise_diagram.dart`), SVG assets (`assets/exercises/`).

## Global Constraints

- Preserve all `ExerciseGuide` IDs and `seed.rs` alignment (`BenchAngle`, `DipBarHeight`, tempo, `KneeLoad`).
- Keep `provenance.csv` in sync with any asset or `diagramVariantNote` changes.
- Do not modify the 21 already-documented `diagramVariantNote` entries unless replacing their underlying media.

## Review Focus

- `standing_hip_extension`: Ensure no knee flexion is implied and no flat bench is referenced (`BenchAngle::None`, `KneeLoad::None`).
- `flat_db_skullcrusher`: Ensure visual and written cues agree on stabilizing the shoulder/upper arm and hinging strictly at the elbow.
- `dead_bug_bench`: Ensure `dead_bug_bench_end.svg` clearly shows contralateral (opposite arm + opposite leg) extension.
- `seated_db_ohp`: Ensure bottom cue reflects `2-0-1-0` tempo (controlled touch, no bounce, no extended pause).
- `cs_db_row_wide`: Ensure grip cue matches the 45–60° wide elbow path.

---

### Task 1: Fix Written Cue Inaccuracies in `lib/core/exercise_guides.dart`

**Files:**
- Modify: `lib/core/exercise_guides.dart:158-165` (`seated_db_ohp`)
- Modify: `lib/core/exercise_guides.dart:480` (`cs_db_row_wide`)
- Modify: `lib/core/exercise_guides.dart:721` (`standing_hip_extension`)
- Test: `test/exercise_guides_test.dart`

- [ ] **Step 1: Update `standing_hip_extension` setup cue**
  In `lib/core/exercise_guides.dart:721`, replace the flat-bench / hooked-behind-knee wording with a straight-knee-compatible setup (e.g., holding/resting the single PowerBell against the back of the thigh with the free hand, using a wall or dip bar for balance).
- [ ] **Step 2: Update `seated_db_ohp` tempo cue**
  In `lib/core/exercise_guides.dart:158` and `165`, replace `'Pause briefly at the shoulders...'` / `'pause before pressing'` with `'Touch shoulder height under control without bouncing before pressing again.'` to match `2-0-1-0` in `seed.rs:163`.
- [ ] **Step 3: Update `cs_db_row_wide` grip cue**
  In `lib/core/exercise_guides.dart:480`, update `'palms facing each other'` to `'palms facing behind you (or angled slightly inward)'` to match the 45–60° wide elbow path.
- [ ] **Step 4: Run exercise guides tests**
  Run: `flutter test test/exercise_guides_test.dart`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add lib/core/exercise_guides.dart && git commit -m "fix: align written exercise cues with biomechanics and seed tempo"`

---

### Task 2: Fix `dead_bug_bench_end.svg` Contralateral Extension

**Files:**
- Modify: `assets/exercises/original/dead_bug_bench_end.svg:17-19`
- Test: `test/exercise_guides_test.dart` (and visual inspection)

- [ ] **Step 1: Update `dead_bug_bench_end.svg` leg paths**
  In `assets/exercises/original/dead_bug_bench_end.svg`, swap the near leg and far leg poses so that when the near arm extends overhead, the **far** leg extends straight while the **near** leg remains in tabletop (depicting contralateral rather than ipsilateral extension).
- [ ] **Step 2: Verify SVG renders cleanly**
  Run: `flutter test test/exercise_guides_test.dart`
  Expected: PASS.
- [ ] **Step 3: Commit**
  `git add assets/exercises/original/dead_bug_bench_end.svg && git commit -m "fix: depict contralateral extension in dead_bug_bench_end.svg"`

---

### Task 3: Resolve `flat_db_skullcrusher` Shoulder-Pivot Visual Mismatch

**Files:**
- Modify: `assets/exercises/cc/flat_db_skullcrusher_start.svg` & `assets/exercises/cc/flat_db_skullcrusher_end.svg` (or `lib/core/exercise_guides.dart:193-210` & `assets/exercises/provenance.csv:13`)
- Test: `test/exercise_guides_test.dart`

- [ ] **Step 1: Decide between SVG edit/replacement or `diagramVariantNote`**
  - *Option A (Recommended):* Edit or replace `flat_db_skullcrusher_start.svg` and `flat_db_skullcrusher_end.svg` so the upper arms stay fixed/vertical and only the forearms hinge at the elbows.
  - *Option B (Fallback):* If keeping Everkinetic `0181` as-is, add a `diagramVariantNote` in `lib/core/exercise_guides.dart` and `assets/exercises/provenance.csv:13` explicitly noting that the diagram shows shoulder/upper-arm drift whereas IronDial keeps upper arms fixed and hinges only at the elbows.
- [ ] **Step 2: Run tests**
  Run: `flutter test test/exercise_guides_test.dart`
  Expected: PASS.
- [ ] **Step 3: Commit**
  `git add assets/exercises/ lib/core/exercise_guides.dart && git commit -m "fix: resolve flat_db_skullcrusher visual vs written cue mismatch"`
