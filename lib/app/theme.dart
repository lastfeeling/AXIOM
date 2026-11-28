import 'package:flutter/material.dart';

class MifanTheme {
  static const _seedColor = Color(0xFF0EA5E9); // Crisp modern ocean-cyan

  static ThemeData light({bool liquidGlass = true}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: Brightness.light,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          liquidGlass ? Colors.transparent : const Color(0xFFF4F7FB),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        color: liquidGlass
            ? Colors.white.withValues(alpha: 0.65)
            : scheme.surface,
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: liquidGlass
            ? Colors.white.withValues(alpha: 0.58)
            : scheme.surfaceContainerLow,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide:
              BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.55)),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }

  static ThemeData dark({bool liquidGlass = true}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: Brightness.dark,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          liquidGlass ? Colors.transparent : const Color(0xFF0D1117),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: liquidGlass
                ? Colors.white.withValues(alpha: 0.14)
                : scheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
        color: liquidGlass
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFF161B22),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: liquidGlass
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFF1C2128),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: liquidGlass
                ? Colors.white.withValues(alpha: 0.16)
                : scheme.outlineVariant.withValues(alpha: 0.45),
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
