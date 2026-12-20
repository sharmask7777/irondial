// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/weight_format.dart';
import '../../providers/portability.dart';
import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;
import '../portability/data_portability_actions.dart';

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

  @override
  Widget build(BuildContext context) {
    // An import (from this screen or Settings) replaces the whole DB:
    // drop the per-session futures and reload the catalog maps.
    ref.listen(importEpochProvider, (previous, next) {
      _detailFutures.clear();
      _expandedFutures.clear();
      unawaited(_loadMeta());
    });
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
              const DataPortabilityActions(),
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
