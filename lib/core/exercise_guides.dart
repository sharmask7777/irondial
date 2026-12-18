/// Per-exercise text tutoring guides, keyed by exercise id
/// (`svg_pose_key` == seeded exercise id in
/// `rust/crates/iron_core/src/seed.rs`).
///
/// Setup sentences state IronDial's exact seeded equipment — bench
/// angles (0° flat, 30°, 45°, 85° upright), dip-bar heights
/// (79 cm low, 86 cm mid, 93 cm high), a PowerBell pair, a single
/// PowerBell, or bodyweight — and the knee-safe placement from the
/// seeded form cue. The seeded form cue itself is shown separately
/// by the UI (L0 glance line) and is intentionally not duplicated.
/// [diagramVariantNote] mirrors the visual mismatch recorded per
/// pose in `assets/exercises/provenance.csv`; it is null where the
/// diagram matches IronDial's setup exactly.
class ExerciseGuide {
  /// Equipment/body-position steps to take *before* the first rep.
  final List<String> setup;

  /// Numbered execution steps (movement sequence only).
  final List<String> steps;

  /// One-line breathing cue for the whole rep.
  final String breathe;

  /// Common mistakes as `'✗ <error> — <fix>'` strings.
  final List<String> mistakes;

  /// Caption for B-grade/variant diagrams, or null when the diagram
  /// matches IronDial's setup. [dip_bar_leg_raise] carries the
  /// honest no-asset note.
  final String? diagramVariantNote;

  /// Capitalized eccentric-phase verb phrase (sentence-initial),
  /// reused verbatim by [decodeTempo] and phase captions.
  final String eccentricVerb;

  /// Capitalized concentric-phase verb phrase, reused likewise.
  final String concentricVerb;

  const ExerciseGuide({
    required this.setup,
    required this.steps,
    required this.breathe,
    required this.mistakes,
    this.diagramVariantNote,
    required this.eccentricVerb,
    required this.concentricVerb,
  });
}

/// Parsed tempo segments in seeded `E-B-C-T` order: eccentric,
/// bottom pause, concentric, top pause (all seconds).
typedef TempoSegments = ({int e, int b, int c, int t});

/// Whether [tempo] is the seeded isometric hold marker
/// (`'Isometric'`, case-insensitive, surrounding space ignored).
bool isIsometricTempo(String tempo) =>
    tempo.trim().toLowerCase() == 'isometric';

/// Parses a seeded `E-B-C-T` tempo string into its four segments.
///
/// Returns null for isometric tempos and for malformed input
/// (empty, wrong segment count, non-numeric, or negative values).
/// Task 3/4 pacing consumes this directly.
TempoSegments? parseTempo(String tempo) {
  if (isIsometricTempo(tempo)) return null;
  final trimmed = tempo.trim();
  if (trimmed.isEmpty) return null;
  final parts = trimmed.split('-');
  if (parts.length != 4) return null;
  final values = <int>[];
  for (final part in parts) {
    final value = int.tryParse(part.trim());
    if (value == null || value < 0) return null;
    values.add(value);
  }
  return (e: values[0], b: values[1], c: values[2], t: values[3]);
}

/// Decodes a seeded tempo string to words using the exercise's own
/// phase verbs: `'Lower 3s · pause 1s · Press 1s · pause 0s — steady'`.
///
/// `'Isometric'` (case-insensitive) decodes to `'Hold the position'`;
/// malformed/empty/negative input decodes to `'Steady tempo'`.
/// Verbs are trimmed before interpolation; empty-after-trim verbs
/// fall back to Lower/Lift (spec generic fallback).
String decodeTempo(
  String tempo, {
  required String eccentricVerb,
  required String concentricVerb,
}) {
  if (isIsometricTempo(tempo)) return 'Hold the position';
  final segments = parseTempo(tempo);
  if (segments == null) return 'Steady tempo';
  final eccentricTrimmed = eccentricVerb.trim();
  final concentricTrimmed = concentricVerb.trim();
  final eccentric = eccentricTrimmed.isEmpty ? 'Lower' : eccentricTrimmed;
  final concentric = concentricTrimmed.isEmpty ? 'Lift' : concentricTrimmed;
  return '$eccentric ${segments.e}s · pause ${segments.b}s · '
      '$concentric ${segments.c}s · pause ${segments.t}s — steady';
}

/// Text guides for all 33 seeded exercises, keyed by exercise id.
const Map<String, ExerciseGuide> kExerciseGuides = {
  'flat_db_press': ExerciseGuide(
    setup: [
      'Set the bench flat (0°) and lock it before you load the PowerBells.',
      'Lie back with your head and upper back supported, feet flat on the floor and legs relaxed — no leg drive.',
      'Hold one PowerBell in each hand at chest height, palms facing your feet, elbows bent about 45°.',
    ],
    steps: [
      'Lower both dumbbells slowly until they reach the sides of your chest.',
      'Keep your wrists stacked over your elbows as you lower.',
      'Press both dumbbells up until your arms are nearly straight over your chest.',
      'Lower under control to the start position for the next rep.',
    ],
    breathe: 'Inhale as you lower the dumbbells, exhale as you press them up.',
    mistakes: [
      '✗ Bouncing the dumbbells off your chest — pause briefly with the weights at your chest, then press.',
      '✗ Driving through your legs and lifting your hips — keep your feet flat and relaxed with zero leg drive.',
      '✗ Flaring your elbows wide and shrugging — keep elbows tucked at about 45° and shoulders down.',
    ],
    eccentricVerb: 'Lower',
    concentricVerb: 'Press',
  ),
  'chest_dips': ExerciseGuide(
    setup: [
      'Set the dip bars to the high setting (93 cm).',
      'Grip the bars firmly with straight arms and lift yourself clear of the floor.',
      'Cross your ankles loosely behind you and lean your torso slightly forward.',
    ],
    steps: [
      'Bend your elbows and lower your body with control until your upper arms are about parallel to the floor.',
      'Keep your chest leaning forward as you descend.',
      'Press through your palms to push your body back up to straight arms.',
      'Finish tall with locked elbows before starting the next rep.',
    ],
    breathe: 'Inhale as you lower your body, exhale as you press back up.',
    mistakes: [
      '✗ Kicking your legs or swinging to assist — keep your ankles crossed loosely behind you and let your chest and arms do the work.',
      '✗ Staying bolt upright with elbows flaring wide — lean slightly forward and keep the movement smooth.',
      '✗ Dropping straight to the bottom — lower slowly for the full eccentric phase.',
    ],
    diagramVariantNote:
        'Front view on parallel bars; knees bent in the bottom position.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Press up',
  ),
  'seated_db_ohp': ExerciseGuide(
    setup: [
      'Set the bench upright (85°) and sit with your back pressed firmly into the pad.',
      'Sit tall with feet flat on the floor and knees neutral — no leg drive.',
      'Hold one PowerBell in each hand at shoulder height, palms facing forward.',
    ],
    steps: [
      'Press both dumbbells overhead until your arms are straight above your shoulders.',
      'Keep your back pressed into the pad and your ribs down throughout.',
      'Lower both dumbbells back to shoulder height under control.',
      'Touch shoulder height under control without bouncing before pressing again.',
    ],
    breathe:
        'Inhale as you lower to your shoulders, exhale as you press overhead.',
    mistakes: [
      '✗ Arching your lower back and pushing with your legs — keep your back glued to the pad and feet passive.',
      '✗ Pressing the dumbbells forward instead of up — press in a straight line over your shoulders.',
      '✗ Bouncing the weights at shoulder height — lower under control without bouncing before pressing.',
    ],
    diagramVariantNote: 'Barbell in diagram; IronDial uses dumbbells. Seated posture is correct.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Press',
  ),
  'seated_lat_raise': ExerciseGuide(
    setup: [
      'Set the bench upright (85°) and sit tall against the pad.',
      'Place your feet flat on the floor with soft knees — no hip or knee momentum.',
      'Hold one PowerBell in each hand beside your thighs, palms facing your body.',
    ],
    steps: [
      'Raise both arms out to your sides with a slight bend in your elbows.',
      'Lift until your arms are about shoulder height.',
      'Pause briefly at the top with soft elbows.',
      'Lower both arms slowly back beside your thighs.',
    ],
    breathe: 'Inhale as you lower your arms, exhale as you raise them to your sides.',
    mistakes: [
      '✗ Standing or swinging your torso to lift the weights — stay seated upright and let only your arms move.',
      '✗ Shrugging your shoulders toward your ears — lead with your elbows and keep your shoulders down.',
      '✗ Jerking the weights up with locked elbows — use a soft elbow bend for the whole rep.',
    ],
    diagramVariantNote: 'Standing in diagram; IronDial is seated — follow the seated setup in the steps.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Raise',
  ),
  'flat_db_skullcrusher': ExerciseGuide(
    setup: [
      'Set the bench flat (0°) and lie back with your head supported.',
      'Hold one PowerBell in each hand and press them up over your chest, palms facing each other.',
      'Keep your feet flat and relaxed, and pin your upper arms so they point at the ceiling.',
    ],
    steps: [
      'Bend only at the elbows and lower the dumbbells toward the sides of your head.',
      'Keep your upper arms still and pointing up throughout.',
      'Extend your elbows to press the dumbbells back over your chest.',
      'Finish with straight arms before lowering again.',
    ],
    breathe: 'Inhale as you lower the dumbbells behind your head, exhale as you extend.',
    mistakes: [
      '✗ Letting your elbows flare or your upper arms swing — pin your upper arms and pivot strictly at the elbows.',
      '✗ Bending at the shoulders instead of the elbows — keep your upper arms fixed and move only your forearms.',
      '✗ Driving with your legs to help press — keep feet flat and passive on the floor.',
    ],
    eccentricVerb: 'Lower behind your head',
    concentricVerb: 'Extend',
  ),
  'cs_db_row_neutral': ExerciseGuide(
    setup: [
      'Set the bench to an incline of 30° and lie face down with your chest flat against the pad.',
      'Let your shins and feet rest lightly behind the bench — no leg drive.',
      'Hold one PowerBell in each hand with arms hanging straight down, palms facing each other (neutral grip).',
    ],
    steps: [
      'Pull both dumbbells up toward your ribs by driving your elbows back.',
      'Squeeze your shoulder blades together at the top.',
      'Lower both dumbbells slowly until your arms hang straight again.',
      'Keep your chest glued to the pad for every rep.',
    ],
    breathe: 'Inhale as you lower the dumbbells, exhale as you row them to your ribs.',
    mistakes: [
      '✗ Lifting your chest off the pad to heave the weights up — keep your chest glued to the 30° pad.',
      '✗ Swinging your legs or torso for momentum — let your feet rest lightly behind you and row only with your arms and back.',
      '✗ Shrugging the dumbbells up with bent arms only — drive your elbows back and squeeze your shoulder blades.',
    ],
    diagramVariantNote: 'Shared diagram with the wide-grip row; head resting on the bench in the diagram — IronDial is chest-supported on the 30° bench.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Row',
  ),
  'inv_row_overhand': ExerciseGuide(
    setup: [
      'Set the dip bars at the mid height (86 cm) and lie under the bar with straight legs and heels planted.',
      'Grip the bar overhand, hands shoulder-width apart, body in one straight line.',
      'Keep a soft micro-bend in your knees so your legs stay relaxed.',
    ],
    steps: [
      'Pull your chest up to the bar by driving your elbows back.',
      'Keep your body straight from heels to head as you row.',
      'Lower yourself back down slowly until your arms are straight.',
      'Keep your heels planted and your body rigid for the whole set.',
    ],
    breathe: 'Inhale as you lower away from the bar, exhale as you row your chest to the bar.',
    mistakes: [
      '✗ Bending at the hips or sagging your middle — hold one straight line from heels to head.',
      '✗ Kicking your legs or pushing through your knees — keep legs straight with a soft micro-bend and heels planted; swap to the chest-supported row if your knees feel tension.',
      '✗ Shortening the reps — row until your chest reaches the bar, then lower fully.',
    ],
    diagramVariantNote: 'Single still showing both row positions side by side under a bar; the grip in the image looks supinated — use the overhand grip in the steps.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Row',
  ),
  'flat_db_pullover': ExerciseGuide(
    setup: [
      'Set the bench flat (0°) and lie lengthwise along it with your head supported at one end.',
      'Hold a single PowerBell cupped with both hands under one end of the dumbbell.',
      'Plant your feet flat on the floor and keep them relaxed.',
    ],
    steps: [
      'Extend the dumbbell over your chest with straight arms.',
      'Lower it slowly behind your head in an arc until you feel a stretch across your lats and chest.',
      'Pull the dumbbell back over your chest in the same arc.',
      'Keep a slight bend in your elbows for the whole movement.',
    ],
    breathe: 'Inhale as you lower the dumbbell behind your head, exhale as you pull it over your chest.',
    mistakes: [
      '✗ Bending your elbows into a press — keep your arms nearly straight and sweep in an arc.',
      '✗ Flaring your ribs and arching your lower back — keep your ribs down and feet flat and relaxed.',
      '✗ Dropping the dumbbell behind your head — lower slowly for the full eccentric phase.',
    ],
    eccentricVerb: 'Lower behind your head',
    concentricVerb: 'Pull over your chest',
  ),
  'cs_rear_delt_fly': ExerciseGuide(
    setup: [
      'Set the bench to an incline of 30° and lie face down with your chest supported on the pad.',
      'Hold one PowerBell in each hand with your arms hanging straight down.',
      'Use light weights and keep a soft bend in your elbows.',
    ],
    steps: [
      'Sweep both arms out wide to your sides.',
      'Lower the dumbbells slowly back toward the floor.',
      'Keep the movement in the fly plane — open wide, then close under control.',
      'Keep your chest pressed into the pad throughout.',
    ],
    breathe: 'Inhale as you lower your arms, exhale as you sweep them wide.',
    mistakes: [
      '✗ Using heavy weights and swinging your torso — keep your chest on the 30° bench and sweep only with your rear delts.',
      '✗ Turning it into a row by pulling toward your ribs — sweep your elbows wide, out to your sides.',
      '✗ Bending and straightening your elbows mid-rep — fix a soft elbow bend and move from the shoulder.',
    ],
    diagramVariantNote: 'Head resting on the bench in the diagram; IronDial is prone on the 30° bench.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Raise wide',
  ),
  'incline_db_curl': ExerciseGuide(
    setup: [
      'Set the bench to an incline of 45° and lean your full back into the pad.',
      'Let your arms hang straight down toward the floor with one PowerBell in each hand.',
      'Keep your feet flat on the floor and your torso still.',
    ],
    steps: [
      'Curl both dumbbells up toward your shoulders together.',
      'Squeeze briefly at the top without leaning back.',
      'Lower both dumbbells slowly until your arms hang straight again.',
      'Keep your elbows pinned at your sides for every rep.',
    ],
    breathe: 'Inhale as you lower the dumbbells, exhale as you curl them up.',
    mistakes: [
      '✗ Swinging your torso or leaning back to lift the weights — keep your full back supported at 45° and curl strictly.',
      '✗ Letting your elbows drift forward — pin your upper arms down and hang them straight before curling.',
      '✗ Curling one arm at a time with momentum — curl both arms together under control.',
    ],
    diagramVariantNote:
        'Alternating curls in the diagram; IronDial curls both arms together.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Curl',
  ),
  'dip_bar_leg_raise': ExerciseGuide(
    setup: [
      'Set the dip bars to the high setting (93 cm) and support yourself on straight arms.',
      'Lift your body clear of the floor so you are suspended off the floor.',
      'Let your legs hang down together and brace your trunk before you start.',
    ],
    steps: [
      'Curl your pelvis upward by lifting your knees toward your chest.',
      'Raise your legs smoothly without swinging your body.',
      'Pause briefly at the top with your pelvis curled up.',
      'Lower your legs slowly back to hanging without swinging.',
    ],
    breathe: 'Inhale as you lower your legs, exhale as you raise and curl up.',
    mistakes: [
      '✗ Swinging your body or kicking your legs up — curl your pelvis upward slowly from your core with no swing.',
      '✗ Letting your legs drop quickly — lower under control for the full eccentric phase.',
      '✗ Rushing only from the hips — think of rolling your pelvis up toward your ribs.',
    ],
    diagramVariantNote: 'No diagram yet — follow the steps below.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Raise',
  ),
  'incline_db_press': ExerciseGuide(
    setup: [
      'Set the bench to an incline of 30° and lock the pad before you load the PowerBells.',
      'Lock your upper back into the 30° pad with your feet flat and relaxed on the floor.',
      'Hold one PowerBell in each hand at chest height, palms facing your feet.',
    ],
    steps: [
      'Lower both dumbbells slowly to the sides of your upper chest.',
      'Keep your wrists stacked over your elbows as you lower.',
      'Press both dumbbells up until your arms are nearly straight over your upper chest.',
      'Lower under control to the start position for the next rep.',
    ],
    breathe: 'Inhale as you lower the dumbbells, exhale as you press them up.',
    mistakes: [
      '✗ Sliding up off the incline pad — lock your upper back into the 30° pad for every rep.',
      '✗ Driving through your legs — keep feet relaxed on the floor with zero leg drive.',
      '✗ Flaring your elbows into a wide press — tuck elbows at about 45° and press in one line.',
    ],
    eccentricVerb: 'Lower',
    concentricVerb: 'Press',
  ),
  'upright_tricep_dips': ExerciseGuide(
    setup: [
      'Set the dip bars to the high setting (93 cm).',
      'Grip the bars and support yourself on straight arms with your torso vertical.',
      'Keep your legs suspended off the floor, knees together and elbows tucked close to your body.',
    ],
    steps: [
      'Bend your elbows straight down, keeping your torso vertical and elbows tucked.',
      'Lower until your upper arms are about parallel to the floor.',
      'Press through your palms to straighten your arms and return to the top.',
      'Keep your torso upright for the whole rep.',
    ],
    breathe: 'Inhale as you lower your body, exhale as you press back up.',
    mistakes: [
      '✗ Leaning your torso forward into a chest dip — keep your torso vertical and elbows tucked.',
      '✗ Kicking your suspended legs for momentum — keep your legs still and let your triceps do the work.',
      '✗ Flaring your elbows wide — tuck them in so only your forearms rotate.',
    ],
    diagramVariantNote:
        'Front view on parallel bars — follow the vertical torso in the steps.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Press up',
  ),
  'flat_db_fly': ExerciseGuide(
    setup: [
      'Set the bench flat (0°) and lie back with your head and upper back supported.',
      'Hold one PowerBell in each hand over your chest with palms facing each other.',
      'Plant your feet flat on the floor and keep your lower body passive throughout.',
    ],
    steps: [
      'Open your arms wide in a slow arc, keeping a soft bend in your elbows.',
      'Lower until you feel a stretch across your chest.',
      'Bring both dumbbells back together over your chest in the same arc.',
      'Keep the soft elbow bend fixed for every rep.',
    ],
    breathe: 'Inhale as you open your arms wide, exhale as you bring the dumbbells together.',
    mistakes: [
      '✗ Turning the fly into a press by bending your elbows — fix a soft elbow bend and sweep in an arc.',
      '✗ Lowering too far and straining your shoulders — stop where you feel a comfortable chest stretch.',
      '✗ Driving with your legs — keep your lower body passive on the flat bench.',
    ],
    eccentricVerb: 'Open wide',
    concentricVerb: 'Bring together',
  ),
  'seated_arnold_press': ExerciseGuide(
    setup: [
      'Set the bench upright (85°) and sit tall with your back against the pad.',
      'Hold one PowerBell in each hand at shoulder height with palms facing your body and elbows bent.',
      'Keep your feet flat on the floor and your torso still.',
    ],
    steps: [
      'Press the dumbbells overhead while rotating your palms to face forward.',
      'Finish with arms straight overhead and palms forward.',
      'Reverse the rotation as you lower the dumbbells back to shoulder height.',
      'End with palms facing your body again before the next rep.',
    ],
    breathe:
        'Inhale as you lower and rotate in, exhale as you rotate and press up.',
    mistakes: [
      '✗ Pressing straight up without rotating — rotate palms smoothly from chin height to overhead.',
      '✗ Arching your back off the pad — stay seated upright against the 85° pad.',
      '✗ Using leg drive to start the press — keep feet planted and press only with your arms and shoulders.',
    ],
    eccentricVerb: 'Lower and rotate in',
    concentricVerb: 'Rotate and press up',
  ),
  'incline_bar_pushup': ExerciseGuide(
    setup: [
      'Set the dip bar to the low setting (79 cm) and place your hands on it, shoulder-width apart.',
      'Walk your feet back into a rigid plank from your toes, body in one straight line.',
      'Keep your knees unlocked with a soft micro-bend — zero knee flexion.',
    ],
    steps: [
      'Lower your chest toward the bar by bending your elbows.',
      'Keep your body straight from head to heels as you lower.',
      'Push through your palms to press back to straight arms.',
      'Keep your plank rigid for every rep.',
    ],
    breathe: 'Inhale as you lower toward the bar, exhale as you push back up.',
    mistakes: [
      '✗ Sagging your hips or piking — hold a rigid plank from your toes to your head.',
      '✗ Bending your knees deeply or pushing through your legs — keep knees unlocked with only a soft micro-bend.',
      '✗ Shortening the range — lower your chest close to the bar, then push fully up.',
    ],
    diagramVariantNote: 'Floor push-up in diagram; IronDial hands on the low bar — follow the steps.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Push up',
  ),
  'seated_oh_tri_ext': ExerciseGuide(
    setup: [
      'Set the bench upright (85°) and sit with your torso braced against the pad.',
      'Cup a single PowerBell overhead with both hands, elbows pointing up and tucked in.',
      'Keep your feet flat on the floor and your torso still.',
    ],
    steps: [
      'Lower the dumbbell behind your head by bending only at the elbows.',
      'Keep your upper arms still and pointing toward the ceiling.',
      'Extend your elbows to lift the dumbbell back overhead.',
      'Finish with straight arms before lowering again.',
    ],
    breathe: 'Inhale as you lower the dumbbell behind your head, exhale as you extend up.',
    mistakes: [
      '✗ Letting your elbows flare wide — keep them tucked and pointing up throughout.',
      '✗ Arching off the pad or swinging the weight — brace your torso against the pad and isolate the elbows.',
      '✗ Bending at the shoulders — pin your upper arms and move only your forearms.',
    ],
    diagramVariantNote: 'Two dumbbells sweeping back in diagram; IronDial uses a single dumbbell cupped overhead — follow the steps.',
    eccentricVerb: 'Lower behind your head',
    concentricVerb: 'Extend',
  ),
  'cs_db_row_wide': ExerciseGuide(
    setup: [
      'Set the bench to an incline of 30° and lie face down with your chest anchored to the pad.',
      'Hold one PowerBell in each hand with arms hanging straight down, palms facing behind you (or angled slightly inward).',
      'Keep your feet resting lightly behind the bench with no leg drive.',
    ],
    steps: [
      'Pull both dumbbells up and out so your elbows point 45–60° wide from your torso.',
      'Squeeze your shoulder blades together at the top.',
      'Lower both dumbbells slowly until your arms hang straight again.',
      'Keep your chest anchored to the 30° bench for every rep.',
    ],
    breathe: 'Inhale as you lower the dumbbells, exhale as you row them wide.',
    mistakes: [
      '✗ Pulling with elbows tucked straight back like the neutral row — set elbows 45–60° wide for this variation.',
      '✗ Lifting your chest off the pad — keep your chest anchored to the 30° bench.',
      '✗ Swinging your legs for momentum — rest lightly behind the bench and row only with your back.',
    ],
    diagramVariantNote: 'Shared diagram with the neutral-grip row; wide elbows (45–60°) are carried by the steps.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Row wide',
  ),
  'inv_row_underhand': ExerciseGuide(
    setup: [
      'Set the dip bars at the mid height (86 cm) and lie under the bar with straight legs and heels planted.',
      'Grip the bar underhand (supinated), hands shoulder-width apart.',
      'Keep a soft micro-bend in your knees and your body in one straight line.',
    ],
    steps: [
      'Pull your chest up to the bar by driving your elbows down and back.',
      'Keep your body straight from heels to head as you row.',
      'Lower yourself back down slowly until your arms are straight.',
      'Keep your heels planted for the whole set.',
    ],
    breathe: 'Inhale as you lower away from the bar, exhale as you row your chest to the bar.',
    mistakes: [
      '✗ Using an overhand grip — turn your palms toward you for a supinated grip.',
      '✗ Bending at the hips or pushing through your knees — keep legs straight with a soft micro-bend and heels on the floor.',
      '✗ Shortening the reps — row your chest to the bar, then lower fully.',
    ],
    diagramVariantNote: 'Shared single still with the overhand row showing both positions side by side; use the underhand grip in the steps.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Row',
  ),
  'seated_db_shrug': ExerciseGuide(
    setup: [
      'Set the bench upright (85°) and sit on the edge of the bench.',
      'Hold one PowerBell in each hand beside your thighs with palms facing your body.',
      'Sit tall with feet flat on the floor and arms straight.',
    ],
    steps: [
      'Shrug both dumbbells straight up toward your ears.',
      'Hold the peak squeeze for 2 seconds.',
      'Lower the dumbbells slowly back down to your sides.',
      'Keep your arms straight and let only your shoulders shrug.',
    ],
    breathe: 'Inhale as you lower your shoulders, exhale as you shrug up and squeeze.',
    mistakes: [
      '✗ Rolling your shoulders in a circle — shrug straight up and down only.',
      '✗ Bending your elbows to lift the weights — keep arms straight and shrug with your traps.',
      '✗ Rushing past the top — hold the 2-second peak squeeze before lowering.',
    ],
    diagramVariantNote: 'Standing in diagram; IronDial is seated on the bench edge. The peak shrug is subtle between frames.',
    eccentricVerb: 'Lower shoulders',
    concentricVerb: 'Shrug up',
  ),
  'seated_hammer_curl': ExerciseGuide(
    setup: [
      'Set the bench upright (85°) and sit tall against the pad.',
      'Hold one PowerBell in each hand with palms facing each other (neutral grip).',
      'Pin your elbows at your sides and keep your feet flat on the floor.',
    ],
    steps: [
      'Curl both dumbbells up with palms facing each other throughout.',
      'Keep your elbows pinned and your torso still.',
      'Lower both dumbbells slowly until your arms hang straight again.',
      'Keep the neutral grip for the whole rep — thumbs up.',
    ],
    breathe: 'Inhale as you lower the dumbbells, exhale as you curl them up.',
    mistakes: [
      '✗ Rotating your palms up into a regular curl — keep a neutral, hammer grip throughout.',
      '✗ Swinging your torso to lift the weights — sit tall with zero torso swing.',
      '✗ Letting your elbows drift forward — pin your upper arms at your sides.',
    ],
    diagramVariantNote: 'Standing in diagram; IronDial is seated — follow the seated setup in the steps.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Curl',
  ),
  'dip_bar_lsit_hold': ExerciseGuide(
    setup: [
      'Set the dip bars to the high setting (93 cm) and support yourself on straight arms.',
      'Depress your shoulders hard downward to lift your body clear of the floor.',
      'Tuck your knees or extend your legs straight in front of you, suspended off the floor.',
    ],
    steps: [
      'Hold the tucked or straight-leg position without swinging.',
      'Keep your shoulders depressed and your trunk braced.',
      'Breathe steadily and keep your legs suspended for the full hold.',
      'Lower your feet to the floor with control when the hold ends.',
    ],
    breathe: 'Breathe steadily throughout the hold; exhale as you lift into position.',
    mistakes: [
      '✗ Letting your shoulders shrug up toward your ears — depress your shoulders hard for the whole hold.',
      '✗ Swinging your legs or dropping your hips — hold tucked knees or straight legs suspended and still.',
      '✗ Holding your breath — breathe steadily while you hold.',
    ],
    diagramVariantNote: 'Parallette L-sit photo in diagram; IronDial uses the dip bars. The straight-leg position is correct.',
    eccentricVerb: 'Hold',
    concentricVerb: 'Hold',
  ),
  'seated_db_calf_raise': ExerciseGuide(
    setup: [
      'Set the bench flat (0°) and sit tall on it with feet flat on the floor.',
      'Rest one PowerBell on each mid-thigh — never on your kneecaps.',
      'Keep your knees at a fixed angle and your torso upright.',
    ],
    steps: [
      'Lower your heels slowly below bench level into a calf stretch.',
      'Pause for 2 seconds in the stretched bottom position.',
      'Raise your heels by pressing through the balls of your feet.',
      'Keep your knee angle unchanged for every rep.',
    ],
    breathe: 'Inhale as you lower your heels, exhale as you raise them.',
    mistakes: [
      '✗ Resting the dumbbells on your kneecaps — place them on your mid-thighs instead.',
      '✗ Changing your knee angle to lift the weight — keep knees fixed and press only through your feet.',
      '✗ Bouncing at the bottom or pausing at the top instead of the stretch — lower below bench level and pause 2 seconds in the stretched bottom position before raising.',
    ],
    diagramVariantNote: 'One-leg calf raise in diagram; IronDial is two-leg seated with dumbbells on your thighs.',
    eccentricVerb: 'Lower heels',
    concentricVerb: 'Raise heels',
  ),
  'floor_press_db': ExerciseGuide(
    setup: [
      'Lie on the floor with your knees bent and feet flat and passive.',
      'Hold one PowerBell in each hand at chest height, palms facing your feet.',
      'Keep your upper back and head supported by the floor throughout.',
    ],
    steps: [
      'Lower both dumbbells until your upper arms lightly touch the floor.',
      'Pause briefly with your elbows on the floor.',
      'Press both dumbbells up until your arms are nearly straight over your chest.',
      'Lower under control for every rep.',
    ],
    breathe: 'Inhale as you lower to the floor, exhale as you press up.',
    mistakes: [
      '✗ Driving through your legs — keep feet flat and passive with zero leg drive.',
      '✗ Bouncing your elbows off the floor — lower under control and pause before pressing.',
      '✗ Lifting your head or shoulders off the floor — keep your back supported by the floor.',
    ],
    diagramVariantNote: 'Shared bench-press diagram; IronDial is floor-supported — follow the floor setup in the steps.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Press',
  ),
  'bench_dips_supported': ExerciseGuide(
    setup: [
      'Set the dip bar to the low setting (79 cm) behind you and sit on the floor in front of it.',
      'Place your hands on the bar behind you with your legs extended in front.',
      'Support your feet lightly on the floor with knees soft — they assist balance only.',
    ],
    steps: [
      'Lift your hips off the floor by straightening your arms.',
      'Lower your body by bending your elbows, tracking them back.',
      'Stop when your upper arms are about parallel to the floor.',
      'Press through your palms to straighten your arms and return to the start.',
    ],
    breathe: 'Inhale as you lower your body, exhale as you press back up.',
    mistakes: [
      '✗ Scooting with your legs to push yourself up — keep feet supported lightly on the floor and press with your arms.',
      '✗ Letting your elbows flare wide — track your elbows back throughout.',
      '✗ Dropping your hips suddenly — lower under control with elbows tracking back.',
    ],
    diagramVariantNote: 'Feet elevated on a support in diagram; IronDial feet rest lightly on the floor.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Press up',
  ),
  'cs_incline_curl_spider': ExerciseGuide(
    setup: [
      'Set the bench to an incline of 30° and lie face down (prone) on the pad.',
      'Let your arms hang straight down toward the floor with one PowerBell in each hand.',
      'Keep your feet resting lightly behind the bench and your torso still.',
    ],
    steps: [
      'Curl both dumbbells up toward your shoulders.',
      'Squeeze briefly at the top without swinging.',
      'Lower both dumbbells slowly until your arms hang straight down again.',
      'Keep your chest on the pad and move only at the elbow joint.',
    ],
    breathe: 'Inhale as you lower the dumbbells, exhale as you curl them up.',
    mistakes: [
      '✗ Swinging your torso off the bench — stay prone on the 30° bench with no torso swing.',
      '✗ Letting your elbows drift forward — hang your arms straight down and curl strictly.',
      '✗ Shortening the reps at the bottom — lower until your arms hang straight before curling again.',
    ],
    diagramVariantNote: 'Barbell in diagram; IronDial uses dumbbells prone on the incline bench.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Curl',
  ),
  'seated_front_raise': ExerciseGuide(
    setup: [
      'Set the bench upright (85°) and sit tall against the pad.',
      'Hold one PowerBell in each hand in front of your thighs with palms facing your body.',
      'Keep a soft bend in your elbows and feet flat on the floor.',
    ],
    steps: [
      'Raise both arms in front of you to about shoulder height.',
      'Keep the soft elbow bend as you raise.',
      'Lower both arms slowly back to your thighs.',
      'Raise both arms together with no torso swing.',
    ],
    breathe:
        'Inhale as you lower your arms, exhale as you raise them in front.',
    mistakes: [
      '✗ Raising one arm at a time or swinging your torso — raise both arms together from a seated upright position.',
      '✗ Using momentum from your hips or knees — stay seated against the pad with zero momentum.',
      '✗ Raising above shoulder height and shrugging — stop at shoulder height with soft elbows.',
    ],
    diagramVariantNote: 'Standing and one arm at a time in diagram; IronDial is seated raising both arms — follow the steps.',
    eccentricVerb: 'Lower',
    concentricVerb: 'Raise',
  ),
  'dead_bug_bench': ExerciseGuide(
    setup: [
      'Set the bench flat (0°) and lie on your back on it.',
      'Raise your arms toward the ceiling and lift your thighs to a 90/90 tabletop position.',
      'Press your lower back firmly down into the bench before you move.',
    ],
    steps: [
      'Slowly extend one arm overhead and the opposite leg straight.',
      'Keep your lower back pressed down and your trunk still.',
      'Return both limbs to the start position under control.',
      'Switch sides and repeat with the opposite arm and leg.',
    ],
    breathe: 'Breathe steadily — inhale as you return, exhale as you extend opposite limbs.',
    mistakes: [
      '✗ Letting your lower back arch off the bench — press it down firmly for every rep.',
      '✗ Moving both sides at once or rushing — extend only opposite arm and leg slowly.',
      '✗ Swinging your limbs — move slowly without momentum and keep your trunk braced.',
    ],
    eccentricVerb: 'Return',
    concentricVerb: 'Extend',
  ),
  'standing_hip_extension': ExerciseGuide(
    setup: [
      'Stand tall beside a wall or dip bar for balance with one hand, holding a single PowerBell against the back of the working thigh with your free hand.',
      'Keep both knees straight and your torso upright, with your hips square to the front.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening next-day pain.',
    ],
    steps: [
      'Squeeze your working glute and drive the straight leg back behind you from the hip.',
      'Raise the leg only as far as you can without arching your low back.',
      'Pause briefly at the top with the knee straight and the glute squeezed.',
      'Lower the leg slowly back beside the standing leg under control.',
      'Keep your torso upright and the working knee straight for every rep.',
    ],
    breathe: 'Inhale as you lower the leg, exhale as you squeeze the glute and lift it back.',
    mistakes: [
      '✗ Arching your low back to lift the weight higher — move only at the hip and stop where the back stays neutral.',
      '✗ Bending the working knee or swinging the leg — keep the knee straight and lift slowly from the glute.',
      '✗ Leaning your torso forward or using momentum — stay tall with your hand on the wall or dip bar for support and move under control.',
    ],
    eccentricVerb: 'Lower',
    concentricVerb: 'Extend back',
  ),
  'side_lying_hip_abduction': ExerciseGuide(
    setup: [
      'Lie on your side on the floor and rest a single PowerBell (light) on the outer thigh of the top leg.',
      'Stack your hips and shoulders so your pelvis is square to the front, with the working knee straight and the bottom leg relaxed.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening next-day pain.',
    ],
    steps: [
      'Lift the top leg straight up toward the ceiling from the hip, keeping the knee straight.',
      'Keep your pelvis stacked and your trunk still — do not lean or roll back.',
      'Pause briefly at the top with the glute squeezed.',
      'Lower the leg slowly back onto the bottom leg under control.',
      'Keep the PowerBell resting on the outer thigh and the working knee straight for every rep.',
    ],
    breathe: 'Inhale as you lower the leg, exhale as you lift it toward the ceiling.',
    mistakes: [
      '✗ Rolling your trunk or pelvis back to lift the leg higher — keep your hips stacked and square to the front.',
      '✗ Bending the working knee or swinging the leg up — keep the knee straight and move slowly from the hip.',
      '✗ Lifting in front of your body or using a heavy weight — keep the light PowerBell on the outer thigh and lift straight up.',
    ],
    eccentricVerb: 'Lower',
    concentricVerb: 'Raise',
  ),
  'straight_leg_raise': ExerciseGuide(
    setup: [
      'Using only your bodyweight, lie on your back on a flat bench or the floor with both legs straight and relaxed.',
      'Lock the working knee straight and press your lower back gently into the bench or floor, bracing your core.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening next-day pain.',
    ],
    steps: [
      'Lift the straight leg from the hip until it is in line with your opposite thigh or slightly higher.',
      'Keep the working knee locked straight and the lower back neutral as the leg rises.',
      'Pause briefly at the top with your core braced.',
      'Lower the leg slowly back down to the bench or floor under control.',
      'Keep the movement at the hip and the working knee straight for every rep.',
    ],
    breathe: 'Inhale as you lower the leg, exhale as you lift it from the hip.',
    mistakes: [
      '✗ Arching your lower back off the surface — brace your core and keep the lower back neutral throughout.',
      '✗ Bending the working knee or swinging the leg up — lock the knee straight and lift slowly from the hip.',
      '✗ Dropping the leg down quickly — lower slowly for the full eccentric phase.',
    ],
    eccentricVerb: 'Lower',
    concentricVerb: 'Lift',
  ),
  'quad_set': ExerciseGuide(
    setup: [
      'Lie on your back on the floor or a flat bench with a bodyweight isometric setup and a small towel rolled under your knee if you like.',
      'Straighten the working knee fully and keep your heel resting on the floor or bench.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening next-day pain.',
    ],
    steps: [
      'Press the back of your knee down toward the surface by tightening your quadriceps.',
      'Keep the knee fully straight and hold the squeeze for 5–10 seconds at a submaximal effort.',
      'Breathe steadily — do not hold your breath during the hold.',
      'Relax the quad slowly and let the knee settle back to the start position.',
      'Keep the rest of your leg relaxed and repeat for the prescribed hold.',
    ],
    breathe: 'Breathe steadily throughout the hold — never hold your breath.',
    mistakes: [
      '✗ Pushing at a maximal or painful effort — press down gently at a submaximal effort and hold 5–10 seconds.',
      '✗ Letting the knee bend or lifting the leg off the surface — keep the knee fully straight and press only down toward the surface.',
      '✗ Holding your breath during the squeeze — breathe steadily for the whole hold.',
    ],
    eccentricVerb: 'Hold',
    concentricVerb: 'Hold',
  ),
  'standing_calf_raise': ExerciseGuide(
    setup: [
      'Stand tall on a flat floor holding a PowerBell pair at your sides, palms facing your thighs.',
      'Keep your knees straight with only a micro-bend and your feet hip-width apart, ready to rise onto the balls of your feet.',
      'Stop for sharp pain, swelling, locking, giving way, or worsening next-day pain.',
    ],
    steps: [
      'Lower your heels slowly for two seconds toward the floor, keeping the knees straight with only a micro-bend.',
      'Pause briefly for one second at the bottom stretch without bouncing.',
      'Rise onto the balls of your feet in one second by pressing through the balls of your feet.',
      'Squeeze your calves briefly at the top without bouncing.',
      'Keep the knees straight and hold the PowerBells steady at your sides for every rep.',
    ],
    breathe: 'Inhale as you lower your heels, exhale as you rise onto the balls of your feet.',
    mistakes: [
      '✗ Bouncing at the bottom to rebound into the next rep — lower under control and pause briefly without bouncing.',
      '✗ Bending your knees deeply to push the weight up — keep the knees straight with only a micro-bend and rise through the balls of your feet.',
      '✗ Rolling your ankles outward or rushing the top — rise straight up onto the balls of your feet and squeeze briefly at the top.',
    ],
    eccentricVerb: 'Lower heels',
    concentricVerb: 'Raise heels',
  ),
};
