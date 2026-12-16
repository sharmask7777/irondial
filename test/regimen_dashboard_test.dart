import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:material_ui/material_ui.dart' show FilledButton, ListTile;

import 'fake_irondial_repository.dart';

Widget _testApp(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    child: const IronDialApp(),
  );
}

Future<void> _pumpFrames(WidgetTester tester, [int times = 16]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _openPicker(WidgetTester tester) async {
  final change = find.byKey(const ValueKey('change-workout'));
  await tester.ensureVisible(change);
  await tester.pumpAndSettle();
  await tester.tap(change);
  await tester.pumpAndSettle();
}

Future<void> _chooseWorkout(WidgetTester tester, String templateId) async {
  final tile = find.byKey(ValueKey('workout-option-$templateId'));
  await tester.ensureVisible(tile);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

Map<rust.MuscleGroup, rust.RecoveryZone> _zones([
  Map<rust.MuscleGroup, rust.RecoveryZone> overrides = const {},
]) => {
  for (final group in rust.MuscleGroup.values) group: rust.RecoveryZone.ready,
  ...overrides,
};

/// Fake whose recovery map is fully controllable per test.
class _RecoveryFake extends FakeIronDialRepository {
  _RecoveryFake(this.zones);

  final Map<rust.MuscleGroup, rust.RecoveryZone> zones;

  @override
  Future<Map<rust.MuscleGroup, rust.RecoveryZone>> recoveryMap() async => zones;
}

rust.WorkoutSession _completed(
  String id,
  String templateId,
  DateTime endedAt,
) => rust.WorkoutSession(
  id: id,
  templateId: templateId,
  startedAt: endedAt.subtract(const Duration(hours: 1)),
  endedAt: endedAt,
  weekNumber: 1,
  isDeload: false,
  isExpress: false,
  totalVolumeLbs: 0,
);

Finder _inTile(String templateId, String text) => find.descendant(
  of: find.byKey(ValueKey('workout-option-$templateId')),
  matching: find.textContaining(text),
);

void main() {
  testWidgets(
    'picker lists rotation in order with next-up chip, recency, freshness',
    (tester) async {
      final fake = FakeIronDialRepository();
      final now = DateTime.now();
      // Most recent completed in-rotation session is pull_a today ->
      // next up is push_b. push_b completed 3 days ago, pull_b yesterday.
      fake.sessions.addAll([
        _completed(
          's-pull-a',
          'pull_a',
          DateTime(now.year, now.month, now.day, 0, 1),
        ),
        _completed(
          's-pull-b',
          'pull_b',
          DateTime(now.year, now.month, now.day - 1, 12),
        ),
        _completed(
          's-push-b',
          'push_b',
          DateTime(now.year, now.month, now.day - 3, 12),
        ),
      ]);
      await tester.pumpWidget(_testApp(fake));
      await tester.pumpAndSettle();

      expect(find.text('Next up: Push B'), findsOneWidget);
      expect(find.textContaining('Day 4'), findsWidgets);

      await _openPicker(tester);
      final tiles = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((tile) => (tile.key as ValueKey<String>?)?.value)
          .whereType<String>()
          .toList();
      expect(tiles, [
        'workout-option-push_a',
        'workout-option-pull_a',
        'workout-option-push_b',
        'workout-option-pull_b',
      ]);

      // Next up chip only on the computed next-up template.
      expect(_inTile('push_b', 'Next up'), findsOneWidget);
      expect(_inTile('push_a', 'Next up'), findsNothing);
      expect(_inTile('pull_a', 'Next up'), findsNothing);
      expect(_inTile('pull_b', 'Next up'), findsNothing);

      // Calendar day labels and titles.
      expect(_inTile('push_a', 'Day 1'), findsOneWidget);
      expect(_inTile('pull_a', 'Day 2'), findsOneWidget);
      expect(_inTile('push_b', 'Day 4'), findsOneWidget);
      expect(_inTile('pull_b', 'Day 5'), findsOneWidget);
      expect(_inTile('push_a', 'Push A'), findsOneWidget);
      expect(_inTile('pull_b', 'Pull B'), findsOneWidget);

      // Last-completed recency labels.
      expect(_inTile('push_a', 'Never'), findsOneWidget);
      expect(_inTile('pull_a', 'Today'), findsOneWidget);
      expect(_inTile('pull_b', 'Yesterday'), findsOneWidget);
      expect(_inTile('push_b', '3 days ago'), findsOneWidget);

      // Current selection is highlighted: default selection is next-up.
      expect(
        tester
            .widget<ListTile>(
              find.byKey(const ValueKey('workout-option-push_b')),
            )
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<ListTile>(
              find.byKey(const ValueKey('workout-option-pull_a')),
            )
            .selected,
        isFalse,
      );

      // Freshness chips from the worst primary-muscle recovery zone
      // (fake default: chestMid fatigued, lats recovering, rest ready).
      expect(_inTile('push_a', 'Fatigued'), findsOneWidget);
      expect(_inTile('pull_a', 'Fresh'), findsOneWidget);
      expect(_inTile('push_b', 'Fatigued'), findsOneWidget);
      expect(_inTile('pull_b', 'Fresh'), findsOneWidget);
    },
  );

  testWidgets(
    'selecting Pull A updates hero provider/fetch and Reset restores',
    (tester) async {
      final fake = FakeIronDialRepository();
      await tester.pumpWidget(_testApp(fake));
      await tester.pumpAndSettle();

      expect(find.text('Next up: Push A'), findsOneWidget);
      expect(find.byKey(const ValueKey('regimen-reset')), findsNothing);

      await _openPicker(tester);
      await _chooseWorkout(tester, 'pull_a');

      expect(fake.recordedTemplateIds, contains('pull_a'));
      expect(find.textContaining('Day 2: Pull A'), findsOneWidget);
      expect(find.textContaining('Changed for today: Pull A'), findsOneWidget);
      expect(find.byKey(const ValueKey('regimen-reset')), findsOneWidget);
      // Pull A primaries are all ready in the fake map: no warning.
      expect(find.byKey(const ValueKey('freshness-warning')), findsNothing);

      await tester.ensureVisible(find.byKey(const ValueKey('regimen-reset')));
      await tester.tap(find.byKey(const ValueKey('regimen-reset')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Day 1: Push A'), findsOneWidget);
      expect(find.text('Next up: Push A'), findsOneWidget);
      expect(find.byKey(const ValueKey('regimen-reset')), findsNothing);
      expect(find.textContaining('Changed for today'), findsNothing);
    },
  );

  testWidgets('Start logs the chosen templateId and clears the override', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await _openPicker(tester);
    await _chooseWorkout(tester, 'pull_a');

    await tester.ensureVisible(find.byKey(const ValueKey('start-workout')));
    await tester.tap(find.byKey(const ValueKey('start-workout')));
    await _pumpFrames(tester);

    expect(fake.sessions, hasLength(1));
    expect(fake.sessions.single.templateId, 'pull_a');
  });

  testWidgets('extra lower body hidden unless enabled, shown with disclaimer', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await _openPicker(tester);
    expect(
      find.byKey(const ValueKey('workout-option-lower_body_kneesafe')),
      findsNothing,
    );
    expect(find.text('Lower Body (Knee-Safe)'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    final enabled = FakeIronDialRepository()
      ..updateSettings(includeLowerBodyDay: true);
    await tester.pumpWidget(_testApp(enabled));
    await tester.pumpAndSettle();
    await _openPicker(tester);

    expect(
      find.byKey(const ValueKey('workout-option-lower_body_kneesafe')),
      findsOneWidget,
    );
    expect(
      _inTile(
        'lower_body_kneesafe',
        'Avoids loaded knee flexion; does not train quads/hamstrings '
            'through range; not a leg day or rehab substitute',
      ),
      findsOneWidget,
    );
    expect(
      _inTile('lower_body_kneesafe', 'Does not advance rotation'),
      findsOneWidget,
    );
    expect(_inTile('lower_body_kneesafe', 'Day '), findsNothing);

    await _chooseWorkout(tester, 'lower_body_kneesafe');
    expect(
      find.textContaining('Changed for today: Lower Body (Knee-Safe)'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('lower-body-disclaimer')), findsOneWidget);
  });

  testWidgets('freshness warning follows an overridden displayed template', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await _openPicker(tester);
    await _chooseWorkout(tester, 'pull_b');
    expect(find.byKey(const ValueKey('freshness-warning')), findsNothing);

    await _openPicker(tester);
    await _chooseWorkout(tester, 'push_b');
    final warning = find.byKey(const ValueKey('freshness-warning'));
    expect(warning, findsOneWidget);
    expect(
      find.descendant(
        of: warning,
        matching: find.text(
          'Chest Mid trained <24h ago — Push B may recover better. '
          'You can still start.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('start-workout')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('freshness warning for fatigued primary muscle, Start enabled', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    final warning = find.byKey(const ValueKey('freshness-warning'));
    expect(warning, findsOneWidget);
    expect(
      find.descendant(
        of: warning,
        matching: find.text(
          'Chest Mid trained <24h ago — Push A may recover better. '
          'You can still start.',
        ),
      ),
      findsOneWidget,
    );
    final start = tester.widget<FilledButton>(
      find.byKey(const ValueKey('start-workout')),
    );
    expect(start.onPressed, isNotNull);
  });

  testWidgets('recovering primary muscle shows <48h warning', (tester) async {
    final fake = _RecoveryFake(
      _zones({rust.MuscleGroup.chestMid: rust.RecoveryZone.recovering}),
    );
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    final warning = find.byKey(const ValueKey('freshness-warning'));
    expect(warning, findsOneWidget);
    expect(
      find.descendant(
        of: warning,
        matching: find.text(
          'Chest Mid trained <48h ago — Push A may recover better. '
          'You can still start.',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('optional calf fatigue does not warn on Pull B', (tester) async {
    final fake = _RecoveryFake(
      _zones({rust.MuscleGroup.calves: rust.RecoveryZone.fatigued}),
    )..todayTemplateId = 'pull_b';
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    expect(find.textContaining('Day 5: Pull B'), findsOneWidget);
    expect(find.byKey(const ValueKey('freshness-warning')), findsNothing);
  });

  testWidgets('stale selection resets to null instead of erroring', (
    tester,
  ) async {
    final fake = FakeIronDialRepository()
      ..updateSettings(includeLowerBodyDay: true);
    final container = ProviderContainer(
      overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const IronDialApp(),
      ),
    );
    await tester.pumpAndSettle();

    await _openPicker(tester);
    await _chooseWorkout(tester, 'lower_body_kneesafe');
    expect(
      find.textContaining('Changed for today: Lower Body (Knee-Safe)'),
      findsOneWidget,
    );

    // Simulate the toggle being turned off (e.g. from Settings while the
    // dashboard sits offstage): the stale extra selection must reset to
    // next-up instead of showing a bridge error.
    fake.updateSettings(includeLowerBodyDay: false);
    container.invalidate(settingsProvider);
    await tester.pumpAndSettle();

    expect(find.textContaining('Recommendation error'), findsNothing);
    expect(find.textContaining('Day 1: Push A'), findsOneWidget);
    expect(find.text('Next up: Push A'), findsOneWidget);
    expect(find.byKey(const ValueKey('regimen-reset')), findsNothing);
  });
}
