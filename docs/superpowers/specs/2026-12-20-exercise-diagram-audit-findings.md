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
- Every render below was viewed as an image (not judged from its filename).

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

Decision vocabulary: `REPLACE-SOURCE`, `AUTHOR-ORIGINAL`, `KEEP-DOCUMENTED`,
`ESCALATE`. Status: `OPEN`, `FIXED`, `PARTIAL`, `DEFERRED (reason)`, `KEEP`.

| pose_key | file | observed | expected | severity | decision | status |
| --- | --- | --- | --- | --- | --- | --- |
| flat_db_press | cc/flat_db_press_start.svg | supine on flat bench, two dumbbells, elbows bent at chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| flat_db_press | cc/flat_db_press_end.svg | supine, two dumbbells pressed over chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| chest_dips | cc/chest_dips_start.svg | front view, hands on parallel bars, elbows bent, knees bent behind | forward-lean chest dip on high bars | S4 | KEEP-DOCUMENTED | KEEP |
| chest_dips | cc/chest_dips_end.svg | front view, straight arms, legs bent behind | same | S4 | KEEP-DOCUMENTED | KEEP |
| seated_db_ohp | cc/seated_db_ohp_start.svg | seated on bench, **barbell** at shoulders | seated 85°, one PowerBell per hand at shoulders | S3 | AUTHOR-ORIGINAL | OPEN |
| seated_db_ohp | cc/seated_db_ohp_end.svg | seated, **barbell** pressed overhead | two dumbbells overhead | S3 | AUTHOR-ORIGINAL | OPEN |
| seated_lat_raise | cc/seated_lat_raise_start.svg | **standing**, dumbbells at sides | seated on 85° pad, dumbbells beside thighs | S2 | AUTHOR-ORIGINAL | OPEN |
| seated_lat_raise | cc/seated_lat_raise_end.svg | **standing**, arms abducted to shoulder height | seated, arms abducted, torso still | S2 | AUTHOR-ORIGINAL | OPEN |
| flat_db_skullcrusher | original/flat_db_skullcrusher_start.svg | supine on bench, upper arm vertical, forearm horizontal | same | S0 | KEEP-DOCUMENTED | KEEP |
| flat_db_skullcrusher | original/flat_db_skullcrusher_end.svg | supine, forearm angled behind head, upper arm vertical | same | S0 | KEEP-DOCUMENTED | KEEP |
| cs_db_row_neutral | cc/cs_db_row_start.png | **standing bent over**, head/chest on bench end, two dumbbells hanging | prone chest-supported on 30° pad, arms hanging | S2 | AUTHOR-ORIGINAL | OPEN |
| cs_db_row_neutral | cc/cs_db_row_end.png | standing bent over, one arm rowed up | prone, both arms rowed to ribs | S2 | AUTHOR-ORIGINAL | OPEN |
| inv_row_overhand | cc/inv_row.jpg | under-bar body row, straight body, heels down; grip reads supinated; two positions side by side | overhand grip, one position | S3 | AUTHOR-ORIGINAL | OPEN |
| flat_db_pullover | cc/flat_db_pullover_start.svg | supine lengthwise on bench, single dumbbell held behind head | same | S0 | KEEP-DOCUMENTED | KEEP |
| flat_db_pullover | cc/flat_db_pullover_end.svg | supine, dumbbell pulled over chest, slight elbow bend | same | S0 | KEEP-DOCUMENTED | KEEP |
| cs_rear_delt_fly | cc/cs_rear_delt_fly_start.svg | bent over **head on bench**, dumbbells hanging | prone on 30° pad, arms hanging | S2 | AUTHOR-ORIGINAL | OPEN |
| cs_rear_delt_fly | cc/cs_rear_delt_fly_end.svg | arms swept wide while head rests on bench | prone, arms swept wide | S2 | AUTHOR-ORIGINAL | OPEN |
| incline_db_curl | cc/incline_db_curl_start.svg | seated on 45° incline, one arm curled | seated 45°, both arms hang then curl | S4 | KEEP-DOCUMENTED | KEEP |
| incline_db_curl | cc/incline_db_curl_end.svg | one arm at the top of the curl | both arms together | S4 | KEEP-DOCUMENTED | KEEP |
| incline_db_press | cc/incline_db_press_start.svg | supine on 30° incline, two dumbbells at chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| incline_db_press | cc/incline_db_press_end.svg | pressed over upper chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| upright_tricep_dips | cc/upright_tricep_dips_start.svg | front view dips, elbows bent, knees bent | vertical-torso triceps dip on high bars | S4 | KEEP-DOCUMENTED | KEEP |
| upright_tricep_dips | cc/upright_tricep_dips_end.svg | front view, straight arms | same | S4 | KEEP-DOCUMENTED | KEEP |
| flat_db_fly | cc/flat_db_fly_start.svg | flat bench, arms wide, two dumbbells | same | S0 | KEEP-DOCUMENTED | KEEP |
| flat_db_fly | cc/flat_db_fly_end.svg | dumbbells together over chest | same | S0 | KEEP-DOCUMENTED | KEEP |
| seated_arnold_press | cc/seated_arnold_press_start.svg | seated upright, two dumbbells at shoulders, palms in | same | S0 | KEEP-DOCUMENTED | KEEP |
| seated_arnold_press | cc/seated_arnold_press_end.svg | arms overhead, palms forward | same | S0 | KEEP-DOCUMENTED | KEEP |
| incline_bar_pushup | cc/incline_bar_pushup_start.svg | **floor push-up**, hands and toes on the floor | hands on the 79 cm bar, rigid plank from toes | S2 | AUTHOR-ORIGINAL | OPEN |
| incline_bar_pushup | cc/incline_bar_pushup_end.svg | floor push-up bottom position | chest lowered to the bar, plank rigid | S2 | AUTHOR-ORIGINAL | OPEN |
| seated_oh_tri_ext | cc/seated_oh_tri_ext_start.svg | seated, **two dumbbells** behind head | seated 85°, single PowerBell cupped overhead | S3 | REPLACE-SOURCE | OPEN |
| seated_oh_tri_ext | cc/seated_oh_tri_ext_end.svg | **two dumbbells** extended overhead | single dumbbell extended | S3 | REPLACE-SOURCE | OPEN |
| seated_db_shrug | cc/seated_db_shrug_start.svg | **standing**, dumbbells at sides | seated on bench edge at 85°, dumbbells at sides | S2 | AUTHOR-ORIGINAL | OPEN |
| seated_db_shrug | cc/seated_db_shrug_end.svg | standing, shoulders shrugged slightly | seated shrug at peak | S2 | AUTHOR-ORIGINAL | OPEN |
| seated_hammer_curl | cc/seated_hammer_curl_start.svg | **standing**, neutral-grip dumbbells at sides | seated on 85° pad, neutral grip | S2 | AUTHOR-ORIGINAL | OPEN |
| seated_hammer_curl | cc/seated_hammer_curl_end.svg | standing, both dumbbells curled | seated, both curled, elbows pinned | S2 | AUTHOR-ORIGINAL | OPEN |
| dip_bar_lsit_hold | cc/dip_bar_lsit_hold.jpg | photo L-sit on parallette bars, straight legs, outdoor snow | L-sit hold on 93 cm dip bars | S4 | KEEP-DOCUMENTED | KEEP |
| seated_db_calf_raise | cc/seated_db_calf_raise_start.svg | seated, **one leg** propped on a block, **one dumbbell** on the knee | seated flat bench, two dumbbells on mid-thighs, both feet on floor | S2 | AUTHOR-ORIGINAL | OPEN |
| seated_db_calf_raise | cc/seated_db_calf_raise_end.svg | one heel raised | both heels raised | S2 | AUTHOR-ORIGINAL | OPEN |
| bench_dips_supported | cc/bench_dips_supported_start.svg | hands behind on bench, arms straight, **feet elevated on a box** | feet resting lightly on the floor | S2 | AUTHOR-ORIGINAL | OPEN |
| bench_dips_supported | cc/bench_dips_supported_end.svg | elbows bent, hips lowered, feet still elevated | same, feet on floor | S2 | AUTHOR-ORIGINAL | OPEN |
| cs_incline_curl_spider | cc/cs_incline_curl_spider_start.svg | behind a preacher-style bench, **barbell** hanging | prone on 30° pad, two dumbbells hanging | S2 | REPLACE-SOURCE | OPEN |
| cs_incline_curl_spider | cc/cs_incline_curl_spider_end.svg | **barbell** curled while leaning on the bench | prone, both dumbbells curled | S2 | REPLACE-SOURCE | OPEN |
| seated_front_raise | cc/seated_front_raise_start.svg | **standing**, two dumbbells at thighs | seated on 85° pad | S2 | AUTHOR-ORIGINAL | OPEN |
| seated_front_raise | cc/seated_front_raise_end.svg | standing, **one arm** raised in front | seated, both arms raised to shoulder height | S2 | AUTHOR-ORIGINAL | OPEN |
| dead_bug_bench | original/dead_bug_bench_start.svg | supine on flat bench, tabletop arms/legs | same | S0 | KEEP-DOCUMENTED | KEEP |
| dead_bug_bench | original/dead_bug_bench_end.svg | opposite arm and leg extended | same | S0 | KEEP-DOCUMENTED | KEEP |
| standing_hip_extension | original/standing_hip_extension_start.svg | wall-supported stand, working leg down, bell at back of thigh | same | S0 | KEEP-DOCUMENTED | KEEP |
| standing_hip_extension | original/standing_hip_extension_end.svg | working leg extended straight back | same | S0 | KEEP-DOCUMENTED | KEEP |
| side_lying_hip_abduction | original/side_lying_hip_abduction_start.svg | side lying, legs stacked, bell on outer thigh | same | S0 | KEEP-DOCUMENTED | KEEP |
| side_lying_hip_abduction | original/side_lying_hip_abduction_end.svg | top leg raised straight | same | S0 | KEEP-DOCUMENTED | KEEP |
| straight_leg_raise | original/straight_leg_raise_start.svg | supine, legs straight on the floor | same | S0 | KEEP-DOCUMENTED | KEEP |
| straight_leg_raise | original/straight_leg_raise_end.svg | straight leg lifted from the hip | same | S0 | KEEP-DOCUMENTED | KEEP |
| quad_set | original/quad_set_start.svg | supine, knee over a towel, relaxed | same | S0 | KEEP-DOCUMENTED | KEEP |
| quad_set | original/quad_set_end.svg | knee pressed down into the towel | same | S0 | KEEP-DOCUMENTED | KEEP |
| standing_calf_raise | original/standing_calf_raise_start.svg | standing, dumbbells at sides, feet flat | same | S0 | KEEP-DOCUMENTED | KEEP |
| standing_calf_raise | original/standing_calf_raise_end.svg | risen onto the balls of the feet | same | S0 | KEEP-DOCUMENTED | KEEP |

## Verdicts

`pose_key — S<n> — <decision> — <rationale>`

1. flat_db_press — S0 — KEEP-DOCUMENTED — exact flat press pair.
2. chest_dips — S4 — KEEP-DOCUMENTED — front view hides the forward lean; movement and apparatus right.
3. seated_db_ohp — S3 — AUTHOR-ORIGINAL — barbell instead of two dumbbells; no seated two-DB source in Everkinetic.
4. seated_lat_raise — S2 — AUTHOR-ORIGINAL — standing for seated; no seated lateral-raise source.
5. flat_db_skullcrusher — S0 — KEEP-DOCUMENTED — original shows a strict vertical upper-arm elbow hinge.
6. cs_db_row_neutral — S2 — AUTHOR-ORIGINAL — head-on-bench bent-over, not prone chest-supported at 30°.
7. inv_row_overhand — S3 — AUTHOR-ORIGINAL — still reads supinated; overhand grip needs its own art.
8. flat_db_pullover — S0 — KEEP-DOCUMENTED — single bell, bench lengthwise, correct arc.
9. cs_rear_delt_fly — S2 — AUTHOR-ORIGINAL — head-on-bench instead of prone on 30°.
10. incline_db_curl — S4 — KEEP-DOCUMENTED — alternating instead of together; position and equipment right.
11. dip_bar_leg_raise — S2 — AUTHOR-ORIGINAL — no diagram at all (documented drop); missing art.
12. incline_db_press — S0 — KEEP-DOCUMENTED — exact incline press pair.
13. upright_tricep_dips — S4 — KEEP-DOCUMENTED — front view hides the vertical torso; movement right.
14. flat_db_fly — S0 — KEEP-DOCUMENTED — exact fly pair.
15. seated_arnold_press — S0 — KEEP-DOCUMENTED — seated, rotating press.
16. incline_bar_pushup — S2 — AUTHOR-ORIGINAL — floor push-up instead of hands on the 79 cm bar.
17. seated_oh_tri_ext — S3 — REPLACE-SOURCE — two dumbbells instead of one cupped; Everkinetic 0191 shows seated single-DB extension.
18. cs_db_row_wide — S2 — AUTHOR-ORIGINAL — shares the head-on-bench row pair; needs chest-supported art.
19. inv_row_underhand — S0 — KEEP-DOCUMENTED — supinated grip matches the underhand variant.
20. seated_db_shrug — S2 — AUTHOR-ORIGINAL — standing instead of seated on the bench edge.
21. seated_hammer_curl — S2 — AUTHOR-ORIGINAL — standing instead of seated at 85°.
22. dip_bar_lsit_hold — S4 — KEEP-DOCUMENTED — parallette photo instead of dip bars; L-sit position right.
23. seated_db_calf_raise — S2 — AUTHOR-ORIGINAL — one leg propped and one dumbbell on the knee instead of both legs and two dumbbells on the thighs.
24. floor_press_db — S2 — AUTHOR-ORIGINAL — flat bench press instead of floor-supported; split from the shared flat-press pair.
25. bench_dips_supported — S2 — AUTHOR-ORIGINAL — feet elevated on a box instead of lightly on the floor.
26. cs_incline_curl_spider — S2 — REPLACE-SOURCE — barbell at a preacher-style bench; Everkinetic 0225 is a prone incline dumbbell curl.
27. seated_front_raise — S2 — AUTHOR-ORIGINAL — standing and alternating instead of seated two-arm.
28. dead_bug_bench — S0 — KEEP-DOCUMENTED — original matches the guide.
29. standing_hip_extension — S0 — KEEP-DOCUMENTED — original matches the guide.
30. side_lying_hip_abduction — S0 — KEEP-DOCUMENTED — original matches the guide.
31. straight_leg_raise — S0 — KEEP-DOCUMENTED — original matches the guide.
32. quad_set — S0 — KEEP-DOCUMENTED — original matches the guide.
33. standing_calf_raise — S0 — KEEP-DOCUMENTED — original matches the guide.

## Fix queue

Sorted by severity then pose key.

| severity | pose_key | decision | source candidate | residual mismatch | status |
| --- | --- | --- | --- | --- | --- |
| S2 | bench_dips_supported | AUTHOR-ORIGINAL | none (Everkinetic 0162 is the current feet-elevated art) | none targeted | OPEN |
| S2 | cs_db_row_neutral | AUTHOR-ORIGINAL | none (no chest-supported row in Everkinetic) | none targeted | OPEN |
| S2 | cs_db_row_wide | AUTHOR-ORIGINAL | shares the neutral row art | wide elbow path carried by the note | OPEN |
| S2 | cs_incline_curl_spider | REPLACE-SOURCE | Everkinetic 0225 `prone-incline-biceps-curl-with-dumbbell` (relaxation/tension) | bench angle may read steeper than 30° | OPEN |
| S2 | cs_rear_delt_fly | AUTHOR-ORIGINAL | none | none targeted | OPEN |
| S2 | dip_bar_leg_raise | AUTHOR-ORIGINAL | none (Commons Legraises.gif is supine floor raises) | none targeted | OPEN |
| S2 | incline_bar_pushup | AUTHOR-ORIGINAL | none (no bar push-up in Everkinetic) | none targeted | OPEN |
| S2 | seated_db_calf_raise | AUTHOR-ORIGINAL | none (Everkinetic has only one-leg/one-DB or barbell/machine) | none targeted | OPEN |
| S2 | seated_db_shrug | AUTHOR-ORIGINAL | none | none targeted | OPEN |
| S2 | seated_front_raise | AUTHOR-ORIGINAL | none | none targeted | OPEN |
| S2 | seated_hammer_curl | AUTHOR-ORIGINAL | none | none targeted | OPEN |
| S2 | seated_lat_raise | AUTHOR-ORIGINAL | none | none targeted | OPEN |
| S3 | inv_row_overhand | AUTHOR-ORIGINAL | none (wger still is supinated) | none targeted | OPEN |
| S3 | seated_db_ohp | AUTHOR-ORIGINAL | none (Everkinetic 0004 is barbell, 0069 is a ball press) | none targeted | OPEN |
| S3 | seated_oh_tri_ext | REPLACE-SOURCE | Everkinetic 0191 `seated-one-arm-triceps-extension-with-dumbbell` (relaxation/tension) | one arm shown, not a two-hand cup | OPEN |

## Note reconciliation (the 21 documented notes)

| pose_key | note (short) | verdict (`ACCURATE` / `STALE` / `MISLEADING`) |
| --- | --- | --- |
| chest_dips | front view; knees bent | ACCURATE |
| seated_db_ohp | barbell in diagram; seated correct | ACCURATE (rewritten when media is replaced) |
| seated_lat_raise | standing in diagram | ACCURATE |
| cs_db_row_neutral | shared with wide; head on bench | ACCURATE |
| inv_row_overhand | shared still; grip looks supinated | ACCURATE (split when media is replaced) |
| cs_rear_delt_fly | head on bench | ACCURATE |
| incline_db_curl | alternating curls | ACCURATE |
| dip_bar_leg_raise | no diagram yet | ACCURATE (replaced if authored) |
| upright_tricep_dips | front view on parallel bars | ACCURATE |
| incline_bar_pushup | floor push-up in diagram | ACCURATE |
| seated_oh_tri_ext | two dumbbells sweeping back | ACCURATE (replaced) |
| cs_db_row_wide | shared diagram with neutral row | MISLEADING — omits the head-on-bench body-position mismatch it shares |
| inv_row_underhand | shared still; use underhand grip | ACCURATE |
| seated_db_shrug | standing in diagram | ACCURATE |
| seated_hammer_curl | standing in diagram | ACCURATE |
| dip_bar_lsit_hold | parallette photo; straight-leg correct | ACCURATE |
| seated_db_calf_raise | one-leg calf raise | ACCURATE |
| floor_press_db | shared bench-press diagram | ACCURATE (split when media is replaced) |
| bench_dips_supported | feet elevated | ACCURATE |
| cs_incline_curl_spider | barbell in diagram | ACCURATE (replaced) |
| seated_front_raise | standing; one arm at a time | ACCURATE |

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
