import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/tracker_dates.dart';
import 'package:irondial/features/tracker/checkin_sheet.dart';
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

/// Pump a bounded number of frames without [pumpAndSettle]: the
/// workout player runs a 1s elapsed/rest tick, which never settles.
Future<void> _pumpFrames(WidgetTester tester, [int times = 12]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Tall test surface so the readiness card above the hero does not
/// push Start Workout below the fold in the lazy dashboard list.
void _useTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

String _today() => localDateString(DateTime.now());

rust.DayCheckin _checkin({
  String? date,
  int sleepMinutes = 450,
  int sleepQuality = 5,
  int soreness = 0,
  int jointPain = 0,
  int morningFatigue = 1,
}) => rust.DayCheckin(
  date: date ?? _today(),
  sleepMinutes: sleepMinutes,
  sleepQuality: sleepQuality,
  soreness: soreness,
  jointPain: jointPain,
  morningFatigue: morningFatigue,
  createdAt: DateTime.now().toUtc(),
);

Future<void> _seed(FakeIronDialRepository fake, rust.DayCheckin checkin) =>
    fake.logCheckin(checkin, _today());

void main() {
  test('endOfLocalDay is the last microsecond of the local day', () {
    final end = endOfLocalDay('2026-12-15');
    expect(end.hour, 23);
    expect(end.minute, 59);
    expect(end.second, 59);
    expect(end.millisecond, 999);
    expect(end.microsecond, 999);
  });

  testWidgets('no check-in: CTA + partial estimate label, no Apply', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    expect(find.text('No check-in today'), findsOneWidget);
    expect(find.textContaining('estimated — no check-in yet'), findsOneWidget);
    expect(find.byKey(const ValueKey('readiness-checkin')), findsOneWidget);
    expect(find.byKey(const ValueKey('readiness-apply')), findsNothing);
  });

  testWidgets('good check-in: Train band, score, no Apply, no CTA', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await _seed(fake, _checkin()); // perfect day -> score 100
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    expect(find.text('Train as planned'), findsOneWidget);
    expect(find.byKey(const ValueKey('readiness-score')), findsOneWidget);
    expect(find.textContaining('100'), findsWidgets);
    expect(find.byKey(const ValueKey('readiness-apply')), findsNothing);
    expect(find.byKey(const ValueKey('readiness-checkin')), findsNothing);
  });

  testWidgets('poor sleep: Trimmed band, contributors, Apply trim', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    // Pinned Task 5 case: 300/q3/soreness2/joint1/morning4 -> 56.
    await _seed(
      fake,
      _checkin(
        sleepMinutes: 300,
        sleepQuality: 3,
        soreness: 2,
        jointPain: 1,
        morningFatigue: 4,
      ),
    );
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    expect(find.text('Train trimmed'), findsOneWidget);
    expect(find.textContaining('Soreness'), findsWidgets);
    expect(find.textContaining('(−12)'), findsWidgets);
    expect(find.text('Apply: Express + trim sets'), findsOneWidget);
  });

  testWidgets('joint pain 3: Deload band + warning + Apply deload', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await _seed(fake, _checkin(jointPain: 3));
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    expect(find.text('Deload recommended'), findsOneWidget);
    expect(
      find.text('Joint pain flagged — deload recommended'),
      findsOneWidget,
    );
    expect(find.text('Apply: Deload session'), findsOneWidget);
  });

  testWidgets('readiness card error offers retry and recovers', (tester) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository()
      ..computeReadinessErrorToThrow = const rust.BridgeError.db(
        message: 'readiness unavailable',
      );
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('readiness-retry')), findsOneWidget);

    fake.computeReadinessErrorToThrow = null;
    await _seed(fake, _checkin());
    await tester.tap(find.byKey(const ValueKey('readiness-retry')));
    await tester.pumpAndSettle();

    expect(find.text('No check-in today'), findsNothing);
    expect(find.text('Train as planned'), findsOneWidget);
  });

  testWidgets('Apply Trimmed: express on, start forwards trim to player, '
      'apply consumed one-shot', (tester) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await _seed(
      fake,
      _checkin(
        sleepMinutes: 300,
        sleepQuality: 3,
        soreness: 2,
        jointPain: 1,
        morningFatigue: 4,
      ),
    );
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

    await tester.tap(find.byKey(const ValueKey('readiness-apply')));
    await tester.pumpAndSettle();
    expect(container.read(readinessApplyProvider), ReadinessApply.trim);
    // Trimmed apply also flips the dashboard express override on.
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('express-toggle')))
          .value,
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(fake.recordedVolumeTrims.last, isTrue); // dashboard preview

    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    expect(fake.sessions.single.isExpress, isTrue);
    expect(fake.sessions.single.isDeload, isFalse);
    // Player re-fetch (via ?trim=true) also received the trim.
    expect(fake.recordedVolumeTrims.last, isTrue);
    expect(fake.recordedForceDeloads.last, isFalse);
    // One-shot: consumed by the session start.
    expect(container.read(readinessApplyProvider), isNull);
  });

  testWidgets('Apply Deload: start records forceDeload session', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await _seed(fake, _checkin(jointPain: 3));
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('readiness-apply')));
    await tester.pumpAndSettle();
    expect(fake.recordedForceDeloads.last, isTrue); // dashboard preview

    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    expect(fake.sessions.single.isDeload, isTrue);
    expect(fake.recordedForceDeloads.last, isTrue); // player re-fetch
  });

  testWidgets('Apply trim then edited good check-in clears apply + '
      'express; start is plain', (tester) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await _seed(
      fake,
      _checkin(
        sleepMinutes: 300,
        sleepQuality: 3,
        soreness: 2,
        jointPain: 1,
        morningFatigue: 4,
      ),
    );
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

    await tester.tap(find.byKey(const ValueKey('readiness-apply')));
    await tester.pumpAndSettle();
    expect(container.read(readinessApplyProvider), ReadinessApply.trim);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('express-toggle')))
          .value,
      isTrue,
    );
    expect(fake.recordedVolumeTrims.last, isTrue);
    expect(fake.recordedExpresses.last, isTrue);

    // Edit today's check-in to a good day via the Tracker tab:
    // sleep 300 -> 450, quality 3 -> 5, soreness 2 -> 0,
    // joint 1 -> 0, morning fatigue 4 -> 3 (score 100, Train).
    await tester.tap(find.text('Tracker'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tracker-checkin')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('checkin-save')), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byKey(const ValueKey('checkin-sleep-plus')));
      await tester.pump();
    }
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('checkin-quality-plus')));
      await tester.pump();
    }
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('checkin-soreness-minus')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('checkin-joint-minus')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('checkin-morning-minus')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('checkin-save')));
    await tester.pumpAndSettle();

    // Check-in save cleared the stale one-shot apply.
    expect(container.read(readinessApplyProvider), isNull);

    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('Train as planned'), findsOneWidget);
    expect(find.byKey(const ValueKey('readiness-apply')), findsNothing);
    // The Apply-set express override was dropped with the apply.
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('express-toggle')))
          .value,
      isFalse,
    );
    // Note: no new dashboard fetch is recorded here — the plain
    // (false, false, false) family key is served from cache. The
    // player re-fetch after Start (asserted below) is the recorded
    // plain fetch.

    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    expect(fake.sessions.single.isExpress, isFalse);
    expect(fake.sessions.single.isDeload, isFalse);
    // Player re-fetch (no ?trim/?express from Apply) is plain too.
    expect(fake.recordedVolumeTrims.last, isFalse);
    expect(fake.recordedExpresses.last, isFalse);
    expect(container.read(readinessApplyProvider), isNull);
  });

  testWidgets('check-in sheet save persists fields + bodyweight mirror', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('readiness-checkin')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('checkin-save')), findsOneWidget);

    // Sleep 450 -> 480 ('7h 30m' -> '8h 0m'); quality 3 -> 4.
    await tester.tap(find.byKey(const ValueKey('checkin-sleep-plus')));
    await tester.pump();
    expect(find.textContaining('8h'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('checkin-quality-plus')));
    await tester.pump();
    expect(find.text('4'), findsWidgets);

    await tester.ensureVisible(
      find.byKey(const ValueKey('checkin-bodyweight')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('checkin-bodyweight')),
      '181.5',
    );
    await tester.enterText(
      find.byKey(const ValueKey('checkin-notes')),
      'slept ok',
    );
    await tester.tap(find.byKey(const ValueKey('checkin-save')));
    await tester.pumpAndSettle();

    // Sheet closed; check-in + bodyweight stored; settings mirrored.
    expect(find.byKey(const ValueKey('checkin-save')), findsNothing);
    final stored = fake.checkinsByDate[_today()]!;
    expect(stored.sleepMinutes, 480);
    expect(stored.sleepQuality, 4);
    expect(stored.soreness, 1); // sheet default
    expect(stored.jointPain, 0);
    expect(stored.morningFatigue, 3);
    expect(stored.notes, 'slept ok');
    expect(fake.bodyweightLogsByDate[_today()]!.weightLbs, 181.5);
    expect(fake.settings.bodyweightLbs, 181.5);
    // Dashboard card refreshed from the saved check-in (score 90).
    expect(find.text('Train as planned'), findsOneWidget);
  });

  testWidgets('check-in sheet surfaces BridgeError and stays open', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository()
      ..logCheckinErrorToThrow = const rust.BridgeError.invalidInput(
        message: 'check-in rejected by fake',
      );
    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('readiness-checkin')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('checkin-save')));
    await tester.pumpAndSettle();

    expect(find.text('check-in rejected by fake'), findsOneWidget);
    expect(find.byKey(const ValueKey('checkin-save')), findsOneWidget);
    expect(fake.checkinsByDate, isEmpty);
  });

  testWidgets('sheet reopens existing past check-in for backfill edit', (
    tester,
  ) async {
    _useTallSurface(tester);
    final fake = FakeIronDialRepository();
    final pastDate = localDateString(
      DateTime.now().subtract(const Duration(days: 2)),
    );
    final past = _checkin(
      date: pastDate,
      sleepMinutes: 300,
      sleepQuality: 2,
      soreness: 2,
      jointPain: 1,
      morningFatigue: 4,
    );
    await _seed(fake, past);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey('open-existing'),
                  onPressed: () => showCheckinSheet(context, existing: past),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-existing')));
    await tester.pumpAndSettle();

    // Initial values come from the existing entry (300 min = 5h).
    expect(find.textContaining('5h'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('checkin-sleep-plus')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('checkin-save')));
    await tester.pumpAndSettle();

    // Same date upserted (backfill), nothing stored for today.
    expect(fake.checkinsByDate[pastDate]!.sleepMinutes, 330);
    expect(fake.checkinsByDate.containsKey(_today()), isFalse);
  });

  testWidgets('dashboard_uses_training_week_state_instead_of_calendar_days', (
    tester,
  ) async {
    final fake = FakeIronDialRepository()
      ..sessions.addAll([
        rust.WorkoutSession(
          id: 's-old-1',
          templateId: 'push_a',
          startedAt: DateTime.now().toUtc().subtract(const Duration(days: 21)),
          endedAt: DateTime.now().toUtc().subtract(const Duration(days: 21)),
          weekNumber: 1,
          isDeload: false,
          isExpress: false,
          totalVolumeLbs: 1000,
        ),
        rust.WorkoutSession(
          id: 's-old-2',
          templateId: 'pull_a',
          startedAt: DateTime.now().toUtc().subtract(const Duration(days: 19)),
          endedAt: DateTime.now().toUtc().subtract(const Duration(days: 19)),
          weekNumber: 1,
          isDeload: false,
          isExpress: false,
          totalVolumeLbs: 1000,
        ),
      ]);

    await tester.pumpWidget(_testApp(fake));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Week 1 of 6'), 200);
    // 21-day calendar gap after 2 sessions still shows Week 1 of 6 (not Week 4 of 6).
    expect(find.text('Week 1 of 6'), findsOneWidget);
    expect(find.text('Week 4 of 6'), findsNothing);
  });
}
