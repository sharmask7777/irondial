// Golden visual baselines for the key IronDial screens.
//
// These tests render the real widget tree (router, screens, theme) at a
// phone width with real fonts and a pinned clock, then compare against
// the committed PNGs in `test/goldens/`. They are tagged `golden` and
// skipped by default (see `dart_test.yaml`) so CI font differences
// cannot break the build. Run them with:
//
//   flutter test --run-skipped -t golden test/ui_visual_test.dart
//
// Regenerate the baselines after an intentional UI change with:
//
//   flutter test --run-skipped -t golden --update-goldens test/ui_visual_test.dart
//
// Known limitation: some button labels may still render with the test
// fallback font (not every Material text style resolves to the loaded
// Roboto family). The goldens exist for regression detection of layout
// and visual changes, not typography review.
@Tags(['golden'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/main.dart';
import 'package:irondial/providers/clock.dart';
import 'package:irondial/providers/repository.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_irondial_repository.dart';

/// Fixed "now" for every golden: the same instant on every machine and
/// day, so date-derived UI (mesocycle week, weekly strip, month grid)
/// never drifts and invalidates a baseline.
DateTime _fixedNow() => DateTime(2026, 12, 19, 9);

/// The Flutter SDK's bundled font directory, found by walking up from
/// the running Dart executable (normally
/// `<flutter>/bin/cache/dart-sdk/bin/dart`) to the Flutter root
/// (`<flutter>/bin/cache/artifacts/material_fonts`).
Directory _materialFontsDirectory() {
  var directory = File(Platform.resolvedExecutable).parent;
  while (true) {
    final candidate = Directory(
      '${directory.path}/bin/cache/artifacts/material_fonts',
    );
    if (candidate.existsSync()) return candidate;
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError(
        'Flutter material fonts not found above '
        '${Platform.resolvedExecutable}',
      );
    }
    directory = parent;
  }
}

/// Loads the real Roboto weights and the Material icon font so goldens
/// show production typography instead of the test fallback font.
Future<void> _loadFonts() async {
  final fonts = _materialFontsDirectory();

  Future<void> load(String family, List<String> fileNames) async {
    final loader = FontLoader(family);
    for (final name in fileNames) {
      final bytes = File('${fonts.path}/$name').readAsBytesSync();
      loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Roboto', const [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]);
  await load('MaterialIcons', const ['MaterialIcons-Regular.otf']);
}

/// The full app under test with the fake repository and a pinned clock.
Widget _app(FakeIronDialRepository fake) {
  return ProviderScope(
    overrides: [
      ironDialRepositoryProvider.overrideWithValue(fake),
      nowProvider.overrideWithValue(_fixedNow),
    ],
    child: const IronDialApp(),
  );
}

/// Fixes the logical surface size (device pixel ratio 1, so a PNG pixel
/// is a logical pixel) and restores the default view after the test.
void _useSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Pump a bounded number of frames without [pumpAndSettle]: the workout
/// player runs a 1s elapsed/rest tick, which never settles.
Future<void> _pumpFrames(WidgetTester tester, [int times = 12]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(_loadFonts);

  testWidgets('dashboard_full', (tester) async {
    _useSurface(tester, const Size(390, 2600));
    await tester.pumpWidget(_app(FakeIronDialRepository()));
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/dashboard_full.png'),
    );
  });

  testWidgets('analytics_full', (tester) async {
    _useSurface(tester, const Size(390, 2600));
    await tester.pumpWidget(_app(FakeIronDialRepository()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Analytics'));
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/analytics_full.png'),
    );
  });

  testWidgets('player', (tester) async {
    _useSurface(tester, const Size(390, 844));
    await tester.pumpWidget(_app(FakeIronDialRepository()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start Workout'));
    await _pumpFrames(tester);

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/player.png'),
    );
  });
}
