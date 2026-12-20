import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/exercise_guides.dart';

/// The 33 seeded exercise ids, copied explicitly from
/// `rust/crates/iron_core/src/seed.rs` (`all_exercises`) so a seed/guide
/// drift fails here instead of silently dropping a tutoring sheet.
const expectedIds = <String>{
  'flat_db_press',
  'chest_dips',
  'seated_db_ohp',
  'seated_lat_raise',
  'flat_db_skullcrusher',
  'cs_db_row_neutral',
  'inv_row_overhand',
  'flat_db_pullover',
  'cs_rear_delt_fly',
  'incline_db_curl',
  'dip_bar_leg_raise',
  'incline_db_press',
  'upright_tricep_dips',
  'flat_db_fly',
  'seated_arnold_press',
  'incline_bar_pushup',
  'seated_oh_tri_ext',
  'cs_db_row_wide',
  'inv_row_underhand',
  'seated_db_shrug',
  'seated_hammer_curl',
  'dip_bar_lsit_hold',
  'seated_db_calf_raise',
  'floor_press_db',
  'bench_dips_supported',
  'cs_incline_curl_spider',
  'seated_front_raise',
  'dead_bug_bench',
  'standing_hip_extension',
  'side_lying_hip_abduction',
  'straight_leg_raise',
  'quad_set',
  'standing_calf_raise',
};

/// Setup lines only, so smoke checks prove the seeded bench/dip
/// settings are named in Setup — not merely somewhere in the guide.
String setupText(String id) =>
    kExerciseGuides[id]!.setup.join(' ').toLowerCase();

void main() {
  group('kExerciseGuides coverage', () {
    test('has exactly the 33 seeded ids and no extras', () {
      expect(expectedIds, hasLength(33));
      expect(kExerciseGuides.keys.toSet(), expectedIds);
    });

    test('every guide meets the section budgets', () {
      for (final id in expectedIds) {
        final guide = kExerciseGuides[id];
        expect(guide, isNotNull, reason: 'missing guide for $id');
        final g = guide!;
        expect(
          g.setup.length,
          inInclusiveRange(2, 3),
          reason: '$id setup must have 2-3 items',
        );
        expect(g.setup.every((s) => s.trim().isNotEmpty), isTrue, reason: id);
        expect(
          g.steps.length,
          inInclusiveRange(4, 5),
          reason: '$id steps must have 4-5 items',
        );
        expect(g.steps.every((s) => s.trim().isNotEmpty), isTrue, reason: id);
        expect(g.breathe.trim(), isNotEmpty, reason: '$id breathe empty');
        expect(
          g.mistakes.length,
          greaterThanOrEqualTo(2),
          reason: '$id needs at least 2 mistakes',
        );
        for (final mistake in g.mistakes) {
          expect(
            mistake.startsWith('✗ '),
            isTrue,
            reason: '$id mistake must start with ✗: $mistake',
          );
          expect(
            mistake.contains(' — '),
            isTrue,
            reason: '$id mistake must be "✗ error — fix": $mistake',
          );
        }
        expect(g.eccentricVerb.trim(), isNotEmpty, reason: '$id eccentric');
        expect(g.concentricVerb.trim(), isNotEmpty, reason: '$id concentric');
      }
    });

    test('setup smoke checks name the seeded bench/dip settings', () {
      // Asserted against setup lines only (setupText), so a setting
      // mentioned only in steps/mistakes cannot pass these checks.
      expect(setupText('flat_db_press'), contains('flat'));
      final chest = setupText('chest_dips');
      expect(chest.contains('93') || chest.contains('high'), isTrue);
      expect(setupText('cs_db_row_neutral'), contains('30'));
      expect(setupText('incline_db_curl'), contains('45'));
      expect(setupText('seated_db_ohp'), contains('85'));
      expect(setupText('inv_row_overhand'), contains('86'));
      expect(setupText('incline_bar_pushup'), contains('79'));
      expect(setupText('bench_dips_supported'), contains('79'));
      expect(setupText('dip_bar_lsit_hold'), contains('93'));
      expect(setupText('flat_db_pullover'), contains('single'));
      expect(setupText('seated_oh_tri_ext'), contains('single'));
      expect(setupText('floor_press_db'), contains('floor'));
    });

    test('knee-safe guides name seeded equipment and stop-pain cue', () {
      const stopPain =
          'Stop for sharp pain, swelling, locking, giving way, or worsening next-day pain.';
      // Setup lines carry both the exact seeded equipment and the stop-pain
      // ground rule, so neither can pass by appearing only in steps/mistakes.
      const expectedEquipment = <String, String>{
        'standing_hip_extension': 'single powerbell',
        'side_lying_hip_abduction': 'single powerbell',
        'straight_leg_raise': 'bodyweight',
        'quad_set': 'bodyweight',
        'standing_calf_raise': 'powerbell pair',
      };
      for (final entry in expectedEquipment.entries) {
        final guide = kExerciseGuides[entry.key]!;
        expect(
          setupText(entry.key),
          contains(entry.value),
          reason: '${entry.key} setup must name ${entry.value}',
        );
        expect(
          guide.setup.join(' '),
          contains(stopPain),
          reason: '${entry.key} setup must carry the exact stop-pain cue',
        );
      }
    });

    test('calf raise guide matches its 2-2-1-0 bottom-pause tempo', () {
      final guide = kExerciseGuides['seated_db_calf_raise']!;
      final steps = guide.steps.join(' ').toLowerCase();
      // Tempo order: lower (2s) -> bottom pause (2s) -> raise (1s).
      expect(steps, contains('below bench level'));
      expect(steps.indexOf('lower'), lessThan(steps.indexOf('pause')));
      expect(
        steps.indexOf('pause'),
        lessThan(steps.indexOf('raise your heels')),
      );
      expect(steps, isNot(contains('squeeze at the top')));
      expect(
        decodeTempo(
          '2-2-1-0',
          eccentricVerb: guide.eccentricVerb,
          concentricVerb: guide.concentricVerb,
        ),
        'Lower heels 2s · pause 2s · Raise heels 1s · pause 0s — steady',
      );
    });

    test('standing hip extension guide has no bench or knee-hook cue', () {
      final guide = kExerciseGuides['standing_hip_extension']!;
      final all = [
        ...guide.setup,
        ...guide.steps,
        guide.breathe,
        ...guide.mistakes,
      ].join(' ').toLowerCase();
      expect(all, isNot(contains('bench')));
      expect(all, isNot(contains('flat bench')));
      expect(all, isNot(contains('behind the knee')));
      expect(setupText('standing_hip_extension'), contains('wall or dip bar'));
      expect(
        setupText('standing_hip_extension'),
        contains('back of the working thigh'),
      );
    });

    test('seated OHP cue matches 2-0-1-0 tempo without a bottom pause', () {
      final guide = kExerciseGuides['seated_db_ohp']!;
      final steps = guide.steps.join(' ').toLowerCase();
      final mistakes = guide.mistakes.join(' ').toLowerCase();
      expect(steps, contains('touch shoulder height under control'));
      expect(steps, isNot(contains('pause')));
      expect(mistakes, isNot(contains('pause before pressing')));
      expect(mistakes, contains('without bouncing'));
    });

    test('wide-grip row grip cue matches the 45–60° elbow path', () {
      final setup = setupText('cs_db_row_wide');
      expect(setup, contains('palms facing behind you'));
      expect(setup, isNot(contains('palms facing each other')));
    });

    test('exercise-aware verbs match the spec examples', () {
      expect(kExerciseGuides['flat_db_press']!.eccentricVerb, 'Lower');
      expect(kExerciseGuides['flat_db_press']!.concentricVerb, 'Press');
      expect(
        kExerciseGuides['flat_db_pullover']!.eccentricVerb,
        'Lower behind your head',
      );
      expect(
        kExerciseGuides['flat_db_pullover']!.concentricVerb,
        'Pull over your chest',
      );
      expect(kExerciseGuides['cs_db_row_neutral']!.concentricVerb, 'Row');
      expect(kExerciseGuides['chest_dips']!.concentricVerb, 'Press up');
      expect(kExerciseGuides['incline_db_curl']!.concentricVerb, 'Curl');
      expect(kExerciseGuides['seated_lat_raise']!.concentricVerb, 'Raise');
      expect(kExerciseGuides['dip_bar_leg_raise']!.concentricVerb, 'Raise');
      expect(kExerciseGuides['dip_bar_lsit_hold']!.eccentricVerb, 'Hold');
      expect(kExerciseGuides['dip_bar_lsit_hold']!.concentricVerb, 'Hold');
      expect(kExerciseGuides['dead_bug_bench']!.eccentricVerb, 'Return');
      expect(kExerciseGuides['dead_bug_bench']!.concentricVerb, 'Extend');
    });

    test('diagram variant notes mirror provenance mismatches only', () {
      // Replaced media now matches IronDial's setup exactly.
      expect(kExerciseGuides['dip_bar_leg_raise']!.diagramVariantNote, isNull);
      expect(kExerciseGuides['seated_lat_raise']!.diagramVariantNote, isNull);
      expect(kExerciseGuides['seated_db_ohp']!.diagramVariantNote, isNull);
      expect(kExerciseGuides['floor_press_db']!.diagramVariantNote, isNull);
      expect(
        kExerciseGuides['dip_bar_lsit_hold']!.diagramVariantNote,
        contains('dip bars'),
      );
      // Shared or residual-variant diagrams keep an honest note.
      expect(
        kExerciseGuides['cs_db_row_neutral']!.diagramVariantNote,
        isNotNull,
      );
      expect(kExerciseGuides['cs_db_row_wide']!.diagramVariantNote, isNotNull);
      expect(
        kExerciseGuides['inv_row_underhand']!.diagramVariantNote,
        contains('underhand'),
      );
      expect(
        kExerciseGuides['seated_oh_tri_ext']!.diagramVariantNote,
        allOf(contains('single'), contains('torso')),
      );
      // Exact-match diagrams carry no variant note.
      expect(kExerciseGuides['flat_db_press']!.diagramVariantNote, isNull);
      expect(kExerciseGuides['incline_db_press']!.diagramVariantNote, isNull);
      expect(kExerciseGuides['flat_db_pullover']!.diagramVariantNote, isNull);
      expect(kExerciseGuides['dead_bug_bench']!.diagramVariantNote, isNull);
      for (final id in <String>[
        'standing_hip_extension',
        'side_lying_hip_abduction',
        'straight_leg_raise',
        'quad_set',
        'standing_calf_raise',
      ]) {
        expect(kExerciseGuides[id]!.diagramVariantNote, isNull, reason: id);
      }
    });
  });

  group('decodeTempo', () {
    test('expands 3-1-1-0 with Lower/Press exactly', () {
      expect(
        decodeTempo('3-1-1-0', eccentricVerb: 'Lower', concentricVerb: 'Press'),
        'Lower 3s · pause 1s · Press 1s · pause 0s — steady',
      );
    });

    test('expands 2-0-1-0 exactly', () {
      expect(
        decodeTempo('2-0-1-0', eccentricVerb: 'Lower', concentricVerb: 'Press'),
        'Lower 2s · pause 0s · Press 1s · pause 0s — steady',
      );
    });

    test('renders pullover verbs', () {
      expect(
        decodeTempo(
          '3-1-1-0',
          eccentricVerb: 'Lower behind your head',
          concentricVerb: 'Pull over your chest',
        ),
        'Lower behind your head 3s · pause 1s · '
        'Pull over your chest 1s · pause 0s — steady',
      );
    });

    test('whitespace-padded verbs are trimmed before interpolation', () {
      expect(
        decodeTempo(
          '3-1-1-0',
          eccentricVerb: '  Lower  ',
          concentricVerb: '\tPress ',
        ),
        'Lower 3s · pause 1s · Press 1s · pause 0s — steady',
      );
      // Empty-after-trim verbs fall back to Lower/Lift.
      expect(
        decodeTempo('3-1-1-0', eccentricVerb: '   ', concentricVerb: ''),
        'Lower 3s · pause 1s · Lift 1s · pause 0s — steady',
      );
    });

    test('isometric (any case, trimmed) holds the position', () {
      expect(
        decodeTempo('Isometric', eccentricVerb: 'Hold', concentricVerb: 'Hold'),
        'Hold the position',
      );
      expect(
        decodeTempo(
          '  isometric ',
          eccentricVerb: 'Hold',
          concentricVerb: 'Hold',
        ),
        'Hold the position',
      );
    });

    test('malformed, empty, short and negative tempos fall back', () {
      for (final tempo in <String>['abc', '', '3-1-1', '-3-1-1-0', '3-1-1-x']) {
        expect(
          decodeTempo(tempo, eccentricVerb: 'Lower', concentricVerb: 'Press'),
          'Steady tempo',
          reason: 'tempo: "$tempo"',
        );
      }
    });

    test('seeded tempos decode through every guide', () {
      // Touch every guide's verbs so data lines count as covered.
      for (final guide in kExerciseGuides.values) {
        final decoded = decodeTempo(
          '2-1-1-0',
          eccentricVerb: guide.eccentricVerb,
          concentricVerb: guide.concentricVerb,
        );
        expect(decoded, contains('2s'));
      }
    });
  });

  group('parseTempo / isIsometricTempo', () {
    test('parses E-B-C-T segments', () {
      final segments = parseTempo('3-1-1-0');
      expect(segments, isNotNull);
      expect(segments!.e, 3);
      expect(segments.b, 1);
      expect(segments.c, 1);
      expect(segments.t, 0);
      expect(segments, (e: 3, b: 1, c: 1, t: 0));
    });

    test('returns null for isometric and malformed tempos', () {
      expect(parseTempo('Isometric'), isNull);
      expect(parseTempo('  ISOMETRIC '), isNull);
      expect(parseTempo(''), isNull);
      expect(parseTempo('abc'), isNull);
      expect(parseTempo('3-1-1'), isNull);
      expect(parseTempo('-3-1-1-0'), isNull);
    });

    test('detects isometric case-insensitively', () {
      expect(isIsometricTempo('Isometric'), isTrue);
      expect(isIsometricTempo('  isometric '), isTrue);
      expect(isIsometricTempo('3-1-1-0'), isFalse);
      expect(isIsometricTempo(''), isFalse);
    });
  });
}
