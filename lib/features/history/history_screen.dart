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

import '../../core/weight_format.dart';
import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;

/// Sets of one exercise within a session detail, in logged order.
class SessionExerciseGroup {
  const SessionExerciseGroup({
    required this.exerciseId,
    required this.swappedFromId,
    required this.sets,
  });

  final String exerciseId;

  /// Non-null when any set in the group was swapped in from another
  /// planned exercise (`swapped_from_id` on the logged sets).
  final String? swappedFromId;
  final List<rust.LoggedSet> sets;
}

/// Group a session's sets by performed exercise, preserving first-
/// occurrence order (bridge returns sets in exercise order / set
/// number) and sorting each group by set number. Pure/testable.
List<SessionExerciseGroup> groupSetsByExercise(rust.SessionDetail detail) {
  final order = <String>[];
  final byExercise = <String, List<rust.LoggedSet>>{};
  for (final set in detail.sets) {
    byExercise
        .putIfAbsent(set.exerciseId, () {
          order.add(set.exerciseId);
          return [];
        })
        .add(set);
  }
  return [
    for (final exerciseId in order)
      SessionExerciseGroup(
        exerciseId: exerciseId,
        swappedFromId: _firstSwappedFrom(byExercise[exerciseId]!),
        sets: [...byExercise[exerciseId]!]
          ..sort((a, b) => a.setNumber.compareTo(b.setNumber)),
      ),
  ];
}

String? _firstSwappedFrom(List<rust.LoggedSet> sets) {
  for (final set in sets) {
    if (set.swappedFromId != null) return set.swappedFromId;
  }
  return null;
}

/// Best Epley 1RM per exercise across [earlierChronological] session
/// details (working sets only, weight/reps > 0). Pure/testable.
Map<String, double> priorBestEpleyByExercise(
  List<rust.SessionDetail> earlierChronological,
) {
  final best = <String, double>{};
  for (final detail in earlierChronological) {
    for (final set in detail.sets) {
      if (set.isWarmup || set.weightLbs <= 0 || set.reps <= 0) continue;
      final value = estimate1RmLbs(set.weightLbs, set.reps);
      final current = best[set.exerciseId];
      if (current == null || value > current) best[set.exerciseId] = value;
    }
  }
  return best;
}

/// A set is a PR when it is a working set whose Epley strictly beats
/// the exercise's previous best (from earlier sessions). The first
/// ever session for an exercise has no previous best → no PR tags.
bool setIsPR(rust.LoggedSet set, Map<String, double> priorBest) {
  if (set.isWarmup || set.setType == rust.SetType.warmup) return false;
  final previous = priorBest[set.exerciseId];
  if (previous == null) return false;
  if (set.repSegments.isNotEmpty) {
    var best = 0.0;
    for (final seg in set.repSegments) {
      if (seg.weightLbs > 0 && seg.reps > 0) {
        final epley = estimate1RmLbs(seg.weightLbs, seg.reps);
        if (epley > best) best = epley;
      }
    }
    return best > 0 && best > previous;
  }
  if (set.weightLbs <= 0 || set.reps <= 0) return false;
  return estimate1RmLbs(set.weightLbs, set.reps) > previous;
}

String _fmtDate(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String _errorMessage(Object error) =>
    error is rust.BridgeError ? error.message : '$error';

class _ExpandedSession {
  const _ExpandedSession({required this.detail, required this.priorBest});

  final rust.SessionDetail detail;
  final Map<String, double> priorBest;
}

/// History & Portability (SPEC §6 screen 4): chronological session
/// feed with expandable set breakdowns + PR tags, JSON export/import
/// and CSV export.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  Map<String, String> _templateTitles = const {};
  Map<String, String> _exerciseNames = const {};
  Map<String, rust.ExerciseDefinition> _exercisesById = const {};
  final Map<String, Future<rust.SessionDetail>> _detailFutures = {};
  final Map<String, Future<_ExpandedSession>> _expandedFutures = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadMeta());
  }

  Future<void> _loadMeta() async {
    final repository = ref.read(ironDialRepositoryProvider);
    try {
      final templates = await repository.listTemplates();
      final exercises = await repository.listExercises();
      if (!mounted) return;
      setState(() {
        _templateTitles = {for (final t in templates) t.id: t.title};
        _exerciseNames = {for (final e in exercises) e.id: e.name};
        _exercisesById = {for (final e in exercises) e.id: e};
      });
    } catch (_) {
      // Fallbacks (raw ids) render fine without the maps.
    }
  }

  Future<rust.SessionDetail> _detailFor(String sessionId) =>
      _detailFutures.putIfAbsent(sessionId, () {
        return ref.read(ironDialRepositoryProvider).loadSession(sessionId);
      });

  /// Detail + prior-best Epleys from all *earlier* finished sessions,
  /// cached per session so expanding never refetches.
  Future<_ExpandedSession> _expandedFor(rust.WorkoutSession session) =>
      _expandedFutures.putIfAbsent(session.id, () async {
        final repository = ref.read(ironDialRepositoryProvider);
        final detail = await _detailFor(session.id);
        final earlier =
            (await repository.listSessions())
                .where(
                  (s) =>
                      s.endedAt != null &&
                      s.id != session.id &&
                      s.startedAt.isBefore(session.startedAt),
                )
                .toList()
              ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
        final earlierDetails = <rust.SessionDetail>[];
        for (final earlierSession in earlier) {
          try {
            earlierDetails.add(await _detailFor(earlierSession.id));
          } catch (_) {
            // Skip unreadable history rows.
          }
        }
        return _ExpandedSession(
          detail: detail,
          priorBest: priorBestEpleyByExercise(earlierDetails),
        );
      });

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
              key: const ValueKey('import-cancel'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('import-confirm'),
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
      _detailFutures.clear();
      _expandedFutures.clear();
      _snack('Import complete — data replaced.');
    } catch (error) {
      _snack(_errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final unit =
        ref.watch(settingsProvider).valueOrNull?.unit ?? rust.WeightUnit.lbs;
    final sessionsAsync = ref.watch(sessionsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('History')),
      body: sessionsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('History error: $error')),
        data: (allSessions) {
          final sessions = allSessions.where((s) => s.endedAt != null).toList()
            ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('export-json'),
                    onPressed: _busy
                        ? null
                        : () => unawaited(_export(csv: false)),
                    child: const Text('Export JSON'),
                  ),
                  FilledButton.tonal(
                    key: const ValueKey('export-csv'),
                    onPressed: _busy
                        ? null
                        : () => unawaited(_export(csv: true)),
                    child: const Text('Export CSV'),
                  ),
                  OutlinedButton(
                    key: const ValueKey('import-json'),
                    onPressed: _busy ? null : () => unawaited(_importJson()),
                    child: const Text('Import JSON'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (sessions.isEmpty)
                const Text('No finished workouts yet.')
              else
                for (final session in sessions)
                  _buildSessionCard(session, unit),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSessionCard(rust.WorkoutSession session, rust.WeightUnit unit) {
    final title = _templateTitles[session.templateId] ?? session.templateId;
    final date = session.startedAt.toLocal();
    return Card(
      key: ValueKey('session-${session.id}'),
      child: ExpansionTile(
        title: Text(
          '$title · ${_fmtDate(date)}',
          key: ValueKey('session-title-${session.id}'),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Tonnage: ${formatWeight(session.totalVolumeLbs, unit)}'),
            if (session.perceivedFatigue != null)
              Text('Fatigue: ${session.perceivedFatigue}/5'),
            if (session.notes != null && session.notes!.isNotEmpty)
              Text(session.notes!),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (session.isDeload)
              const Chip(
                label: Text('Deload'),
                visualDensity: VisualDensity.compact,
              ),
            if (session.isDeload) const SizedBox(width: 4),
            if (session.isExpress)
              const Chip(
                label: Text('Express'),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        children: [
          FutureBuilder<_ExpandedSession>(
            future: _expandedFor(session),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError || snapshot.data == null) {
                return ListTile(
                  title: Text('Could not load sets: ${snapshot.error}'),
                );
              }
              return _buildDetail(snapshot.data!, unit);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDetail(_ExpandedSession expanded, rust.WeightUnit unit) {
    final groups = groupSetsByExercise(expanded.detail);
    if (groups.isEmpty) {
      return const ListTile(title: Text('No sets logged.'));
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final group in groups) ...[
            const SizedBox(height: 8),
            Text(
              _exerciseLabel(group),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            for (final set in group.sets)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _setLine(
                        set,
                        unit,
                        _exercisesById[group.exerciseId]?.loadType,
                      ),
                      key: ValueKey('history-set-${set.id}'),
                    ),
                  ),
                  if (setIsPR(set, expanded.priorBest))
                    Chip(
                      key: ValueKey('pr-${set.id}'),
                      label: const Text('PR'),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
          ],
        ],
      ),
    );
  }

  String _exerciseLabel(SessionExerciseGroup group) {
    final name = _exerciseNames[group.exerciseId] ?? group.exerciseId;
    final swapped = group.swappedFromId;
    if (swapped == null || swapped == group.exerciseId) return name;
    final fromName = _exerciseNames[swapped] ?? swapped;
    return '$name (swapped from $fromName)';
  }

  String _fmtLoad(double weightLbs, rust.WeightUnit unit) =>
      weightLbs == 0 ? 'BW' : formatWeight(weightLbs, unit);

  String _formatSegments(List<rust.RepSegment> segments, rust.WeightUnit unit) {
    final buf = StringBuffer(
      '${_fmtLoad(segments.first.weightLbs, unit)} × ${segments.first.reps}',
    );
    for (var i = 1; i < segments.length; i++) {
      final prev = segments[i - 1];
      final curr = segments[i];
      final breakNote = prev.breakAfterSec != null
          ? ' (${prev.breakAfterSec}s break)'
          : '';
      if ((curr.weightLbs - prev.weightLbs).abs() < 1e-6) {
        buf.write(' + ${curr.reps}$breakNote');
      } else {
        buf.write(
          '$breakNote → ${_fmtLoad(curr.weightLbs, unit)} × ${curr.reps}',
        );
      }
    }
    return buf.toString();
  }

  String _setLine(
    rust.LoggedSet set,
    rust.WeightUnit unit,
    rust.LoadType? loadType,
  ) {
    final isWarmup = set.isWarmup || set.setType == rust.SetType.warmup;
    final prefix = isWarmup
        ? 'Warm-up: '
        : (set.setType == rust.SetType.dropSet ? 'Drop: ' : '');
    if (loadType == rust.LoadType.isometricSeconds) {
      return '$prefix${set.reps}s (RIR ${set.rir})';
    }
    if (set.repSegments.length > 1) {
      final body = _formatSegments(set.repSegments, unit);
      return isWarmup ? '$prefix$body' : '$prefix$body (RIR ${set.rir})';
    }
    final load = _fmtLoad(set.weightLbs, unit);
    return isWarmup
        ? '$prefix$load × ${set.reps}'
        : '$prefix$load × ${set.reps} (RIR ${set.rir})';
  }
}
