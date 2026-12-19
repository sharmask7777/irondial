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
