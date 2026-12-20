import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/features/portability/data_portability_actions.dart';
import 'package:irondial/providers/portability.dart';
import 'package:irondial/providers/repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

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
  bool? lastWithData;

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
  }) async {
    lastWithData = withData;
    return result;
  }
}

/// Minimal path_provider fake: only the temporary directory is used
/// by the export path under test.
class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.temporaryPath);

  final String temporaryPath;

  @override
  Future<String?> getTemporaryPath() async => temporaryPath;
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
    final picker = _FakeFilePicker(
      _picked(PlatformFile(name: 'huge.json', size: maxImportBytes + 1)),
    );
    _useFilePicker(picker);
    final fake = FakeIronDialRepository();
    await _pumpActions(tester, fake);

    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();

    expect(
      picker.lastWithData,
      isFalse,
      reason: 'the picker must not buffer the file into memory',
    );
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
    final tempRoot = Directory.systemTemp.createTempSync(
      'irondial-export-root-',
    );
    final previousProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProvider(tempRoot.path);
    addTearDown(() {
      PathProviderPlatform.instance = previousProvider;
      tempRoot.deleteSync(recursive: true);
    });

    final first = await writeExportTempFile('irondial-export.csv', 'a');
    final second = await writeExportTempFile('irondial-export.csv', 'b');

    expect(first.path, isNot(second.path));
    expect(first.parent.path, isNot(second.parent.path));
    expect(first.parent.parent.path, tempRoot.path);
    expect(second.parent.parent.path, tempRoot.path);
    expect(await first.readAsString(), 'a');
    expect(await second.readAsString(), 'b');
  });

  testWidgets('export deletes its temporary directory after sharing', (
    tester,
  ) async {
    final tempRoot = Directory.systemTemp.createTempSync(
      'irondial-export-root-',
    );
    final previousProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProvider(tempRoot.path);
    addTearDown(() {
      PathProviderPlatform.instance = previousProvider;
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    // Stub the share_plus method channel: the export must complete
    // (and only then) clean up its unique directory.
    final sharedPaths = <String>[];
    const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      if (call.method != 'shareFiles') return null;
      final arguments = call.arguments as Map;
      sharedPaths.addAll((arguments['paths'] as List).cast<String>());
      return 'shared';
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(shareChannel, null);
    });

    final fake = FakeIronDialRepository();
    await _pumpActions(tester, fake);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('export-json')));
      // Real I/O runs in this zone: wait until the share resolved and
      // the finally-deletion removed the directory (bounded).
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (DateTime.now().isBefore(deadline)) {
        if (sharedPaths.isNotEmpty &&
            !Directory(File(sharedPaths.single).parent.path).existsSync()) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();

    expect(fake.exportBackupCalls, 1);
    expect(sharedPaths, hasLength(1));
    final sharedFile = File(sharedPaths.single);
    expect(sharedFile.existsSync(), isFalse);
    expect(
      sharedFile.parent.existsSync(),
      isFalse,
      reason: 'the unique export directory must be deleted after sharing',
    );
    expect(tempRoot.listSync(), isEmpty);
  });

  testWidgets('busy state resets after a failing import', (tester) async {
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
    final fake = FakeIronDialRepository()
      ..importErrorToThrow = StateError('import failed');
    final container = await _pumpActions(tester, fake);

    await tester.tap(find.byKey(const ValueKey('import-json')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-confirm')));
    await tester.pumpAndSettle();

    expect(fake.importBackupCalls, 1);
    expect(
      container.read(portabilityBusyProvider),
      isFalse,
      reason: 'the finally block must reset the shared busy state',
    );
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('import-json')))
          .onPressed,
      isNotNull,
    );
  });
}
