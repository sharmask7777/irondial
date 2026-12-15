// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/tracker_dates.dart';
import '../../core/weight_format.dart';
import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;

/// Morning check-in bottom sheet (fitness tracker spec §UI).
///
/// Opens a modal stepper form for one local date: today's check-in
/// by default ([existing] null, [date] null), or a backfill edit of
/// a past entry when [existing] is supplied (Tracker tab, Task 7) —
/// initial values come from [existing] and the save upserts the same
/// date. [date] alone targets a specific `YYYY-MM-DD` without an
/// existing entry. Future dates are impossible in this UI (the
/// caller only passes today/past dates; the core rejects future
/// dates regardless and the error is surfaced here).
///
/// Save logs the check-in and, when the bodyweight field is filled,
/// that day's bodyweight (entered in the display unit, stored in
/// canonical lbs), then invalidates the readiness/recent/streak/
/// trend providers and pops. A bridge failure keeps the sheet open
/// with the error message shown inline.
Future<void> showCheckinSheet(
  BuildContext context, {
  rust.DayCheckin? existing,
  String? date,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CheckinSheet(existing: existing, date: date),
  );
}

class _CheckinSheet extends ConsumerStatefulWidget {
  const _CheckinSheet({this.existing, this.date});

  final rust.DayCheckin? existing;
  final String? date;

  @override
  ConsumerState<_CheckinSheet> createState() => _CheckinSheetState();
}

class _CheckinSheetState extends ConsumerState<_CheckinSheet> {
  late final String _dateStr;
  late int _sleepMinutes;
  late int _sleepQuality;
  late int _soreness;
  late int _jointPain;
  late int _morningFatigue;
  final _bodyweightController = TextEditingController();
  late final TextEditingController _notesController;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _dateStr = existing?.date ?? widget.date ?? localDateString(DateTime.now());
    _sleepMinutes = existing?.sleepMinutes ?? 450;
    _sleepQuality = existing?.sleepQuality ?? 3;
    _soreness = existing?.soreness ?? 1;
    _jointPain = existing?.jointPain ?? 0;
    _morningFatigue = existing?.morningFatigue ?? 3;
    _notesController = TextEditingController(text: existing?.notes ?? '');
  }

  @override
  void dispose() {
    _bodyweightController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  String get _sleepLabel => '${_sleepMinutes ~/ 60}h ${_sleepMinutes % 60}m';

  Future<void> _save() async {
    if (_saving) return;
    final bodyweightText = _bodyweightController.text.trim();
    double? bodyweightLbs;
    if (bodyweightText.isNotEmpty) {
      final parsed = double.tryParse(bodyweightText);
      if (parsed == null || !parsed.isFinite || parsed <= 0) {
        setState(() => _error = 'Enter a valid bodyweight');
        return;
      }
      final unit =
          ref.read(settingsProvider).valueOrNull?.unit ?? rust.WeightUnit.lbs;
      bodyweightLbs = unit == rust.WeightUnit.kg ? kgToLbs(parsed) : parsed;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final today = localDateString(DateTime.now());
    final notesText = _notesController.text.trim();
    final checkin = rust.DayCheckin(
      date: _dateStr,
      sleepMinutes: _sleepMinutes,
      sleepQuality: _sleepQuality,
      soreness: _soreness,
      jointPain: _jointPain,
      morningFatigue: _morningFatigue,
      notes: notesText.isEmpty ? null : notesText,
      createdAt: DateTime.now().toUtc(),
    );
    try {
      final repository = ref.read(ironDialRepositoryProvider);
      await repository.logCheckin(checkin, today);
      if (bodyweightLbs != null) {
        await repository.logBodyweight(_dateStr, bodyweightLbs, today);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is rust.BridgeError ? error.message : '$error';
      });
      return;
    }
    // Refresh every tracker surface (today + historic readiness for
    // backfilled edits) before popping. The one-shot readiness apply
    // is stale now: the saved check-in may have moved the band
    // (e.g. Trimmed -> Train), so it must not leak into the next
    // workout start.
    ref.read(readinessApplyProvider.notifier).state = null;
    ref.invalidate(readinessTodayProvider);
    ref.invalidate(readinessForDateProvider);
    ref.invalidate(recentCheckinsProvider);
    ref.invalidate(streakProvider);
    ref.invalidate(bodyweightTrendProvider);
    if (bodyweightLbs != null) {
      // logBodyweight mirrors the latest weight into settings.
      ref.invalidate(settingsProvider);
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _stepSleep(int delta) => setState(() {
    _sleepMinutes = (_sleepMinutes + delta).clamp(0, 14 * 60);
  });

  void _stepQuality(int delta) => setState(() {
    _sleepQuality = (_sleepQuality + delta).clamp(1, 5);
  });

  void _stepSoreness(int delta) =>
      setState(() => _soreness = (_soreness + delta).clamp(0, 3));

  void _stepJoint(int delta) =>
      setState(() => _jointPain = (_jointPain + delta).clamp(0, 3));

  void _stepMorning(int delta) => setState(() {
    _morningFatigue = (_morningFatigue + delta).clamp(1, 5);
  });

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    final unit = settings?.unit ?? rust.WeightUnit.lbs;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.existing == null ? 'Morning check-in' : 'Edit check-in',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 2),
            Text(_dateStr, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            _StepperRow(
              label: 'Sleep duration',
              valueText: _sleepLabel,
              valueKey: const ValueKey('checkin-sleep-value'),
              minusKey: const ValueKey('checkin-sleep-minus'),
              plusKey: const ValueKey('checkin-sleep-plus'),
              onMinus: () => _stepSleep(-30),
              onPlus: () => _stepSleep(30),
            ),
            _StepperRow(
              label: 'Sleep quality',
              valueText: '$_sleepQuality',
              valueKey: const ValueKey('checkin-quality-value'),
              minusKey: const ValueKey('checkin-quality-minus'),
              plusKey: const ValueKey('checkin-quality-plus'),
              onMinus: () => _stepQuality(-1),
              onPlus: () => _stepQuality(1),
            ),
            _StepperRow(
              label: 'Soreness',
              valueText: '$_soreness',
              valueKey: const ValueKey('checkin-soreness-value'),
              minusKey: const ValueKey('checkin-soreness-minus'),
              plusKey: const ValueKey('checkin-soreness-plus'),
              onMinus: () => _stepSoreness(-1),
              onPlus: () => _stepSoreness(1),
            ),
            _StepperRow(
              label: 'Joint pain',
              valueText: '$_jointPain',
              valueKey: const ValueKey('checkin-joint-value'),
              minusKey: const ValueKey('checkin-joint-minus'),
              plusKey: const ValueKey('checkin-joint-plus'),
              onMinus: () => _stepJoint(-1),
              onPlus: () => _stepJoint(1),
            ),
            _StepperRow(
              label: 'Morning fatigue',
              valueText: '$_morningFatigue',
              valueKey: const ValueKey('checkin-morning-value'),
              minusKey: const ValueKey('checkin-morning-minus'),
              plusKey: const ValueKey('checkin-morning-plus'),
              onMinus: () => _stepMorning(-1),
              onPlus: () => _stepMorning(1),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('checkin-bodyweight'),
              controller: _bodyweightController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText:
                    'Bodyweight (${unit == rust.WeightUnit.kg ? 'kg' : 'lb'})',
                hintText: settings == null
                    ? null
                    : formatWeight(settings.bodyweightLbs, unit),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('checkin-notes'),
              controller: _notesController,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const ValueKey('checkin-error'),
                style: const TextStyle(color: Color(0xFFEF4444)),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('checkin-save'),
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save check-in'),
            ),
          ],
        ),
      ),
    );
  }
}

/// One labelled stepper row with ≥48dp touch targets (spec §UI).
class _StepperRow extends StatelessWidget {
  const _StepperRow({
    required this.label,
    required this.valueText,
    required this.valueKey,
    required this.minusKey,
    required this.plusKey,
    required this.onMinus,
    required this.onPlus,
  });

  final String label;
  final String valueText;
  final Key valueKey;
  final Key minusKey;
  final Key plusKey;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          SizedBox(
            width: 48,
            height: 48,
            child: IconButton(
              key: minusKey,
              // Tooltip doubles as the semantics label (Maestro/E2E and
              // screen readers match icon buttons by it).
              tooltip: 'Less ${label.toLowerCase()}',
              icon: const Icon(Icons.remove),
              onPressed: onMinus,
            ),
          ),
          SizedBox(
            width: 64,
            child: Text(
              valueText,
              key: valueKey,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          SizedBox(
            width: 48,
            height: 48,
            child: IconButton(
              key: plusKey,
              tooltip: 'More ${label.toLowerCase()}',
              icon: const Icon(Icons.add),
              onPressed: onPlus,
            ),
          ),
        ],
      ),
    );
  }
}
