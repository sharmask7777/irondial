import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/tracker_dates.dart';
import 'package:irondial/core/weight_format.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;

import 'fake_irondial_repository.dart';

rust.DayCheckin _checkin(
  String date, {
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
  createdAt: DateTime.utc(2026, 12, 15, 6),
);

rust.WorkoutSession _session(String id, DateTime? endedAt) =>
    rust.WorkoutSession(
      id: id,
      templateId: 'push_a',
      startedAt: DateTime(2026, 12, 15, 7),
      endedAt: endedAt,
      weekNumber: 1,
      isDeload: false,
      isExpress: false,
      totalVolumeLbs: 1000,
    );

String _daysAgo(int days) {
  final now = DateTime.now();
  return localDateString(DateTime(now.year, now.month, now.day - days));
}

void main() {
  group('tracker_dates helpers', () {
    test('localDateString keeps local calendar date at day edges', () {
      expect(localDateString(DateTime(2026, 12, 15, 23, 30)), '2026-12-15');
      expect(localDateString(DateTime(2026, 12, 16, 0, 30)), '2026-12-16');
      expect(localDateString(DateTime(2026, 1, 5, 9)), '2026-01-05');
    });

    test('localDateString converts non-local instants to local', () {
      final utc = DateTime.utc(2026, 12, 15, 23, 30);
      final local = utc.toLocal();
      final expected =
          '${local.year.toString().padLeft(4, '0')}-'
          '${local.month.toString().padLeft(2, '0')}-'
          '${local.day.toString().padLeft(2, '0')}';
      expect(localDateString(utc), expected);
    });

    test('endOfLocalDay is 23:59:59 local on the given date', () {
      final end = endOfLocalDay('2026-12-15');
      expect(end.hour, 23);
      expect(end.minute, 59);
      expect(end.second, 59);
      expect(end.isUtc, isFalse);
      expect(localDateString(end), '2026-12-15');
    });

    test('activeWorkoutDates uses finished sessions only (local dates)', () {
      final active = activeWorkoutDates([
        _session('a', DateTime(2026, 12, 15, 23, 30)),
        _session('b', DateTime(2026, 12, 15, 8)),
        _session('c', null),
      ]);
      expect(active, {'2026-12-15'});
    });
  });

  group('computeStreak Dart port (mirrors Rust tracker tests)', () {
    test('empty is zero', () {
      expect(computeStreak(const {}, '2026-12-15'), 0);
    });

    test('today only is one', () {
      expect(computeStreak({'2026-12-15'}, '2026-12-15'), 1);
    });

    test('consecutive days count all', () {
      expect(
        computeStreak({'2026-12-13', '2026-12-14', '2026-12-15'}, '2026-12-15'),
        3,
      );
    });

    test('bridges one inactive day but counts active only', () {
      expect(
        computeStreak({'2026-12-13', '2026-12-12', '2026-12-15'}, '2026-12-15'),
        3,
      );
    });

    test('today inactive grace keeps the run', () {
      expect(computeStreak({'2026-12-14', '2026-12-13'}, '2026-12-15'), 2);
    });

    test('breaks after two inactive days returning zero', () {
      expect(computeStreak({'2026-12-13'}, '2026-12-15'), 0);
    });

    test('double gap mid-run ends the run at the gap', () {
      expect(
        computeStreak({'2026-12-15', '2026-12-12', '2026-12-11'}, '2026-12-15'),
        1,
      );
    });

    test('today-inactive grace then bridge counts active only', () {
      expect(computeStreak({'2026-12-14', '2026-12-12'}, '2026-12-15'), 2);
    });

    test('crosses month boundary', () {
      expect(
        computeStreak({'2026-11-29', '2026-11-30', '2026-12-01'}, '2026-12-01'),
        3,
      );
    });

    test('ignores future dates', () {
      expect(
        computeStreak({'2026-12-15', '2026-12-16', '2026-12-17'}, '2026-12-15'),
        1,
      );
    });

    test('invalid today is zero, not a throw', () {
      expect(computeStreak({'2026-12-15'}, 'not-a-date'), 0);
      expect(computeStreak({'garbage'}, '2026-12-15'), 0);
    });
  });

  group('measurement display helpers', () {
    test('lbs unit displays inches (cm / 2.54), kg displays cm', () {
      expect(cmToDisplay(254, rust.WeightUnit.lbs), 100);
      expect(cmToDisplay(254, rust.WeightUnit.kg), 254);
      expect(displayToCm(100, rust.WeightUnit.lbs), 254);
      expect(displayToCm(254, rust.WeightUnit.kg), 254);
    });
  });

  group('fake tracker CRUD', () {
    test('checkin upsert, get, chronological range; future rejected', () async {
      final fake = FakeIronDialRepository();
      expect(await fake.getCheckin('2026-12-14'), isNull);
      expect(await fake.listCheckins('2026-12-13', '2026-12-15'), isEmpty);

      await fake.logCheckin(_checkin('2026-12-15'), '2026-12-15');
      await fake.logCheckin(_checkin('2026-12-13'), '2026-12-15');
      // Same-date correction replaces.
      await fake.logCheckin(
        _checkin('2026-12-15', sleepMinutes: 300),
        '2026-12-15',
      );
      expect((await fake.getCheckin('2026-12-15'))?.sleepMinutes, 300);

      final range = await fake.listCheckins('2026-12-13', '2026-12-15');
      expect(range.map((c) => c.date), ['2026-12-13', '2026-12-15']);

      expect(
        () => fake.logCheckin(_checkin('2026-12-16'), '2026-12-15'),
        throwsArgumentError,
      );
    });

    test('bodyweight log returns log and list returns trend points', () async {
      final fake = FakeIronDialRepository();
      expect(await fake.listBodyweight(), isEmpty);

      final first = await fake.logBodyweight('2026-12-13', 182, '2026-12-15');
      expect(first.date, '2026-12-13');
      expect(first.weightLbs, 182);
      await fake.logBodyweight('2026-12-15', 181, '2026-12-15');

      final points = await fake.listBodyweight();
      expect(points.map((p) => p.date), [
        '2026-12-13',
        '2026-12-14',
        '2026-12-15',
      ]);
      expect(points[0].weightLbs, 182);
      expect(points[0].avg7Lbs, 182);
      expect(points[1].weightLbs, isNull);
      expect(points[1].avg7Lbs, 182);
      expect(points[2].weightLbs, 181);
      expect(points[2].avg7Lbs, 181.5);

      expect(
        () => fake.logBodyweight('2026-12-16', 180, '2026-12-15'),
        throwsArgumentError,
      );
    });

    test(
      'measurement upsert replaces by (date, site); list ordering',
      () async {
        final fake = FakeIronDialRepository();
        rust.Measurement m(
          String siteDate,
          rust.MeasurementSite site,
          double v,
        ) => rust.Measurement(
          date: siteDate,
          site: site,
          valueCm: v,
          createdAt: DateTime.utc(2026, 12, 15, 6),
        );

        await fake.upsertMeasurement(
          m('2026-12-15', rust.MeasurementSite.waist, 84),
        );
        await fake.upsertMeasurement(
          m('2026-12-15', rust.MeasurementSite.chest, 100),
        );
        await fake.upsertMeasurement(
          m('2026-12-15', rust.MeasurementSite.waist, 83),
        );

        final list = await fake.listMeasurements();
        expect(list.length, 2);
        expect(list.map((x) => x.site), [
          rust.MeasurementSite.chest,
          rust.MeasurementSite.waist,
        ]);
        expect(list.last.valueCm, 83);
      },
    );
  });

  group('fake computeReadiness (same penalty formula as Rust)', () {
    test('poor sleep day scores 56 / Trimmed (Rust bridge case)', () async {
      final fake = FakeIronDialRepository();
      await fake.logCheckin(
        _checkin(
          '2026-12-15',
          sleepMinutes: 300,
          sleepQuality: 3,
          soreness: 2,
          jointPain: 1,
          morningFatigue: 4,
        ),
        '2026-12-15',
      );
      final report = await fake.computeReadiness(
        '2026-12-15',
        DateTime.utc(2026, 12, 15, 12),
      );
      expect(report.hasCheckin, isTrue);
      expect(report.score, 56);
      expect(report.band, rust.ReadinessBand.trimmed);
      expect(report.contributors.fold<int>(0, (sum, c) => sum + c.penalty), 44);
    });

    test('joint pain 3 forces Deload band', () async {
      final fake = FakeIronDialRepository();
      await fake.logCheckin(_checkin('2026-12-15', jointPain: 3), '2026-12-15');
      final report = await fake.computeReadiness(
        '2026-12-15',
        DateTime.utc(2026, 12, 15, 12),
      );
      expect(report.band, rust.ReadinessBand.deload);
    });

    test('no check-in and no sessions is a partial 100 / Train', () async {
      final fake = FakeIronDialRepository();
      final report = await fake.computeReadiness(
        '2026-12-15',
        DateTime.utc(2026, 12, 15, 12),
      );
      expect(report.hasCheckin, isFalse);
      expect(report.score, 100);
      expect(report.band, rust.ReadinessBand.train);
      expect(report.contributors, isEmpty);
    });

    test('trackerStreak delegates to the Dart port', () async {
      final fake = FakeIronDialRepository();
      expect(
        await fake.trackerStreak([
          '2026-12-13',
          '2026-12-12',
          '2026-12-15',
        ], '2026-12-15'),
        3,
      );
      expect(await fake.trackerStreak(['2026-12-13'], '2026-12-15'), 0);
    });
  });

  group('fake volume_trim in todaysRecommendation', () {
    test(
      'trim scales sets max(2, floor(*0.8)) and appends rationale',
      () async {
        final fake = FakeIronDialRepository();
        final plain = await fake.todaysRecommendation(express: false);
        expect(plain.entries.first.recommendation.suggestedSets, 4);

        final trimmed = await fake.todaysRecommendation(
          express: false,
          volumeTrim: true,
        );
        final entry = trimmed.entries.first;
        expect(entry.recommendation.suggestedSets, 3);
        expect(
          entry.recommendation.badge,
          plain.entries.first.recommendation.badge,
        );
        expect(
          entry.recommendation.rationale,
          endsWith(' Readiness trim −20%.'),
        );
        expect(fake.recordedVolumeTrims, [false, true]);
      },
    );

    test('express sets are trimmed after the express mapping', () async {
      final fake = FakeIronDialRepository();
      final trimmed = await fake.todaysRecommendation(
        express: true,
        volumeTrim: true,
      );
      // Express maps 4 -> 3; trim then floors 3 * 0.8 -> 2.
      expect(trimmed.entries.first.recommendation.suggestedSets, 2);
    });

    test('deload precedence: trim ignored when deload is effective', () async {
      final fake = FakeIronDialRepository();
      final deloadTrim = await fake.todaysRecommendation(
        express: false,
        forceDeload: true,
        volumeTrim: true,
      );
      final entry = deloadTrim.entries.first;
      expect(entry.recommendation.badge, 'DELOAD');
      expect(entry.recommendation.rationale, isNot(contains('Readiness trim')));
      // Deload transform: max(2, floor(4 * 0.6)) = 2.
      expect(entry.recommendation.suggestedSets, 2);
    });
  });

  group('providers', () {
    test(
      'readinessApplyProvider is one-shot state consumed by caller',
      () async {
        final fake = FakeIronDialRepository();
        final container = ProviderContainer(
          overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        expect(container.read(readinessApplyProvider), isNull);

        container.read(readinessApplyProvider.notifier).state =
            ReadinessApply.trim;
        // Consume like dashboard start will (Task 6): read once, reset.
        final consumed = container.read(readinessApplyProvider);
        container.read(readinessApplyProvider.notifier).state = null;
        expect(container.read(readinessApplyProvider), isNull);

        final today = await fake.todaysRecommendation(
          express: false,
          volumeTrim: consumed == ReadinessApply.trim,
        );
        expect(fake.recordedVolumeTrims, [true]);
        expect(today.entries.first.recommendation.suggestedSets, 3);
      },
    );

    test('readinessToday and readinessForDate read through the fake', () async {
      final fake = FakeIronDialRepository();
      final today = _daysAgo(0);
      await fake.logCheckin(
        _checkin(
          today,
          sleepMinutes: 300,
          sleepQuality: 3,
          soreness: 2,
          jointPain: 1,
          morningFatigue: 4,
        ),
        today,
      );
      final container = ProviderContainer(
        overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final report = await container.read(readinessTodayProvider.future);
      expect(report.band, rust.ReadinessBand.trimmed);
      expect(report.score, 56);

      final historic = await container.read(
        readinessForDateProvider(today).future,
      );
      expect(historic.score, 56);
    });

    test('recentCheckinsProvider covers the last 28 days only', () async {
      final fake = FakeIronDialRepository();
      final today = _daysAgo(0);
      await fake.logCheckin(_checkin(_daysAgo(10)), today);
      await fake.logCheckin(_checkin(_daysAgo(40)), today);
      final container = ProviderContainer(
        overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final recent = await container.read(recentCheckinsProvider.future);
      expect(recent.map((c) => c.date), [_daysAgo(10)]);
    });

    test(
      'streakProvider combines finished sessions and check-in dates',
      () async {
        final fake = FakeIronDialRepository();
        final today = _daysAgo(0);
        fake.sessions.add(
          _session('s1', DateTime.now().subtract(const Duration(days: 2))),
        );
        await fake.logCheckin(_checkin(today), today);
        await fake.logCheckin(_checkin(_daysAgo(3)), today);
        final container = ProviderContainer(
          overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        // today check-in, yesterday bridged, today-2 session, today-3 check-in.
        expect(await container.read(streakProvider.future), 3);
      },
    );

    test('trend and measurement providers read through', () async {
      final fake = FakeIronDialRepository();
      await fake.logBodyweight('2026-12-15', 181, '2026-12-15');
      await fake.upsertMeasurement(
        rust.Measurement(
          date: '2026-12-15',
          site: rust.MeasurementSite.waist,
          valueCm: 84,
          createdAt: DateTime.utc(2026, 12, 15, 6),
        ),
      );
      final container = ProviderContainer(
        overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final trend = await container.read(bodyweightTrendProvider.future);
      expect(trend.single.weightLbs, 181);
      final measurements = await container.read(measurementsProvider.future);
      expect(measurements.single.valueCm, 84);
    });
  });
}
