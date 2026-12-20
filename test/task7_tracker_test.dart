import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/tracker_dates.dart';
import 'package:irondial/features/tracker/tracker_screen.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:material_ui/material_ui.dart';

import 'fake_irondial_repository.dart';

Widget _testApp(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    child: const IronDialApp(),
  );
}

Widget _trackerApp(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
    child: const MaterialApp(home: TrackerScreen()),
  );
}

/// Tall test surface so the tracker sections / dashboard weekly card
/// are built without scrolling in the lazy lists.
void _useTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

String _today() => localDateString(DateTime.now());

String _daysAgo(int days) {
  final now = DateTime.now();
  return localDateString(DateTime(now.year, now.month, now.day - days));
}

DateTime _localNoon(String dateStr) {
  final parts = dateStr.split('-').map(int.parse).toList();
  return DateTime(parts[0], parts[1], parts[2], 12);
}

rust.DayCheckin _checkin({
  required String date,
  int sleepMinutes = 450,
  int sleepQuality = 5,
  int soreness = 0,
  int jointPain = 0,
  int morningFatigue = 1,
}) => rust.DayCheckin(
  date: date,
  sleepMinutes: sleepMinutes,
  sleepQuality: sleepQuality,
  soreness: soreness,
  jointPain: jointPain,
  morningFatigue: morningFatigue,
  createdAt: DateTime.now().toUtc(),
);

Future<void> _seedCheckin(FakeIronDialRepository fake, rust.DayCheckin c) =>
    fake.logCheckin(c, _today());

void _seedSession(
  FakeIronDialRepository fake,
  String id,
  String dateStr, {
  double totalVolumeLbs = 1000,
  int? perceivedFatigue,
}) {
  final ended = _localNoon(dateStr);
  fake.sessions.add(
    rust.WorkoutSession(
      id: id,
      templateId: 'push_a',
      startedAt: ended,
      endedAt: ended,
      weekNumber: 1,
      isDeload: false,
      isExpress: false,
      totalVolumeLbs: totalVolumeLbs,
      perceivedFatigue: perceivedFatigue,
    ),
  );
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

/// Pump a bounded number of frames without [pumpAndSettle]: the
/// workout player runs a 1s elapsed/rest tick, which never settles.
Future<void> _pumpFrames(WidgetTester tester, [int times = 12]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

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
  testWidgets('tracker renders streak, charts and lists from fake', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository()
      ..updateSettings(unit: rust.WeightUnit.kg);
    await _seedCheckin(fake, _checkin(date: _today()));
    await _seedCheckin(fake, _checkin(date: _daysAgo(1)));
    await fake.logBodyweight(_today(), 180, _today());
    await fake.upsertMeasurement(
      rust.Measurement(
        date: _daysAgo(2),
        site: rust.MeasurementSite.chest,
        valueCm: 100,
        createdAt: DateTime.now().toUtc(),
      ),
    );
    final latestChestDate = _daysAgo(1);
    await fake.upsertMeasurement(
      rust.Measurement(
        date: latestChestDate,
        site: rust.MeasurementSite.chest,
        valueCm: 102,
        createdAt: DateTime.now().toUtc(),
      ),
    );
    await fake.upsertMeasurement(
      rust.Measurement(
        date: _today(),
        site: rust.MeasurementSite.waist,
        valueCm: 80,
        createdAt: DateTime.now().toUtc(),
      ),
    );

    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tracker'));
    await tester.pumpAndSettle();

    // Streak header: today + yesterday check-ins = 2 active days
    // (the day before is bridged, then the run ends).
    expect(find.byIcon(Icons.local_fire_department), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('tracker-streak-value')))
          .data,
      '2',
    );
    expect(find.text('training + check-ins'), findsOneWidget);

    // Today has a check-in, so the button edits it.
    expect(find.text("Edit today's check-in"), findsOneWidget);

    // Charts render from the fake trend/readiness data.
    expect(find.byType(BarChart), findsOneWidget);
    expect(find.byType(LineChart), findsOneWidget);
    expect(find.text('Readiness'), findsOneWidget);
    expect(find.text('Bodyweight'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('tracker-bodyweight-latest')))
          .data,
      'Latest 81.5 kg',
    );

    // Measurements grouped by site, latest value primary (kg mode:
    // cm stays cm). Chest latest is the 102 cm entry from yesterday.
    expect(find.text('Measurements'), findsOneWidget);
    expect(find.textContaining('102 cm'), findsOneWidget);
    expect(find.textContaining(latestChestDate), findsWidgets);
    expect(find.textContaining('80 cm'), findsOneWidget);

    // Recent check-ins list (newest first) with today's entry.
    expect(find.text('Recent check-ins'), findsOneWidget);
    expect(find.byKey(ValueKey('tracker-checkin-${_today()}')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty fake: empty states + morning check-in opens sheet', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_trackerApp(fake));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('tracker-streak-value')))
          .data,
      '0',
    );
    expect(find.text('Morning check-in'), findsOneWidget);
    expect(find.text('No bodyweight logged yet'), findsOneWidget);
    expect(find.text('No measurements yet'), findsOneWidget);
    expect(find.text('No check-ins yet'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tracker-checkin')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('checkin-save')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('checkin-save')));
    await tester.pumpAndSettle();
    expect(fake.checkinsByDate[_today()], isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping the last readiness bar opens its detail sheet', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    // Pinned poor case (300/q3/sor2/joint1/morn4) -> 56, Trimmed.
    await _seedCheckin(
      fake,
      _checkin(
        date: _today(),
        sleepMinutes: 300,
        sleepQuality: 3,
        soreness: 2,
        jointPain: 1,
        morningFatigue: 4,
      ),
    );
    await tester.pumpWidget(_trackerApp(fake));
    await tester.pumpAndSettle();
    expect(find.byType(BarChart), findsOneWidget);

    // Tap on today's (last) bar, low inside the rod.
    final rect = tester.getRect(find.byType(BarChart));
    await tester.tapAt(Offset(rect.right - 18, rect.bottom - 44));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('tracker-readiness-detail-title')),
          )
          .data,
      '${_today()} · 56 · Train trimmed',
    );
    expect(find.text('Soreness 2/3 (−12)'), findsOneWidget);
    expect(find.textContaining('Joint pain 1/3 (−10)'), findsOneWidget);
  });

  testWidgets('measurement add converts inch input to cm (lbs mode)', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository(); // lbs mode by default
    await tester.pumpWidget(_trackerApp(fake));
    await tester.pumpAndSettle();

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('tracker-add-measurement')),
    );
    await tester.tap(find.byKey(const ValueKey('tracker-add-measurement')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('measurement-site')), findsOneWidget);
    expect(find.byKey(const ValueKey('measurement-value')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('measurement-value')),
      '16',
    );
    await tester.tap(find.byKey(const ValueKey('measurement-save')));
    await tester.pumpAndSettle();

    // Dialog closed; 16 in stored as 40.64 cm for today/chest.
    expect(find.byKey(const ValueKey('measurement-save')), findsNothing);
    final stored = fake.measurementsByKey['${_today()}|chest'];
    expect(stored, isNotNull);
    expect(stored!.valueCm, closeTo(40.64, 1e-9));
    expect(find.textContaining('16 in'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('measurement edit prefills and upserts same date/site', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await fake.upsertMeasurement(
      rust.Measurement(
        date: _today(),
        site: rust.MeasurementSite.arm,
        valueCm: 40,
        createdAt: DateTime.now().toUtc(),
      ),
    );
    await tester.pumpWidget(_trackerApp(fake));
    await tester.pumpAndSettle();

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('measurement-arm')),
    );
    await tester.tap(find.byKey(const ValueKey('measurement-arm')));
    await tester.pumpAndSettle();

    // Prefilled in display inches: 40 cm = 15.7 in (1dp display).
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('measurement-value')))
          .controller!
          .text,
      '15.7',
    );
    await tester.enterText(
      find.byKey(const ValueKey('measurement-value')),
      '16',
    );
    await tester.tap(find.byKey(const ValueKey('measurement-save')));
    await tester.pumpAndSettle();

    expect(fake.measurementsByKey.length, 1);
    expect(
      fake.measurementsByKey['${_today()}|arm']!.valueCm,
      closeTo(40.64, 1e-9),
    );
  });

  testWidgets('recent check-in tap opens edit sheet for that date', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    final pastDate = _daysAgo(2);
    await _seedCheckin(
      fake,
      _checkin(date: pastDate, sleepMinutes: 300, sleepQuality: 2),
    );
    await tester.pumpWidget(_trackerApp(fake));
    await tester.pumpAndSettle();

    await _scrollUntilFound(
      tester,
      find.byKey(ValueKey('tracker-checkin-$pastDate')),
    );
    await tester.tap(find.byKey(ValueKey('tracker-checkin-$pastDate')));
    await tester.pumpAndSettle();

    expect(find.text('Edit check-in'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('checkin-sleep-value')))
          .data,
      '5h 0m',
    );

    await tester.tap(find.byKey(const ValueKey('checkin-sleep-plus')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('checkin-save')));
    await tester.pumpAndSettle();

    expect(fake.checkinsByDate[pastDate]!.sleepMinutes, 330);
    expect(fake.checkinsByDate.containsKey(_today()), isFalse);
  });

  testWidgets('sleep target stepper saves and invalidates readiness', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await _seedCheckin(fake, _checkin(date: _today()));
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
      find.byKey(const ValueKey('sleep-target-value')),
    );
    expect(find.text('Sleep target'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('sleep-target-value')))
          .data,
      '7h 30m', // fake default 450 min
    );

    final readinessCallsBefore = fake.computeReadinessCalls;
    expect(readinessCallsBefore, greaterThan(0));

    // Two steps down: 450 -> 420 -> 390.
    await tester.tap(find.byKey(const ValueKey('sleep-target-minus')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('sleep-target-minus')));
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('sleep-target-value')))
          .data,
      '6h 30m',
    );

    // Queue a one-shot apply: the save must clear it as stale.
    container.read(readinessApplyProvider.notifier).state =
        ReadinessApply.deload;

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('settings-save')),
    );
    await tester.tap(find.byKey(const ValueKey('settings-save')));
    await tester.pumpAndSettle();

    expect(container.read(readinessApplyProvider), isNull);
    expect(fake.savedSettingsHistory.single.sleepTargetMinutes, 390);
    expect(fake.settings.sleepTargetMinutes, 390);
    // Bodyweight field untouched: nothing logged.
    expect(fake.bodyweightLogsByDate, isEmpty);

    // Mandatory T6 carry: settings save invalidates readiness, so the
    // next read re-computes instead of serving the stale report.
    await container.read(readinessTodayProvider.future);
    expect(fake.computeReadinessCalls, greaterThan(readinessCallsBefore));
  });

  testWidgets('settings bodyweight edit logs today\'s entry on save', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('bodyweight-field')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('bodyweight-field')),
      '179',
    );
    await tester.pump();

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('settings-save')),
    );
    await tester.tap(find.byKey(const ValueKey('settings-save')));
    await tester.pumpAndSettle();

    expect(fake.savedSettingsHistory.single.bodyweightLbs, 179.0);
    expect(fake.bodyweightLogsByDate[_today()]!.weightLbs, 179.0);
    expect(fake.settings.bodyweightLbs, 179.0);
    expect(find.textContaining('Settings saved'), findsOneWidget);
  });

  testWidgets('dashboard streak is forgiving (gap bridged, count 3)', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    // Today-3 session (Mon), today-2 check-in (Tue), today-1 gap
    // (Wed, bridged), today session (Thu): active count = 3. The old
    // strict session-only streak would read 1.
    _seedSession(fake, 's-mon', _daysAgo(3));
    await _seedCheckin(fake, _checkin(date: _daysAgo(2)));
    _seedSession(fake, 's-thu', _today());

    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Streak: 3 day(s)'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Streak: 3 day(s)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a check-in alone fills its weekly strip dot', (tester) async {
    final fake = FakeIronDialRepository();
    _useTallSurface(tester);
    final today = _today();
    await _seedCheckin(fake, _checkin(date: today));
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();
    final dot = find.byKey(ValueKey('week-dot-$today'));
    expect(dot, findsOneWidget);
    expect(
      find.descendant(of: dot, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );
  });

  testWidgets('5-tab shell navigates to Tracker', (tester) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    for (final label in const [
      'Today',
      'Analytics',
      'History',
      'Settings',
      'Tracker',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }

    await tester.tap(find.text('Tracker'));
    await tester.pumpAndSettle();

    expect(find.text('training + check-ins'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('tracker-streak-value')))
          .data,
      '0',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('tracker today bar follows readinessToday after workout', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await _seedCheckin(fake, _checkin(date: _today())); // perfect = 100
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

    // Visit Tracker (bars computed), then prime the historic-family
    // cache for today so a later family invalidation is observable.
    await tester.tap(find.text('Tracker'));
    await tester.pumpAndSettle();
    final todayStr = _today();
    final eod = endOfLocalDay(todayStr);
    int eodTodayCalls() => fake.readinessCalls
        .where((call) => call.$1 == todayStr && call.$2 == eod)
        .length;
    await container.read(readinessForDateProvider(todayStr).future);
    final eodBaseline = eodTodayCalls();
    expect(eodBaseline, greaterThan(0));

    // Back to the dashboard and finish a workout with fatigue 5 via
    // the real player flow (menu -> Finish -> chip -> Save -> Done).
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('workout-menu')));
    await _pumpFrames(tester, 4);
    await tester.tap(find.text('Finish'));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('fatigue-5')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('finish-save')));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('finish-done')));
    await _pumpFrames(tester);
    await tester.pumpAndSettle();

    // Dashboard returned and refreshed its readiness card:
    // 100 - recent-fatigue (5-3)*6 = 88.
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('readiness-score'))).data,
      '88',
    );

    // (b) The dashboard post-workout block invalidates the historic
    // family too: re-reading family(today) recomputes at end-of-day.
    await container.read(readinessForDateProvider(todayStr).future);
    expect(eodTodayCalls(), eodBaseline + 1);

    // (a) The Tracker today bar now reads readinessTodayProvider
    // (88), not the stale end-of-day family cache (was 100).
    await tester.tap(find.text('Tracker'));
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(BarChart));
    await tester.tapAt(Offset(rect.right - 18, rect.bottom - 44));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('tracker-readiness-detail-title')),
          )
          .data,
      '$todayStr · 88 · Train as planned',
    );
    expect(find.textContaining('last session fatigue 5 (−12)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('import success invalidates tracker providers', (tester) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await _seedCheckin(fake, _checkin(date: _today()));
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
    // Prime both readiness caches, then baseline the call count.
    await container.read(readinessTodayProvider.future);
    await container.read(readinessForDateProvider(_today()).future);
    final callsBefore = fake.computeReadinessCalls;

    // Queue a one-shot apply: a successful import must clear it.
    container.read(readinessApplyProvider.notifier).state = ReadinessApply.trim;

    _useFilePicker(_FakeFilePicker(_jsonResult('{"x":1}')));
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();
    expect(find.text('Replace all IronDial data?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('import-confirm')));
    await tester.pumpAndSettle();
    expect(fake.importBackupCalls, 1);
    expect(container.read(readinessApplyProvider), isNull);

    // Import replaced the whole DB: readiness providers must have
    // been invalidated, so re-reading them recomputes. Pre-fix the
    // import block missed them and these reads hit the cache.
    await container.read(readinessTodayProvider.future);
    await container.read(readinessForDateProvider(_today()).future);
    expect(fake.computeReadinessCalls, greaterThan(callsBefore));
    expect(tester.takeException(), isNull);
  });

  testWidgets('measurement edit locks site; untouched save is lossless', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    // 83.7 cm does not round-trip through inches at 1dp display:
    // 83.7cm = 32.95in -> displayed "33.0" -> 83.82cm if converted.
    await fake.upsertMeasurement(
      rust.Measurement(
        date: _today(),
        site: rust.MeasurementSite.waist,
        valueCm: 83.7,
        createdAt: DateTime.now().toUtc(),
      ),
    );
    await tester.pumpWidget(_trackerApp(fake));
    await tester.pumpAndSettle();

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('measurement-waist')),
    );
    await tester.tap(find.byKey(const ValueKey('measurement-waist')));
    await tester.pumpAndSettle();

    // Site locked while editing an existing entry.
    final dropdown = tester.widget<DropdownButton<rust.MeasurementSite>>(
      find.byKey(const ValueKey('measurement-site')),
    );
    expect(dropdown.value, rust.MeasurementSite.waist);
    expect(dropdown.onChanged, isNull);

    // Save without touching the value: exact original cm survives.
    await tester.tap(find.byKey(const ValueKey('measurement-save')));
    await tester.pumpAndSettle();
    expect(fake.measurementsByKey.length, 1);
    expect(fake.measurementsByKey['${_today()}|waist']!.valueCm, 83.7);

    // Add mode keeps the site dropdown enabled.
    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('tracker-add-measurement')),
    );
    await tester.tap(find.byKey(const ValueKey('tracker-add-measurement')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButton<rust.MeasurementSite>>(
            find.byKey(const ValueKey('measurement-site')),
          )
          .onChanged,
      isNotNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('grey stub with contributors titles "No check-in or workout"', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    // No check-ins. For yesterday's (stub) bar: acute volume from
    // today-2 vs chronic from today-20 gives ratio 40 -> ACWR -15,
    // so the day has a contributor but was never logged.
    _seedSession(fake, 's-old', _daysAgo(20), totalVolumeLbs: 1000);
    _seedSession(fake, 's-recent', _daysAgo(2), totalVolumeLbs: 10000);
    await tester.pumpWidget(_trackerApp(fake));
    await tester.pumpAndSettle();
    expect(find.byType(BarChart), findsOneWidget);

    final rect = tester.getRect(find.byType(BarChart));
    final detailTitle = find.byKey(
      const ValueKey('tracker-readiness-detail-title'),
    );
    // Stub rods are ~1 unit tall at the axis, so scan taps upward
    // from the plot base at each candidate x (yesterday's bar is
    // second from the right, ~one slot left of today's bar, whose
    // tap point the existing bar test pins at right-18).
    Future<void> tapStub(List<double> xs, {required bool fromRight}) async {
      for (final dx in xs) {
        for (var dy = 24.0; dy <= 64.0; dy += 4) {
          if (detailTitle.evaluate().isNotEmpty) return;
          final x = fromRight ? rect.right - dx : rect.left + dx;
          await tester.tapAt(Offset(x, rect.bottom - dy));
          await tester.pump(const Duration(milliseconds: 120));
        }
      }
    }

    await tapStub([47.0, 42.0, 52.0, 38.0], fromRight: true);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(detailTitle).data,
      '${_daysAgo(1)} · No check-in or workout',
    );
    expect(find.textContaining('ACWR'), findsOneWidget);

    // Dismiss, then a truly empty day (28 days ago, no contributors
    // reachable) keeps the plain "No data" title.
    await tester.tapAt(Offset(rect.left + 40, 60));
    await tester.pumpAndSettle();
    expect(detailTitle, findsNothing);
    // Oldest bar: first slot from the left (inside the 32px axis
    // titles + half a slot).
    await tapStub([46.0, 40.0, 52.0, 58.0], fromRight: false);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(detailTitle).data, '${_daysAgo(27)} · No data');
    expect(tester.takeException(), isNull);
  });
}
