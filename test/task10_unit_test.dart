import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/weight_format.dart';
import 'package:irondial/features/analytics/analytics_screen.dart';
import 'package:irondial/features/history/history_screen.dart';
import 'package:irondial/features/settings/settings_screen.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:irondial/widgets/muscle_body_svg.dart';
import 'package:irondial/widgets/powerbell_dial.dart';

rust.LoggedSet _set({
  required String id,
  required String exerciseId,
  required double weightLbs,
  required int reps,
  bool isWarmup = false,
  String? swappedFromId,
  int setNumber = 1,
  int exerciseOrder = 1,
}) => rust.LoggedSet(
  id: id,
  sessionId: 's',
  exerciseId: exerciseId,
  swappedFromId: swappedFromId,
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

rust.SessionDetail _detail(
  String sessionId,
  DateTime startedAt,
  List<rust.LoggedSet> sets,
) => rust.SessionDetail(
  session: rust.WorkoutSession(
    id: sessionId,
    templateId: 'push_a',
    startedAt: startedAt,
    endedAt: startedAt.add(const Duration(hours: 1)),
    weekNumber: 1,
    isDeload: false,
    isExpress: false,
    totalVolumeLbs: 0,
  ),
  sets: sets,
);

void main() {
  group('weight formatter', () {
    test('lbs trims trailing .0', () {
      expect(formatWeight(20, rust.WeightUnit.lbs), '20 lb');
      expect(formatWeight(22.5, rust.WeightUnit.lbs), '22.5 lb');
      expect(formatWeight(0, rust.WeightUnit.lbs), '0 lb');
      expect(formatWeightValue(52.5, rust.WeightUnit.lbs), '52.5');
    });

    test('kg converts x0.45359237 rounded nearest 0.5', () {
      expect(kgValue(52.5), 24.0);
      expect(formatWeight(52.5, rust.WeightUnit.kg), '24 kg');
      expect(kgValue(25), 11.5);
      expect(formatWeight(25, rust.WeightUnit.kg), '11.5 kg');
      expect(kgValue(20), 9.0);
      expect(formatWeight(20, rust.WeightUnit.kg), '9 kg');
      expect(kgValue(286.6), 130.0);
    });

    test('kg roundtrip: 80 kg -> lbs -> display 80.0 kg', () {
      final lbs = kgToLbs(80);
      expect(lbs, closeTo(176.3698, 0.001));
      expect(kgValue(lbs), 80.0);
      expect(formatWeight(lbs, rust.WeightUnit.kg), '80 kg');
      expect(displayValueToLbs(80, rust.WeightUnit.kg), lbs);
      expect(displayValueToLbs(20, rust.WeightUnit.lbs), 20.0);
      expect(kgToLbs(0), 0.0);
      expect(kgToLbs(double.nan), isNaN);
      expect(kgToLbs(double.infinity), double.infinity);
    });

    test('kg tie rounds half away from zero (11.25 kg boundary)', () {
      // lbs whose exact conversion lands on the 11.25 kg tie between
      // 11.0 and 11.5 → rounds up to 11.5.
      final tieLbs = 11.25 / 0.45359237;
      expect(kgValue(tieLbs), 11.5);
      // 2.5 lb (the smallest dial notch halved) is not a tie: 1.0 kg.
      expect(kgValue(2.5), 1.0);
    });
  });

  group('sanitizeDialIncrements', () {
    test('drops <=0/non-finite, clamps [5, 52.5], sorts, dedupes', () {
      expect(
        sanitizeDialIncrements([
          30,
          10,
          10,
          double.nan,
          double.infinity,
          0,
          -5,
          100,
          3,
        ]),
        [5.0, 10.0, 30.0, 52.5],
      );
    });

    test('empty input falls back to the 15-notch Cube Club default', () {
      final result = sanitizeDialIncrements(const []);
      expect(result, PowerBellDial.defaultIncrements);
      expect(result.length, 15);
      expect(result.first, 5.0);
      expect(result.last, 52.5);
    });

    test('all-invalid input also falls back to defaults', () {
      expect(
        sanitizeDialIncrements([0, -1, double.nan]),
        PowerBellDial.defaultIncrements,
      );
    });

    test('clamping can create duplicates that dedupe', () {
      expect(sanitizeDialIncrements([1, 4.9, 5]), [5.0]);
      expect(sanitizeDialIncrements([52.5, 52.5, 60]), [52.5]);
    });

    test('kg edit path: display values convert back then sanitize', () {
      // Entered in kg mode: 2.5/5/10 kg -> lbs via exact inverse,
      // then the usual [5, 52.5] lbs clamp/sort/dedupe.
      final result = sanitizeDialIncrementsForUnit([
        10,
        2.5,
        5,
        5,
      ], rust.WeightUnit.kg);
      expect(result.length, 3);
      expect(result[0], closeTo(kgToLbs(2.5), 1e-9));
      expect(result[1], closeTo(kgToLbs(5), 1e-9));
      expect(result[2], closeTo(kgToLbs(10), 1e-9));
      // 30 kg = 66.1 lb clamps to the 52.5 lb ceiling; lbs mode is
      // unchanged (identity conversion into the same sanitizer).
      expect(sanitizeDialIncrementsForUnit([30], rust.WeightUnit.kg), [52.5]);
      expect(sanitizeDialIncrementsForUnit([30, 10], rust.WeightUnit.lbs), [
        10.0,
        30.0,
      ]);
      // Display side of the same path (lbs -> kg editor text).
      expect(displayWeightForUnit(kgToLbs(80), rust.WeightUnit.kg), '80');
      expect(
        displayWeightForUnit(52.5, rust.WeightUnit.kg),
        formatWeightValue(52.5, rust.WeightUnit.kg),
      );
    });
  });

  group('volume classification', () {
    test('under below min, optimal inside inclusive, high above max', () {
      expect(classifyVolume(5, 12, 16), VolumeStatus.under);
      expect(classifyVolume(11.9, 12, 16), VolumeStatus.under);
      expect(classifyVolume(12, 12, 16), VolumeStatus.optimal);
      expect(classifyVolume(16, 12, 16), VolumeStatus.optimal);
      expect(classifyVolume(16.1, 12, 16), VolumeStatus.high);
      expect(classifyVolume(8, 8, 12), VolumeStatus.optimal);
      expect(classifyVolume(7.5, 8, 12), VolumeStatus.under);
    });

    test('target map: majors 12-16, arms/core + inferred 8-12', () {
      expect(volumeTargetFor(rust.MuscleGroup.chestMid), (12, 16));
      expect(volumeTargetFor(rust.MuscleGroup.lats), (12, 16));
      expect(volumeTargetFor(rust.MuscleGroup.sideDelts), (12, 16));
      expect(volumeTargetFor(rust.MuscleGroup.biceps), (8, 12));
      expect(volumeTargetFor(rust.MuscleGroup.core), (8, 12));
      // Inferred (SPEC silent): forearms/traps/calves.
      expect(volumeTargetFor(rust.MuscleGroup.forearms), (8, 12));
      expect(volumeTargetFor(rust.MuscleGroup.traps), (8, 12));
      expect(volumeTargetFor(rust.MuscleGroup.calves), (8, 12));
      // Inferred (regimen extension): glutes/hamstrings/quads.
      expect(volumeTargetFor(rust.MuscleGroup.glutes), (8, 12));
      expect(volumeTargetFor(rust.MuscleGroup.hamstrings), (8, 12));
      expect(volumeTargetFor(rust.MuscleGroup.quads), (8, 12));
      expect(volumeTargets.length, 17);
    });

    test('new lower-body muscle labels map for all 17 groups', () {
      expect(muscleGroupLabel(rust.MuscleGroup.glutes), 'Glutes');
      expect(muscleGroupLabel(rust.MuscleGroup.hamstrings), 'Hamstrings');
      expect(muscleGroupLabel(rust.MuscleGroup.quads), 'Quads');
      expect(
        rust.MuscleGroup.values
            .map(muscleGroupLabel)
            .every((l) => l.isNotEmpty),
        isTrue,
      );
    });
  });

  group('estimate1RmLbs (Epley)', () {
    test('reps==1 returns weight; otherwise weight*(1+reps/30)', () {
      expect(estimate1RmLbs(100, 1), 100);
      expect(estimate1RmLbs(100, 10), closeTo(133.333, 0.001));
      expect(estimate1RmLbs(0, 10), 0);
      expect(estimate1RmLbs(100, 0), 0);
    });
  });

  group('ladderPointsFor', () {
    test('notch unlock = heaviest weight yet, not Epley PR', () {
      final s1 = _detail('s1', DateTime.utc(2026, 1, 1), [
        _set(id: 'a', exerciseId: 'flat_db_press', weightLbs: 100, reps: 10),
        _set(id: 'b', exerciseId: 'chest_dips', weightLbs: 999, reps: 10),
      ]);
      // Reps-only Epley improvement at the SAME weight (140 > 133.3):
      // NOT a notch unlock. The 200 lb warmup must not count either.
      final s2 = _detail('s2', DateTime.utc(2026, 1, 8), [
        _set(
          id: 'c',
          exerciseId: 'flat_db_press',
          weightLbs: 200,
          reps: 1,
          isWarmup: true,
        ),
        _set(id: 'd', exerciseId: 'flat_db_press', weightLbs: 100, reps: 12),
      ]);
      // Heavier weight at low reps: Epley (119.6) is BELOW s2's, but
      // the new max weight (102.5 > 100) unlocks a notch → annotated.
      final s3 = _detail('s3', DateTime.utc(2026, 1, 15), [
        _set(id: 'e', exerciseId: 'flat_db_press', weightLbs: 102.5, reps: 5),
      ]);
      // Same max weight again with a huge Epley (153.8): no new notch.
      final s4 = _detail('s4', DateTime.utc(2026, 1, 22), [
        _set(id: 'f', exerciseId: 'flat_db_press', weightLbs: 102.5, reps: 15),
      ]);
      final points = ladderPointsFor('flat_db_press', [s1, s2, s3, s4]);
      expect(points.length, 4);
      expect(points[0].epleyLbs, closeTo(133.333, 0.001));
      expect(points[1].epleyLbs, closeTo(140.0, 0.001));
      expect(points[2].epleyLbs, closeTo(119.583, 0.001));
      expect(points.map((p) => p.isNotchUnlock).toList(), [
        false,
        false,
        true,
        false,
      ]);
      // Sessions without the exercise are skipped entirely.
      final only = ladderPointsFor('seated_lat_raise', [s1]);
      expect(only, isEmpty);
    });
  });

  group('history PR helpers', () {
    test('prior best excludes warmups; PR needs strictly beating it', () {
      final prior = priorBestEpleyByExercise([
        _detail('s1', DateTime.utc(2026, 1, 1), [
          _set(id: 'a', exerciseId: 'flat_db_press', weightLbs: 15, reps: 10),
          _set(
            id: 'w',
            exerciseId: 'flat_db_press',
            weightLbs: 50,
            reps: 5,
            isWarmup: true,
          ),
        ]),
      ]);
      expect(prior['flat_db_press'], closeTo(20.0, 0.001));
      // 20 lb × 8 = 25.33 Epley > 20 → PR.
      expect(
        setIsPR(
          _set(id: 'x', exerciseId: 'flat_db_press', weightLbs: 20, reps: 8),
          prior,
        ),
        isTrue,
      );
      // Equal to prior best → not a PR.
      expect(
        setIsPR(
          _set(id: 'y', exerciseId: 'flat_db_press', weightLbs: 15, reps: 10),
          prior,
        ),
        isFalse,
      );
      // Warmup never a PR; unknown exercise never a PR.
      expect(
        setIsPR(
          _set(
            id: 'z',
            exerciseId: 'flat_db_press',
            weightLbs: 30,
            reps: 10,
            isWarmup: true,
          ),
          prior,
        ),
        isFalse,
      );
      expect(
        setIsPR(
          _set(
            id: 'n',
            exerciseId: 'seated_lat_raise',
            weightLbs: 30,
            reps: 10,
          ),
          prior,
        ),
        isFalse,
      );
    });

    test('groupSetsByExercise preserves order and swapped-from', () {
      final detail = _detail('s1', DateTime.utc(2026, 1, 1), [
        _set(
          id: 'a',
          exerciseId: 'incline_db_press',
          weightLbs: 20,
          reps: 8,
          swappedFromId: 'flat_db_press',
          setNumber: 1,
        ),
        _set(
          id: 'b',
          exerciseId: 'chest_dips',
          weightLbs: 180,
          reps: 8,
          setNumber: 1,
          exerciseOrder: 2,
        ),
        _set(
          id: 'c',
          exerciseId: 'incline_db_press',
          weightLbs: 20,
          reps: 7,
          swappedFromId: 'flat_db_press',
          setNumber: 2,
        ),
      ]);
      final groups = groupSetsByExercise(detail);
      expect(groups.map((g) => g.exerciseId).toList(), [
        'incline_db_press',
        'chest_dips',
      ]);
      expect(groups[0].swappedFromId, 'flat_db_press');
      expect(groups[0].sets.map((s) => s.id).toList(), ['a', 'c']);
      expect(groups[1].swappedFromId, isNull);
    });
  });
}
