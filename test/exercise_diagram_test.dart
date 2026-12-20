// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/app/theme.dart';
import 'package:irondial/core/exercise_guides.dart';
import 'package:irondial/features/workout_player/howto_sheet.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:irondial/widgets/exercise_diagram.dart';
import 'package:irondial/widgets/exercise_skeleton.dart';
import 'package:material_ui/material_ui.dart';

rust.ExerciseDefinition _ex({
  required String id,
  required String name,
  String tempo = '3-1-1-0',
  List<String> formCues = const ['Knees soft; zero leg drive.'],
  String? svgPoseKey,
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
  svgPoseKey: svgPoseKey ?? id,
);

final _flatPress = _ex(id: 'flat_db_press', name: 'Flat Dumbbell Bench Press');
final _arnold = _ex(
  id: 'seated_arnold_press',
  name: 'Seated Arnold Press',
  tempo: '2-1-1-0',
);
final _legRaise = _ex(
  id: 'dip_bar_leg_raise',
  name: 'Dip Bar Leg Raise',
  tempo: '2-1-1-0',
);
final _lsit = _ex(
  id: 'dip_bar_lsit_hold',
  name: 'Dip Bar L-Sit / Tuck Hold',
  tempo: 'Isometric',
  formCues: const ['Depress shoulders hard; hold suspended.'],
);
final _invRow = _ex(id: 'inv_row_overhand', name: 'Inverted Row Overhand');
final _csRow = _ex(
  id: 'cs_db_row_neutral',
  name: 'Chest-Supported DB Row',
  tempo: '2-1-1-0',
);
final _floorPress = _ex(id: 'floor_press_db', name: 'Floor Press DB');
final _unknown = _ex(id: 'no_such_exercise', name: 'Mystery Exercise');

/// Hosts [child] in a MaterialApp, optionally forcing the
/// reduced-motion MediaQuery flags.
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

double _opacity(WidgetTester tester, String key) =>
    tester.widget<Opacity>(find.byKey(ValueKey(key))).opacity;

/// Collects the semantics nodes under the diagram.
List<SemanticsNode> _diagramSemanticsNodes(WidgetTester tester) {
  final root = tester.semantics.find(find.byType(ExerciseDiagram));
  final found = <SemanticsNode>[];
  void visit(SemanticsNode node) {
    found.add(node);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(root);
  return found;
}

/// Reads provenance.csv. Widget tests run with the package root as
/// the working directory, and the file ships with the repo (and is
/// bundled in no asset bundle, so read it from disk directly —
/// `dart:io` is available in VM tests).
String _readProvenanceCsv() {
  return File('assets/exercises/provenance.csv').readAsStringSync();
}

void main() {
  group('diagram mapping (provenance-derived)', () {
    test('every guide id resolves to a mapping entry; shared files once', () {
      expect(diagramAssetFor('flat_db_press')?.files, [
        'assets/exercises/cc/flat_db_press_start.svg',
        'assets/exercises/cc/flat_db_press_end.svg',
      ]);
      // floor press has its own floor-supported pair now.
      expect(diagramAssetFor('floor_press_db')?.files, [
        'assets/exercises/original/floor_press_db_start.svg',
        'assets/exercises/original/floor_press_db_end.svg',
      ]);
      // Shared files are referenced, not duplicated.
      expect(
        diagramAssetFor('cs_db_row_wide')?.files,
        diagramAssetFor('cs_db_row_neutral')?.files,
      );
      // The inverted rows split: overhand is an authored pair, underhand
      // keeps the single still.
      expect(
        diagramAssetFor('inv_row_underhand')?.files,
        isNot(diagramAssetFor('inv_row_overhand')?.files),
      );
      // cs rows share one SVG pair.
      final cs = diagramAssetFor('cs_db_row_neutral')!;
      expect(cs.kind, DiagramAssetKind.pair);
      expect(cs.files.first, endsWith('.svg'));
      // leg raise: authored pair, no placeholder.
      final leg = diagramAssetFor('dip_bar_leg_raise')!;
      expect(leg.kind, DiagramAssetKind.pair);
      expect(leg.files, hasLength(2));
      // All 33 guide ids resolve.
      for (final id in kExerciseGuides.keys) {
        expect(diagramAssetFor(id), isNotNull, reason: id);
      }
      expect(diagramAssetFor('no_such_exercise'), isNull);
    });

    test('mapping matches provenance.csv rows exactly (no drift)', () {
      final csv = _readProvenanceCsv();
      final rows = <String, List<String>>{};
      final kinds = <String, DiagramAssetKind>{};
      var dataRows = 0;
      for (final line in csv.split('\n')) {
        if (line.isEmpty || line.startsWith('#')) continue;
        if (line.startsWith('pose_key,')) continue;
        // pose_key and asset_kind are simple fields; the file column
        // is third and never quoted. variant_note may contain
        // commas, so only the first three fields are parsed.
        final parts = line.split(',');
        expect(parts.length, greaterThanOrEqualTo(3), reason: line);
        final poseKey = parts[0].trim();
        final kindField = parts[1].trim();
        final fileField = parts[2].trim();
        rows[poseKey] = fileField.isEmpty ? const [] : fileField.split(';');
        kinds[poseKey] = switch (kindField) {
          'svg_pair' => DiagramAssetKind.pair,
          'single_still' => DiagramAssetKind.singleStill,
          'gif' => DiagramAssetKind.gif,
          _ => throw ArgumentError('unknown asset_kind: $kindField'),
        };
        dataRows++;
      }
      expect(dataRows, 33);
      expect(rows.keys.toSet(), kDiagramAssets.keys.toSet());
      for (final entry in rows.entries) {
        expect(
          diagramAssetFor(entry.key)?.files,
          entry.value,
          reason: 'provenance drift for ${entry.key}',
        );
        expect(
          diagramAssetFor(entry.key)?.kind,
          kinds[entry.key],
          reason: 'asset_kind drift for ${entry.key}',
        );
      }
    });
  });

  group('ExerciseDiagram pair animation', () {
    testWidgets('crossfade progresses with tempo-ping-pong', (tester) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _flatPress)));
      await tester.pump();
      expect(find.byKey(const ValueKey('diagram-start-image')), findsOneWidget);
      expect(find.byKey(const ValueKey('diagram-end-image')), findsOneWidget);
      expect(_opacity(tester, 'diagram-end-opacity'), 0);
      // Tempo total 3-1-1-0 = 5s; half period -> ~mid-crossfade.
      await tester.pump(const Duration(milliseconds: 2500));
      expect(_opacity(tester, 'diagram-end-opacity'), greaterThan(0.3));
      // Ping-pong: after a full period + half, back toward start.
      await tester.pump(const Duration(milliseconds: 5000));
      expect(_opacity(tester, 'diagram-end-opacity'), lessThan(0.7));
    });

    testWidgets('play/pause toggles animation and freezes crossfade', (
      tester,
    ) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _flatPress)));
      await tester.pump();
      expect(find.byTooltip('Pause animation'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1000));
      final frozenAt = _opacity(tester, 'diagram-end-opacity');
      expect(frozenAt, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('howto-playpause')));
      await tester.pump();
      expect(find.byTooltip('Play animation'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1500));
      expect(_opacity(tester, 'diagram-end-opacity'), closeTo(frozenAt, 0.01));

      await tester.tap(find.byKey(const ValueKey('howto-playpause')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1000));
      expect(
        _opacity(tester, 'diagram-end-opacity'),
        greaterThan(frozenAt + 0.05),
      );
    });

    testWidgets('cs row pair crossfades', (tester) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _csRow)));
      await tester.pump();
      expect(find.byKey(const ValueKey('diagram-start-image')), findsOneWidget);
      expect(find.byKey(const ValueKey('diagram-end-image')), findsOneWidget);
      expect(find.byKey(const ValueKey('howto-playpause')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2000)); // 4s total
      expect(_opacity(tester, 'diagram-end-opacity'), greaterThan(0.2));
    });

    testWidgets('floor press renders its own pair', (tester) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _floorPress)));
      await tester.pump();
      expect(find.byKey(const ValueKey('diagram-start-image')), findsOneWidget);
      expect(find.byKey(const ValueKey('howto-playpause')), findsOneWidget);
    });

    testWidgets('isometric pair tempo shows static peak, no transport', (
      tester,
    ) async {
      final iso = _ex(
        id: 'flat_db_press',
        name: 'Flat Dumbbell Bench Press',
        tempo: 'Isometric',
      );
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: iso)));
      await tester.pump();
      expect(_opacity(tester, 'diagram-end-opacity'), 1);
      expect(find.byKey(const ValueKey('howto-playpause')), findsNothing);
    });

    testWidgets('malformed tempo shows static peak, no transport', (
      tester,
    ) async {
      final bad = _ex(
        id: 'flat_db_press',
        name: 'Flat Dumbbell Bench Press',
        tempo: 'not-a-tempo',
      );
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: bad)));
      await tester.pump();
      expect(
        tester.takeException(),
        isNull,
        reason: 'malformed tempo must not throw',
      );
      expect(_opacity(tester, 'diagram-end-opacity'), 1);
      expect(find.byKey(const ValueKey('howto-playpause')), findsNothing);
    });
  });

  group('ExerciseDiagram stills and placeholders', () {
    testWidgets('single_still shows image without transport', (tester) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _lsit)));
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      expect(find.byKey(const ValueKey('howto-playpause')), findsNothing);
      expect(find.text('Follow the steps below'), findsNothing);
    });

    testWidgets('inverted-row overhand pair has transport', (tester) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _invRow)));
      await tester.pump();
      expect(find.byKey(const ValueKey('diagram-start-image')), findsOneWidget);
      expect(find.byKey(const ValueKey('howto-playpause')), findsOneWidget);
    });

    testWidgets('leg_raise pair renders both positions', (tester) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _legRaise)));
      await tester.pump();
      expect(find.byKey(const ValueKey('diagram-start-image')), findsOneWidget);
      expect(find.byKey(const ValueKey('diagram-end-image')), findsOneWidget);
      expect(find.textContaining('Follow the steps'), findsNothing);
      expect(find.byKey(const ValueKey('howto-playpause')), findsOneWidget);
    });

    testWidgets('unknown pose key renders placeholder, never blank/error', (
      tester,
    ) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _unknown)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Follow the steps'), findsWidgets);
    });

    testWidgets('placeholder ink contrasts on white paper in dark theme', (
      tester,
    ) async {
      // Regression (Task 3 review): the placeholder inherits the
      // dark theme's light foreground, which is ~1.3:1 on the white
      // diagram panel — effectively blank. The panel is white in
      // both themes, so the placeholder must pin its own dark ink.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Center(child: ExerciseDiagram(exercise: _unknown)),
          ),
        ),
      );
      await tester.pump();

      double contrastOnWhite(Color color) =>
          1.05 / (color.computeLuminance() + 0.05);

      final text = tester.widget<Text>(find.text('Follow the steps below'));
      expect(text.style?.color, isNotNull);
      expect(
        contrastOnWhite(text.style!.color!),
        greaterThan(4.5),
        reason: 'placeholder text must be readable on white paper',
      );

      final icon = tester.widget<Icon>(find.byIcon(Icons.fitness_center));
      expect(icon.color, isNotNull);
      expect(
        contrastOnWhite(icon.color!),
        greaterThan(4.5),
        reason: 'placeholder icon must be readable on white paper',
      );
    });
  });

  group('reduced motion', () {
    for (final mode in ['disableAnimations', 'reduceMotion']) {
      testWidgets('$mode: static start, tap toggles to peak, no anim', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            ExerciseDiagram(exercise: _flatPress),
            disableAnimations: mode == 'disableAnimations',
            reduceMotion: mode == 'reduceMotion',
          ),
        );
        await tester.pump();
        expect(_opacity(tester, 'diagram-start-opacity'), 1);
        expect(_opacity(tester, 'diagram-end-opacity'), 0);
        expect(find.byKey(const ValueKey('howto-playpause')), findsNothing);

        // Time passing changes nothing.
        await tester.pump(const Duration(seconds: 3));
        expect(_opacity(tester, 'diagram-end-opacity'), 0);

        await tester.tap(find.byKey(const ValueKey('diagram-tap-area')));
        await tester.pump();
        expect(_opacity(tester, 'diagram-end-opacity'), 1);
        expect(_opacity(tester, 'diagram-start-opacity'), 0);

        await tester.tap(find.byKey(const ValueKey('diagram-tap-area')));
        await tester.pump();
        expect(_opacity(tester, 'diagram-end-opacity'), 0);
      });
    }

    testWidgets('reduced motion single still: tap is a no-op', (tester) async {
      await tester.pumpWidget(
        _host(ExerciseDiagram(exercise: _lsit), disableAnimations: true),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('diagram-tap-area')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('reduced motion tap toggle exposes button semantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(ExerciseDiagram(exercise: _flatPress), disableAnimations: true),
      );
      await tester.pump();
      Semantics toggle() => tester.widget<Semantics>(
        find.byKey(const ValueKey('diagram-tap-semantics')),
      );
      expect(toggle().properties.button, isTrue);
      expect(toggle().properties.value, 'Start position');
      expect(toggle().properties.hint, contains('end position'));

      // The toggle's own value names the shown frame; the child image
      // labels must not be announced on top of it.
      var nodes = _diagramSemanticsNodes(tester);
      expect(
        nodes.map((node) => node.label),
        contains('Flat Dumbbell Bench Press diagram'),
      );
      expect(
        nodes.map((node) => node.label),
        isNot(contains('Flat Dumbbell Bench Press start position')),
      );
      expect(nodes.map((node) => node.value), contains('Start position'));

      await tester.tap(find.byKey(const ValueKey('diagram-tap-area')));
      await tester.pump();
      expect(toggle().properties.value, 'End position');
      expect(toggle().properties.hint, contains('start position'));
      nodes = _diagramSemanticsNodes(tester);
      expect(
        nodes.map((node) => node.label),
        isNot(contains('Flat Dumbbell Bench Press end position')),
      );
      handle.dispose();
    });

    testWidgets('reduced motion non-animatable pair: peak, no toggle', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final iso = _ex(
        id: 'flat_db_press',
        name: 'Flat Dumbbell Bench Press',
        tempo: 'Isometric',
      );
      await tester.pumpWidget(
        _host(ExerciseDiagram(exercise: iso), disableAnimations: true),
      );
      await tester.pump();
      // Isometric tempo has no cycle: the static peak shows and there
      // is no start/end toggle to advertise over it.
      expect(_opacity(tester, 'diagram-start-opacity'), 0);
      expect(_opacity(tester, 'diagram-end-opacity'), 1);
      expect(find.byKey(const ValueKey('diagram-tap-semantics')), findsNothing);
      expect(
        _diagramSemanticsNodes(tester).map((node) => node.label),
        isNot(contains('Flat Dumbbell Bench Press start position')),
      );

      await tester.tap(find.byKey(const ValueKey('diagram-tap-area')));
      await tester.pump();
      expect(_opacity(tester, 'diagram-end-opacity'), 1);
      handle.dispose();
    });
  });

  group('semantics', () {
    testWidgets('diagram carries "<Name> diagram" semantics label', (
      tester,
    ) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _flatPress)));
      await tester.pump();
      expect(
        find.bySemanticsLabel('Flat Dumbbell Bench Press diagram'),
        findsWidgets,
      );
    });

    testWidgets('only the visible crossfade layer stays in semantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _flatPress)));
      await tester.pump();

      Iterable<String> labels() =>
          _diagramSemanticsNodes(tester).map((node) => node.label);

      expect(labels(), contains('Flat Dumbbell Bench Press start position'));
      expect(
        labels(),
        isNot(contains('Flat Dumbbell Bench Press end position')),
      );

      // 3s into the 5s period: end opacity 0.6, start opacity 0.4.
      await tester.pump(const Duration(seconds: 3));
      expect(labels(), contains('Flat Dumbbell Bench Press end position'));
      expect(
        labels(),
        isNot(contains('Flat Dumbbell Bench Press start position')),
      );
      handle.dispose();
    });

    testWidgets('at the 0.5 crossfade boundary exactly one layer is kept', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _flatPress)));
      await tester.pump();
      // Half of the 5s period: both layers are at opacity 0.5.
      await tester.pump(const Duration(milliseconds: 2500));
      expect(_opacity(tester, 'diagram-start-opacity'), closeTo(0.5, 0.001));
      expect(_opacity(tester, 'diagram-end-opacity'), closeTo(0.5, 0.001));

      final labels = _diagramSemanticsNodes(tester)
          .map((node) => node.label)
          .toList();
      final hasStart = labels.contains(
        'Flat Dumbbell Bench Press start position',
      );
      final hasEnd = labels.contains('Flat Dumbbell Bench Press end position');
      expect(
        hasStart ^ hasEnd,
        isTrue,
        reason: 'a 0.5/0.5 crossfade must announce exactly one frame',
      );
      handle.dispose();
    });
  });

  group('how-to sheet content', () {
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
      // Sheet slides in; diagram animation keeps ticking, so pump a
      // bounded number of frames instead of pumpAndSettle.
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('sheet shows all sections, tempo, knee cue, close works', (
      tester,
    ) async {
      await openSheet(tester, _flatPress);
      expect(find.byKey(const ValueKey('howto-sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('howto-diagram')), findsOneWidget);
      expect(find.text('Flat Dumbbell Bench Press'), findsWidgets);
      expect(find.text('Setup'), findsWidgets);
      expect(find.text('Do'), findsWidgets);
      expect(find.text('Breathe'), findsWidgets);
      expect(find.text('Common mistakes'), findsWidgets);
      // Decoded tempo for 3-1-1-0 with flat-press verbs.
      expect(
        find.textContaining('Lower 3s · pause 1s · Press 1s'),
        findsWidgets,
      );
      // Knee-safe cue (first formCue) highlighted.
      expect(find.text('Knee-safe cue'), findsWidgets);
      expect(find.text('Knees soft; zero leg drive.'), findsWidgets);
      expect(find.byKey(const ValueKey('howto-close')), findsOneWidget);
      // flat_db_press has no variant note.
      expect(find.textContaining('Diagram may show a variant'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('howto-close')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const ValueKey('howto-sheet')), findsNothing);
    });

    testWidgets('pilot sheet: skeleton replaces diagram, no variant note', (
      tester,
    ) async {
      // floor_press_db is a skeleton pilot (Task 4): the skeleton is
      // authored floor-supported, so the diagram variant note (about
      // the old shared bench-press diagram) is suppressed.
      final floor = _ex(
        id: 'floor_press_db',
        name: 'Floor Press DB',
        formCues: const ['Shoulder-friendly floor press.'],
      );
      await openSheet(tester, floor);
      expect(find.byType(ExerciseSkeleton), findsOneWidget);
      expect(find.byType(ExerciseDiagram), findsNothing);
      expect(find.textContaining('Diagram may show a variant'), findsNothing);
    });

    testWidgets('sheet for leg raise shows skeleton, not placeholder', (
      tester,
    ) async {
      await openSheet(tester, _legRaise);
      expect(find.byType(ExerciseSkeleton), findsOneWidget);
      expect(find.textContaining('Follow the steps'), findsNothing);
      expect(find.text('Common mistakes'), findsWidgets);
    });

    testWidgets('arnold diagram renders visibly (smoke)', (tester) async {
      await tester.pumpWidget(_host(ExerciseDiagram(exercise: _arnold)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('diagram-start-image')), findsOneWidget);
      expect(find.byKey(const ValueKey('howto-playpause')), findsOneWidget);
    });
  });
}
