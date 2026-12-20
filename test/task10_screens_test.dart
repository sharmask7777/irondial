import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/weight_format.dart';
import 'package:irondial/features/history/history_screen.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/portability.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;

import 'fake_irondial_repository.dart';

Widget _testApp(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    child: const IronDialApp(),
  );
}

Future<void> _pumpFrames(WidgetTester tester, [int times = 16]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Scroll the visible ListView upward until [finder] exists, then
/// make sure it is on screen (for tap targets below the fold).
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

rust.LoggedSet _set({
  required String id,
  required String sessionId,
  required String exerciseId,
  required double weightLbs,
  required int reps,
  int setNumber = 1,
  int exerciseOrder = 1,
  bool isWarmup = false,
}) => rust.LoggedSet(
  id: id,
  sessionId: sessionId,
  exerciseId: exerciseId,
  exerciseOrder: exerciseOrder,
  setNumber: setNumber,
  weightLbs: weightLbs,
  reps: reps,
  rir: 1,
  isWarmup: isWarmup,
  setType: isWarmup ? rust.SetType.warmup : rust.SetType.working,
  repSegments: [
    rust.RepSegment(
      weightLbs: weightLbs,
      addedWeightLbs: 0,
      reps: reps,
      failedReps: 0,
    ),
  ],
  completedAt: DateTime.utc(2026, 1, 1),
);

rust.WorkoutSession _session({
  required String id,
  required DateTime startedAt,
  DateTime? endedAt,
  double totalVolumeLbs = 0,
  int? perceivedFatigue,
  bool isDeload = false,
  bool isExpress = false,
}) => rust.WorkoutSession(
  id: id,
  templateId: 'push_a',
  startedAt: startedAt,
  endedAt: endedAt,
  weekNumber: 1,
  isDeload: isDeload,
  isExpress: isExpress,
  totalVolumeLbs: totalVolumeLbs,
  perceivedFatigue: perceivedFatigue,
);

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker(this.result);

  final FilePickerResult? result;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => result;
}

FilePickerResult _jsonResult(String content) => FilePickerResult([
  PlatformFile(
    name: 'backup.json',
    size: content.length,
    bytes: Uint8List.fromList(utf8.encode(content)),
  ),
]);

/// Install [picker] for one test and restore the previous platform
/// implementation afterwards (the global must not leak across tests).
void _useFilePicker(FilePicker picker) {
  FilePicker? previous;
  try {
    previous = FilePicker.platform;
  } catch (_) {
    // Not initialized yet in this test file.
    previous = null;
  }
  FilePicker.platform = picker;
  addTearDown(() {
    if (previous != null) FilePicker.platform = previous;
  });
}

void main() {
  testWidgets('settings toggles persist via saveSettings', (tester) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('kg'));
    await tester.pump(const Duration(milliseconds: 50));

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('bodyweight-field')),
    );
    // Kg mode displays the stored 180 lbs converted (81.5 kg).
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      '81.5',
    );
    await tester.enterText(
      find.byKey(const ValueKey('bodyweight-field')),
      '80',
    );
    await tester.pump(const Duration(milliseconds: 50));

    await _scrollUntilFound(tester, find.text('3-Day'));
    await tester.tap(find.text('3-Day'));
    await tester.pump(const Duration(milliseconds: 50));

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('haptics-toggle')),
    );
    await tester.tap(find.byKey(const ValueKey('haptics-toggle')));
    await tester.pump(const Duration(milliseconds: 50));

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('settings-save')),
    );
    await tester.tap(find.byKey(const ValueKey('settings-save')));
    await tester.pumpAndSettle();

    expect(fake.savedSettingsHistory.length, 1);
    final saved = fake.savedSettingsHistory.single;
    expect(saved.unit, rust.WeightUnit.kg);
    // Entered 80 in kg mode -> stored back in lbs (exact inverse).
    expect(saved.bodyweightLbs, closeTo(kgToLbs(80), 1e-9));
    expect(saved.splitMode, rust.SplitMode.threeDay);
    expect(saved.hapticsEnabled, isFalse);
    expect(find.textContaining('Settings saved'), findsOneWidget);
  });

  testWidgets('dial editor reset restores the 15 Cube Club defaults', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    // Mutate: delete the first notch, then reset.
    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('dial-delete-0')),
    );
    await tester.tap(find.byKey(const ValueKey('dial-delete-0')));
    await tester.pump(const Duration(milliseconds: 50));

    await _scrollUntilFound(tester, find.byKey(const ValueKey('dial-reset')));
    await tester.tap(find.byKey(const ValueKey('dial-reset')));
    await tester.pump(const Duration(milliseconds: 50));

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('settings-save')),
    );
    await tester.tap(find.byKey(const ValueKey('settings-save')));
    await tester.pumpAndSettle();

    final saved = fake.savedSettingsHistory.single;
    expect(saved.dialIncrementsLbs.length, 15);
    expect(saved.dialIncrementsLbs.first, 5.0);
    expect(saved.dialIncrementsLbs.last, 52.5);
  });

  testWidgets('import cancel at confirm dialog never calls importBackup', (
    tester,
  ) async {
    _useFilePicker(_FakeFilePicker(_jsonResult('{"x":1}')));
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();
    expect(find.text('Replace all IronDial data?'), findsOneWidget);
    // Copy must name every tracker table REPLACE wipes.
    expect(
      find.textContaining(
        'will REPLACE all current workouts, settings, check-ins, '
        'bodyweight logs and measurements',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('import-cancel')));
    await tester.pumpAndSettle();

    expect(fake.importBackupCalls, 0);
    expect(fake.lastImportJson, isNull);
  });

  testWidgets('import confirm calls importBackup once with file content', (
    tester,
  ) async {
    _useFilePicker(_FakeFilePicker(_jsonResult('{"x":1}')));
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('import-confirm')));
    await tester.pumpAndSettle();

    expect(fake.importBackupCalls, 1);
    expect(fake.lastImportJson, '{"x":1}');
    expect(find.textContaining('Import complete'), findsOneWidget);
  });

  testWidgets('analytics bars show Under/Optimal/High from fake data', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = FakeIronDialRepository();
    fake.weeklyMuscleSetsOverride = {
      rust.MuscleGroup.chestUpper: 14, // Optimal (12-16)
      rust.MuscleGroup.chestMid: 20, // High (>16)
      rust.MuscleGroup.biceps: 4, // Under (<8)
    };
    fake.best1RmByExercise['flat_db_press'] = 27.5;

    final today = DateTime.now();
    // Pin session times to local noon so endedAt can never roll into
    // tomorrow (and shift the heatmap day) when tests run near midnight.
    final noonToday = DateTime(today.year, today.month, today.day, 12);
    final weekAgo = noonToday.subtract(const Duration(days: 7));
    fake.sessions.addAll([
      _session(
        id: 'hist-a1',
        startedAt: weekAgo,
        endedAt: weekAgo.add(const Duration(hours: 1)),
      ),
      _session(
        id: 'hist-a2',
        startedAt: noonToday,
        endedAt: noonToday.add(const Duration(minutes: 30)),
      ),
    ]);
    fake.loggedSets.addAll([
      _set(
        id: 'a1s1',
        sessionId: 'hist-a1',
        exerciseId: 'flat_db_press',
        weightLbs: 20,
        reps: 8,
      ),
      _set(
        id: 'a2s1',
        sessionId: 'hist-a2',
        exerciseId: 'flat_db_press',
        weightLbs: 22.5,
        reps: 8,
      ),
      _set(
        id: 'a2s2',
        sessionId: 'hist-a2',
        exerciseId: 'flat_db_press',
        weightLbs: 22.5,
        reps: 10,
        setNumber: 2,
      ),
    ]);

    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Analytics'));
    await _pumpFrames(tester, 30);

    expect(find.text('Optimal'), findsWidgets);
    expect(find.text('High'), findsWidgets);
    expect(find.text('Under'), findsWidgets);
    expect(
      find.byKey(const ValueKey('volume-band-chestUpper')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('volume-fill-chestUpper')),
      findsOneWidget,
    );
    expect(find.text('14 / 12–16'), findsOneWidget);
    expect(find.textContaining('Bridge best 1RM: 27.5 lb'), findsOneWidget);
    expect(find.byType(LineChart), findsOneWidget);

    // Heatmap: today's seeded session shades today; tapping shows it.
    final todayKey =
        'heatmap-day-${today.year.toString().padLeft(4, '0')}-'
        '${today.month.toString().padLeft(2, '0')}-'
        '${today.day.toString().padLeft(2, '0')}';
    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('heatmap-month-label')),
    );
    await tester.tap(find.byKey(ValueKey(todayKey)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Push A'), findsWidgets);
  });

  testWidgets('history expansion shows sets with PR tag', (tester) async {
    final fake = FakeIronDialRepository();
    final oldStart = DateTime.utc(2026, 1, 1, 10);
    final newStart = DateTime.utc(2026, 1, 8, 10);
    fake.sessions.addAll([
      _session(
        id: 'old1',
        startedAt: oldStart,
        endedAt: oldStart.add(const Duration(hours: 1)),
        totalVolumeLbs: 300,
      ),
      _session(
        id: 'new1',
        startedAt: newStart,
        endedAt: newStart.add(const Duration(hours: 1)),
        totalVolumeLbs: 320,
        perceivedFatigue: 4,
      ),
    ]);
    fake.loggedSets.addAll([
      _set(
        id: 'old-s1',
        sessionId: 'old1',
        exerciseId: 'flat_db_press',
        weightLbs: 15,
        reps: 10,
      ),
      _set(
        id: 'new-w',
        sessionId: 'new1',
        exerciseId: 'flat_db_press',
        weightLbs: 10,
        reps: 10,
        isWarmup: true,
      ),
      _set(
        id: 'new-s1',
        sessionId: 'new1',
        exerciseId: 'flat_db_press',
        weightLbs: 20,
        reps: 8,
      ),
    ]);

    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    // Newest first: the Jan 8 Push A card leads.
    expect(find.byKey(const ValueKey('session-title-new1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('session-title-new1')));
    await tester.pumpAndSettle();

    expect(find.textContaining('20 lb × 8'), findsOneWidget);
    expect(find.textContaining('Warm-up: 10 lb × 10'), findsOneWidget);
    expect(find.byKey(const ValueKey('pr-new-s1')), findsOneWidget);
    expect(find.text('PR'), findsOneWidget);
  });

  testWidgets('import epoch refreshes History catalog and session caches', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    final start = DateTime.utc(2026, 1, 1, 10);
    fake.sessions.add(
      _session(
        id: 'epoch1',
        startedAt: start,
        endedAt: start.add(const Duration(hours: 1)),
      ),
    );
    fake.loggedSets.add(
      _set(
        id: 'epoch-s1',
        sessionId: 'epoch1',
        exerciseId: 'flat_db_press',
        weightLbs: 20,
        reps: 8,
      ),
    );
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('session-title-epoch1')));
    await tester.pumpAndSettle();
    final templatesBefore = fake.listTemplatesCalls;
    final exercisesBefore = fake.listExercisesCalls;
    final loadsBefore = fake.loadSessionCalls;

    final container = ProviderScope.containerOf(
      tester.element(find.byType(HistoryScreen)),
    );
    container.read(importEpochProvider.notifier).state++;
    await tester.pumpAndSettle();

    expect(fake.listTemplatesCalls, templatesBefore + 1);
    expect(fake.listExercisesCalls, exercisesBefore + 1);
    expect(
      fake.loadSessionCalls,
      greaterThan(loadsBefore),
      reason: 'cached session futures must be dropped after an import',
    );
  });

  testWidgets('failed import shows BridgeError message', (tester) async {
    _useFilePicker(_FakeFilePicker(_jsonResult('not-a-backup')));
    final fake = FakeIronDialRepository()
      ..importErrorToThrow = const rust.BridgeError.db(
        message: 'bad backup: schema v99',
      );
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-confirm')));
    await tester.pumpAndSettle();

    expect(fake.importBackupCalls, 1);
    expect(find.textContaining('bad backup: schema v99'), findsOneWidget);
  });

  testWidgets('Start Deload Week marks next started session deload once', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    final container = ProviderContainer(
      overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const IronDialApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('start-deload-button')),
    );
    await tester.tap(find.byKey(const ValueKey('start-deload-button')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(manualDeloadProvider), isTrue);

    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    // The readiness card (Task 6) sits above the hero, pushing Start
    // below the fold at the default test surface — scroll it in.
    await _scrollUntilFound(tester, find.text('Start Workout'));
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    // Consumed one-shot; the created session + player are deload.
    expect(container.read(manualDeloadProvider), isFalse);
    expect(fake.sessions.any((s) => s.isDeload), isTrue);
    // Top-bar DELOAD chip AND the ghost-banner DELOAD badge chip.
    expect(find.text('DELOAD'), findsWidgets);
    // Real deload progression reached the player entries: suggested
    // dropped two notches (20 -> 15 lb) and sets -40% (4 -> 2).
    // The ghost banner sits below the fold in the lazy player list.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('ghost-banner')),
      200,
      scrollable: find.byType(Scrollable).at(1),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Suggested: 15 lb × 8 reps × 2 sets'), findsOneWidget);
    final dialCurrent = tester.widget<Text>(
      find.byKey(const ValueKey('dial-current')),
    );
    expect(dialCurrent.data, 'Dial 15 lb');
  });

  testWidgets('kg setting converts player dial + chips display', (
    tester,
  ) async {
    final fake = FakeIronDialRepository()
      ..updateSettings(unit: rust.WeightUnit.kg);
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    // Suggested 20 lb displays as 9 kg everywhere in the player
    // (dial-current label + setup dial chip both read 'Dial 9 kg').
    final dialCurrent = tester.widget<Text>(
      find.byKey(const ValueKey('dial-current')),
    );
    expect(dialCurrent.data, 'Dial 9 kg');
    expect(find.text('Dial 9 kg'), findsWidgets);
  });

  testWidgets(
    'history_set_is_pr_uses_per_segment_1rm_and_formats_multi_segment_and_bw_zero',
    (tester) async {
      final dropSet = rust.LoggedSet(
        id: 'set-drop',
        sessionId: 's1',
        exerciseId: 'bench_press',
        exerciseOrder: 0,
        setNumber: 1,
        weightLbs: 30,
        reps: 10,
        rir: 1,
        isWarmup: false,
        completedAt: DateTime.utc(2026, 12, 10, 10, 5),
        setType: rust.SetType.dropSet,
        repSegments: const [
          rust.RepSegment(weightLbs: 30, reps: 5, failedReps: 0),
          rust.RepSegment(weightLbs: 20, reps: 5, failedReps: 0),
        ],
      );
      // 30 * (1 + 5/30) = 35.0, 20 * (1 + 5/30) = 23.33 -> max 35.0 < 36.0.
      expect(setIsPR(dropSet, {'bench_press': 36.0}), isFalse);
      // 35.0 > 34.0 -> PR.
      expect(setIsPR(dropSet, {'bench_press': 34.0}), isTrue);

      final fake = FakeIronDialRepository();
      await fake.createSession(
        rust.WorkoutSession(
          id: 's1',
          templateId: 'push_a',
          startedAt: DateTime.utc(2026, 12, 10, 10),
          endedAt: DateTime.utc(2026, 12, 10, 11),
          weekNumber: 1,
          isDeload: false,
          isExpress: false,
          totalVolumeLbs: 250,
        ),
      );
      await fake.logSet(dropSet);
      await fake.logSet(
        rust.LoggedSet(
          id: 'set-bw',
          sessionId: 's1',
          exerciseId: 'dips',
          exerciseOrder: 1,
          setNumber: 2,
          weightLbs: 0,
          reps: 10,
          rir: 1,
          isWarmup: false,
          setType: rust.SetType.working,
          repSegments: const [],
          completedAt: DateTime.utc(2026, 12, 10, 10, 10),
        ),
      );
      await fake.logSet(
        rust.LoggedSet(
          id: 'set-break',
          sessionId: 's1',
          exerciseId: 'incline_db_press',
          exerciseOrder: 2,
          setNumber: 3,
          weightLbs: 25,
          reps: 5,
          rir: 2,
          isWarmup: false,
          setType: rust.SetType.working,
          completedAt: DateTime.utc(2026, 12, 10, 10, 15),
          repSegments: const [
            rust.RepSegment(
              weightLbs: 25,
              reps: 3,
              failedReps: 0,
              breakAfterSec: 12,
            ),
            rust.RepSegment(weightLbs: 25, reps: 2, failedReps: 0),
          ],
        ),
      );
      await tester.pumpWidget(_testApp(fake));
      await tester.pumpAndSettle();

      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('2026-12-10').first);
      await tester.pumpAndSettle();

      // Bodyweight set with weightLbs == 0 formats as BW × 10 (RIR 1), not 10s.
      expect(find.text('BW × 10 (RIR 1)'), findsOneWidget);
      expect(find.text('10s (RIR 1)'), findsNothing);
      // Multi-segment sets format with drop/break annotations.
      expect(find.textContaining('30 lb × 5 → 20 lb × 5'), findsOneWidget);
      expect(find.textContaining('25 lb × 3 + 2 (12s break)'), findsOneWidget);
    },
  );
}
