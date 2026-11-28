import 'dart:ui';

import 'package:flutter/material.dart';

/// Atmospheric translucent mesh backdrop that gives Liquid Glass surfaces rich depth to refract.
/// When [enabled] is false, renders a crisp Material 3 solid background with zero blur cost.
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
    return Stack(
      fit: StackFit.expand,
      children: [
        // Base atmospheric gradient
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [
                      Color(0xFF060B18),
                      Color(0xFF0A1428),
                      Color(0xFF081020),
                    ]
                  : const [
                      Color(0xFFEAF3FF),
                      Color(0xFFF3F6FD),
                      Color(0xFFE9F8F5),
                    ],
            ),
          ),
        ),
        // Top-right cyan/sky ambient orb
        Positioned(
          top: -90,
          right: -70,
          child: _AmbientOrb(
            size: 290,
            color: isDark
                ? const Color(0xFF06B6D4).withValues(alpha: 0.24)
                : const Color(0xFF38BDF8).withValues(alpha: 0.26),
          ),
        ),
        // Mid-left indigo/violet ambient orb
        Positioned(
          top: 210,
          left: -100,
          child: _AmbientOrb(
            size: 280,
            color: isDark
                ? const Color(0xFF6366F1).withValues(alpha: 0.22)
                : const Color(0xFFA78BFA).withValues(alpha: 0.22),
          ),
        ),
        // Bottom-right emerald/teal ambient orb (refracts cleanly behind the floating droplet dock!)
        Positioned(
          bottom: -80,
          right: -40,
          child: _AmbientOrb(
            size: 260,
            color: isDark
                ? const Color(0xFF14B8A6).withValues(alpha: 0.20)
                : const Color(0xFF34D399).withValues(alpha: 0.22),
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
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withValues(alpha: 0.0)],
          ),
        ),
      ),
    );
  }
}

/// Frosted Liquid Glass surface with Gaussian blur, multi-stop luminance tint, and specular rim.
/// Automatically falls back to a clean modern Material 3 card when [liquidGlass] is false.
class LiquidGlassCard extends StatelessWidget {
  const LiquidGlassCard({
    super.key,
    required this.liquidGlass,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.margin,
    this.blurSigma = 20,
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
      final card = Container(
        margin: margin,
        decoration: BoxDecoration(
          color: highlighted
              ? scheme.primaryContainer.withValues(alpha: 0.35)
              : (tintColor ?? Theme.of(context).cardTheme.color ?? scheme.surface),
          borderRadius: radius,
          border: Border.all(
            color: highlighted
                ? scheme.primary.withValues(alpha: 0.85)
                : scheme.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.6),
            width: highlighted ? 1.5 : 1,
          ),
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
      return card;
    }

    final baseFillTop = highlighted
        ? scheme.primary.withValues(alpha: isDark ? 0.24 : 0.16)
        : (tintColor ??
            (isDark
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.white.withValues(alpha: 0.68)));
    final baseFillBottom = highlighted
        ? scheme.primary.withValues(alpha: isDark ? 0.12 : 0.08)
        : (tintColor?.withValues(alpha: 0.5) ??
            (isDark
                ? Colors.white.withValues(alpha: 0.04)
                : Colors.white.withValues(alpha: 0.42)));

    final borderColor = highlighted
        ? scheme.primary.withValues(alpha: isDark ? 0.72 : 0.65)
        : (isDark
            ? Colors.white.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.85));

    Widget content = Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [baseFillTop, baseFillBottom],
        ),
        border: Border.all(
          color: borderColor,
          width: highlighted ? 1.4 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.28)
                : const Color(0xFF0F172A).withValues(alpha: 0.06),
            blurRadius: 20,
            offset: const Offset(0, 8),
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

    return Container(
      margin: margin,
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
