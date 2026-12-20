# Export Exercise Data (CSV enrichment + Settings entry point) — Design Spec

**Status:** Approved design (2026-12-20); implementation plan at
`docs/superpowers/plans/2026-12-20-export-exercise-data.md`.
**Track:** `feat/export-exercise-data` (worktree `.worktrees/export-data`).
**Spec references:** `SPEC.md` §6 screen 4 "History & Portability", §5
portability (`portability.rs`), §4.2 `lib/providers/`.

## Intent & Why

User report:

> "I should be able to export my exercise details in a file, that I can then log it
> in a third party place."

Recon finding: the app already ships Export JSON / Export CSV / Import JSON at the
top of the History tab (`lib/features/history/history_screen.dart`), so the installed
APK is probably older than the feature. The remaining real gap is the CSV: it carries
opaque `exercise_id` / `template_id` values (`flat_db_press`, `push_a`) that a
third-party logger or spreadsheet cannot map to a human-readable exercise. This track
makes the existing portability actions discoverable from Settings and makes the CSV
self-describing by appending resolved names.

## Goals

1. Settings gains a "Data & backup" section with Export JSON, Export CSV and Import
   JSON, sharing exactly one implementation with History (no duplicated picker /
   share logic).
2. `export_csv` appends `exercise_name` and `template_name` columns resolved from the
   stored catalog; JSON backup output is unchanged.
3. Existing CSV column positions and the JSON import contract (schema v1-v3) are
   preserved.
4. New tests cover the CSV header/values and the Settings section; every existing
   History / portability test stays green.

## Non-Goals

- No new export formats (XML, Markdown, per-exercise aggregate CSV) and no CSV import.
- No change to the JSON backup shape or `BACKUP_SCHEMA_VERSION` (stays 3).
- No change to import validation, REPLACE semantics, or the mandatory confirmation
  dialog.
- No catalog edits: `seed.rs` exercise ids/names and template ids/titles are untouched.
- No new dependency: reuse `share_plus`, `file_picker`, `path_provider`.

## Approved Direction (do not reopen)

1. Settings gets a "Data & backup" section; shared export/import logic is extracted
   into one reusable widget; existing widget keys keep working or tests change
   deliberately.
2. CSV enrichment happens in Rust by appending `exercise_name` and `template_name`,
   resolving ids via `db.list_exercises()` / `db.list_templates()`; unknown ids render
   as an empty string; JSON backup unchanged.
3. `import_backup` stays backward compatible (schema v1-v3).
4. Rust portability tests, a Dart Settings widget test and the existing History tests
   are the required coverage.

## Design

### 1. Shared portability actions (History + Settings)

```
HistoryScreen ──────────────┐
                            ├──> DataPortabilityActions
SettingsScreen              │    (lib/features/portability/data_portability_actions.dart)
  └─ DataBackupSection ─────┘        │
   (lib/features/settings/           ├─ IronDialRepository.exportBackup / exportCsv / importBackup
    data_backup_section.dart)        ├─ file_picker (import)
                                     ├─ share_plus (export)
                                     └─ provider invalidation + import epoch after import
```

Public Dart surface:

```dart
// lib/features/portability/data_portability_actions.dart
class DataPortabilityActions extends ConsumerStatefulWidget {
  const DataPortabilityActions({super.key, this.keyPrefix = ''});

  /// Prefix for every widget key this widget creates (empty or
  /// ending in `-`).
  final String keyPrefix;
}

// lib/features/settings/data_backup_section.dart
class DataBackupSection extends StatelessWidget {
  const DataBackupSection({super.key});
}
```

The widget owns the shared busy provider (`portabilityBusyProvider`), the
unique-temporary-directory + `Share.shareXFiles` export path, the
`FilePicker` import path, the confirmation dialog, the post-import provider
invalidations (sessions, settings, recommendations, templates, exercises, recovery,
weekly volume, readiness, check-ins, bodyweight, measurements, streak, queued
readiness apply) and the snackbars. This is a pure extraction of the private
`_HistoryScreenState._export` / `_importJson` / `_snack` / `_errorMessage` members.

**Key scheme.** Both branches of `StatefulShellRoute.indexedStack` stay mounted once
visited, so unprefixed duplicates would make `find.byKey` ambiguous. History keeps
the original keys; Settings prefixes its copies:

| Action | History | Settings |
| --- | --- | --- |
| Export JSON | `export-json` | `settings-export-json` |
| Export CSV | `export-csv` | `settings-export-csv` |
| Import JSON | `import-json` | `settings-import-json` |
| Dialog cancel | `import-cancel` | `settings-import-cancel` |
| Dialog confirm | `import-confirm` | `settings-import-confirm` |

**Placement.** `DataBackupSection` sits at the bottom of the Settings list, after the
"Save settings" button. The data actions are independent of the settings form's Save;
keeping them below it avoids implying they are saved with the form.

**Post-import refresh.** The shared widget performs the global provider invalidations
and bumps `importEpochProvider` (`lib/providers/portability.dart`). History listens and
clears its `_detailFutures` / `_expandedFutures` caches before re-running `_loadMeta()`;
Settings listens and reloads via `_load()`, keeping Save disabled until the reload
completes so its local editor state cannot overwrite imported settings.

**Shared busy state.** `portabilityBusyProvider` disables every mounted copy while an
export, import or the mandatory confirmation dialog is in flight, so History and
Settings can never run concurrent portability actions.

### 2. CSV enrichment in Rust

`export_csv` resolves the stored catalog once per export:

- `db.list_exercises()?` -> `HashMap<String, String>` of exercise id -> name.
- `db.list_templates()?` -> `HashMap<String, String>` of template id -> title.

A row's trailing fields are `exercise_names.get(&set.exercise_id)` and
`template_titles.get(&session.template_id)`, defaulting to `""` for unknown ids.
Every field still goes through `escape_csv_field`, so names containing commas,
quotes or newlines stay RFC 4180-correct.

**Column placement: appended at the end.** Existing positional consumers
(spreadsheets, scripts, the Rust header test that indexes columns 0-15) keep every
index they already rely on. There is no CSV version field, so append-only is the
compatible way to evolve the format. The `CSV_HEADER` doc comment records the order,
the append-only rule and the unknown-id -> empty rule.

### 3. Compatibility

- `import_backup` is untouched; it accepts schema v1, v2 and v3 exactly as today, and
  the existing v1/v2/v3 round-trip and rejection tests stay green.
- CSV is export-only (import is JSON), so enriching it cannot affect import.
- `export_backup` output is unchanged: it already embeds the full exercise and
  template catalog and remains the lossless format.
- `iron_bridge/tests/bridge_test.rs` asserts `csv.starts_with(CSV_HEADER)` against the
  constant, so it follows the header change automatically.

## Data Format

```
session_id,started_at,ended_at,template_id,exercise_id,swapped_from_id,exercise_order,set_number,weight_lbs,reps,rir,is_warmup,completed_at,is_deload,is_express,perceived_fatigue,set_type,added_weight_lbs,rest_before_sec,set_duration_sec,rep_segments,exercise_name,template_name
```

Example working-set row (columns 1-21 unchanged, then the resolved names):

```
session-export-1,2026-12-14T10:00:00Z,2026-12-14T11:00:00Z,push_a,floor_press_db,flat_db_press,1,2,25.0,10,1,false,2026-12-14T10:10:00Z,false,true,3,working,,,,[],Dumbbell Floor Press,Push A
```

## Error Handling

- **Export:** any error (repository, temp file, share) -> snackbar
  `Export failed: <message>`; all three buttons stay disabled while the shared busy flag is set.
- **Import picker:** cancel is a no-op; unreadable bytes/path -> snackbar
  `Could not read the picked file.`
- **Import:** the confirmation dialog is mandatory; a `BridgeError` surfaces its
  `message`, anything else its `toString`; success -> invalidations, epoch bump,
  then `Import complete — data replaced.`

## Testing Strategy

- **Rust (`portability_test.rs`):** update `test_csv_export_headers_and_rows` for the
  23-column header, row width and known names; add
  `test_csv_export_unknown_ids_render_empty_names`. Bridge header test stays green.
- **Dart (`test/data_backup_section_test.dart`):** Settings renders the section and
  the three `settings-*` actions; import cancel never calls `importBackup`; import
  confirm calls it once with the picked content and reloads settings; export CSV
  calls `exportCsv`.
- **Regression:** `task10_screens_test.dart`, `task7_tracker_test.dart`,
  `regimen_settings_test.dart`, `app_smoke_test.dart`.
- **Gates:** `tool/check_all.sh --full`.

## Risks & Mitigations

- **CSV shape change breaks positional consumers** -> append-only, documented in the
  header doc comment.
- **Duplicate keys across mounted screens** -> `settings-` prefix, History unchanged.
- **Plugins unavailable in widget tests** -> export tests assert repository call
  counts, not share success.
- **Import from Settings leaves the form stale** -> the import epoch reloads `_load()` and disables Save until it completes.
- **Catalog lookup cost** -> one `HashMap` build per export, O(catalog) not O(rows).

## References

- `SPEC.md` §6 screen 4 (History & Portability) and §5 portability.
- `rust/crates/iron_core/src/portability.rs` module docs (backup contract).
- `lib/features/history/history_screen.dart`, `lib/features/settings/settings_screen.dart`.
- `rust/crates/iron_core/tests/portability_test.rs`.
