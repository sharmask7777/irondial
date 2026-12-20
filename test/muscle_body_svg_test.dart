import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:irondial/widgets/muscle_body_svg.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(
  WidgetTester tester, {
  ValueChanged<rust.MuscleGroup>? onTap,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        // EdgeInsets.all(32) matches the dashboard card's inner width
        // (390 - list padding 32 - card padding 32 = 326 pt).
        body: Padding(
          padding: const EdgeInsets.all(32),
          child: MuscleBodySvg(
            zones: const {
              rust.MuscleGroup.chestMid: rust.RecoveryZone.fatigued,
            },
            onMuscleTap: onTap,
          ),
        ),
      ),
    ),
  );
}

/// Keys of every tappable heatmap region currently in the tree. The
/// caption (`muscle-caption`) is a Text, not a GestureDetector, so it is
/// not part of the region set.
Set<String> _regionKeys(WidgetTester tester) {
  final regionKey = RegExp(r'^muscle-[a-zA-Z]+(-right)?$');
  return tester
      .widgetList<GestureDetector>(find.byType(GestureDetector))
      .map((gesture) => gesture.key)
      .whereType<ValueKey<String>>()
      .map((key) => key.value)
      .where(regionKey.hasMatch)
      .toSet();
}

/// Every expected front-view region: bilateral arm groups appear twice,
/// the first (viewer-left) region unsuffixed and its mirror `-right`.
const Set<String> _frontKeys = {
  'muscle-traps',
  'muscle-chestUpper',
  'muscle-chestMid',
  'muscle-chestLower',
  'muscle-core',
  'muscle-frontDelts',
  'muscle-frontDelts-right',
  'muscle-sideDelts',
  'muscle-sideDelts-right',
  'muscle-biceps',
  'muscle-biceps-right',
  'muscle-forearms',
  'muscle-forearms-right',
  'muscle-quads',
  'muscle-calves',
};

/// Back view: no core (it is the abs) and no biceps/front delts.
const Set<String> _backKeys = {
  'muscle-traps',
  'muscle-upperBack',
  'muscle-lats',
  'muscle-glutes',
  'muscle-hamstrings',
  'muscle-calves',
  'muscle-rearDelts',
  'muscle-rearDelts-right',
  'muscle-triceps',
  'muscle-triceps-right',
  'muscle-forearms',
  'muscle-forearms-right',
};

void main() {
  testWidgets('regions carry semantics and meet the 28pt hit minimum', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.bySemanticsLabel('Chest Mid · Fatigued'), findsOneWidget);
    for (final key in [
      'muscle-chestUpper',
      'muscle-chestMid',
      'muscle-core',
      'muscle-biceps',
    ]) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, greaterThanOrEqualTo(28), reason: key);
      expect(size.height, greaterThanOrEqualTo(28), reason: key);
    }
  });

  testWidgets('tapping a region reports its group', (tester) async {
    rust.MuscleGroup? tapped;
    await _pump(tester, onTap: (g) => tapped = g);
    await tester.tap(find.byKey(const ValueKey('muscle-chestMid')));
    expect(tapped, rust.MuscleGroup.chestMid);
  });

  testWidgets('front and back expose exactly the expected region keys', (
    tester,
  ) async {
    await _pump(tester);
    expect(_regionKeys(tester), _frontKeys);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(_regionKeys(tester), _backKeys);
  });

  testWidgets('every region meets the 28pt minimum in both views', (
    tester,
  ) async {
    await _pump(tester);
    for (final view in const ['Front', 'Back']) {
      if (view == 'Back') {
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();
      }
      for (final key in _regionKeys(tester)) {
        final size = tester.getSize(find.byKey(ValueKey(key)));
        expect(size.width, greaterThanOrEqualTo(28), reason: '$view $key');
        expect(size.height, greaterThanOrEqualTo(28), reason: '$view $key');
      }
    }
  });

  testWidgets('left and right biceps both report biceps', (tester) async {
    final tapped = <rust.MuscleGroup>[];
    await _pump(tester, onTap: tapped.add);
    await tester.tap(find.byKey(const ValueKey('muscle-biceps')));
    await tester.tap(find.byKey(const ValueKey('muscle-biceps-right')));
    expect(tapped, [rust.MuscleGroup.biceps, rust.MuscleGroup.biceps]);
  });

  testWidgets('back view shows back-only regions', (tester) async {
    await _pump(tester);
    expect(find.byKey(const ValueKey('muscle-upperBack')), findsNothing);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('muscle-upperBack')), findsOneWidget);
  });

  testWidgets('no overflow at 320pt width', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _pump(tester);
    expect(tester.takeException(), isNull);
  });
}
