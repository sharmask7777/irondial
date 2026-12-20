# Contributing & quality gates

IronDial's guardrails are **measured, then set** (Task 13,
2026-12-14): every threshold below was derived from a real run on this
codebase, and every gate is green locally. Raise thresholds as the
codebase improves; never lower one to make a regression pass without
recording why here.

## Install the pre-push hook (once per clone)

```sh
git config core.hooksPath .githooks
```

`.githooks/pre-push` runs the fast gates (`tool/check_all.sh`):
rustfmt check, clippy `-D warnings`, `flutter analyze`, scoped
`dart format` check, `cargo test`, `flutter test`. Coverage and e2e
are deliberately not in the hook (too slow for push — an emulator
boot alone takes minutes); they run in CI (`.github/workflows/ci.yml`)
and locally via `tool/run_e2e_local.sh` (see "Maestro e2e" below).
The hook stays fast-gates-only by design; do not add emulator or
simulator runs to it.
Bypass with `git push --no-verify` only in a genuine emergency, and
say why in the commit/PR body.

## Gate reference

Run everything locally any time:

```sh
tool/check_all.sh          # fast gates (same as pre-push)
tool/check_all.sh --full   # fast + coverage gates (what CI runs)
tool/check_all.sh --coverage
```

Flutter is resolved from `~/flutter/bin/flutter` first, then `$PATH`
(override with `FLUTTER=`, `DART=`, `CARGO=`).

| Gate | Command | Threshold | Measured (2026-12-14) |
|---|---|---|---|
| rustfmt | `cargo fmt --all --check` | contains `--check` | clean |
| clippy (pedantic + complexity) | `cargo clippy --workspace --all-targets -- -D warnings` | zero warnings | pedantic was 192 hits before fixes → 0 |
| cargo test | `cargo test --workspace` | all pass | 93 tests pass |
| flutter analyze | `flutter analyze` | no issues | clean |
| dart format (scoped) | `dart format --set-exit-if-changed --output=none lib/app lib/features lib/widgets lib/core lib/providers lib/main.dart test` | no changes | clean after reflow commit |
| Rust line coverage | `cargo llvm-cov --workspace --ignore-filename-regex 'frb_generated\.rs' --fail-under-lines 90` | ≥ 90% hand-written | **92.44%** (1491/1613 lines, 122 missed) |
| Dart line coverage | `flutter test --coverage` + `python3 tool/check_coverage.py` | ≥ 84.0% hand-written | **85.52%** (2362/2762 lines, 2026-12-15 after final-fix; 85.12% at 64120e3) |

Coverage gate failure modes were proven locally before committing:
`cargo llvm-cov … --fail-under-lines 99.9` exits 1, and
`python3 tool/check_coverage.py --threshold 99.9` exits 1 (both
against the real measured coverage above; thresholds in the scripts
were not changed for the proof).

**Ratchets.** Rust coverage: 92.44% floored to the nearest 5 is 90 —
that is the gate, leaving a 2.44 pt buffer for line-count churn.
Dart coverage: 85.12% measured at `64120e3` → 84.0 gate (1.12 pt
buffer; re-measured 85.52% after the final-fix stale-apply changes
landed with the ratchet, 2026-12-15). When a
change genuinely adds well-tested code, raise the gate in
`tool/check_all.sh` (`RUST_COV_MIN` / `FLUTTER_COV_MIN`) and update
the measured column here.

**Integration coverage is not merged (known gap, Task 13 concern).**
`flutter test --coverage` only runs `test/` (unit/widget tests with a
fake repository), so `lib/providers/repository.dart` — the real FRB
adapter — sits at ~20.8% in the unit lcov even though the integration
test below exercises it against the real bridge. Merging the
integration run's coverage into the gate denominator is future work;
do not raise `FLUTTER_COV_MIN` on the basis of un-merged integration
coverage, and do not lower it because of `repository.dart`.

## Integration tests (real Rust bridge, not in `check_all`)

`integration_test/app_flow_test.dart` calls the real `main()` (no fake
repository) and drives the full flow on a host device: dashboard
(seeded Push A hero) → morning check-in via the readiness card CTA
(sleep stepped down 3× from the 7h30 default → Save → card shows
80 · "Train as planned") → Start Workout → dial/reps visible → LOG SET →
rest drawer with Next Up → skip rest → Finish sheet → fatigue 4 →
Save → Done → dashboard → History shows the finished session.

```sh
flutter test integration_test/app_flow_test.dart -d macos
```

Verified green locally on macOS desktop (2026-12-14, run twice;
`All tests passed!`). The DB is hermetic: the test installs a
`PathProviderPlatform` fake returning a fresh sub-directory of the
real documents dir before `main()` runs (macOS `path_provider`
is FFI-based, so there is no method channel to mock), and deletes it
afterwards. These tests are deliberately **not** part of
`tool/check_all.sh` or the pre-push hook (they need a device/build);
`flutter test` (no args) still runs only the 53 unit/widget tests.
CI runs them on `macos-latest` in the `flutter` job (Task 15).

## CI (`.github/workflows/ci.yml`)

Runs on every PR and push to `main`. Job → local equivalent:

| Job | Runs-on | Local equivalent |
|---|---|---|
| `rust` | ubuntu | rustfmt `--check`, clippy `-D warnings`, `cargo test`, `cargo llvm-cov … --fail-under-lines 90` (excl. `frb_generated.rs`) |
| `flutter` | macos | `flutter analyze`, scoped `dart format` check, `flutter test --coverage` + `tool/check_coverage.py` (84.0), integration test `-d macos` |
| `codegen` | ubuntu | `tool/check_codegen.sh` (FRB 2.13.0 regen + freezed patch must be diff-clean) |
| `apk` | ubuntu | `flutter build apk --debug` + `unzip -l` must list `libiron_bridge.so` |
| `apk-release` | ubuntu | `tool/release_apk.sh build --build-number=<run>` (signed release APK + signature identity check); artifact `android-release-apk` (same-repo PRs, push and dispatch: fork PRs get no secrets) |
| `e2e-android` | ubuntu | Maestro flows on an emulator (API 35 `google_apis` x86_64; local runs use API 37.0 arm64 — see below) |
| `e2e-ios` | macos | Maestro flows on an iOS simulator (best effort) |

Flutter is pinned to 3.50.3 (stable) via `subosito/flutter-action`;
Rust via `dtolnay/rust-toolchain@stable`.

## Android release signing & APK upgrades

Android only installs an update over the existing app when it is signed with the
**same certificate** and has a `versionCode` at least as high. The debug keystore is
regenerated per machine and per CI runner, so debug-signed builds can never update
each other: installing one first deletes the app's SQLite database (all exercise
history). Release APKs are therefore signed with one project-owned keystore, used
identically locally and in CI.

```sh
tool/release_apk.sh setup    # keystore + android/key.properties + ci-secrets.env
tool/release_apk.sh build --build-number 42
tool/release_apk.sh verify build/app/outputs/flutter-apk/app-release.apk
```

`setup` writes `android/key.properties` (gitignored: never commit it) and creates
`$HOME/.irondial-signing/irondial-release.jks` (RSA 2048, 10000 days, alias
`irondial`, DN `CN=IronDial`). It refuses to overwrite an existing keystore without
`--force`, because replacing it changes the app identity. The four GitHub Actions
secret values are written to `$HOME/.irondial-signing/ci-secrets.env` (mode 600);
add `--print-secrets` to also print them.

**Back up the keystore and its password.** It is the app's long-term identity:
losing it means every user must uninstall (wiping history) and re-import a backup
before updates work again.

Gradle reads `android/key.properties` (`storeFile`, `storePassword`, `keyAlias`,
`keyPassword`) or, for CI, `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`,
`ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. With no (or a partial) configuration it
warns and debug-signs the APK, which `verify` rejects. `verify` also asserts the
signer identity: `CN=IronDial`, or the SHA-256 digest pinned in
`IRONDIAL_CERT_SHA256` after a key rotation.

CI secrets (Settings → Secrets and variables → Actions): `ANDROID_KEYSTORE_BASE64`
(`base64 < keystore | tr -d '\n'`), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`,
`ANDROID_KEY_PASSWORD`. The `apk-release` job decodes the keystore and uploads the
`android-release-apk` artifact with `versionCode = github.run_number`.

### One-time migration from the debug-signed app

Needed once per device; afterwards updates install over each other and keep history.

1. In the installed app: History → **Export JSON** and save the backup file.
2. Uninstall the old app (this deletes its database; the backup is the only copy).
3. Install the signed APK (`adb install app-release.apk`).
4. In the new app: History → **Import JSON** → pick the file → **Replace**.

Skipping step 1 loses all history. Import is validated and atomic: an invalid file is
rejected without touching existing data, and a valid one replaces the database after
an explicit confirmation.

## Maestro e2e (`.maestro/`)

Black-box UI flows over the installed app (`com.irondial.irondial`
on both platforms), driven by visible-text semantics:

- `01_dashboard.yaml` — hero ("Day 1: Push A") + Start Workout
  visible; Settings tab → back to Today.
- `02_log_set.yaml` — Start Workout → LOG SET/dial visible → reps
  "+" → LOG SET → rest drawer "Next Up" → Skip.
- `03_finish_history.yaml` — self-contained: start, log a set,
  finish via the app-bar menu (fatigue 4 → Save → Done), History
  shows the Push A row with `Fatigue: 4/5`.
- `04_tracker.yaml` — self-contained: Tracker tab (streak +
  readiness sections visible) → Morning check-in → sleep stepped
  down 2× via the stepper tooltip ("Less sleep duration") → Save →
  Today tab readiness card shows "Train as planned" (band asserted,
  not the exact score — see the flow header for the ordering math).
- `05_howto.yaml` — self-contained: Start Workout → "How to"
  opens the how-to sheet for the first Push A exercise (skeleton
  demo semantics, Setup / Common mistakes / Knee-safe cue visible)
  → Close → back in the player (LOG SET visible).
- `06_regimen.yaml` — self-contained: Change workout sheet → pick
  the "Day 2" Pull A (`Pull A + Core`) rotation tile → hero shows
  "Changed for today: Pull A + Core" / "Day 2: Pull A + Core" →
  Start Workout → player title shows Pull A and first exercise is
  Chest-Supported DB Row (Neutral) → log set / Skip / Finish
  (fatigue 4) → Done → refreshed dashboard hero shows the advanced
  next-up ("Next up: Push B" / "Day 4: Push B"), proving the chosen
  Pull A session advanced the rotation and the override was cleared.

Selector notes (verified against the Android hierarchy, Maestro
2.12.1): Flutter `ValueKey`s do **not** surface as Android
resource-ids (they are empty), so flows match on text semantics.
Maestro text matching is anchored, and Flutter merges some nodes
(tab labels render as `Settings\nTab 4 of 4`, the rest-drawer
label as `86, Next Up: …\n1:43`), so patterns are written as
`.*Settings.*`, `.*Next Up:.*`, etc. Icon-button tooltips become
the semantics label (`More reps`, `Finish/Discard`).

Preconditions and order: flows assume a fresh/cleared app database
(the seeded first template is Push A), and **01 must run before
03** — finishing Push A rotates the dashboard hero. Invoke the
files explicitly in 01,02,03,04,05,06 order; `maestro test .maestro/`
runs directory flows in reverse order (verified locally) and
breaks 01. `tool/run_e2e_local.sh` and both CI e2e jobs already do
this. Flows 04 (its own check-in save), 05 (its own how-to
open/close), and 06 (its own regimen picker override) are
self-contained via `clearState`; 04 asserts the readiness *band*,
which holds whether or not 03's fatigue-4 session preceded it in
the same suite.

Run locally:

```sh
tool/run_e2e_local.sh                 # Android emulator (default)
tool/run_e2e_local.sh --ios           # iOS simulator
tool/run_e2e_local.sh .maestro/02_log_set.yaml   # single flow
```

The Android path builds the debug APK, boots AVD
`Medium_Phone_API_37.0` headless (system-images android-37.0
`google_apis_playstore` arm64 under `~/Library/Android/sdk`; an
emulator started by the script is killed on exit, `KEEP_EMULATOR=1`
keeps it), installs, `pm clear`s the app (fresh seeded DB), and
runs Maestro. For `--ios` runs, make sure no Android emulator is
attached: with both an emulator and a simulator connected, Maestro
may target the emulator (verified locally — the "iOS" run executed
on `emulator-5554`). `cmdline-tools`/`avdmanager` is not installed on the
reference machine, so the script does not create AVDs — the header
of `tool/run_e2e_local.sh` documents the one-time creation commands
(Android Studio, or Google's commandlinetools zip). The iOS path
builds `--simulator`, boots the first available iPhone simulator
(`IOS_SIMULATOR_UDID` overrides), installs via `simctl`, and runs
the same flows. E2E is **not** in the pre-push hook; CI + this
script are the entry points.

### Manual UI screenshot sweep (`.maestro/90_ui_sweep.yaml`)

A manual, self-contained (`clearState`) flow that walks the app and
captures PNGs with `takeScreenshot` for the visual states reachable
without scrolling a shell-body list: dashboard, tracker, analytics,
history (empty and with a finished session), settings, the workout
picker, the player, the how-to sheet (top + knee-safe cue), the rest
bar and the finish sheet. CI runs only flows 01-06; this one is run
on demand when reviewing UI changes:

```sh
MAESTRO_DRIVER_STARTUP_TIMEOUT=600000 ~/.maestro/bin/maestro test \
  --udid <SIMULATOR_UDID> .maestro/90_ui_sweep.yaml
```

One PNG per `takeScreenshot` lands in the Maestro debug output for
the run (`~/.maestro/tests/<timestamp>/`, or pass
`--debug-output=<dir>`). Reinstall the current build first
(`tool/run_e2e_local.sh --ios` does build + install + flows) if the
simulator still has an older app binary.

Known limitation: Maestro 2.12.1 iOS gestures do not scroll the
shell-body ListViews (three probes produced byte-identical frames),
so the sweep only scrolls inside modal sheets (`scrollUntilVisible`)
and never swipes a body list. Golden coverage of lower-page states is
partial: the full-height goldens cover the dashboard and analytics
(`dashboard_full`, `analytics_full`) and the player golden covers the
player (`player`); History, Settings and Tracker lower-page states
are not captured by any harness yet (next section).

Recorded decision: **no Playwright/web harness is added.** The Rust
core is bridged natively with `flutter_rust_bridge`, so a browser
cannot run the real app; Maestro against the installed app remains
the e2e entry point.

## Golden screenshot tests (`test/ui_visual_test.dart`)

Tagged `golden` and **skipped by default** (`dart_test.yaml`): CI runs
on `macos-latest`, where font rasterization can differ from a
developer's machine, so a baseline mismatch there would be noise rather
than a regression. The goldens are a local review tool: the dashboard
(`dashboard_full`, 390×2600), analytics (`analytics_full`, 390×2600)
and the workout player (`player`, 390×844), rendered with the real
Roboto/MaterialIcons fonts from the Flutter SDK and a pinned clock
(`nowProvider`, 2026-12-19 09:00) against the fake repository.

Run them explicitly:

```sh
flutter test --run-skipped -t golden test/ui_visual_test.dart
```

After an intentional UI change, regenerate the baselines in
`test/goldens/` and review the PNG diff before committing:

```sh
flutter test --run-skipped -t golden --update-goldens test/ui_visual_test.dart
```

Known limitation: some button labels render with the test fallback
font; the goldens detect layout/visual regressions, not typography.

## CLI harness smoke (CLI-Anything pattern, ADAPT)

`HKUDS/CLI-Anything` was evaluated in Task 14: **adapt the pattern,
reject the generator** (Python/Click codegen for GUI-app backends
does not fit a Flutter+FRB app whose backend is already a typed Rust
library). Rationale and evidence: `docs/adr/cli-anything-adapt.md`.
The adapted, native equivalent is a Rust example over `iron_core`
(seed → session → log sets → finish → JSON/CSV export → summary):

```sh
tool/cli_harness_smoke.sh   # fresh temp DB, asserts summary + artifacts
```

It is not part of `check_all.sh`; clippy pedantic and the llvm-cov
gate cover the example unchanged (examples are not in the llvm-cov
denominator — measured 92.44% before and after adding it).

### cargo audit (informational, not a blocking gate yet)

`cargo install cargo-audit` then `cargo audit` (from `rust/`). Run
2026-12-14 on this tree: **1 vulnerability** — `libsqlite3-sys` 0.30.1
(bundled SQLite via `rusqlite` 0.32; RUSTSEC-2026-0459, fix ≥ 0.39
requires a rusqlite major bump — deferred to a dedicated dependency
task, not smuggled into the lint pass) and **1 unmaintained warning**
(`chrono`, RUSTSEC-2026-0543, no fixed upgrade). It is not wired into
`tool/check_all.sh` because it is currently red; wire it up (with the
dependency bump) when the rusqlite upgrade lands.

## Rust lints

Configured in `rust/Cargo.toml` (`[workspace.lints]`, both crates opt
in with `[lints] workspace = true`) and `rust/clippy.toml`:

- **`clippy::pedantic = warn`** — promoted to a hard failure by the
  `-D warnings` in every gate. Measured at enable time: **192
  warning lines**, of which 76 were in generated
  `frb_generated.rs` and the rest in hand-written code. Now **0**.
- **`clippy::complexity = deny`** — 0 hits at the configured
  thresholds, so hard-deny is green today and stays hard.
- **`clippy::nursery`: not enabled.** Measured 237 hits, 202 of them
  in generated `frb_generated.rs` (`structure_name_repetition`,
  significant-`Drop` temporaries). The ~35 hand-written hits are
  mostly doc-paragraph-length style. Revisit if FRB codegen output
  changes; enabling it now would be allow-list noise, not signal.
- **Complexity thresholds** (`rust/clippy.toml`): measured by
  scanning with `cognitive-complexity-threshold = 10` first —
  production code max ≤ 10; the worst offenders are long test
  scenarios (max **21**, in `tests/seed_test.rs`). Threshold is
  **25** (green with headroom; ratchet down toward 15 once test
  scenarios are split into helpers). `too-many-arguments-threshold`
  kept explicit at the clippy default **7** (0 hits).

### Allow-list inventory (Rust)

Per-site `#[allow(...)]` only, each with a reason comment at the site:

| Site | Lint | Why not fixed |
|---|---|---|
| `iron_bridge/src/lib.rs`, module `frb_generated` | 8 pedantic cast/style lints | Generated by FRB codegen 2.13.0 (76 hits). The allow is on the module declaration in this hand-written file so it survives regen; do not hand-edit the generated file for lint. |
| `iron_bridge/src/api.rs` (13 FRB entry points) | `needless_pass_by_value` | Generated glue passes owned `String`/struct values; changing signatures to references breaks `frb_generated.rs` and the Dart surface. |
| `iron_core/src/dial.rs` (`step_dial`) | `float_cmp` | Exact comparison is correct by construction: the snapped value is copied from the same slice being searched. |
| `iron_core/src/progression.rs` (deload sets) | `cast_possible_truncation`, `cast_sign_loss` | Value is clamped to `[0, u8::MAX]` immediately before the cast. |
| `iron_core/src/progression.rs` (working-set count) | `cast_precision_loss` | In-memory count cannot approach f64's 2^53 exact-integer limit. |
| `iron_bridge/src/api.rs` (template index) | `cast_possible_truncation` | Index into one template's handful of planned exercises. |
| `iron_core/src/models.rs` (`UserSettings`) | `struct_excessive_bools` | Four independent toggles persisted by name in the JSON settings blob and mirrored to Dart; regrouping would break stored-blob compatibility. |

Pre-existing allows (not Task 13): `too_many_arguments` in
`db.rs::finish_session`, seed test helpers, `bridge_test` helpers;
`type_complexity` in one seed test.

Everything else was fixed mechanically and behavior-identically:
`# Errors` doc sections (49 functions), `#[must_use]` (17 pure
functions), `map_or_default`, explicit enum-variant imports in
`seed.rs`, doc-backticks/literal separators, cast-free index clamp in
`dial.rs::step_dial`, and test helper signature / `assert_eq!` fixes.
Verify after any change with `cargo test --workspace` (93 tests).

## Dart lints & formatting

`analysis_options.yaml`: `package:flutter_lints/flutter.yaml`
(recommended) plus extras that pass today on hand-written scopes:
`prefer_const_constructors`, `prefer_const_constructors_in_immutables`,
`prefer_const_literals_to_create_immutables`,
`avoid_unnecessary_containers`, `use_super_parameters`,
`unnecessary_this`, `prefer_single_quotes`, `require_trailing_commas`,
`directives_ordering`, `sized_box_for_whitespace`,
`unnecessary_string_interpolations`, `discarded_futures`,
`unawaited_futures`, `avoid_relative_lib_imports`, `avoid_print`.
The selected strict lints are also listed under `analyzer.errors`
as `error`, so a hit fails `flutter analyze` as an error, not an
info. Trial run measured 101 extra hits, 77 of them in generated
`lib/src/rust` (mostly `prefer_single_quotes`); hand-written fixes
were import ordering + 1 `const` (via `dart fix`).

Generated code is out of scope for style gates, consistently:

- **Analyzer**: `lib/src/rust/**` excluded (codegen owns it).
- **Format**: `dart format` gate targets only `lib/app`,
  `lib/features`, `lib/widgets`, `lib/core`, `lib/providers`,
  `lib/main.dart`, `test`. The SDK formatter reflows pre-existing
  hand-written lines (done once, behavior-identical, in
  `c5494fd`); generated Dart is formatted by codegen, so formatting
  it here would be churn undone by the next regen (1 file,
  `api.freezed.dart`, differs today).
- **Coverage**: `lib/src/rust/` excluded from numerator and
  denominator in `tool/check_coverage.py` (its lines are not
  executed by widget tests using the fake repository).

After regenerating bridge code, the module-level clippy allow in
`iron_bridge/src/lib.rs` needs no re-application (it is not in the
generated file), but the freezed `required final` patch in the
README still applies.
