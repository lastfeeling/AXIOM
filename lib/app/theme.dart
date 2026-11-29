import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Curated Apple iOS 26 / Linear-grade color system for AXIOM.
/// Crisp alabaster-porcelain + sapphire-cobalt in Light Mode;
/// Neutral deep obsidian graphite + luminous azure-cobalt in Dark Mode.
class MifanTheme {
  static const _sapphireLight = Color(0xFF2F6BFF);
  static const _indigoLight = Color(0xFF4F46E5);
  static const _sapphireDark = Color(0xFF72A7FF);
  static const _indigoDark = Color(0xFF818CF8);

  static ThemeData light({bool liquidGlass = true}) {
    final base = ColorScheme.fromSeed(
      seedColor: _sapphireLight,
      brightness: Brightness.light,
    );
    final scheme = base.copyWith(
      primary: _sapphireLight,
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFDCE7FF),
      onPrimaryContainer: const Color(0xFF0A2463),
      secondary: const Color(0xFF5A6582),
      secondaryContainer: const Color(0xFFE3EAFA),
      onSecondaryContainer: const Color(0xFF192236),
      tertiary: _indigoLight,
      surface: const Color(0xFFFFFFFF),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: const Color(0xFFF5F8FF),
      surfaceContainer: const Color(0xFFEDF2FC),
      surfaceContainerHigh: const Color(0xFFE3EAF8),
      surfaceContainerHighest: const Color(0xFFDCE5F5),
      onSurface: const Color(0xFF121826),
      onSurfaceVariant: const Color(0xFF4F5A73),
      outline: const Color(0xFF8E9DBB),
      outlineVariant: const Color(0xFFDCE5F5),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          liquidGlass ? Colors.transparent : const Color(0xFFEEF3FC),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.2,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
        ),
        color: liquidGlass
            ? Colors.white.withValues(alpha: 0.54)
            : Colors.white,
      ),
      chipTheme: ChipThemeData(
        elevation: 0,
        pressElevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        backgroundColor: liquidGlass
            ? Colors.white.withValues(alpha: 0.48)
            : const Color(0xFFFFFFFF),
        selectedColor: const Color(0xFFDBEAFE).withValues(alpha: 0.82),
        side: BorderSide(
          color: liquidGlass
              ? Colors.white.withValues(alpha: 0.90)
              : const Color(0xFFCBD5E1).withValues(alpha: 0.65),
        ),
        labelStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Color(0xFF1E293B),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        elevation: 3,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: const DialogThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return _sapphireLight.withValues(alpha: 0.16);
            }
            return liquidGlass
                ? Colors.white.withValues(alpha: 0.50)
                : Colors.white;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return _sapphireLight;
            }
            return const Color(0xFF475569);
          }),
          side: WidgetStatePropertyAll(
            BorderSide(
              color: liquidGlass
                  ? Colors.white.withValues(alpha: 0.85)
                  : const Color(0xFFCBD5E1).withValues(alpha: 0.65),
            ),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: _sapphireLight,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: liquidGlass
            ? Colors.white.withValues(alpha: 0.56)
            : Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: const Color(0xFFCBD5E1).withValues(alpha: 0.7),
          ),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }

  static ThemeData dark({bool liquidGlass = true}) {
    final base = ColorScheme.fromSeed(
      seedColor: _sapphireDark,
      brightness: Brightness.dark,
    );
    final scheme = base.copyWith(
      primary: _sapphireDark,
      onPrimary: const Color(0xFF0A1628),
      primaryContainer: const Color(0xFF1E3A5F),
      onPrimaryContainer: const Color(0xFFDBEAFE),
      secondary: const Color(0xFF94A3B8),
      secondaryContainer: const Color(0xFF1B2436),
      onSecondaryContainer: const Color(0xFFE2E8F0),
      tertiary: _indigoDark,
      surface: const Color(0xFF121826),
      surfaceContainerLowest: const Color(0xFF0B0F19),
      surfaceContainerLow: const Color(0xFF111827),
      surfaceContainer: const Color(0xFF161E2E),
      surfaceContainerHigh: const Color(0xFF1E293B),
      surfaceContainerHighest: const Color(0xFF263348),
      onSurface: const Color(0xFFF8FAFC),
      onSurfaceVariant: const Color(0xFF94A3B8),
      outline: const Color(0xFF64748B),
      outlineVariant: const Color(0xFF253247),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          liquidGlass ? Colors.transparent : const Color(0xFF0B0F19),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.2,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: liquidGlass
                ? Colors.white.withValues(alpha: 0.11)
                : scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        color: liquidGlass
            ? const Color(0xFF151E30).withValues(alpha: 0.68)
            : const Color(0xFF131A29),
      ),
      chipTheme: ChipThemeData(
        elevation: 0,
        pressElevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        backgroundColor: liquidGlass
            ? Colors.white.withValues(alpha: 0.09)
            : const Color(0xFF161F30),
        selectedColor: _sapphireDark.withValues(alpha: 0.24),
        side: BorderSide(
          color: Colors.white.withValues(alpha: 0.16),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        elevation: 3,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: const DialogThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: liquidGlass
            ? const Color(0xFF161F30).withValues(alpha: 0.72)
            : const Color(0xFF161F30),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: Colors.white.withValues(alpha: 0.12),
          ),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }

  static Color latencyColor(int? ms, BuildContext context) {
    if (ms == null) return Theme.of(context).colorScheme.outline;
    if (ms < 0) return Theme.of(context).colorScheme.error;
    if (ms < 150) return const Color(0xFF10B981);
    if (ms < 400) return const Color(0xFFF59E0B);
    return const Color(0xFFEF4444);
  }
}
