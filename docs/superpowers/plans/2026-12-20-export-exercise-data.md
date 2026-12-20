# Export exercise data Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the existing JSON/CSV export and JSON import discoverable from Settings and make the CSV self-describing by appending resolved exercise and template names.

**Architecture:** Extract the History export/import UI into one `DataPortabilityActions` widget reused by History and a new Settings `DataBackupSection`; enrich `iron_core::portability::export_csv` with catalog-resolved name columns while leaving backup JSON and import validation untouched.

**Tech Stack:** Rust (`iron_core`, `rusqlite`, `serde`), Flutter/Dart (`flutter_riverpod`, `file_picker`, `share_plus`, `path_provider`), `flutter_rust_bridge`.

**Spec:** [docs/superpowers/specs/2026-12-20-export-exercise-data-design.md](../specs/2026-12-20-export-exercise-data-design.md)

## Global Constraints

- CSV columns are append-only: columns 1-21 keep their exact order and meaning; column 22 is `exercise_name`, column 23 is `template_name`.
- `CSV_HEADER` stays the single source of truth: `export_csv` starts from it and `iron_bridge/tests/bridge_test.rs` keeps asserting `csv.starts_with(CSV_HEADER)`.
- Unknown exercise/template ids render as an empty CSV field, never the raw id and never a placeholder.
- JSON backup shape and `BACKUP_SCHEMA_VERSION = 3` are unchanged; `import_backup` still accepts schema v1, v2 and v3.
- History keeps the unprefixed keys `export-json`, `export-csv`, `import-json`, `import-cancel`, `import-confirm`; Settings uses the `settings-` prefix.
- No new dependencies: reuse `file_picker`, `path_provider`, `share_plus`.
- Import remains REPLACE with a mandatory confirmation dialog; `importBackup` is never called without it.
- Rust and Dart gates stay green; never lower coverage thresholds.

## Review Focus

- CSV positional compatibility: appending is the only allowed change; never reorder or rename existing columns.
- Name resolution comes from the stored catalog (`db.list_exercises()` / `db.list_templates()`), not a Dart map or a hard-coded seed lookup.
- CSV escaping: exercise/template names may contain commas or quotes and must go through `escape_csv_field`.
- Duplicate keys across the IndexedStack: both screens stay mounted after first visit, so key prefixes must keep `find.byKey` unambiguous.
- Import invalidation completeness: the extraction must not drop any provider invalidation (readiness, tracker, templates, sessions, settings) or screen-local cache clearing.
- Settings staleness after import: `importEpochProvider` must reload the form (`_load()`) while `portabilityBusyProvider` keeps Save disabled, so a later Save cannot overwrite imported settings with pre-import values.
- Shared state: `portabilityBusyProvider` (in `lib/providers/portability.dart`) is the single busy flag for every mounted `DataPortabilityActions`; `importEpochProvider` is the post-import refresh signal.
- Export failures in widget tests: `path_provider`/`share_plus` are unavailable by default, so tests stub the path_provider platform interface and the share method channel (or assert repository call counts).

---

### Task 1: CSV name columns in `iron_core::portability`

**Files:**
- Modify: `rust/crates/iron_core/src/portability.rs`
- Test: `rust/crates/iron_core/tests/portability_test.rs`

**Interfaces:**
- Consumes: `IronDb::list_exercises() -> IronDbResult<Vec<ExerciseDefinition>>`; `IronDb::list_templates() -> IronDbResult<Vec<WorkoutTemplate>>`.
- Produces: `pub const CSV_HEADER: &str` (23 columns); `pub fn export_csv(db: &IronDb) -> PortabilityResult<String>` (signature unchanged; each row gains two trailing fields).

- [ ] Step 1: In `test_csv_export_headers_and_rows`, expect the new header and `row.len() == 23`:
  `session_id,started_at,ended_at,template_id,exercise_id,swapped_from_id,exercise_order,set_number,weight_lbs,reps,rir,is_warmup,completed_at,is_deload,is_express,perceived_fatigue,set_type,added_weight_lbs,rest_before_sec,set_duration_sec,rep_segments,exercise_name,template_name`
  Add assertions: warmup row `row[21] == "Flat Dumbbell Bench Press"` and `row[22] == "Push A"`; swapped row `row[21] == "Dumbbell Floor Press"`; chest-dips row `row[21] == "Chest Dips (Forward Lean)"`.
- [ ] Step 2: Add a failing test:
  ```rust
  #[test]
  fn test_csv_export_unknown_ids_render_empty_names() {
      let db = IronDb::open_in_memory().unwrap();
      let mut session = sample_session();
      session.id = "session-ghost-ids".to_string();
      session.template_id = "ghost_template".to_string();
      db.create_session(&session).unwrap();
      let mut sets = sample_sets();
      let mut set = sets.remove(0);
      set.id = "set-ghost-1".to_string();
      set.session_id = session.id.clone();
      set.exercise_id = "ghost_exercise".to_string();
      db.log_set(&set).unwrap();

      let csv = export_csv(&db).unwrap();
      let row: Vec<&str> = csv.lines().nth(1).unwrap().split(',').collect();
      assert_eq!(row.len(), 23);
      assert_eq!(row[21], "", "unknown exercise id renders an empty name");
      assert_eq!(row[22], "", "unknown template id renders an empty title");
  }
  ```
- [ ] Step 3: Run `cargo test -p iron_core --test portability_test`; confirm the header assertion, the 21-vs-23 field assertion and the new test fail.
- [ ] Step 4: Implement in `export_csv`: change `use std::collections::HashSet;` to `use std::collections::{HashMap, HashSet};`; build `exercise_names` from `db.list_exercises()?` (`id -> name`) and `template_titles` from `db.list_templates()?` (`id -> title`) before the row loop; append `exercise_names.get(&set.exercise_id).cloned().unwrap_or_default()` and `template_titles.get(&session.template_id).cloned().unwrap_or_default()` as fields 22-23.
- [ ] Step 5: Update the `CSV_HEADER` doc comment: column order ends with the appended `exercise_name, template_name`; append-only so existing positional consumers keep their indices; an id missing from the catalog renders as an empty field. Update the `export_csv` doc comment to mention the name resolution.
- [ ] Step 6: Run `cargo test -p iron_core --test portability_test` -> pass; `cargo test -p iron_bridge --test bridge_test` -> pass (it imports `CSV_HEADER`).
- [ ] Step 7: Run `cargo fmt --check` and `cargo clippy -p iron_core --all-targets -- -D warnings` -> clean.
- [ ] Step 8: Commit `feat(core): append exercise and template names to CSV export`.

### Task 2: Extract `DataPortabilityActions` and refactor History

**Files:**
- Create: `lib/features/portability/data_portability_actions.dart`
- Modify: `lib/features/history/history_screen.dart`
- Test: `test/task10_screens_test.dart`, `test/task7_tracker_test.dart`, `test/app_smoke_test.dart` (no test edits expected)

**Interfaces:**
- Produces:
  ```dart
  class DataPortabilityActions extends ConsumerStatefulWidget {
    const DataPortabilityActions({super.key, this.keyPrefix = ''});
    final String keyPrefix;
  }
  ```
  Keys: `'${keyPrefix}export-json'`, `'${keyPrefix}export-csv'`, `'${keyPrefix}import-json'`, `'${keyPrefix}import-cancel'`, `'${keyPrefix}import-confirm'`.
- Consumes: `ironDialRepositoryProvider`, `portabilityBusyProvider` and every provider currently invalidated by `_HistoryScreenState._importJson`; writes `importEpochProvider` after the invalidations.

- [ ] Step 1: Baseline `flutter test test/task10_screens_test.dart test/task7_tracker_test.dart test/app_smoke_test.dart` -> green.
- [ ] Step 2: Create `lib/features/portability/data_portability_actions.dart` by moving `_export`, `_importJson`, `_snack` and `_errorMessage` out of `_HistoryScreenState`; add `keyPrefix` to every `ValueKey`; replace the screen-local `_busy` flag with the shared `portabilityBusyProvider`; after the invalidation block bump `importEpochProvider` (no callback parameter).
- [ ] Step 3: In `history_screen.dart`, replace the `Wrap` of three buttons (lines ~324-348) with `const DataPortabilityActions()`; add `ref.listen(importEpochProvider, ...)` to clear `_detailFutures`/`_expandedFutures` and re-run `_loadMeta()`; delete the moved members and the now-unused imports `dart:convert`, `dart:io`, `file_picker`, `path_provider`, `share_plus` (keep `dart:async` for `unawaited(_loadMeta())`).
- [ ] Step 4: Re-run Step 1 unchanged -> green; `flutter analyze` -> no issues.
- [ ] Step 5: Commit `refactor(ui): extract shared data portability actions`.

### Task 3: Settings "Data & backup" section + widget tests

**Files:**
- Create: `lib/features/settings/data_backup_section.dart`
- Modify: `lib/features/settings/settings_screen.dart`
- Modify: `test/fake_irondial_repository.dart` (add a `getSettingsCalls` counter)
- Test: `test/data_backup_section_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class DataBackupSection extends StatelessWidget {
    const DataBackupSection({super.key});
  }
  ```
  Renders the heading `Data & backup`, a caption, and `const DataPortabilityActions(keyPrefix: 'settings-')`.
- Settings consumes: `ref.listen(importEpochProvider, ...)` -> `_reloadAfterImport()` (re-runs `_load()`, Save disabled while `_reloading`); `const DataBackupSection()` inserted after the `settings-save` button.
- Test consumes: `FakeIronDialRepository.importBackupCalls`, `.lastImportJson`, `.exportCsvCalls`, `.getSettingsCalls`, `.getSettingsErrorToThrow`.

- [ ] Step 1: Write `test/data_backup_section_test.dart` with the existing local-test-helper pattern (`_pumpSettings` like `test/regimen_settings_test.dart`, `_scrollUntilFound`, `_tapKey`, a local `_FakeFilePicker`, `_jsonResult`). Tests:
  - `'Settings shows Data & backup export/import actions'`: scroll to `settings-export-json`; expect it plus `settings-export-csv`, `settings-import-json` and `find.text('Data & backup')` each `findsOneWidget`.
  - `'Settings import cancel never calls importBackup'`: `FilePicker.platform = _FakeFilePicker(_jsonResult('{"x":1}'))`; tap `settings-import-json`; expect `find.text('Replace all IronDial data?')`; tap `settings-import-cancel`; expect `fake.importBackupCalls == 0` and `fake.lastImportJson == null`.
  - `'Settings import confirm calls importBackup and reloads settings'`: capture `final callsBefore = fake.getSettingsCalls;`; tap `settings-import-json` then `settings-import-confirm`; expect `fake.importBackupCalls == 1`, `fake.lastImportJson == '{"x":1}'`, `fake.getSettingsCalls == callsBefore + 1`, and `find.textContaining('Import complete')`.
  - `'Settings export CSV calls repository.exportCsv'`: tap `settings-export-csv`; expect `fake.exportCsvCalls == 1` (share may fail in the test environment; the widget catches it).
- [ ] Step 2: Run `flutter test test/data_backup_section_test.dart` -> fails (no `settings-*` keys).
- [ ] Step 3: Add `int getSettingsCalls = 0;` to the fake and increment it in `getSettings()`.
- [ ] Step 4: Create `DataBackupSection`; import it in `settings_screen.dart` and insert it after the Save button (`const SizedBox(height: 24),` separators).
- [ ] Step 5: Re-run -> pass; then `flutter test test/task10_screens_test.dart test/regimen_settings_test.dart test/app_smoke_test.dart` -> green; `flutter analyze` -> no issues.
- [ ] Step 6: Commit `feat(settings): add Data & backup export/import section`.

### Task 4: Full gates and integration

- [ ] Step 1: `tool/check_all.sh` -> green (rustfmt, clippy `-D warnings`, `cargo test`, `flutter analyze`, scoped `dart format`, `flutter test`).
- [ ] Step 2: `tool/check_all.sh --full` -> green (asset check, Rust 90% and Dart 84.0% coverage gates).
- [ ] Step 3: `git status` shows only the intended files; review the diff for stray edits.
- [ ] Step 4: Present integration options to the user (PR via `gh pr create`, or let the user merge); never push to `main` directly.
