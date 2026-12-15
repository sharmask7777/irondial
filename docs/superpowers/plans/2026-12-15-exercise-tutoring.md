# Exercise Tutoring (Diagrams, Animation, Text Guides) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development. Implementers AND reviewers: Muse Ember 1.1 (`opencode-go/muse-ember-1.1-free`, agent `general`, fresh sessions).

**Goal:** Every IronDial exercise gets a "How to" sheet: licensed start/end diagrams (Everkinetic CC BY-SA, tempo-paced crossfade), original dead-bug diagrams, animated skeleton for 10 pilot lifts, and full text guides (setup/steps/breathe/tempo/mistakes/knee-cue) for all 28.

**Architecture:** Dart-only feature (no Rust/bridge changes): vendored assets under `assets/exercises/{cc,original}/` governed by `provenance.csv` + `ATTRIBUTION.md`; guide/pose data keyed by `svg_pose_key` (== exercise id); `ExerciseDiagram` widget with asset-kind modes; CustomPainter skeleton engine for pilot poses.

**Tech Stack:** Flutter 3.50.3/Dart 3.14, flutter_svg (existing), fl_chart n/a, Maestro e2e, python3 stdlib scripts.

**Spec:** `docs/superpowers/specs/2026-12-15-exercise-tutoring-design.md` (incl. builder-check rulings) — binding.

## Global Constraints
- License hygiene: single provenance (GitHub `everkinetic/data` CC BY-SA 4.0 verified from its LICENSE file, else Commons CC BY-SA 3.0 per-file — record in provenance.csv); assets committed pristine (no file edits; runtime tint only); no NC/ND/ExerciseDB/stock assets; `dead_bug_bench` original-authored.
- Bundle: vendored phase-1 media ≤2.5 MB uncompressed (measure + report actual).
- Every seeded exercise id (28, SPEC §3.3) has: guide entry (all sections non-empty, mistakes ≥2, verbs set), diagram resolution (asset or skeleton fallback chain never blank).
- Reduced motion: `disableAnimationsOf || reduceMotionOf` → static start + tap-toggle; tempo always in text.
- Gates never lowered: analyze, tests, coverage Rust ≥90 / Dart ≥84, codegen drift, Maestro 01–05, integration.

## Review Focus
- A CC diagram that clearly teaches a *different* movement than IronDial's setup (e.g. standing vs bench-supported row): text must win; variant caption required, or asset dropped for original/fallback — Task 1 visual verification + Task 3 caption tests pin.
- Tempo caption teaching wrong action ("press" on pullover): exercise-aware verbs everywhere (sheet, skeleton captions) — Task 2 decodeTempo tests pin pullover/fly cases.
- Asset/license drift: a vendored file edited, misattributed, or missing from provenance breaks SA compliance: Task 1 consistency script + Task 5 CI wiring pin file↔CSV↔ATTRIBUTION parity.
- Reduced-motion user on iOS (reduceMotionOf only): must get stills, not animation — Task 3 widget test with mocked reduceMotion pin.
- Skeleton pose anatomy nonsense (limb lengths flipping mid-cycle): joint continuity — Task 4 pose tests assert joint sets complete + within bounds + start≠peak for moving joints.

---

### Task 1: Vendor CC diagram assets + originals + provenance
**Files:** Create `assets/exercises/cc/*`, `assets/exercises/original/dead_bug_bench_{start,end}.svg`, `assets/exercises/provenance.csv`, `ATTRIBUTION.md`, `tool/check_exercise_assets.py`; Modify `pubspec.yaml` (assets).
**Interfaces:** Produces mapping input for Task 3: provenance columns `pose_key,asset_kind,file(s),source_url,license,author,variant_note`. Research matrix in `.superpowers/exercise-media-research.md` (repo root of main checkout; in this worktree check path) is the candidate list — verify each by downloading and visually inspecting (image dimensions + open/render; SVG parse).
- [ ] Verify provenance choice: fetch `everkinetic/data` LICENSE (expect CC BY-SA 4.0) — record chosen provenance in provenance.csv header comment + ATTRIBUTION.md; fallback Commons 3.0 per-file if GitHub license ambiguous.
- [ ] Download 21 Everkinetic SVG pairs (42 files), CS-row PNG pair (shared both rows), L-sit JPG, leg-raise GIF (+ first-frame still extraction tool check: ffmpeg/Pillow/ImageMagick availability — use what's present, document; if none, reduced-motion fallback for GIF = single_still mode using a Commons still if exists else document exception), floor_press decision (wger API author lookup; unresolved → reuse flat-press pair via mapping, no duplicate file).
- [ ] Author original dead_bug SVGs (supine on bench, dead-bug start/peak stick-style matching Everkinetic simplicity) under `original/` (license: project-owned, note in ATTRIBUTION).
- [ ] provenance.csv complete per asset_kind contract; `tool/check_exercise_assets.py` asserts: every CSV file exists, every asset file has a row, sizes sum ≤2.5MB, licenses ∈ allowed set. Run green.
- [ ] Pubspec assets entries; `flutter analyze` clean (asset dirs exist). Commit `feat(assets): vendor Everkinetic diagrams, originals, provenance`.

### Task 2: Text guides dataset + tempo decoder
**Files:** Create `lib/features/workout_player/exercise_guides.dart` (or `lib/core/` — pick one, state in report); Test `test/exercise_guides_test.dart`.
**Interfaces:** Produces `class ExerciseGuide { List<String> setup, steps; String breathe; List<String> mistakes; String? diagramVariantNote; String eccentricVerb, concentricVerb; }`, `const Map<String, ExerciseGuide> kExerciseGuides` keyed by pose_key (28 ids exactly as seed), `String decodeTempo(String tempo, {required String eccentricVerb, required String concentricVerb})`.
- [ ] Failing tests: coverage — expected 28-id list (from SPEC §3.3) each has guide, setup 2–3 items, steps 4–5, breathe non-empty, mistakes ≥2, verbs non-empty; decodeTempo cases: `3-1-1-0`+Lower/Press exact string, `2-0-1-0`, pullover verbs render Pull, `Isometric` → "Hold the position", malformed/empty → "Steady tempo".
- [ ] Write the 28 guides (IronDial setups: bench angles/dip heights/PowerBell from SPEC §3.3; knee-safe cue is NOT duplicated here — UI pulls first formCue from exercise data; mistakes are form errors with fixes, joint/knee-relevant where applicable).
- [ ] GREEN analyze+test+format. Commit `feat(app): exercise text guides and tempo decoder`.

### Task 3: Diagram widget + How-to sheet + entry points
**Files:** Create `lib/widgets/exercise_diagram.dart`, `lib/features/workout_player/howto_sheet.dart`; Modify `lib/features/workout_player/workout_player_screen.dart` (How-to button setup card + swap-sheet info icon), `lib/features/settings/settings_screen.dart` (credits row — or Task 5; do credits here if small).
**Interfaces:** Consumes Task 1 assets+provenance mapping (Dart map pose_key→(kind, files) — put mapping in exercise_diagram.dart derived from provenance constants), Task 2 guides/decodeTempo, seeded `ExerciseDefinition.tempo/svgPoseKey/formCues`.
- [ ] Failing widget tests: sheet opens from player How-to (sections Setup/Do/Breathe/Tempo/Mistakes/Knee-safe visible), diagram widget present; reduced-motion (mocked MediaQuery disableAnimations + reduceMotion) shows start still and tap toggles to peak; play/pause toggles crossfade state (svg_pair); single_still exercise shows image w/o transport; variant caption shown for a mapped-variant exercise.
- [ ] Implement `ExerciseDiagram`: modes svg_pair (stacked SvgPicture crossfade, AnimationController period = parsed tempo total clamped 2–8s, ping-pong with dwell), single_still (Image.asset), gif (Image.asset; reduced→first-frame still asset). Semantics labels. `showHowToSheet(context, exercise)` bottom sheet (scrollable, drag handle, close).
- [ ] Entry points wired; swap-sheet info icons open sheet for candidate without selecting swap.
- [ ] GREEN analyze+test. Commit `feat(app): exercise diagrams and how-to sheet`.

### Task 4: Animated skeletons (CustomPainter) for pilot 10
**Files:** Create `lib/widgets/exercise_skeleton.dart`, `lib/features/workout_player/skeleton_poses.dart`; Modify `howto_sheet.dart` (prefer skeleton when pose exists), `exercise_diagram.dart` (fallback chain: skeleton > svg_pair > still > gif).
**Interfaces:** Produces `SkeletonPose { Map<Joint, Offset> start, peak; bool frontView; List<EquipmentHint> hints }` (Joint enum: head, neck, shoulderL/R, elbowL/R, wristL/R, hipL/R, kneeL/R, ankleL/R — adjust minimal set per pose, document); `ExerciseSkeleton` widget: controller duration=tempo total, piecewise eased interpolation by E/B/C/T segment boundaries, phase caption from guide verbs, dwell 0.4s at ends, play/pause, reduced-motion still+tap-toggle. Equipment hints drawn from pose data (bench polyline at exercise benchAngle, dumbbell rects at wrists, dip-bar lines) — pose data carries bench angle implicitly via existing badge? Pose file hardcodes hint geometry per pilot (simple lines), testable.
- [ ] Failing tests: pose completeness (10 pilot keys, all required joints present in start+peak, coords in [0,1], at least one moving joint differs start vs peak per pilot), widget renders without exception + caption text changes with progress (pump controller to segment midpoints — use tester.pump(Duration) deterministic), reduced-motion static, fallback chain (pilot exercise → skeleton; non-pilot → svg diagram still shown).
- [ ] Implement engine + 10 poses (side view default; builder documents any front-view choices).
- [ ] GREEN analyze+test. Commit `feat(app): animated skeleton form demos for pilot exercises`.

### Task 5: Credits UI + asset gate wiring + Maestro 05 + integration
**Files:** Modify settings (credits sheet if not in T3), `tool/check_all.sh` (add `python3 tool/check_exercise_assets.py` to full mode), `.github/workflows/ci.yml` (flutter job runs asset check; e2e lists gain 05), `tool/run_e2e_local.sh` (FLOWS 01–05), Create `.maestro/05_howto.yaml`; Modify `integration_test/app_flow_test.dart` (open How-to, assert sheet + guide text via real bridge data).
- [ ] Credits sheet lists Everkinetic + license + per-source summary (from provenance constants in Dart — keep in sync manually, asset script guards files↔CSV; credits content test asserts "Everkinetic" + "CC BY-SA" present).
- [ ] Maestro 05: launch → Today → Tracker? No — player path: Start Workout → How to → assert "Setup" + diagram semantics/"Common mistakes" visible → close. Explicit order 01–05 everywhere.
- [ ] Integration: extend app_flow with How-to open assert (real data).
- [ ] Wire asset check into check_all --full + CI flutter job; run: check_all --full, integration macos, maestro Android local (iOS if time), measure APK size delta vs pre-feature (~214MB debug baseline from Task 11 era — report release APK delta from CI later).
- [ ] Commit `test(e2e): how-to flow, credits, asset gate wiring`.

### Task 6: Whole-branch review + PR finish
- Whole-branch reviewer (Muse Ember) over main..HEAD; fix wave if findings; push branch, PR, watch CI (incl. Maestro 05 both platforms), merge, watch main CI+Release, verify release assets unchanged in size class (+≤2.5MB).
