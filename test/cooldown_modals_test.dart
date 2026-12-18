import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/cooldown_exercises.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/widgets/exercise_diagram.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_irondial_repository.dart';

Future<void> _pumpFrames(WidgetTester tester, [int times = 14]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('Cooldown stretch data & assets', () {
    test(
      'all 3 cooldown stretches have guides, hold labels, and SVG pairs',
      () {
        expect(kCooldownStretches, hasLength(3));
        for (final stretch in kCooldownStretches) {
          final id = stretch.exercise.id;
          final guide = kCooldownGuides[id];
          expect(guide, isNotNull, reason: 'missing guide for $id');
          expect(guide!.setup, isNotEmpty);
          expect(guide.steps, isNotEmpty);
          expect(guide.breathe, isNotEmpty);
          expect(guide.mistakes, isNotEmpty);
          expect(kCooldownHoldLabels[id], isNotNull);

          final asset = diagramAssetFor(stretch.exercise.svgPoseKey);
          expect(asset, isNotNull, reason: 'missing diagram asset for $id');
          expect(asset!.kind, DiagramAssetKind.pair);
          expect(asset.files, hasLength(2));
          for (final path in asset.files) {
            expect(
              File(path).existsSync(),
              isTrue,
              reason: 'missing SVG file $path',
            );
          }
        }
      },
    );
  });

  group('Cooldown checklist modals', () {
    testWidgets(
      'checkbox toggles independently while label and info button open HowToSheet',
      (tester) async {
        final fake = FakeIronDialRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
            child: const IronDialApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Start Workout'));
        await _pumpFrames(tester);

        // Open the Finish workout sheet via the workout menu.
        await tester.tap(find.byKey(const ValueKey('workout-menu')));
        await _pumpFrames(tester, 4);
        await tester.tap(find.text('Finish'));
        await _pumpFrames(tester);

        expect(find.text('Cooldown checklist'), findsOneWidget);

        // 1. Tapping checkbox toggles it without opening HowToSheet.
        final checkbox0 = tester.widget<Checkbox>(
          find.byKey(const ValueKey('cooldown-0')),
        );
        expect(checkbox0.value, isFalse);

        await tester.tap(find.byKey(const ValueKey('cooldown-0')));
        await _pumpFrames(tester, 4);

        final checkbox0After = tester.widget<Checkbox>(
          find.byKey(const ValueKey('cooldown-0')),
        );
        expect(checkbox0After.value, isTrue);
        expect(find.byKey(const ValueKey('howto-sheet')), findsNothing);

        // 2. Tapping info button opens HowToSheet for item 0.
        await tester.tap(find.byKey(const ValueKey('cooldown-howto-0')));
        await _pumpFrames(tester);

        expect(find.byKey(const ValueKey('howto-sheet')), findsOneWidget);
        expect(find.text('Assisted Lat Stretch (Dip Bar)'), findsOneWidget);
        expect(find.byKey(const ValueKey('howto-diagram')), findsOneWidget);
        expect(find.byKey(const ValueKey('howto-playpause')), findsOneWidget);
        expect(
          find.text('Hold 30s per side — steady nasal breathing'),
          findsOneWidget,
        );
        expect(find.text('Setup'), findsOneWidget);
        expect(find.text('Do'), findsOneWidget);
        expect(find.text('Breathe'), findsOneWidget);
        expect(find.text('Common mistakes'), findsOneWidget);
        expect(find.text('Form cue'), findsOneWidget);

        // Close modal.
        await tester.tap(find.byKey(const ValueKey('howto-close')));
        await _pumpFrames(tester, 8);
        expect(find.byKey(const ValueKey('howto-sheet')), findsNothing);

        // 3. Tapping label opens HowToSheet for item 1.
        await tester.tap(find.byKey(const ValueKey('cooldown-label-1')));
        await _pumpFrames(tester);

        expect(find.byKey(const ValueKey('howto-sheet')), findsOneWidget);
        expect(find.text('Seated Bench Thoracic Rotation'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('howto-close')));
        await _pumpFrames(tester, 8);

        // 4. Tapping info button opens HowToSheet for item 2.
        await tester.tap(find.byKey(const ValueKey('cooldown-howto-2')));
        await _pumpFrames(tester);

        expect(find.byKey(const ValueKey('howto-sheet')), findsOneWidget);
        expect(find.text('Wrist Flexor & Extensor Stretch'), findsOneWidget);
        expect(
          find.text('Hold 30s total (15s each position) — breathe steadily'),
          findsOneWidget,
        );
      },
    );
  });
}
