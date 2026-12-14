// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:material_ui/material_ui.dart';

import '../core/weight_format.dart';
import '../src/rust/api.dart' as rust;

/// Formats a dial weight without a trailing `.0` (`20`, `22.5`).
String formatDialWeight(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toString();
}

/// Strict PowerBell dial stepper (SPEC §2/§6): emits ONLY values from
/// the provided [PowerBellDial.increments] list — there is no
/// free-text entry. `+`/`-` step one notch (clamped at the ends),
/// tapping a notch in the horizontal snap list emits that notch.
class PowerBellDial extends StatelessWidget {
  const PowerBellDial({
    required this.value,
    required this.onChanged,
    this.increments = defaultIncrements,
    this.weightUnit = rust.WeightUnit.lbs,
    this.enabled = true,
    super.key,
  });

  /// SPEC §2 default Cube Club 15-notch array (lbs).
  static const defaultIncrements = <double>[
    5.0,
    7.5,
    10.0,
    12.5,
    15.0,
    17.5,
    20.0,
    22.5,
    25.0,
    30.0,
    35.0,
    40.0,
    45.0,
    50.0,
    52.5,
  ];

  /// Currently selected weight. Values outside [increments] snap to
  /// the nearest notch for display of the stepper position.
  final double value;

  /// Canonical lbs values (storage/display conversion to kg happens
  /// only in labels, via [formatWeight]).
  final List<double> increments;
  final ValueChanged<double>? onChanged;

  /// Display unit for the current-weight label and notch chips.
  final rust.WeightUnit weightUnit;
  final bool enabled;

  int get _index {
    var best = 0;
    var bestDistance = (value - increments.first).abs();
    for (var i = 1; i < increments.length; i++) {
      final d = (value - increments[i]).abs();
      if (d < bestDistance) {
        best = i;
        bestDistance = d;
      }
    }
    return best;
  }

  void _emit(int index) {
    if (!enabled || onChanged == null) return;
    final clamped = index.clamp(0, increments.length - 1);
    onChanged!(increments[clamped]);
  }

  @override
  Widget build(BuildContext context) {
    final index = _index;
    final canMinus = enabled && index > 0;
    final canPlus = enabled && index < increments.length - 1;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Dial ${formatWeight(increments[index], weightUnit)}',
            key: const ValueKey('dial-current'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'Never drop; dock to change dial',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12),
          ),
          Row(
            children: [
              IconButton(
                key: const ValueKey('dial-minus'),
                icon: const Icon(Icons.remove),
                tooltip: 'Decrease dial',
                onPressed: canMinus ? () => _emit(index - 1) : null,
              ),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: increments.length,
                    itemBuilder: (context, i) {
                      final selected = i == index;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: ChoiceChip(
                          key: ValueKey('dial-notch-${increments[i]}'),
                          label: Text(
                            formatWeightValue(increments[i], weightUnit),
                          ),
                          selected: selected,
                          onSelected: enabled ? (_) => _emit(i) : null,
                        ),
                      );
                    },
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('dial-plus'),
                icon: const Icon(Icons.add),
                tooltip: 'Increase dial',
                onPressed: canPlus ? () => _emit(index + 1) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
