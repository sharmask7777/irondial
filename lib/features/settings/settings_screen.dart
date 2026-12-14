// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;
import '../../widgets/powerbell_dial.dart';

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

  rust.WeightUnit _unit = rust.WeightUnit.lbs;
  final TextEditingController _bodyweightController = TextEditingController();
  rust.SplitMode _split = rust.SplitMode.fourDay;
  bool _expressDefault = false;
  bool _includeCalves = false;
  int _deloadFrequency = 6;
  final TextEditingController _restCompoundController =
      TextEditingController();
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
    try {
      final settings = await ref.read(ironDialRepositoryProvider).getSettings();
      if (!mounted) return;
      setState(() {
        _unit = settings.unit;
        _bodyweightController.text = formatDialWeight(
          settings.bodyweightLbs,
        );
        _split = settings.splitMode;
        _expressDefault = settings.expressModeDefault;
        _includeCalves = settings.includeOptionalCalves;
        _deloadFrequency = settings.deloadFrequencyWeeks.clamp(4, 8);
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

  void _setDialValues(List<double> values) {
    for (final controller in _dialControllers) {
      controller.dispose();
    }
    _dialControllers
      ..clear()
      ..addAll(
        values.map((v) => TextEditingController(text: formatDialWeight(v))),
      );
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
    final bodyweight = _bodyweightValue;
    if (bodyweight == null || !bodyweight.isFinite || bodyweight <= 0) {
      _snack('Bodyweight must be greater than 0.');
      return;
    }
    final dialValues = sanitizeDialIncrements(
      _dialControllers.map(
        (c) => double.tryParse(c.text.trim()) ?? double.nan,
      ),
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
    );
    try {
      await ref.read(ironDialRepositoryProvider).saveSettings(settings);
    } catch (error) {
      _snack('Could not save settings: $error');
      return;
    }
    // T9 lesson: saving settings must not leave dashboard data
    // stale — invalidate every dashboard/recovery/provider.
    ref.invalidate(settingsProvider);
    ref.invalidate(todaysRecommendationProvider);
    ref.invalidate(todaysRecommendationExpressProvider);
    ref.invalidate(recoveryMapProvider);
    ref.invalidate(weeklyMuscleSetsProvider);
    _snack('Settings saved.');
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _startDeloadWeek() {
    // Local one-shot override consumed by the dashboard at next
    // workout start (createSession isDeload + player deload flag).
    // No settings field is invented for this (SPEC has none); the
    // bridge's own deload schedule still drives progression entries
    // — see manualDeloadProvider docs / Task 10 report.
    ref.read(manualDeloadProvider.notifier).state = true;
    _snack('Deload queued: your next workout will start as a deload session.');
  }

  @override
  Widget build(BuildContext context) {
    final deloadQueued = ref.watch(manualDeloadProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
          ? Center(child: Text('Settings error: $_loadError'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _sectionTitle(context, 'Weight unit'),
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
                  onSelectionChanged: (selection) =>
                      setState(() => _unit = selection.first),
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('bodyweight-field'),
                  controller: _bodyweightController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Bodyweight (lbs)',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                if (!_bodyweightValid)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'Bodyweight must be greater than 0.',
                      key: ValueKey('bodyweight-warning'),
                      style: TextStyle(color: Color(0xFFEF4444), fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 16),
                _sectionTitle(context, 'Split'),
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
                  title: const Text('Include optional Seated Calf Raise'),
                  value: _includeCalves,
                  onChanged: (value) => setState(() => _includeCalves = value),
                ),
                const SizedBox(height: 8),
                _sectionTitle(context, 'Deload'),
                Row(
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
                const SizedBox(height: 16),
                _sectionTitle(context, 'Rest timers (seconds)'),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('rest-compound-field'),
                        controller: _restCompoundController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Compound',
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
                          labelText: 'Isolation',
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
                const SizedBox(height: 16),
                _sectionTitle(context, 'PowerBell dial increments (lbs)'),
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
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Notch ${i + 1} (lbs)',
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
                Row(
                  children: [
                    OutlinedButton(
                      key: const ValueKey('dial-add'),
                      onPressed: () => setState(() {
                        _dialControllers.add(TextEditingController());
                      }),
                      child: const Text('Add notch'),
                    ),
                    const SizedBox(width: 12),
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
                const SizedBox(height: 24),
                FilledButton(
                  key: const ValueKey('settings-save'),
                  onPressed: _save,
                  child: const Text('Save settings'),
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}
