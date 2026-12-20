# UI Visual Fixes & Visual Harness Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the user-visible UI defects found in the multimodal sweep and give the test harness reliable eyes (golden screenshots + a Maestro UI sweep).

**Architecture:** Pure-Dart UI changes on top of the existing Flutter screens, plus one string-format fix in the Rust readiness core (mirrored in the Dart fake repository). A `nowProvider` clock seam makes date-derived UI deterministic for golden tests. Goldens are tagged and skipped by default so CI stays green.

**Tech Stack:** Flutter 3.50 (`material_ui`), Riverpod, Rust `iron_core` via flutter_rust_bridge, `flutter_test` golden files, Maestro 2.12.1.

**Spec:** `docs/superpowers/specs/2026-12-19-ui-visual-fixes-and-harness-design.md`

## Global Constraints

- Use `/Users/shaleensharma/flutter/bin/flutter` for every Flutter command; `cargo` commands run from `rust/`.
- No new pub or cargo dependencies.
- Never modify `rust/crates/iron_core/src/seed.rs`, `assets/exercises/**`, `assets/exercises/provenance.csv`, `ATTRIBUTION.md`, or the 21 documented `diagramVariantNote` entries.
- Keep `themeMode: ThemeMode.dark`; do not enable light mode.
- Preserve every existing `ValueKey` unless a task explicitly changes it. Add keys only as specified.
- Conventional commit prefixes (`fix:`, `feat:`, `test:`, `docs:`), one commit per task.
- Do not lower coverage thresholds or skip hooks.
- Work on a feature branch off `main` in an isolated worktree.
- Dark theme is the product; light-theme correctness means "no widget hard-codes a dark constant", not "light mode ships".

## Review Focus

1. **Calendar drift silently invalidates golden baselines** — every date read in golden-captured UI must go through `nowProvider`; pinned by Task 1's fixed-clock test.
2. **Narrow (320 pt) screens overflow after the heatmap and settings regrouping** — pinned by 320-width no-overflow tests in Tasks 4 and 8.
3. **1.5× text scale truncates player/settings labels** — pinned by text-scale tests in Tasks 7 and 8.
4. **Light theme color leakage from hard-coded dark values** — pinned by Task 10's light-theme test.
5. **Heatmap regions fall below the 28-pt hit minimum or lose semantics labels** — pinned by Task 4's size + semantics tests.

---

### Task 1: Clock seam (`nowProvider`)

**Files:**
- Create: `lib/providers/clock.dart`
- Modify: `lib/features/dashboard/dashboard_screen.dart:345`, `lib/features/analytics/analytics_screen.dart:181,507`, `lib/providers/repository.dart:527-528,545-546,572-575`
- Test: `test/clock_seam_test.dart`

**Interfaces:**
- Consumes: existing `ironDialRepositoryProvider`, `FakeIronDialRepository`.
- Produces: `final nowProvider = Provider<DateTime Function()>((ref) => DateTime.now);` in `lib/providers/clock.dart` — Task 11 overrides it with a fixed date.

- [ ] **Step 1: Write the failing test**

```dart
// test/clock_seam_test.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/clock.dart';
import 'package:irondial/providers/repository.dart';

import 'fake_irondial_repository.dart';

void main() {
  testWidgets('analytics pins its month to nowProvider', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ironDialRepositoryProvider.overrideWithValue(FakeIronDialRepository()),
          nowProvider.overrideWithValue(() => DateTime(2026, 12, 19)),
        ],
        child: const IronDialApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Analytics'));
    await tester.pumpAndSettle();
    expect(find.text('December 2026'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run it and watch it fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/clock_seam_test.dart`
Expected: FAIL to compile (`nowProvider` not defined).

- [ ] **Step 3: Implement the seam and route every date read**

`lib/providers/clock.dart`:

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Current local time source. UI and date-derived providers read this
/// instead of DateTime.now so tests can pin the clock.
final nowProvider = Provider<DateTime Function()>((ref) => DateTime.now);
```

Rewire: dashboard `final now = ref.watch(nowProvider)();`; analytics `_month` initialized from `ref.read(nowProvider)()` in `initState` and `final today = ref.watch(nowProvider)();` in the heatmap card; `readinessTodayProvider`, `readinessForDateProvider` and `streakProvider` use `ref.watch(nowProvider)()` instead of `DateTime.now()`. Do not change `DateTime.now()` in the workout player, check-in sheet, settings save or tracker (not golden-captured; YAGNI).

- [ ] **Step 4: Run the test to verify it passes**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/clock_seam_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/providers/clock.dart lib/providers/repository.dart lib/features/dashboard/dashboard_screen.dart lib/features/analytics/analytics_screen.dart test/clock_seam_test.dart
git commit -m "feat: add nowProvider clock seam for deterministic UI tests"
```

---

### Task 2: Readiness contributor details stop repeating the name

**Files:**
- Modify: `rust/crates/iron_core/src/tracker.rs:64-78,109-117,164-168`
- Modify: `test/fake_irondial_repository.dart:1742-1799` (and its ACWR detail)
- Test: `rust/crates/iron_core/tests/tracker_test.rs`, `test/task6_readiness_test.dart`

**Interfaces:**
- Consumes: nothing new.
- Produces: `ReadinessContributor.detail` is always the value part only (`3/5`, `1/3`, `ratio 1.40`); consumers keep printing `name + detail`.

- [ ] **Step 1: Write the failing Rust test**

```rust
// rust/crates/iron_core/tests/tracker_test.rs
#[test]
fn contributor_details_do_not_repeat_the_name() {
    let mut c = perfect_checkin();
    c.sleep_quality = 3;
    c.soreness = 1;
    c.joint_pain = 2;
    c.morning_fatigue = 4;
    let report = readiness(Some(&c), &[]);
    assert!(!report.contributors.is_empty());
    for contributor in &report.contributors {
        let name = contributor.name.to_lowercase();
        let detail = contributor.detail.to_lowercase();
        assert!(
            !detail.contains(&name),
            "{} repeats its name in detail {:?}",
            contributor.name,
            contributor.detail
        );
    }
}
```

- [ ] **Step 2: Run it and watch it fail**

Run: `cd rust && cargo test -p iron_core contributor_details_do_not_repeat_the_name`
Expected: FAIL on "Sleep quality" (detail `sleep quality 3/5`).

- [ ] **Step 3: Fix the details at the source**

In `tracker.rs` change the details to `format!("{}/5", checkin.sleep_quality)`, `format!("{}/3", checkin.soreness)`, `format!("{}/3", checkin.joint_pain)`, `format!("{}/5", checkin.morning_fatigue)`, and the ACWR detail to `format!("ratio {ratio:.2}")`. Keep sleep-duration (`390 of 450 min slept`) and recent-fatigue (`last session fatigue 4`) details as they are. Mirror the same five strings in the Dart fake (`test/fake_irondial_repository.dart`), then update any Dart finder that matched the old duplicated text.

- [ ] **Step 4: Run both suites**

Run: `cd rust && cargo test -p iron_core` and `/Users/shaleensharma/flutter/bin/flutter test test/task6_readiness_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add rust/crates/iron_core/src/tracker.rs rust/crates/iron_core/tests/tracker_test.rs test/fake_irondial_repository.dart test/task6_readiness_test.dart
git commit -m "fix: stop readiness contributor details repeating their label"
```

---

### Task 3: Settings bodyweight warning only after an edit

**Files:**
- Modify: `lib/features/settings/settings_screen.dart:417-438`
- Test: `test/regimen_settings_test.dart`

**Interfaces:**
- Consumes: `_pumpSettings(tester, fake)` helper and mutable `fake.settings` in the existing test file.
- Produces: `ValueKey('bodyweight-warning')` appears only when the field was edited and is invalid.

- [ ] **Step 1: Write the failing test**

```dart
// test/regimen_settings_test.dart (inside main)
testWidgets('bodyweight warning appears only after editing', (tester) async {
  final fake = FakeIronDialRepository();
  final base = fake.settings;
  fake.settings = rust.UserSettings(
    unit: base.unit,
    bodyweightLbs: 0,
    splitMode: base.splitMode,
    expressModeDefault: base.expressModeDefault,
    includeOptionalCalves: base.includeOptionalCalves,
    deloadFrequencyWeeks: base.deloadFrequencyWeeks,
    hapticsEnabled: base.hapticsEnabled,
    soundEnabled: base.soundEnabled,
    restCompoundSec: base.restCompoundSec,
    restIsolationSec: base.restIsolationSec,
    dialIncrementsLbs: base.dialIncrementsLbs,
    sleepTargetMinutes: base.sleepTargetMinutes,
    rotationOrder: base.rotationOrder,
    includeLowerBodyDay: base.includeLowerBodyDay,
  );
  await _pumpSettings(tester, fake);
  expect(find.byKey(const ValueKey('bodyweight-warning')), findsNothing);
  await tester.enterText(
    find.byKey(const ValueKey('bodyweight-field')),
    '0',
  );
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('bodyweight-warning')), findsOneWidget);
});
```

- [ ] **Step 2: Run it and watch it fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/regimen_settings_test.dart`
Expected: FAIL at the first absence assertion (warning shown on open).

- [ ] **Step 3: Gate the warning on user interaction**

Add `bool _bodyweightTouched = false;`, set it in the field's `onChanged` (`setState(() => _bodyweightTouched = true)`), and change the render condition to `if (_bodyweightTouched && !_bodyweightValid)`. The save-path validation (`_snack(...)` at line 201) stays unchanged.

- [ ] **Step 4: Run the test to verify it passes**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/regimen_settings_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/settings_screen.dart test/regimen_settings_test.dart
git commit -m "fix: only warn about bodyweight after the user edits it"
```

---

### Task 4: Muscle heatmap rewrite

**Files:**
- Modify: `lib/widgets/muscle_body_svg.dart` (internals only)
- Test: `test/muscle_body_svg_test.dart` (create)

**Interfaces:**
- Consumes: nothing new.
- Produces: `MuscleBodySvg({required Map<rust.MuscleGroup, rust.RecoveryZone> zones, ValueChanged<rust.MuscleGroup>? onMuscleTap})` keeps its public API, its `muscle-<group>` keys, and the helpers `recoveryZoneColor`, `recoveryZoneLabel`, `muscleGroupLabel`.

- [ ] **Step 1: Write the failing tests**

```dart
// test/muscle_body_svg_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:irondial/widgets/muscle_body_svg.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(WidgetTester tester, {ValueChanged<rust.MuscleGroup>? onTap}) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        // EdgeInsets.all(32) matches the dashboard card's inner width
        // (390 - list padding 32 - card padding 32 = 326 pt).
        body: Padding(
          padding: const EdgeInsets.all(32),
          child: MuscleBodySvg(
            zones: const {rust.MuscleGroup.chestMid: rust.RecoveryZone.fatigued},
            onMuscleTap: onTap,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('regions carry semantics and meet the 28pt hit minimum', (tester) async {
    await _pump(tester);
    expect(find.bySemanticsLabel('Chest Mid · Fatigued'), findsOneWidget);
    for (final key in ['muscle-chestUpper', 'muscle-chestMid', 'muscle-core', 'muscle-biceps']) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, greaterThanOrEqualTo(28), reason: key);
      expect(size.height, greaterThanOrEqualTo(28), reason: key);
    }
  });

  testWidgets('tapping a region reports its group', (tester) async {
    rust.MuscleGroup? tapped;
    await _pump(tester, onTap: (g) => tapped = g);
    await tester.tap(find.byKey(const ValueKey('muscle-chestMid')));
    expect(tapped, rust.MuscleGroup.chestMid);
  });

  testWidgets('back view shows back-only regions', (tester) async {
    await _pump(tester);
    expect(find.byKey(const ValueKey('muscle-upperBack')), findsNothing);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('muscle-upperBack')), findsOneWidget);
  });

  testWidgets('no overflow at 320pt width', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _pump(tester);
    expect(tester.takeException(), isNull);
  });
}
```

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/muscle_body_svg_test.dart`
Expected: FAIL (no semantics label; regions currently have 9 px text and some are under 28 pt).

- [ ] **Step 3: Rewrite the widget internals**

In `muscle_body_svg.dart`: author a proper front/back silhouette SVG (head, neck, torso, arms, legs) in the existing 200×300 viewBox using theme outline/fill colors; keep the `_Region` architecture but give every region `w >= 18` and `h >= 18` viewBox units (≥ 28 pt at the 326-pt inner width); remove all in-region `Text`; wrap each region's `GestureDetector` in `Semantics(label: '${muscleGroupLabel(group)} · ${recoveryZoneLabel(zone)}')`; add `Text('Tap a muscle for details', key: ValueKey('muscle-caption'))` under the legend. Keep the Front/Back `SegmentedButton` and the zone legend.

- [ ] **Step 4: Run the tests plus the existing dashboard test**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/muscle_body_svg_test.dart test/dashboard_player_test.dart`
Expected: PASS (including "muscle tap sheet shows weekly sets").

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/muscle_body_svg.dart test/muscle_body_svg_test.dart
git commit -m "feat: rewrite muscle heatmap with readable body silhouette"
```

---

### Task 5: Weekly strip counts check-ins like the streak does

**Files:**
- Modify: `lib/features/dashboard/dashboard_screen.dart:568,781-827`
- Test: `test/task7_tracker_test.dart`

**Interfaces:**
- Consumes: `recentCheckinsProvider`, `localDateString` (`lib/core/tracker_dates.dart`), Task 1's `nowProvider` usage in the dashboard.
- Produces: `_WeeklyStrip({required sessions, required checkins, required now})` with a `ValueKey('week-dot-<YYYY-MM-DD>')` per day.

- [ ] **Step 1: Write the failing test**

```dart
// test/task7_tracker_test.dart (uses this file's helpers)
testWidgets('a check-in alone fills its weekly strip dot', (tester) async {
  final fake = FakeIronDialRepository();
  _useTallSurface(tester);
  final today = _today();
  await _seedCheckin(fake, _checkin(date: today));
  await tester.pumpWidget(_testApp(fake));
  await tester.pumpAndSettle();
  final dot = find.byKey(ValueKey('week-dot-$today'));
  expect(dot, findsOneWidget);
  expect(find.descendant(of: dot, matching: find.byIcon(Icons.check)), findsOneWidget);
});
```

- [ ] **Step 2: Run it and watch it fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/task7_tracker_test.dart`
Expected: FAIL (key not found).

- [ ] **Step 3: Feed check-in dates into the strip**

In the dashboard read `final checkins = ref.watch(recentCheckinsProvider).valueOrNull ?? const <rust.DayCheckin>[];`, pass it to `_WeeklyStrip`, build `activeDays` from finished-session days ∪ `DateTime.tryParse(checkin.date)` days, and key each day's circle `ValueKey('week-dot-${localDateString(day)}')` with the existing check icon when active.

- [ ] **Step 4: Run the test to verify it passes**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/task7_tracker_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/dashboard/dashboard_screen.dart test/task7_tracker_test.dart
git commit -m "fix: count check-in days in the dashboard weekly strip"
```

---

### Task 6: Analytics volume row encodes the target band

**Files:**
- Modify: `lib/features/analytics/analytics_screen.dart:629-674`
- Test: `test/task10_screens_test.dart:335`

**Interfaces:**
- Consumes: `volumeTargetFor`, `classifyVolume`, `volumeStatusColor`.
- Produces: keys `volume-band-<group>`, `volume-fill-<group>`; label format `14 / 12–16` (no trailing `.0`, en dash).

- [ ] **Step 1: Write the failing test**

```dart
// test/task10_screens_test.dart: extend the existing volume test
expect(find.byKey(const ValueKey('volume-band-chestUpper')), findsOneWidget);
expect(find.byKey(const ValueKey('volume-fill-chestUpper')), findsOneWidget);
expect(find.text('14 / 12–16'), findsOneWidget); // replaces '14.0 / 12-16'
```

- [ ] **Step 2: Run it and watch it fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/task10_screens_test.dart`
Expected: FAIL (keys absent, old label text).

- [ ] **Step 3: Rebuild the row**

Replace the `LinearProgressIndicator` with a `LayoutBuilder` + `Stack`: a full-width track (`Colors.white10` → `Theme.of(context).colorScheme.surfaceContainerHighest`), a target band positioned at `min/max … max/max` of the width, and a status-colored fill of `fraction` width. Format sets with a `_fmtSets` helper (integer when whole). Give the status chip `side: BorderSide(color: volumeStatusColor(status))`, label color the same, and transparent background. Keep the chip label text unchanged.

- [ ] **Step 4: Run the test to verify it passes**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/task10_screens_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/analytics/analytics_screen.dart test/task10_screens_test.dart
git commit -m "feat: encode target band and status color in volume rows"
```

---

### Task 7: Player hierarchy (timer, set progress, tempo label)

**Files:**
- Modify: `lib/features/workout_player/workout_player_screen.dart:1257-1295,1318-1334,1397,1625-1640`
- Test: `test/dashboard_player_test.dart`

**Interfaces:**
- Consumes: `formatRestClock`, `decodeTempo` (only if a decoded tooltip is added).
- Produces: `ValueKey('elapsed-timer')` lives in the AppBar actions; `ValueKey('set-progress')` shows `Set <n> of <suggestedSets>`; tempo chip text `Tempo 3-1-1-0`.

- [ ] **Step 1: Write the failing test**

```dart
// test/dashboard_player_test.dart, after starting a workout
expect(
  find.descendant(of: find.byType(AppBar), matching: find.byKey(const ValueKey('elapsed-timer'))),
  findsOneWidget,
);
expect(find.text('Set 1 of 4'), findsOneWidget);
expect(find.text('Tempo 3-1-1-0'), findsOneWidget);
```

- [ ] **Step 2: Run it and watch it fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/dashboard_player_test.dart`
Expected: FAIL on the AppBar descendant and the two texts.

- [ ] **Step 3: Implement**

Move the elapsed `Text` into `AppBar.actions` before the menu (key unchanged); keep the DELOAD/EXPRESS chips row only when either flag is set. Add `Text('Set ${loggedWorking + 1} of ${rec.suggestedSets}', key: ValueKey('set-progress'))` at the top of the logger column. Change the tempo chip label to `'Tempo ${exercise.tempo}'`.

- [ ] **Step 4: Run the tests at normal and 1.5× text scale**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/dashboard_player_test.dart`
Then add and run a widget case pumping the player inside `MediaQuery(data: MediaQueryData(textScaler: TextScaler.linear(1.5)), …)` and assert `tester.takeException()` is null.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/workout_player/workout_player_screen.dart test/dashboard_player_test.dart
git commit -m "feat: tighten workout player hierarchy"
```

---

### Task 8: Settings section grouping

**Files:**
- Modify: `lib/features/settings/settings_screen.dart:396-776`
- Test: `test/regimen_settings_test.dart`

**Interfaces:**
- Consumes: nothing new.
- Produces: every `_sectionTitle` block wrapped in `Card > Padding(16) > Column`; credits footer unwrapped.

- [ ] **Step 1: Write the failing test**

```dart
// test/regimen_settings_test.dart
testWidgets('section titles are grouped in cards', (tester) async {
  await _pumpSettings(tester, FakeIronDialRepository());
  for (final title in ['Weight unit', 'Sleep', 'Split', 'Regimen', 'Lower Body', 'Deload']) {
    expect(
      find.ancestor(of: find.text(title), matching: find.byType(Card)),
      findsOneWidget,
      reason: title,
    );
  }
});
```

- [ ] **Step 2: Run it and watch it fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/regimen_settings_test.dart`
Expected: FAIL for every title (no ancestor Card).

- [ ] **Step 3: Wrap the sections**

Mechanical rule: each existing `_sectionTitle(context, X)` and its following widgets become one Card with 16 padding. Keep widget order and all keys. The `Exercise diagrams & licenses` row stays outside any card as a footer.

- [ ] **Step 4: Run the settings tests at normal and 1.5× text scale**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/regimen_settings_test.dart test/task7_tracker_test.dart`
Then pump Settings with `textScaler: TextScaler.linear(1.5)` at 320×700 and assert `tester.takeException()` is null.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/settings_screen.dart test/regimen_settings_test.dart
git commit -m "feat: group settings sections into cards"
```

---

### Task 9: Rest bar and History action polish

**Files:**
- Modify: `lib/widgets/rest_timer_drawer.dart:207-299`, `lib/features/history/history_screen.dart:324-348`
- Test: `test/task9_widgets_test.dart` (or the existing rest-drawer test file found by `grep -rl rest-timer-bar test/`)

**Interfaces:**
- Consumes: existing `rest-clock-text`, `rest-skip` keys.
- Produces: `ValueKey('rest-ring')` sized 36×36 in compact mode; `Export CSV` is an `OutlinedButton`.

- [ ] **Step 1: Write the failing test**

```dart
expect(tester.getSize(find.byKey(const ValueKey('rest-ring'))), const Size(36, 36));
```

- [ ] **Step 2: Run it and watch it fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/task9_widgets_test.dart`
Expected: FAIL (key absent / size 28).

- [ ] **Step 3: Implement**

Compact rest bar: key the ring `rest-ring`, size 36×36, vertical padding 8, keep `rest-next-up` at `maxLines: 2` with ellipsis, and align the controls row with consistent spacing. History: `Export CSV` becomes `OutlinedButton` (Export JSON stays filled, Import JSON stays outlined).

- [ ] **Step 4: Run the tests to verify they pass**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/task9_widgets_test.dart test/app_smoke_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/rest_timer_drawer.dart lib/features/history/history_screen.dart test/task9_widgets_test.dart
git commit -m "feat: polish compact rest bar and history actions"
```

---

### Task 10: De-hard-code dark-theme colors in shared widgets

**Files:**
- Modify: `lib/widgets/equipment_badges.dart:26-87`, `lib/features/tracker/tracker_screen.dart:278,516`, `lib/features/analytics/analytics_screen.dart` (`Colors.white24` border)
- Test: `test/theme_colors_test.dart` (create)

**Interfaces:**
- Consumes: `AppTheme.light` / `AppTheme.dark`.
- Produces: `_benchSvg(rust.BenchAngle, Color stroke)` and `_dipSvg(rust.DipBarHeight, Color stroke)`; badge background from `colorScheme.surfaceContainerLow`.

- [ ] **Step 1: Write the failing test**

```dart
// test/theme_colors_test.dart
testWidgets('bench badge follows the light color scheme', (tester) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: const Scaffold(body: BenchBadge(angle: rust.BenchAngle.flat0)),
  ));
  final container = tester.widget<Container>(
    find.byKey(const ValueKey('bench-badge')),
  );
  final decoration = container.decoration! as BoxDecoration;
  expect(decoration.color, const Color(0xFFE8EEF5)); // surfaceRaisedLight
});
```

- [ ] **Step 2: Run it and watch it fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/theme_colors_test.dart`
Expected: FAIL (color is `0xFF1E2837`).

- [ ] **Step 3: Replace the constants**

`equipment_badges.dart`: background `Theme.of(context).colorScheme.surfaceContainerLow`, SVG stroke `Theme.of(context).colorScheme.primary`; add a local `_hexColor(Color)`. Charts: `Border.all(color: Colors.white24)` → `Border.all(color: Theme.of(context).dividerColor)` in tracker and analytics.

- [ ] **Step 4: Run the test to verify it passes**

Run: `/Users/shaleensharma/flutter/bin/flutter test test/theme_colors_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/equipment_badges.dart lib/features/tracker/tracker_screen.dart lib/features/analytics/analytics_screen.dart test/theme_colors_test.dart
git commit -m "fix: derive shared widget colors from the active theme"
```

---

### Task 11: Golden visual tests

**Files:**
- Create: `dart_test.yaml`, `test/ui_visual_test.dart`, `test/goldens/*.png`
- Modify: `CONTRIBUTING.md`

**Interfaces:**
- Consumes: `nowProvider` (Task 1), `FakeIronDialRepository`, the fixed UI from Tasks 2–10.
- Produces: tagged `golden` tests, skipped by default: `dashboard_full`, `analytics_full`, `player`.

- [ ] **Step 1: Write the tag config and the failing test**

`dart_test.yaml`:

```yaml
tags:
  golden:
    skip: "visual baselines: run with --run-skipped -t golden"
```

`test/ui_visual_test.dart` (annotate `@Tags(['golden'])` at the top): a `_loadFonts()` helper that walks up from `Platform.resolvedExecutable` to the Flutter root and loads `Roboto-Regular/Medium/Bold.ttf` as family `Roboto` and `MaterialIcons-Regular.otf` as `MaterialIcons`; a `_app(fake)` helper overriding `ironDialRepositoryProvider` and `nowProvider` (`() => DateTime(2026, 12, 19, 9)`); three `expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/<name>.png'))` cases: dashboard at 390×2600, analytics at 390×2600 (tap the nav), player at 390×844 after Start Workout with bounded pumps (the ticking timer never settles).

- [ ] **Step 2: Run it and watch it fail**

Run: `/Users/shaleensharma/flutter/bin/flutter test --run-skipped -t golden test/ui_visual_test.dart`
Expected: FAIL (no baseline files).

- [ ] **Step 3: Generate the baselines and inspect them**

Run: `/Users/shaleensharma/flutter/bin/flutter test --run-skipped -t golden --update-goldens test/ui_visual_test.dart`
Then open the three PNGs and check each screen is fully in frame (dashboard muscle card visible, analytics all three cards, player logger visible).

- [ ] **Step 4: Verify both the golden run and the default skip**

Run: `/Users/shaleensharma/flutter/bin/flutter test --run-skipped -t golden test/ui_visual_test.dart` (PASS)
Then: `/Users/shaleensharma/flutter/bin/flutter test test/ui_visual_test.dart` (skipped, exit 0).

- [ ] **Step 5: Add the CONTRIBUTING golden section and commit**

Short section: how to run/update goldens and why they are skipped on CI.

```bash
git add dart_test.yaml test/ui_visual_test.dart test/goldens CONTRIBUTING.md
git commit -m "test: add golden screenshot baselines for key screens"
```

---

### Task 12: Maestro UI sweep flow

**Files:**
- Create: `.maestro/90_ui_sweep.yaml`
- Modify: `CONTRIBUTING.md`

**Interfaces:**
- Consumes: the installed debug app on the iOS simulator.
- Produces: `takeScreenshot` captures for the states reachable without body scrolling.

- [ ] **Step 1: Write the flow**

After the header (documenting: Maestro 2.12.1 iOS gestures do not scroll the shell-body ListViews — verified with byte-identical probes; modal sheets do scroll; lower-page states are covered by the goldens), capture: dashboard top, tracker top, analytics top, history, settings top, workout picker, player, how-to top + knee cue, rest bar, finish sheet, history with a session. Use only `tapOn`/`assertVisible`/`scrollUntilVisible` inside sheets (no plain `swipe`).

- [ ] **Step 2: Run it on the booted simulator**

Run: `MAESTRO_DRIVER_STARTUP_TIMEOUT=600000 ~/.maestro/bin/maestro test --udid E3D4CF34-A89C-4ED6-91C7-D29F345AC10C .maestro/90_ui_sweep.yaml`
Expected: flow completes; one PNG per `takeScreenshot` under the Maestro debug output.

- [ ] **Step 3: Add the CONTRIBUTING section and commit**

Document the sweep command, the scrolling limitation, and the recorded decision that no Playwright/web harness is added (the Rust bridge is native-only).

```bash
git add .maestro/90_ui_sweep.yaml CONTRIBUTING.md
git commit -m "test: add manual Maestro UI screenshot sweep"
```

---

### Task 13: Full gates

**Files:**
- No product files (fixes only if a gate fails).

**Interfaces:**
- Consumes: every task above.
- Produces: a green branch.

- [ ] **Step 1: Run the full local CI equivalent**

Run: `tool/check_all.sh --full`
Expected: rustfmt, clippy `-D warnings`, `cargo test`, `flutter analyze`, `dart format`, `flutter test`, asset check, Rust coverage ≥ 90%, Dart coverage ≥ 84.0% all pass.

- [ ] **Step 2: Run the golden verification**

Run: `/Users/shaleensharma/flutter/bin/flutter test --run-skipped -t golden test/ui_visual_test.dart`
Expected: PASS.

- [ ] **Step 3: Run the Maestro suite on the simulator**

Run: `KEEP_SIMULATOR=1 tool/run_e2e_local.sh --ios`
Expected: flows 01–06 pass (or, if the simulator environment flakes, report the exact failing flow and evidence rather than masking it).

- [ ] **Step 4: Commit any fixes**

```bash
git add -A
git commit -m "chore: green the full gate after ui fixes"
```
