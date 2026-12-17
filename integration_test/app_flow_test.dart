// Real-app integration test (Task 14): drives the production
// `main()` against the real Rust bridge (libiron_bridge via
// `RustLib.init()`) on a host device — no fake repository.
//
// Run with:
//   flutter test integration_test/app_flow_test.dart -d macos
//
// Hermetic DB: `main()` resolves the documents directory through
// path_provider and opens `<documents>/irondial.db` there. On macOS,
// path_provider (2.1.x) is implemented by path_provider_foundation
// over FFI (no `plugins.flutter.io/path_provider` method channel
// exists to mock — verified in the installed 2.1.6/2.6.0 sources), so
// this test installs a `PathProviderPlatform` fake that returns a
// fresh per-run sub-directory of the *real* documents dir (sandbox-
// safe on macOS) before calling `main()`. Every run therefore starts
// from an empty, freshly seeded DB: deterministic first template
// (Push A), no dependence on prior runs' history.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:irondial/main.dart' as app;
import 'package:irondial/widgets/exercise_skeleton.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Returns [documentsPath] for every directory query. Installed
/// before `app.main()` so the real bridge opens its DB there.
/// Extending [PathProviderPlatform] passes the platform-interface
/// token verification in the instance setter.
class _FixedDocumentsPathProvider extends PathProviderPlatform {
  _FixedDocumentsPathProvider(this.documentsPath);

  final String documentsPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;

  @override
  Future<String?> getApplicationSupportPath() async => documentsPath;

  @override
  Future<String?> getTemporaryPath() async => documentsPath;

  @override
  Future<String?> getApplicationCachePath() async => documentsPath;

  @override
  Future<String?> getLibraryPath() async => documentsPath;
}

/// Polls [finder] with real delays + pumps until it matches or
/// [label] times out. The player runs a 1s elapsed timer, so
/// `pumpAndSettle` is never used after navigation; native FRB calls
/// complete on the real event loop, hence `runAsync` for the wait.
Future<void> _waitFor(
  WidgetTester tester,
  Finder finder,
  String label, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
  fail('timed out waiting for $label');
}

Future<void> _tapVisible(
  WidgetTester tester,
  Finder finder,
  String label,
) async {
  await _waitFor(tester, finder, label);
  await tester.ensureVisible(finder.first);
  await tester.pump();
  await tester.tap(finder.first);
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real app: dashboard -> log set -> rest -> finish -> history', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Fresh hermetic documents dir (see file header), then boot the
    // real app against the real Rust bridge.
    late Directory dbDir;
    await tester.runAsync(() async {
      final realDocuments = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now().microsecondsSinceEpoch;
      dbDir = Directory('${realDocuments.path}/irondial-itest-$stamp');
      await dbDir.create(recursive: true);
    });
    PathProviderPlatform.instance = _FixedDocumentsPathProvider(dbDir.path);
    debugPrint('integration_test: db dir = ${dbDir.path}');

    await tester.runAsync(app.main);
    await _waitFor(tester, find.text('Start Workout'), 'dashboard');

    // Dashboard: freshly seeded DB -> first template is Push A.
    debugPrint('integration_test: dashboard hero + start workout');
    expect(find.textContaining('Day 1'), findsWidgets);
    expect(find.textContaining('Push A'), findsWidgets);
    expect(find.text('Start Workout'), findsOneWidget);

    // Tracker check-in (Task 8): fresh DB -> the readiness card shows
    // the no-check-in estimate with a Morning check-in CTA. Open the
    // sheet, step sleep down 3x from its 450m default (7h 30m ->
    // 6h 0m), save, and assert the card flipped to the scored band.
    // Score math (real Rust bridge, no sessions yet): sleep-duration
    // deficit 450-360=90m vs the 450m target -> penalty 6; sleep
    // quality 3 -> 8; soreness 1 -> 6; joint 0 / morning 3 -> 0.
    // 100 - 20 = 80 -> "Train as planned" (>= 75).
    debugPrint('integration_test: opening morning check-in sheet');
    await _waitFor(
      tester,
      find.text('No check-in today'),
      'no-check-in readiness card',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('readiness-checkin')),
      'readiness check-in CTA',
    );
    await _waitFor(
      tester,
      find.byKey(const ValueKey('checkin-save')),
      'check-in sheet',
    );
    final sleepValue = find.byKey(const ValueKey('checkin-sleep-value'));
    expect(tester.widget<Text>(sleepValue).data, '7h 30m');
    for (var i = 0; i < 3; i++) {
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('checkin-sleep-minus')),
        'sleep minus stepper',
      );
    }
    expect(tester.widget<Text>(sleepValue).data, '6h 0m');
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('checkin-save')),
      'check-in Save button',
    );
    await _waitFor(
      tester,
      find.text('Train as planned'),
      'readiness card after check-in save',
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('readiness-score'))).data,
      '80',
    );
    expect(find.text('No check-in today'), findsNothing);
    expect(
      find.byKey(const ValueKey('readiness-checkin')),
      findsNothing,
      reason: 'the no-check-in CTA is replaced by the scored card',
    );
    debugPrint('integration_test: readiness card shows 80 · Train as planned');

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('start-workout')),
      'start-workout button',
    );

    // Player: first Push A exercise is a dial (PowerBell) exercise.
    await _waitFor(
      tester,
      find.text('Flat Dumbbell Bench Press'),
      'first exercise',
    );
    debugPrint('integration_test: player loaded first exercise');

    // How-to sheet (exercise tutoring): open via the player button,
    // assert the guide sections + skeleton diagram for the pilot
    // flat_db_press exercise (real bridge data), then close and
    // continue the existing flow unchanged.
    debugPrint('integration_test: opening How to sheet');
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('howto-button')),
      'howto button',
    );
    await _waitFor(
      tester,
      find.byKey(const ValueKey('howto-sheet')),
      'how-to sheet',
    );
    expect(find.byKey(const ValueKey('howto-diagram')), findsOneWidget);
    expect(find.byType(ExerciseSkeleton), findsOneWidget);
    expect(
      find.bySemanticsLabel('Flat Dumbbell Bench Press animation'),
      findsWidgets,
    );
    expect(find.text('Flat Dumbbell Bench Press'), findsWidgets);
    expect(find.text('Setup'), findsWidgets);
    expect(find.text('Do'), findsWidgets);
    expect(find.text('Breathe'), findsWidgets);
    expect(find.text('Common mistakes'), findsWidgets);
    expect(find.text('Knee-safe cue'), findsWidgets);
    // First seeded form cue of flat_db_press (real bridge data).
    expect(find.text('Feet flat and relaxed; zero leg drive.'), findsWidgets);
    debugPrint('integration_test: how-to sheet sections visible');
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('howto-close')),
      'how-to close button',
    );
    // Modal exit animation: poll until the sheet leaves the tree
    // (LOG SET is in the tree under the sheet, so waiting for it
    // would not prove the sheet closed).
    final sheetFinder = find.byKey(const ValueKey('howto-sheet'));
    final closeDeadline = DateTime.now().add(const Duration(seconds: 30));
    while (sheetFinder.evaluate().isNotEmpty &&
        DateTime.now().isBefore(closeDeadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(sheetFinder, findsNothing);
    await _waitFor(
      tester,
      find.byKey(const ValueKey('log-set-button')),
      'logger after how-to close',
    );
    debugPrint('integration_test: back in player after how-to close');

    expect(
      find.byKey(const ValueKey('dial-chip')),
      findsOneWidget,
      reason: 'PowerBell dial chip must be visible for a dial exercise',
    );
    final repsFinder = find.byKey(const ValueKey('reps-value'));
    expect(repsFinder, findsOneWidget);
    final repsBefore = tester.widget<Text>(repsFinder).data;
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('reps-plus')),
      'reps-plus button',
    );
    final repsAfter = tester.widget<Text>(repsFinder).data;
    expect(
      repsAfter,
      isNot(repsBefore),
      reason:
          'tapping reps-plus must change the reps readout '
          '(before: $repsBefore, after: $repsAfter)',
    );

    // LOG SET -> rest drawer with a Next Up preview; skip the rest.
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('log-set-button')),
      'LOG SET button',
    );
    await _waitFor(
      tester,
      find.byKey(const ValueKey('rest-timer-drawer')),
      'rest drawer',
    );
    debugPrint('integration_test: rest drawer after LOG SET');
    final nextUp = tester
        .widget<Text>(find.byKey(const ValueKey('rest-next-up')))
        .data;
    expect(nextUp, startsWith('Next Up:'));
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('rest-skip')),
      'rest skip button',
    );
    await _waitFor(
      tester,
      find.byKey(const ValueKey('log-set-button')),
      'logger back after skip',
    );

    // Finish via the app-bar menu -> fatigue picker -> Save -> Done.
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('workout-menu')),
      'workout menu',
    );
    await _tapVisible(tester, find.text('Finish'), 'Finish menu item');
    await _waitFor(
      tester,
      find.byKey(const ValueKey('finish-save')),
      'finish sheet Save button',
    );
    debugPrint('integration_test: finish sheet, picking fatigue 4');
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('fatigue-4')),
      'fatigue-4 chip',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('finish-save')),
      'finish Save button',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('finish-done')),
      'finish Done button',
    );

    // Back on the dashboard after Done.
    await _waitFor(
      tester,
      find.text('Start Workout'),
      'dashboard after finish',
    );
    debugPrint('integration_test: back on dashboard, opening History');

    // History contains the finished session (fatigue persisted).
    await _tapVisible(tester, find.text('History'), 'History tab');
    await _waitFor(tester, find.text('Export JSON'), 'history screen');
    expect(find.textContaining('Push A'), findsWidgets);
    expect(find.textContaining('Fatigue: 4/5'), findsWidgets);
    expect(find.text('No finished workouts yet.'), findsNothing);
    debugPrint('integration_test: finished session visible in History');

    // Real-bridge picker/pivot flow: finishing Push A makes Pull A the
    // default next-up, so picking Push B is a meaningful one-session
    // override. The player must load Push B through
    // `recommendationForTemplate` (no Dart-only fallback path).
    debugPrint('integration_test: opening Change workout picker');
    await _tapVisible(tester, find.text('Today'), 'Today tab');
    await _waitFor(tester, find.text('Start Workout'), 'dashboard for picker');
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('change-workout')),
      'Change workout button',
    );
    await _waitFor(
      tester,
      find.text("Change today's workout"),
      'workout picker sheet',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('workout-option-push_b')),
      'Push B picker tile',
    );
    await _waitFor(
      tester,
      find.textContaining('Changed for today: Push B'),
      'hero override status line',
    );
    expect(find.text('Day 4: Push B'), findsWidgets);
    // Modal exit animation: wait until the picker sheet leaves the tree
    // before tapping Start Workout underneath it.
    final pickerFinder = find.text("Change today's workout");
    final pickerCloseDeadline = DateTime.now().add(const Duration(seconds: 30));
    while (pickerFinder.evaluate().isNotEmpty &&
        DateTime.now().isBefore(pickerCloseDeadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(pickerFinder, findsNothing);
    debugPrint('integration_test: hero shows Push B override');

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('start-workout')),
      'start-workout button after override',
    );
    await _waitFor(
      tester,
      find.text('Incline Dumbbell Bench Press'),
      'first Push B exercise',
    );
    expect(find.text('Push B'), findsWidgets);
    expect(find.byKey(const ValueKey('log-set-button')), findsOneWidget);
    expect(find.textContaining('Template plan'), findsNothing);
    debugPrint('integration_test: player loaded Push B via real bridge');

    // Discard the started override session cleanly and confirm the
    // dashboard returns to the default next-up rotation (discarding
    // does not advance it).
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('workout-menu')),
      'workout menu after override start',
    );
    await _tapVisible(tester, find.text('Discard'), 'Discard menu item');
    await _waitFor(
      tester,
      find.text('Start Workout'),
      'dashboard after override discard',
    );
    expect(find.textContaining('Next up: Pull A'), findsWidgets);
    debugPrint(
      'integration_test: override session discarded, next-up still Pull A',
    );

    // Best-effort cleanup of the hermetic DB dir (the bridge handle
    // is still open; unlinking an open SQLite file is fine on macOS).
    await tester.runAsync(() async {
      try {
        await dbDir.delete(recursive: true);
      } catch (_) {
        // Leftover temp dirs are harmless; never fail the test on cleanup.
      }
    });
  });
}
