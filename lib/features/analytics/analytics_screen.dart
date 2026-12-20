// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/weight_format.dart';
import '../../providers/clock.dart';
import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;
import '../../widgets/muscle_body_svg.dart';

/// Weekly direct-set target range per muscle (SPEC §3.1: "12–16
/// direct sets/wk for Chest, Back, Shoulders; 8–12 for Biceps,
/// Triceps, Core").
///
/// ChestUpper/ChestMid/ChestLower = Chest, Lats/UpperBack = Back,
/// FrontDelts/SideDelts/RearDelts = Shoulders → 12–16.
/// Biceps/Triceps/Core → 8–12 (SPEC).
/// Forearms/Traps/Calves → 8–12 is INFERRED (SPEC is silent on these
/// groups; documented choice, Task 10 report). Glutes/Hamstrings/Quads
/// → 8–12 is also inferred; the knee-safe program intentionally does
/// not load quads through range, so under-target quads is informational
/// (shown as an on-screen note) rather than a failure.
const volumeTargets = <rust.MuscleGroup, (int, int)>{
  rust.MuscleGroup.chestUpper: (12, 16),
  rust.MuscleGroup.chestMid: (12, 16),
  rust.MuscleGroup.chestLower: (12, 16),
  rust.MuscleGroup.lats: (12, 16),
  rust.MuscleGroup.upperBack: (12, 16),
  rust.MuscleGroup.frontDelts: (12, 16),
  rust.MuscleGroup.sideDelts: (12, 16),
  rust.MuscleGroup.rearDelts: (12, 16),
  rust.MuscleGroup.biceps: (8, 12),
  rust.MuscleGroup.triceps: (8, 12),
  rust.MuscleGroup.core: (8, 12),
  rust.MuscleGroup.forearms: (8, 12),
  rust.MuscleGroup.traps: (8, 12),
  rust.MuscleGroup.calves: (8, 12),
  rust.MuscleGroup.glutes: (8, 12),
  rust.MuscleGroup.hamstrings: (8, 12),
  rust.MuscleGroup.quads: (8, 12),
};

(int, int) volumeTargetFor(rust.MuscleGroup group) =>
    volumeTargets[group] ?? (8, 12);

/// Volume classification vs the target range: below min is Under,
/// within [min, max] (inclusive) is Optimal, above max is High.
enum VolumeStatus { under, optimal, high }

VolumeStatus classifyVolume(double sets, int min, int max) {
  if (sets < min) return VolumeStatus.under;
  if (sets > max) return VolumeStatus.high;
  return VolumeStatus.optimal;
}

String volumeStatusLabel(VolumeStatus status) => switch (status) {
  VolumeStatus.under => 'Under',
  VolumeStatus.optimal => 'Optimal',
  VolumeStatus.high => 'High',
};

Color volumeStatusColor(VolumeStatus status) => switch (status) {
  VolumeStatus.under => const Color(0xFF94A3B8),
  VolumeStatus.optimal => const Color(0xFF22C55E),
  VolumeStatus.high => const Color(0xFFF59E0B),
};

/// One point on the 1RM ladder: best estimated 1RM (Epley, lbs) of
/// an exercise in one finished session.
class LadderPoint {
  const LadderPoint({
    required this.sessionId,
    required this.date,
    required this.epleyLbs,
    required this.isNotchUnlock,
  });

  final String sessionId;
  final DateTime date;
  final double epleyLbs;

  /// True when this session's max working weight for the exercise
  /// strictly exceeds every prior session's max working weight — a
  /// new heaviest PowerBell notch was unlocked (SPEC §6.3 ladder
  /// annotation). This is about the WEIGHT, not estimated 1RM: a
  /// reps-only Epley improvement at the same weight does not count,
  /// and a heavier low-rep set counts even if its Epley is lower.
  /// The first point is never annotated — nothing to exceed.
  final bool isNotchUnlock;
}

/// Build ladder points for [exerciseId] from session details sorted
/// chronologically (oldest first). Pure/testable.
///
/// Per session: max Epley over that session's working (non-warmup)
/// sets with `exerciseId == [exerciseId]` and weight > 0 / reps > 0.
/// Epley duplicates core `estimate_1rm` in Dart (see
/// [estimate1RmLbs]) because the bridge exposes only the overall
/// best, which the screen ALSO shows as the headline stat.
List<LadderPoint> ladderPointsFor(
  String exerciseId,
  List<rust.SessionDetail> chronologicalDetails,
) {
  final points = <LadderPoint>[];
  double? bestWeightSoFar;
  for (final detail in chronologicalDetails) {
    double? sessionBestEpley;
    double? sessionMaxWeight;
    for (final set in detail.sets) {
      if (set.exerciseId != exerciseId || set.isWarmup) continue;
      if (set.weightLbs <= 0 || set.reps <= 0) continue;
      final value = estimate1RmLbs(set.weightLbs, set.reps);
      if (sessionBestEpley == null || value > sessionBestEpley) {
        sessionBestEpley = value;
      }
      if (sessionMaxWeight == null || set.weightLbs > sessionMaxWeight) {
        sessionMaxWeight = set.weightLbs;
      }
    }
    if (sessionBestEpley == null || sessionMaxWeight == null) continue;
    final isNotchUnlock =
        bestWeightSoFar != null && sessionMaxWeight > bestWeightSoFar;
    points.add(
      LadderPoint(
        sessionId: detail.session.id,
        date: detail.session.startedAt.toLocal(),
        epleyLbs: sessionBestEpley,
        isNotchUnlock: isNotchUnlock,
      ),
    );
    if (bestWeightSoFar == null || sessionMaxWeight > bestWeightSoFar) {
      bestWeightSoFar = sessionMaxWeight;
    }
  }
  return points;
}

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _dayKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String _fmtDate(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Visual Analytics (SPEC §6 screen 3): weekly volume bars, PowerBell
/// 1RM ladder chart, monthly consistency heatmap.
class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  List<rust.ExerciseDefinition> _dumbbellExercises = const [];
  Map<String, String> _templateTitles = const {};
  String? _exerciseId;
  List<LadderPoint> _points = const [];
  double? _bridgeBest;
  bool _ladderLoading = true;
  late DateTime _month;
  DateTime? _selectedDay;

  @override
  void initState() {
    super.initState();
    final now = ref.read(nowProvider)();
    _month = DateTime(now.year, now.month);
    unawaited(_loadMeta());
  }

  Future<void> _loadMeta() async {
    final repository = ref.read(ironDialRepositoryProvider);
    try {
      final exercises = await repository.listExercises();
      final templates = await repository.listTemplates();
      if (!mounted) return;
      final dumbbell = exercises
          .where(
            (e) =>
                e.loadType == rust.LoadType.dumbbellPerHand ||
                e.loadType == rust.LoadType.singleDumbbell,
          )
          .toList();
      setState(() {
        _dumbbellExercises = dumbbell;
        _templateTitles = {for (final t in templates) t.id: t.title};
        _exerciseId ??= dumbbell.isEmpty ? null : dumbbell.first.id;
      });
      await _loadLadder();
    } catch (_) {
      if (mounted) setState(() => _ladderLoading = false);
    }
  }

  Future<void> _loadLadder() async {
    final exerciseId = _exerciseId;
    if (exerciseId == null) {
      if (mounted) setState(() => _ladderLoading = false);
      return;
    }
    setState(() => _ladderLoading = true);
    final repository = ref.read(ironDialRepositoryProvider);
    try {
      final finished =
          (await repository.listSessions())
              .where((s) => s.endedAt != null)
              .toList()
            ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
      final details = <rust.SessionDetail>[];
      for (final session in finished) {
        try {
          details.add(await repository.loadSession(session.id));
        } catch (_) {
          // Skip unreadable rows.
        }
      }
      double? bridgeBest;
      try {
        bridgeBest = await repository.best1RmForExercise(exerciseId);
      } catch (_) {
        bridgeBest = null;
      }
      if (!mounted) return;
      setState(() {
        _points = ladderPointsFor(exerciseId, details);
        _bridgeBest = bridgeBest;
        _ladderLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _ladderLoading = false);
    }
  }

  void _shiftMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _selectedDay = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final unit =
        ref.watch(settingsProvider).valueOrNull?.unit ?? rust.WeightUnit.lbs;
    final weeklyAsync = ref.watch(weeklyMuscleSetsProvider);
    final sessions = ref.watch(sessionsProvider).valueOrNull ?? const [];

    return Scaffold(
      appBar: AppBar(title: const Text('Analytics')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: weeklyAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Text('Volume error: $error'),
                data: (weekly) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Weekly muscle volume',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Note: the knee-safe program intentionally does not '
                      'load quads through range, so under-target quads is '
                      'informational.',
                      key: ValueKey('quads-knee-safe-note'),
                      style: TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    for (final group in rust.MuscleGroup.values)
                      _VolumeRow(
                        key: ValueKey('volume-${group.name}'),
                        group: group,
                        sets: weekly[group] ?? 0,
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _buildLadderCard(context, unit),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _buildHeatmapCard(context, sessions),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLadderCard(BuildContext context, rust.WeightUnit unit) {
    rust.ExerciseDefinition? selected;
    for (final exercise in _dumbbellExercises) {
      if (exercise.id == _exerciseId) selected = exercise;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'PowerBell 1RM ladder',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        const Text(
          'Dumbbell exercises only — bodyweight and isometric holds '
          'are excluded.',
          style: TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 8),
        if (_dumbbellExercises.isNotEmpty)
          DropdownButton<String>(
            key: const ValueKey('ladder-exercise-dropdown'),
            value: _exerciseId,
            isExpanded: true,
            items: [
              for (final exercise in _dumbbellExercises)
                DropdownMenuItem(
                  value: exercise.id,
                  child: Text(exercise.name),
                ),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() => _exerciseId = value);
              unawaited(_loadLadder());
            },
          ),
        if (selected != null) ...[
          const SizedBox(height: 8),
          Text(
            _bridgeBest == null
                ? 'Bridge best 1RM: —'
                : 'Bridge best 1RM: ${formatWeight(_bridgeBest!, unit)}',
            key: const ValueKey('ladder-bridge-best'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          if (_ladderLoading)
            const Center(child: CircularProgressIndicator())
          else if (_points.isEmpty)
            const Text(
              'No finished sessions with this exercise yet.',
              key: ValueKey('ladder-empty'),
            )
          else ...[
            SizedBox(height: 220, child: _buildLadderChart(context, unit)),
            const SizedBox(height: 4),
            const Text(
              'Amber dots mark a new heaviest notch (max working '
              'weight above every previous session).',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildLadderChart(BuildContext context, rust.WeightUnit unit) {
    final primary = Theme.of(context).colorScheme.primary;
    const notchColor = Color(0xFFF59E0B);
    double display(double lbs) =>
        unit == rust.WeightUnit.kg ? kgValue(lbs) : lbs;
    final spots = [
      for (var i = 0; i < _points.length; i++)
        FlSpot(i.toDouble(), display(_points[i].epleyLbs)),
    ];
    final values = spots.map((s) => s.y).toList();
    final minY = values.reduce((a, b) => a < b ? a : b);
    final maxY = values.reduce((a, b) => a > b ? a : b);
    final pad = ((maxY - minY) * 0.15).clamp(1.0, double.infinity);
    return LineChart(
      LineChartData(
        minY: (minY - pad).clamp(0, double.infinity),
        maxY: maxY + pad,
        gridData: const FlGridData(show: true, drawVerticalLine: false),
        borderData: FlBorderData(
          show: true,
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: AxisTitles(
            axisNameWidget: Text(unit == rust.WeightUnit.kg ? 'kg' : 'lb'),
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 44,
              // `value` is already in display units.
              getTitlesWidget: (value, meta) => Text(
                _trimNumber(value),
                style: const TextStyle(fontSize: 10),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              getTitlesWidget: (value, meta) {
                final index = value.round();
                if (index < 0 || index >= _points.length) {
                  return const SizedBox.shrink();
                }
                if (index != 0 && index != _points.length - 1) {
                  return const SizedBox.shrink();
                }
                final date = _points[index].date;
                return Text(
                  '${date.month}/${date.day}',
                  style: const TextStyle(fontSize: 10),
                );
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (touchedSpots) => [
              for (final spot in touchedSpots)
                LineTooltipItem(
                  '${_fmtDate(_points[spot.spotIndex].date)}\n'
                  '${formatWeight(_points[spot.spotIndex].epleyLbs, unit)}'
                  '${_points[spot.spotIndex].isNotchUnlock ? ' · New notch' : ''}',
                  const TextStyle(color: Colors.white),
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: false,
            barWidth: 3,
            color: primary,
            belowBarData: BarAreaData(
              show: true,
              color: primary.withValues(alpha: 0.15),
            ),
            dotData: FlDotData(
              getDotPainter: (spot, percent, barData, index) =>
                  FlDotCirclePainter(
                    radius: _points[index].isNotchUnlock ? 5 : 3.5,
                    color: _points[index].isNotchUnlock ? notchColor : primary,
                    strokeWidth: 0,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeatmapCard(
    BuildContext context,
    List<rust.WorkoutSession> sessions,
  ) {
    // Finished sessions grouped by local day (endedAt date, matching
    // the dashboard consistency strip).
    final byDay = <String, List<rust.WorkoutSession>>{};
    for (final session in sessions) {
      if (session.endedAt == null) continue;
      final day = _dayKey(session.endedAt!.toLocal());
      byDay.putIfAbsent(day, () => []).add(session);
    }
    final firstOfMonth = DateTime(_month.year, _month.month);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final leadingBlanks = firstOfMonth.weekday - 1; // Monday-start grid.
    final cellCount = leadingBlanks + daysInMonth;
    final today = ref.watch(nowProvider)();

    String detailText() {
      final selected = _selectedDay;
      if (selected == null) return 'Tap a day to see its sessions.';
      final daySessions = byDay[_dayKey(selected)] ?? const [];
      final label = _fmtDate(selected);
      if (daySessions.isEmpty) return '$label: no sessions.';
      final titles = daySessions
          .map((s) => _templateTitles[s.templateId] ?? s.templateId)
          .join(', ');
      return '$label: ${daySessions.length} session(s) — $titles';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Consistency', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton(
              key: const ValueKey('heatmap-prev-month'),
              icon: const Icon(Icons.chevron_left),
              tooltip: 'Previous month',
              onPressed: () => _shiftMonth(-1),
            ),
            Expanded(
              child: Text(
                '${_monthNames[_month.month - 1]} ${_month.year}',
                key: const ValueKey('heatmap-month-label'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              key: const ValueKey('heatmap-next-month'),
              icon: const Icon(Icons.chevron_right),
              tooltip: 'Next month',
              onPressed: () => _shiftMonth(1),
            ),
          ],
        ),
        Row(
          children: [
            for (final label in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
              Expanded(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 2,
            crossAxisSpacing: 2,
          ),
          itemCount: cellCount,
          itemBuilder: (context, index) {
            if (index < leadingBlanks) return const SizedBox.shrink();
            final dayNumber = index - leadingBlanks + 1;
            final date = DateTime(_month.year, _month.month, dayNumber);
            final hasSession = byDay.containsKey(_dayKey(date));
            final isToday =
                date.year == today.year &&
                date.month == today.month &&
                date.day == today.day;
            final isSelected =
                _selectedDay != null &&
                date.year == _selectedDay!.year &&
                date.month == _selectedDay!.month &&
                date.day == _selectedDay!.day;
            return InkWell(
              key: ValueKey('heatmap-day-${_dayKey(date)}'),
              onTap: () => setState(() => _selectedDay = date),
              child: Container(
                decoration: BoxDecoration(
                  color: hasSession
                      ? Theme.of(context).colorScheme.primary
                      : const Color(0xFF1E2837),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isSelected
                        ? Colors.white
                        : isToday
                        ? Theme.of(context).colorScheme.primary
                        : Colors.transparent,
                    width: isSelected ? 2 : 1,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  '$dayNumber',
                  style: TextStyle(
                    fontSize: 12,
                    color: hasSession ? Colors.black : Colors.white70,
                    fontWeight: isToday ? FontWeight.bold : null,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Text(detailText(), key: const ValueKey('heatmap-detail')),
      ],
    );
  }
}

String _trimNumber(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(1);
}

class _VolumeRow extends StatelessWidget {
  const _VolumeRow({required this.group, required this.sets, super.key});

  final rust.MuscleGroup group;
  final double sets;

  @override
  Widget build(BuildContext context) {
    final (min, max) = volumeTargetFor(group);
    final status = classifyVolume(sets, min, max);
    final statusColor = volumeStatusColor(status);
    final fraction = max > 0 ? (sets / max).clamp(0.0, 1.0) : 0.0;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(muscleGroupLabel(group))),
              Text(
                '${_trimNumber(sets)} / $min–$max',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(width: 8),
              Chip(
                label: Text(
                  volumeStatusLabel(status),
                  style: TextStyle(fontSize: 11, color: statusColor),
                ),
                backgroundColor: Colors.transparent,
                side: BorderSide(color: statusColor),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 8,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final bandLeft = max > 0
                    ? (min / max).clamp(0.0, 1.0) * width
                    : 0.0;
                final bandWidth = max > 0
                    ? ((max - min) / max).clamp(0.0, 1.0) * width
                    : 0.0;
                return Stack(
                  children: [
                    // Full-width track.
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    // Target band: min..max mapped onto the width.
                    Positioned(
                      left: bandLeft,
                      width: bandWidth,
                      top: 0,
                      bottom: 0,
                      child: DecoratedBox(
                        key: ValueKey('volume-band-${group.name}'),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    // Actual sets.
                    Positioned(
                      left: 0,
                      width: fraction * width,
                      top: 0,
                      bottom: 0,
                      child: DecoratedBox(
                        key: ValueKey('volume-fill-${group.name}'),
                        decoration: BoxDecoration(
                          color: statusColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
