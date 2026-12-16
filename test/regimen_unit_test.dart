import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/regimen.dart';
import 'package:irondial/providers/repository.dart';
import 'package:irondial/src/rust/api.dart' as rust;

import 'fake_irondial_repository.dart';

rust.PlannedExercise _planned(String exerciseId, {bool isOptional = false}) =>
    rust.PlannedExercise(
      exerciseId: exerciseId,
      targetSets: 3,
      expressSets: 2,
      repMin: 8,
      repMax: 12,
      targetRir: 1,
      restSeconds: 60,
      isOptional: isOptional,
    );

rust.WorkoutTemplate _template(
  String id,
  rust.SplitMode splitMode,
  int dayOrder, {
  bool isExtra = false,
  List<rust.PlannedExercise> planned = const [],
}) => rust.WorkoutTemplate(
  id: id,
  splitMode: splitMode,
  dayOrder: dayOrder,
  title: id,
  planned: planned,
  isExtra: isExtra,
);

List<rust.WorkoutTemplate> _seedTemplates() => [
  _template('push_a', rust.SplitMode.fourDay, 1),
  _template('pull_a', rust.SplitMode.fourDay, 2),
  _template('push_b', rust.SplitMode.fourDay, 3),
  _template('pull_b', rust.SplitMode.fourDay, 4),
  _template('push_a_3day', rust.SplitMode.threeDay, 1),
  _template('pull_a_3day', rust.SplitMode.threeDay, 2),
  _template('full_upper_core', rust.SplitMode.threeDay, 3),
  _template(
    'lower_body_kneesafe',
    rust.SplitMode.fourDay,
    1,
    isExtra: true,
    planned: [_planned('standing_hip_extension')],
  ),
];

List<String> _ids(List<rust.WorkoutTemplate> templates) =>
    templates.map((template) => template.id).toList();

rust.ExerciseDefinition _exercise(String id, List<rust.MuscleGroup> primary) =>
    rust.ExerciseDefinition(
      id: id,
      name: id,
      usesPowerbells: false,
      isCompound: false,
      benchAngle: rust.BenchAngle.none,
      dipBarHeight: rust.DipBarHeight.none,
      kneeLoad: rust.KneeLoad.none,
      loadType: rust.LoadType.bodyweight,
      primaryMuscles: primary,
      secondaryMuscles: const [],
      tempo: '2-1-1-0',
      formCues: const [],
      swapGroupId: 'group',
      svgPoseKey: id,
    );

Map<rust.MuscleGroup, rust.RecoveryZone> _zones([
  Map<rust.MuscleGroup, rust.RecoveryZone> overrides = const {},
]) => {
  for (final group in rust.MuscleGroup.values) group: rust.RecoveryZone.ready,
  ...overrides,
};

rust.WorkoutSession _session(
  String id,
  String templateId, {
  DateTime? endedAt,
}) => rust.WorkoutSession(
  id: id,
  templateId: templateId,
  startedAt: DateTime.utc(2026, 12, 16, 8),
  endedAt: endedAt,
  weekNumber: 1,
  isDeload: false,
  isExpress: false,
  totalVolumeLbs: 0,
);

void main() {
  group('calendarDayLabel', () {
    test('maps split template ids to display day labels', () {
      expect(calendarDayLabel('push_a'), 'Day 1');
      expect(calendarDayLabel('push_a_3day'), 'Day 1');
      expect(calendarDayLabel('pull_a'), 'Day 2');
      expect(calendarDayLabel('pull_a_3day'), 'Day 2');
      expect(calendarDayLabel('full_upper_core'), 'Day 3');
      expect(calendarDayLabel('push_b'), 'Day 4');
      expect(calendarDayLabel('pull_b'), 'Day 5');
      expect(calendarDayLabel('lower_body_kneesafe'), isNull);
      expect(calendarDayLabel('unknown'), isNull);
    });
  });

  group('orderedRotationTemplates', () {
    final templates = _seedTemplates();

    test('empty rotation order falls back to seed order for split', () {
      expect(
        _ids(
          orderedRotationTemplates(
            templates: templates,
            splitMode: rust.SplitMode.fourDay,
            rotationOrder: const [],
          ),
        ),
        ['push_a', 'pull_a', 'push_b', 'pull_b'],
      );
      expect(
        _ids(
          orderedRotationTemplates(
            templates: templates,
            splitMode: rust.SplitMode.threeDay,
            rotationOrder: const [],
          ),
        ),
        ['push_a_3day', 'pull_a_3day', 'full_upper_core'],
      );
    });

    test(
      'custom active-split order wins, missing templates append in seed',
      () {
        expect(
          _ids(
            orderedRotationTemplates(
              templates: templates,
              splitMode: rust.SplitMode.fourDay,
              rotationOrder: const ['pull_b', 'push_a'],
            ),
          ),
          ['pull_b', 'push_a', 'pull_a', 'push_b'],
        );
      },
    );

    test('stale, duplicate, other-split and extra ids are ignored', () {
      expect(
        _ids(
          orderedRotationTemplates(
            templates: templates,
            splitMode: rust.SplitMode.fourDay,
            rotationOrder: const [
              'pull_b',
              'bogus',
              'pull_b',
              'push_a_3day',
              'lower_body_kneesafe',
              'push_a',
            ],
          ),
        ),
        ['pull_b', 'push_a', 'pull_a', 'push_b'],
      );
    });

    test('sorts seed order by dayOrder then id deterministically', () {
      final shuffled = [
        _template('pull_b', rust.SplitMode.fourDay, 4),
        _template('push_b', rust.SplitMode.fourDay, 3),
        _template('b_day', rust.SplitMode.fourDay, 1),
        _template('a_day', rust.SplitMode.fourDay, 1),
        _template('pull_a', rust.SplitMode.fourDay, 2),
      ];
      expect(
        _ids(
          orderedRotationTemplates(
            templates: shuffled,
            splitMode: rust.SplitMode.fourDay,
            rotationOrder: const [],
          ),
        ),
        ['a_day', 'b_day', 'pull_a', 'push_b', 'pull_b'],
      );
    });

    test('does not mutate the input list', () {
      final input = List.of(templates);
      orderedRotationTemplates(
        templates: input,
        splitMode: rust.SplitMode.fourDay,
        rotationOrder: const ['pull_b'],
      );
      expect(_ids(input), _ids(templates));
    });
  });

  group('visibleExtraTemplates', () {
    final templates = _seedTemplates();

    test('hidden unless includeLowerBodyDay is true', () {
      expect(
        visibleExtraTemplates(templates: templates, includeLowerBodyDay: false),
        isEmpty,
      );
      expect(
        _ids(
          visibleExtraTemplates(
            templates: templates,
            includeLowerBodyDay: true,
          ),
        ),
        ['lower_body_kneesafe'],
      );
    });
  });

  group('reorderRotationOrder', () {
    final templates = _seedTemplates();
    const customBoth = [
      'pull_b',
      'push_a',
      'pull_a',
      'push_b',
      'full_upper_core',
      'pull_a_3day',
      'push_a_3day',
    ];

    test('swaps within active split and preserves other split order', () {
      expect(
        reorderRotationOrder(
          allTemplates: templates,
          splitMode: rust.SplitMode.fourDay,
          storedOrder: customBoth,
          templateId: 'pull_b',
          delta: 1,
        ),
        [
          'push_a',
          'pull_b',
          'pull_a',
          'push_b',
          'full_upper_core',
          'pull_a_3day',
          'push_a_3day',
        ],
      );
      expect(
        reorderRotationOrder(
          allTemplates: templates,
          splitMode: rust.SplitMode.fourDay,
          storedOrder: customBoth,
          templateId: 'push_b',
          delta: -1,
        ),
        [
          'pull_b',
          'push_a',
          'push_b',
          'pull_a',
          'full_upper_core',
          'pull_a_3day',
          'push_a_3day',
        ],
      );
    });

    test('seed order baseline reorders without stored order', () {
      expect(
        reorderRotationOrder(
          allTemplates: templates,
          splitMode: rust.SplitMode.fourDay,
          storedOrder: const [],
          templateId: 'pull_a',
          delta: -1,
        ),
        [
          'pull_a',
          'push_a',
          'push_b',
          'pull_b',
          'push_a_3day',
          'pull_a_3day',
          'full_upper_core',
        ],
      );
    });

    test('boundary no-op returns canonical order unchanged', () {
      final firstUp = reorderRotationOrder(
        allTemplates: templates,
        splitMode: rust.SplitMode.fourDay,
        storedOrder: customBoth,
        templateId: 'pull_b',
        delta: -1,
      );
      expect(firstUp, customBoth);
      final lastDown = reorderRotationOrder(
        allTemplates: templates,
        splitMode: rust.SplitMode.fourDay,
        storedOrder: customBoth,
        templateId: 'push_b',
        delta: 1,
      );
      expect(lastDown, customBoth);
    });

    test('unknown or other-split template id is a canonical no-op', () {
      expect(
        reorderRotationOrder(
          allTemplates: templates,
          splitMode: rust.SplitMode.fourDay,
          storedOrder: customBoth,
          templateId: 'full_upper_core',
          delta: -1,
        ),
        customBoth,
      );
      expect(
        reorderRotationOrder(
          allTemplates: templates,
          splitMode: rust.SplitMode.fourDay,
          storedOrder: customBoth,
          templateId: 'bogus',
          delta: 1,
        ),
        customBoth,
      );
    });

    test('works on three-day split preserving four-day order', () {
      expect(
        reorderRotationOrder(
          allTemplates: templates,
          splitMode: rust.SplitMode.threeDay,
          storedOrder: customBoth,
          templateId: 'pull_a_3day',
          delta: -1,
        ),
        [
          'pull_a_3day',
          'full_upper_core',
          'push_a_3day',
          'pull_b',
          'push_a',
          'pull_a',
          'push_b',
        ],
      );
    });
  });

  group('resetRotationOrderForSplit', () {
    final templates = _seedTemplates();
    const customBoth = [
      'pull_b',
      'push_a',
      'pull_a',
      'push_b',
      'full_upper_core',
      'pull_a_3day',
      'push_a_3day',
    ];

    test('restores active split seed order preserving other split', () {
      expect(
        resetRotationOrderForSplit(
          allTemplates: templates,
          splitMode: rust.SplitMode.fourDay,
          storedOrder: customBoth,
        ),
        [
          'push_a',
          'pull_a',
          'push_b',
          'pull_b',
          'full_upper_core',
          'pull_a_3day',
          'push_a_3day',
        ],
      );
      expect(
        resetRotationOrderForSplit(
          allTemplates: templates,
          splitMode: rust.SplitMode.threeDay,
          storedOrder: customBoth,
        ),
        [
          'push_a_3day',
          'pull_a_3day',
          'full_upper_core',
          'pull_b',
          'push_a',
          'pull_a',
          'push_b',
        ],
      );
    });

    test('empty stored order yields seed order for active then other', () {
      expect(
        resetRotationOrderForSplit(
          allTemplates: templates,
          splitMode: rust.SplitMode.fourDay,
          storedOrder: const [],
        ),
        [
          'push_a',
          'pull_a',
          'push_b',
          'pull_b',
          'push_a_3day',
          'pull_a_3day',
          'full_upper_core',
        ],
      );
    });
  });

  group('relativeDayLabel', () {
    test('null history is Never', () {
      expect(relativeDayLabel(null, DateTime(2026, 12, 16, 9)), 'Never');
    });

    test('same local calendar day is Today regardless of elapsed hours', () {
      expect(
        relativeDayLabel(
          DateTime(2026, 12, 16, 0, 1),
          DateTime(2026, 12, 16, 23, 59),
        ),
        'Today',
      );
      expect(
        relativeDayLabel(
          DateTime(2026, 12, 15, 0, 1),
          DateTime(2026, 12, 15, 23, 59),
        ),
        'Today',
      );
    });

    test('calendar boundary uses date difference, not 24h windows', () {
      expect(
        relativeDayLabel(
          DateTime(2026, 12, 15, 23, 55),
          DateTime(2026, 12, 16, 0, 5),
        ),
        'Yesterday',
      );
      expect(
        relativeDayLabel(
          DateTime(2026, 12, 14, 23, 59),
          DateTime(2026, 12, 16, 0, 1),
        ),
        '2 days ago',
      );
      expect(
        relativeDayLabel(
          DateTime(2026, 12, 15, 23, 59),
          DateTime(2026, 12, 17, 0, 1),
        ),
        '2 days ago',
      );
    });

    test('handles month/year boundaries and future skew safely', () {
      expect(
        relativeDayLabel(DateTime(2026, 12, 31, 22), DateTime(2027, 1, 1, 1)),
        'Yesterday',
      );
      expect(
        relativeDayLabel(DateTime(2026, 3, 1, 8), DateTime(2026, 2, 28, 9)),
        'Today',
      );
      expect(
        relativeDayLabel(DateTime(2026, 12, 11, 9), DateTime(2026, 12, 16, 9)),
        '5 days ago',
      );
    });

    test('converts UTC instants to local before comparing dates', () {
      final completedUtc = DateTime.utc(2026, 12, 15, 23, 30);
      final local = completedUtc.toLocal();
      final now = DateTime(local.year, local.month, local.day, 12);
      expect(relativeDayLabel(completedUtc, now), 'Today');
    });
  });

  group('template recovery zone and freshness warning', () {
    final chest = _exercise('chest', const [rust.MuscleGroup.chestMid]);
    final back = _exercise('back', const [
      rust.MuscleGroup.upperBack,
      rust.MuscleGroup.rearDelts,
    ]);
    final calf = _exercise('calf', const [rust.MuscleGroup.calves]);
    final exercises = [chest, back, calf];
    final template = _template(
      'tmpl',
      rust.SplitMode.fourDay,
      1,
      planned: [
        _planned('chest'),
        _planned('calf', isOptional: true),
        _planned('back'),
      ],
    );

    test('worst zone across non-optional planned primary muscles', () {
      expect(
        templateRecoveryZone(
          template: template,
          exercises: exercises,
          zones: _zones({
            rust.MuscleGroup.upperBack: rust.RecoveryZone.recovering,
          }),
        ),
        rust.RecoveryZone.recovering,
      );
      expect(
        templateRecoveryZone(
          template: template,
          exercises: exercises,
          zones: _zones({
            rust.MuscleGroup.chestMid: rust.RecoveryZone.recovering,
            rust.MuscleGroup.rearDelts: rust.RecoveryZone.fatigued,
          }),
        ),
        rust.RecoveryZone.fatigued,
      );
      expect(
        templateRecoveryZone(
          template: template,
          exercises: exercises,
          zones: _zones(),
        ),
        rust.RecoveryZone.ready,
      );
    });

    test('optional exercise primary muscle is excluded', () {
      expect(
        templateRecoveryZone(
          template: template,
          exercises: exercises,
          zones: _zones({rust.MuscleGroup.calves: rust.RecoveryZone.fatigued}),
        ),
        rust.RecoveryZone.ready,
      );
      expect(
        templateFreshnessWarning(
          template: template,
          exercises: exercises,
          zones: _zones({rust.MuscleGroup.calves: rust.RecoveryZone.fatigued}),
        ),
        isNull,
      );
    });

    test('missing zones and unknown planned exercises default safely', () {
      final onlyUnknown = _template(
        'unknown',
        rust.SplitMode.fourDay,
        1,
        planned: [_planned('not_in_catalog')],
      );
      expect(
        templateRecoveryZone(
          template: onlyUnknown,
          exercises: exercises,
          zones: const {},
        ),
        rust.RecoveryZone.ready,
      );
      expect(
        templateFreshnessWarning(
          template: onlyUnknown,
          exercises: exercises,
          zones: const {},
        ),
        isNull,
      );
      expect(
        templateFreshnessWarning(
          template: _template('empty', rust.SplitMode.fourDay, 1),
          exercises: exercises,
          zones: _zones({
            rust.MuscleGroup.chestMid: rust.RecoveryZone.fatigued,
          }),
        ),
        isNull,
      );
    });

    test('warning is null when all primary muscles are ready', () {
      expect(
        templateFreshnessWarning(
          template: template,
          exercises: exercises,
          zones: _zones(),
        ),
        isNull,
      );
    });

    test('warning picks worst zone and deterministic muscle order', () {
      final warning = templateFreshnessWarning(
        template: template,
        exercises: exercises,
        zones: _zones({
          rust.MuscleGroup.chestMid: rust.RecoveryZone.recovering,
          rust.MuscleGroup.upperBack: rust.RecoveryZone.fatigued,
          rust.MuscleGroup.rearDelts: rust.RecoveryZone.fatigued,
        }),
      );
      expect(warning, (
        muscle: rust.MuscleGroup.upperBack,
        zone: rust.RecoveryZone.fatigued,
      ));

      final firstMuscleWins = _exercise('multi', const [
        rust.MuscleGroup.sideDelts,
        rust.MuscleGroup.traps,
      ]);
      final multiTemplate = _template(
        'multi-template',
        rust.SplitMode.fourDay,
        1,
        planned: [_planned('multi')],
      );
      expect(
        templateFreshnessWarning(
          template: multiTemplate,
          exercises: [firstMuscleWins],
          zones: _zones({
            rust.MuscleGroup.sideDelts: rust.RecoveryZone.fatigued,
            rust.MuscleGroup.traps: rust.RecoveryZone.fatigued,
          }),
        ),
        (muscle: rust.MuscleGroup.sideDelts, zone: rust.RecoveryZone.fatigued),
      );
    });

    test('later fatigued muscle overrides earlier recovering muscle', () {
      expect(
        templateFreshnessWarning(
          template: template,
          exercises: exercises,
          zones: _zones({
            rust.MuscleGroup.chestMid: rust.RecoveryZone.recovering,
            rust.MuscleGroup.rearDelts: rust.RecoveryZone.fatigued,
          }),
        ),
        (muscle: rust.MuscleGroup.rearDelts, zone: rust.RecoveryZone.fatigued),
      );
    });

    test('fake pull_b warning excludes optional calf raise', () {
      final zones = _zones({
        rust.MuscleGroup.calves: rust.RecoveryZone.fatigued,
      });
      expect(
        templateRecoveryZone(
          template: FakeIronDialRepository.pullBTemplate,
          exercises: FakeIronDialRepository.catalog,
          zones: zones,
        ),
        rust.RecoveryZone.ready,
      );
      expect(
        templateFreshnessWarning(
          template: FakeIronDialRepository.pullBTemplate,
          exercises: FakeIronDialRepository.catalog,
          zones: zones,
        ),
        isNull,
      );
    });

    test('fake push_a reports fatigued primary chest muscle', () {
      expect(
        templateFreshnessWarning(
          template: FakeIronDialRepository.pushATemplate,
          exercises: FakeIronDialRepository.catalog,
          zones: _zones({
            rust.MuscleGroup.chestMid: rust.RecoveryZone.fatigued,
          }),
        ),
        (muscle: rust.MuscleGroup.chestMid, zone: rust.RecoveryZone.fatigued),
      );
    });
  });

  group('FakeIronDialRepository selected-template support', () {
    test(
      'catalog includes knee-safe exercises and listTemplates extra',
      () async {
        final fake = FakeIronDialRepository();
        final exerciseIds = (await fake.listExercises()).map((e) => e.id);
        expect(
          exerciseIds,
          containsAll([
            'standing_hip_extension',
            'side_lying_hip_abduction',
            'straight_leg_raise',
            'quad_set',
            'standing_calf_raise',
          ]),
        );

        final templates = await fake.listTemplates();
        final extra = templates.singleWhere(
          (template) => template.id == 'lower_body_kneesafe',
        );
        expect(extra.isExtra, isTrue);
        expect(extra.title, 'Lower Body (Knee-Safe)');
        expect(extra.planned.map((planned) => planned.exerciseId), [
          'standing_hip_extension',
          'side_lying_hip_abduction',
          'straight_leg_raise',
          'quad_set',
          'standing_calf_raise',
        ]);
        expect(
          await fake.getTemplate('lower_body_kneesafe'),
          FakeIronDialRepository.lowerBodyTemplate,
        );
      },
    );

    test('records selected ids and returns chosen template/entries', () async {
      final fake = FakeIronDialRepository();
      final pullB = await fake.recommendationForTemplate(
        templateId: 'pull_b',
        express: false,
      );
      expect(pullB.template.id, 'pull_b');
      expect(pullB.entries.map((entry) => entry.exercise.id), [
        'cs_db_row_wide',
        'dip_bar_lsit_hold',
      ]);
      expect(fake.recordedTemplateIds, ['pull_b']);

      final pullA = await fake.recommendationForTemplate(
        templateId: 'pull_a',
        express: false,
      );
      expect(pullA.template.id, 'pull_a');
      expect(pullA.entries.map((entry) => entry.exercise.id), [
        'cs_db_row_wide',
        'seated_lat_raise',
      ]);
      expect(fake.recordedTemplateIds, ['pull_b', 'pull_a']);
    });

    test('selected template ignores next-up history', () async {
      final fake = FakeIronDialRepository();
      fake.sessions.add(
        _session('history', 'push_b', endedAt: DateTime.utc(2026, 12, 16, 9)),
      );
      final selected = await fake.recommendationForTemplate(
        templateId: 'pull_a',
        express: false,
      );
      expect(selected.template.id, 'pull_a');
      expect(
        (await fake.todaysRecommendation(express: false)).template.id,
        'pull_b',
      );
    });

    test('rejects unknown, other-split, and disabled extra ids', () async {
      final fake = FakeIronDialRepository();
      await expectLater(
        fake.recommendationForTemplate(templateId: 'bogus', express: false),
        throwsA(isA<rust.BridgeError>()),
      );
      await expectLater(
        fake.recommendationForTemplate(
          templateId: 'lower_body_kneesafe',
          express: false,
        ),
        throwsA(isA<rust.BridgeError>()),
      );

      fake.updateSettings(splitMode: rust.SplitMode.threeDay);
      await expectLater(
        fake.recommendationForTemplate(templateId: 'push_a', express: false),
        throwsA(isA<rust.BridgeError>()),
      );
    });

    test('accepts enabled extra and disabled extra with session', () async {
      final enabled = FakeIronDialRepository();
      enabled.updateSettings(includeLowerBodyDay: true);
      final workout = await enabled.recommendationForTemplate(
        templateId: 'lower_body_kneesafe',
        express: false,
      );
      expect(workout.template.id, 'lower_body_kneesafe');
      expect(workout.entries.map((entry) => entry.exercise.id), [
        'standing_hip_extension',
        'side_lying_hip_abduction',
        'straight_leg_raise',
        'quad_set',
        'standing_calf_raise',
      ]);

      final resumed = FakeIronDialRepository();
      resumed.sessions.add(_session('resume', 'lower_body_kneesafe'));
      final resumedWorkout = await resumed.recommendationForTemplate(
        templateId: 'lower_body_kneesafe',
        express: false,
      );
      expect(resumedWorkout.template.id, 'lower_body_kneesafe');
    });

    test('mirrors express, trim, deload, calf, and warm-up rules', () async {
      final fake = FakeIronDialRepository();
      final express = await fake.recommendationForTemplate(
        templateId: 'pull_b',
        express: true,
      );
      expect(express.isExpress, isTrue);
      expect(express.entries.first.recommendation.suggestedSets, 3);

      final trimmed = await fake.recommendationForTemplate(
        templateId: 'pull_b',
        express: false,
        volumeTrim: true,
      );
      expect(trimmed.entries.first.recommendation.suggestedSets, 3);
      expect(
        trimmed.entries.first.recommendation.rationale,
        endsWith(' Readiness trim −20%.'),
      );

      final deload = await fake.recommendationForTemplate(
        templateId: 'pull_b',
        express: false,
        forceDeload: true,
        volumeTrim: true,
      );
      expect(deload.isDeloadSuggested, isTrue);
      expect(deload.entries.first.recommendation.badge, 'DELOAD');
      expect(deload.entries.first.recommendation.suggestedSets, 2);
      expect(
        deload.entries.first.recommendation.rationale,
        isNot(contains('Readiness trim')),
      );

      final noCalf = await fake.recommendationForTemplate(
        templateId: 'pull_b',
        express: false,
      );
      expect(
        noCalf.entries.map((entry) => entry.exercise.id),
        isNot(contains('seated_db_calf_raise')),
      );
      fake.updateSettings(includeOptionalCalves: true);
      final withCalf = await fake.recommendationForTemplate(
        templateId: 'pull_b',
        express: false,
      );
      expect(
        withCalf.entries.map((entry) => entry.exercise.id),
        contains('seated_db_calf_raise'),
      );

      final push = await fake.recommendationForTemplate(
        templateId: 'push_a',
        express: false,
      );
      expect(push.entries.first.recommendation.warmupSets, isNotEmpty);
      expect(push.entries[1].recommendation.warmupSets, isEmpty);
    });

    test('three-day split defaults next-up to push_a_3day and lists 3-day '
        'templates', () async {
      final fake = FakeIronDialRepository();
      fake.updateSettings(splitMode: rust.SplitMode.threeDay);
      final templates = await fake.listTemplates();
      expect(
        templates
            .where(
              (template) =>
                  !template.isExtra &&
                  template.splitMode == rust.SplitMode.threeDay,
            )
            .map((template) => template.id),
        ['push_a_3day', 'pull_a_3day', 'full_upper_core'],
      );
      final nextUp = await fake.todaysRecommendation(express: false);
      expect(nextUp.template.id, 'push_a_3day');
      final chosen = await fake.recommendationForTemplate(
        templateId: 'full_upper_core',
        express: false,
      );
      expect(chosen.template.id, 'full_upper_core');
    });

    test('props planned data onto fake rotation templates for freshness', () {
      expect(
        FakeIronDialRepository.pushATemplate.planned.first.exerciseId,
        'flat_db_press',
      );
      expect(
        FakeIronDialRepository.pullBTemplate.planned
            .where((planned) => planned.isOptional)
            .map((planned) => planned.exerciseId),
        ['seated_db_calf_raise'],
      );
    });
  });

  group('providers', () {
    test('templatesProvider and exercisesProvider read fake data', () async {
      final fake = FakeIronDialRepository();
      final container = ProviderContainer(
        overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final templates = await container.read(templatesProvider.future);
      expect(
        templates.map((template) => template.id),
        contains('lower_body_kneesafe'),
      );
      final exercises = await container.read(exercisesProvider.future);
      expect(
        exercises.map((exercise) => exercise.id),
        contains('standing_hip_extension'),
      );
    });

    test('recommendation family selects default vs chosen template', () async {
      final fake = FakeIronDialRepository();
      final container = ProviderContainer(
        overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final defaultWorkout = await container.read(
        todaysRecommendationExpressProvider((false, false, false, null)).future,
      );
      expect(defaultWorkout.template.id, 'push_a');
      expect(fake.recordedTemplateIds, isEmpty);

      final selected = await container.read(
        todaysRecommendationExpressProvider((false, false, false, 'pull_b'))
            .future,
      );
      expect(selected.template.id, 'pull_b');
      expect(fake.recordedTemplateIds, ['pull_b']);
    });
  });
}
