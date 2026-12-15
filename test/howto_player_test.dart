import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/repository.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_irondial_repository.dart';

Widget _testApp(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    child: const IronDialApp(),
  );
}

/// Bounded pumping without pumpAndSettle: the player has a 1s tick
/// and the diagram crossfade never settles.
Future<void> _pumpFrames(WidgetTester tester, [int times = 14]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _startWorkout(WidgetTester tester) async {
  await tester.tap(find.text('Start Workout'));
  await _pumpFrames(tester);
}

void main() {
  testWidgets('How to button on player opens sheet with guide sections', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await _startWorkout(tester);

    expect(find.byKey(const ValueKey('howto-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('howto-button')));
    await _pumpFrames(tester);

    expect(find.byKey(const ValueKey('howto-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('howto-diagram')), findsOneWidget);
    expect(find.text('Setup'), findsWidgets);
    expect(find.text('Do'), findsWidgets);
    expect(find.text('Breathe'), findsWidgets);
    expect(find.text('Common mistakes'), findsWidgets);
    // First form cue of flat_db_press from the fake catalog.
    expect(find.text('Feet flat and relaxed; zero leg drive.'), findsWidgets);
    // A mistake line from the flat_db_press guide.
    expect(find.textContaining('Bouncing the dumbbells'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('howto-close')));
    await _pumpFrames(tester, 8);
    expect(find.byKey(const ValueKey('howto-sheet')), findsNothing);
  });

  testWidgets('swap-sheet info icon opens candidate sheet without selecting', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await _startWorkout(tester);

    await tester.tap(find.byKey(const ValueKey('swap-button')));
    await _pumpFrames(tester);

    final infoKey = const ValueKey('howto-swap-incline_db_press');
    expect(find.byKey(infoKey), findsOneWidget);
    await tester.tap(find.byKey(infoKey));
    await _pumpFrames(tester);

    // Sheet over sheet: candidate's how-to is visible...
    expect(find.byKey(const ValueKey('howto-sheet')), findsOneWidget);
    expect(find.text('Incline Dumbbell Bench Press'), findsWidgets);
    expect(
      find.text('Lock upper back into 30° pad; feet relaxed.'),
      findsWidgets,
    );

    // ...closing it returns to the swap sheet without applying a swap.
    await tester.tap(find.byKey(const ValueKey('howto-close')));
    await _pumpFrames(tester, 8);
    expect(find.byKey(const ValueKey('howto-sheet')), findsNothing);

    // Current exercise is still the flat press on the player card.
    // (The setup card sits above the swap sheet; close the swap sheet
    // via barrier tap at the top, then check the card title.)
    await tester.tapAt(const Offset(400, 40));
    await _pumpFrames(tester, 8);
    expect(find.text('Flat Dumbbell Bench Press'), findsWidgets);
    expect(find.text('Incline Dumbbell Bench Press'), findsNothing);
  });

  testWidgets('settings credits row opens sheet with license strings', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    final creditsRow = find.byKey(const ValueKey('credits-row'));
    for (var i = 0; i < 24 && creditsRow.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.ensureVisible(creditsRow);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(creditsRow);
    await _pumpFrames(tester);

    expect(find.byKey(const ValueKey('credits-sheet')), findsOneWidget);
    expect(find.textContaining('Everkinetic'), findsWidgets);
    expect(find.textContaining('CC BY-SA'), findsWidgets);
    expect(
      find.textContaining('Original diagrams by IronDial contributors'),
      findsWidgets,
    );
  });
}
