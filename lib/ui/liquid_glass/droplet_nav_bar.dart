import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

class DropletNavDestination {
  const DropletNavDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// CoolApk / iOS 26 Liquid Glass Bottom Dock with a crystal-clear transparent
/// refractive water-droplet lens (`透明折射水滴透镜`) featuring:
/// - Instant tactile press-down water bead swell + ripple + convex icon magnification (`按下水滴鼓起与折射放大`)
/// - Velocity-coupled surface-tension teardrop stretch while sliding across tabs
/// - Underdamped `SpringSimulation` liquid bounce on release
class DropletLiquidGlassNavBar extends StatefulWidget {
  const DropletLiquidGlassNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.liquidGlass,
  });

  final List<DropletNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool liquidGlass;

  @override
  State<DropletLiquidGlassNavBar> createState() =>
      _DropletLiquidGlassNavBarState();
}

class _DropletLiquidGlassNavBarState extends State<DropletLiquidGlassNavBar>
    with TickerProviderStateMixin {
  late final AnimationController _posController;
  late final AnimationController _pressController;

  bool _pointerActive = false;
  int? _activePointerId;
  double _targetSlotPos = 0.0;
  double _slideVelocityNorm = 0.0;
  double _lastPointerDx = 0.0;

  static const _spring = SpringDescription(
    mass: 1.0,
    stiffness: 430.0,
    damping: 23.5,
  );

  @override
  void initState() {
    super.initState();
    _posController = AnimationController.unbounded(
      vsync: this,
      value: widget.selectedIndex.toDouble(),
    )..addListener(() {
        if (mounted) setState(() {});
      });

    _pressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 115),
      reverseDuration: const Duration(milliseconds: 280),
    )..addListener(() {
        if (mounted) setState(() {});
      });
  }

  @override
  void didUpdateWidget(covariant DropletLiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && !_pointerActive) {
      _springTo(widget.selectedIndex.toDouble());
    }
  }

  void _springTo(double target, {double initialVelocity = 0.0}) {
    final sim = SpringSimulation(
      _spring,
      _posController.value,
      target,
      initialVelocity,
    );
    _posController.animateWith(sim);
  }

  @override
  void dispose() {
    _posController.dispose();
    _pressController.dispose();
    super.dispose();
  }

  double _localXToSlotPos(
    double localX,
    double hPadding,
    double slotWidth,
    int count,
  ) {
    final raw = (localX - hPadding) / slotWidth - 0.5;
    return raw.clamp(0.0, (count - 1).toDouble());
  }

  void _onPointerDown(
    PointerDownEvent event,
    double hPadding,
    double slotWidth,
  ) {
    if (_activePointerId != null) return;
    final count = widget.destinations.length;
    if (count <= 0 || slotWidth <= 0) return;

    _activePointerId = event.pointer;
    _pointerActive = true;
    _lastPointerDx = event.localPosition.dx;

    // Immediately swell the crystal water droplet on finger touch!
    HapticFeedback.lightImpact();
    _pressController.forward();

    final targetPos = _localXToSlotPos(
      event.localPosition.dx,
      hPadding,
      slotWidth,
      count,
    );
    _targetSlotPos = targetPos;
    final tappedIdx = targetPos.round().clamp(0, count - 1);

    // Pull the swollen water droplet toward the pressed position with surface tension
    final distance = (targetPos - _posController.value).abs();
    setState(() {
      _slideVelocityNorm = (distance * 0.45).clamp(0.0, 0.85);
    });
    _springTo(targetPos, initialVelocity: (targetPos - _posController.value) * 4.0);

    if (tappedIdx != widget.selectedIndex) {
      widget.onSelected(tappedIdx);
    }
  }

  void _onPointerMove(
    PointerMoveEvent event,
    double hPadding,
    double slotWidth,
  ) {
    if (event.pointer != _activePointerId) return;
    final count = widget.destinations.length;
    if (count <= 1 || slotWidth <= 0) return;

    final dx = event.localPosition.dx - _lastPointerDx;
    _lastPointerDx = event.localPosition.dx;

    final nextPos = _localXToSlotPos(
      event.localPosition.dx,
      hPadding,
      slotWidth,
      count,
    );
    _targetSlotPos = nextPos;
    final nearest = nextPos.round().clamp(0, count - 1);
    final velBoost = (dx.abs() / 12.0).clamp(0.0, 1.0);

    _posController.stop();
    _posController.value = nextPos;
    setState(() {
      _slideVelocityNorm = (_slideVelocityNorm * 0.60) + (velBoost * 0.40);
    });

    if (nearest != widget.selectedIndex) {
      HapticFeedback.selectionClick();
      widget.onSelected(nearest);
    }
  }

  void _onPointerFinish(PointerEvent event) {
    if (event.pointer != _activePointerId) return;
    final count = widget.destinations.length;
    final snapIdx = _targetSlotPos.round().clamp(0, count - 1);

    _activePointerId = null;
    _pointerActive = false;
    _pressController.reverse();

    setState(() {
      _slideVelocityNorm = 0.0;
    });

    if (snapIdx != widget.selectedIndex) {
      HapticFeedback.selectionClick();
      widget.onSelected(snapIdx);
    }
    _springTo(snapIdx.toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final count = widget.destinations.length;
    final pos = _posController.value;
    final pressT = Curves.easeOutCubic.transform(_pressController.value);

    // Combine spring flight velocity + finger drag velocity + press-down water swell!
    final springVelNorm = (_posController.velocity.abs() / 9.0).clamp(0.0, 1.0);
    final horizontalStretch = _pointerActive
        ? (_slideVelocityNorm * 0.24)
        : (springVelNorm * 0.16);

    // Pressing down swells the droplet like a plump convex bead of water (`按下水滴膨胀`)
    final pressSwellX = pressT * 0.14;
    final pressSwellY = pressT * 0.17;
    final dropletScaleX = 1.0 + pressSwellX + horizontalStretch;
    final dropletScaleY =
        (1.0 + pressSwellY - (horizontalStretch * 0.42)).clamp(0.84, 1.24);

    final dockRadius = BorderRadius.circular(34);

    Widget buildInteractiveDock(double maxWidth) {
      const hPadding = 7.0;
      const vPadding = 5.0;
      const barHeight = 64.0;
      final usableWidth = (maxWidth - hPadding * 2).clamp(160.0, 440.0);
      final slotWidth = usableWidth / count;
      final clampedVisualPos = pos.clamp(-0.14, (count - 1) + 0.14);
      final dropletLeft = hPadding + (clampedVisualPos * slotWidth);

      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _onPointerDown(e, hPadding, slotWidth),
        onPointerMove: (e) => _onPointerMove(e, hPadding, slotWidth),
        onPointerUp: _onPointerFinish,
        onPointerCancel: _onPointerFinish,
        child: SizedBox(
          width: usableWidth + hPadding * 2,
          height: barHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 1. Background Tab Icons & Labels (rendered beneath the transparent water lens
              //    AND magnified optically as the water droplet passes over them!)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: hPadding),
                child: Row(
                  children: [
                    for (int i = 0; i < count; i++)
                      Expanded(
                        child: _DropletTabItem(
                          destination: widget.destinations[i],
                          proximity: (1.0 - (pos - i).abs()).clamp(0.0, 1.0),
                          pressProgress: pressT,
                          liquidGlass: widget.liquidGlass,
                        ),
                      ),
                  ],
                ),
              ),

              // 2. Crystal-Clear Transparent Refractive Water-Droplet Lens OVERLAY!
              //    Because real water is transparent, placing the crystal lens with zero center
              //    opacity + specular meniscus + cyan caustic rim OVER the active item creates
              //    authentic CoolApk / iOS 26 optical water refraction!
              Positioned(
                left: dropletLeft,
                top: vPadding,
                width: slotWidth,
                height: barHeight - vPadding * 2,
                child: IgnorePointer(
                  child: Transform.scale(
                    scaleX: dropletScaleX,
                    scaleY: dropletScaleY,
                    child: _CrystalWaterDropLens(
                      liquidGlass: widget.liquidGlass,
                      pressProgress: pressT,
                      stretchAmount: horizontalStretch,
                      isDark: isDark,
                      primary: scheme.primary,
                      tertiary: scheme.tertiary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final barDecoration = widget.liquidGlass
        ? BoxDecoration(
            borderRadius: dockRadius,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? [
                      const Color(0xFF162032).withValues(alpha: 0.56),
                      const Color(0xFF0B111E).withValues(alpha: 0.66),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.62),
                      const Color(0xFFEFF6FF).withValues(alpha: 0.48),
                    ],
            ),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.18)
                  : Colors.white.withValues(alpha: 0.85),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.48)
                    : const Color(0xFF0F172A).withValues(alpha: 0.12),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          )
        : BoxDecoration(
            borderRadius: dockRadius,
            color: isDark
                ? const Color(0xFF1A2230)
                : scheme.surfaceContainerHighest,
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.10),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          );

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (!widget.liquidGlass) {
              return Center(
                heightFactor: 1,
                child: Container(
                  decoration: barDecoration,
                  child: buildInteractiveDock(constraints.maxWidth),
                ),
              );
            }

            // Keep Stack clipBehavior: Clip.none OUTSIDE the BackdropFilter so the
            // swollen water droplet can bulge freely beyond the dock pill when pressed!
            return Center(
              heightFactor: 1,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: dockRadius,
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                        child: DecoratedBox(decoration: barDecoration),
                      ),
                    ),
                  ),
                  buildInteractiveDock(constraints.maxWidth),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Crystal-transparent water-droplet optical lens (`透明水滴光学透镜`):
/// Completely transparent center with curved top meniscus reflection, chromatic
/// dispersion fresnel edge, internal bottom caustic light arc, and press-down water ripple!
class _CrystalWaterDropLens extends StatelessWidget {
  const _CrystalWaterDropLens({
    required this.liquidGlass,
    required this.pressProgress,
    required this.stretchAmount,
    required this.isDark,
    required this.primary,
    required this.tertiary,
  });

  final bool liquidGlass;
  final double pressProgress;
  final double stretchAmount;
  final bool isDark;
  final Color primary;
  final Color tertiary;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(28);

    if (!liquidGlass) {
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          color: primary.withValues(alpha: isDark ? 0.22 : 0.14),
          border: Border.all(
            color: primary.withValues(alpha: 0.35 + pressProgress * 0.35),
            width: 1.1,
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          // Soft outer shadow cast by the elevated water bead
          BoxShadow(
            color: Colors.black.withValues(
              alpha: isDark
                  ? (0.28 + pressProgress * 0.16)
                  : (0.09 + pressProgress * 0.08),
            ),
            blurRadius: 12 + pressProgress * 8,
            offset: Offset(0, 4 + pressProgress * 3),
          ),
          // Focused cyan caustic glow beneath the water droplet
          BoxShadow(
            color: primary.withValues(
              alpha: (isDark ? 0.18 : 0.14) + pressProgress * 0.22,
            ),
            blurRadius: 14 + pressProgress * 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: CustomPaint(
        painter: _WaterDropOpticsPainter(
          pressProgress: pressProgress,
          stretchAmount: stretchAmount,
          isDark: isDark,
          primary: primary,
          tertiary: tertiary,
        ),
      ),
    );
  }
}

class _WaterDropOpticsPainter extends CustomPainter {
  const _WaterDropOpticsPainter({
    required this.pressProgress,
    required this.stretchAmount,
    required this.isDark,
    required this.primary,
    required this.tertiary,
  });

  final double pressProgress;
  final double stretchAmount;
  final bool isDark;
  final Color primary;
  final Color tertiary;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final radius = Radius.circular(size.height * 0.52);
    final rrect = RRect.fromRectAndRadius(rect, radius);

    canvas.save();
    canvas.clipRRect(rrect);

    // 1. Crystal-clear water interior with subtle peripheral fresnel refraction
    //    (center alpha = 0.00 -> pure transparent water!)
    final lensFill = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.0, -0.18),
        radius: 0.96,
        colors: [
          Colors.white.withValues(alpha: 0.0),
          Colors.white.withValues(alpha: 0.015 + pressProgress * 0.03),
          primary.withValues(
            alpha: (isDark ? 0.10 : 0.07) + pressProgress * 0.10,
          ),
          Colors.white.withValues(
            alpha: (isDark ? 0.22 : 0.34) + pressProgress * 0.18,
          ),
        ],
        stops: const [0.0, 0.58, 0.84, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect, lensFill);

    // 2. Press-down expanding water-ripple ring (`按下水波纹扩散`)
    if (pressProgress > 0.01) {
      final rippleRadius =
          (size.longestSide * 0.22) + (size.longestSide * 0.36 * pressProgress);
      final ripplePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 * (1.0 - pressProgress * 0.35)
        ..color = Colors.white.withValues(
          alpha: (isDark ? 0.38 : 0.55) * (1.0 - pressProgress * 0.45),
        );
      canvas.drawOval(
        Rect.fromCenter(
          center: rect.center,
          width: rippleRadius * 1.45,
          height: rippleRadius * 0.95,
        ),
        ripplePaint,
      );
    }

    // 3. Bottom internal caustic light arc (focused light passing through the convex water drop)
    final causticRect = Rect.fromLTWH(
      size.width * 0.12,
      size.height * 0.62,
      size.width * 0.76,
      size.height * 0.34,
    );
    final causticPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.0, 0.85),
        radius: 0.85,
        colors: [
          Color.lerp(primary, Colors.white, 0.55)!.withValues(
            alpha: (isDark ? 0.30 : 0.36) + pressProgress * 0.20,
          ),
          tertiary.withValues(alpha: 0.08 + pressProgress * 0.08),
          Colors.transparent,
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(causticRect);
    canvas.drawOval(causticRect, causticPaint);

    // 4. Top glossy curved water meniscus specular highlight (`水滴顶部高光弯月面`)
    final highlightWidth = size.width * (0.64 + pressProgress * 0.08);
    final highlightLeft = (size.width - highlightWidth) / 2;
    final highlightPath = Path()
      ..moveTo(highlightLeft, size.height * 0.19)
      ..quadraticBezierTo(
        size.width * 0.5,
        size.height * 0.04,
        highlightLeft + highlightWidth,
        size.height * 0.19,
      )
      ..quadraticBezierTo(
        size.width * 0.5,
        size.height * (0.13 + pressProgress * 0.03),
        highlightLeft,
        size.height * 0.19,
      )
      ..close();

    final specularPaint = Paint()
      ..shader = LinearGradient(
        colors: [
          Colors.white.withValues(alpha: 0.05),
          Colors.white.withValues(
            alpha: (isDark ? 0.78 : 0.95) + (pressProgress * 0.05),
          ),
          Colors.white.withValues(alpha: 0.05),
        ],
      ).createShader(
        Rect.fromLTWH(highlightLeft, 0, highlightWidth, size.height * 0.24),
      );
    canvas.drawPath(highlightPath, specularPaint);

    // Secondary micro-glint dot on top-left of the water drop (classic liquid bead reflection)
    final glintPaint = Paint()
      ..color = Colors.white.withValues(
        alpha: (isDark ? 0.58 : 0.82) + pressProgress * 0.15,
      );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * 0.24, size.height * 0.20),
        width: 5.5 + pressProgress * 1.5,
        height: 2.6 + pressProgress * 0.8,
      ),
      glintPaint,
    );

    canvas.restore();

    // 5. Chromatic refractive water-surface tension rim (iridescent glass/water edge)
    final borderRect = rect.deflate(0.7);
    final borderRRect = RRect.fromRectAndRadius(
      borderRect,
      Radius.circular((size.height - 1.4) * 0.52),
    );
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25 + pressProgress * 0.55
      ..shader = SweepGradient(
        center: Alignment.center,
        transform: GradientRotation(-math.pi / 2 + stretchAmount * 0.4),
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.82 : 0.98),
          primary.withValues(alpha: (isDark ? 0.58 : 0.48) + pressProgress * 0.25),
          Colors.white.withValues(alpha: isDark ? 0.32 : 0.68),
          tertiary.withValues(alpha: (isDark ? 0.52 : 0.42) + pressProgress * 0.25),
          Colors.white.withValues(alpha: isDark ? 0.82 : 0.98),
        ],
        stops: const [0.0, 0.25, 0.50, 0.75, 1.0],
      ).createShader(rect);
    canvas.drawRRect(borderRRect, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _WaterDropOpticsPainter oldDelegate) {
    return oldDelegate.pressProgress != pressProgress ||
        oldDelegate.stretchAmount != stretchAmount ||
        oldDelegate.isDark != isDark ||
        oldDelegate.primary != primary;
  }
}

class _DropletTabItem extends StatelessWidget {
  const _DropletTabItem({
    required this.destination,
    required this.proximity,
    required this.pressProgress,
    required this.liquidGlass,
  });

  final DropletNavDestination destination;
  final double proximity;
  final double pressProgress;
  final bool liquidGlass;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = proximity > 0.5;
    final color = Color.lerp(
      scheme.onSurfaceVariant.withValues(alpha: 0.76),
      scheme.primary,
      proximity,
    )!;

    // Convex water-lens magnification: icons underneath the droplet magnify optically,
    // and pressing down magnifies them even more (`凸透镜折射放大效果`)!
    final lensMagnification =
        1.0 + (proximity * 0.12) + (proximity * pressProgress * 0.12);
    final verticalLift = -1.5 * proximity - (1.5 * proximity * pressProgress);

    return Center(
      child: Transform.translate(
        offset: Offset(0, verticalLift),
        child: Transform.scale(
          scale: lensMagnification,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                active ? destination.selectedIcon : destination.icon,
                size: 22,
                color: color,
              ),
              const SizedBox(height: 2),
              Text(
                destination.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
