// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app/router.dart';
import 'app/theme.dart';
import 'providers/repository.dart';
import 'src/rust/frb_generated.dart';

/// IronDial entry point.
///
/// Production path (no fake fallback): load the native Rust library
/// via `RustLib.init()`, resolve the app-documents directory with
/// `path_provider`, open the SQLite database through the bridge
/// (`initDb` inside [RustIronDialRepository.open]), then run the app
/// with that repository installed as the
/// [ironDialRepositoryProvider] override.
///
/// Widget/unit tests never call this `main()` and never touch the
/// native library: they pump [IronDialApp] under a `ProviderScope`
/// overriding [ironDialRepositoryProvider] with a fake repository.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  final documents = await getApplicationDocumentsDirectory();
  final dbPath = '${documents.path}/irondial.db';
  final repository = await RustIronDialRepository.open(dbPath);
  runApp(
    ProviderScope(
      overrides: [ironDialRepositoryProvider.overrideWithValue(repository)],
      child: const IronDialApp(),
    ),
  );
}

/// Root widget: Material 3 app with the gym dark theme as default
/// (SPEC §6) and GoRouter navigation.
class IronDialApp extends ConsumerWidget {
  const IronDialApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'IronDial',
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.dark,
      routerConfig: ref.watch(routerProvider),
      debugShowCheckedModeBanner: false,
    );
  }
}
