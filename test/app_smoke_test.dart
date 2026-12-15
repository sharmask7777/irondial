import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/app/router.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/repository.dart';

import 'fake_irondial_repository.dart';

Widget _testApp(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    child: const IronDialApp(),
  );
}

Future<void> _pumpFrames(WidgetTester tester, [int times = 12]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('app boots with fake repository and switches tabs', (
    tester,
  ) async {
    await tester.pumpWidget(_testApp(FakeIronDialRepository()));
    await tester.pumpAndSettle();

    // Real dashboard hero (Task 9) for the fake push_a template.
    expect(find.textContaining('Day 1'), findsOneWidget);
    expect(find.text('Start Workout'), findsOneWidget);

    // Scroll the dashboard to the bottom nav tab bar is always
    // visible; switching tabs shows the real Task 10 screens.
    await tester.tap(find.text('Analytics'));
    await tester.pumpAndSettle();
    expect(find.text('Weekly muscle volume'), findsOneWidget);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Export JSON'), findsOneWidget);

    await tester.tap(find.text('Tracker'));
    await tester.pumpAndSettle();
    expect(find.text('training + check-ins'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Weight unit'), findsOneWidget);

    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Day 1'), findsOneWidget);
  });

  testWidgets('workout route is full-screen player', (tester) async {
    final container = ProviderContainer(
      overrides: [
        ironDialRepositoryProvider.overrideWithValue(FakeIronDialRepository()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const IronDialApp(),
      ),
    );
    await tester.pumpAndSettle();

    container.read(routerProvider).go('/workout/session-42');
    // Player runs a 1s elapsed tick: never pumpAndSettle here.
    await _pumpFrames(tester);

    expect(find.text('Flat Dumbbell Bench Press'), findsWidgets);
    // Full-screen: no bottom navigation bar on this route.
    expect(find.text('Analytics'), findsNothing);

    await tester.tap(find.byTooltip('Discard and leave'));
    await _pumpFrames(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('Day 1'), findsWidgets);
  });
}
