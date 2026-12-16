// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:material_ui/material_ui.dart';

import '../../core/regimen.dart';
import '../../src/rust/api.dart' as rust;

/// Shared disclaimer for the opt-in Lower Body (Knee-Safe) extra day.
const lowerBodyDisclaimer =
    'Avoids loaded knee flexion; does not train quads/hamstrings through '
    'range; not a leg day or rehab substitute';

/// Freshness chip copy for the worst primary-muscle recovery zone.
String freshnessChipLabel(rust.RecoveryZone zone) => switch (zone) {
  rust.RecoveryZone.ready => 'Fresh',
  rust.RecoveryZone.recovering => 'Recovering',
  rust.RecoveryZone.fatigued => 'Fatigued',
};

/// Modal day picker for the dashboard hero ("Change workout").
///
/// Shows the active split's rotation in effective order plus (only when
/// enabled) the opt-in extra Lower Body (Knee-Safe) day. Resolves to the
/// selected template id when a tile is tapped, or null when dismissed.
Future<String?> showWorkoutPickerSheet(
  BuildContext context, {
  required List<rust.WorkoutTemplate> rotationTemplates,
  required List<rust.WorkoutTemplate> extraTemplates,
  required List<rust.ExerciseDefinition> exercises,
  required List<rust.WorkoutSession> sessions,
  required Map<rust.MuscleGroup, rust.RecoveryZone> zones,
  required String nextUpId,
  required String? selectedTemplateId,
  DateTime? now,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => WorkoutPickerSheet(
      rotationTemplates: rotationTemplates,
      extraTemplates: extraTemplates,
      exercises: exercises,
      sessions: sessions,
      zones: zones,
      nextUpId: nextUpId,
      selectedTemplateId: selectedTemplateId,
      now: now,
    ),
  );
}

/// Contents of the workout picker bottom sheet (pure presentation over
/// the inputs already computed by the dashboard).
class WorkoutPickerSheet extends StatelessWidget {
  const WorkoutPickerSheet({
    super.key,
    required this.rotationTemplates,
    required this.extraTemplates,
    required this.exercises,
    required this.sessions,
    required this.zones,
    required this.nextUpId,
    required this.selectedTemplateId,
    this.now,
  });

  final List<rust.WorkoutTemplate> rotationTemplates;
  final List<rust.WorkoutTemplate> extraTemplates;
  final List<rust.ExerciseDefinition> exercises;
  final List<rust.WorkoutSession> sessions;
  final Map<rust.MuscleGroup, rust.RecoveryZone> zones;
  final String nextUpId;
  final String? selectedTemplateId;
  final DateTime? now;

  DateTime? _lastCompletedFor(String templateId) {
    DateTime? latest;
    for (final session in sessions) {
      if (session.templateId != templateId) continue;
      final ended = session.endedAt;
      if (ended == null) continue;
      if (latest == null || ended.isAfter(latest)) latest = ended;
    }
    return latest;
  }

  @override
  Widget build(BuildContext context) {
    final current = now ?? DateTime.now();
    final effectiveSelectedId = selectedTemplateId ?? nextUpId;
    final maxHeight = MediaQuery.of(context).size.height * 0.85;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                "Change today's workout",
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Text('Rotation', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              for (final template in rotationTemplates)
                _RotationTile(
                  template: template,
                  dayLabel: calendarDayLabel(template.id),
                  lastDoneLabel: relativeDayLabel(
                    _lastCompletedFor(template.id),
                    current,
                  ),
                  freshnessLabel: freshnessChipLabel(
                    templateRecoveryZone(
                      template: template,
                      exercises: exercises,
                      zones: zones,
                    ),
                  ),
                  isNextUp: template.id == nextUpId,
                  isSelected: template.id == effectiveSelectedId,
                ),
              if (extraTemplates.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Extra', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                for (final template in extraTemplates)
                  _ExtraTile(
                    template: template,
                    isSelected: template.id == effectiveSelectedId,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RotationTile extends StatelessWidget {
  const _RotationTile({
    required this.template,
    required this.dayLabel,
    required this.lastDoneLabel,
    required this.freshnessLabel,
    required this.isNextUp,
    required this.isSelected,
  });

  final rust.WorkoutTemplate template;
  final String? dayLabel;
  final String lastDoneLabel;
  final String freshnessLabel;
  final bool isNextUp;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = dayLabel;
    return ListTile(
      key: ValueKey('workout-option-${template.id}'),
      selected: isSelected,
      selectedTileColor: theme.colorScheme.primary.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      onTap: () => Navigator.of(context).pop(template.id),
      title: Row(
        children: [
          if (day != null) ...[
            Text(day, style: theme.textTheme.labelMedium),
            const SizedBox(width: 8),
          ],
          Expanded(child: Text(template.title)),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Last done', style: theme.textTheme.labelSmall),
                const SizedBox(width: 6),
                Text(lastDoneLabel, style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(
                  label: Text(freshnessLabel),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                if (isNextUp)
                  const Chip(
                    label: Text('Next up'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
              ],
            ),
          ],
        ),
      ),
      trailing: isSelected
          ? Icon(Icons.check_circle, color: theme.colorScheme.primary)
          : null,
    );
  }
}

class _ExtraTile extends StatelessWidget {
  const _ExtraTile({required this.template, required this.isSelected});

  final rust.WorkoutTemplate template;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      key: ValueKey('workout-option-${template.id}'),
      selected: isSelected,
      selectedTileColor: theme.colorScheme.primary.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      onTap: () => Navigator.of(context).pop(template.id),
      title: Text(template.title),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(lowerBodyDisclaimer, style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            const Text('Does not advance rotation.'),
          ],
        ),
      ),
      trailing: isSelected
          ? Icon(Icons.check_circle, color: theme.colorScheme.primary)
          : null,
    );
  }
}
