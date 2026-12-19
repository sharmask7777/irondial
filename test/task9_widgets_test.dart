import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/features/history/history_screen.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/widgets/powerbell_dial.dart';
import 'package:irondial/widgets/rest_timer_drawer.dart';
// Flutter 3.50: material_ui replaces flutter/material (see pubspec).
import 'package:material_ui/material_ui.dart';

import 'fake_irondial_repository.dart';

class _DialHarness extends StatefulWidget {
  const _DialHarness({required this.onChanged});
  final ValueChanged<double> onChanged;

  @override
  State<_DialHarness> createState() => _DialHarnessState();
}

class _DialHarnessState extends State<_DialHarness> {
  double value = 20.0;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: PowerBellDial(
          value: value,
          onChanged: (v) {
            widget.onChanged(v);
            setState(() => value = v);
          },
        ),
      ),
    );
  }
}

void main() {
  testWidgets('dial stepper only emits increments values', (tester) async {
    final emitted = <double>[];
    await tester.pumpWidget(_DialHarness(onChanged: emitted.add));

    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byKey(const ValueKey('dial-plus')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('dial-plus')));
    await tester.pump();
    expect(emitted, [22.5, 25.0]);

    await tester.tap(find.byKey(const ValueKey('dial-minus')));
    await tester.pump();
    expect(emitted, [22.5, 25.0, 22.5]);

    // Tapping a notch emits exactly that notch.
    await tester.ensureVisible(find.byKey(const ValueKey('dial-notch-30.0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('dial-notch-30.0')));
    await tester.pump();
    expect(emitted.last, 30.0);

    const increments = PowerBellDial.defaultIncrements;
    expect(emitted.every(increments.contains), isTrue);
    expect(increments.length, 15);
  });

  testWidgets('rest timer counts down and completes', (tester) async {
    var completed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RestTimerDrawer(
            durationSeconds: 2,
            nextUpText: 'Next: Chest Dips',
            onComplete: () => completed++,
            onSkip: () {},
          ),
        ),
      ),
    );
    expect(find.text('0:02'), findsOneWidget);
    expect(find.textContaining('Next: Chest Dips'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0:01'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0:00'), findsOneWidget);
    expect(completed, 1);
  });

  testWidgets('rest timer -15s/+15s adjust remaining', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RestTimerDrawer(
            durationSeconds: 60,
            nextUpText: 'Next: something',
            onComplete: () {},
            onSkip: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('rest-plus-15')));
    await tester.pump();
    expect(find.text('1:15'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rest-minus-15')));
    await tester.pump();
    expect(find.text('1:00'), findsOneWidget);
  });

  testWidgets('compact rest bar ring is 36x36 with 8px vertical padding', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RestTimerDrawer(
            durationSeconds: 120,
            nextUpText: 'Next Up: Set 2 of 4 · Flat Dumbbell Bench Press',
            onComplete: () {},
            onSkip: () {},
            compact: true,
            soundEnabled: false,
            hapticsEnabled: false,
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byKey(const ValueKey('rest-ring'))),
      const Size(36, 36),
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Padding &&
            widget.padding ==
                const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      findsOneWidget,
    );
    final nextUp = tester.widget<Text>(
      find.byKey(const ValueKey('rest-next-up')),
    );
    expect(nextUp.maxLines, 2);
    expect(nextUp.overflow, TextOverflow.ellipsis);
    expect(find.byKey(const ValueKey('rest-clock-text')), findsOneWidget);
    expect(find.byKey(const ValueKey('rest-skip')), findsOneWidget);
  });

  testWidgets('history action weights: csv outlined, json export filled', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
        child: const MaterialApp(home: HistoryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget(find.byKey(const ValueKey('export-csv'))),
      isA<OutlinedButton>(),
    );
    expect(
      tester.widget(find.byKey(const ValueKey('export-json'))),
      isA<FilledButton>(),
    );
    expect(
      tester.widget(find.byKey(const ValueKey('import-json'))),
      isA<OutlinedButton>(),
    );
  });
}
