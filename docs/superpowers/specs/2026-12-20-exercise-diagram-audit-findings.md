# Exercise Diagram Accuracy Audit — Findings

**Date:** 2026-12-20
**Branch / worktree:** `fix/exercise-diagram-accuracy` (`.worktrees/diagram-accuracy`)
**Spec:** `docs/superpowers/specs/2026-12-20-exercise-diagram-accuracy-design.md`
**Plan:** `docs/superpowers/plans/2026-12-20-exercise-diagram-accuracy.md`
**State:** Final, reconciled after the fix pass (see Final state).

## Scope

- 33 pose keys, 62 unique referenced files (22 under `assets/exercises/cc/`,
  40 under `assets/exercises/original/`).
- Shared files are rendered once but keep one manifest line per pose key:
  `cs_db_row_start.svg` / `_end.svg` (`cs_db_row_neutral`, `cs_db_row_wide`).
- Harness (local macOS audit tool; `qlmanage` rasterises the SVGs at 512 px):

  ```sh
  bash tool/render_exercise_diagrams.sh "${TMPDIR:-/tmp}/diagram-audit"
  ```

  `manifest.tsv` maps `pose_key<TAB>source_file<TAB>render_path` (64 lines:
  33 pose keys over 62 unique files). Render PNGs are audit evidence in the
  temp dir, never committed assets.

## Final state

- Pose statuses: **14 FIXED, 2 PARTIAL, 17 KEEP, 0 OPEN** (33 total).
- `seated_oh_tri_ext` and `cs_db_row_wide` are the two PARTIAL poses; their
  residual mismatches are named in their `diagramVariantNote`s and below.
- Gates: `python3 tool/check_exercise_assets.py` → OK (33 rows, 62 files,
  518,524 bytes); `flutter analyze` → no issues; the three exercise test files
  → 65 tests pass.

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
muscle, the joint action, or safety. Severity records what the audit found;
status records what happened to it.

## File rows

`| pose_key | file | observed | expected | severity | decision | status |`

Decision vocabulary: `REPLACE-SOURCE`, `AUTHOR-ORIGINAL`, `KEEP-DOCUMENTED`,
`ESCALATE`. Status: `OPEN`, `FIXED`, `PARTIAL`, `DEFERRED (reason)`, `KEEP`.
Rows describe the final referenced file; `observed` is the post-fix render for
changed poses.

| pose_key | file | observed | expected | severity | decision | status |
| --- | --- | --- | --- | --- | --- | --- |
| flat_db_press | assets/exercises/cc/flat_db_press_start.svg | supine on flat bench, two dumbbells, elbows bent at chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| flat_db_press | assets/exercises/cc/flat_db_press_end.svg | supine, two dumbbells pressed over chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| chest_dips | assets/exercises/cc/chest_dips_start.svg | front view, hands on parallel bars, elbows bent, knees bent behind | forward-lean chest dip on high bars | S4 | KEEP-DOCUMENTED | KEEP |
| chest_dips | assets/exercises/cc/chest_dips_end.svg | front view, straight arms, legs bent behind | same | S4 | KEEP-DOCUMENTED | KEEP |
| seated_db_ohp | assets/exercises/original/seated_db_ohp_start.svg | seated on the 85° pad, two PowerBells at shoulder height, palms forward | seated 85°, one PowerBell per hand at the shoulders | S3 | AUTHOR-ORIGINAL | FIXED |
| seated_db_ohp | assets/exercises/original/seated_db_ohp_end.svg | seated, two PowerBells pressed overhead, back on the pad | pressed overhead from the 85° pad | S3 | AUTHOR-ORIGINAL | FIXED |
| seated_lat_raise | assets/exercises/original/seated_lat_raise_start.svg | front view, seated on the 85° bench, PowerBells beside the thighs | seated on the 85° pad, dumbbells beside the thighs | S2 | AUTHOR-ORIGINAL | FIXED |
| seated_lat_raise | assets/exercises/original/seated_lat_raise_end.svg | front view, both arms abducted out to the sides at shoulder height | arms abducted to shoulder height, torso still | S2 | AUTHOR-ORIGINAL | FIXED |
| flat_db_skullcrusher | assets/exercises/original/flat_db_skullcrusher_start.svg | supine on bench, upper arm vertical, forearm horizontal | same | S0 | KEEP-DOCUMENTED | KEEP |
| flat_db_skullcrusher | assets/exercises/original/flat_db_skullcrusher_end.svg | supine, forearm angled behind head, upper arm vertical | same | S0 | KEEP-DOCUMENTED | KEEP |
| cs_db_row_neutral | assets/exercises/original/cs_db_row_start.svg | prone on the 30° pad, chest supported, PowerBells hanging straight down | prone chest-supported on the 30° pad, arms hanging | S2 | AUTHOR-ORIGINAL | FIXED |
| cs_db_row_neutral | assets/exercises/original/cs_db_row_end.svg | prone, both PowerBells rowed up toward the ribs | both arms rowed to the ribs, chest on the pad | S2 | AUTHOR-ORIGINAL | FIXED |
| inv_row_overhand | assets/exercises/original/inv_row_overhand_start.svg | rigid plank under the 86 cm bar, heels planted, hip/knee/feet drawn, arms straight to an overhand grip | overhand grip, rigid plank from heels to head | S3 | AUTHOR-ORIGINAL | FIXED |
| inv_row_overhand | assets/exercises/original/inv_row_overhand_end.svg | chest pulled to the bar, elbows driven back, body still a plank | chest to the bar at the peak, plank unchanged | S3 | AUTHOR-ORIGINAL | FIXED |
| flat_db_pullover | assets/exercises/cc/flat_db_pullover_start.svg | supine lengthwise on bench, single dumbbell held behind head | same | S0 | KEEP-DOCUMENTED | KEEP |
| flat_db_pullover | assets/exercises/cc/flat_db_pullover_end.svg | supine, dumbbell pulled over chest, slight elbow bend | same | S0 | KEEP-DOCUMENTED | KEEP |
| cs_rear_delt_fly | assets/exercises/original/cs_rear_delt_fly_start.svg | prone on the 30° pad, chest supported, arms hanging | prone on the 30° pad, arms hanging | S2 | AUTHOR-ORIGINAL | FIXED |
| cs_rear_delt_fly | assets/exercises/original/cs_rear_delt_fly_end.svg | arms swept wide to shoulder height, chest on the pad | arms swept wide, chest still on the pad | S2 | AUTHOR-ORIGINAL | FIXED |
| incline_db_curl | assets/exercises/cc/incline_db_curl_start.svg | seated on 45° incline, one arm curled | seated 45°, both arms hang then curl | S4 | KEEP-DOCUMENTED | KEEP |
| incline_db_curl | assets/exercises/cc/incline_db_curl_end.svg | one arm at the top of the curl | both arms together | S4 | KEEP-DOCUMENTED | KEEP |
| dip_bar_leg_raise | assets/exercises/original/dip_bar_leg_raise_start.svg | supported on straight arms on the 93 cm parallel bars (hands pressing down, torso above), legs hanging | support on the 93 cm dip bars, straight arms, legs hanging | S2 | AUTHOR-ORIGINAL | FIXED |
| dip_bar_leg_raise | assets/exercises/original/dip_bar_leg_raise_end.svg | knees tucked toward the chest, pelvis curled, still on straight arms | knees to the chest at the peak, no swing | S2 | AUTHOR-ORIGINAL | FIXED |
| incline_db_press | assets/exercises/cc/incline_db_press_start.svg | supine on 30° incline, two dumbbells at chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| incline_db_press | assets/exercises/cc/incline_db_press_end.svg | pressed over upper chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| upright_tricep_dips | assets/exercises/cc/upright_tricep_dips_start.svg | front view dips, elbows bent, knees bent | vertical-torso triceps dip on high bars | S4 | KEEP-DOCUMENTED | KEEP |
| upright_tricep_dips | assets/exercises/cc/upright_tricep_dips_end.svg | front view, straight arms | same | S4 | KEEP-DOCUMENTED | KEEP |
| flat_db_fly | assets/exercises/cc/flat_db_fly_start.svg | flat bench, arms wide, two dumbbells | same | S0 | KEEP-DOCUMENTED | KEEP |
| flat_db_fly | assets/exercises/cc/flat_db_fly_end.svg | dumbbells together over chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| seated_arnold_press | assets/exercises/cc/seated_arnold_press_start.svg | seated upright, two dumbbells at shoulders, palms in | same | S0 | KEEP-DOCUMENTED | KEEP |
| seated_arnold_press | assets/exercises/cc/seated_arnold_press_end.svg | arms overhead, palms forward | same | S0 | KEEP-DOCUMENTED | KEEP |
| incline_bar_pushup | assets/exercises/original/incline_bar_pushup_start.svg | hands on the 79 cm bar, rigid plank from toes | hands on the 79 cm bar, rigid plank from toes | S2 | AUTHOR-ORIGINAL | FIXED |
| incline_bar_pushup | assets/exercises/original/incline_bar_pushup_end.svg | chest lowered toward the bar with bent elbows, plank rigid | chest lowered to the bar, plank rigid | S2 | AUTHOR-ORIGINAL | FIXED |
| seated_oh_tri_ext | assets/exercises/cc/seated_oh_tri_ext_single_arm_start.svg | seated on a flat bench, torso pitched forward, one arm, single dumbbell behind the head | seated 85°, single PowerBell cupped overhead, torso braced | S3 | REPLACE-SOURCE | PARTIAL |
| seated_oh_tri_ext | assets/exercises/cc/seated_oh_tri_ext_single_arm_end.svg | one arm extended overhead with the single dumbbell | single dumbbell extended overhead | S3 | REPLACE-SOURCE | PARTIAL |
| inv_row_underhand | assets/exercises/cc/inv_row.jpg | single still: under-bar body row, straight body, heels down, grip reads supinated, two positions side by side | supinated grip matches this variant | S0 | KEEP-DOCUMENTED | KEEP |
| seated_db_shrug | assets/exercises/original/seated_db_shrug_start.svg | seated on the bench edge, PowerBells at the sides, arms straight | seated on the bench edge at 85°, dumbbells at the sides | S2 | AUTHOR-ORIGINAL | FIXED |
| seated_db_shrug | assets/exercises/original/seated_db_shrug_end.svg | seated, shoulders shrugged at the peak | seated shrug at the peak | S2 | AUTHOR-ORIGINAL | FIXED |
| seated_hammer_curl | assets/exercises/original/seated_hammer_curl_start.svg | seated on the 85° pad, neutral-grip PowerBells at the sides | seated on the 85° pad, neutral grip | S2 | AUTHOR-ORIGINAL | FIXED |
| seated_hammer_curl | assets/exercises/original/seated_hammer_curl_end.svg | seated, both PowerBells curled with elbows pinned | both curled, elbows pinned | S2 | AUTHOR-ORIGINAL | FIXED |
| dip_bar_lsit_hold | assets/exercises/cc/dip_bar_lsit_hold.jpg | photo L-sit on parallette bars, straight legs, outdoor snow | L-sit hold on 93 cm dip bars | S4 | KEEP-DOCUMENTED | KEEP |
| seated_db_calf_raise | assets/exercises/original/seated_db_calf_raise_start.svg | seated on the flat bench, two PowerBells on the mid-thighs, both feet flat | seated flat bench, two dumbbells on the mid-thighs | S2 | AUTHOR-ORIGINAL | FIXED |
| seated_db_calf_raise | assets/exercises/original/seated_db_calf_raise_end.svg | same thigh/knee position, heels raised with the toes planted, PowerBells still on the mid-thighs | both heels raised, knee angle unchanged | S2 | AUTHOR-ORIGINAL | FIXED |
| floor_press_db | assets/exercises/original/floor_press_db_start.svg | supine on the floor, knees bent, upper arms on the floor, PowerBells at chest height | floor-supported press, upper arms on the floor | S2 | AUTHOR-ORIGINAL | FIXED |
| floor_press_db | assets/exercises/original/floor_press_db_end.svg | supine on the floor, both PowerBells pressed over the chest | pressed over the chest from the floor | S2 | AUTHOR-ORIGINAL | FIXED |
| bench_dips_supported | assets/exercises/original/bench_dips_supported_start.svg | hands on the 79 cm bar behind, arms straight, hips lifted, feet lightly on the floor | hands on the 79 cm bar, feet resting lightly on the floor | S2 | AUTHOR-ORIGINAL | FIXED |
| bench_dips_supported | assets/exercises/original/bench_dips_supported_end.svg | elbows bent back, hips lowered, feet still lightly on the floor | hips lowered with feet on the floor | S2 | AUTHOR-ORIGINAL | FIXED |
| cs_incline_curl_spider | assets/exercises/cc/cs_incline_curl_spider_prone_start.svg | prone on the incline pad, two dumbbells hanging | prone on the 30° pad, dumbbells hanging | S2 | REPLACE-SOURCE | FIXED |
| cs_incline_curl_spider | assets/exercises/cc/cs_incline_curl_spider_prone_end.svg | prone, both dumbbells curled to the shoulders | both dumbbells curled, chest on the pad | S2 | REPLACE-SOURCE | FIXED |
| seated_front_raise | assets/exercises/original/seated_front_raise_start.svg | seated on the 85° pad, PowerBells in front of the thighs | seated on the 85° pad | S2 | AUTHOR-ORIGINAL | FIXED |
| seated_front_raise | assets/exercises/original/seated_front_raise_end.svg | seated, both arms raised in front to shoulder height | both arms raised in front to shoulder height | S2 | AUTHOR-ORIGINAL | FIXED |
| dead_bug_bench | assets/exercises/original/dead_bug_bench_start.svg | supine on flat bench, tabletop arms/legs | same | S0 | KEEP-DOCUMENTED | KEEP |
| dead_bug_bench | assets/exercises/original/dead_bug_bench_end.svg | opposite arm and leg extended | same | S0 | KEEP-DOCUMENTED | KEEP |
| standing_hip_extension | assets/exercises/original/standing_hip_extension_start.svg | wall-supported stand, working leg down, bell at back of thigh | same | S0 | KEEP-DOCUMENTED | KEEP |
| standing_hip_extension | assets/exercises/original/standing_hip_extension_end.svg | working leg extended straight back | same | S0 | KEEP-DOCUMENTED | KEEP |
| side_lying_hip_abduction | assets/exercises/original/side_lying_hip_abduction_start.svg | side lying, legs stacked, bell on outer thigh | same | S0 | KEEP-DOCUMENTED | KEEP |
| side_lying_hip_abduction | assets/exercises/original/side_lying_hip_abduction_end.svg | top leg raised straight | same | S0 | KEEP-DOCUMENTED | KEEP |
| straight_leg_raise | assets/exercises/original/straight_leg_raise_start.svg | supine, legs straight on the floor | same | S0 | KEEP-DOCUMENTED | KEEP |
| straight_leg_raise | assets/exercises/original/straight_leg_raise_end.svg | straight leg lifted from the hip | same | S0 | KEEP-DOCUMENTED | KEEP |
| quad_set | assets/exercises/original/quad_set_start.svg | supine, knee over a towel, relaxed | same | S0 | KEEP-DOCUMENTED | KEEP |
| quad_set | assets/exercises/original/quad_set_end.svg | knee pressed down into the towel | same | S0 | KEEP-DOCUMENTED | KEEP |
| standing_calf_raise | assets/exercises/original/standing_calf_raise_start.svg | standing, dumbbells at sides, feet flat | same | S0 | KEEP-DOCUMENTED | KEEP |
| standing_calf_raise | assets/exercises/original/standing_calf_raise_end.svg | risen onto the balls of the feet | same | S0 | KEEP-DOCUMENTED | KEEP |

## Verdicts

`pose_key — S<n> — <decision> — <rationale>`

1. flat_db_press — S0 — KEEP-DOCUMENTED — exact flat press pair. KEEP
2. chest_dips — S4 — KEEP-DOCUMENTED — front view hides the forward lean; movement and apparatus right. KEEP
3. seated_db_ohp — S3 — AUTHOR-ORIGINAL — FIXED: seated 85° original with one PowerBell per hand (was a barbell).
4. seated_lat_raise — S2 — AUTHOR-ORIGINAL — FIXED: front-view seated pair on the 85° pad; the arms abduct to the sides.
5. flat_db_skullcrusher — S0 — KEEP-DOCUMENTED — strict vertical upper-arm elbow hinge. KEEP
6. cs_db_row_neutral — S2 — AUTHOR-ORIGINAL — FIXED: prone chest-supported original on the 30° pad.
7. inv_row_overhand — S3 — AUTHOR-ORIGINAL — FIXED: own overhand pair; plank with hips, legs and planted feet, chest to the bar at the peak.
8. flat_db_pullover — S0 — KEEP-DOCUMENTED — single bell, bench lengthwise, correct arc. KEEP
9. cs_rear_delt_fly — S2 — AUTHOR-ORIGINAL — FIXED: prone on the 30° pad, arms swept wide.
10. incline_db_curl — S4 — KEEP-DOCUMENTED — alternating instead of together; position and equipment right. KEEP
11. dip_bar_leg_raise — S2 — AUTHOR-ORIGINAL — FIXED: authored pair supported on straight arms on the 93 cm bars; knees tucked at the peak.
12. incline_db_press — S0 — KEEP-DOCUMENTED — exact incline press pair. KEEP
13. upright_tricep_dips — S4 — KEEP-DOCUMENTED — front view hides the vertical torso; movement right. KEEP
14. flat_db_fly — S0 — KEEP-DOCUMENTED — exact fly pair. KEEP
15. seated_arnold_press — S0 — KEEP-DOCUMENTED — seated, rotating press. KEEP
16. incline_bar_pushup — S2 — AUTHOR-ORIGINAL — FIXED: hands on the 79 cm bar, rigid plank from toes.
17. seated_oh_tri_ext — S3 — REPLACE-SOURCE — PARTIAL: Everkinetic 0191 single-DB extension is used; its torso is pitched forward on a flat bench (no 85° pad), named in the note.
18. cs_db_row_wide — S2 — AUTHOR-ORIGINAL (shared pair) — PARTIAL: shares the corrected chest-supported pair; the wide elbow path is carried by the steps (split deferred, see Deferred).
19. inv_row_underhand — S0 — KEEP-DOCUMENTED — supinated grip matches this variant; note preserved by invariant (its sharing claim is stale). KEEP
20. seated_db_shrug — S2 — AUTHOR-ORIGINAL — FIXED: seated on the bench edge, shrug at the peak.
21. seated_hammer_curl — S2 — AUTHOR-ORIGINAL — FIXED: seated on the 85° pad, neutral grip, both arms curled.
22. dip_bar_lsit_hold — S4 — KEEP-DOCUMENTED — parallette photo instead of dip bars; L-sit position right. KEEP
23. seated_db_calf_raise — S2 — AUTHOR-ORIGINAL — FIXED: end frame keeps the knee and rotates only the ankle, PowerBells stay on the mid-thighs.
24. floor_press_db — S2 — AUTHOR-ORIGINAL — FIXED: own floor-supported pair (was the shared flat press).
25. bench_dips_supported — S2 — AUTHOR-ORIGINAL — FIXED: feet lightly on the floor (was feet elevated).
26. cs_incline_curl_spider — S2 — REPLACE-SOURCE — FIXED: prone incline DB curl; the incline may read steeper than 30°, kept in the note.
27. seated_front_raise — S2 — AUTHOR-ORIGINAL — FIXED: seated two-arm raise on the 85° pad.
28. dead_bug_bench — S0 — KEEP-DOCUMENTED — original matches the guide. KEEP
29. standing_hip_extension — S0 — KEEP-DOCUMENTED — original matches the guide. KEEP
30. side_lying_hip_abduction — S0 — KEEP-DOCUMENTED — original matches the guide. KEEP
31. straight_leg_raise — S0 — KEEP-DOCUMENTED — original matches the guide. KEEP
32. quad_set — S0 — KEEP-DOCUMENTED — original matches the guide. KEEP
33. standing_calf_raise — S0 — KEEP-DOCUMENTED — original matches the guide. KEEP

## Fix queue

Sorted by severity then pose key. All S1–S3 items are resolved or documented PARTIAL.

| severity | pose_key | decision | source candidate | residual mismatch | status |
| --- | --- | --- | --- | --- | --- |
| S2 | bench_dips_supported | AUTHOR-ORIGINAL | none (Everkinetic 0162 was the feet-elevated art) | none targeted | FIXED |
| S2 | cs_db_row_neutral | AUTHOR-ORIGINAL | none (no chest-supported row in Everkinetic) | none targeted | FIXED |
| S2 | cs_db_row_wide | AUTHOR-ORIGINAL | shares the neutral row art | wide elbow path carried by the steps | PARTIAL (split deferred) |
| S2 | cs_incline_curl_spider | REPLACE-SOURCE | Everkinetic 0225 `prone-incline-biceps-curl-with-dumbbell` | bench angle may read steeper than 30° | FIXED |
| S2 | cs_rear_delt_fly | AUTHOR-ORIGINAL | none | none targeted | FIXED |
| S2 | dip_bar_leg_raise | AUTHOR-ORIGINAL | none (Commons Legraises.gif is supine floor raises) | none targeted | FIXED |
| S2 | floor_press_db | AUTHOR-ORIGINAL | none (wger floor-press still has a blank author) | none targeted | FIXED |
| S2 | incline_bar_pushup | AUTHOR-ORIGINAL | none (no bar push-up in Everkinetic) | none targeted | FIXED |
| S2 | seated_db_calf_raise | AUTHOR-ORIGINAL | none (Everkinetic has only one-leg/one-DB or barbell/machine) | none targeted | FIXED |
| S2 | seated_db_shrug | AUTHOR-ORIGINAL | none | none targeted | FIXED |
| S2 | seated_front_raise | AUTHOR-ORIGINAL | none | none targeted | FIXED |
| S2 | seated_hammer_curl | AUTHOR-ORIGINAL | none | none targeted | FIXED |
| S2 | seated_lat_raise | AUTHOR-ORIGINAL | none (no seated lateral-raise source) | none targeted | FIXED |
| S3 | inv_row_overhand | AUTHOR-ORIGINAL | none (wger still is supinated) | none targeted | FIXED |
| S3 | seated_db_ohp | AUTHOR-ORIGINAL | none (Everkinetic 0004 is barbell, 0069 is a ball press) | none targeted | FIXED |
| S3 | seated_oh_tri_ext | REPLACE-SOURCE | Everkinetic 0191 `seated-one-arm-triceps-extension-with-dumbbell` | torso pitched forward on a flat bench, no 85° pad (in the note) | PARTIAL |

## Note reconciliation (the 21 documented notes)

| pose_key | note (short) | verdict (`ACCURATE` / `STALE` / `MISLEADING` / `PRESERVED (invariant)`) |
| --- | --- | --- |
| chest_dips | front view; knees bent | ACCURATE |
| seated_db_ohp | barbell in diagram; seated correct | STALE (removed with the replaced media) |
| seated_lat_raise | standing in diagram | STALE (removed) |
| cs_db_row_neutral | shared with wide; head on bench | ACCURATE (rewritten: shared pair, wide elbows carried by the steps) |
| inv_row_overhand | shared still; grip looks supinated | STALE (removed — own overhand pair) |
| cs_rear_delt_fly | head on bench | STALE (removed) |
| incline_db_curl | alternating curls | ACCURATE |
| dip_bar_leg_raise | no diagram yet | STALE (removed — authored pair) |
| upright_tricep_dips | front view on parallel bars | ACCURATE |
| incline_bar_pushup | floor push-up in diagram | STALE (removed) |
| seated_oh_tri_ext | two dumbbells sweeping back | ACCURATE (extended: now also names the forward torso on a flat bench) |
| cs_db_row_wide | shared diagram with neutral row | ACCURATE (wide elbows carried by the steps) |
| inv_row_underhand | shared still; use underhand grip | PRESERVED (invariant); sharing claim stale |
| seated_db_shrug | standing in diagram | STALE (removed) |
| seated_hammer_curl | standing in diagram | STALE (removed) |
| dip_bar_lsit_hold | parallette photo; straight-leg correct | ACCURATE |
| seated_db_calf_raise | one-leg calf raise | STALE (removed) |
| floor_press_db | shared bench-press diagram | STALE (removed) |
| bench_dips_supported | feet elevated | STALE (removed) |
| cs_incline_curl_spider | barbell in diagram | ACCURATE (rewritten: incline may read steeper than 30°) |
| seated_front_raise | standing; one arm at a time | STALE (removed) |

## Status vocabulary

- `OPEN` — defect confirmed, no fix yet.
- `FIXED` — artifact replaced and re-verified visually.
- `PARTIAL` — artifact improved but a residual mismatch remains (recorded in
  the variant note).
- `DEFERRED (reason)` — not fixed, with a written reason and next step.
- `KEEP` — S0/S4, no change.

## Final visual review

Before renders were produced from the pre-fix commit (`61b4320^`) into
`${TMPDIR:-/tmp}/diagram-audit/before/`; after renders come from the fixed
harness over the final tree in `${TMPDIR:-/tmp}/diagram-audit/after/`. Every
pair below was viewed as an image, start and end.

| pose_key | changed file(s) | before render | after render | verdict |
| --- | --- | --- | --- | --- |
| seated_db_ohp | `original/seated_db_ohp_{start,end}.svg` | `before/seated_db_ohp_{start,end}.svg.png` | `after/seated_db_ohp_{start,end}.svg.png` | PASS |
| seated_lat_raise | `original/seated_lat_raise_{start,end}.svg` | `before/seated_lat_raise_{start,end}.svg.png` | `after/seated_lat_raise_{start,end}.svg.png` | PASS |
| cs_db_row_neutral | `original/cs_db_row_{start,end}.svg` | `before/cs_db_row_{start,end}.png` | `after/cs_db_row_{start,end}.svg.png` | PASS |
| cs_db_row_wide | shares `original/cs_db_row_{start,end}.svg` | `before/cs_db_row_{start,end}.png` | `after/cs_db_row_{start,end}.svg.png` | PASS (grip carried by the steps) |
| inv_row_overhand | `original/inv_row_overhand_{start,end}.svg` | `before/inv_row.jpg` | `after/inv_row_overhand_{start,end}.svg.png` | PASS |
| cs_rear_delt_fly | `original/cs_rear_delt_fly_{start,end}.svg` | `before/cs_rear_delt_fly_{start,end}.svg.png` | `after/cs_rear_delt_fly_{start,end}.svg.png` | PASS |
| dip_bar_leg_raise | `original/dip_bar_leg_raise_{start,end}.svg` | none (animated skeleton fallback) | `after/dip_bar_leg_raise_{start,end}.svg.png` | PASS |
| incline_bar_pushup | `original/incline_bar_pushup_{start,end}.svg` | `before/incline_bar_pushup_{start,end}.svg.png` | `after/incline_bar_pushup_{start,end}.svg.png` | PASS |
| seated_oh_tri_ext | `cc/seated_oh_tri_ext_single_arm_{start,end}.svg` | `before/seated_oh_tri_ext_{start,end}.svg.png` | `after/seated_oh_tri_ext_single_arm_{start,end}.svg.png` | PASS (pose PARTIAL: torso position documented) |
| seated_db_shrug | `original/seated_db_shrug_{start,end}.svg` | `before/seated_db_shrug_{start,end}.svg.png` | `after/seated_db_shrug_{start,end}.svg.png` | PASS |
| seated_hammer_curl | `original/seated_hammer_curl_{start,end}.svg` | `before/seated_hammer_curl_{start,end}.svg.png` | `after/seated_hammer_curl_{start,end}.svg.png` | PASS |
| seated_db_calf_raise | `original/seated_db_calf_raise_{start,end}.svg` | `before/seated_db_calf_raise_{start,end}.svg.png` | `after/seated_db_calf_raise_{start,end}.svg.png` | PASS |
| floor_press_db | `original/floor_press_db_{start,end}.svg` | `before/flat_db_press_{start,end}.svg.png` (shared) | `after/floor_press_db_{start,end}.svg.png` | PASS |
| bench_dips_supported | `original/bench_dips_supported_{start,end}.svg` | `before/bench_dips_supported_{start,end}.svg.png` | `after/bench_dips_supported_{start,end}.svg.png` | PASS |
| cs_incline_curl_spider | `cc/cs_incline_curl_spider_prone_{start,end}.svg` | `before/cs_incline_curl_spider_{start,end}.svg.png` | `after/cs_incline_curl_spider_prone_{start,end}.svg.png` | PASS (angle note kept) |
| seated_front_raise | `original/seated_front_raise_{start,end}.svg` | `before/seated_front_raise_{start,end}.svg.png` | `after/seated_front_raise_{start,end}.svg.png` | PASS |

## Deferred and not changed

- **Shared `cs_db_row` pair split** — DEFERRED: both grips are now correctly
  chest-supported on the same prone pair; only the wide elbow path differs and
  the guide's steps carry it. Splitting would duplicate identical art. Next
  step: split only if a distinct wide-grip visual is designed.
- **`provenance.csv` CRLF→LF normalization** — DEFERRED: the fix commit rewrote
  the CSV from CRLF to LF. LF is the desired final state, so no further churn;
  audit future diffs with `git diff --ignore-space-at-eol`.
- **`DiagramAssetKind.gif` retirement** — DEFERRED: no GIF is vendored, but the
  enum and the extension mapping still document a supported kind; retiring it
  is a runtime refactor outside this diagram-accuracy track.
- **Style-only nits** — DEFERRED: e.g. the front bench leg coincides with the
  shin in the seated calf raise, and the inverted-row peak is dense around the
  hand. Neither misleads about the movement. `dip_bar_lsit_hold`'s parallette
  photo (S4) is kept and documented.

## Gates run

```sh
python3 tool/check_exercise_assets.py        # OK: 33 rows, 62 files, 518,524 bytes
~/flutter/bin/flutter analyze               # No issues found
~/flutter/bin/flutter test test/exercise_guides_test.dart test/exercise_diagram_test.dart test/exercise_skeleton_test.dart  # 65 passed
```
