# Exercise Diagram Accuracy Audit & Remediation — Design Spec

**Status:** Approved (2026-12-20) — approach fixed by the user; findings to be produced by execution.
**Worktree / Branch:** `.worktrees/diagram-accuracy` (`fix/exercise-diagram-accuracy`)
**Basis:** User report ("the svgs are actually sometimes comically misrepresentative of the exercises they represent"), read against `assets/exercises/provenance.csv`, `lib/core/exercise_guides.dart`, `rust/crates/iron_core/src/seed.rs`, and `tool/check_exercise_assets.py`. Recon confirmed the multimodal pipeline renders SVGs to PNG (`qlmanage`) and inspects them.

---

## 1. Intent & Why

Every diagram mismatch today is handled with words: a `diagramVariantNote` on the guide and a `variant_note` in `provenance.csv`. 21 of the 33 pose keys carry such a note, and several describe the picture showing a different posture or implement entirely (e.g. `seated_lat_raise`'s pair is a standing figure holding dumbbells at its sides; `seated_db_shrug` and `seated_hammer_curl` are standing; `incline_bar_pushup` is a floor push-up; `seated_oh_tri_ext` shows two dumbbells). A text caption does not fix a picture that teaches the wrong setup: a beginner watching the crossfade learns the wrong stance, the wrong bench angle, or the wrong implement before reading anything.

The root cause is sourcing by exercise family rather than by IronDial's exact variant. The library was inherited from Everkinetic's generic catalog and matched by movement pattern, not by the app's setup: seated on an 85° pad, hands on a 79/86/93 cm dip bar, one PowerBell versus a pair, chest-supported prone at 30°, floor-supported press.

This track audits **all 33 pose keys multimodally** and fixes every misleading diagram at the artifact level, not at the caption level.

## 2. Goals, Non-Goals & Anti-Goals

### Goals
1. Every one of the 33 pose keys has a recorded verdict backed by an inspected render of start, end and/or still.
2. Every S1–S3 defect is either fixed (replacement source art or an IronDial original) or explicitly deferred with a reason in the findings report.
3. For every replaced file, `provenance.csv`, `ATTRIBUTION.md`, the guide note, the Dart asset map and the guide tests move together in one commit.
4. The final state passes `python3 tool/check_exercise_assets.py`, the exercise guide/diagram Flutter tests, and a side-by-side visual review of every changed diagram.

### Non-Goals
- No change to exercise IDs, the seed catalog, `BenchAngle`/`DipBarHeight` values, tempos, or `KneeLoad`.
- No cooldown diagram work (`assets/exercises/cooldown/` is outside `provenance.csv` and this track).
- No new pose keys, asset kinds, or provenance columns.
- No runtime rendering redesign in `lib/widgets/exercise_diagram.dart` beyond keeping `kDiagramAssets` in sync with the CSV.
- No committed render PNGs (they are audit evidence in the temp dir, not assets).

### Anti-Goals
- A "less wrong" diagram that still teaches the wrong setup.
- Editing, recolouring, cropping or re-encoding a vendored Everkinetic/Commons file in place.
- Closing a finding without changing the artifact or recording a deferral (silent no-op).
- Churning diagrams that already match (S0).
- Breaking the shared-file or size-cap invariants while fixing one pose.

## 3. Sources of Truth & Binding Invariants

| Source | What it governs |
| --- | --- |
| `rust/crates/iron_core/src/seed.rs` | 33 exercise IDs, names, `BenchAngle`, `DipBarHeight`, `LoadType`, tempo, `KneeLoad`, form cue |
| `lib/core/exercise_guides.dart` | setup/steps/mistakes/breathe the diagram must agree with; `diagramVariantNote` |
| `assets/exercises/provenance.csv` | one row per pose key: file(s), source URL(s), licence, author, variant note |
| `ATTRIBUTION.md` | human-readable mirror of the CSV |
| `tool/check_exercise_assets.py` | the machine gate for all of the above |
| `lib/widgets/exercise_diagram.dart` | `kDiagramAssets`, transcribed 1:1 from the CSV |

Invariants (do not weaken):
- 33 pose keys; the CSV key set must equal the `def("…")` IDs parsed from `seed.rs`.
- `ALLOWED_LICENSES = {"CC BY-SA 4.0", "CC BY-SA 3.0"}` only.
- `MAX_BYTES = 2_500_000`; baseline is 954,669 bytes (0.955 MB), so ~1.5 MB of headroom.
- `svg_pair` = exactly 2 files; `single_still` = 1; `gif` = 1. The only empty-file row is `dip_bar_leg_raise` (`EMPTY_FILE_EXCEPTIONS`).
- Every file under `assets/exercises/cc/` and `assets/exercises/original/` is referenced by at least one row (no orphans).
- `assets/exercises/cc/**` is vendored third-party art: **replace only** (delete the old file, add a new one). `assets/exercises/original/**` is IronDial-owned and may be edited, but any visual change updates its provenance note and `ATTRIBUTION.md`.
- The 21 documented `diagramVariantNote` entries do not change unless their media is replaced.
- `kDiagramAssets` stays 1:1 with `provenance.csv` (kind, stem, extension).

## 4. Severity Taxonomy

A diagram is **misleading** when a user following only the picture would set up or move differently from the guide in a way that changes the trained muscle, the joint action, or safety. Style-only differences are not misleading.

| Class | Name | Definition | Example | Action |
| --- | --- | --- | --- | --- |
| S1 | Wrong movement | Depicts a different exercise or movement pattern | A pull-up for a bodyweight row; supine floor raises for parallel-bar leg raises | Must fix |
| S2 | Wrong body position | Same movement family, wrong posture, support, or apparatus geometry | Standing for seated; floor for low bar; head-on-bench for chest-supported 30°; bench press for floor press | Must fix |
| S3 | Wrong equipment / grip | Barbell for dumbbells; two dumbbells for one; wrong grip or load placement | Two DBs sweeping for a single cupped PowerBell | Must fix |
| S4 | Minor style | Anatomy/style/amplitude difference that does not mislead | Clothing, shading, subtle shrug amplitude between frames | Keep; note only |
| S0 | Matches | No defect worth noting | Exact-match Everkinetic press pair | Untouched |

A pose key's severity is the maximum over its files and defects; each defect is still recorded separately. Tie-break S1 > S2 > S3 > S4.

## 5. Audit Method (Multimodal)

For every pose key, render each file and actually look at it:

```sh
qlmanage -t -s 512 -o "$OUT" assets/exercises/cc/<file>.svg   # → $OUT/<file>.svg.png
```

`read` accepts the PNG; raster stills (`.png`, `.jpg`) are inspected directly. The expected depiction for each pose is derived from three sources, in this order:

1. the exercise **name** and the guide's **setup/steps/mistakes** (what the user is told to do);
2. `seed.rs` constraints (bench angle, dip-bar height, load type, tempo, knee load);
3. the existing `variant_note`/`diagramVariantNote` **only after** the observed description is written down, so the note cannot anchor the judgement.

For pairs, judge the **motion across start→end** (does the end frame show the intended peak?), not one frame. Record what the figure is doing, where the support is, what the implement is, and how many of them. A file that cannot be rendered or read is itself a finding (blocked evidence), not a pass.

## 6. Findings Record Format

A single report, `docs/superpowers/specs/2026-12-20-exercise-diagram-audit-findings.md`, containing:

- scope header (33 pose keys, 56 files, harness command);
- one **file row** per rendered file:

  `| pose_key | file | observed | expected | severity | decision | status |`

  with `observed` a plain description ("standing, dumbbells at sides, no abduction"), `expected` from the rubric, and `decision` one of `REPLACE-SOURCE`, `AUTHOR-ORIGINAL`, `KEEP-DOCUMENTED`, `ESCALATE`;
- one **verdict line** per pose key: `pose_key — S<n> — <decision> — <one-line rationale>`;
- a **fix queue** sorted by severity then pose key, with a `source candidate` column and a `residual mismatch` column;
- a note-reconciliation column for the existing 21 notes: `ACCURATE`, `STALE` (mismatch no longer exists), or `MISLEADING` (understates it);
- a status vocabulary: `OPEN`, `FIXED`, `PARTIAL`, `DEFERRED (reason)`, `KEEP`.

Sanity checks before the report is accepted: 33 verdict lines, 56 file rows, every pose has exactly one decision, every S1–S3 pose has a non-empty fix-queue entry.

## 7. Remediation Decision Rules

1. **Source first.** Search the documented repositories for correct CC BY-SA art: `github.com/everkinetic/data` (`dist/svg`), Wikimedia Commons, wger. Render and view every candidate **before** vendoring it.
2. **REPLACE-SOURCE** only if the candidate (a) depicts the same movement, (b) matches the body position/support/apparatus geometry, and (c) is not worse on equipment or grip than the current art, while being strictly better on at least one S1–S3 axis and introducing no new defect. Record any residual mismatch in `variant_note`.
3. **AUTHOR-ORIGINAL** when no candidate satisfies (2) or none exists: a simple, anatomically clear line-art start/end pair under `assets/exercises/original/`, matching the app's existing style (dark ink on white, no text, no colour, modest viewBox). Correct-but-generic art beats precise-but-wrong art; an original beats keeping misleading art.
4. **KEEP-DOCUMENTED** only for S4 (non-misleading). A text note is never the fix for S1–S3.
5. **Shared files split.** If one pose key needs different art from another that shares its file (the `cs_db_row` PNG pair, `inv_row.jpg`, the `flat_db_press` pair), give each pose key its own file(s), update every sharing row, and delete the old shared file (the checker rejects orphans).
6. **Deferral** is allowed only with a written reason and the next concrete step in the findings report (`DEFERRED (reason)`); the PR must list deferred poses as open risks.
7. **`dip_bar_leg_raise`** has no vendored file. Author an original pair if the batch budget allows; otherwise keep the documented placeholder and mark it `DEFERRED` with a reason.

## 8. Provenance, Attribution & Guide-Note Policy

For each replaced diagram, in one change:

- **New filename, old file deleted** whenever the artwork source changes (so the replacement is auditable in git; a same-path overwrite looks like an in-place edit).
- **`provenance.csv` row** updated: `file` (same order as `source_url`), `source_url` (one exact URL per file, `;`-separated), `license` (exact allowlist string), `author`, `variant_note` (empty when exact; otherwise an honest residual description).
- **`ATTRIBUTION.md`**: move the file between per-source credit sections / the Originals list, and keep the "deliberately not vendored" section truthful.
- **`diagramVariantNote`** in `exercise_guides.dart`: remove it when the new media matches the setup exactly, rewrite it when a residual mismatch remains, leave it untouched when the media did not change.
- **`test/exercise_guides_test.dart`**: its assertions pin specific substrings (`'Standing'`, `'dumbbells'`, `'dip bars'`, `'single'`, `'No diagram yet'`) and nulls; update them in the same commit as the note change.
- **`kDiagramAssets`**: update the stem/extension/kind if the replacement changed any of them.
- Run `python3 tool/check_exercise_assets.py` (exit 0, `OK`) before committing the batch.

## 9. Acceptance Criteria

1. All 33 pose keys audited with inspected renders; report has 33 verdict lines and 56 file rows.
2. Every S1–S3 defect is `FIXED`, `PARTIAL`, or `DEFERRED (reason)`; none is silently dropped.
3. `python3 tool/check_exercise_assets.py` prints `OK`, with total bytes ≤ 2,500,000.
4. `flutter analyze` and `flutter test test/exercise_guides_test.dart test/exercise_diagram_test.dart test/exercise_skeleton_test.dart` pass.
5. No pre-existing file under `assets/exercises/cc/` is modified in place (`git diff --name-status` shows no `M` entries there).
6. `provenance.csv`, `ATTRIBUTION.md`, guide notes, `kDiagramAssets` and guide tests agree for every changed pose.
7. Final side-by-side review (old render vs new render) recorded PASS/FAIL for every changed diagram.
8. No commit on `main`; integration options presented to the user.

## 10. Risks & Mitigations

| Risk | Mitigation |
| --- | --- |
| Authoring originals for many poses is slow | Source-first; batch similar poses; deferral with reason if the batch cannot finish |
| Network/source repo unavailable | Author an original; never keep misleading art because a download failed |
| Licence mislabel on downloaded art | Record the exact raw URL and verify the source page licence before vendoring; allowlist only CC BY-SA 4.0/3.0 |
| Size cap exceeded by new SVGs | Prefer simplified originals; check the checker's byte total after each batch |
| Shared file fixed for one pose, broken for another | Split files per pose; update every sharing row; re-render all sharers |
| Guide test fails after note changes | Update note and test in the same commit |
| "Fixed" by assumption | Verdicts require an inspected render; final side-by-side review is mandatory |

## 11. Verification

```sh
python3 tool/check_exercise_assets.py
/Users/shaleensharma/flutter/bin/flutter analyze
/Users/shaleensharma/flutter/bin/flutter test test/exercise_guides_test.dart test/exercise_diagram_test.dart test/exercise_skeleton_test.dart
tool/check_all.sh            # fast gates; --full if Dart coverage moves
```

Plus the final visual review: for every changed pose key, render the new start/end/still at 512 and view it next to the archived pre-change render.

## 12. Out of Scope

Cooldown stretch diagrams, the animated skeleton work, runtime SVG styling, and every other track in the workspace.

## 13. Reference Map

- `assets/exercises/provenance.csv`, `ATTRIBUTION.md`, `assets/exercises/{cc,original}/`
- `lib/core/exercise_guides.dart`, `lib/widgets/exercise_diagram.dart`
- `rust/crates/iron_core/src/seed.rs`
- `tool/check_exercise_assets.py`, `tool/check_all.sh`
- `test/exercise_guides_test.dart`, `test/exercise_diagram_test.dart`, `test/exercise_skeleton_test.dart`
- Prior related work: `docs/superpowers/plans/2026-12-18-exercise-cues-visual-audit-fixes.md`
