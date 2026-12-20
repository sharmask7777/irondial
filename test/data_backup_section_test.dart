import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/features/settings/settings_screen.dart';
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
    bytes: Uint8List.fromList(content.codeUnits),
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
    FilePicker.platform = _FakeFilePicker(_jsonResult('{"x":1}'));
    final fake = FakeIronDialRepository();
    await _pumpSettings(tester, fake);

    await _tapKey(tester, 'settings-import-json');
    expect(find.text('Replace all IronDial data?'), findsOneWidget);

    await _tapKey(tester, 'settings-import-cancel');
    expect(fake.importBackupCalls, 0);
    expect(fake.lastImportJson, isNull);
  });

  testWidgets(
    'Settings import confirm calls importBackup and reloads settings',
    (tester) async {
      FilePicker.platform = _FakeFilePicker(_jsonResult('{"x":1}'));
      final fake = FakeIronDialRepository();
      await _pumpSettings(tester, fake);
      final callsBefore = fake.getSettingsCalls;

      await _tapKey(tester, 'settings-import-json');
      await _tapKey(tester, 'settings-import-confirm');

      expect(fake.importBackupCalls, 1);
      expect(fake.lastImportJson, '{"x":1}');
      expect(fake.getSettingsCalls, callsBefore + 1);
      expect(find.textContaining('Import complete'), findsOneWidget);
    },
  );

  testWidgets('Settings export CSV calls repository.exportCsv', (tester) async {
    final fake = FakeIronDialRepository();
    await _pumpSettings(tester, fake);

    await _tapKey(tester, 'settings-export-csv');
    expect(fake.exportCsvCalls, 1);
  });
}
