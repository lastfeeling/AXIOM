import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// FlClash-inspired clean surface backdrop:
/// Uses the exact `MifanSurfaceLevel.page` tone from the active seeded `ColorScheme`
/// (neutral soft paper-gray in light, elevated deep charcoal or `#000000` OLED in dark,
/// or softly seed-tinted in `ThemeColorStyle.tinted`) with ZERO noisy gradient blobs!
class LiquidGlassBackdrop extends StatelessWidget {
  const LiquidGlassBackdrop({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: MifanSurfaceLevel.page.colorOf(scheme),
      child: child,
    );
  }
}

/// FlClash-inspired clean elevated surface card:
/// - Stands off the page cleanly via 4-level surface tone separation (`card` on `page`),
///   NEVER noisy outlines around every card!
/// - Reserves subtle ambient shadow for hero/floating cards (`enableBackdropBlur == true`,
///   matching FlClash's rule: *"Shadows mark what floats, plus the dashboard cards.
///   Cards in a scrolling list have none"* for 120Hz zero-jank scrolling).
/// - Uses a crisp accent border ONLY when `highlighted` (selected / active).
class LiquidGlassCard extends StatelessWidget {
  const LiquidGlassCard({
    super.key,
    required this.liquidGlass,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.margin,
    this.blurSigma = 18,
    this.enableBackdropBlur = false,
    this.highlighted = false,
    this.tintColor,
    this.onTap,
  });

  final bool liquidGlass;
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blurSigma;
  final bool enableBackdropBlur;
  final bool highlighted;
  final Color? tintColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);
    final baseCardColor = MifanSurfaceLevel.card.colorOf(scheme);

    final Color fillColor;
    if (tintColor != null) {
      fillColor = Color.lerp(baseCardColor, tintColor!, isDark ? 0.16 : 0.10)!;
    } else if (highlighted) {
      fillColor = Color.lerp(
        baseCardColor,
        scheme.primary,
        isDark ? 0.12 : 0.05,
      )!;
    } else {
      fillColor = baseCardColor;
    }

    final border = highlighted
        ? Border.all(
            color: scheme.primary.withValues(alpha: isDark ? 0.68 : 0.58),
            width: 1.4,
          )
        : null;

    // Subtle ambient elevation shadow ONLY for hero/floating cards (never scrolling lists!)
    final List<BoxShadow>? shadows = enableBackdropBlur
        ? [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.055),
              blurRadius: isDark ? 20 : 18,
              offset: const Offset(0, 6),
              spreadRadius: -2,
            ),
          ]
        : null;

    Widget content = Material(
      color: Colors.transparent,
      borderRadius: radius,
      child: onTap != null
          ? InkWell(
              borderRadius: radius,
              onTap: onTap,
              child: Padding(
                padding: padding ?? EdgeInsets.zero,
                child: child,
              ),
            )
          : Padding(
              padding: padding ?? EdgeInsets.zero,
              child: child,
            ),
    );

    if (enableBackdropBlur && liquidGlass && isDark) {
      content = ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: content,
        ),
      );
    }

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: radius,
        border: border,
        boxShadow: shadows,
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}
