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

import '../providers/repository.dart';
import '../src/rust/api.dart' as rust;

String _errorMessage(Object error) =>
    error is rust.BridgeError ? error.message : '$error';

/// The JSON/CSV export and JSON import actions, shared verbatim by
/// History and Settings (SPEC §6 screen 4 portability).
///
/// Owns the busy state, the temporary-file + share export path, the file
/// picker import path, the mandatory REPLACE confirmation dialog, the
/// post-import global provider invalidations and the snackbars.
class DataPortabilityActions extends ConsumerStatefulWidget {
  const DataPortabilityActions({
    super.key,
    this.keyPrefix = '',
    this.onImported,
  });

  /// Prefix for every widget key this widget creates.
  final String keyPrefix;

  /// Called after a successful import and the shared provider
  /// invalidations; screens clear their local caches here.
  final VoidCallback? onImported;

  @override
  ConsumerState<DataPortabilityActions> createState() =>
      _DataPortabilityActionsState();
}

class _DataPortabilityActionsState
    extends ConsumerState<DataPortabilityActions> {
  bool _busy = false;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _export({required bool csv}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final repository = ref.read(ironDialRepositoryProvider);
    try {
      final content = csv
          ? await repository.exportCsv()
          : await repository.exportBackup();
      final directory = await getTemporaryDirectory();
      final fileName = csv ? 'irondial-export.csv' : 'irondial-backup.json';
      final file = File('${directory.path}/$fileName');
      await file.writeAsString(content);
      await Share.shareXFiles([
        XFile(file.path),
      ], subject: csv ? 'IronDial CSV export' : 'IronDial backup');
    } catch (error) {
      _snack('Export failed: ${_errorMessage(error)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importJson() async {
    if (_busy) return;
    final repository = ref.read(ironDialRepositoryProvider);
    setState(() => _busy = true);
    try {
      // file_picker 10.3.10 (resolved; SPEC §4.3 said ^8.1.7, the
      // pubspec already deviates to ^10 for Android compileSdk — see
      // pubspec.yaml): FilePicker.platform.pickFiles with a custom
      // type + allowedExtensions, withData for byte access.
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return; // cancelled.
      final picked = result.files.first;
      final String json;
      if (picked.bytes != null) {
        json = utf8.decode(picked.bytes!);
      } else if (picked.path != null) {
        json = await File(picked.path!).readAsString();
      } else {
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
              key: ValueKey('${widget.keyPrefix}import-cancel'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: ValueKey('${widget.keyPrefix}import-confirm'),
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
      widget.onImported?.call();
      _snack('Import complete — data replaced.');
    } catch (error) {
      _snack(_errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton(
          key: ValueKey('${widget.keyPrefix}export-json'),
          onPressed: _busy ? null : () => unawaited(_export(csv: false)),
          child: const Text('Export JSON'),
        ),
        FilledButton.tonal(
          key: ValueKey('${widget.keyPrefix}export-csv'),
          onPressed: _busy ? null : () => unawaited(_export(csv: true)),
          child: const Text('Export CSV'),
        ),
        OutlinedButton(
          key: ValueKey('${widget.keyPrefix}import-json'),
          onPressed: _busy ? null : () => unawaited(_importJson()),
          child: const Text('Import JSON'),
        ),
      ],
    );
  }
}
