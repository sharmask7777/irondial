import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/regimen.dart';
import 'package:irondial/features/settings/settings_screen.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:material_ui/material_ui.dart';

import 'fake_irondial_repository.dart';

Future<ProviderContainer> _pumpSettings(
  WidgetTester tester,
  FakeIronDialRepository fake,
) async {
  final container = ProviderContainer(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: SettingsScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _scrollUntilFound(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    // Return to the top, then scan downward (settings is a lazy ListView).
    await tester.drag(find.byType(ListView).first, const Offset(0, 5000));
    await tester.pumpAndSettle();
  }
  for (var i = 0; i < 40; i++) {
    if (finder.evaluate().isNotEmpty) {
      await tester.ensureVisible(finder.first);
      await tester.pumpAndSettle();
      return;
    }
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
  }
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await _scrollUntilFound(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await _scrollUntilFound(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

List<String> _rowIds(WidgetTester tester) => tester
    .widgetList<Widget>(
      find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> && key.value.startsWith('rotation-row-');
      }),
    )
    .map(
      (widget) => (widget.key! as ValueKey<String>).value.substring(
        'rotation-row-'.length,
      ),
    )
    .toList();

Future<List<String>> _readRowOrder(
  WidgetTester tester, {
  required String anchor,
}) async {
  await _scrollUntilFound(tester, find.byKey(ValueKey('rotation-row-$anchor')));
  return _rowIds(tester);
}

void main() {
  testWidgets(
    'shows active 4-day rotation rows in seed order with boundaries',
    (tester) async {
      final fake = FakeIronDialRepository();
      await _pumpSettings(tester, fake);

      final explainer = find.text(
        'Rotation advances when you complete a session.',
      );
      await _scrollUntilFound(tester, explainer);
      expect(explainer, findsOneWidget);
      expect(await _readRowOrder(tester, anchor: 'pull_b'), [
        'push_a',
        'pull_a',
        'push_b',
        'pull_b',
      ]);

      // Day labels + titles are rendered for each row.
      expect(find.text('Day 1'), findsOneWidget);
      expect(find.text('Push A'), findsOneWidget);
      expect(find.text('Day 2'), findsOneWidget);
      expect(find.text('Pull A'), findsOneWidget);
      expect(find.text('Day 4'), findsOneWidget);
      expect(find.text('Push B'), findsOneWidget);
      expect(find.text('Day 5'), findsOneWidget);
      expect(find.text('Pull B'), findsOneWidget);

      final firstUp = tester.widget<IconButton>(
        find.byKey(const ValueKey('rotation-up-push_a')),
      );
      final firstDown = tester.widget<IconButton>(
        find.byKey(const ValueKey('rotation-down-push_a')),
      );
      final lastUp = tester.widget<IconButton>(
        find.byKey(const ValueKey('rotation-up-pull_b')),
      );
      final lastDown = tester.widget<IconButton>(
        find.byKey(const ValueKey('rotation-down-pull_b')),
      );
      expect(firstUp.onPressed, isNull);
      expect(firstDown.onPressed, isNotNull);
      expect(lastUp.onPressed, isNotNull);
      expect(lastDown.onPressed, isNull);

      // 48dp touch targets.
      for (final key in [
        'rotation-up-push_a',
        'rotation-down-push_a',
        'rotation-up-pull_b',
        'rotation-down-pull_b',
      ]) {
        final size = tester.getSize(find.byKey(ValueKey(key)));
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
    },
  );

  testWidgets('reorder updates displayed order immediately and saves canonical '
      'list, invalidating recommendation providers', (tester) async {
    final fake = FakeIronDialRepository();
    final container = await _pumpSettings(tester, fake);

    await container.read(settingsProvider.future);
    await container.read(todaysRecommendationProvider.future);
    await container.read(
      todaysRecommendationExpressProvider((false, false, false, null)).future,
    );
    container.listen(settingsProvider, (_, _) {});
    container.listen(todaysRecommendationProvider, (_, _) {});
    container.listen(
      todaysRecommendationExpressProvider((false, false, false, null)),
      (_, _) {},
    );
    await tester.pumpAndSettle();
    fake.recordedExpresses.clear();

    await _tapKey(tester, 'rotation-down-push_a');
    expect(await _readRowOrder(tester, anchor: 'pull_b'), [
      'pull_a',
      'push_a',
      'push_b',
      'pull_b',
    ]);

    await _tapKey(tester, 'settings-save');

    final saved = fake.savedSettingsHistory.single;
    expect(saved.rotationOrder, [
      'pull_a',
      'push_a',
      'push_b',
      'pull_b',
      'push_a_3day',
      'pull_a_3day',
      'full_upper_core',
    ]);
    expect(fake.settings.rotationOrder, saved.rotationOrder);
    // Both recommendation providers were invalidated and recomputed.
    expect(fake.recordedExpresses.length, greaterThanOrEqualTo(2));
  });

  testWidgets('reset restores active split seed order while preserving other '
      'split custom order', (tester) async {
    final fake = FakeIronDialRepository();
    fake.updateSettings(
      rotationOrder: const [
        'full_upper_core',
        'pull_b',
        'push_a',
        'pull_a',
        'push_b',
        'pull_a_3day',
        'push_a_3day',
      ],
    );
    await _pumpSettings(tester, fake);

    expect(await _readRowOrder(tester, anchor: 'pull_b'), [
      'pull_b',
      'push_a',
      'pull_a',
      'push_b',
    ]);
    await _tapKey(tester, 'reset-rotation');
    expect(await _readRowOrder(tester, anchor: 'pull_b'), [
      'push_a',
      'pull_a',
      'push_b',
      'pull_b',
    ]);

    await _tapKey(tester, 'settings-save');
    expect(fake.savedSettingsHistory.single.rotationOrder, [
      'push_a',
      'pull_a',
      'push_b',
      'pull_b',
      'full_upper_core',
      'pull_a_3day',
      'push_a_3day',
    ]);
  });

  testWidgets('switching split shows 3-day rows and preserves 4-day custom '
      'order when switching back', (tester) async {
    final fake = FakeIronDialRepository();
    await _pumpSettings(tester, fake);

    // Customize 4-day order first: move Push A down one slot.
    await _tapKey(tester, 'rotation-down-push_a');
    expect(await _readRowOrder(tester, anchor: 'pull_b'), [
      'pull_a',
      'push_a',
      'push_b',
      'pull_b',
    ]);

    await _tapText(tester, '3-Day');
    expect(await _readRowOrder(tester, anchor: 'full_upper_core'), [
      'push_a_3day',
      'pull_a_3day',
      'full_upper_core',
    ]);
    expect(find.text('Day 1'), findsOneWidget);
    expect(find.text('Day 2'), findsOneWidget);
    expect(find.text('Day 3'), findsOneWidget);
    expect(find.text('Pull A + Core'), findsOneWidget);
    expect(find.text('Full Upper + Core'), findsOneWidget);

    // Customize 3-day order: move Push A down one slot.
    await _tapKey(tester, 'rotation-down-push_a_3day');
    expect(await _readRowOrder(tester, anchor: 'full_upper_core'), [
      'pull_a_3day',
      'push_a_3day',
      'full_upper_core',
    ]);

    // Switch back to 4-day: its custom order is still preserved.
    await _tapText(tester, '4-Day');
    expect(await _readRowOrder(tester, anchor: 'pull_b'), [
      'pull_a',
      'push_a',
      'push_b',
      'pull_b',
    ]);

    await _tapKey(tester, 'settings-save');
    expect(fake.savedSettingsHistory.single.rotationOrder, [
      'pull_a_3day',
      'push_a_3day',
      'full_upper_core',
      'pull_a',
      'push_a',
      'push_b',
      'pull_b',
    ]);
  });

  testWidgets('Lower Body toggle defaults off, shows disclaimer, and saves '
      'includeLowerBodyDay true', (tester) async {
    final fake = FakeIronDialRepository();
    await _pumpSettings(tester, fake);

    final toggleFinder = find.byKey(const ValueKey('lower-body-toggle'));
    await _scrollUntilFound(tester, toggleFinder);
    final before = tester.widget<SwitchListTile>(toggleFinder);
    expect(before.value, isFalse);
    expect(before.title, isA<Text>());
    expect((before.title! as Text).data, 'Lower Body (Knee-Safe)');
    expect(find.text(lowerBodyDisclaimer), findsOneWidget);

    await tester.tap(toggleFinder);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggleFinder).value, isTrue);

    await _tapKey(tester, 'settings-save');
    expect(fake.savedSettingsHistory.single.includeLowerBodyDay, isTrue);
  });

  testWidgets('optional calf label notes knee-flexed opt-in and untouched '
      'regimen values persist unchanged', (tester) async {
    final fake = FakeIronDialRepository();
    const loadedOrder = [
      'pull_b',
      'push_a',
      'pull_a',
      'push_b',
      'full_upper_core',
      'pull_a_3day',
      'push_a_3day',
    ];
    fake.updateSettings(rotationOrder: loadedOrder, includeLowerBodyDay: true);
    await _pumpSettings(tester, fake);

    expect(
      find.text('Include optional Seated Calf Raise (knee-flexed, opt-in)'),
      findsOneWidget,
    );
    expect(await _readRowOrder(tester, anchor: 'pull_b'), [
      'pull_b',
      'push_a',
      'pull_a',
      'push_b',
    ]);

    await _tapKey(tester, 'settings-save');
    final saved = fake.savedSettingsHistory.single;
    expect(saved.rotationOrder, loadedOrder);
    expect(saved.includeLowerBodyDay, isTrue);
    expect(saved.splitMode, rust.SplitMode.fourDay);
  });

  testWidgets('bodyweight warning appears only after editing', (tester) async {
    final fake = FakeIronDialRepository();
    final base = fake.settings;
    fake.settings = rust.UserSettings(
      unit: base.unit,
      bodyweightLbs: 0,
      splitMode: base.splitMode,
      expressModeDefault: base.expressModeDefault,
      includeOptionalCalves: base.includeOptionalCalves,
      deloadFrequencyWeeks: base.deloadFrequencyWeeks,
      hapticsEnabled: base.hapticsEnabled,
      soundEnabled: base.soundEnabled,
      restCompoundSec: base.restCompoundSec,
      restIsolationSec: base.restIsolationSec,
      dialIncrementsLbs: base.dialIncrementsLbs,
      sleepTargetMinutes: base.sleepTargetMinutes,
      rotationOrder: base.rotationOrder,
      includeLowerBodyDay: base.includeLowerBodyDay,
    );
    await _pumpSettings(tester, fake);
    expect(find.byKey(const ValueKey('bodyweight-warning')), findsNothing);
    // The loaded editor text is already '0'; enter a different
    // spelling of zero so onChanged fires exactly like a user edit.
    await tester.enterText(
      find.byKey(const ValueKey('bodyweight-field')),
      '0.0',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bodyweight-warning')), findsOneWidget);
  });

  testWidgets('section titles are grouped in cards', (tester) async {
    await _pumpSettings(tester, FakeIronDialRepository());
    for (final title in [
      'Weight unit',
      'Sleep',
      'Split',
      'Regimen',
      'Lower Body',
      'Deload',
    ]) {
      // The settings list is lazy, so later sections only exist once
      // scrolled into view.
      final titleFinder = find.text(title);
      await _scrollUntilFound(tester, titleFinder);
      expect(
        find.ancestor(of: titleFinder, matching: find.byType(Card)),
        findsOneWidget,
        reason: title,
      );
    }
  });

  testWidgets('settings lays out at 1.5x text scale on a 320x700 screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        ironDialRepositoryProvider.overrideWithValue(FakeIronDialRepository()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(320, 700),
              textScaler: TextScaler.linear(1.5),
            ),
            child: SettingsScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The settings list is lazy: walk it to the end so every section
    // lays out at 1.5x, not just the first screenful.
    for (var i = 0; i < 40; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      final exception = tester.takeException();
      expect(exception, isNull, reason: 'scroll step $i: $exception');
    }
  });
}
