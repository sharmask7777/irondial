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

Two exceptions, recorded per-row in `provenance.csv`, where the GitHub
`dist/` set has no usable file and the Commons CC BY-SA 3.0 copy of the
same Everkinetic artwork is used instead:

- `seated_arnold_press` — GitHub dist contains no Arnold-press SVG
  (PNG only); Commons `File:Arnold_press_1.svg` / `_2.svg` used.
- `cs_db_row_*.png` (shared by `cs_db_row_neutral` and `cs_db_row_wide`) —
  Commons PNG renders `File:Bent-over-rear-delt-row-with-head-on-bench-1.png`
  / `-2.png`; no GitHub dist equivalent poses this head-supported row.

## Per-source credits

### Everkinetic (Greg Priday) — CC BY-SA 4.0 (GitHub) / 3.0 (Commons noted above)

Start/end SVG pairs for: flat DB press, incline DB press, chest dips,
upright tricep dips, bench dips, DB flyes, lying DB triceps extension
(skullcrusher), seated two-arm DB triceps extension, DB bent-arm
pullover, bent-over rear deltoid raise with head on bench (rear-delt
fly), alternating incline curl, hammer curl, front DB raise, seated
military press, lateral DB raises, shoulder shrugs, seated one-leg calf
raise, spider curl with barbell, push-ups. Licence:
<https://creativecommons.org/licenses/by-sa/4.0/> (3.0 copies:
<https://creativecommons.org/licenses/by-sa/3.0/>). Sources are listed
per exercise in `provenance.csv`.

### BandiSW — CC BY-SA 4.0

`File:Figura L-Sit na paraletkach.jpg` (parallette L-sit photo) for
`dip_bar_lsit_hold`, via Wikimedia Commons:
<https://commons.wikimedia.org/wiki/File:Figura_L-Sit_na_paraletkach.jpg>

### Gavru (via wger) — CC BY-SA 4.0

Inverted-row still (both positions in one image) for `inv_row_overhand`
and `inv_row_underhand` (shared), from the wger API
(exercise 1198, image `864906ac-4ac7-4e52-a886-c6bb97950a9f.jpg`):
<https://wger.de/media/exercise-images/1198/864906ac-4ac7-4e52-a886-c6bb97950a9f.jpg>

## Originals

`assets/exercises/original/dead_bug_bench_start.svg` and
`_end.svg` are original IronDial artwork (supine-on-bench dead-bug
start/peak stick diagrams), authored for this project because no freely
licensed dead-bug diagram exists. They are dedicated under
**CC BY-SA 4.0** to sit beside the Everkinetic set.

## Deliberately not vendored (see provenance.csv variant notes)

- `dip_bar_leg_raise`: the Commons `Legraises.gif` by Wensceslao
  (CC BY-SA 4.0) was downloaded and inspected frame-by-frame — it shows
  supine floor leg raises, not parallel-bar raises — so no file is
  bundled for this exercise; it needs an original/skeleton diagram.
- `floor_press_db`: the wger "Dumbbell Floor Press" still (exercise
  1084) has a blank author field in the wger API, so it was not vendored;
  this pose reuses the flat DB press pair.
- Everkinetic "Body Row" (GitHub 0086) art for the inverted rows depicts
  a pull-up, not a body row, and was dropped in favour of the Gavru
  still above.
