# Exercise diagram accuracy Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Audit all 33 seeded exercise diagrams multimodally and replace or re-author every misleading one, keeping provenance, attribution, guide notes, Dart mappings and tests in sync.

**Architecture:** A render harness turns every referenced SVG/raster into an inspectable 512-px image; a findings report classifies each pose S0–S4 and queues fixes; batches fix one severity class at a time by sourcing correct CC BY-SA art or authoring an IronDial original, updating every coupled record in the same commit; a final gate re-runs the checker/tests and reviews every changed diagram side by side.

**Tech Stack:** Flutter/Dart, Rust seed catalog (read-only), SVG assets, `qlmanage` + the `read` image tool, Python stdlib checker, Markdown docs.

**Spec:** `docs/superpowers/specs/2026-12-20-exercise-diagram-accuracy-design.md`

## Global Constraints

- 33 pose keys; `provenance.csv` key set must equal the `def("…")` IDs in `seed.rs`; no new pose keys.
- Licences: `CC BY-SA 4.0` or `CC BY-SA 3.0` only; record the exact source URL and author for every file.
- Size: unique referenced assets ≤ 2,500,000 bytes (baseline 954,669); run the checker after every batch.
- Kinds: `svg_pair` = exactly 2 files, `single_still` = 1, `gif` = 1; only `dip_bar_leg_raise` may have an empty file column.
- `assets/exercises/cc/**` is replace-only: never edit, recolour, crop or re-encode; delete the old file and add a new filename.
- `assets/exercises/original/**` is IronDial-owned; editing is allowed but requires a provenance and `ATTRIBUTION.md` update.
- Every file under `cc/` and `original/` must stay referenced by ≥1 provenance row (no orphans).
- Do not change the 21 documented `diagramVariantNote` entries unless their media is replaced.
- Keep `kDiagramAssets` 1:1 with `provenance.csv` (kind, stem, extension).
- Preserve IDs, `BenchAngle`, `DipBarHeight`, tempo and `KneeLoad` in `seed.rs`.
- Render at 512: `qlmanage -t -s 512 -o <outdir> <file.svg>`; inspect the PNG with `read`.
- Use `/Users/shaleensharma/flutter/bin/flutter`; work on `fix/exercise-diagram-accuracy`, never commit to `main`.

## Review Focus

- Judging from filenames or the existing variant note instead of the rendered image.
- Replacing a shared file (`cs_db_row` pair, `inv_row.jpg`, `flat_db_press` pair) without updating every sharing pose.
- Leaving the old file on disk (orphan) or overwriting the same path (indistinguishable from an in-place edit).
- Fixing the picture but leaving the guide note/test asserting the old mismatch (or vice versa).
- Claiming a licence or author the source page does not support.
- Exceeding the 2.5 MB cap with verbose original SVGs.
- Marking a pose FIXED without a post-change render and side-by-side check.
- Changing `asset_kind` or extension without updating `lib/widgets/exercise_diagram.dart`.

---

### Task 1: Render harness and findings-report format

**Files:**
- Create: `tool/render_exercise_diagrams.sh`
- Create: `docs/superpowers/specs/2026-12-20-exercise-diagram-audit-findings.md`
- Test: render output only under `/private/var/folders/2w/8ly4glt14d50w43q9zbvlf600000gn/T/opencode/diagram-audit/`

**Interfaces:**
- Consumes: `assets/exercises/provenance.csv`, `assets/exercises/{cc,original}/**`
- Produces: `tool/render_exercise_diagrams.sh <outdir>` → exit 0; one render per unique referenced file (56); `<outdir>/manifest.tsv` with `pose_key<TAB>source_file<TAB>render_path` per line.

- [ ] **Step 1: Write `tool/render_exercise_diagrams.sh`** with `set -euo pipefail`, ROOT resolved from the script path, and a required `<outdir>` argument. Parse the CSV with an inline `python3` stdlib snippet that skips `#` lines and emits `pose_key;file` for each non-empty `file` entry; dedupe paths preserving first-seen order. For each `.svg`, run `qlmanage -t -s 512 -o "$OUT" "$ROOT/$rel" >/dev/null 2>&1` and fail if `"$OUT/$(basename "$rel").png"` is missing; for rasters (`.png/.jpg/.gif/.webp`) copy the file to `"$OUT/$(basename "$rel")"`. Append `key<TAB>rel<TAB>render` to `manifest.tsv`.
- [ ] **Step 2: Run it:** `bash tool/render_exercise_diagrams.sh /private/var/folders/2w/8ly4glt14d50w43q9zbvlf600000gn/T/opencode/diagram-audit`. Expected: 56 manifest lines and 56 renders (33 pairs/stills across 56 unique files; `dip_bar_leg_raise` contributes none).
- [ ] **Step 3: Spot-check legibility:** `read` three renders (one pair's start, its end, one raster still) and confirm the figure is legible at 512.
- [ ] **Step 4: Create the findings doc skeleton** with: scope header (33 pose keys, 56 files, harness command), severity legend S0–S4 copied from the spec, the expected-depiction rubric (name/guide → seed → note last), the file-row header `| pose_key | file | observed | expected | severity | decision | status |`, the verdict-line format, the fix-queue header, and the note-reconciliation vocabulary (`ACCURATE`/`STALE`/`MISLEADING`).
- [ ] **Step 5: Commit:** `git add tool/render_exercise_diagrams.sh docs/superpowers/specs/2026-12-20-exercise-diagram-audit-findings.md && git commit -m "test: add multimodal exercise diagram audit harness"`.

### Task 2: Full multimodal audit → findings table and fix queue

**Files:**
- Modify: `docs/superpowers/specs/2026-12-20-exercise-diagram-audit-findings.md`
- Test: none (audit only; no asset or source changes in this task)

**Interfaces:**
- Consumes: Task 1 renders and `manifest.tsv`; `lib/core/exercise_guides.dart` (setup/steps/mistakes); `rust/crates/iron_core/src/seed.rs`; `assets/exercises/provenance.csv`.
- Produces: 56 file rows; 33 verdict lines; a fix queue sorted by severity then pose key; note reconciliation for the 21 documented notes.

- [ ] **Step 1: Expected depiction per pose.** For each of the 33 pose keys, write one line from the exercise name + guide setup/steps + seeded `BenchAngle`/`DipBarHeight`/`LoadType`/tempo before looking at the render.
- [ ] **Step 2: Observe every render.** For each pose, `read` all its renders (start + end for pairs, the still otherwise) and describe in plain words: stance/support, body position, implement and count, grip, and the arm/leg path from start to end.
- [ ] **Step 3: Classify.** Score each defect S1–S4 per the spec; pose severity = max; write the verdict line `pose_key — S<n> — <decision> — <rationale>`.
- [ ] **Step 4: Reconcile the note.** Mark each existing `variant_note`/`diagramVariantNote` `ACCURATE`, `STALE` (mismatch no longer exists) or `MISLEADING` (understates it).
- [ ] **Step 5: Decide and queue.** Assign `REPLACE-SOURCE` (with a named candidate URL or search direction), `AUTHOR-ORIGINAL`, `KEEP-DOCUMENTED` or `ESCALATE` per spec §7; add every S1–S3 pose to the fix queue with its residual-mismatch column.
- [ ] **Step 6: Sanity-check and sort.** 56 file rows, 33 verdict lines, exactly one decision per pose, no S1–S3 pose missing from the queue; sort severity desc then `pose_key`.
- [ ] **Step 7: Commit:** `git add docs/superpowers/specs/2026-12-20-exercise-diagram-audit-findings.md && git commit -m "docs: record multimodal exercise diagram audit findings"`.

### Task 3: Fix batch S1 (wrong movement) + the per-fix checklist

**Files:**
- Modify: `assets/exercises/provenance.csv`, `ATTRIBUTION.md`, `lib/core/exercise_guides.dart`, `lib/widgets/exercise_diagram.dart` (only if the mapping changes), findings doc
- Create/Delete: new files under `assets/exercises/original/` or `assets/exercises/cc/`, and the replaced old files
- Test: `python3 tool/check_exercise_assets.py`, `test/exercise_guides_test.dart`, `test/exercise_diagram_test.dart`

**Interfaces:**
- Consumes: every `S1` row of the Task 2 fix queue.
- Produces: per S1 pose a provenance row + attribution entry + guide note + mapping + test expectation that agree, with status `FIXED`, `PARTIAL` or `DEFERRED (reason)` in the findings report.

- [ ] **Step 1: Archive the before render.** Re-render the current files and record the "before" PNG path in the findings row.
- [ ] **Step 2: Search candidates.** Check `https://raw.githubusercontent.com/everkinetic/data/main/dist/svg/` (via the GitHub contents API or web search), Wikimedia Commons, then wger. Download candidates to the temp dir, render and `read` them; keep the exact URL only if the image truly depicts the movement.
- [ ] **Step 3: Decide by spec §7.** `REPLACE-SOURCE` only if the candidate matches movement + body position and is not worse on equipment/grip; otherwise `AUTHOR-ORIGINAL` (line-art start/end pair under `assets/exercises/original/`, dark ink on white, no text, modest viewBox).
- [ ] **Step 4: Place files.** Add new file(s) under a new filename; `git rm` the old file(s) once no row references them (split shared files first).
- [ ] **Step 5: Update the CSV row:** `file`, `source_url` (one per file, same order), `license`, `author`, `variant_note` (empty if exact, honest residual otherwise).
- [ ] **Step 6: Update `ATTRIBUTION.md`** (per-source credit section or Originals list; keep the not-vendored section truthful).
- [ ] **Step 7: Update consumers:** `kDiagramAssets` in `lib/widgets/exercise_diagram.dart` if stem/extension/kind changed; `diagramVariantNote` in `lib/core/exercise_guides.dart` and the pinned expectations in `test/exercise_guides_test.dart` in the same commit.
- [ ] **Step 8: Gate the change:** `python3 tool/check_exercise_assets.py` → `OK`; `/Users/shaleensharma/flutter/bin/flutter test test/exercise_guides_test.dart test/exercise_diagram_test.dart` → pass.
- [ ] **Step 9: Verify visually.** Render the new file(s), view them next to the archived before render, set status `FIXED`/`PARTIAL`, and record the verdict.
- [ ] **Step 10: Commit:** `git commit -m "fix: correct <pose> exercise diagram"` (one commit per pose, or one batch commit listing the poses in the body).

### Task 4: Fix batch S2 (wrong body position)

**Files:** same as Task 3, restricted to S2 poses.

**Interfaces:**
- Consumes: S2 rows of the fix queue.
- Produces: S2 poses resolved or deferred, with the same record agreement as Task 3.

- [ ] **Step 1:** For each S2 pose, apply Task 3 Steps 1–10 unchanged.
- [ ] **Step 2: Batch rule:** the candidate must match the seated/bench/bar geometry (e.g. seated on an 85° pad, hands on the 79 cm bar, prone at 30°). If it only fixes the movement but keeps the wrong position, `AUTHOR-ORIGINAL`.
- [ ] **Step 3: Shared-file rule:** if one sharer needs different art, split the shared file per pose, update every sharing row, delete the old file, and re-render all sharers before committing.

### Task 5: Fix batch S3 (wrong equipment or grip)

**Files:** same as Task 3, restricted to S3 poses.

**Interfaces:**
- Consumes: S3 rows of the fix queue.
- Produces: S3 poses resolved or deferred.

- [ ] **Step 1:** For each S3 pose, apply Task 3 Steps 1–10 unchanged.
- [ ] **Step 2: Batch rule:** a candidate with correct movement/position but the wrong implement or count is not a fix (`barbell` for dumbbells, two DBs for the single cupped PowerBell, wrong grip). Author an original if no exact-variant art exists.
- [ ] **Step 3:** Change a grip/equipment note only when the media actually changed; otherwise leave the 21 documented notes untouched.

### Task 6: Keep S4 and resolve the missing `dip_bar_leg_raise`

**Files:**
- Modify: `assets/exercises/provenance.csv`, `ATTRIBUTION.md`, `lib/core/exercise_guides.dart`, `lib/widgets/exercise_diagram.dart`, findings doc
- Create: `assets/exercises/original/dip_bar_leg_raise_start.svg` / `_end.svg` (if authored)
- Test: `test/exercise_guides_test.dart`, `python3 tool/check_exercise_assets.py`

**Interfaces:**
- Consumes: S4 and `dip_bar_leg_raise` rows.
- Produces: S4 poses kept with accurate notes; `dip_bar_leg_raise` either fixed (asset_kind `svg_pair`, real files, note removed) or `DEFERRED (reason)`.

- [ ] **Step 1:** For each S4 pose, confirm the note is accurate and make no asset change; set status `KEEP`.
- [ ] **Step 2:** For `dip_bar_leg_raise`, author a hanging-on-dip-bars start/end pair (knees tucked or legs raised) if the batch budget allows. If vendored: change the row to `svg_pair` with the two files, remove the empty-file exception usage, replace the `'No diagram yet'` note, update the `gif` entry in `kDiagramAssets`, and update the test expectation.
- [ ] **Step 3:** If not authored, keep the placeholder and the documented note, and record `DEFERRED (no licensed source; original pair needs authoring time)` with the next step.
- [ ] **Step 4: Gate and commit:** checker `OK`, targeted tests pass, `git commit -m "fix: add parallel-bar leg raise diagram"` (or `docs: defer dip_bar_leg_raise diagram`).

### Task 7: Cross-cutting reconciliation

**Files:**
- Modify: `assets/exercises/provenance.csv`, `ATTRIBUTION.md`, `lib/core/exercise_guides.dart`, `lib/widgets/exercise_diagram.dart`, findings doc (only if an inconsistency is found)
- Test: `test/exercise_guides_test.dart`

**Interfaces:**
- Consumes: the full fix-batch diff.
- Produces: a reconciled state where every record agrees for every changed pose; zero stale notes, zero orphan files, zero mapping drift.

- [ ] **Step 1:** List every pose whose media changed (`git diff --name-status origin/main...HEAD -- assets/exercises`). For each, diff the CSV row, `ATTRIBUTION.md`, guide note, Dart entry and test expectation against the new files.
- [ ] **Step 2: Shared-file check:** `grep -E 'cs_db_row|inv_row|flat_db_press' assets/exercises/provenance.csv`; every sharing row must point at existing files and no old shared file may be orphaned.
- [ ] **Step 3: Note pruning:** for each of the 21 originally documented notes, confirm it is unchanged (media unchanged) or rewritten/removed (media replaced) with the test updated; no note may describe a mismatch that no longer exists.
- [ ] **Step 4: Mapping diff:** compare `kDiagramAssets` to the CSV row by row (kind, stem, extension); fix drift.
- [ ] **Step 5: Attribution mirror:** confirm each author/source group in `ATTRIBUTION.md` matches the CSV, including the Originals list and the "deliberately not vendored" section.
- [ ] **Step 6: Size and freshness:** `python3 tool/check_exercise_assets.py` prints the byte total; confirm ≤ 2,500,000 with headroom.
- [ ] **Step 7: In-place-edit guard:** `git diff --name-status origin/main...HEAD -- assets/exercises/cc | grep '^M'` must output nothing.
- [ ] **Step 8: Commit:** `git commit -m "docs: reconcile exercise diagram provenance, notes, and mappings"` (only if changes were needed).

### Task 8: Verification gates and final visual review

**Files:**
- Modify: `docs/superpowers/specs/2026-12-20-exercise-diagram-audit-findings.md` (final statuses and PASS/FAIL column)
- Test: `tool/check_exercise_assets.py`, `tool/check_all.sh`, the three exercise Flutter test files

**Interfaces:**
- Consumes: the reconciled branch.
- Produces: a green branch with an audit report where no S1–S3 item is `OPEN` without a reason, plus a list of deferred poses as open risks.

- [ ] **Step 1:** `python3 tool/check_exercise_assets.py` → `OK`, total bytes ≤ 2,500,000.
- [ ] **Step 2:** `/Users/shaleensharma/flutter/bin/flutter analyze` → clean.
- [ ] **Step 3:** `/Users/shaleensharma/flutter/bin/flutter test test/exercise_guides_test.dart test/exercise_diagram_test.dart test/exercise_skeleton_test.dart` → pass.
- [ ] **Step 4:** `tool/check_all.sh` → green (run `--full` if Dart coverage moved).
- [ ] **Step 5:** Final side-by-side review: for every changed pose key, render the new start/end/still and view it next to the archived before render; record PASS/FAIL. Any FAIL goes back to its owning batch task.
- [ ] **Step 6:** Confirm the findings report has no `OPEN` S1–S3 item without a `DEFERRED` reason, and copy deferred poses into the PR's open-risks section.
- [ ] **Step 7:** Present integration options (PR / merge request) to the user; do not merge or push to `main`.
