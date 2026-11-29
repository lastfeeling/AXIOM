import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

/// Multi-layered atmospheric canvas for AXIOM Liquid Glass.
/// On Windows 11/10, uses a translucent base wash so real native DWM Desktop Acrylic
/// shines right through the window, paired with responsive multi-color Aurora light pools
/// so frosted glass cards and sidebars visibly diffuse and refract color gradients.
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
    if (!enabled) {
      return ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: child,
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isDesktopTranslucent = Platform.isWindows;
    final baseAlpha = isDesktopTranslucent ? (isDark ? 0.50 : 0.40) : 1.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 1080.0;
        final h = constraints.maxHeight.isFinite ? constraints.maxHeight : 760.0;
        final orbBase = math.max(math.min(w, h) * 0.68, 340.0);

        return Stack(
          fit: StackFit.expand,
          children: [
            // Translucent porcelain/obsidian wash (allows Windows DWM Acrylic desktop blur through!)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          const Color(0xFF090E1A).withValues(alpha: baseAlpha),
                          const Color(0xFF0E1628).withValues(alpha: baseAlpha),
                          const Color(0xFF0B1020).withValues(alpha: baseAlpha),
                        ]
                      : [
                          const Color(0xFFF4F8FF).withValues(alpha: baseAlpha),
                          const Color(0xFFEDF3FE).withValues(alpha: baseAlpha),
                          const Color(0xFFF3F0FF).withValues(alpha: baseAlpha),
                        ],
                ),
              ),
            ),
            // 1. Top-left cyan-aqua aurora (illuminates desktop sidebar & app header)
            Positioned(
              top: -orbBase * 0.24,
              left: -orbBase * 0.16,
              child: _AmbientOrb(
                size: orbBase * 0.95,
                color: isDark
                    ? const Color(0xFF06B6D4).withValues(alpha: 0.28)
                    : const Color(0xFF38BDF8).withValues(alpha: 0.34),
              ),
            ),
            // 2. Top-right royal sapphire aurora (illuminates Hero connection card)
            Positioned(
              top: -orbBase * 0.22,
              right: -orbBase * 0.14,
              child: _AmbientOrb(
                size: orbBase * 1.05,
                color: isDark
                    ? const Color(0xFF2563EB).withValues(alpha: 0.32)
                    : const Color(0xFF3B82F6).withValues(alpha: 0.32),
              ),
            ),
            // 3. Mid-left electric violet-indigo ribbon (crosses sidebar -> content glass edge!)
            Positioned(
              top: h * 0.26,
              left: w * 0.04,
              child: _AmbientOrb(
                size: orbBase * 0.88,
                color: isDark
                    ? const Color(0xFF7C3AED).withValues(alpha: 0.25)
                    : const Color(0xFF8B5CF6).withValues(alpha: 0.26),
              ),
            ),
            // 4. Center-right turquoise-sky pool (sits directly behind node cards grid)
            Positioned(
              top: h * 0.34,
              right: w * 0.08,
              child: _AmbientOrb(
                size: orbBase * 0.86,
                color: isDark
                    ? const Color(0xFF0EA5E9).withValues(alpha: 0.24)
                    : const Color(0xFF22D3EE).withValues(alpha: 0.26),
              ),
            ),
            // 5. Bottom periwinkle-indigo glow (depths for floating dock & lower cards)
            Positioned(
              bottom: -orbBase * 0.26,
              left: w * 0.28,
              child: _AmbientOrb(
                size: orbBase * 0.94,
                color: isDark
                    ? const Color(0xFF4F46E5).withValues(alpha: 0.26)
                    : const Color(0xFF6366F1).withValues(alpha: 0.25),
              ),
            ),
            child,
          ],
        );
      },
    );
  }
}

class _AmbientOrb extends StatelessWidget {
  const _AmbientOrb({required this.size, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            stops: const [0.0, 0.55, 1.0],
            colors: [
              color,
              color.withValues(alpha: color.a * 0.45),
              color.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    );
  }
}

/// High-translucency frosted Liquid Glass card with deep Gaussian blur,
/// diagonal specular reflection sheen, and crisp luminous beveled rim.
class LiquidGlassCard extends StatelessWidget {
  const LiquidGlassCard({
    super.key,
    required this.liquidGlass,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.margin,
    this.blurSigma = 28,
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
  final bool highlighted;
  final Color? tintColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);

    if (!liquidGlass) {
      return Container(
        margin: margin,
        decoration: BoxDecoration(
          color: highlighted
              ? scheme.primary.withValues(alpha: isDark ? 0.18 : 0.08)
              : (tintColor ?? Theme.of(context).cardTheme.color ?? scheme.surface),
          borderRadius: radius,
          border: Border.all(
            color: highlighted
                ? scheme.primary.withValues(alpha: 0.78)
                : scheme.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.8),
            width: highlighted ? 1.4 : 1.0,
          ),
          boxShadow: isDark
              ? null
              : [
                  BoxShadow(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
        ),
        child: Material(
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
        ),
      );
    }

    final baseFillTop = highlighted
        ? scheme.primary.withValues(alpha: isDark ? 0.28 : 0.18)
        : (tintColor ??
            (isDark
                ? const Color(0xFF1E293B).withValues(alpha: 0.50)
                : Colors.white.withValues(alpha: 0.52)));
    final baseFillMid = highlighted
        ? scheme.primary.withValues(alpha: isDark ? 0.18 : 0.10)
        : (tintColor?.withValues(alpha: 0.42) ??
            (isDark
                ? const Color(0xFF151F32).withValues(alpha: 0.40)
                : Colors.white.withValues(alpha: 0.38)));
    final baseFillBottom = highlighted
        ? scheme.primary.withValues(alpha: isDark ? 0.12 : 0.07)
        : (tintColor?.withValues(alpha: 0.34) ??
            (isDark
                ? const Color(0xFF0F172A).withValues(alpha: 0.34)
                : Colors.white.withValues(alpha: 0.30)));

    final borderColor = highlighted
        ? scheme.primary.withValues(alpha: isDark ? 0.78 : 0.62)
        : (isDark
            ? Colors.white.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.88));

    final innerBody = Material(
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

    final content = Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.52, 1.0],
          colors: [baseFillTop, baseFillMid, baseFillBottom],
        ),
        border: Border.all(
          color: borderColor,
          width: highlighted ? 1.45 : 1.15,
        ),
      ),
      child: Stack(
        children: [
          // Top specular glass edge highlight (gives crisp 3D optical glass depth)
          Positioned(
            top: 0,
            left: borderRadius * 0.65,
            right: borderRadius * 0.65,
            child: IgnorePointer(
              child: Container(
                height: 1.0,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.white.withValues(alpha: 0.0),
                      Colors.white.withValues(alpha: isDark ? 0.32 : 0.95),
                      Colors.white.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          innerBody,
        ],
      ),
    );

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: highlighted
                ? scheme.primary.withValues(alpha: isDark ? 0.22 : 0.14)
                : (isDark
                    ? Colors.black.withValues(alpha: 0.32)
                    : const Color(0xFF1E3A8A).withValues(alpha: 0.07)),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: content,
        ),
      ),
    );
  }
}
