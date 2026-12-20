import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Bumped after every successful JSON import (REPLACE semantics).
///
/// Both branches of the app shell stay mounted, so an import started on
/// one screen must refresh the other: History and Settings listen to
/// this epoch and reload their local caches/editor state instead of
/// keeping pre-import data.
final importEpochProvider = StateProvider<int>((ref) => 0);

/// True while a portability action (export, import or the mandatory
/// confirmation dialog) is running.
///
/// Shared by every `DataPortabilityActions` instance so History and
/// Settings disable together: two mounted copies can never start
/// concurrent exports or imports, and no dialog can open twice.
final portabilityBusyProvider = StateProvider<bool>((ref) => false);
