# Exercise Diagram Accuracy Audit — Findings

**Date:** 2026-12-20
**Branch / worktree:** `fix/exercise-diagram-accuracy` (`.worktrees/diagram-accuracy`)
**Spec:** `docs/superpowers/specs/2026-12-20-exercise-diagram-accuracy-design.md`
**Plan:** `docs/superpowers/plans/2026-12-20-exercise-diagram-accuracy.md`

## Scope

- 33 pose keys, 56 unique referenced files (42 under `assets/exercises/cc/`,
  14 under `assets/exercises/original/`); `dip_bar_leg_raise` has no file.
- Shared files are rendered once: `cs_db_row_start.png` / `cs_db_row_end.png`
  (`cs_db_row_neutral`, `cs_db_row_wide`), `inv_row.jpg` (`inv_row_overhand`,
  `inv_row_underhand`), `flat_db_press_start.svg` / `_end.svg` (`flat_db_press`,
  `floor_press_db`).
- Harness:

  ```sh
  bash tool/render_exercise_diagrams.sh \
    /private/var/folders/2w/8ly4glt14d50w43q9zbvlf600000gn/T/opencode/diagram-audit
  ```

  SVGs are rasterised at 512 px with `qlmanage`; rasters are copied as-is.
  `manifest.tsv` maps `pose_key<TAB>source_file<TAB>render_path`. Render PNGs
  are audit evidence in the temp dir, never committed assets.

## Expected-depiction rubric

For each pose the expected picture is derived in this order, and the existing
variant note is read **only after** the observed description is written down:

1. **Name + guide** (`lib/core/exercise_guides.dart` setup/steps/mistakes) —
   what the user is told to do.
2. **Seed constraints** (`rust/crates/iron_core/src/seed.rs`) — bench angle
   (0°/30°/45°/85°), dip-bar height (79/86/93 cm), load type (pair, single,
   bodyweight), tempo, knee load.
3. **Existing note** (`variant_note` / `diagramVariantNote`) last, as a check.

## Severity legend

| Class | Name | Definition |
| --- | --- | --- |
| S1 | Wrong movement | Depicts a different exercise or movement pattern |
| S2 | Wrong body position | Same movement family, wrong posture, support, or apparatus geometry |
| S3 | Wrong equipment / grip | Wrong implement, count, grip, or load placement |
| S4 | Minor style | Anatomy/style/amplitude difference that does not mislead |
| S0 | Matches | No defect worth noting |

A pose key's severity is the maximum over its files and defects; tie-break
S1 > S2 > S3 > S4. A diagram is *misleading* when a user following only the
picture would set up or move differently in a way that changes the trained
muscle, the joint action, or safety.

## File rows

`| pose_key | file | observed | expected | severity | decision | status |`

<!-- filled in Task 2 -->

## Verdicts

`pose_key — S<n> — <decision> — <rationale>`

<!-- filled in Task 2 -->

## Fix queue

Sorted by severity then pose key.

| severity | pose_key | decision | source candidate | residual mismatch | status |
| --- | --- | --- | --- | --- | --- |

<!-- filled in Task 2 -->

## Note reconciliation (the 21 documented notes)

| pose_key | note (short) | verdict (`ACCURATE` / `STALE` / `MISLEADING`) |
| --- | --- | --- |

<!-- filled in Task 2 -->

## Status vocabulary

- `OPEN` — defect confirmed, no fix yet.
- `FIXED` — artifact replaced and re-verified visually.
- `PARTIAL` — artifact improved but a residual mismatch remains (recorded in
  the variant note).
- `DEFERRED (reason)` — not fixed, with a written reason and next step.
- `KEEP` — S0/S4, no change.

## Final visual review

| pose_key | changed file(s) | before render | after render | verdict |
| --- | --- | --- | --- | --- |

<!-- filled in Task 8 -->
