// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/regimen.dart';
import '../../core/tracker_dates.dart';
import '../../providers/clock.dart';
import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;
import '../../widgets/equipment_badges.dart';
import '../../widgets/muscle_body_svg.dart';
import '../tracker/checkin_sheet.dart';
import 'workout_picker_sheet.dart';

/// Approximate session duration in minutes: 10 min overhead
/// (5 min warm-up + 5 min cooldown, SPEC §3.1) plus, per exercise,
/// `suggestedSets * (restSeconds + 35s)` of set/rest/re-rack time.
/// This is a dashboard estimate only — the bridge has no duration
/// field. Empty entry lists fall back to the standard ~40 min.
int estimateDurationMinutes(List<rust.TodayExerciseEntry> entries) {
  if (entries.isEmpty) return 40;
  var seconds = 10 * 60;
  for (final entry in entries) {
    final sets = entry.recommendation.suggestedSets > 0
        ? entry.recommendation.suggestedSets
        : entry.planned.targetSets;
    seconds += sets * (entry.planned.restSeconds + 35);
  }
  return (seconds / 60).round();
}

/// Raw mesocycle week number: weeks since the earliest session
/// (`diffDays ~/ 7 + 1`, 1 when there is no history).
///
/// Approximation (documented): the bridge stores a caller-supplied
/// `week_number` and its deload check uses `week % frequency`, so
/// the *raw* value is stored on new sessions; the dashboard badge
/// displays it modulo the deload frequency (see [mesocycleDisplayWeek]).
int rawMesocycleWeek(List<rust.WorkoutSession> sessions, DateTime now) {
  if (sessions.isEmpty) return 1;
  var earliest = sessions.first.startedAt;
  for (final session in sessions) {
    if (session.startedAt.isBefore(earliest)) earliest = session.startedAt;
  }
  final days = now.difference(earliest).inDays;
  if (days < 0) return 1;
  return days ~/ 7 + 1;
}

/// Mesocycle week shown on the dashboard: [rawMesocycleWeek] folded
/// into `1..frequency` (`Week 2 of 6`).
int mesocycleDisplayWeek(int rawWeek, int deloadFrequencyWeeks) {
  final frequency = deloadFrequencyWeeks > 0 ? deloadFrequencyWeeks : 6;
  return ((rawWeek - 1) % frequency) + 1;
}

DateTime _dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

final _trainingWeekStateProvider = FutureProvider<rust.TrainingWeekState>((
  ref,
) {
  ref.watch(sessionsProvider);
  ref.watch(settingsProvider);
  return ref.watch(ironDialRepositoryProvider).trainingWeekState();
});

/// Today dashboard (SPEC §6 screen 1): hero split card, muscle
/// heatmap, weekly consistency strip, warm-up checklist.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  /// Local Express override; null = follow `settings.expressModeDefault`.
  /// Toggling re-fetches [todaysRecommendationExpressProvider] with the
  /// override instead of writing settings.
  bool? _expressOverride;

  /// Whether [_expressOverride] was set by the readiness Apply-trim
  /// button (rather than the manual Express toggle). An Apply-set
  /// override is dropped when the one-shot apply is cleared/consumed
  /// (check-in save, settings save, history import, workout start);
  /// a manual toggle is never touched by apply clearing.
  bool _expressFromApply = false;

  /// One-session template picked from the Change workout sheet; null
  /// follows the next-up template from `todaysRecommendation`. Never
  /// persisted: Reset, choosing next-up, starting, or a stale/invalid
  /// selection clears it.
  String? _selectedTemplateId;

  Future<void> _startWorkout(
    rust.TodayWorkout today,
    bool express,
    DateTime now,
  ) async {
    final repository = ref.read(ironDialRepositoryProvider);
    final weekState = await repository.trainingWeekState();
    // Manual deload override from Settings ("Start Deload Week"):
    // the queued flag was already forwarded as `forceDeload` into
    // the recommendation fetch above (real deload entries), and is
    // recorded on the session row + passed to the player here.
    // A queued readiness apply (Task 6) joins it: `trim` forwards
    // `volumeTrim` (the preview family key carries it, so preview
    // and session match), `deload` forces deload like the manual
    // flag. Both are one-shot and cleared after session creation.
    final readinessApply = ref.read(readinessApplyProvider);
    final effectiveDeload =
        today.isDeloadSuggested ||
        ref.read(manualDeloadProvider) ||
        readinessApply == ReadinessApply.deload;
    final effectiveTrim = readinessApply == ReadinessApply.trim;
    final sessionId = 'session-${now.microsecondsSinceEpoch}';
    final session = rust.WorkoutSession(
      id: sessionId,
      templateId: today.template.id,
      startedAt: now.toUtc(),
      weekNumber: weekState.currentWeek,
      isDeload: effectiveDeload,
      isExpress: express,
      totalVolumeLbs: 0,
    );
    try {
      await repository.createSession(session);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start workout: $error')),
      );
      return;
    }
    // One-shot: consumed by this session start.
    ref.read(manualDeloadProvider.notifier).state = false;
    ref.read(readinessApplyProvider.notifier).state = null;
    if (!mounted) return;
    if (_selectedTemplateId != null) {
      setState(() => _selectedTemplateId = null);
    }
    await context.push(
      '/workout/$sessionId'
      '?templateId=${Uri.encodeComponent(today.template.id)}'
      '&express=$express'
      '&deload=$effectiveDeload'
      '&trim=$effectiveTrim',
    );
    if (!mounted) return;
    // The workout may have been finished or discarded: refresh every
    // dashboard-facing provider (the family invalidate covers all
    // express instances) so hero/muscle/streak data never go stale.
    // Readiness inputs change on session finish too (recent fatigue
    // / ACWR / streak), so refresh the tracker providers as well.
    ref.invalidate(todaysRecommendationExpressProvider);
    ref.invalidate(recoveryMapProvider);
    ref.invalidate(weeklyMuscleSetsProvider);
    ref.invalidate(sessionsProvider);
    ref.invalidate(readinessTodayProvider);
    ref.invalidate(readinessForDateProvider);
    ref.invalidate(recentCheckinsProvider);
    ref.invalidate(streakProvider);
    ref.invalidate(bodyweightTrendProvider);
  }

  void _openCheckinSheet() => showCheckinSheet(context);

  void _resetSelection() {
    setState(() => _selectedTemplateId = null);
  }

  Future<void> _openWorkoutPicker({
    required List<rust.WorkoutTemplate> rotationTemplates,
    required List<rust.WorkoutTemplate> extraTemplates,
    required List<rust.ExerciseDefinition> exercises,
    required List<rust.WorkoutSession> sessions,
    required Map<rust.MuscleGroup, rust.RecoveryZone> zones,
    required String nextUpId,
    required String? selectedTemplateId,
  }) async {
    final picked = await showWorkoutPickerSheet(
      context,
      rotationTemplates: rotationTemplates,
      extraTemplates: extraTemplates,
      exercises: exercises,
      sessions: sessions,
      zones: zones,
      nextUpId: nextUpId,
      selectedTemplateId: selectedTemplateId,
    );
    if (!mounted || picked == null) return;
    setState(() {
      // Picking the next-up day is the default: clear the override.
      _selectedTemplateId = picked == nextUpId ? null : picked;
    });
  }

  void _showMuscleSheet(
    rust.MuscleGroup group,
    Map<rust.MuscleGroup, rust.RecoveryZone> zones,
    Map<rust.MuscleGroup, double> weeklySets,
  ) {
    final zone = zones[group] ?? rust.RecoveryZone.ready;
    // The bridge exposes only the zone, not a last-trained timestamp,
    // so the elapsed-time line is the zone's SPEC §5.3 range.
    final elapsed = switch (zone) {
      rust.RecoveryZone.fatigued => '<24h since trained',
      rust.RecoveryZone.recovering => '24-48h since trained',
      rust.RecoveryZone.ready => '>=48h ago or untrained',
    };
    final weekly = weeklySets[group] ?? 0;
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              muscleGroupLabel(group),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text('Zone: ${recoveryZoneLabel(zone)}'),
            Text('Approx. time: $elapsed'),
            Text(
              'Weekly sets: ${weekly.toStringAsFixed(1)} '
              '(rolling 7 days)',
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(settingsProvider);
    final settings = settingsAsync.valueOrNull;
    // A queued manual deload forces deload progression in the fetch
    // (consumed + cleared in _startWorkout once the session exists).
    final forceDeload = ref.watch(manualDeloadProvider);
    final readinessApply = ref.watch(readinessApplyProvider);
    // Drop an Apply-set express override when the one-shot apply is
    // cleared/consumed (check-in/settings/import/start): the band it
    // answered may no longer hold. Manual toggle choices are exempt
    // (they reset [_expressFromApply]).
    ref.listen<ReadinessApply?>(readinessApplyProvider, (previous, next) {
      if (next == null && previous != null && _expressFromApply) {
        setState(() {
          _expressOverride = null;
          _expressFromApply = false;
        });
      }
    });
    // Same rule derived in build, so a clear that lands while this
    // branch is offstage still drops the stale override on return.
    final express =
        (_expressFromApply && readinessApply == null
            ? null
            : _expressOverride) ??
        settings?.expressModeDefault ??
        false;
    final fetchForceDeload =
        forceDeload || readinessApply == ReadinessApply.deload;
    final volumeTrim = readinessApply == ReadinessApply.trim;
    final templatesAsync = ref.watch(templatesProvider);
    final templates =
        templatesAsync.valueOrNull ?? const <rust.WorkoutTemplate>[];
    final exercises =
        ref.watch(exercisesProvider).valueOrNull ??
        const <rust.ExerciseDefinition>[];
    final rotationTemplates = settings == null
        ? const <rust.WorkoutTemplate>[]
        : orderedRotationTemplates(
            templates: templates,
            splitMode: settings.splitMode,
            rotationOrder: settings.rotationOrder,
          );
    final extraTemplates = visibleExtraTemplates(
      templates: templates,
      includeLowerBodyDay: settings?.includeLowerBodyDay ?? false,
    );
    // Stale selections (e.g. the split or lower-body toggle changed
    // while the dashboard was offstage) fall back to next-up instead
    // of surfacing a stale template error.
    var selectedTemplateId = _selectedTemplateId;
    if (selectedTemplateId != null &&
        templatesAsync.hasValue &&
        settings != null) {
      final valid =
          rotationTemplates.any(
            (template) => template.id == selectedTemplateId,
          ) ||
          extraTemplates.any((template) => template.id == selectedTemplateId);
      if (!valid) {
        final stale = selectedTemplateId;
        selectedTemplateId = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _selectedTemplateId == stale) {
            setState(() => _selectedTemplateId = null);
          }
        });
      }
    }
    final todayAsync = ref.watch(
      todaysRecommendationExpressProvider((
        express,
        fetchForceDeload,
        volumeTrim,
        selectedTemplateId,
      )),
    );
    final nextUpAsync = ref.watch(
      todaysRecommendationExpressProvider((
        express,
        fetchForceDeload,
        volumeTrim,
        null,
      )),
    );
    final sessions = ref.watch(sessionsProvider).valueOrNull ?? const [];
    // Recent check-ins feed the weekly strip so a check-in-only day
    // fills its dot exactly like it counts toward the streak.
    final checkins =
        ref.watch(recentCheckinsProvider).valueOrNull ??
        const <rust.DayCheckin>[];
    final zones =
        ref.watch(recoveryMapProvider).valueOrNull ??
        const <rust.MuscleGroup, rust.RecoveryZone>{};
    final weeklySets =
        ref.watch(weeklyMuscleSetsProvider).valueOrNull ??
        const <rust.MuscleGroup, double>{};
    // Forgiving tracker streak (training + check-ins, gap days
    // bridged) replaces the old strict session-only streak.
    final streak = ref.watch(streakProvider).valueOrNull ?? 0;

    return Scaffold(
      appBar: AppBar(title: const Text('IronDial')),
      body: settingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Settings error: $error')),
        data: (_) => todayAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) =>
              Center(child: Text('Recommendation error: $error')),
          data: (today) {
            final now = ref.watch(nowProvider)();
            final frequency = settings?.deloadFrequencyWeeks ?? 6;
            final weekState = ref.watch(_trainingWeekStateProvider).valueOrNull;
            final week = weekState != null
                ? mesocycleDisplayWeek(weekState.currentWeek, frequency)
                : mesocycleDisplayWeek(
                    rawMesocycleWeek(sessions, now),
                    frequency,
                  );
            final dayLabel = calendarDayLabel(today.template.id);
            final heroTitle = dayLabel == null
                ? today.template.title
                : '$dayLabel: ${today.template.title}';
            final nextUpTemplate =
                nextUpAsync.valueOrNull?.template ?? today.template;
            final isOverridden = selectedTemplateId != null;
            final freshnessWarning = templateFreshnessWarning(
              template: today.template,
              exercises: exercises,
              zones: zones,
            );
            final benchAngles = today.entries
                .map((e) => e.exercise.benchAngle)
                .toSet();
            final dipHeights = today.entries
                .map((e) => e.exercise.dipBarHeight)
                .toSet();
            final usesPowerbells = today.entries.any(
              (e) => e.exercise.usesPowerbells,
            );
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _ReadinessCard(
                  onApplyTrim: () {
                    ref.read(readinessApplyProvider.notifier).state =
                        ReadinessApply.trim;
                    setState(() {
                      _expressOverride = true;
                      _expressFromApply = true;
                    });
                  },
                  onApplyDeload: () {
                    ref.read(readinessApplyProvider.notifier).state =
                        ReadinessApply.deload;
                  },
                  onCheckin: _openCheckinSheet,
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          heroTitle,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 12,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '~${estimateDurationMinutes(today.entries)} min '
                              '· ${today.entries.length} exercises',
                            ),
                            if (isOverridden) ...[
                              Text(
                                'Changed for today: '
                                '${today.template.title} · ',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              TextButton(
                                key: const ValueKey('regimen-reset'),
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                  tapTargetSize: MaterialTapTargetSize.padded,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                ),
                                onPressed: _resetSelection,
                                child: const Text('Reset'),
                              ),
                            ] else
                              Text(
                                'Next up: ${nextUpTemplate.title}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                        if (freshnessWarning != null) ...[
                          const SizedBox(height: 4),
                          Row(
                            key: const ValueKey('freshness-warning'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.info_outline,
                                size: 16,
                                color: Color(0xFFF59E0B),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '${muscleGroupLabel(freshnessWarning.muscle)} '
                                  'trained '
                                  '${freshnessWarning.zone == rust.RecoveryZone.fatigued ? "<24h" : "<48h"} '
                                  'ago — ${today.template.title} may '
                                  'recover better. You can still start.',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: const Color(0xFFF59E0B),
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (today.template.isExtra) ...[
                          const SizedBox(height: 8),
                          Text(
                            lowerBodyDisclaimer,
                            key: const ValueKey('lower-body-disclaimer'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (usesPowerbells)
                              const Chip(
                                avatar: Icon(Icons.fitness_center, size: 18),
                                label: Text('PowerBells'),
                              ),
                            for (final angle in benchAngles)
                              BenchBadge(angle: angle),
                            for (final height in dipHeights)
                              DipBarBadge(height: height),
                          ],
                        ),
                        if (today.isDeloadSuggested) ...[
                          const SizedBox(height: 12),
                          Container(
                            key: const ValueKey('deload-banner'),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Text(
                              'Deload suggested — lighter dial, fewer sets '
                              'this session.',
                              style: TextStyle(color: Colors.black),
                            ),
                          ),
                        ],
                        SwitchListTile(
                          key: const ValueKey('express-toggle'),
                          dense: true,
                          title: const Text(
                            'Express 25-Min',
                            key: ValueKey('express-label'),
                          ),
                          value: express,
                          onChanged: (value) => setState(() {
                            _expressOverride = value;
                            // Manual choice supersedes Apply.
                            _expressFromApply = false;
                          }),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton(
                                key: const ValueKey('start-workout'),
                                onPressed: () =>
                                    _startWorkout(today, express, now),
                                child: const Text('Start Workout'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              key: const ValueKey('change-workout'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(48, 48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              ),
                              onPressed: () => _openWorkoutPicker(
                                rotationTemplates: rotationTemplates,
                                extraTemplates: extraTemplates,
                                exercises: exercises,
                                sessions: sessions,
                                zones: zones,
                                nextUpId: nextUpTemplate.id,
                                selectedTemplateId: selectedTemplateId,
                              ),
                              child: const Text('Change workout'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'This week',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        _WeeklyStrip(
                          sessions: sessions,
                          checkins: checkins,
                          now: now,
                        ),
                        const SizedBox(height: 8),
                        Text('Streak: $streak day(s)'),
                        Text('Week $week of $frequency'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const _WarmupChecklistCard(),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Muscle Recovery',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        MuscleBodySvg(
                          zones: zones,
                          onMuscleTap: (group) =>
                              _showMuscleSheet(group, zones, weeklySets),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Dashboard readiness card above the hero (tracker spec §UI):
/// today's score + band, the top-3 scoring contributors by penalty,
/// and — when the band is not Train — an Apply button that queues
/// the one-shot [readinessApplyProvider] consumed at Start Workout
/// (Trimmed also flips the dashboard express override on via
/// [onApplyTrim]). Without a check-in today the score is partial
/// (recent fatigue + ACWR only, per core) and labelled as an
/// estimate next to the morning check-in CTA.
class _ReadinessCard extends ConsumerWidget {
  const _ReadinessCard({
    required this.onApplyTrim,
    required this.onApplyDeload,
    required this.onCheckin,
  });

  final VoidCallback onApplyTrim;
  final VoidCallback onApplyDeload;
  final VoidCallback onCheckin;

  static const _trainColor = Color(0xFF22C55E);
  static const _trimmedColor = Color(0xFFF59E0B);
  static const _deloadColor = Color(0xFFEF4444);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final applied = ref.watch(readinessApplyProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ref
            .watch(readinessTodayProvider)
            .when(
              loading: () => const Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 12),
                  Text('Loading readiness…'),
                ],
              ),
              error: (_, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Readiness',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  const Text('Readiness unavailable'),
                  TextButton(
                    key: const ValueKey('readiness-retry'),
                    onPressed: () => ref.invalidate(readinessTodayProvider),
                    child: const Text('Retry'),
                  ),
                ],
              ),
              data: (report) => _body(context, report, applied),
            ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    rust.ReadinessReport report,
    ReadinessApply? applied,
  ) {
    final (bandLabel, bandColor) = switch (report.band) {
      rust.ReadinessBand.train => ('Train as planned', _trainColor),
      rust.ReadinessBand.trimmed => ('Train trimmed', _trimmedColor),
      rust.ReadinessBand.deload => ('Deload recommended', _deloadColor),
    };
    // Top contributors = largest penalties first (core already omits
    // zero penalties, so every listed line subtracts points).
    final contributors = [...report.contributors]
      ..sort((a, b) => b.penalty.compareTo(a.penalty));
    final jointFlagged = report.contributors.any(
      (c) => c.name == 'Joint pain' && c.penalty >= 30,
    );
    Widget contributorLines() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final contributor in contributors.take(3))
          Text(
            '${contributor.name} ${contributor.detail} (−${contributor.penalty})',
          ),
      ],
    );

    if (!report.hasCheckin) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'No check-in today',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text('${report.score} · estimated — no check-in yet'),
          if (contributors.isNotEmpty) ...[
            const SizedBox(height: 4),
            contributorLines(),
          ],
          const SizedBox(height: 8),
          FilledButton(
            key: const ValueKey('readiness-checkin'),
            onPressed: onCheckin,
            child: const Text('Morning check-in'),
          ),
        ],
      );
    }
    final trimmed = report.band == rust.ReadinessBand.trimmed;
    final deload = report.band == rust.ReadinessBand.deload;
    final appliedHere =
        (trimmed && applied == ReadinessApply.trim) ||
        (deload && applied == ReadinessApply.deload);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '${report.score}',
              key: const ValueKey('readiness-score'),
              style: Theme.of(context).textTheme.headlineMedium
                  ?.copyWith(color: bandColor, fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 12),
            Text(
              bandLabel,
              style: TextStyle(color: bandColor, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        if (contributors.isNotEmpty) ...[
          const SizedBox(height: 4),
          contributorLines(),
        ],
        if (jointFlagged) ...[
          const SizedBox(height: 4),
          const Text(
            'Joint pain flagged — deload recommended',
            style: TextStyle(color: _deloadColor, fontWeight: FontWeight.w600),
          ),
        ],
        if (trimmed || deload) ...[
          const SizedBox(height: 8),
          FilledButton(
            key: const ValueKey('readiness-apply'),
            onPressed: trimmed ? onApplyTrim : onApplyDeload,
            child: Text(
              trimmed ? 'Apply: Express + trim sets' : 'Apply: Deload session',
            ),
          ),
        ],
        if (appliedHere) ...[
          const SizedBox(height: 4),
          Text(
            trimmed
                ? 'Applied — next workout starts trimmed'
                : 'Applied — next workout is a deload',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class _WeeklyStrip extends StatelessWidget {
  const _WeeklyStrip({
    required this.sessions,
    required this.checkins,
    required this.now,
  });

  final List<rust.WorkoutSession> sessions;
  final List<rust.DayCheckin> checkins;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    // A day is active when a workout finished on it or a check-in was
    // logged for it, mirroring the streak's active dates.
    final activeDays = <DateTime>{
      for (final session in sessions)
        if (session.endedAt != null) _dateOnly(session.endedAt!.toLocal()),
    };
    for (final checkin in checkins) {
      final parsed = DateTime.tryParse(checkin.date);
      if (parsed != null) activeDays.add(_dateOnly(parsed));
    }
    final today = _dateOnly(now);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (var offset = 6; offset >= 0; offset--)
          Builder(
            builder: (context) {
              // Calendar arithmetic (not Duration) so DST never shifts
              // a dot onto the neighbouring day.
              final day = DateTime(today.year, today.month, today.day - offset);
              final done = activeDays.contains(day);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    key: ValueKey('week-dot-${localDateString(day)}'),
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: done ? const Color(0xFF22C55E) : Colors.grey,
                    ),
                    child: done
                        ? const Icon(Icons.check, size: 16, color: Colors.white)
                        : null,
                  ),
                  Text(
                    'SMTWTFS'[day.weekday % 7],
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _WarmupChecklistCard extends StatelessWidget {
  const _WarmupChecklistCard();

  @override
  Widget build(BuildContext context) {
    return const Card(
      child: ExpansionTile(
        title: Text('Warm-up checklist (5 min)'),
        children: [
          ListTile(title: Text('Arm circles — 30s forward / 30s backward.')),
          ListTile(
            title: Text('Scapular push-ups on Dip Bar (Low 79 cm) — 12 reps.'),
          ),
          ListTile(title: Text('Doorway / wall chest opener — 30s.')),
          ListTile(
            title: Text(
              'Ramp-up sets for exercise 1 are in the workout player.',
            ),
          ),
        ],
      ),
    );
  }
}
