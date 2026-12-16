import '../src/rust/api.dart' as rust;

/// Shared disclaimer for the opt-in Lower Body (Knee-Safe) extra day,
/// shown in the dashboard hero/picker and workout player.
const lowerBodyDisclaimer =
    'Avoids loaded knee flexion; does not train quads/hamstrings through '
    'range; not a leg day or rehab substitute';

/// Pure regimen helpers shared by the dashboard day picker, freshness
/// warnings, and Settings → Regimen editor. Kept free of Flutter/state
/// dependencies so every ordering/date rule is unit-testable and the
/// UI only renders these results.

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

/// Non-extra templates of [splitMode] in seed `(dayOrder, id)` order.
List<rust.WorkoutTemplate> _seedTemplates(
  List<rust.WorkoutTemplate> templates,
  rust.SplitMode splitMode,
) {
  final active =
      [
        for (final template in templates)
          if (!template.isExtra && template.splitMode == splitMode) template,
      ]..sort((a, b) {
        final byDay = a.dayOrder.compareTo(b.dayOrder);
        return byDay != 0 ? byDay : a.id.compareTo(b.id);
      });
  return active;
}

/// Effective rotation order for [splitMode]: IDs from [rotationOrder]
/// filtered to the active split (unknown/duplicate/other-split/extra
/// ids ignored), followed by any active-split templates missing from
/// it in seed `(dayOrder, id)` order.
List<String> _effectiveIds(
  List<rust.WorkoutTemplate> templates,
  rust.SplitMode splitMode,
  List<String> storedOrder,
) {
  final remaining = _seedTemplates(templates, splitMode);
  final ids = <String>[];
  for (final id in storedOrder) {
    final index = remaining.indexWhere((template) => template.id == id);
    if (index >= 0) {
      ids.add(remaining.removeAt(index).id);
    }
  }
  for (final template in remaining) {
    ids.add(template.id);
  }
  return ids;
}

rust.SplitMode _otherSplit(rust.SplitMode splitMode) =>
    splitMode == rust.SplitMode.fourDay
    ? rust.SplitMode.threeDay
    : rust.SplitMode.fourDay;

/// Non-extra templates of [splitMode] in effective rotation order:
/// [rotationOrder] filtered to that split (stale/duplicate/extra ids
/// ignored), followed by missing templates in seed `(dayOrder, id)`
/// order. Empty [rotationOrder] yields seed order.
List<rust.WorkoutTemplate> orderedRotationTemplates({
  required List<rust.WorkoutTemplate> templates,
  required rust.SplitMode splitMode,
  required List<String> rotationOrder,
}) {
  final remaining = _seedTemplates(templates, splitMode);
  final ordered = <rust.WorkoutTemplate>[];
  for (final id in rotationOrder) {
    final index = remaining.indexWhere((template) => template.id == id);
    if (index >= 0) {
      ordered.add(remaining.removeAt(index));
    }
  }
  ordered.addAll(remaining);
  return ordered;
}

/// Extra templates visible in the picker: none while the opt-in
/// toggle is off, otherwise all seeded extras in template-list order.
List<rust.WorkoutTemplate> visibleExtraTemplates({
  required List<rust.WorkoutTemplate> templates,
  required bool includeLowerBodyDay,
}) {
  if (!includeLowerBodyDay) return <rust.WorkoutTemplate>[];
  return [
    for (final template in templates)
      if (template.isExtra) template,
  ];
}

/// Move [templateId] by [delta] positions within its active split's
/// effective rotation order, returning the full canonical non-extra
/// list (active split effective order followed by the other split's
/// effective order, preserving its relative order). Boundary moves,
/// zero deltas, and ids outside the active split are no-ops that
/// still return the canonical list.
List<String> reorderRotationOrder({
  required List<rust.WorkoutTemplate> allTemplates,
  required rust.SplitMode splitMode,
  required List<String> storedOrder,
  required String templateId,
  required int delta,
}) {
  final activeIds = _effectiveIds(allTemplates, splitMode, storedOrder);
  final otherIds = _effectiveIds(
    allTemplates,
    _otherSplit(splitMode),
    storedOrder,
  );
  final index = activeIds.indexOf(templateId);
  if (index < 0) return [...activeIds, ...otherIds];
  final target = index + delta;
  if (target < 0 || target >= activeIds.length || target == index) {
    return [...activeIds, ...otherIds];
  }
  final reordered = List<String>.of(activeIds);
  final moved = reordered[index];
  reordered[index] = reordered[target];
  reordered[target] = moved;
  return [...reordered, ...otherIds];
}

/// Reset the active split to its default seed order while preserving
/// the other split's effective relative order from [storedOrder].
/// Returns the full canonical non-extra id list (active seed order
/// followed by the other split's effective order).
List<String> resetRotationOrderForSplit({
  required List<rust.WorkoutTemplate> allTemplates,
  required rust.SplitMode splitMode,
  required List<String> storedOrder,
}) {
  final activeSeed = [
    for (final template in _seedTemplates(allTemplates, splitMode)) template.id,
  ];
  final otherIds = _effectiveIds(
    allTemplates,
    _otherSplit(splitMode),
    storedOrder,
  );
  return [...activeSeed, ...otherIds];
}

/// Relative calendar-day label for a completed session timestamp:
/// `Never` when null, otherwise `Today`, `Yesterday`, or
/// `N days ago` based on local calendar dates (not 24-hour windows),
/// so a just-before-midnight session reads `Yesterday` after midnight.
String relativeDayLabel(DateTime? completedAt, DateTime now) {
  if (completedAt == null) return 'Never';
  final completed = completedAt.toLocal();
  final current = now.toLocal();
  // UTC-midnight date-only arithmetic avoids DST 23/25-hour days.
  final completedDate = DateTime.utc(
    completed.year,
    completed.month,
    completed.day,
  );
  final currentDate = DateTime.utc(current.year, current.month, current.day);
  final days = currentDate.difference(completedDate).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return '$days days ago';
}

int _zoneRank(rust.RecoveryZone zone) => switch (zone) {
  rust.RecoveryZone.fatigued => 2,
  rust.RecoveryZone.recovering => 1,
  rust.RecoveryZone.ready => 0,
};

/// First worst-zone primary muscle over the template's non-optional
/// planned exercises, iterating in template planned order then each
/// exercise's primary-muscle catalog order. Optional exercises (e.g.
/// the Pull B opt-in calf raise) are excluded.
({rust.MuscleGroup? muscle, rust.RecoveryZone zone}) _worstPrimaryZone({
  required rust.WorkoutTemplate template,
  required List<rust.ExerciseDefinition> exercises,
  required Map<rust.MuscleGroup, rust.RecoveryZone> zones,
}) {
  var worstMuscle = null as rust.MuscleGroup?;
  var worstZone = rust.RecoveryZone.ready;
  var worstRank = 0;
  for (final planned in template.planned) {
    if (planned.isOptional) continue;
    rust.ExerciseDefinition? definition;
    for (final exercise in exercises) {
      if (exercise.id == planned.exerciseId) {
        definition = exercise;
        break;
      }
    }
    if (definition == null) continue;
    for (final muscle in definition.primaryMuscles) {
      final zone = zones[muscle] ?? rust.RecoveryZone.ready;
      final rank = _zoneRank(zone);
      if (rank > worstRank) {
        worstRank = rank;
        worstZone = zone;
        worstMuscle = muscle;
      }
    }
  }
  return (muscle: worstMuscle, zone: worstZone);
}

/// Worst recovery zone among the primary muscles of [template]'s
/// non-optional planned exercises (`Fatigued` > `Recovering` >
/// `Ready`); `Ready` when the template has no matched primaries.
rust.RecoveryZone templateRecoveryZone({
  required rust.WorkoutTemplate template,
  required List<rust.ExerciseDefinition> exercises,
  required Map<rust.MuscleGroup, rust.RecoveryZone> zones,
}) => _worstPrimaryZone(
  template: template,
  exercises: exercises,
  zones: zones,
).zone;

/// Non-blocking freshness warning for [template]: returns the worst
/// primary muscle/zone only when that zone is `Recovering` or
/// `Fatigued`, and null when everything is `Ready` (or there are no
/// matched primary muscles). Uses the existing recovery map only.
({rust.MuscleGroup muscle, rust.RecoveryZone zone})? templateFreshnessWarning({
  required rust.WorkoutTemplate template,
  required List<rust.ExerciseDefinition> exercises,
  required Map<rust.MuscleGroup, rust.RecoveryZone> zones,
}) {
  final worst = _worstPrimaryZone(
    template: template,
    exercises: exercises,
    zones: zones,
  );
  final muscle = worst.muscle;
  if (worst.zone == rust.RecoveryZone.ready || muscle == null) return null;
  return (muscle: muscle, zone: worst.zone);
}
