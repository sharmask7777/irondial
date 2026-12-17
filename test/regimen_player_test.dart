import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/app/router.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:material_ui/material_ui.dart' show AppBar;

import 'fake_irondial_repository.dart';

const _disclaimer =
    'Avoids loaded knee flexion; does not train quads/hamstrings through '
    'range; not a leg day or rehab substitute';

Widget _testApp(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    child: const IronDialApp(),
  );
}

/// Pump a bounded number of frames without [pumpAndSettle]: the
/// workout player runs a 1s elapsed/rest tick, which never settles.
Future<void> _pumpFrames(WidgetTester tester, [int times = 16]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _scrollPlayerUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 10 && finder.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(ListView).at(1), const Offset(0, -250));
    await _pumpFrames(tester, 3);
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

/// Pump the app, then navigate directly to the player route with
/// [location]. Dashboard recommendation calls from the initial pump
/// are cleared first so `recorded*` lists only reflect player calls.
Future<ProviderContainer> _openPlayerRoute(
  WidgetTester tester,
  FakeIronDialRepository fake,
  String location,
) async {
  final container = ProviderContainer(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const IronDialApp()),
  );
  await tester.pumpAndSettle();
  fake.recordedTemplateIds.clear();
  fake.recordedExpresses.clear();
  fake.recordedForceDeloads.clear();
  fake.recordedVolumeTrims.clear();
  container.read(routerProvider).go(location);
  await _pumpFrames(tester);
  return container;
}

rust.WorkoutSession _session(
  String id,
  String templateId, {
  DateTime? startedAt,
  DateTime? endedAt,
}) {
  final start = startedAt ?? DateTime.now().toUtc();
  return rust.WorkoutSession(
    id: id,
    templateId: templateId,
    startedAt: start,
    endedAt: endedAt,
    weekNumber: 1,
    isDeload: false,
    isExpress: false,
    totalVolumeLbs: 0,
  );
}

void main() {
  testWidgets(
    'starting chosen non-next template shows its real entries/title and no '
    'fallback placeholder',
    (tester) async {
      final fake = FakeIronDialRepository();
      await tester.pumpWidget(_testApp(fake));
      await tester.pumpAndSettle();

      // Default next-up is Push A; choose Pull A instead.
      expect(find.text('Next up: Push A'), findsOneWidget);
      await _openPicker(tester);
      await _chooseWorkout(tester, 'pull_a');
      await tester.ensureVisible(find.byKey(const ValueKey('start-workout')));
      await tester.tap(find.byKey(const ValueKey('start-workout')));
      await _pumpFrames(tester);

      expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('Pull A')),
        findsOneWidget,
      );
      // Pull A's own entries (not default Push A's flat press).
      expect(find.text('Chest-Supported Wide-Grip DB Row'), findsWidgets);
      expect(find.text('Flat Dumbbell Bench Press'), findsNothing);
      // Entries come from the bridge recommendation (fake rationale),
      // never the removed Dart placeholder fallback.
      await _scrollPlayerUntilFound(
        tester,
        find.byKey(const ValueKey('ghost-banner')),
      );
      expect(find.textContaining('Fake rationale'), findsWidgets);
      expect(
        find.textContaining('Template plan (no progression history)'),
        findsNothing,
      );
      expect(fake.sessions.single.templateId, 'pull_a');
    },
  );

  testWidgets('chosen templateId and flags are forwarded to the bridge', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    fake.sessions.add(_session('session-flags', 'pull_b'));
    await _openPlayerRoute(
      tester,
      fake,
      '/workout/session-flags?templateId=pull_b'
      '&express=true&deload=true&trim=true',
    );

    expect(fake.recordedTemplateIds, ['pull_b']);
    expect(fake.recordedExpresses, [true]);
    expect(fake.recordedForceDeloads, [true]);
    expect(fake.recordedVolumeTrims, [true]);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Pull B')),
      findsOneWidget,
    );
    expect(find.text('DELOAD'), findsOneWidget);
    expect(find.text('EXPRESS'), findsOneWidget);
  });

  testWidgets('player route without templateId uses todaysRecommendation', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    fake.sessions.add(_session('session-default', 'push_a'));
    await _openPlayerRoute(tester, fake, '/workout/session-default');

    expect(fake.recordedTemplateIds, isEmpty);
    expect(fake.recordedExpresses, isNotEmpty);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Push A')),
      findsOneWidget,
    );
    expect(find.text('Flat Dumbbell Bench Press'), findsWidgets);
  });

  testWidgets(
    'resumed lower-body session loads when includeLowerBodyDay is false',
    (tester) async {
      final fake = FakeIronDialRepository();
      expect(fake.settings.includeLowerBodyDay, isFalse);
      final started = DateTime.now()
          .subtract(const Duration(minutes: 10))
          .toUtc();
      fake.sessions.add(
        _session('lb-session', 'lower_body_kneesafe', startedAt: started),
      );
      fake.loggedSets.add(
        rust.LoggedSet(
          id: 'lb-set-1',
          sessionId: 'lb-session',
          exerciseId: 'standing_hip_extension',
          exerciseOrder: 1,
          setNumber: 1,
          weightLbs: 10,
          reps: 11,
          rir: 2,
          isWarmup: false,
          setType: rust.SetType.working,
          repSegments: const [
            rust.RepSegment(
              weightLbs: 10,
              addedWeightLbs: 0,
              reps: 11,
              failedReps: 0,
            ),
          ],
          completedAt: started,
        ),
      );

      await _openPlayerRoute(
        tester,
        fake,
        '/workout/lb-session?templateId=lower_body_kneesafe',
      );

      expect(fake.recordedTemplateIds, ['lower_body_kneesafe']);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Lower Body (Knee-Safe)'),
        ),
        findsOneWidget,
      );
      expect(find.text('Standing Straight-Leg Hip Extension'), findsWidgets);
      expect(find.textContaining('Workout error'), findsNothing);
      expect(
        find.byKey(const ValueKey('lower-body-disclaimer')),
        findsOneWidget,
      );
      // Resumed set still maps to the chosen template's exercise order.
      await _scrollPlayerUntilFound(tester, find.textContaining('× 11'));
      expect(find.textContaining('× 11'), findsWidgets);
    },
  );

  testWidgets(
    'resumed finished lower-body session is view-only with includeLowerBodyDay '
    'false',
    (tester) async {
      final fake = FakeIronDialRepository();
      final started = DateTime.now().subtract(const Duration(hours: 2)).toUtc();
      fake.sessions.add(
        _session(
          'lb-finished',
          'lower_body_kneesafe',
          startedAt: started,
          endedAt: started.add(const Duration(hours: 1)),
        ),
      );

      await _openPlayerRoute(
        tester,
        fake,
        '/workout/lb-finished?templateId=lower_body_kneesafe',
      );

      expect(fake.recordedTemplateIds, ['lower_body_kneesafe']);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Lower Body (Knee-Safe)'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('log-set-button')), findsNothing);
      expect(
        find.byKey(const ValueKey('lower-body-disclaimer')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'lower-body disclaimer shows for extra template only and is visible '
    'without scrolling',
    (tester) async {
      final extraFake = FakeIronDialRepository()
        ..updateSettings(includeLowerBodyDay: true);
      extraFake.sessions.add(_session('lb', 'lower_body_kneesafe'));
      await _openPlayerRoute(
        tester,
        extraFake,
        '/workout/lb?templateId=lower_body_kneesafe',
      );

      final disclaimer = find.text(_disclaimer);
      expect(disclaimer, findsOneWidget);
      expect(
        find.byKey(const ValueKey('lower-body-disclaimer')),
        findsOneWidget,
      );
      final rect = tester.getRect(disclaimer);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(600));

      final normalFake = FakeIronDialRepository();
      normalFake.sessions.add(_session('push', 'push_a'));
      await _openPlayerRoute(
        tester,
        normalFake,
        '/workout/push?templateId=push_a',
      );
      expect(find.text(_disclaimer), findsNothing);
      expect(find.byKey(const ValueKey('lower-body-disclaimer')), findsNothing);
    },
  );
}
