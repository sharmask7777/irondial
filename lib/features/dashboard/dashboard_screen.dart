// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;
import '../../widgets/equipment_badges.dart';
import '../../widgets/muscle_body_svg.dart';

/// Calendar day label for a template id (SPEC §3.3).
///
/// `push_a` is Day 1 and `pull_a` Day 2, but `push_b` is **Day 4**
/// and `pull_b` **Day 5** — the sequential `dayOrder` (3/4) must NOT
/// be rendered as the day number for those templates. The 3-day
/// split ids map to Days 1/2/3. Unknown ids fall back to the title.
String? calendarDayLabel(String templateId) => switch (templateId) {
  'push_a' || 'push_a_3day' => 'Day 1',
  'pull_a' || 'pull_a_3day' => 'Day 2',
  'full_upper_core' => 'Day 3',
  'push_b' => 'Day 4',
  'pull_b' => 'Day 5',
  _ => null,
};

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

/// Consecutive completed-session days ending today (or yesterday,
/// so a streak is not lost before today's workout is logged).
int streakDays(List<rust.WorkoutSession> sessions, DateTime now) {
  final days = {
    for (final session in sessions)
      if (session.endedAt != null) _dateOnly(session.endedAt!.toLocal()),
  };
  var cursor = _dateOnly(now);
  if (!days.contains(cursor)) {
    cursor = cursor.subtract(const Duration(days: 1));
    if (!days.contains(cursor)) return 0;
  }
  var streak = 0;
  while (days.contains(cursor)) {
    streak++;
    cursor = cursor.subtract(const Duration(days: 1));
  }
  return streak;
}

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

  Future<void> _startWorkout(
    rust.TodayWorkout today,
    bool express,
    DateTime now,
  ) async {
    final repository = ref.read(ironDialRepositoryProvider);
    final sessions = ref.read(sessionsProvider).valueOrNull ?? const [];
    // Manual deload override from Settings ("Start Deload Week"):
    // the queued flag was already forwarded as `forceDeload` into
    // the recommendation fetch above (real deload entries), and is
    // recorded on the session row + passed to the player here.
    final effectiveDeload =
        today.isDeloadSuggested || ref.read(manualDeloadProvider);
    final sessionId = 'session-${now.microsecondsSinceEpoch}';
    final session = rust.WorkoutSession(
      id: sessionId,
      templateId: today.template.id,
      startedAt: now.toUtc(),
      weekNumber: rawMesocycleWeek(sessions, now),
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
    if (!mounted) return;
    await context.push(
      '/workout/$sessionId'
      '?templateId=${Uri.encodeComponent(today.template.id)}'
      '&express=$express'
      '&deload=$effectiveDeload',
    );
    if (!mounted) return;
    // The workout may have been finished or discarded: refresh every
    // dashboard-facing provider (the family invalidate covers all
    // express instances) so hero/muscle/streak data never go stale.
    ref.invalidate(todaysRecommendationExpressProvider);
    ref.invalidate(recoveryMapProvider);
    ref.invalidate(weeklyMuscleSetsProvider);
    ref.invalidate(sessionsProvider);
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
    final express = _expressOverride ?? settings?.expressModeDefault ?? false;
    // A queued manual deload forces deload progression in the fetch
    // (consumed + cleared in _startWorkout once the session exists).
    final forceDeload = ref.watch(manualDeloadProvider);
    final todayAsync = ref.watch(
      todaysRecommendationExpressProvider((express, forceDeload)),
    );
    final sessions = ref.watch(sessionsProvider).valueOrNull ?? const [];
    final zones =
        ref.watch(recoveryMapProvider).valueOrNull ??
        const <rust.MuscleGroup, rust.RecoveryZone>{};
    final weeklySets =
        ref.watch(weeklyMuscleSetsProvider).valueOrNull ??
        const <rust.MuscleGroup, double>{};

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
            final now = DateTime.now();
            final frequency = settings?.deloadFrequencyWeeks ?? 6;
            final week = mesocycleDisplayWeek(
              rawMesocycleWeek(sessions, now),
              frequency,
            );
            final dayLabel = calendarDayLabel(today.template.id);
            final heroTitle = dayLabel == null
                ? today.template.title
                : '$dayLabel: ${today.template.title}';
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
                        Text(
                          '~${estimateDurationMinutes(today.entries)} min '
                          '· ${today.entries.length} exercises',
                        ),
                        const SizedBox(height: 8),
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
                          title: const Text(
                            'Express 25-Min',
                            key: ValueKey('express-label'),
                          ),
                          value: express,
                          onChanged: (value) =>
                              setState(() => _expressOverride = value),
                        ),
                        FilledButton(
                          key: const ValueKey('start-workout'),
                          onPressed: () => _startWorkout(today, express, now),
                          child: const Text('Start Workout'),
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
                        _WeeklyStrip(sessions: sessions, now: now),
                        const SizedBox(height: 8),
                        Text('Streak: ${streakDays(sessions, now)} day(s)'),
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

class _WeeklyStrip extends StatelessWidget {
  const _WeeklyStrip({required this.sessions, required this.now});

  final List<rust.WorkoutSession> sessions;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final completedDays = {
      for (final session in sessions)
        if (session.endedAt != null) _dateOnly(session.endedAt!.toLocal()),
    };
    final today = _dateOnly(now);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (var offset = 6; offset >= 0; offset--)
          Builder(
            builder: (context) {
              final day = today.subtract(Duration(days: offset));
              final done = completedDays.contains(day);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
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
