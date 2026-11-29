import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class _LiquidMeshShaderCache {
  static ui.FragmentProgram? program;
  static Future<ui.FragmentProgram?>? _loading;

  static Future<ui.FragmentProgram?> load() {
    if (program != null) return Future.value(program);
    _loading ??= ui.FragmentProgram.fromAsset('shaders/liquid_mesh.frag')
        .then<ui.FragmentProgram?>((p) {
      program = p;
      return p;
    }).catchError((Object _) => null);
    return _loading!;
  }
}

/// Airy, luminous mesh backdrop ported 1:1 from `扫书` (`LiquidMeshBackdrop` in `LiquidGlass.kt` + `Theme.kt`).
/// Rendered via a TPDF-dithered GPU `FragmentShader` inside a `RepaintBoundary` so there are:
/// - ZERO 8-bit concentric color-banding rings on Windows & Android monitors,
/// - ZERO muddy grey DWM washout on Windows,
/// - ZERO per-frame repaint cost while scrolling at 120Hz.
class LiquidGlassBackdrop extends StatefulWidget {
  const LiquidGlassBackdrop({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  State<LiquidGlassBackdrop> createState() => _LiquidGlassBackdropState();
}

class _LiquidGlassBackdropState extends State<LiquidGlassBackdrop> {
  ui.FragmentShader? _meshShader;

  @override
  void initState() {
    super.initState();
    _LiquidMeshShaderCache.load().then((prog) {
      if (mounted && prog != null) {
        setState(() {
          _meshShader = prog.fragmentShader();
        });
      }
    });
  }

  @override
  void dispose() {
    _meshShader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: widget.child,
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: _SaoshuLiquidMeshPainter(
              isDark: isDark,
              primary: scheme.primary,
              tertiary: scheme.tertiary,
              meshShader: _meshShader,
            ),
            child: const SizedBox.expand(),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _SaoshuLiquidMeshPainter extends CustomPainter {
  const _SaoshuLiquidMeshPainter({
    required this.isDark,
    required this.primary,
    required this.tertiary,
    required this.meshShader,
  });

  final bool isDark;
  final Color primary;
  final Color tertiary;
  final ui.FragmentShader? meshShader;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shader = meshShader;
    if (shader != null) {
      shader
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, isDark ? 1.0 : 0.0);
      canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
      return;
    }

    final w = size.width;
    final h = size.height;
    final maxSide = math.max(w, h);

    // Clean airy glacier-porcelain (Light #EEF3FC) or deep sapphire-obsidian (Dark #080D1A) from 扫书 Theme.kt
    final baseColor =
        isDark ? const Color(0xFF080D1A) : const Color(0xFFEEF3FC);
    canvas.drawRect(Offset.zero & size, Paint()..color = baseColor);

    void drawOrb({
      required Offset center,
      required double radius,
      required Color innerColor,
      required Color midColor,
    }) {
      final rect = Rect.fromCircle(center: center, radius: radius);
      final paint = Paint()
        ..isAntiAlias = true
        ..shader = RadialGradient(
          colors: [
            innerColor,
            midColor,
            midColor.withValues(alpha: (midColor.a * 0.30).clamp(0.0, 1.0)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.36, 0.72, 1.0],
        ).createShader(rect);
      canvas.drawCircle(center, radius, paint);
    }

    if (isDark) {
      // 1. Deep sapphire top-left luminous orb
      drawOrb(
        center: Offset(w * 0.15, h * 0.12),
        radius: maxSide * 0.76,
        innerColor: primary.withValues(alpha: 0.28),
        midColor: const Color(0xFF1A3A8F).withValues(alpha: 0.14),
      );
      // 2. Soft cyan-teal mid-right glow
      drawOrb(
        center: Offset(w * 0.88, h * 0.42),
        radius: maxSide * 0.68,
        innerColor: const Color(0xFF00C2FF).withValues(alpha: 0.18),
        midColor: const Color(0xFF0D4E7A).withValues(alpha: 0.08),
      );
      // 3. Warm amethyst lower-left orb
      drawOrb(
        center: Offset(w * 0.22, h * 0.84),
        radius: maxSide * 0.72,
        innerColor: const Color(0xFF8B5CF6).withValues(alpha: 0.20),
        midColor: tertiary.withValues(alpha: 0.08),
      );
    } else {
      // 1. Airy glacier-blue top-left orb (扫书 exact palette)
      drawOrb(
        center: Offset(w * 0.12, h * 0.08),
        radius: maxSide * 0.80,
        innerColor: const Color(0xFF2F6BFF).withValues(alpha: 0.22),
        midColor: const Color(0xFF93C5FD).withValues(alpha: 0.14),
      );
      // 2. Iridescent aqua-lavender mid-right orb
      drawOrb(
        center: Offset(w * 0.90, h * 0.40),
        radius: maxSide * 0.72,
        innerColor: const Color(0xFF38BDF8).withValues(alpha: 0.18),
        midColor: const Color(0xFFC4B5FD).withValues(alpha: 0.14),
      );
      // 3. Soft rose-pearl bottom-left orb
      drawOrb(
        center: Offset(w * 0.18, h * 0.86),
        radius: maxSide * 0.76,
        innerColor: const Color(0xFFFDA4AF).withValues(alpha: 0.18),
        midColor: const Color(0xFFA5B4FC).withValues(alpha: 0.12),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SaoshuLiquidMeshPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.primary != primary ||
      oldDelegate.tertiary != tertiary ||
      oldDelegate.meshShader != meshShader;
}

/// Pure, airy, shadow-free translucent Liquid Glass card modeled after `扫书` (`LiquidGlassCard`):
/// - ZERO `BoxShadow` behind the translucent body (eliminates all muddy dark grey shadow bleed!).
/// - ZERO inner plastic gloss bar.
/// - Clean translucent vertical crystal gradient + `1.1dp` `liquidSpecularBorderBrush` rim so the
///   glacier-blue / aqua-lavender / rose-pearl backdrop shines cleanly through every card!
class LiquidGlassCard extends StatelessWidget {
  const LiquidGlassCard({
    super.key,
    required this.liquidGlass,
    required this.child,
    this.borderRadius = 22,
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
      painter: _SaoshuGlassCardPainter(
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
              filter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
              child: glassSurface,
            ),
          )
        : ClipRRect(
            borderRadius: radius,
            child: glassSurface,
          );

    if (margin == null) return cardBody;
    return Padding(padding: margin!, child: cardBody);
  }
}

class _SaoshuGlassCardPainter extends CustomPainter {
  const _SaoshuGlassCardPainter({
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

    // 1. Pure crystal-translucent vertical fill (modeled on 扫书: luminous sky-white top, airy see-through bottom, ZERO dark mud!)
    final Color topColor;
    final Color botColor;
    if (highlighted) {
      topColor = isDark
          ? primary.withValues(alpha: 0.22)
          : const Color(0xFFF2F7FF).withValues(alpha: 0.64);
      botColor = isDark
          ? primary.withValues(alpha: 0.06)
          : primary.withValues(alpha: 0.11);
    } else if (tintColor != null) {
      topColor = isDark
          ? tintColor!.withValues(alpha: 0.22)
          : Colors.white.withValues(alpha: 0.58);
      botColor = isDark
          ? tintColor!.withValues(alpha: 0.07)
          : tintColor!.withValues(alpha: 0.14);
    } else if (isDark) {
      topColor = Colors.white.withValues(alpha: 0.12);
      botColor = Colors.white.withValues(alpha: 0.04);
    } else {
      topColor = Colors.white.withValues(alpha: 0.58);
      botColor = Colors.white.withValues(alpha: 0.30);
    }

    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [topColor, botColor],
        ).createShader(rect),
    );

    // 2. Crisp 1.1dp `liquidSpecularBorderBrush` from 扫书
    final List<Color> borderColors;
    if (highlighted) {
      borderColors = [
        Colors.white.withValues(alpha: isDark ? 0.62 : 0.92),
        primary.withValues(alpha: 0.48),
        Colors.white.withValues(alpha: isDark ? 0.24 : 0.52),
      ];
    } else if (isDark) {
      borderColors = [
        Colors.white.withValues(alpha: 0.36),
        Colors.white.withValues(alpha: 0.08),
        const Color(0xFF7DD3FC).withValues(alpha: 0.20),
      ];
    } else {
      borderColors = [
        Colors.white.withValues(alpha: 0.95),
        Colors.white.withValues(alpha: 0.42),
        const Color(0xFF60A5FA).withValues(alpha: 0.26),
      ];
    }

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = highlighted ? 1.3 : 1.1
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: borderColors,
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.55), rimPaint);
  }

  @override
  bool shouldRepaint(covariant _SaoshuGlassCardPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.isDark != isDark ||
      oldDelegate.highlighted != highlighted ||
      oldDelegate.primary != primary ||
      oldDelegate.tintColor != tintColor;
}
