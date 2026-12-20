// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../providers/portability.dart';
import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;

String _errorMessage(Object error) =>
    error is rust.BridgeError ? error.message : '$error';

/// Largest JSON backup accepted by the import picker, in bytes.
const int maxImportBytes = 16 * 1024 * 1024;

/// Write [content] to a fresh temporary directory and return the file.
///
/// The unique directory is created inside the path_provider temporary
/// directory that share_plus supports (a bare `Directory.systemTemp`
/// path is outside what the share plugin expects). One directory per
/// export keeps a History export and a Settings export (both mounted
/// at once) from clobbering each other; callers delete [File.parent]
/// once the share sheet resolves.
Future<File> writeExportTempFile(String fileName, String content) async {
  final tempDirectory = await getTemporaryDirectory();
  final directory = await Directory(tempDirectory.path)
      .createTemp('irondial-export-');
  final file = File('${directory.path}/$fileName');
  await file.writeAsString(content);
  return file;
}

/// Shares [file] with [subject]; injectable so the export cleanup is
/// testable without the share plugin.
typedef ExportSharer = Future<void> Function(XFile file, String subject);

Future<void> _shareXFiles(XFile file, String subject) =>
    Share.shareXFiles([file], subject: subject);

/// Write [content] to a unique temporary file, hand it to [sharer], and
/// always delete the temporary directory afterwards (success or error).
Future<void> exportAndShare({
  required String fileName,
  required String content,
  required String subject,
  ExportSharer sharer = _shareXFiles,
}) async {
  final file = await writeExportTempFile(fileName, content);
  try {
    await sharer(XFile(file.path), subject);
  } finally {
    try {
      await file.parent.delete(recursive: true);
    } catch (_) {
      // Best effort: a leftover temp file is harmless.
    }
  }
}

/// The JSON/CSV export and JSON import actions, shared verbatim by
/// History and Settings (SPEC §6 screen 4 portability).
///
/// Owns the shared busy state ([portabilityBusyProvider]), the
/// temporary-file + share export path, the file picker import path,
/// the mandatory REPLACE confirmation dialog, the post-import global
/// provider invalidations and the [importEpochProvider] bump that
/// refreshes the other mounted screens.
class DataPortabilityActions extends ConsumerStatefulWidget {
  const DataPortabilityActions({super.key, this.keyPrefix = ''});

  /// Prefix for every widget key this widget creates. Must be empty or
  /// end with `-` (asserted in [_DataPortabilityActionsState._key]).
  final String keyPrefix;

  @override
  ConsumerState<DataPortabilityActions> createState() =>
      _DataPortabilityActionsState();
}

class _DataPortabilityActionsState
    extends ConsumerState<DataPortabilityActions> {
  /// Centralized key scheme: History keeps the original unprefixed keys,
  /// Settings prefixes its mounted copy so `find.byKey` stays unambiguous.
  String _key(String action) {
    assert(
      widget.keyPrefix.isEmpty || widget.keyPrefix.endsWith('-'),
      'keyPrefix must be empty or end with "-", got "${widget.keyPrefix}"',
    );
    return '${widget.keyPrefix}$action';
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _export({required bool csv}) async {
    final busy = ref.read(portabilityBusyProvider.notifier);
    if (busy.state) return;
    busy.state = true;
    final repository = ref.read(ironDialRepositoryProvider);
    try {
      final content = csv
          ? await repository.exportCsv()
          : await repository.exportBackup();
      await exportAndShare(
        fileName: csv ? 'irondial-export.csv' : 'irondial-backup.json',
        content: content,
        subject: csv ? 'IronDial CSV export' : 'IronDial backup',
      );
    } catch (error) {
      _snack('Export failed: ${_errorMessage(error)}');
    } finally {
      busy.state = false;
    }
  }

  Future<void> _importJson() async {
    final busy = ref.read(portabilityBusyProvider.notifier);
    if (busy.state) return;
    busy.state = true;
    final repository = ref.read(ironDialRepositoryProvider);
    try {
      // file_picker 10.3.10 (resolved; SPEC §4.3 said ^8.1.7, the
      // pubspec already deviates to ^10 for Android compileSdk — see
      // pubspec.yaml): FilePicker.platform.pickFiles with a custom
      // type + allowedExtensions. `withData: false` keeps the picker
      // from buffering the whole file: the size cap below is checked
      // on the metadata before any bytes/path are read.
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        withData: false,
      );
      if (result == null || result.files.isEmpty) return; // cancelled.
      final picked = result.files.first;
      // Reject oversized files before pulling them into memory/decoding.
      if (picked.size > maxImportBytes) {
        _snack('Could not import: file is larger than 16 MB.');
        return;
      }
      final String json;
      try {
        // Some platforms still return bytes despite withData: false;
        // prefer them over a path when present.
        if (picked.bytes != null) {
          json = utf8.decode(picked.bytes!);
        } else if (picked.path != null) {
          json = await File(picked.path!).readAsString();
        } else {
          _snack('Could not read the picked file.');
          return;
        }
      } catch (_) {
        // Unreadable bytes (invalid UTF-8) or path: never surface the
        // raw FormatException/FileSystemException to the user.
        _snack('Could not read the picked file.');
        return;
      }
      if (!mounted) return;
      // REPLACE semantics (T7 bridge contract): importing wholly
      // replaces the database with no undo — mandatory confirmation.
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Replace all IronDial data?'),
          content: Text(
            'Importing ${picked.name} will REPLACE all current '
            'workouts, settings, check-ins, bodyweight logs and '
            'measurements. This cannot be undone.',
          ),
          actions: [
            TextButton(
              key: ValueKey(_key('import-cancel')),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: ValueKey(_key('import-confirm')),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Replace'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return; // no repository call.
      try {
        await repository.importBackup(json);
      } catch (error) {
        _snack(_errorMessage(error));
        return;
      }
      // The import may have outlived this branch (tab switch, dialog
      // dismissal): never touch ref/state after dispose.
      if (!mounted) return;
      // The whole DB was replaced, so a queued one-shot readiness
      // apply from before the import is stale.
      ref.read(readinessApplyProvider.notifier).state = null;
      ref.invalidate(sessionsProvider);
      ref.invalidate(settingsProvider);
      ref.invalidate(todaysRecommendationProvider);
      ref.invalidate(todaysRecommendationExpressProvider);
      ref.invalidate(templatesProvider);
      ref.invalidate(exercisesProvider);
      ref.invalidate(recoveryMapProvider);
      ref.invalidate(weeklyMuscleSetsProvider);
      // The whole DB was replaced: tracker surfaces must not serve
      // pre-import scores/check-ins/trends/measurements either.
      ref.invalidate(readinessTodayProvider);
      ref.invalidate(readinessForDateProvider);
      ref.invalidate(recentCheckinsProvider);
      ref.invalidate(bodyweightTrendProvider);
      ref.invalidate(measurementsProvider);
      ref.invalidate(streakProvider);
      // Other mounted screens (History's local futures, Settings'
      // editor state) reload from this epoch.
      ref.read(importEpochProvider.notifier).state++;
      _snack('Import complete — data replaced.');
    } catch (error) {
      _snack(_errorMessage(error));
    } finally {
      busy.state = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // One shared busy flag: both mounted copies disable together.
    final busy = ref.watch(portabilityBusyProvider);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton(
          key: ValueKey(_key('export-json')),
          onPressed: busy ? null : () => unawaited(_export(csv: false)),
          child: const Text('Export JSON'),
        ),
        OutlinedButton(
          key: ValueKey(_key('export-csv')),
          onPressed: busy ? null : () => unawaited(_export(csv: true)),
          child: const Text('Export CSV'),
        ),
        OutlinedButton(
          key: ValueKey(_key('import-json')),
          onPressed: busy ? null : () => unawaited(_importJson()),
          child: const Text('Import JSON'),
        ),
      ],
    );
  }
}
