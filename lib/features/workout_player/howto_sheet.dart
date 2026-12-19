// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:material_ui/material_ui.dart';

import '../../core/cooldown_exercises.dart';
import '../../core/exercise_guides.dart';
import '../../src/rust/api.dart' as rust;
import '../../widgets/exercise_diagram.dart';
import '../../widgets/exercise_skeleton.dart';
import 'skeleton_poses.dart';

/// Opens the "How to" bottom sheet for [exercise]: animated skeleton
/// for pilot exercises, otherwise the animated (or still/placeholder)
/// diagram, decoded tempo line, Setup / Do /
/// Breathe / Common mistakes sections from the exercise guide, the
/// variant caption when the diagram does not exactly match
/// IronDial's setup, and the knee-safe cue (first seeded form cue)
/// highlighted at the end. Scrollable, draggable, with a close
/// button. Read-only: opening/closing it never changes the workout.
Future<void> showHowToSheet(
  BuildContext context,
  rust.ExerciseDefinition exercise,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _HowToSheet(exercise: exercise),
  );
}

class _HowToSheet extends StatelessWidget {
  const _HowToSheet({required this.exercise});

  final rust.ExerciseDefinition exercise;

  @override
  Widget build(BuildContext context) {
    final guide =
        kExerciseGuides[exercise.svgPoseKey] ??
        kExerciseGuides[exercise.id] ??
        kCooldownGuides[exercise.svgPoseKey] ??
        kCooldownGuides[exercise.id];
    final holdLabel = kCooldownHoldLabels[exercise.id];
    final isCooldown = holdLabel != null;
    // Fallback chain: animated skeleton (pilot 10) > diagram.
    final skeletonPose =
        kSkeletonPoses[exercise.svgPoseKey] ?? kSkeletonPoses[exercise.id];
    final theme = Theme.of(context);
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: SafeArea(
        child: SingleChildScrollView(
          key: const ValueKey('howto-sheet'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      exercise.name,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('howto-close'),
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (skeletonPose != null)
                ExerciseSkeleton(
                  key: const ValueKey('howto-diagram'),
                  exercise: exercise,
                  pose: skeletonPose,
                )
              else
                ExerciseDiagram(
                  key: const ValueKey('howto-diagram'),
                  exercise: exercise,
                ),
              // The variant note describes the *diagram's* mismatch;
              // a skeleton is authored to IronDial's setup, so the
              // note is suppressed when one replaces the diagram.
              if (skeletonPose == null &&
                  guide?.diagramVariantNote != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Diagram may show a variant — follow the steps '
                  'for our setup. ${guide!.diagramVariantNote}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 12),
              Text(
                holdLabel ??
                    (guide == null
                        ? decodeTempo(
                            exercise.tempo,
                            eccentricVerb: 'Lower',
                            concentricVerb: 'Lift',
                          )
                        : decodeTempo(
                            exercise.tempo,
                            eccentricVerb: guide.eccentricVerb,
                            concentricVerb: guide.concentricVerb,
                          )),
                key: const ValueKey('howto-tempo'),
                style: theme.textTheme.titleSmall,
              ),
              if (guide != null) ...[
                _section(context, 'Setup', [
                  for (var i = 0; i < guide.setup.length; i++)
                    '${i + 1}. ${guide.setup[i]}',
                ]),
                _section(context, 'Do', [
                  for (var i = 0; i < guide.steps.length; i++)
                    '${i + 1}. ${guide.steps[i]}',
                ]),
                _section(context, 'Breathe', [guide.breathe]),
                _section(context, 'Common mistakes', guide.mistakes),
              ],
              if (exercise.formCues.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  key: const ValueKey('howto-knee-cue'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        isCooldown ? 'Form cue' : 'Knee-safe cue',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(exercise.formCues.first),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('howto-close-bottom'),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String title, List<String> lines) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          for (final line in lines) ...[Text(line), const SizedBox(height: 4)],
        ],
      ),
    );
  }
}
