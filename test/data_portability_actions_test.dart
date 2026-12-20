import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/features/portability/data_portability_actions.dart';
import 'package:irondial/providers/repository.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_irondial_repository.dart';

Future<ProviderContainer> _pumpActions(
  WidgetTester tester,
  FakeIronDialRepository fake, {
  Widget? body,
}) async {
  final container = ProviderContainer(
    overrides: [ironDialRepositoryProvider.overrideWithValue(fake)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(body: body ?? const DataPortabilityActions()),
      ),
    ),
  );
  await tester.pump();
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

FilePickerResult _picked(PlatformFile file) => FilePickerResult([file]);

void main() {
  testWidgets('busy state is shared by every mounted actions copy', (
    tester,
  ) async {
    _useFilePicker(
      _FakeFilePicker(
        _picked(
          PlatformFile(
            name: 'backup.json',
            size: 7,
            bytes: Uint8List.fromList(utf8.encode('{"x":1}')),
          ),
        ),
      ),
    );
    final fake = FakeIronDialRepository();
    final gate = Completer<void>();
    fake.importBackupGate = gate;
    await _pumpActions(
      tester,
      fake,
      body: const Column(
        children: [
          DataPortabilityActions(),
          DataPortabilityActions(keyPrefix: 'settings-'),
        ],
      ),
    );

    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-confirm')));
    await tester.pump();

    expect(fake.importBackupCalls, 1);
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('import-json')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('settings-import-json')),
          )
          .onPressed,
      isNull,
      reason: 'the other mounted copy must disable together',
    );

    gate.complete();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('import-json')))
          .onPressed,
      isNotNull,
    );
    expect(find.textContaining('Import complete'), findsOneWidget);
  });

  testWidgets('rejects an oversized import before decoding it', (tester) async {
    _useFilePicker(
      _FakeFilePicker(
        _picked(PlatformFile(name: 'huge.json', size: maxImportBytes + 1)),
      ),
    );
    final fake = FakeIronDialRepository();
    await _pumpActions(tester, fake);

    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();

    expect(find.textContaining('larger than 16 MB'), findsOneWidget);
    expect(find.text('Replace all IronDial data?'), findsNothing);
    expect(fake.importBackupCalls, 0);
  });

  testWidgets('falls back to reading the picked file path', (tester) async {
    // Real file I/O needs the real event loop: create/read it inside
    // runAsync, then pump the dialog on the fake clock.
    final directory = Directory.systemTemp.createTempSync('irondial-test-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/backup.json')
      ..writeAsStringSync('{"x":1}');
    _useFilePicker(
      _FakeFilePicker(
        _picked(PlatformFile(name: 'backup.json', size: 7, path: file.path)),
      ),
    );
    final fake = FakeIronDialRepository();
    await _pumpActions(tester, fake);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('import-json')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    expect(find.text('Replace all IronDial data?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('import-cancel')));
    await tester.pumpAndSettle();
    expect(fake.importBackupCalls, 0);
  });

  testWidgets('reports unreadable bytes as a friendly message', (tester) async {
    _useFilePicker(
      _FakeFilePicker(
        _picked(
          PlatformFile(
            name: 'backup.json',
            size: 2,
            bytes: Uint8List.fromList([0xff, 0xfe]),
          ),
        ),
      ),
    );
    final fake = FakeIronDialRepository();
    await _pumpActions(tester, fake);

    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();

    expect(find.text('Could not read the picked file.'), findsOneWidget);
    expect(find.text('Replace all IronDial data?'), findsNothing);
    expect(fake.importBackupCalls, 0);
  });

  testWidgets('reports a picked file with neither bytes nor path', (
    tester,
  ) async {
    _useFilePicker(
      _FakeFilePicker(_picked(PlatformFile(name: 'backup.json', size: 7))),
    );
    final fake = FakeIronDialRepository();
    await _pumpActions(tester, fake);

    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();

    expect(find.text('Could not read the picked file.'), findsOneWidget);
    expect(find.text('Replace all IronDial data?'), findsNothing);
  });

  test('each export writes to its own temporary directory', () async {
    final first = await writeExportTempFile('irondial-export.csv', 'a');
    final second = await writeExportTempFile('irondial-export.csv', 'b');
    addTearDown(() => first.parent.delete(recursive: true));
    addTearDown(() => second.parent.delete(recursive: true));

    expect(first.path, isNot(second.path));
    expect(first.parent.path, isNot(second.parent.path));
    expect(await first.readAsString(), 'a');
    expect(await second.readAsString(), 'b');
  });
}
