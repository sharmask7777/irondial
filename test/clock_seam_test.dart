import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/clock.dart';
import 'package:irondial/providers/repository.dart';

import 'fake_irondial_repository.dart';

/// Scroll the visible ListView upward until [finder] exists, then
/// make sure it is on screen. The heatmap card is the third card in
/// the analytics lazy ListView, so it is below the fold initially.
Future<void> _scrollUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 24; i++) {
    if (finder.evaluate().isNotEmpty) {
      await tester.ensureVisible(finder.first);
      await tester.pump(const Duration(milliseconds: 50));
      return;
    }
    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Boots the app with the clock pinned to [now] and opens the
/// analytics heatmap card, which shows the pinned month.
Future<void> _openAnalyticsWithClock(WidgetTester tester, DateTime now) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ironDialRepositoryProvider.overrideWithValue(FakeIronDialRepository()),
        nowProvider.overrideWithValue(() => now),
      ],
      child: const IronDialApp(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Analytics'));
  await tester.pumpAndSettle();
  await _scrollUntilFound(
    tester,
    find.byKey(const ValueKey('heatmap-month-label')),
  );
}

void main() {
  testWidgets('analytics pins its month to nowProvider', (tester) async {
    await _openAnalyticsWithClock(tester, DateTime(2026, 12, 19));
    expect(find.text('December 2026'), findsOneWidget);
  });

  // Non-current date: the real clock can never render March 2025 when
  // this suite runs, so this fails if the heatmap reads DateTime.now().
  testWidgets('analytics month follows a non-current nowProvider date', (
    tester,
  ) async {
    await _openAnalyticsWithClock(tester, DateTime(2025, 3, 9));
    expect(find.text('March 2025'), findsOneWidget);
  });
}
