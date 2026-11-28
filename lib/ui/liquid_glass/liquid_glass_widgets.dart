import 'dart:ui';

import 'package:flutter/material.dart';

/// Clean, refined atmospheric canvas that gives Liquid Glass surfaces subtle pearlescent
/// sapphire/lavender depth without muddy colors. Falls back to crisp solid surface when disabled.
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
        // Crisp alabaster-porcelain (light) or neutral obsidian-slate (dark) base canvas
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [
                      Color(0xFF0A0E17),
                      Color(0xFF0E1422),
                      Color(0xFF0B0F1A),
                    ]
                  : const [
                      Color(0xFFF7F9FD),
                      Color(0xFFF1F5FC),
                      Color(0xFFF6F4FD),
                    ],
            ),
          ),
        ),
        // Subtle top-right sapphire mist aura
        Positioned(
          top: -110,
          right: -80,
          child: _AmbientOrb(
            size: 320,
            color: isDark
                ? const Color(0xFF2563EB).withValues(alpha: 0.20)
                : const Color(0xFF60A5FA).withValues(alpha: 0.18),
          ),
        ),
        // Delicate mid-left periwinkle-indigo aura
        Positioned(
          top: 240,
          left: -120,
          child: _AmbientOrb(
            size: 300,
            color: isDark
                ? const Color(0xFF4F46E5).withValues(alpha: 0.15)
                : const Color(0xFFA5B4FC).withValues(alpha: 0.16),
          ),
        ),
        // Soft bottom sky aura (gives the floating Liquid Glass Dock subtle refraction depth)
        Positioned(
          bottom: -95,
          right: -30,
          child: _AmbientOrb(
            size: 280,
            color: isDark
                ? const Color(0xFF3B82F6).withValues(alpha: 0.16)
                : const Color(0xFF93C5FD).withValues(alpha: 0.18),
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

/// Crisp frosted Liquid Glass card with clean porcelain/obsidian contrast and specular hairline rim.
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
        ? scheme.primary.withValues(alpha: isDark ? 0.22 : 0.11)
        : (tintColor ??
            (isDark
                ? const Color(0xFF1A2438).withValues(alpha: 0.72)
                : Colors.white.withValues(alpha: 0.84)));
    final baseFillBottom = highlighted
        ? scheme.primary.withValues(alpha: isDark ? 0.11 : 0.05)
        : (tintColor?.withValues(alpha: 0.6) ??
            (isDark
                ? const Color(0xFF111827).withValues(alpha: 0.62)
                : Colors.white.withValues(alpha: 0.66)));

    final borderColor = highlighted
        ? scheme.primary.withValues(alpha: isDark ? 0.70 : 0.55)
        : (isDark
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.white.withValues(alpha: 0.95));

    final content = Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [baseFillTop, baseFillBottom],
        ),
        border: Border.all(
          color: borderColor,
          width: highlighted ? 1.35 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.30)
                : const Color(0xFF1E3A8A).withValues(alpha: 0.05),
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
