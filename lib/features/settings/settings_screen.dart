// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/regimen.dart';
import '../../core/tracker_dates.dart';
import '../../core/weight_format.dart';
import '../../providers/portability.dart';
import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;
import '../../widgets/powerbell_dial.dart';
import 'data_backup_section.dart';

/// Sanitize raw dial-increment values for saving (pure/testable):
/// drop non-finite and <= 0 values, clamp each survivor into
/// [5.0, 52.5] lbs (the Cube Club PowerBell range), sort ascending,
/// dedupe. An empty result falls back to the SPEC §2 Cube Club
/// 15-notch default array so the dial always has values to step
/// through.
List<double> sanitizeDialIncrements(Iterable<double> raw) {
  final cleaned = <double>[];
  for (final value in raw) {
    if (!value.isFinite || value <= 0) continue;
    cleaned.add(value.clamp(5.0, 52.5));
  }
  cleaned.sort();
  final deduped = <double>[];
  for (final value in cleaned) {
    if (deduped.isEmpty || deduped.last != value) deduped.add(value);
  }
  if (deduped.isEmpty) return [...PowerBellDial.defaultIncrements];
  return deduped;
}

/// Display text for a canonical lbs value in the editors: lbs as-is,
/// kg via [formatWeightValue] (×0.45359237, rounded nearest 0.5).
String displayWeightForUnit(double lbs, rust.WeightUnit unit) =>
    formatWeightValue(lbs, unit);

/// Inverse of [displayWeightForUnit] for an entered numeric value:
/// kg display values convert back with the exact [kgToLbs] inverse;
/// lbs values pass through unchanged.
double displayValueToLbs(double value, rust.WeightUnit unit) =>
    unit == rust.WeightUnit.kg ? kgToLbs(value) : value;

/// [sanitizeDialIncrements] for editor values entered in [unit]:
/// converts each kg value back to lbs first, then sanitizes in lbs.
List<double> sanitizeDialIncrementsForUnit(
  Iterable<double> rawDisplayValues,
  rust.WeightUnit unit,
) => sanitizeDialIncrements(
  rawDisplayValues.map((value) => displayValueToLbs(value, unit)),
);

/// Equipment & Program Settings (SPEC §6 screen 5): unit, bodyweight,
/// split, express default, optional-calf toggle, deload frequency +
/// manual deload, rest defaults, haptics/sound, and the PowerBell
/// dial increments editor.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _loading = true;
  String? _loadError;

  /// True while an import-triggered reload is in flight; Save stays
  /// disabled so pre-import editor values can never overwrite the
  /// imported settings.
  bool _reloading = false;

  /// A second import arrived while [_reloading]: reload once more
  /// after the current load finishes instead of racing it.
  bool _reloadQueued = false;

  rust.WeightUnit _unit = rust.WeightUnit.lbs;
  final TextEditingController _bodyweightController = TextEditingController();
  rust.SplitMode _split = rust.SplitMode.fourDay;
  bool _expressDefault = false;
  bool _includeCalves = false;
  List<String> _rotationOrder = [];
  bool _includeLowerBodyDay = false;
  int _deloadFrequency = 6;
  // Sleep target (minutes), edited via the stepper below
  // (360-600 in 30-minute steps, spec §Data Model).
  int _sleepTargetMinutes = 450;
  // Bodyweight editor text as loaded/converted, so a save can tell
  // whether the user actually edited the field (only then does the
  // save also log today's bodyweight entry, spec §UI Settings).
  String _loadedBodyweightText = '';
  // Whether the user has edited the bodyweight field this screen
  // visit; the inline warning stays hidden until then so a loaded
  // invalid value is not flagged before any interaction.
  bool _bodyweightTouched = false;
  final TextEditingController _restCompoundController = TextEditingController();
  final TextEditingController _restIsolationController =
      TextEditingController();
  bool _haptics = true;
  bool _sound = true;
  final List<TextEditingController> _dialControllers = [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _bodyweightController.dispose();
    _restCompoundController.dispose();
    _restIsolationController.dispose();
    for (final controller in _dialControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    // A reload (e.g. after an import) must be able to recover from a
    // previous failed load: without clearing the error the error view
    // would stay up even when this attempt succeeds.
    if (_loadError != null) {
      setState(() => _loadError = null);
    }
    try {
      final settings = await ref.read(ironDialRepositoryProvider).getSettings();
      if (!mounted) return;
      setState(() {
        _loadError = null;
        _unit = settings.unit;
        _bodyweightController.text = displayWeightForUnit(
          settings.bodyweightLbs,
          settings.unit,
        );
        _loadedBodyweightText = _bodyweightController.text;
        _split = settings.splitMode;
        _expressDefault = settings.expressModeDefault;
        _includeCalves = settings.includeOptionalCalves;
        _rotationOrder = settings.rotationOrder.toList();
        _includeLowerBodyDay = settings.includeLowerBodyDay;
        _deloadFrequency = settings.deloadFrequencyWeeks.clamp(4, 8);
        _sleepTargetMinutes = settings.sleepTargetMinutes.clamp(360, 600);
        _restCompoundController.text = '${settings.restCompoundSec}';
        _restIsolationController.text = '${settings.restIsolationSec}';
        _haptics = settings.hapticsEnabled;
        _sound = settings.soundEnabled;
        _setDialValues(settings.dialIncrementsLbs.toList());
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = '$error';
        _loading = false;
      });
    }
  }

  /// Reload after another screen (or this one) imported a backup.
  ///
  /// Import REPLACES the whole DB, so the editor must not keep
  /// pre-import values: Save is disabled until the reload completes
  /// (a Save tapped in between would overwrite the imported settings).
  Future<void> _reloadAfterImport() async {
    if (_reloading) {
      _reloadQueued = true;
      return;
    }
    setState(() => _reloading = true);
    do {
      _reloadQueued = false;
      await _load();
    } while (_reloadQueued && mounted);
    if (!mounted) return;
    setState(() => _reloading = false);
  }

  /// [values] are canonical lbs; each field displays them converted
  /// to the current [_unit] (kg: ×0.45359237 rounded nearest 0.5).
  void _setDialValues(List<double> values) {
    for (final controller in _dialControllers) {
      controller.dispose();
    }
    _dialControllers
      ..clear()
      ..addAll(
        values.map(
          (v) => TextEditingController(text: displayWeightForUnit(v, _unit)),
        ),
      );
  }

  /// Re-express the bodyweight + dial editor texts in a new unit
  /// without changing the underlying canonical lbs values (parsed in
  /// the old unit, re-displayed in the new one).
  void _convertEditorUnits(rust.WeightUnit from, rust.WeightUnit to) {
    void convert(TextEditingController controller) {
      final parsed = double.tryParse(controller.text.trim());
      if (parsed == null || !parsed.isFinite) return;
      controller.text = displayWeightForUnit(
        displayValueToLbs(parsed, from),
        to,
      );
    }

    convert(_bodyweightController);
    // The converted display (possibly kg-rounded) is the new loaded
    // baseline: a pure unit toggle must not count as an edit.
    _loadedBodyweightText = _bodyweightController.text.trim();
    for (final controller in _dialControllers) {
      convert(controller);
    }
  }

  double? get _bodyweightValue =>
      double.tryParse(_bodyweightController.text.trim());

  bool get _bodyweightValid {
    final value = _bodyweightValue;
    return value != null && value.isFinite && value > 0;
  }

  int _parseRest(TextEditingController controller, int fallback) {
    final parsed = int.tryParse(controller.text.trim());
    if (parsed == null) return fallback;
    return parsed.clamp(1, 3600);
  }

  Future<void> _save() async {
    final bodyweightDisplay = _bodyweightValue;
    if (bodyweightDisplay == null ||
        !bodyweightDisplay.isFinite ||
        bodyweightDisplay <= 0) {
      _snack('Bodyweight must be greater than 0.');
      return;
    }
    // Editors show the selected unit; storage is always lbs, so in
    // kg mode convert the entered display values back (exact inverse).
    final bodyweight = displayValueToLbs(bodyweightDisplay, _unit);
    final dialValues = sanitizeDialIncrementsForUnit(
      _dialControllers.map((c) => double.tryParse(c.text.trim()) ?? double.nan),
      _unit,
    );
    final settings = rust.UserSettings(
      unit: _unit,
      bodyweightLbs: bodyweight,
      splitMode: _split,
      expressModeDefault: _expressDefault,
      includeOptionalCalves: _includeCalves,
      deloadFrequencyWeeks: _deloadFrequency.clamp(4, 8),
      hapticsEnabled: _haptics,
      soundEnabled: _sound,
      restCompoundSec: _parseRest(_restCompoundController, 105),
      restIsolationSec: _parseRest(_restIsolationController, 60),
      dialIncrementsLbs: Float64List.fromList(dialValues),
      sleepTargetMinutes: _sleepTargetMinutes,
      // Defensive copy so callers can never alias the editor's mutable
      // local list.
      rotationOrder: List<String>.of(_rotationOrder),
      includeLowerBodyDay: _includeLowerBodyDay,
    );
    // Editing the bodyweight scalar logs today's entry as well
    // (spec §UI Settings): the core mirrors it into settings, and
    // the value saved above is the same lbs number, so order is
    // save-then-log. A unit toggle alone (text re-baselined in
    // [_convertEditorUnits]) is not an edit and logs nothing.
    final bodyweightEdited =
        _bodyweightController.text.trim() != _loadedBodyweightText;
    try {
      await ref.read(ironDialRepositoryProvider).saveSettings(settings);
    } catch (error) {
      _snack('Could not save settings: $error');
      return;
    }
    String? logError;
    if (bodyweightEdited) {
      final today = localDateString(DateTime.now());
      try {
        await ref
            .read(ironDialRepositoryProvider)
            .logBodyweight(today, bodyweight, today);
        _loadedBodyweightText = _bodyweightController.text.trim();
      } catch (error) {
        logError = '$error';
      }
    }
    // T9 lesson: saving settings must not leave dashboard data
    // stale — invalidate every dashboard/recovery/provider. The
    // sleep target feeds readiness scoring, so the tracker
    // providers refresh too (ready today + every historic date,
    // recent check-ins and the streak). For the same reason a queued
    // one-shot readiness apply is stale after a settings save.
    ref.read(readinessApplyProvider.notifier).state = null;
    ref.invalidate(settingsProvider);
    ref.invalidate(todaysRecommendationProvider);
    ref.invalidate(todaysRecommendationExpressProvider);
    ref.invalidate(recoveryMapProvider);
    ref.invalidate(weeklyMuscleSetsProvider);
    ref.invalidate(readinessTodayProvider);
    ref.invalidate(readinessForDateProvider);
    ref.invalidate(recentCheckinsProvider);
    ref.invalidate(streakProvider);
    if (bodyweightEdited && logError == null) {
      ref.invalidate(bodyweightTrendProvider);
    }
    _snack(
      logError == null
          ? 'Settings saved.'
          : 'Settings saved, but could not log bodyweight: $logError',
    );
  }

  /// Diagram credits sheet (spec §UI Settings). Keep in sync with
  /// ATTRIBUTION.md / assets/exercises/provenance.csv manually.
  void _openCreditsSheet() {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            key: const ValueKey('credits-sheet'),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Exercise diagrams & licenses',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Everkinetic (Greg Priday) — exercise diagrams from '
                  'the everkinetic/data GitHub repository are '
                  'CC BY-SA 4.0; Commons copies of Everkinetic '
                  'artwork (Arnold press, chest-supported row) are '
                  'CC BY-SA 3.0.',
                ),
                const SizedBox(height: 8),
                const Text(
                  'Gavru (via wger) — inverted-row still, '
                  'CC BY-SA 4.0.',
                ),
                const SizedBox(height: 8),
                const Text(
                  'BandiSW — L-sit photo (Wikimedia Commons), '
                  'CC BY-SA 4.0.',
                ),
                const SizedBox(height: 8),
                const Text(
                  'Original diagrams by IronDial contributors — '
                  'CC BY-SA 4.0.',
                ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const ValueKey('credits-close'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _moveRotationTemplate(
    List<rust.WorkoutTemplate> allTemplates,
    String templateId,
    int delta,
  ) {
    final next = reorderRotationOrder(
      allTemplates: allTemplates,
      splitMode: _split,
      storedOrder: _rotationOrder,
      templateId: templateId,
      delta: delta,
    );
    setState(() => _rotationOrder = next);
  }

  void _resetRotationOrder(List<rust.WorkoutTemplate> allTemplates) {
    final next = resetRotationOrderForSplit(
      allTemplates: allTemplates,
      splitMode: _split,
      storedOrder: _rotationOrder,
    );
    setState(() => _rotationOrder = next);
  }

  void _startDeloadWeek() {
    // One-shot override: while queued, recommendation fetches pass
    // forceDeload to the bridge (real deload progression), and the
    // dashboard consumes + clears it at next workout start. No
    // settings field is invented for this (SPEC has none).
    ref.read(manualDeloadProvider.notifier).state = true;
    _snack('Deload queued: your next workout will start as a deload session.');
  }

  @override
  Widget build(BuildContext context) {
    // Import (from Settings or History) replaced the DB: reload the form
    // before a Save can write pre-import values back over it.
    ref.listen(importEpochProvider, (previous, next) {
      unawaited(_reloadAfterImport());
    });
    final deloadQueued = ref.watch(manualDeloadProvider);
    final templatesAsync = ref.watch(templatesProvider);
    final allTemplates =
        templatesAsync.valueOrNull ?? const <rust.WorkoutTemplate>[];
    final rotationTemplates = orderedRotationTemplates(
      templates: allTemplates,
      splitMode: _split,
      rotationOrder: _rotationOrder,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
          ? Center(child: Text('Settings error: $_loadError'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _sectionCard(context, 'Weight unit', [
                  SegmentedButton<rust.WeightUnit>(
                    key: const ValueKey('unit-segmented'),
                    segments: const [
                      ButtonSegment(
                        value: rust.WeightUnit.lbs,
                        label: Text('lbs'),
                      ),
                      ButtonSegment(
                        value: rust.WeightUnit.kg,
                        label: Text('kg'),
                      ),
                    ],
                    selected: {_unit},
                    onSelectionChanged: (selection) {
                      final next = selection.first;
                      if (next == _unit) return;
                      setState(() {
                        _convertEditorUnits(_unit, next);
                        _unit = next;
                      });
                    },
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey('bodyweight-field'),
                    controller: _bodyweightController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText:
                          'Bodyweight (${_unit == rust.WeightUnit.kg ? 'kg' : 'lbs'})',
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() => _bodyweightTouched = true),
                  ),
                  if (_bodyweightTouched && !_bodyweightValid)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text(
                        'Bodyweight must be greater than 0.',
                        key: ValueKey('bodyweight-warning'),
                        style: TextStyle(
                          color: Color(0xFFEF4444),
                          fontSize: 12,
                        ),
                      ),
                    ),
                ]),
                _sectionCard(context, 'Sleep', [
                  Row(
                    children: [
                      const Expanded(child: Text('Sleep target')),
                      IconButton(
                        key: const ValueKey('sleep-target-minus'),
                        icon: const Icon(Icons.remove),
                        tooltip: 'Less sleep target',
                        onPressed: _sleepTargetMinutes <= 360
                            ? null
                            : () => setState(
                                () => _sleepTargetMinutes =
                                    (_sleepTargetMinutes - 30).clamp(360, 600),
                              ),
                      ),
                      Text(
                        '${_sleepTargetMinutes ~/ 60}h '
                        '${_sleepTargetMinutes % 60}m',
                        key: const ValueKey('sleep-target-value'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      IconButton(
                        key: const ValueKey('sleep-target-plus'),
                        icon: const Icon(Icons.add),
                        tooltip: 'More sleep target',
                        onPressed: _sleepTargetMinutes >= 600
                            ? null
                            : () => setState(
                                () => _sleepTargetMinutes =
                                    (_sleepTargetMinutes + 30).clamp(360, 600),
                              ),
                      ),
                    ],
                  ),
                ]),
                _sectionCard(context, 'Split', [
                  SegmentedButton<rust.SplitMode>(
                    key: const ValueKey('split-segmented'),
                    segments: const [
                      ButtonSegment(
                        value: rust.SplitMode.fourDay,
                        label: Text('4-Day'),
                      ),
                      ButtonSegment(
                        value: rust.SplitMode.threeDay,
                        label: Text('3-Day'),
                      ),
                    ],
                    selected: {_split},
                    onSelectionChanged: (selection) =>
                        setState(() => _split = selection.first),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    key: const ValueKey('express-default-toggle'),
                    title: const Text('Express 25-Min by default'),
                    value: _expressDefault,
                    onChanged: (value) =>
                        setState(() => _expressDefault = value),
                  ),
                  SwitchListTile(
                    key: const ValueKey('include-calves-toggle'),
                    title: const Text(
                      'Include optional Seated Calf Raise (knee-flexed, opt-in)',
                    ),
                    value: _includeCalves,
                    onChanged: (value) =>
                        setState(() => _includeCalves = value),
                  ),
                ]),
                _sectionCard(context, 'Regimen', [
                  const Text(
                    'Rotation order',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const Text(
                    'Rotation advances when you complete a session.',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  Column(
                    children: [
                      for (var i = 0; i < rotationTemplates.length; i++)
                        Padding(
                          key: ValueKey(
                            'rotation-row-${rotationTemplates[i].id}',
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              if (calendarDayLabel(rotationTemplates[i].id)
                                  case final String dayLabel)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Text(
                                    dayLabel,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              Expanded(child: Text(rotationTemplates[i].title)),
                              IconButton(
                                key: ValueKey(
                                  'rotation-up-${rotationTemplates[i].id}',
                                ),
                                icon: const Icon(Icons.arrow_upward),
                                tooltip:
                                    'Move ${rotationTemplates[i].title} up',
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: i == 0
                                    ? null
                                    : () => _moveRotationTemplate(
                                        allTemplates,
                                        rotationTemplates[i].id,
                                        -1,
                                      ),
                              ),
                              IconButton(
                                key: ValueKey(
                                  'rotation-down-${rotationTemplates[i].id}',
                                ),
                                icon: const Icon(Icons.arrow_downward),
                                tooltip:
                                    'Move ${rotationTemplates[i].title} down',
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: i == rotationTemplates.length - 1
                                    ? null
                                    : () => _moveRotationTemplate(
                                        allTemplates,
                                        rotationTemplates[i].id,
                                        1,
                                      ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      key: const ValueKey('reset-rotation'),
                      onPressed: allTemplates.isEmpty
                          ? null
                          : () => _resetRotationOrder(allTemplates),
                      child: const Text('Reset order'),
                    ),
                  ),
                ]),
                _sectionCard(context, 'Lower Body', [
                  SwitchListTile(
                    key: const ValueKey('lower-body-toggle'),
                    title: const Text('Lower Body (Knee-Safe)'),
                    subtitle: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(lowerBodyDisclaimer),
                        SizedBox(height: 4),
                        Text(
                          'Opt-in extra day that does not advance rotation.',
                        ),
                      ],
                    ),
                    value: _includeLowerBodyDay,
                    onChanged: (value) =>
                        setState(() => _includeLowerBodyDay = value),
                  ),
                ]),
                _sectionCard(context, 'Deload', [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Deload every'),
                      IconButton(
                        key: const ValueKey('deload-minus'),
                        icon: const Icon(Icons.remove),
                        tooltip: 'Fewer weeks',
                        onPressed: _deloadFrequency <= 4
                            ? null
                            : () => setState(() => _deloadFrequency--),
                      ),
                      Text(
                        '$_deloadFrequency weeks',
                        key: const ValueKey('deload-freq-value'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      IconButton(
                        key: const ValueKey('deload-plus'),
                        icon: const Icon(Icons.add),
                        tooltip: 'More weeks',
                        onPressed: _deloadFrequency >= 8
                            ? null
                            : () => setState(() => _deloadFrequency++),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.tonal(
                      key: const ValueKey('start-deload-button'),
                      onPressed: deloadQueued ? null : _startDeloadWeek,
                      child: Text(
                        deloadQueued
                            ? 'Deload queued for next workout'
                            : 'Start Deload Week',
                      ),
                    ),
                  ),
                  const Text(
                    'Applies to the next workout you start.',
                    style: TextStyle(fontSize: 12),
                  ),
                ]),
                _sectionCard(context, 'Rest timers (seconds)', [
                  const Text(
                    'Fallback rest (compound/isolation) — exercises '
                    'with a prescribed rest use it',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('rest-compound-field'),
                          controller: _restCompoundController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Fallback compound',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('rest-isolation-field'),
                          controller: _restIsolationController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Fallback isolation',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    key: const ValueKey('haptics-toggle'),
                    title: const Text('Haptics'),
                    value: _haptics,
                    onChanged: (value) => setState(() => _haptics = value),
                  ),
                  SwitchListTile(
                    key: const ValueKey('sound-toggle'),
                    title: const Text('Sound'),
                    value: _sound,
                    onChanged: (value) => setState(() => _sound = value),
                  ),
                ]),
                _sectionCard(
                  context,
                  'PowerBell dial increments (${_unit == rust.WeightUnit.kg ? 'kg' : 'lbs'})',
                  [
                    for (var i = 0; i < _dialControllers.length; i++)
                      Padding(
                        key: ValueKey('dial-row-$i'),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: ValueKey('dial-field-$i'),
                                controller: _dialControllers[i],
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: InputDecoration(
                                  labelText:
                                      'Notch ${i + 1} (${_unit == rust.WeightUnit.kg ? 'kg' : 'lbs'})',
                                  border: const OutlineInputBorder(),
                                ),
                              ),
                            ),
                            IconButton(
                              key: ValueKey('dial-delete-$i'),
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Remove notch',
                              onPressed: () => setState(() {
                                _dialControllers.removeAt(i).dispose();
                              }),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          key: const ValueKey('dial-add'),
                          onPressed: () => setState(() {
                            _dialControllers.add(TextEditingController());
                          }),
                          child: const Text('Add notch'),
                        ),
                        OutlinedButton(
                          key: const ValueKey('dial-reset'),
                          onPressed: () => setState(() {
                            _setDialValues(PowerBellDial.defaultIncrements);
                          }),
                          child: const Text(
                            'Reset to Cube Club 5–52.5 lb Default',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                ListTile(
                  key: const ValueKey('credits-row'),
                  leading: const Icon(Icons.image_outlined),
                  title: const Text('Exercise diagrams & licenses'),
                  subtitle: const Text('Diagram credits and licenses'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openCreditsSheet,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  key: const ValueKey('settings-save'),
                  onPressed: _reloading ? null : _save,
                  child: const Text('Save settings'),
                ),
                const SizedBox(height: 24),
                const DataBackupSection(),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  /// One grouped settings section: [Card] > [Padding] (16) > [Column]
  /// with the section title first. The card supplies the 16 gap before
  /// the next section; children keep their own order and keys.
  Widget _sectionCard(
    BuildContext context,
    String title,
    List<Widget> children,
  ) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_sectionTitle(context, title), ...children],
      ),
    ),
  );
}
