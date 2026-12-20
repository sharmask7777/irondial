# UI visual fixes + visual verification harness — design

Date: 2026-12-19
Status: proposed (awaiting approval)

## Intent

A multimodal pass over the real app (18 Maestro-captured iOS screenshots plus
full-page golden renders) showed a set of user-visible UI defects and one real
blind spot in the testing harness: Maestro gestures cannot scroll the app's tab
screens, so nothing below the fold is exercised, and no screenshots are kept.
This change fixes the defects and gives the harness eyes, so the same class of
bug is caught next time.

Why now: the defects are small individually but several are on the primary
screens (dashboard, settings, player) and one makes the muscle heatmap
unreadable. The harness gap is why they slipped through.

## Goals

1. Remove the user-visible defects found in the sweep (P1/P2 below).
2. Make the muscle-recovery heatmap legible and body-like.
3. Add a repeatable visual verification mechanism: golden screenshot tests for
   full-page screens plus a documented Maestro UI-sweep flow.
4. Stop shared widgets from hard-coding dark-theme colors.
5. Keep every existing gate green (`tool/check_all.sh`), including coverage.

## Non-goals / anti-goals

- Not enabling light mode (`ThemeMode.system` stays out; dark remains forced).
- Not adding Playwright or a web harness: the Rust bridge is native-only
  (cargokit builds android/ios/macos/linux/windows, no wasm module is wired),
  so a browser cannot run the real app. Recorded in CONTRIBUTING.
- No redesign of the information architecture; same screens, same flows.
- No changes to exercise IDs, seed data, or asset files.

## Constraints

- `AGENTS.md` invariants: seed/asset/provenance alignment untouched; no new
  dependencies if avoidable.
- The golden tests must not make CI flaky: CI runs `flutter test` on
  `macos-latest`, so goldens are tagged and skipped by default (see below).
- The reviewer/implementer split for this change: implementation subagents run
  SubQ Savant 1.4 Free; review subagents run DeepSeek V4.1 Flash (max).

## Approaches considered

- **A. UI fixes only.** Cheapest, but leaves the harness blind and the same
  defect class unguarded.
- **B. UI fixes + visual harness (chosen).** Fixes the defects and adds golden
  screenshot tests plus a Maestro UI-sweep flow, and de-hard-codes dark-only
  colors in shared widgets.
- **C. B + full light-theme overhaul.** Makes light mode shipping quality and
  switches to `ThemeMode.system`. Rejected: not a product goal (SPEC §6 fixes a
  dark gym-floor default), and it multiplies the diff across every screen.

B is the smallest change that both fixes the UI and answers "how do we see the
UI" for the future.

## The fixes

### F1. Readiness contributor lines duplicate their label (P1)

Screens show `Sleep quality sleep quality 3/5 (−8)` and
`Soreness soreness 1/3 (−6)`. The Dart UI renders `name + ' ' + detail`, and the
Rust core's `detail` already repeats the metric name.

Mechanism: fix at the source in `rust/crates/iron_core/src/tracker.rs` so
`detail` is only the value part (`3/5`, `1/3`, `0/3`, `3/5` for morning fatigue;
keep descriptive details where the name differs, e.g. `last session fatigue 4`,
sleep duration stays `390 of 450 min slept`, ACWR detail reviewed). Update Rust
tests and the Dart fake repository's readiness port so fixtures match. No bridge
API shape changes, so no codegen.

### F2. Settings shows a red validation error on first open (P1)

`Bodyweight must be greater than 0.` is rendered whenever the loaded value is
0, before any interaction. Mechanism: track a `_bodyweightTouched` flag set on
`onChanged`; render the inline warning only when touched and invalid. Saving
still validates (existing snack). Widget test: no warning on open, warning after
an invalid edit.

### F3. Muscle heatmap is unreadable (P1)

The current widget draws a stick line + head circle with 13 colored rounded
rectangles and 9 px in-region labels that truncate (`Fro…`, `Sid…`, `Bi…`).

Mechanism (rewrite of `lib/widgets/muscle_body_svg.dart` internals, same public
API):

- Authored front/back human silhouette (head, neck, torso, arms, legs) in the
  existing 200×300 viewBox, drawn with theme outline/fill colors.
- Anatomically placed muscle regions colored by recovery zone (semantic colors
  unchanged), with a minimum hit area of 28×28 logical points.
- No in-region text at all. Each region is wrapped in
  `Semantics(label: '<Muscle> · <Zone>')`; tapping keeps opening the existing
  detail sheet on the dashboard. Caption `Tap a muscle for details` under the
  legend, and the existing Front/Back segmented toggle stays.
- `ValueKey('muscle-<group>')` keys stay for tests.

### F4. Weekly strip contradicts the streak (P2)

After a check-in the card reads `Streak: 1 day(s)` while all seven dots stay
grey (the strip only counts finished workouts). Mechanism: feed check-in dates
into `_WeeklyStrip` (from `recentCheckinsProvider`, same forgiving day-set as
the streak) so an active day is filled whether it was a workout or a check-in.
Add a keyed dot per day for the test.

### F5. Analytics volume rows carry no information (P2)

All rows look identical: empty track, grey `Under` chip, `0.0` values.

Mechanism in `lib/features/analytics/analytics_screen.dart`:

- Draw the target range as a shaded band on the track and fill the actual value
  proportionally (clamped), colored by status.
- Status chip uses the status color for text/border instead of uniform grey.
- Number labels drop the pointless `.0` and use an en dash (`12–16`).

### F6. Player hierarchy is flat (P2)

Mechanism in `lib/features/workout_player/workout_player_screen.dart`:

- Move the elapsed timer into the AppBar area (trailing text next to the menu,
  or a compact labeled chip) instead of an orphan line.
- Logger shows set progress (`Set 2 of 4`) next to the reps readout.
- The raw `3-1-1-0` chip becomes `Tempo 3-1-1-0` (the decoded words stay in the
  how-to sheet).

### F7. Settings has no grouping (P2)

Mechanism: wrap sections in Cards with `titleMedium` headers, consistent 16 px
spacing. Existing keys and order preserved.

*Grouping rule (my call after the builder check):* every existing
`_sectionTitle` block becomes its own Card (Weight unit/bodyweight, Sleep,
Split, Regimen, Lower Body, Deload, Rest, Feedback, Dial increments); the
`Exercise diagrams & licenses` row stays an unwrapped footer.

### F8. Rest bar is cramped (P3)

Mechanism in `lib/widgets/rest_timer_drawer.dart` (compact mode): 36 px ring,
tighter padding, next-up kept at 2 lines with ellipsis, controls row aligned
consistently. No behavior change.

### F9. History action row competes with itself (P3)

Mechanism: one primary (`Export JSON` filled), the other two outlined
(`Export CSV`, `Import JSON`). No logic change.

### F10. Dark-only colors hard-coded in shared widgets (P3)

Mechanism: replace `AppColors.surfaceRaisedDark` in `equipment_badges.dart` with
`Theme.of(context).colorScheme.surfaceContainerLow`; drive the bench/dip SVG
stroke from the theme primary; replace `Colors.white24` chart borders in
tracker/analytics with `Theme.of(context).dividerColor`. Behavior in dark mode
unchanged.

## The harness

### H1. Golden screenshot tests (new `test/ui_visual_test.dart`, tagged `golden`)

- Renders the real widget tree with `FakeIronDialRepository` (no native bridge)
  and real fonts (Roboto weights + MaterialIcons loaded from the Flutter SDK's
  `bin/cache/artifacts/material_fonts`, located by walking up from
  `Platform.resolvedExecutable`).
- Time is pinned through a provider seam (approved after the builder check): a
  `nowProvider` (`Provider<DateTime Function()>` defaulting to `DateTime.now`)
  is read wherever the UI derives dates (`_WeeklyStrip`/mesocycle on the
  dashboard, the analytics month grid/today outline), and the golden test
  overrides it with a fixed date. No new dependency.
- Captures: `dashboard_full` (390×2600 so every card is in frame),
  `analytics_full` (390×2600, all three cards), `player` (390×844, bounded
  pumps because of the ticking timer).
- Baselines live in `test/goldens/`; update with
  `flutter test --run-skipped -t golden --update-goldens test/ui_visual_test.dart`.
- Skipped by default via `dart_test.yaml` tag config so `macos-latest` CI font
  differences cannot break the build; documented in CONTRIBUTING.

### H2. Maestro UI sweep (`.maestro/90_ui_sweep.yaml`, manual)

Captures `takeScreenshot` at every state reachable without body scrolling:
dashboard top, tracker top, analytics top, history, settings top, workout
picker, player, how-to top/knee cue, rest bar, finish sheet, history with a
session. Header documents the verified limitation: Maestro 2.12.1 iOS gestures
do not scroll the shell-body ListViews (three byte-identical probes), while
modal-sheet scrolling works; lower-page states are covered by H1 goldens.
CI keeps running only flows 01–06 explicitly.

### H3. Documentation

`CONTRIBUTING.md`: how to run the sweep and the goldens, and the recorded
decision that no Playwright/web harness is added (native-only Rust bridge).

## What is left to the builder

- Exact silhouette path and region geometry are an authored visual call,
  reviewed against the goldens.
- Whether the player timer lives in the AppBar title row or as a trailing chip;
  pick whichever keeps the 52 px pill stepper row intact.
- Exact wording/tests for Rust detail strings, as long as `name + detail` reads
  naturally and existing penalties are unchanged.
