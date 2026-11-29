import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

/// Multi-layered atmospheric canvas for AXIOM Liquid Glass.
/// Wrapped in a `RepaintBoundary` so the Aurora light field is rasterized once and
/// cached on GPU with ZERO per-frame repaint cost during scrolling or animations.
/// On Windows, uses a translucent base wash so real native Windows 11/10 DWM Desktop
/// Acrylic shines through cleanly.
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

    return Stack(
      fit: StackFit.expand,
      children: [
        // Cached static Aurora backdrop layer (zero frame-drop overhead during scroll!)
        RepaintBoundary(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : 1080.0;
              final h = constraints.maxHeight.isFinite
                  ? constraints.maxHeight
                  : 760.0;
              final orbBase = math.max(math.min(w, h) * 0.68, 340.0);

              return Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: isDark
                            ? [
                                const Color(0xFF090E1A)
                                    .withValues(alpha: baseAlpha),
                                const Color(0xFF0E1628)
                                    .withValues(alpha: baseAlpha),
                                const Color(0xFF0B1020)
                                    .withValues(alpha: baseAlpha),
                              ]
                            : [
                                const Color(0xFFF4F8FF)
                                    .withValues(alpha: baseAlpha),
                                const Color(0xFFEDF3FE)
                                    .withValues(alpha: baseAlpha),
                                const Color(0xFFF3F0FF)
                                    .withValues(alpha: baseAlpha),
                              ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: -orbBase * 0.24,
                    left: -orbBase * 0.16,
                    child: _AmbientOrb(
                      size: orbBase * 0.95,
                      color: isDark
                          ? const Color(0xFF06B6D4).withValues(alpha: 0.26)
                          : const Color(0xFF38BDF8).withValues(alpha: 0.30),
                    ),
                  ),
                  Positioned(
                    top: -orbBase * 0.22,
                    right: -orbBase * 0.14,
                    child: _AmbientOrb(
                      size: orbBase * 1.05,
                      color: isDark
                          ? const Color(0xFF2563EB).withValues(alpha: 0.30)
                          : const Color(0xFF3B82F6).withValues(alpha: 0.30),
                    ),
                  ),
                  Positioned(
                    top: h * 0.26,
                    left: w * 0.04,
                    child: _AmbientOrb(
                      size: orbBase * 0.88,
                      color: isDark
                          ? const Color(0xFF7C3AED).withValues(alpha: 0.23)
                          : const Color(0xFF8B5CF6).withValues(alpha: 0.24),
                    ),
                  ),
                  Positioned(
                    top: h * 0.34,
                    right: w * 0.08,
                    child: _AmbientOrb(
                      size: orbBase * 0.86,
                      color: isDark
                          ? const Color(0xFF0EA5E9).withValues(alpha: 0.22)
                          : const Color(0xFF22D3EE).withValues(alpha: 0.24),
                    ),
                  ),
                  Positioned(
                    bottom: -orbBase * 0.26,
                    left: w * 0.28,
                    child: _AmbientOrb(
                      size: orbBase * 0.94,
                      color: isDark
                          ? const Color(0xFF4F46E5).withValues(alpha: 0.24)
                          : const Color(0xFF6366F1).withValues(alpha: 0.23),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        child,
      ],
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
      child: SizedBox(
        width: size,
        height: size,
        child: DecoratedBox(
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
      ),
    );
  }
}

/// Smooth 120Hz Crystal Liquid Glass card modeled after `compose-liquid-glass-nav-bar`:
/// - Single luminous crystal-glass gradient + curved top meniscus sheen + diagonal Fresnel border.
/// - By default avoids spawning expensive per-item `BackdropFilter` blur passes inside scrolling
///   lists (eliminating scroll stutter and GPU frame drops on mobile & Windows!), while allowing
///   opt-in `enableBackdropBlur: true` for isolated floating chrome surfaces.
class LiquidGlassCard extends StatelessWidget {
  const LiquidGlassCard({
    super.key,
    required this.liquidGlass,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.margin,
    this.blurSigma = 22,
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

    if (!liquidGlass) {
      return Container(
        margin: margin,
        decoration: BoxDecoration(
          color: highlighted
              ? scheme.primary.withValues(alpha: isDark ? 0.18 : 0.08)
              : (tintColor ??
                  Theme.of(context).cardTheme.color ??
                  scheme.surface),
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
                    blurRadius: 10,
                    offset: const Offset(0, 3),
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

    final glassSurface = CustomPaint(
      painter: _CrystalCardGlassPainter(
        radius: borderRadius,
        isDark: isDark,
        highlighted: highlighted,
        primary: scheme.primary,
        tintColor: tintColor,
      ),
      child: innerBody,
    );

    final cardBody = enableBackdropBlur
        ? ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
              child: glassSurface,
            ),
          )
        : ClipRRect(
            borderRadius: radius,
            child: glassSurface,
          );

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: highlighted
                ? scheme.primary.withValues(alpha: isDark ? 0.20 : 0.13)
                : (isDark
                    ? Colors.black.withValues(alpha: 0.28)
                    : const Color(0xFF1E3A5F).withValues(alpha: 0.065)),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: cardBody,
    );
  }
}

/// Paints the crystal-glass gradient, curved top sheen, and diagonal Fresnel border
/// in a single lightweight GPU pass with zero extra widget allocations.
class _CrystalCardGlassPainter extends CustomPainter {
  const _CrystalCardGlassPainter({
    required this.radius,
    required this.isDark,
    required this.highlighted,
    required this.primary,
    this.tintColor,
  });

  final double radius;
  final bool isDark;
  final bool highlighted;
  final Color primary;
  final Color? tintColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    // 1. Translucent crystal glass vertical fill
    final topColor = highlighted
        ? primary.withValues(alpha: isDark ? 0.26 : 0.16)
        : (tintColor ??
            (isDark
                ? const Color(0xFF1A253B).withValues(alpha: 0.56)
                : Colors.white.withValues(alpha: 0.64)));
    final botColor = highlighted
        ? primary.withValues(alpha: isDark ? 0.12 : 0.07)
        : (tintColor?.withValues(alpha: 0.42) ??
            (isDark
                ? const Color(0xFF101828).withValues(alpha: 0.44)
                : const Color(0xFFF0F6FF).withValues(alpha: 0.46)));

    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [topColor, botColor],
        ).createShader(rect),
    );

    // 2. Subtle top specular glass sheen
    final sheenH = math.min(size.height * 0.36, 36.0);
    if (sheenH > 4) {
      final sheenRect = Rect.fromLTWH(1.5, 1.0, math.max(1.0, size.width - 3.0), sheenH);
      canvas.drawRRect(
        RRect.fromRectAndRadius(sheenRect, Radius.circular(math.max(4.0, radius - 1.5))),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: isDark ? 0.11 : 0.46),
              Colors.transparent,
            ],
          ).createShader(sheenRect),
      );
    }

    // 3. Crisp diagonal Fresnel specular rim border
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = highlighted ? 1.4 : 1.05
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: highlighted
            ? [
                primary.withValues(alpha: isDark ? 0.85 : 0.72),
                Colors.white.withValues(alpha: isDark ? 0.40 : 0.85),
                primary.withValues(alpha: isDark ? 0.65 : 0.52),
              ]
            : (isDark
                ? [
                    Colors.white.withValues(alpha: 0.30),
                    const Color(0xFF93C5FD).withValues(alpha: 0.10),
                    Colors.white.withValues(alpha: 0.18),
                  ]
                : [
                    Colors.white.withValues(alpha: 0.96),
                    const Color(0xFF60A5FA).withValues(alpha: 0.22),
                    Colors.white.withValues(alpha: 0.82),
                  ]),
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.55), rimPaint);
  }

  @override
  bool shouldRepaint(covariant _CrystalCardGlassPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.isDark != isDark ||
      oldDelegate.highlighted != highlighted ||
      oldDelegate.primary != primary ||
      oldDelegate.tintColor != tintColor;
}
