import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import '../ui/motion_primitives.dart';

/// FlClash-inspired 4-level surface elevation hierarchy:
/// - Light: `page` (tone ~94) -> `card` (tone ~98) -> `block` (tone ~94) -> `inset` (tone ~90)
/// - Dark:  `page` (tone ~6)  -> `card` (tone ~15) -> `block` (tone ~21) -> `inset` (tone ~27)
/// - Pure Black OLED: shifts dark surfaces down so `page` is `#000000` while cards stay clearly separated.
enum MifanSurfaceLevel {
  page,
  card,
  block,
  inset;

  static MifanSurfaceLevel floatingOf(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark ? block : card;

  Color colorOf(ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    return switch (this) {
      page => dark ? scheme.surface : scheme.surfaceContainer,
      card => dark ? scheme.surfaceContainer : scheme.surfaceBright,
      block => dark ? scheme.surfaceContainerHigh : scheme.surfaceContainer,
      inset => scheme.surfaceContainerHighest,
    };
  }
}

/// FlClash-inspired seeded color & 4-style theme engine (`vivid`, `tinted`, `soft`, `monochrome`)
/// with Pure Black OLED dark mode and neutral elevated surfaces.
class MifanTheme {
  static ColorScheme buildColorScheme({
    required Color seedColor,
    required Brightness brightness,
    ThemeColorStyle style = ThemeColorStyle.vivid,
    bool pureBlack = false,
  }) {
    final isDark = brightness == Brightness.dark;
    final variant = switch (style) {
      ThemeColorStyle.vivid || ThemeColorStyle.tinted =>
        DynamicSchemeVariant.content,
      ThemeColorStyle.soft => DynamicSchemeVariant.tonalSpot,
      ThemeColorStyle.monochrome => DynamicSchemeVariant.monochrome,
    };

    final base = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
      dynamicSchemeVariant: variant,
    );

    // 1. Primary accent calibration: preserve the exact user-picked color (e.g. #FA7299)
    // in vivid & tinted modes, only safeguarding extreme pure-white / pure-black invisibility.
    final Color primary;
    final Color onPrimary;
    if (style == ThemeColorStyle.monochrome) {
      primary = isDark ? const Color(0xFFF2F2F7) : const Color(0xFF1C1C1E);
      onPrimary = isDark ? const Color(0xFF111113) : Colors.white;
    } else if (style == ThemeColorStyle.soft) {
      final hsl = HSLColor.fromColor(seedColor);
      final safeL = isDark
          ? hsl.lightness.clamp(0.28, 0.86)
          : hsl.lightness.clamp(0.18, 0.78);
      primary = hsl
          .withSaturation((hsl.saturation * 0.62).clamp(0.0, 0.65))
          .withLightness(safeL)
          .toColor();
      onPrimary = primary.computeLuminance() > 0.45
          ? const Color(0xFF14161D)
          : Colors.white;
    } else {
      final hsl = HSLColor.fromColor(seedColor);
      if (!isDark && hsl.lightness > 0.88) {
        primary = hsl.withLightness(0.78).toColor();
      } else if (isDark && hsl.lightness < 0.14) {
        primary = hsl.withLightness(0.28).toColor();
      } else {
        primary = seedColor;
      }
      onPrimary = primary.computeLuminance() > 0.45
          ? const Color(0xFF14161D)
          : Colors.white;
    }

    // 2. Clean 4-level surface hierarchy (neutral gray in vivid/soft/mono, subtle seed tint in tinted)
    Color surfaceWithTone({
      required Color neutral,
      required double tintStrength,
    }) {
      if (style != ThemeColorStyle.tinted) return neutral;
      final seedHsl = HSLColor.fromColor(seedColor);
      if (seedHsl.saturation < 0.06) return neutral;
      final wash = seedHsl
          .withSaturation((seedHsl.saturation * 0.65).clamp(0.0, 0.55))
          .withLightness(isDark ? 0.34 : 0.62)
          .toColor();
      return Color.lerp(neutral, wash, tintStrength)!;
    }

    final Color surface;
    final Color surfaceBright;
    final Color surfaceDim;
    final Color surfaceLowest;
    final Color surfaceLow;
    final Color surfaceContainer;
    final Color surfaceHigh;
    final Color surfaceHighest;
    final Color onSurface;
    final Color onSurfaceVariant;
    final Color outline;
    final Color outlineVariant;

    if (!isDark) {
      surface = surfaceWithTone(
        neutral: const Color(0xFFF6F6F9),
        tintStrength: 0.04,
      );
      surfaceBright = surfaceWithTone(
        neutral: const Color(0xFFFCFCFE),
        tintStrength: 0.03,
      );
      surfaceDim = surfaceWithTone(
        neutral: const Color(0xFFE5E5EC),
        tintStrength: 0.08,
      );
      surfaceLowest = surfaceBright;
      surfaceLow = surfaceWithTone(
        neutral: const Color(0xFFF5F5F8),
        tintStrength: 0.05,
      );
      surfaceContainer = surfaceWithTone(
        neutral: const Color(0xFFF1F2F6),
        tintStrength: 0.08,
      );
      surfaceHigh = surfaceWithTone(
        neutral: const Color(0xFFE8E9F0),
        tintStrength: 0.10,
      );
      surfaceHighest = surfaceWithTone(
        neutral: const Color(0xFFDFE1EA),
        tintStrength: 0.11,
      );
      onSurface = const Color(0xFF14161D);
      onSurfaceVariant = const Color(0xFF5C6270);
      outline = const Color(0xFF8C92A0);
      outlineVariant = surfaceWithTone(
        neutral: const Color(0xFFDCDFE8),
        tintStrength: 0.10,
      );
    } else if (pureBlack) {
      surface = Colors.black;
      surfaceDim = Colors.black;
      surfaceLowest = Colors.black;
      surfaceLow = surfaceWithTone(
        neutral: const Color(0xFF0A0B0F),
        tintStrength: 0.06,
      );
      surfaceContainer = surfaceWithTone(
        neutral: const Color(0xFF13151B),
        tintStrength: 0.08,
      );
      surfaceHigh = surfaceWithTone(
        neutral: const Color(0xFF222633),
        tintStrength: 0.10,
      );
      surfaceHighest = surfaceWithTone(
        neutral: const Color(0xFF2E3344),
        tintStrength: 0.11,
      );
      surfaceBright = surfaceHighest;
      onSurface = const Color(0xFFF5F7FB);
      onSurfaceVariant = const Color(0xFF9CA3B2);
      outline = const Color(0xFF6B7280);
      outlineVariant = const Color(0xFF262A35);
    } else {
      surface = surfaceWithTone(
        neutral: const Color(0xFF0F1116),
        tintStrength: 0.06,
      );
      surfaceDim = surface;
      surfaceLowest = surfaceWithTone(
        neutral: const Color(0xFF0B0D12),
        tintStrength: 0.05,
      );
      surfaceLow = surfaceWithTone(
        neutral: const Color(0xFF14171F),
        tintStrength: 0.07,
      );
      surfaceContainer = surfaceWithTone(
        neutral: const Color(0xFF1B1F27),
        tintStrength: 0.09,
      );
      surfaceHigh = surfaceWithTone(
        neutral: const Color(0xFF252A35),
        tintStrength: 0.11,
      );
      surfaceHighest = surfaceWithTone(
        neutral: const Color(0xFF313745),
        tintStrength: 0.12,
      );
      surfaceBright = surfaceHighest;
      onSurface = const Color(0xFFF5F7FB);
      onSurfaceVariant = const Color(0xFF9EA5B5);
      outline = const Color(0xFF6E7687);
      outlineVariant = surfaceWithTone(
        neutral: const Color(0xFF2D3340),
        tintStrength: 0.10,
      );
    }

    // Primary container tuned to avoid harsh slabs under bright seeds (FlClash surfaces.md)
    final primaryContainer = Color.lerp(
      isDark ? surfaceHigh : surfaceBright,
      primary,
      isDark ? 0.24 : 0.14,
    )!;
    final onPrimaryContainer = isDark
        ? Color.lerp(primary, Colors.white, 0.72)!
        : Color.lerp(primary, const Color(0xFF0B1120), 0.55)!;

    return base.copyWith(
      primary: primary,
      onPrimary: onPrimary,
      surfaceTint: Colors.transparent,
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      secondaryContainer: isDark ? surfaceHigh : surfaceHighest,
      onSecondaryContainer: onSurface,
      surface: surface,
      surfaceBright: surfaceBright,
      surfaceDim: surfaceDim,
      surfaceContainerLowest: surfaceLowest,
      surfaceContainerLow: surfaceLow,
      surfaceContainer: surfaceContainer,
      surfaceContainerHigh: surfaceHigh,
      surfaceContainerHighest: surfaceHighest,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
      outline: outline,
      outlineVariant: outlineVariant,
      shadow: Colors.black,
    );
  }

  static ThemeData fromSettings(
    AppSettings settings, {
    required Brightness brightness,
  }) {
    final scheme = buildColorScheme(
      seedColor: settings.primaryColor,
      brightness: brightness,
      style: settings.colorStyle,
      pureBlack: settings.pureBlack,
    );
    return _buildThemeData(
      scheme: scheme,
      glassMode: settings.effectiveLiquidGlassMode,
      language: settings.language,
    );
  }

  static ThemeData light({
    AppSettings? settings,
    bool liquidGlass = true,
  }) {
    if (settings != null) {
      return fromSettings(settings, brightness: Brightness.light);
    }
    final scheme = buildColorScheme(
      seedColor: const Color(kDefaultPrimaryColorValue),
      brightness: Brightness.light,
    );
    return _buildThemeData(
      scheme: scheme,
      glassMode: liquidGlass ? LiquidGlassMode.ultra : LiquidGlassMode.none,
    );
  }

  static ThemeData dark({
    AppSettings? settings,
    bool liquidGlass = true,
  }) {
    if (settings != null) {
      return fromSettings(settings, brightness: Brightness.dark);
    }
    final scheme = buildColorScheme(
      seedColor: const Color(kDefaultPrimaryColorValue),
      brightness: Brightness.dark,
    );
    return _buildThemeData(
      scheme: scheme,
      glassMode: liquidGlass ? LiquidGlassMode.ultra : LiquidGlassMode.none,
    );
  }

  /// Crisp native Windows desktop typography (`Segoe UI` in English, `Microsoft YaHei UI` in Chinese).
  static String? platformFontFamilyFor(AppLanguage language) {
    if (!Platform.isWindows) return null;
    return language == AppLanguage.zh ? 'Microsoft YaHei UI' : 'Segoe UI';
  }

  static List<String>? platformFontFallbackFor(AppLanguage language) {
    if (!Platform.isWindows) return null;
    return language == AppLanguage.zh
        ? const <String>['Microsoft YaHei', 'Segoe UI', 'Arial']
        : const <String>['Segoe UI Variable Display', 'Segoe UI', 'Microsoft YaHei UI'];
  }

  static ThemeData _buildThemeData({
    required ColorScheme scheme,
    required LiquidGlassMode glassMode,
    AppLanguage language = AppLanguage.en,
  }) {
    final isDark = scheme.brightness == Brightness.dark;
    final pageBg = MifanSurfaceLevel.page.colorOf(scheme);
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);
    final floatBg = MifanSurfaceLevel.floatingOf(scheme).colorOf(scheme);
    final subtleDivider = scheme.onSurface.withValues(alpha: 0.10);
    final fontFamily = platformFontFamilyFor(language);
    final fontFallback = platformFontFallbackFor(language);

    final baseTextTheme = (isDark
            ? Typography.material2021().white
            : Typography.material2021().black)
        .apply(
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      textTheme: baseTextTheme,
      primaryTextTheme: baseTextTheme,
      scaffoldBackgroundColor: pageBg,
      dividerColor: subtleDivider,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: AxiomDesktopPageTransitionsBuilder(),
          TargetPlatform.linux: AxiomDesktopPageTransitionsBuilder(),
        },
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(99),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.dragged)) {
            return scheme.onSurface.withValues(alpha: 0.34);
          }
          return scheme.onSurface.withValues(alpha: 0.18);
        }),
      ),
      dividerTheme: DividerThemeData(
        color: subtleDivider,
        thickness: 0.6,
        space: 1,
      ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        ),
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.2,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        color: cardBg,
      ),
      chipTheme: ChipThemeData(
        elevation: 0,
        pressElevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        backgroundColor: cardBg,
        selectedColor: scheme.primary,
        side: BorderSide.none,
        labelStyle: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: WidgetStateColor.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.onPrimary;
            }
            return scheme.onSurface;
          }),
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: scheme.onPrimary,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        elevation: isDark ? 6 : 8,
        color: floatBg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      dialogTheme: DialogThemeData(
        elevation: 0,
        backgroundColor: floatBg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? scheme.surfaceContainer : pageBg,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          elevation: const WidgetStatePropertyAll(0),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.primary;
            }
            return cardBg;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.onPrimary;
            }
            return scheme.onSurfaceVariant;
          }),
          side: WidgetStatePropertyAll(
            BorderSide(
              color: scheme.onSurface.withValues(alpha: isDark ? 0.08 : 0.06),
            ),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.onPrimary;
          }
          return null;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.primary;
          }
          return blockBg;
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: blockBg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? scheme.surfaceContainerHighest
            : const Color(0xFF1F232B),
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          color: Colors.white,
          fontSize: 13,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  /// Fixed 4-tier semantic delay colors calibrated to WCAG AA (>= 4.5:1 on light surfaces).
  /// Distinguishes slow-but-usable (600-1199ms warm orange-red) from timeout / very slow (>= 1200ms red).
  static Color latencyColor(int? ms, BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (ms == null) return Theme.of(context).colorScheme.onSurfaceVariant;
    if (ms < 0) {
      return isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626);
    }
    if (ms < 250) {
      return isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
    }
    if (ms < 600) {
      return isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
    }
    if (ms < 1200) {
      return isDark ? const Color(0xFFFB923C) : const Color(0xFFC2410C);
    }
    return isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626);
  }
}
