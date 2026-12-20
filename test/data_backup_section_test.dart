import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/features/settings/settings_screen.dart';
import 'package:irondial/providers/portability.dart';
import 'package:irondial/providers/repository.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_irondial_repository.dart';

Future<ProviderContainer> _pumpSettings(
  WidgetTester tester,
  FakeIronDialRepository fake,
) async {
  final container = ProviderContainer(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: SettingsScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

/// Install [picker] for one test and restore the previous platform
/// implementation afterwards (the global must not leak across tests).
///
/// `FilePicker.platform` is a late field with no default, so the first
/// use in a test file has nothing to restore to; only restore when a
/// previous implementation was actually initialized.
void _useFilePicker(FilePicker picker) {
  FilePicker? previous;
  try {
    previous = FilePicker.platform;
  } catch (_) {
    // Not initialized yet in this test file.
    previous = null;
  }
  FilePicker.platform = picker;
  addTearDown(() {
    if (previous != null) FilePicker.platform = previous;
  });
}

Future<void> _scrollUntilFound(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    // Return to the top, then scan downward (settings is a lazy ListView).
    await tester.drag(find.byType(ListView).first, const Offset(0, 5000));
    await tester.pumpAndSettle();
  }
  for (var i = 0; i < 40; i++) {
    if (finder.evaluate().isNotEmpty) {
      await tester.ensureVisible(finder.first);
      await tester.pumpAndSettle();
      return;
    }
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
  }
  fail('Could not find $finder after scrolling the settings list.');
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await _scrollUntilFound(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker(this.result);

  final FilePickerResult? result;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => result;
}

FilePickerResult _jsonResult(String content) => FilePickerResult([
  PlatformFile(
    name: 'backup.json',
    size: content.length,
    bytes: Uint8List.fromList(utf8.encode(content)),
  ),
]);

void main() {
  testWidgets('Settings shows Data & backup export/import actions', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    await _pumpSettings(tester, fake);

    await _scrollUntilFound(
      tester,
      find.byKey(const ValueKey('settings-export-json')),
    );
    expect(find.byKey(const ValueKey('settings-export-json')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-export-csv')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-import-json')), findsOneWidget);
    expect(find.text('Data & backup'), findsOneWidget);
  });

  testWidgets('Settings import cancel never calls importBackup', (
    tester,
  ) async {
    _useFilePicker(_FakeFilePicker(_jsonResult('{"x":1}')));
    final fake = FakeIronDialRepository();
    await _pumpSettings(tester, fake);

    await _tapKey(tester, 'settings-import-json');
    expect(find.text('Replace all IronDial data?'), findsOneWidget);

    await _tapKey(tester, 'settings-import-cancel');
    expect(fake.importBackupCalls, 0);
    expect(fake.lastImportJson, isNull);
  });

  testWidgets(
    'Settings import confirm calls importBackup, reloads and bumps epoch',
    (tester) async {
      _useFilePicker(_FakeFilePicker(_jsonResult('{"x":1}')));
      final fake = FakeIronDialRepository();
      final container = await _pumpSettings(tester, fake);
      final callsBefore = fake.getSettingsCalls;
      expect(container.read(importEpochProvider), 0);

      await _tapKey(tester, 'settings-import-json');
      await _tapKey(tester, 'settings-import-confirm');

      expect(fake.importBackupCalls, 1);
      expect(fake.lastImportJson, '{"x":1}');
      expect(fake.getSettingsCalls, callsBefore + 1);
      expect(container.read(importEpochProvider), 1);
      expect(find.textContaining('Import complete'), findsOneWidget);
    },
  );

  testWidgets('import epoch reload disables Save until settings reload', (
    tester,
  ) async {
    final fake = FakeIronDialRepository();
    final container = await _pumpSettings(tester, fake);
    final saveFinder = find.byKey(const ValueKey('settings-save'));
    await _scrollUntilFound(tester, saveFinder);
    expect(tester.widget<FilledButton>(saveFinder).onPressed, isNotNull);

    final gate = Completer<void>();
    fake.getSettingsGate = gate;
    final callsBefore = fake.getSettingsCalls;
    container.read(importEpochProvider.notifier).state++;
    await tester.pump();

    expect(fake.getSettingsCalls, callsBefore + 1);
    expect(
      tester.widget<FilledButton>(saveFinder).onPressed,
      isNull,
      reason: 'Save must not overwrite imported settings mid-reload',
    );

    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(saveFinder).onPressed, isNotNull);
  });

  testWidgets('Settings export CSV calls repository.exportCsv', (tester) async {
    final fake = FakeIronDialRepository();
    await _pumpSettings(tester, fake);

    await _tapKey(tester, 'settings-export-csv');
    expect(fake.exportCsvCalls, 1);
  });

  testWidgets('a failed settings load recovers on the next reload', (
    tester,
  ) async {
    final fake = FakeIronDialRepository()
      ..getSettingsErrorToThrow = StateError('settings unavailable');
    final container = await _pumpSettings(tester, fake);

    expect(find.textContaining('Settings error'), findsOneWidget);

    fake.getSettingsErrorToThrow = null;
    // The import epoch is what a post-import reload listens to.
    container.read(importEpochProvider.notifier).state++;
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Settings error'),
      findsNothing,
      reason: 'a successful reload must clear the previous load error',
    );
    expect(find.byType(ListView), findsOneWidget);
  });
}
