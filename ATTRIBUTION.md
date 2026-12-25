# Attribution — exercise diagrams

IronDial bundles exercise demonstration diagrams under
`assets/exercises/cc/` (third-party, Creative Commons) and
`assets/exercises/original/` (authored for this project). The
machine-readable record is `assets/exercises/provenance.csv` (one row per
exercise/pose key: file, source URL, licence, author, variant note). This
file mirrors it for humans.

**These asset files must stay pristine.** Do not edit, recolour, crop, or
re-encode the vendored files in place — any visual change (tinting,
scaling) happens at runtime in the app. If a diagram needs changing,
replace it with a fully re-attributed asset and update
`provenance.csv` in the same commit. Run `python3
tool/check_exercise_assets.py` after any asset change.

## Chosen provenance for Everkinetic artwork (verified 2026-12-15)

The Everkinetic diagrams exist upstream at
<https://github.com/everkinetic/data> and on Wikimedia Commons
(CC BY-SA 3.0 copies). Per the design spec we pick **one** provenance:
the GitHub repository. Its `LICENSE.md` is the CC BY-SA 4.0 legal code —
headed "# Attribution-ShareAlike 4.0 International" / "Creative Commons
Attribution-ShareAlike 4.0 International Public License" — and the
GitHub API reports the repo licence as `CC-BY-SA-4.0`. GitHub-sourced
Everkinetic files below are therefore **CC BY-SA 4.0**.

One exception, recorded per-row in `provenance.csv`, where the GitHub
`dist/` set has no usable file and the Commons CC BY-SA 3.0 copy of the
same Everkinetic artwork is used instead:

- `seated_arnold_press` — GitHub dist contains no Arnold-press SVG
  (PNG only); Commons `File:Arnold_press_1.svg` / `_2.svg` used.

## Per-source credits

### Everkinetic (Greg Priday) — CC BY-SA 4.0 (GitHub) / 3.0 (Commons noted above)

Start/end SVG pairs for: flat DB press, incline DB press, chest dips,
upright tricep dips, DB flyes, DB bent-arm pullover, alternating incline
curl, prone incline DB curl. Licence:
<https://creativecommons.org/licenses/by-sa/4.0/> (3.0 copies:
<https://creativecommons.org/licenses/by-sa/3.0/>). Sources are listed
per exercise in `provenance.csv`.

### BandiSW — CC BY-SA 4.0

`File:Figura L-Sit na paraletkach.jpg` (parallette L-sit photo) for
`dip_bar_lsit_hold`, via Wikimedia Commons:
<https://commons.wikimedia.org/wiki/File:Figura_L-Sit_na_paraletkach.jpg>

### Gavru (via wger) — CC BY-SA 4.0

Inverted-row still (both positions in one image) for
`inv_row_underhand`, from the wger API
(exercise 1198, image `864906ac-4ac7-4e52-a886-c6bb97950a9f.jpg`):
<https://wger.de/media/exercise-images/1198/864906ac-4ac7-4e52-a886-c6bb97950a9f.jpg>

## Originals

All files under `assets/exercises/original/` are original IronDial
artwork, authored for this project because no freely licensed matching
diagram exists, and dedicated under **CC BY-SA 4.0** to sit beside the
Everkinetic set:

- `bench_dips_supported_start.svg` / `_end.svg` — supported bench dip
  with the feet resting lightly on the floor.
- `cs_db_row_start.svg` / `_end.svg` — prone chest-supported row on a
  30° bench (shared by the neutral- and wide-grip rows).
- `cs_rear_delt_fly_start.svg` / `_end.svg` — prone chest-supported
  rear delt fly on a 30° bench.
- `dead_bug_bench_start.svg` / `_end.svg` — supine-on-bench dead-bug
  start/peak stick diagrams.
- `dip_bar_leg_raise_start.svg` / `_end.svg` — knee raise supported on
  straight arms on the parallel dip bars (replacing the dropped GIF).
- `flat_db_skullcrusher_start.svg` / `_end.svg` — flat DB skullcrusher
  with upper arms stabilized vertical and only the forearms hinging at
  the elbows (replaces Everkinetic 0181, which showed shoulder drift).
- `floor_press_db_start.svg` / `_end.svg` — floor-supported dumbbell
  press with the upper arms resting on the floor at the bottom.
- `incline_bar_pushup_start.svg` / `_end.svg` — push-up with hands on
  the 79 cm low dip bar, rigid plank from toes.
- `inv_row_overhand_start.svg` / `_end.svg` — inverted row with an
  overhand grip under the 86 cm bar.
- `quad_set_start.svg` / `_end.svg` — bodyweight isometric quad set with a
  towel under the knee (start leg hovering relaxed; end knee pressed down
  straight into the towel).
- `seated_db_calf_raise_start.svg` / `_end.svg` — seated two-leg calf
  raise with one PowerBell on each mid-thigh.
- `seated_db_ohp_start.svg` / `_end.svg` — seated overhead press on the
  85° pad with one PowerBell per hand.
- `seated_db_shrug_start.svg` / `_end.svg` — seated dumbbell shrug on
  the bench edge with a 2-second peak squeeze.
- `seated_front_raise_start.svg` / `_end.svg` — seated two-arm front
  raise on the 85° pad.
- `seated_hammer_curl_start.svg` / `_end.svg` — seated neutral-grip
  hammer curl on the 85° pad.
- `seated_lat_raise_start.svg` / `_end.svg` — seated lateral raise on
  the 85° pad (front view so the lateral abduction is visible).
- `seated_oh_tri_ext_start.svg` / `_end.svg` — seated overhead tricep
  extension on an 85° bench with a single PowerBell cupped overhead
  (replaces Everkinetic 0192/0191).
- `side_lying_hip_abduction_start.svg` / `_end.svg` — side-lying
  straight-knee hip abduction with a light single PowerBell on the outer
  thigh (start legs stacked; end top leg raised straight toward the
  ceiling).
- `standing_calf_raise_start.svg` / `_end.svg` — standing straight-knee
  calf raise holding a PowerBell pair at the sides (start feet flat; end
  risen onto the balls of the feet).
- `standing_hip_extension_start.svg` / `_end.svg` — wall-supported
  standing straight-leg hip extension with a single PowerBell held
  against the back of the working thigh (start leg down; end leg
  extended straight back).
- `straight_leg_raise_start.svg` / `_end.svg` — bodyweight supine
  straight-leg raise on the floor with the knee locked straight (start
  leg low; end leg lifted from the hip).

### Cooldown stretches (`assets/exercises/cooldown/`)

Original start/end SVG pairs authored for the cooldown checklist under **CC BY-SA 4.0**:

- `cooldown_lat_stretch_start.svg` / `_end.svg` — assisted lat stretch
  holding the High 93 cm dip bar (start standing upright; end hips hinged
  back with working arm lengthened).
- `cooldown_thoracic_rotation_start.svg` / `_end.svg` — seated bench
  thoracic rotation (start facing forward on 0° flat bench; end upper
  torso rotated with knees anchored forward).
- `cooldown_wrist_stretch_start.svg` / `_end.svg` — wrist flexor &
  extensor stretch (start palm-forward flexor stretch; end palm-inward
  extensor stretch).

## Considered but not vendored

Where no suitable freely licensed source existed, an IronDial original now
covers the exercise (see the Originals list above):

- `dip_bar_leg_raise`: the Commons `Legraises.gif` by Wensceslao
  (CC BY-SA 4.0) was downloaded and inspected frame-by-frame — it shows
  supine floor leg raises, not parallel-bar raises — so no file was
  bundled from it; an IronDial original pair now covers this exercise.
- `floor_press_db`: the wger "Dumbbell Floor Press" still (exercise
  1084) has a blank author field in the wger API, so it was not vendored;
  an IronDial original floor-press pair now covers this exercise.
- Everkinetic "Body Row" (GitHub 0086) art for the inverted rows depicts
  a pull-up, not a body row, and was dropped: `inv_row_underhand` keeps
  the Gavru still above and `inv_row_overhand` is an IronDial original.
