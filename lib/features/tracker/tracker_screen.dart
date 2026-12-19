// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/tracker_dates.dart';
import '../../core/weight_format.dart';
import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;
import 'checkin_sheet.dart';

const _trainColor = Color(0xFF22C55E);
const _trimmedColor = Color(0xFFF59E0B);
const _deloadColor = Color(0xFFEF4444);
const _noDataColor = Color(0xFF64748B);

/// Band label exactly as on the dashboard readiness card.
String readinessBandLabel(rust.ReadinessBand band) => switch (band) {
  rust.ReadinessBand.train => 'Train as planned',
  rust.ReadinessBand.trimmed => 'Train trimmed',
  rust.ReadinessBand.deload => 'Deload recommended',
};

/// Band colour: Train green / Trimmed amber / Deload red.
Color readinessBandColor(rust.ReadinessBand band) => switch (band) {
  rust.ReadinessBand.train => _trainColor,
  rust.ReadinessBand.trimmed => _trimmedColor,
  rust.ReadinessBand.deload => _deloadColor,
};

/// Capitalised site label (`chest` -> `Chest`).
String measurementSiteLabel(rust.MeasurementSite site) =>
    '${site.name[0].toUpperCase()}${site.name.substring(1)}';

String _fmtNum(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(1);
}

String _fmtSleep(int minutes) => '${minutes ~/ 60}h ${minutes % 60}m';

String _shortDate(String dateStr) {
  final parts = dateStr.split('-');
  if (parts.length != 3) return dateStr;
  return '${int.tryParse(parts[1]) ?? parts[1]}/${int.tryParse(parts[2]) ?? parts[2]}';
}

/// Tracker tab (fitness tracker spec §UI, 5th shell tab): forgiving
/// streak header, 28-day readiness history, bodyweight trend,
/// measurements by site and recent check-ins (tap to edit/backfill).
class TrackerScreen extends ConsumerWidget {
  const TrackerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tracker')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          _StreakHeader(),
          SizedBox(height: 12),
          _MorningCheckinButton(),
          SizedBox(height: 16),
          _ReadinessSection(),
          SizedBox(height: 16),
          _BodyweightSection(),
          SizedBox(height: 16),
          _MeasurementsSection(),
          SizedBox(height: 16),
          _RecentCheckinsSection(),
          SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

Widget _sectionLoading() => const SizedBox(
  height: 120,
  child: Center(child: CircularProgressIndicator()),
);

class _SectionError extends StatelessWidget {
  const _SectionError({
    required this.message,
    required this.retryKey,
    required this.onRetry,
  });

  final String message;
  final Key retryKey;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message),
        TextButton(
          key: retryKey,
          onPressed: onRetry,
          child: const Text('Retry'),
        ),
      ],
    );
  }
}

/// Forgiving streak header: active days only (finished workouts +
/// check-ins; single gap days bridged by the Rust streak rule).
class _StreakHeader extends ConsumerWidget {
  const _StreakHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ref
            .watch(streakProvider)
            .when(
              loading: _sectionLoading,
              error: (_, _) => _SectionError(
                message: 'Streak unavailable',
                retryKey: const ValueKey('tracker-streak-retry'),
                onRetry: () => ref.invalidate(streakProvider),
              ),
              data: (streak) => Row(
                children: [
                  const Icon(
                    Icons.local_fire_department,
                    size: 40,
                    color: _trimmedColor,
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$streak',
                        key: const ValueKey('tracker-streak-value'),
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const Text('training + check-ins'),
                      Text(
                        'Rest days are bridged — only active days count',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ],
              ),
            ),
      ),
    );
  }
}

/// Prominent morning check-in button: "Morning check-in" when today
/// has no entry yet, "Edit today's check-in" when it does.
class _MorningCheckinButton extends ConsumerWidget {
  const _MorningCheckinButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final todayStr = localDateString(DateTime.now());
    final recent = ref.watch(recentCheckinsProvider).valueOrNull ?? const [];
    rust.DayCheckin? todayCheckin;
    for (final checkin in recent) {
      if (checkin.date == todayStr) todayCheckin = checkin;
    }
    final hasToday = todayCheckin != null;
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        key: const ValueKey('tracker-checkin'),
        onPressed: () =>
            showCheckinSheet(context, existing: todayCheckin, date: todayStr),
        child: Text(hasToday ? "Edit today's check-in" : 'Morning check-in'),
      ),
    );
  }
}

/// 28-day readiness history bars. Historic days watch
/// [readinessForDateProvider] (end-of-day `as_of`, so later sessions
/// never rewrite a past score); today watches
/// [readinessTodayProvider] (now `as_of`) — the same source as the
/// dashboard card, refreshed by the same invalidations, instead of
/// a second end-of-day cache for the same day. A day counts as
/// data-bearing when it has a check-in or a finished workout,
/// otherwise it renders as a grey stub. Tapping a bar opens that
/// day's contributor detail.
class _ReadinessSection extends ConsumerWidget {
  const _ReadinessSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final dates = [
      for (var i = 27; i >= 0; i--)
        localDateString(DateTime(now.year, now.month, now.day - i)),
    ];
    final todayStr = dates.last;
    final reports = [
      for (final date in dates)
        date == todayStr
            ? ref.watch(readinessTodayProvider)
            : ref.watch(readinessForDateProvider(date)),
    ];
    final sessions = ref.watch(sessionsProvider).valueOrNull ?? const [];
    final activeDates = activeWorkoutDates(sessions);

    final Widget child;
    if (reports.any((r) => r.isLoading)) {
      child = _sectionLoading();
    } else if (reports.any((r) => r.hasError)) {
      child = _SectionError(
        message: 'Readiness history unavailable',
        retryKey: const ValueKey('tracker-readiness-retry'),
        onRetry: () {
          ref.invalidate(readinessForDateProvider);
          ref.invalidate(readinessTodayProvider);
        },
      );
    } else {
      final values = [for (final r in reports) r.value!];
      final hasData = [
        for (var i = 0; i < dates.length; i++)
          values[i].hasCheckin || activeDates.contains(dates[i]),
      ];
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 200,
            child: BarChart(
              BarChartData(
                minY: 0,
                maxY: 100,
                gridData: const FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: 25,
                ),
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
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 32,
                      interval: 25,
                      getTitlesWidget: (value, meta) => Text(
                        '${value.toInt()}',
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 24,
                      getTitlesWidget: (value, meta) {
                        final index = value.round();
                        if (index != 0 && index != 13 && index != 27) {
                          return const SizedBox.shrink();
                        }
                        if (index < 0 || index >= dates.length) {
                          return const SizedBox.shrink();
                        }
                        return Text(
                          _shortDate(dates[index]),
                          style: const TextStyle(fontSize: 10),
                        );
                      },
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchCallback: (event, response) {
                    if (event is! FlTapUpEvent) return;
                    final index = response?.spot?.touchedBarGroupIndex;
                    if (index == null || index < 0 || index >= dates.length) {
                      return;
                    }
                    _showReadinessDetail(
                      context,
                      dates[index],
                      values[index],
                      hasData[index],
                    );
                  },
                  touchTooltipData: BarTouchTooltipData(
                    fitInsideHorizontally: true,
                    getTooltipItem: (group, groupIndex, rod, rodIndex) {
                      final report = values[groupIndex];
                      final text = hasData[groupIndex]
                          ? '${dates[groupIndex]}\n${report.score} · '
                                '${readinessBandLabel(report.band)}'
                          : '${dates[groupIndex]}\nNo data';
                      return BarTooltipItem(
                        text,
                        const TextStyle(color: Colors.white, fontSize: 11),
                      );
                    },
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < dates.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: hasData[i] ? values[i].score.toDouble() : 1,
                          color: hasData[i]
                              ? readinessBandColor(values[i].band)
                              : _noDataColor,
                          width: 16,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Last 28 days · tap a bar for day details',
            style: TextStyle(fontSize: 12),
          ),
        ],
      );
    }
    return _SectionCard(title: 'Readiness', child: child);
  }
}

/// Bottom sheet listing one day's readiness contributors.
void _showReadinessDetail(
  BuildContext context,
  String date,
  rust.ReadinessReport report,
  bool hasData,
) {
  showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hasData
                ? '$date · ${report.score} · '
                      '${readinessBandLabel(report.band)}'
                : report.contributors.isEmpty
                ? '$date · No data'
                : '$date · No check-in or workout',
            key: const ValueKey('tracker-readiness-detail-title'),
            style: Theme.of(sheetContext).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          if (!report.hasCheckin)
            Text(
              hasData
                  ? 'Estimated — no check-in that day'
                  : 'No check-in or finished workout that day',
              style: Theme.of(sheetContext).textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          if (report.contributors.isEmpty)
            const Text('No scoring contributors that day.')
          else
            for (final contributor in report.contributors)
              Text(
                '${contributor.name} ${contributor.detail} '
                '(−${contributor.penalty})',
              ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// Bodyweight trend: 7-day average line plus raw daily dots, in the
/// display unit (lbs or kg via [formatWeight]).
class _BodyweightSection extends ConsumerWidget {
  const _BodyweightSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unit =
        ref.watch(settingsProvider).valueOrNull?.unit ?? rust.WeightUnit.lbs;
    return _SectionCard(
      title: 'Bodyweight',
      child: ref
          .watch(bodyweightTrendProvider)
          .when(
            loading: _sectionLoading,
            error: (_, _) => _SectionError(
              message: 'Bodyweight unavailable',
              retryKey: const ValueKey('tracker-bodyweight-retry'),
              onRetry: () => ref.invalidate(bodyweightTrendProvider),
            ),
            data: (points) => _body(context, unit, points),
          ),
    );
  }

  Widget _body(
    BuildContext context,
    rust.WeightUnit unit,
    List<rust.BodyweightTrendPoint> points,
  ) {
    double display(double lbs) =>
        unit == rust.WeightUnit.kg ? kgValue(lbs) : lbs;
    final avgSpots = <FlSpot>[];
    final rawSpots = <FlSpot>[];
    double? latestRawLbs;
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      if (point.avg7Lbs != null) {
        avgSpots.add(FlSpot(i.toDouble(), display(point.avg7Lbs!)));
      }
      if (point.weightLbs != null) {
        rawSpots.add(FlSpot(i.toDouble(), display(point.weightLbs!)));
        latestRawLbs = point.weightLbs;
      }
    }
    if (avgSpots.isEmpty) {
      return const Text(
        'No bodyweight logged yet',
        key: ValueKey('tracker-bodyweight-empty'),
      );
    }
    final primary = Theme.of(context).colorScheme.primary;
    final values = [
      for (final spot in [...avgSpots, ...rawSpots]) spot.y,
    ];
    final minY = values.reduce((a, b) => a < b ? a : b);
    final maxY = values.reduce((a, b) => a > b ? a : b);
    final pad = ((maxY - minY) * 0.15).clamp(1.0, double.infinity);

    String tooltipText(FlSpot spot, int barIndex) {
      final point = points[spot.x.round()];
      final lbs = barIndex == 0 ? point.avg7Lbs : point.weightLbs;
      final suffix = barIndex == 0 ? ' avg7' : '';
      return lbs == null
          ? point.date
          : '${point.date}\n${formatWeight(lbs, unit)}$suffix';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (latestRawLbs != null)
          Text(
            'Latest ${formatWeight(latestRawLbs, unit)}',
            key: const ValueKey('tracker-bodyweight-latest'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        const SizedBox(height: 8),
        SizedBox(
          height: 200,
          child: LineChart(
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
                  axisNameWidget: Text(
                    unit == rust.WeightUnit.kg ? 'kg' : 'lb',
                  ),
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 44,
                    getTitlesWidget: (value, meta) => Text(
                      _fmtNum(value),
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
                      if (index != 0 && index != points.length - 1) {
                        return const SizedBox.shrink();
                      }
                      if (index < 0 || index >= points.length) {
                        return const SizedBox.shrink();
                      }
                      return Text(
                        _shortDate(points[index].date),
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
                        tooltipText(spot, spot.barIndex),
                        const TextStyle(color: Colors.white),
                      ),
                  ],
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: avgSpots,
                  isCurved: false,
                  barWidth: 3,
                  color: primary,
                  belowBarData: BarAreaData(
                    show: true,
                    color: primary.withValues(alpha: 0.12),
                  ),
                  dotData: const FlDotData(show: false),
                ),
                LineChartBarData(
                  spots: rawSpots,
                  isCurved: false,
                  barWidth: 0,
                  color: Colors.transparent,
                  dotData: FlDotData(
                    show: true,
                    getDotPainter: (spot, percent, barData, index) =>
                        FlDotCirclePainter(
                          radius: 4,
                          color: _trimmedColor,
                          strokeWidth: 0,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Line: 7-day average · dots: daily entries',
          style: TextStyle(fontSize: 12),
        ),
      ],
    );
  }
}

/// Measurements grouped by site (latest entry per site primary),
/// with an add/edit dialog converting display units to canonical cm.
class _MeasurementsSection extends ConsumerWidget {
  const _MeasurementsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unit =
        ref.watch(settingsProvider).valueOrNull?.unit ?? rust.WeightUnit.lbs;
    final addButton = OutlinedButton(
      key: const ValueKey('tracker-add-measurement'),
      onPressed: () => unawaited(_showMeasurementDialog(context, ref)),
      child: const Text('Add measurement'),
    );
    return _SectionCard(
      title: 'Measurements',
      child: ref
          .watch(measurementsProvider)
          .when(
            loading: _sectionLoading,
            error: (_, _) => _SectionError(
              message: 'Measurements unavailable',
              retryKey: const ValueKey('tracker-measurements-retry'),
              onRetry: () => ref.invalidate(measurementsProvider),
            ),
            data: (all) {
              if (all.isEmpty) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'No measurements yet',
                      key: ValueKey('tracker-measurements-empty'),
                    ),
                    const SizedBox(height: 8),
                    addButton,
                  ],
                );
              }
              // Latest entry per site (measurements arrive date-asc).
              final latest = <rust.MeasurementSite, rust.Measurement>{};
              for (final measurement in all) {
                final current = latest[measurement.site];
                if (current == null ||
                    measurement.date.compareTo(current.date) >= 0) {
                  latest[measurement.site] = measurement;
                }
              }
              final unitLabel = unit == rust.WeightUnit.kg ? 'cm' : 'in';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final site in rust.MeasurementSite.values)
                    if (latest.containsKey(site))
                      ListTile(
                        key: ValueKey('measurement-${site.name}'),
                        title: Text(measurementSiteLabel(site)),
                        subtitle: Text(
                          '${_fmtNum(cmToDisplay(latest[site]!.valueCm, unit))} '
                          '$unitLabel · ${latest[site]!.date}',
                        ),
                        trailing: const Icon(Icons.edit, size: 18),
                        onTap: () => unawaited(
                          _showMeasurementDialog(
                            context,
                            ref,
                            existing: latest[site],
                          ),
                        ),
                      ),
                  const SizedBox(height: 8),
                  addButton,
                ],
              );
            },
          ),
    );
  }
}

/// Add/edit measurement dialog: site dropdown + value in the display
/// unit (cm in kg mode, inches in lbs mode), stored as canonical cm.
/// Adds upsert today's entry; editing a list entry prefills it and
/// upserts the same `(date, site)`.
Future<void> _showMeasurementDialog(
  BuildContext context,
  WidgetRef ref, {
  rust.Measurement? existing,
}) {
  final unit =
      ref.read(settingsProvider).valueOrNull?.unit ?? rust.WeightUnit.lbs;
  final date = existing?.date ?? localDateString(DateTime.now());
  return showDialog<void>(
    context: context,
    builder: (_) =>
        _MeasurementDialog(unit: unit, date: date, existing: existing),
  );
}

class _MeasurementDialog extends ConsumerStatefulWidget {
  const _MeasurementDialog({
    required this.unit,
    required this.date,
    this.existing,
  });

  final rust.WeightUnit unit;
  final String date;
  final rust.Measurement? existing;

  @override
  ConsumerState<_MeasurementDialog> createState() => _MeasurementDialogState();
}

class _MeasurementDialogState extends ConsumerState<_MeasurementDialog> {
  late rust.MeasurementSite _site;
  late final TextEditingController _valueController;
  // Raw initial editor text: an untouched save reuses the stored cm
  // exactly instead of round-tripping the lossy display conversion.
  late final String _initialValueText;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _site = widget.existing?.site ?? rust.MeasurementSite.chest;
    _valueController = TextEditingController(
      text: widget.existing == null
          ? ''
          : _fmtNum(cmToDisplay(widget.existing!.valueCm, widget.unit)),
    );
    _initialValueText = _valueController.text;
  }

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final parsed = double.tryParse(_valueController.text.trim());
    if (parsed == null || !parsed.isFinite || parsed <= 0) {
      setState(() => _error = 'Enter a valid measurement');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final existing = widget.existing;
    final valueCm =
        existing != null && _valueController.text.trim() == _initialValueText
        ? existing.valueCm
        : displayToCm(parsed, widget.unit);
    final measurement = rust.Measurement(
      date: widget.date,
      site: _site,
      valueCm: valueCm,
      createdAt: DateTime.now().toUtc(),
    );
    try {
      await ref.read(ironDialRepositoryProvider).upsertMeasurement(measurement);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is rust.BridgeError ? error.message : '$error';
      });
      return;
    }
    ref.invalidate(measurementsProvider);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final unitLabel = widget.unit == rust.WeightUnit.kg ? 'cm' : 'in';
    return AlertDialog(
      title: Text(
        widget.existing == null ? 'Add measurement' : 'Edit measurement',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Date: ${widget.date}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          DropdownButton<rust.MeasurementSite>(
            key: const ValueKey('measurement-site'),
            value: _site,
            isExpanded: true,
            items: [
              for (final site in rust.MeasurementSite.values)
                DropdownMenuItem(
                  value: site,
                  child: Text(measurementSiteLabel(site)),
                ),
            ],
            // Locked in edit mode: changing site here would orphan
            // the original (date, site) entry with a stale copy.
            onChanged: widget.existing == null
                ? (value) {
                    if (value == null) return;
                    setState(() => _site = value);
                  }
                : null,
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('measurement-value'),
            controller: _valueController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Value ($unitLabel)',
              border: const OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              key: const ValueKey('measurement-error'),
              style: const TextStyle(color: Color(0xFFEF4444)),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('measurement-save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save measurement'),
        ),
      ],
    );
  }
}

/// Recent check-ins (last 28 days, newest first): tap opens the
/// check-in sheet as a backfill edit for that date.
class _RecentCheckinsSection extends ConsumerWidget {
  const _RecentCheckinsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _SectionCard(
      title: 'Recent check-ins',
      child: ref
          .watch(recentCheckinsProvider)
          .when(
            loading: _sectionLoading,
            error: (_, _) => _SectionError(
              message: 'Check-ins unavailable',
              retryKey: const ValueKey('tracker-recent-retry'),
              onRetry: () => ref.invalidate(recentCheckinsProvider),
            ),
            data: (checkins) {
              if (checkins.isEmpty) {
                return const Text(
                  'No check-ins yet',
                  key: ValueKey('tracker-checkins-empty'),
                );
              }
              // Provider returns oldest first; show newest first.
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final checkin in checkins.reversed)
                    ListTile(
                      key: ValueKey('tracker-checkin-${checkin.date}'),
                      title: Text(checkin.date),
                      subtitle: Text(
                        'Sleep ${_fmtSleep(checkin.sleepMinutes)} · '
                        'Quality ${checkin.sleepQuality}\n'
                        'Soreness ${checkin.soreness} · '
                        'Joint ${checkin.jointPain} · '
                        'Fatigue ${checkin.morningFatigue}',
                      ),
                      trailing: const Icon(Icons.edit, size: 18),
                      onTap: () => showCheckinSheet(
                        context,
                        existing: checkin,
                        date: checkin.date,
                      ),
                    ),
                ],
              );
            },
          ),
    );
  }
}
