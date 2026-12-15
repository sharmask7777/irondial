// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/core/exercise_guides.dart';
import 'package:irondial/features/workout_player/howto_sheet.dart';
import 'package:irondial/features/workout_player/skeleton_poses.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:irondial/widgets/exercise_diagram.dart';
import 'package:irondial/widgets/exercise_skeleton.dart';
import 'package:material_ui/material_ui.dart';

rust.ExerciseDefinition _ex({
  required String id,
  required String name,
  String tempo = '3-1-1-0',
  List<String> formCues = const ['Knees soft; zero leg drive.'],
}) => rust.ExerciseDefinition(
  id: id,
  name: name,
  usesPowerbells: true,
  isCompound: true,
  benchAngle: rust.BenchAngle.flat0,
  dipBarHeight: rust.DipBarHeight.none,
  kneeLoad: rust.KneeLoad.none,
  loadType: rust.LoadType.dumbbellPerHand,
  primaryMuscles: const [rust.MuscleGroup.chestMid],
  secondaryMuscles: const [],
  tempo: tempo,
  formCues: formCues,
  swapGroupId: 'horiz_push',
  svgPoseKey: id,
);

final _flatPress = _ex(id: 'flat_db_press', name: 'Flat Dumbbell Bench Press');
final _deadBug = _ex(
  id: 'dead_bug_bench',
  name: 'Dead Bug (Bench)',
  tempo: '2-1-1-0',
);
final _legRaise = _ex(id: 'dip_bar_leg_raise', name: 'Dip Bar Leg Raise');

const _pilotKeys = {
  'flat_db_press',
  'incline_db_press',
  'floor_press_db',
  'chest_dips',
  'upright_tricep_dips',
  'cs_db_row_neutral',
  'inv_row_overhand',
  'flat_db_pullover',
  'dip_bar_leg_raise',
  'dead_bug_bench',
};

Widget _host(
  Widget child, {
  bool disableAnimations = false,
  bool reduceMotion = false,
}) {
  return MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
          reduceMotion: reduceMotion,
        ),
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );
}

String _caption(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('skeleton-caption'))).data!;

SkeletonPainter _painter(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(find.byKey(const ValueKey('skeleton-canvas')))
            .painter!
        as SkeletonPainter;

void main() {
  group('pilot pose data', () {
    test('exactly the 10 pilot keys, all joints, coords in [0,1]', () {
      expect(kSkeletonPoses.keys.toSet(), _pilotKeys);
      for (final entry in kSkeletonPoses.entries) {
        final pose = entry.value;
        for (final (label, joints) in [
          ('start', pose.start),
          ('peak', pose.peak),
        ]) {
          expect(
            joints.keys.toSet(),
            Joint.values.toSet(),
            reason: '${entry.key} $label must contain all 14 joints',
          );
          for (final joint in Joint.values) {
            final o = joints[joint]!;
            expect(
              o.dx,
              inInclusiveRange(0.0, 1.0),
              reason: '${entry.key} $label $joint dx',
            );
            expect(
              o.dy,
              inInclusiveRange(0.0, 1.0),
              reason: '${entry.key} $label $joint dy',
            );
          }
        }
        // At least one joint moves between start and peak.
        expect(
          Joint.values.any((j) => pose.start[j] != pose.peak[j]),
          isTrue,
          reason: '${entry.key} needs a moving joint',
        );
        // startAtPeak only for dead_bug_bench.
        expect(
          pose.startAtPeak,
          entry.key == 'dead_bug_bench',
          reason: '${entry.key} startAtPeak',
        );
        // All pilots are side view (no front-view exception).
        expect(pose.frontView, isFalse, reason: entry.key);
        // Props sanity: non-empty, endpoints in range, dumbbells at wrists.
        expect(pose.props, isNotEmpty, reason: entry.key);
        for (final prop in pose.props) {
          if (prop is LineProp) {
            for (final o in [prop.a, prop.b]) {
              expect(o.dx, inInclusiveRange(0.0, 1.0), reason: entry.key);
              expect(o.dy, inInclusiveRange(0.0, 1.0), reason: entry.key);
            }
          } else if (prop is DumbbellProp) {
            expect(
              [Joint.wristL, Joint.wristR],
              contains(prop.joint),
              reason: '${entry.key} dumbbell prop must follow a wrist',
            );
          }
        }
        // Every pilot has a guide (captions reuse its verbs verbatim).
        expect(kExerciseGuides[entry.key], isNotNull, reason: entry.key);
      }
    });
  });

  group('skeleton timeline (pure)', () {
    final flat = kSkeletonPoses['flat_db_press']!;
    // 3-1-1-0, cycle: eccentric peak->start (3s), bottom dwell (1s),
    // concentric start->peak (1s), top dwell (0s).
    test('eccentric midpoint: verb caption, halfway joints', () {
      final frame = skeletonFrameAt(
        pose: flat,
        segments: (e: 3, b: 1, c: 1, t: 0),
        t: 0.3, // 1.5s of 5s
        eccentricVerb: 'Lower',
        concentricVerb: 'Press',
      );
      expect(frame.phase, SkeletonPhase.eccentric);
      expect(frame.caption, 'Lower…');
      final mid = Offset.lerp(
        flat.peak[Joint.wristL],
        flat.start[Joint.wristL],
        0.5,
      )!;
      expect(frame.joints[Joint.wristL]!.dx, closeTo(mid.dx, 0.001));
      expect(frame.joints[Joint.wristL]!.dy, closeTo(mid.dy, 0.001));
    });

    test('bottom pause: Pause caption at start pose', () {
      final frame = skeletonFrameAt(
        pose: flat,
        segments: (e: 3, b: 1, c: 1, t: 0),
        t: 0.7, // 3.5s of 5s
        eccentricVerb: 'Lower',
        concentricVerb: 'Press',
      );
      expect(frame.phase, SkeletonPhase.bottomPause);
      expect(frame.caption, 'Pause…');
      expect(frame.joints[Joint.wristL], flat.start[Joint.wristL]);
    });

    test('concentric midpoint: verb caption heading to peak', () {
      final frame = skeletonFrameAt(
        pose: flat,
        segments: (e: 3, b: 1, c: 1, t: 0),
        t: 0.9, // 4.5s of 5s
        eccentricVerb: 'Lower',
        concentricVerb: 'Press',
      );
      expect(frame.phase, SkeletonPhase.concentric);
      expect(frame.caption, 'Press…');
    });

    test('top pause: Pause caption at peak pose', () {
      final frame = skeletonFrameAt(
        pose: flat,
        segments: (e: 2, b: 1, c: 1, t: 1), // total 5
        t: 0.9, // 4.5s: inside top dwell (4s..5s)
        eccentricVerb: 'Lower',
        concentricVerb: 'Press',
      );
      expect(frame.phase, SkeletonPhase.topPause);
      expect(frame.caption, 'Pause…');
      expect(frame.joints[Joint.wristL], flat.peak[Joint.wristL]);
    });

    test('cycle begins at peak (top) for a normal pose', () {
      final frame = skeletonFrameAt(
        pose: flat,
        segments: (e: 3, b: 1, c: 1, t: 0),
        t: 0,
        eccentricVerb: 'Lower',
        concentricVerb: 'Press',
      );
      expect(frame.joints[Joint.wristL], flat.peak[Joint.wristL]);
      expect(frame.caption, 'Lower…');
    });

    test('dead_bug cycle is concentric-led: first caption Extend', () {
      final bug = kSkeletonPoses['dead_bug_bench']!;
      final guide = kExerciseGuides['dead_bug_bench']!;
      final frame = skeletonFrameAt(
        pose: bug,
        segments: (e: 2, b: 1, c: 1, t: 0),
        t: 0.05,
        eccentricVerb: guide.eccentricVerb,
        concentricVerb: guide.concentricVerb,
      );
      expect(frame.caption, '${guide.concentricVerb}…'); // 'Extend…'
      expect(frame.caption, 'Extend…');
      // Begins at the returned (start-field) pose, extending toward peak.
      final atZero = skeletonFrameAt(
        pose: bug,
        segments: (e: 2, b: 1, c: 1, t: 0),
        t: 0,
        eccentricVerb: guide.eccentricVerb,
        concentricVerb: guide.concentricVerb,
      );
      expect(atZero.joints[Joint.wristL], bug.start[Joint.wristL]);
      expect(atZero.joints[Joint.ankleR], bug.start[Joint.ankleR]);
    });

    test('zero-duration tempo segments are skipped', () {
      final frame = skeletonFrameAt(
        pose: flat,
        segments: (e: 3, b: 0, c: 1, t: 0), // total 4
        t: 0.875, // 3.5s: concentric midpoint
        eccentricVerb: 'Lower',
        concentricVerb: 'Press',
      );
      expect(frame.phase, SkeletonPhase.concentric);
      expect(frame.caption, 'Press…');
    });

    test('compound guide verbs are reused verbatim + ellipsis', () {
      final pullover = kSkeletonPoses['flat_db_pullover']!;
      final guide = kExerciseGuides['flat_db_pullover']!;
      final frame = skeletonFrameAt(
        pose: pullover,
        segments: (e: 3, b: 1, c: 1, t: 0),
        t: 0.9,
        eccentricVerb: guide.eccentricVerb,
        concentricVerb: guide.concentricVerb,
      );
      expect(frame.caption, 'Pull over your chest…');
    });
  });

  group('ExerciseSkeleton widget', () {
    testWidgets('renders pilot with caption and transport', (tester) async {
      await tester.pumpWidget(
        _host(
          ExerciseSkeleton(
            exercise: _flatPress,
            pose: kSkeletonPoses['flat_db_press']!,
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(ExerciseSkeleton), findsOneWidget);
      expect(find.byKey(const ValueKey('skeleton-canvas')), findsOneWidget);
      expect(_caption(tester), 'Lower…');
      expect(find.byTooltip('Pause animation'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Flat Dumbbell Bench Press animation'),
        findsWidgets,
      );
    });

    testWidgets('caption sequence follows pumped tempo time', (tester) async {
      await tester.pumpWidget(
        _host(
          ExerciseSkeleton(
            exercise: _flatPress,
            pose: kSkeletonPoses['flat_db_press']!,
          ),
        ),
      );
      await tester.pump();
      // Eccentric midpoint of 3-1-1-0 (5s total): 1.5s in.
      await tester.pump(const Duration(milliseconds: 1500));
      expect(_caption(tester), startsWith('Lower'));
      // Concentric midpoint: 4.5s in.
      await tester.pump(const Duration(seconds: 3));
      expect(_caption(tester), startsWith('Press'));
    });

    testWidgets('dead_bug first caption is the concentric verb', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          ExerciseSkeleton(
            exercise: _deadBug,
            pose: kSkeletonPoses['dead_bug_bench']!,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(_caption(tester), 'Extend…');
    });

    testWidgets('pause freezes caption and pose; play resumes', (tester) async {
      await tester.pumpWidget(
        _host(
          ExerciseSkeleton(
            exercise: _flatPress,
            pose: kSkeletonPoses['flat_db_press']!,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1000));
      final frozenCaption = _caption(tester);
      final frozenWrist = _painter(tester).joints[Joint.wristL];

      await tester.tap(find.byKey(const ValueKey('howto-playpause')));
      await tester.pump();
      expect(find.byTooltip('Play animation'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(_caption(tester), frozenCaption);
      expect(_painter(tester).joints[Joint.wristL], frozenWrist);

      await tester.tap(find.byKey(const ValueKey('howto-playpause')));
      await tester.pump();
      expect(find.byTooltip('Pause animation'), findsOneWidget);
    });

    for (final mode in ['disableAnimations', 'reduceMotion']) {
      testWidgets('$mode: static cycle-start pose, tap toggles end', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            ExerciseSkeleton(
              exercise: _flatPress,
              pose: kSkeletonPoses['flat_db_press']!,
            ),
            disableAnimations: mode == 'disableAnimations',
            reduceMotion: mode == 'reduceMotion',
          ),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('howto-playpause')), findsNothing);
        // Cycle-start pose is peak; next movement is eccentric.
        expect(_caption(tester), 'Lower…');
        final atPeak = _painter(tester).joints[Joint.wristL];
        expect(atPeak, kSkeletonPoses['flat_db_press']!.peak[Joint.wristL]);

        // Time passing changes nothing.
        await tester.pump(const Duration(seconds: 3));
        expect(_caption(tester), 'Lower…');
        expect(_painter(tester).joints[Joint.wristL], atPeak);

        await tester.tap(find.byKey(const ValueKey('skeleton-tap-area')));
        await tester.pump();
        expect(_caption(tester), 'Press…');
        expect(
          _painter(tester).joints[Joint.wristL],
          kSkeletonPoses['flat_db_press']!.start[Joint.wristL],
        );
      });
    }

    testWidgets('reduced-motion dead_bug starts Extend, tap -> Return', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          ExerciseSkeleton(
            exercise: _deadBug,
            pose: kSkeletonPoses['dead_bug_bench']!,
          ),
          disableAnimations: true,
        ),
      );
      await tester.pump();
      expect(_caption(tester), 'Extend…');
      await tester.tap(find.byKey(const ValueKey('skeleton-tap-area')));
      await tester.pump();
      expect(_caption(tester), 'Return…');
    });

    testWidgets('isometric tempo falls back to a 4s cycle, no throw', (
      tester,
    ) async {
      final iso = _ex(
        id: 'flat_db_press',
        name: 'Flat Dumbbell Bench Press',
        tempo: 'Isometric',
      );
      await tester.pumpWidget(
        _host(
          ExerciseSkeleton(
            exercise: iso,
            pose: kSkeletonPoses['flat_db_press']!,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(_caption(tester), 'Lower…');
      expect(find.byTooltip('Pause animation'), findsOneWidget);
    });
  });

  group('how-to sheet integration', () {
    Widget sheetHost(rust.ExerciseDefinition exercise) {
      return MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const ValueKey('open-sheet'),
                onPressed: () => showHowToSheet(context, exercise),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
    }

    Future<void> openSheet(
      WidgetTester tester,
      rust.ExerciseDefinition exercise,
    ) async {
      await tester.pumpWidget(sheetHost(exercise));
      await tester.tap(find.byKey(const ValueKey('open-sheet')));
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('pilot exercise shows skeleton, tempo line stays', (
      tester,
    ) async {
      await openSheet(tester, _flatPress);
      expect(find.byType(ExerciseSkeleton), findsOneWidget);
      expect(find.byType(ExerciseDiagram), findsNothing);
      expect(find.byKey(const ValueKey('howto-diagram')), findsOneWidget);
      expect(
        find.textContaining('Lower 3s · pause 1s · Press 1s'),
        findsWidgets,
      );
    });

    testWidgets('leg raise sheet shows skeleton, no placeholder', (
      tester,
    ) async {
      await openSheet(tester, _legRaise);
      expect(find.byType(ExerciseSkeleton), findsOneWidget);
      expect(find.textContaining('Follow the steps below'), findsNothing);
      expect(find.text('Common mistakes'), findsWidgets);
    });

    testWidgets('non-pilot exercise still shows the diagram', (tester) async {
      final ohp = _ex(id: 'seated_db_ohp', name: 'Seated DB Overhead Press');
      await openSheet(tester, ohp);
      expect(find.byType(ExerciseSkeleton), findsNothing);
      expect(find.byType(ExerciseDiagram), findsOneWidget);
      // Non-pilot keeps the diagram variant caption.
      expect(find.textContaining('Diagram may show a variant'), findsWidgets);
    });
  });
}
