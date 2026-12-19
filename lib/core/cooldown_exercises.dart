import '../src/rust/api.dart' as rust;
import 'exercise_guides.dart';

/// Metadata for one cooldown checklist stretch, pairing the exact
/// checklist label from `seed.rs` with a synthetic [ExerciseDefinition]
/// and hold-time label so it reuses `showHowToSheet` and
/// `ExerciseDiagram`.
class CooldownStretch {
  final String checklistLabel;
  final String holdLabel;
  final rust.ExerciseDefinition exercise;

  const CooldownStretch({
    required this.checklistLabel,
    required this.holdLabel,
    required this.exercise,
  });
}

/// Ordered cooldown checklist items matching `seed.rs`
/// `cooldown_checklist()` (SPEC §3.2).
const List<CooldownStretch> kCooldownStretches = [
  CooldownStretch(
    checklistLabel:
        'Assisted lat stretch holding Dip Bar (High 93 cm) — 30s/side.',
    holdLabel: 'Hold 30s per side — steady nasal breathing',
    exercise: rust.ExerciseDefinition(
      id: 'cooldown_lat_stretch',
      name: 'Assisted Lat Stretch (Dip Bar)',
      usesPowerbells: false,
      isCompound: false,
      benchAngle: rust.BenchAngle.none,
      dipBarHeight: rust.DipBarHeight.high93Cm,
      kneeLoad: rust.KneeLoad.none,
      loadType: rust.LoadType.isometricSeconds,
      primaryMuscles: [rust.MuscleGroup.lats],
      secondaryMuscles: [],
      // 2-2-2-0 paces the start/end SVG crossfade smoothly while
      // `holdLabel` overrides the displayed tempo line in HowToSheet.
      tempo: '2-2-2-0',
      formCues: [
        'Keep a soft bend in the knees and sink your hips back until '
            'you feel a gentle length along the side of your back — '
            'never force the shoulder into pain.',
      ],
      swapGroupId: 'cooldown',
      svgPoseKey: 'cooldown_lat_stretch',
    ),
  ),
  CooldownStretch(
    checklistLabel: 'Seated bench thoracic rotation — 30s/side.',
    holdLabel: 'Hold 30s per side — steady nasal breathing',
    exercise: rust.ExerciseDefinition(
      id: 'cooldown_thoracic_rotation',
      name: 'Seated Bench Thoracic Rotation',
      usesPowerbells: false,
      isCompound: false,
      benchAngle: rust.BenchAngle.flat0,
      dipBarHeight: rust.DipBarHeight.none,
      kneeLoad: rust.KneeLoad.none,
      loadType: rust.LoadType.isometricSeconds,
      primaryMuscles: [rust.MuscleGroup.upperBack],
      secondaryMuscles: [],
      tempo: '2-2-2-0',
      formCues: [
        'Keep both knees and hips pointing straight ahead so the '
            'rotation comes from your upper back, not your lower back.',
      ],
      swapGroupId: 'cooldown',
      svgPoseKey: 'cooldown_thoracic_rotation',
    ),
  ),
  CooldownStretch(
    checklistLabel: 'Wrist flexor & extensor stretch — 30s.',
    holdLabel: 'Hold 30s total (15s each position) — breathe steadily',
    exercise: rust.ExerciseDefinition(
      id: 'cooldown_wrist_stretch',
      name: 'Wrist Flexor & Extensor Stretch',
      usesPowerbells: false,
      isCompound: false,
      benchAngle: rust.BenchAngle.none,
      dipBarHeight: rust.DipBarHeight.none,
      kneeLoad: rust.KneeLoad.none,
      loadType: rust.LoadType.isometricSeconds,
      primaryMuscles: [rust.MuscleGroup.forearms],
      secondaryMuscles: [],
      tempo: '2-2-2-0',
      formCues: [
        'Use light finger pressure only — stop at a mild forearm '
            'stretch and never yank the wrist joint.',
      ],
      swapGroupId: 'cooldown',
      svgPoseKey: 'cooldown_wrist_stretch',
    ),
  ),
];

/// Lookup map of hold-time labels by cooldown stretch ID.
final Map<String, String> kCooldownHoldLabels = {
  for (final item in kCooldownStretches) item.exercise.id: item.holdLabel,
};

/// Coaching guides for the three cooldown stretches, keyed by
/// [CooldownStretch.exercise.id] / `svgPoseKey`.
const Map<String, ExerciseGuide> kCooldownGuides = {
  'cooldown_lat_stretch': ExerciseGuide(
    setup: [
      'Set the Dip Bar to High (93 cm).',
      'Stand facing one bar with feet hip-width apart and knees softly bent.',
      'Grip the bar firmly with one hand, palm facing in (thumb up) or '
          'down — choose palm-in if the front of your shoulder feels pinched.',
    ],
    steps: [
      'Step your feet back a half-step and hinge your hips backward.',
      'Let your torso sink gently until your working arm is straight and '
          'you feel a stretch along the side of your back and ribcage.',
      'Hold for 30 seconds, then stand tall and repeat on the other side.',
    ],
    breathe:
        'Inhale into the stretched side of your ribs; exhale to relax '
        'your shoulder slightly deeper.',
    mistakes: [
      '✗ Shrugging the shoulder toward your ear — let the shoulder blade '
          'glide gently away from your neck.',
      '✗ Locking the knees rigid — keep a soft bend so your hips can '
          'hinge back comfortably.',
      '✗ Hanging your full body weight — keep feet planted so you control '
          'the stretch intensity.',
    ],
    eccentricVerb: 'Ease in',
    concentricVerb: 'Return',
  ),
  'cooldown_thoracic_rotation': ExerciseGuide(
    setup: [
      'Set the bench to 0° flat.',
      'Sit tall near the front edge with feet flat on the floor, '
          'hip-width apart, knees bent around 90°.',
      'Cross both arms lightly over your chest.',
    ],
    steps: [
      'Anchor both sit-bones into the bench and keep your knees pointing '
          'straight ahead.',
      'Exhale and rotate your chest and shoulders smoothly to one side '
          'until you feel a gentle mid-back twist.',
      'Hold for 30 seconds, return to center, then rotate to the other side.',
    ],
    breathe:
        'Inhale tall to lengthen your spine; exhale to settle gently '
        'into the rotation.',
    mistakes: [
      '✗ Letting your knees or hips twist with you — keep your lower body '
          'still so the upper back does the work.',
      '✗ Slouching the lower back — stay tall through the crown of your head.',
      '✗ Forcing the twist with your neck — let your head simply follow '
          'your chest.',
    ],
    eccentricVerb: 'Rotate',
    concentricVerb: 'Return',
  ),
  'cooldown_wrist_stretch': ExerciseGuide(
    setup: [
      'Stand or sit tall with your shoulders relaxed down.',
      'Extend one arm straight in front of you at shoulder height.',
    ],
    steps: [
      'Flexor stretch (15s): Turn your palm forward with fingers pointing '
          'up, then use your other hand to gently draw the fingers back '
          'toward you.',
      'Extensor stretch (15s): Flip your palm toward your body with fingers '
          'pointing down, then gently press the back of the hand toward you.',
      'Switch arms for another 30s if both forearms feel tight from gripping.',
    ],
    breathe:
        'Breathe slowly and steadily, relaxing your shoulders on each '
        'exhale.',
    mistakes: [
      '✗ Pulling too hard on the fingers — use gentle pressure until you '
          'feel a mild forearm stretch.',
      '✗ Bending the elbow or hunching the shoulder — keep the arm long '
          'and the shoulder down.',
    ],
    eccentricVerb: 'Flexor',
    concentricVerb: 'Extensor',
  ),
};
