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

void _seedSession(FakeIronDialRepository fake, String id, String dateStr) {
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
      totalVolumeLbs: 1000,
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
    expect(find.text('Soreness soreness 2/3 (−12)'), findsOneWidget);
    expect(find.textContaining('joint pain 1/3 (−10)'), findsOneWidget);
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

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('settings-save')),
    );
    await tester.tap(find.byKey(const ValueKey('settings-save')));
    await tester.pumpAndSettle();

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
}
