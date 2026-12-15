# IronDial Exercise Tutoring (Diagrams, Animation, Text Guides) — Design Spec

**Status:** Approved shape (2026-12-15); builder check complete — asset-inventory contract and exercise-aware tempo verbs ruled and incorporated. Research: `.superpowers/exercise-media-research.md` (CC inventory), `.superpowers/exercise-tutoring-ux-research.md` (patterns/evidence).

## Intent & Why
The user-facing gap: exercises are named ("PowerBells", bench angles, dip heights) but a first-time user does not know how to actually perform them. Evidence (Reo & Mercer 2004; Berkoff 2016; Weeks 2002): moving demos ≈ live instruction; sequential stills are the best static format; 1–2 pointed cues beat anatomy narration; tempo pacing improves eccentric adherence. This spec adds per-exercise tutoring to IronDial: text guides for all 28 exercises, licensed start/end SVG diagrams with a tempo-paced crossfade loop, and (phase 2 of this build) hand-authored animated skeletons for the highest-risk lifts.

## Goals
1. "How to" affordance on every exercise in the workout player (setup card) and swap sheet; opens a bottom sheet without leaving the workout.
2. Text guide per exercise: Setup (≤3 steps) → Do (4–5 steps) → Breathe (1 line) → Tempo decoded from the seeded tempo string (E-B-C-T expanded to words; `Isometric` = hold) → Common mistakes with fixes (2–3) → existing knee-safe cue (first `formCues` entry, always shown, never buried).
3. Diagram per exercise: Everkinetic CC BY-SA start/end SVG pair (24/28 day-one), crossfading loop paced by tempo segment durations (total cycle = E+B+C+T seconds, min 2s, max 8s clamp; isometric = static peak with slow pulse or static + caption "Hold"), play/pause toggle.
4. Original authored SVG pair for `dead_bug_bench` (the one true CC gap) in matching simple style.
5. Reduced-motion support: if `MediaQuery.disableAnimationsOf(context)` **or** `reduceMotionOf(context)` (iOS sets only the latter), show the start still with tap-to-toggle peak; tempo always also available as decoded text.
6. Phase 2 animated skeletons: CustomPainter stick figures with per-exercise joint keyframes (start/peak poses), eased interpolation segmented by tempo (phase caption + progress), play/pause, reduced-motion = still + tap-step. Pilot set (10): `flat_db_press`, `incline_db_press`, `floor_press_db`, `chest_dips`, `upright_tricep_dips`, `cs_db_row_neutral`, `inv_row_overhand`, `flat_db_pullover`, `dip_bar_leg_raise`, `dead_bug_bench`. Skeleton replaces the SVG crossfade for pilot exercises; SVG stills remain fallback.
7. Attribution: `ATTRIBUTION.md` at repo root (per-asset provenance: title, author, license, source URL) + in-app Settings → "Exercise diagrams" credits sheet listing Everkinetic/CC BY-SA sources with license names. Assets committed pristine (no file modification; runtime tint only, if any) — ShareAlike hygiene: third-party assets segregated under `assets/exercises/cc/`, originals under `assets/exercises/original/`.
8. All existing gates green (analyze/test/coverage ≥90 Rust / ≥84 Dart, Maestro incl. new flow, codegen unchanged — no Rust changes in this spec except none planned; if skeleton pose data must live in Dart only, zero bridge regen).

## Non-Goals
- No video (MP4/GIF stock): license grey zones (ExerciseDB bans redistribution/cache; Kaggle dumps convey nothing; stock standalone-repo risk), size 15–70 MB, no Linux/Windows `video_player` support.
- No camera/pose-estimation form checking (sagittal-only accuracy, bench occlusion, privacy) — deferred indefinitely.
- No per-user form scores/AI coaching.
- No changes to catalog/progression/dial/knee-safety semantics. Diagrams are illustrative; text/setup is authoritative for IronDial's exact bench/dip/dumbbell variants (several CC poses are B-grade variants — standing vs seated etc. — sheet carries a small caption "Diagram may show a variant; follow the steps" on those, mapped in data).

## Constraints
- Offline bundled assets only; total added bundle ≤ ~2 MB (target ~0.8 MB).
- License: single provenance chosen deliberately — **GitHub `everkinetic/data` CC BY-SA 4.0** (verify LICENSE file in that repo at implementation time; if ambiguous, fall back to Commons CC BY-SA 3.0 per-file — record choice + per-file license in ATTRIBUTION.md/provenance CSV). No NC/ND assets. wger floor-press still only if author identifiable; otherwise `floor_press_db` uses the flat-press pair variant caption (it shares `horiz_push` pose family) — decide in plan with evidence.
- Guides data lives in Dart (`lib/features/workout_player/exercise_guides.dart` or `lib/core/exercise_guides.dart` — builder's pick, one map keyed by `svg_pose_key` == exercise id, matching Rust seed convention). Coverage test asserts every seeded id (hardcoded expected 28-id list mirroring SPEC §3.3) has a guide with all sections non-empty.
- Tempo parsing: seeded strings are `E-B-C-T` digits or `Isometric`; parser handles both + malformed → fallback text "Steady tempo". Cycle/pacing derives from parsed segments (phase 2) / total (phase 1 crossfade).
- Accessibility: ≥48dp targets (existing steppers), play/pause labeled, diagram semanticsLabel = exercise name + "start position"/"end position", reduced-motion as above.

## Data / Assets
- Asset inventory contract *(builder-check ruling)*: provenance.csv is the source of truth — one row per pose_key with `asset_kind: svg_pair|single_still|gif`, file path(s), source/author/license. Files live under `assets/exercises/cc/` named by asset (not forced `_start/_end` for singles/gif); **shared assets are referenced once** via the Dart-side pose→asset mapping (e.g. both chest-supported rows share one PNG pair, underhand row reuses the overhand-row pair), never duplicated on disk. Widget modes: `svg_pair` = tempo crossfade + play/pause; `single_still` = static image, no transport (tap is no-op); `gif` (`dip_bar_leg_raise` only) = `Image.asset` loop, no transport, reduced-motion shows an extracted first-frame still vendored alongside. Candidates: `floor_press_db` (wger JPG only if author resolvable from wger API, else reuse flat-press SVG pair with variant caption), `dip_bar_lsit_hold` (parallette JPG still). Builder verifies each candidate visually (download + open) before committing; any candidate that clearly teaches the wrong movement is dropped to variant-caption or original-authored fallback. Bundle cap for vendored phase-1 media: ≤2.5 MB uncompressed (leg-raise GIF may be transcoded to animated WebP with ffmpeg if available; otherwise GIF as-is).
- `assets/exercises/original/dead_bug_bench_start.svg` / `_end.svg` (+ any dropped-candidate replacements), authored simple stick-on-bench diagrams.
- `assets/exercises/provenance.csv` (pose_key, file, source_url, license, author) — generated/maintained alongside downloads; ATTRIBUTION.md mirrors it.
- Pubspec assets declaration for `assets/exercises/cc/` + `assets/exercises/original/`.
- Guide map type: `ExerciseGuide { setup: List<String>, steps: List<String>, breathe: String, mistakes: List<String>, diagramVariantNote: String?, eccentricVerb: String, concentricVerb: String }` — verbs are exercise-aware *(builder-check ruling)*: e.g. press → Lower/Press, pullover → "Lower behind your head"/"Pull over your chest", rows → Lower/Row. Tempo text via `decodeTempo(String, {required String eccentricVerb, required String concentricVerb}) -> String` (unit-tested: `3-1-1-0` + Lower/Press → "Lower 3s · pause 1s · Press 1s · pause 0s — steady"; generic fallback verbs Lower/Lift when a guide somehow lacks verbs; `Isometric` → "Hold the position"; malformed → "Steady tempo"). Phase-2 phase captions reuse the same verbs.

## UI
- Player setup card: "How to" button (icon school/help + label) next to Swap; opens `showHowToSheet(context, exercise)` modal bottom sheet (draggable, scrollable): title, diagram area (crossfade or skeleton), transport row (play/pause, phase caption in phase 2), tempo line, sections in order Setup/Do/Breathe/Mistakes/Knee-safe cue (highlighted chip), variant note caption when present.
- Swap sheet rows: trailing info icon opens same sheet for that candidate.
- Settings: "Exercise diagrams & licenses" row → credits sheet (Everkinetic attribution + license summary + originals note).
- Dashboard: no change (first-encounter hint deferred; player entry suffices).

## Phase 2 Skeleton Engine (same build, after phase 1 tasks)
- `lib/widgets/exercise_skeleton.dart`: CustomPainter drawing stick figure (head circle, torso, limbs as thick rounded lines) + equipment hints per pose (bench line at angle, dumbbell rects in hands, dip-bar lines) from pose data: `SkeletonPose { joints: Map<Joint, Offset> }` for start/peak per pilot exercise, view side/front per exercise (front for raises/Arnold-type in pilot: none of pilot 10 are front-view except maybe leg raise — builder decides per exercise, document).
- Animation: `AnimationController` duration = tempo total; segment easing piecewise by E/B/C/T boundaries with captions from the guide's verbs (e.g. "Lowering…", "Pause", "Pressing…" for presses; "Pulling over…" for pullover); loop with 0.4s dwell at ends. Reduced motion: static start pose, tap toggles peak.
- Pose data: `lib/features/workout_player/skeleton_poses.dart` keyed by pose_key for pilot 10; joint coords in 0..1 normalized space (y down). Golden tests: render pilot poses to golden files? Existing test infra has no goldens — use widget tests asserting painter draws (no exception, semantics) + pose-data completeness test (all pilot keys present, joints within [0,1]).

## Testing / Acceptance
- Dart unit: decodeTempo cases; guide coverage (28 ids × sections non-empty, mistakes ≥2 each); provenance CSV ↔ asset files on disk consistency (test reads pubspec assets? simpler: a tool script `tool/check_exercise_assets.py` asserting every CSV row file exists + every asset file has a CSV row — wired into check_all --full or standalone CI step in flutter job).
- Widget: How-to sheet opens from player for a DB exercise and a dip-bar exercise (sections visible, diagram widget present, knee cue visible); reduced-motion (mock MediaQuery disableAnimations) shows static + tap toggles; play/pause toggles crossfade state.
- Maestro: new flow `05_howto.yaml` (launch → Today → Start → How to → assert Setup/Do text + diagram present → close). Explicit order 01→05 in scripts+CI (update run_e2e_local.sh + ci.yml lists).
- Integration test: open How-to in real app flow (assert sheet text) — extend app_flow_test minimally.
- Bundle check: script/report APK size delta ≤2 MB (CI apk job already builds; local measure in completion report).

## Approaches Considered
- **A (chosen): Hybrid** — CC Everkinetic stills crossfaded (phase 1) + authored skeletons replacing mismatches (phase 2) + full text guides. Real diagrams day one, license-clean, tiny bundle, skeleton engine reuses phase-1 poses.
- B: CC media only — faster, but pose-variant mismatches teach wrong positions and no real guidance text.
- C: Fully authored animation first — cleanest licenses/style, most upfront pose-authoring risk before anything ships.
- Rejected: GIF/WebP bundles (15–70 MB, one exercise only), MP4 (no desktop support, reshoot cost), Lottie/Rive (pipeline/licensing overhead), ExerciseDB/stock (license bans/grey zones).
