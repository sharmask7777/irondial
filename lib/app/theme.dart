// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:material_ui/material_ui.dart';

/// IronDial design tokens (SPEC §6) and Material 3 themes.
///
/// Dark is the default gym-floor theme: `#0B0F17` canvas with `#151C28`
/// cards and high-legibility type. The recovery-zone colors are the
/// SPEC §5.3 semantic colors (fatigued <24h, recovering 24–48h,
/// ready >=48h) reused by the muscle heatmap (Task 9).
abstract final class AppColors {
  /// Dark canvas (SPEC §6).
  static const canvasDark = Color(0xFF0B0F17);

  /// Dark card surface (SPEC §6).
  static const cardDark = Color(0xFF151C28);

  /// Raised dark surface for chips/inputs on a card.
  static const surfaceRaisedDark = Color(0xFF1E2837);

  /// Light canvas.
  static const canvasLight = Color(0xFFF6F8FB);

  /// Light card surface.
  static const cardLight = Color(0xFFFFFFFF);

  /// Raised light surface for chips/inputs on a card.
  static const surfaceRaisedLight = Color(0xFFE8EEF5);

  /// Volt-lime accent (Task 8 choice; SPEC §6 fixes canvas/card colors
  /// but no accent). Darkened for the light theme to keep contrast.
  static const accentDark = Color(0xFFA3E635);
  static const accentLight = Color(0xFF4D7C0F);

  // Muscle-recovery zones (SPEC §5.3).
  static const recoveryFatigued = Color(0xFFEF4444);
  static const recoveryRecovering = Color(0xFFF59E0B);
  static const recoveryReady = Color(0xFF22C55E);
}

/// Dark (default) and light [ThemeData] built from [AppColors].
///
/// Tap targets are at least 48dp (SPEC §6): filled buttons get a
/// 48dp minimum height here, the rest of the app must use >=48dp
/// controls in the thumb zone.
abstract final class AppTheme {
  static ThemeData get dark => _build(
    brightness: Brightness.dark,
    canvas: AppColors.canvasDark,
    card: AppColors.cardDark,
    raised: AppColors.surfaceRaisedDark,
    accent: AppColors.accentDark,
  );

  static ThemeData get light => _build(
    brightness: Brightness.light,
    canvas: AppColors.canvasLight,
    card: AppColors.cardLight,
    raised: AppColors.surfaceRaisedLight,
    accent: AppColors.accentLight,
  );

  static ThemeData _build({
    required Brightness brightness,
    required Color canvas,
    required Color card,
    required Color raised,
    required Color accent,
  }) {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          primary: accent,
          surface: card,
          surfaceContainerLow: raised,
          onPrimary: brightness == Brightness.dark
              ? AppColors.canvasDark
              : Colors.white,
        );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      canvasColor: canvas,
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: canvas,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        centerTitle: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: card,
        indicatorColor: accent.withValues(alpha: 0.25),
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(fontSize: 12, color: scheme.onSurface),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: raised,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
      dividerColor: scheme.outlineVariant,
      textTheme: const TextTheme(
        headlineMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
        titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        bodyLarge: TextStyle(fontSize: 16),
        bodyMedium: TextStyle(fontSize: 14),
        labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    );
  }
}
