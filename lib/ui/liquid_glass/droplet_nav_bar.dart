import 'dart:math' as math;
import 'dart:ui' as ui;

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

/// Shared lazy loader for the GPU SDF Liquid Glass GLSL FragmentProgram.
class _LiquidGlassShaderCache {
  static ui.FragmentProgram? program;
  static Future<ui.FragmentProgram?>? _loading;

  static Future<ui.FragmentProgram?> load() {
    if (program != null) return Future.value(program);
    _loading ??= ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag')
        .then<ui.FragmentProgram?>((p) {
      program = p;
      return p;
    }).catchError((Object _) => null);
    return _loading!;
  }
}

/// Authentic CoolApk / iOS 26 GPU-Accelerated Liquid Glass Bottom Dock (`液体玻璃水滴底栏`):
/// - Layer 1 (Dock Capsule): Real screen-space GLSL SDF bezel refraction + frost + RGB dispersion
/// - Layer 2 (Crystal Water-Droplet Lens): Real screen-space GLSL convex liquid lens that physically
///   magnifies, bends, ripples, and disperses the scrolling content & glass dock beneath it!
/// - Layer 3 (Razor-Sharp Tab Icons & Labels): Always 100% crisp and legible with optical scale lift!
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
  final GlobalKey _dockKey = GlobalKey();
  late final AnimationController _posController;
  late final AnimationController _pressController;

  ui.FragmentProgram? _program;
  Offset? _dockGlobalOrigin;
  bool _pointerActive = false;
  int? _activePointerId;
  double _targetSlotPos = 0.0;
  double _slideVelocityNorm = 0.0;
  double _lastPointerDx = 0.0;

  static const _spring = SpringDescription(
    mass: 1.0,
    stiffness: 430.0,
    damping: 23.0,
  );

  @override
  void initState() {
    super.initState();
    _targetSlotPos = widget.selectedIndex.toDouble();
    _posController = AnimationController.unbounded(
      vsync: this,
      value: widget.selectedIndex.toDouble(),
    )..addListener(() {
        if (mounted) setState(() {});
      });

    _pressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
      reverseDuration: const Duration(milliseconds: 270),
    )..addListener(() {
        if (mounted) setState(() {});
      });

    if (ui.ImageFilter.isShaderFilterSupported) {
      _LiquidGlassShaderCache.load().then((p) {
        if (mounted && p != null) {
          setState(() => _program = p);
          _scheduleOriginMeasure();
        }
      });
    }
    _scheduleOriginMeasure();
  }

  void _scheduleOriginMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _dockKey.currentContext;
      if (ctx == null) return;
      final renderBox = ctx.findRenderObject() as RenderBox?;
      if (renderBox == null || !renderBox.hasSize) return;
      final origin = renderBox.localToGlobal(Offset.zero);
      if (_dockGlobalOrigin == null ||
          (_dockGlobalOrigin! - origin).distanceSquared > 0.25) {
        setState(() => _dockGlobalOrigin = origin);
      }
    });
  }

  @override
  void didUpdateWidget(covariant DropletLiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && !_pointerActive) {
      _targetSlotPos = widget.selectedIndex.toDouble();
      _springTo(_targetSlotPos);
    }
    _scheduleOriginMeasure();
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

    final distance = (targetPos - _posController.value).abs();
    setState(() {
      _slideVelocityNorm = (distance * 0.45).clamp(0.0, 0.85);
    });
    _springTo(
      targetPos,
      initialVelocity: (targetPos - _posController.value) * 4.2,
    );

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
    final velBoost = (dx.abs() / 11.0).clamp(0.0, 1.0);

    _posController.stop();
    _posController.value = nextPos;
    setState(() {
      _slideVelocityNorm = (_slideVelocityNorm * 0.58) + (velBoost * 0.42);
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

  ui.ImageFilter _buildGlassShaderFilter({
    required Rect rectPx,
    required double mode,
    required double pressT,
    required double stretchT,
    required bool isDark,
    required double radiusPx,
    required double fallbackBlur,
  }) {
    final prog = _program;
    if (prog != null && ui.ImageFilter.isShaderFilterSupported) {
      final shader = prog.fragmentShader()
        ..setFloat(0, 1.0) // uSize.x (auto-filled by Impeller)
        ..setFloat(1, 1.0) // uSize.y (auto-filled by Impeller)
        ..setFloat(2, rectPx.left) // uRect.x
        ..setFloat(3, rectPx.top) // uRect.y
        ..setFloat(4, rectPx.width) // uRect.z
        ..setFloat(5, rectPx.height) // uRect.w
        ..setFloat(6, mode) // uMode
        ..setFloat(7, pressT) // uPress
        ..setFloat(8, stretchT) // uStretch
        ..setFloat(9, isDark ? 1.0 : 0.0) // uIsDark
        ..setFloat(10, radiusPx); // uRadiusPx
      return ui.ImageFilter.shader(
        shader,
        filterQuality: FilterQuality.medium,
      );
    }
    return ui.ImageFilter.blur(sigmaX: fallbackBlur, sigmaY: fallbackBlur);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final screenSize = MediaQuery.sizeOf(context);
    final count = widget.destinations.length;
    final pos = _posController.value;
    final pressT = Curves.easeOutCubic.transform(_pressController.value);

    final springVelNorm = (_posController.velocity.abs() / 9.0).clamp(0.0, 1.0);
    final stretchT = _pointerActive
        ? (_slideVelocityNorm * 0.85).clamp(0.0, 1.0)
        : (springVelNorm * 0.55).clamp(0.0, 1.0);

    const barHeight = 64.0;
    const dockRadiusVal = 32.0;
    final dockRadius = BorderRadius.circular(dockRadiusVal);

    Widget buildDockContent(double maxWidth) {
      const hPadding = 6.0;
      const baseVPad = 5.0;
      final usableWidth = (maxWidth - hPadding * 2).clamp(180.0, 440.0);
      final dockTotalWidth = usableWidth + hPadding * 2;
      final slotWidth = usableWidth / count;

      // Exact water-droplet physical dimensions (native crisp pixel density, zero blur!)
      final baseDropW = slotWidth;
      const baseDropH = barHeight - baseVPad * 2;
      final extraW = baseDropW * (pressT * 0.14 + stretchT * 0.18);
      final extraH = baseDropH * (pressT * 0.24 - stretchT * 0.10);
      final dropW = (baseDropW + extraW).clamp(baseDropW * 0.92, baseDropW * 1.34);
      final dropH = (baseDropH + extraH).clamp(baseDropH * 0.84, baseDropH * 1.30);

      final clampedPos = pos.clamp(-0.14, (count - 1) + 0.14);
      final slotCenterX = hPadding + (clampedPos + 0.5) * slotWidth;
      final dropLeft = slotCenterX - (dropW / 2);
      final dropTop = (barHeight - dropH) / 2;
      final dropRadiusVal = dropH * 0.5;
      final dropRadius = BorderRadius.circular(dropRadiusVal);

      // Compute exact global screen origin in physical pixels for the GLSL SDF shader!
      final originDp = _dockGlobalOrigin ??
          Offset(
            (screenSize.width - dockTotalWidth) / 2,
            screenSize.height - barHeight - MediaQuery.paddingOf(context).bottom - 12,
          );
      final dockRectPx = Rect.fromLTWH(
        originDp.dx * dpr,
        originDp.dy * dpr,
        dockTotalWidth * dpr,
        barHeight * dpr,
      );
      final dropRectPx = Rect.fromLTWH(
        (originDp.dx + dropLeft) * dpr,
        (originDp.dy + dropTop) * dpr,
        dropW * dpr,
        dropH * dpr,
      );

      final hasRealShader = _program != null &&
          ui.ImageFilter.isShaderFilterSupported &&
          _dockGlobalOrigin != null;

      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _onPointerDown(e, hPadding, slotWidth),
        onPointerMove: (e) => _onPointerMove(e, hPadding, slotWidth),
        onPointerUp: _onPointerFinish,
        onPointerCancel: _onPointerFinish,
        child: SizedBox(
          key: _dockKey,
          width: dockTotalWidth,
          height: barHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // LAYER 1: Floating Liquid Glass Dock Shell (real GPU SDF curved refraction)
              Positioned.fill(
                child: widget.liquidGlass
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: dockRadius,
                          boxShadow: [
                            BoxShadow(
                              color: isDark
                                  ? Colors.black.withValues(alpha: 0.45)
                                  : const Color(0xFF1E3A8A)
                                      .withValues(alpha: 0.11),
                              blurRadius: 28,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: dockRadius,
                          child: BackdropFilter(
                            filter: hasRealShader
                                ? _buildGlassShaderFilter(
                                    rectPx: dockRectPx,
                                    mode: 0.0,
                                    pressT: 0.0,
                                    stretchT: 0.0,
                                    isDark: isDark,
                                    radiusPx: dockRadiusVal * dpr,
                                    fallbackBlur: 26,
                                  )
                                : ui.ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: dockRadius,
                                color: hasRealShader
                                    ? Colors.transparent
                                    : (isDark
                                        ? const Color(0xFF131B2C)
                                            .withValues(alpha: 0.56)
                                        : Colors.white
                                            .withValues(alpha: 0.66)),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.16)
                                      : Colors.white.withValues(alpha: 0.90),
                                  width: 0.9,
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: dockRadius,
                          color: isDark
                              ? const Color(0xFF161F30)
                              : Colors.white,
                          border: Border.all(
                            color: scheme.outlineVariant.withValues(alpha: 0.7),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black
                                  .withValues(alpha: isDark ? 0.35 : 0.08),
                              blurRadius: 18,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                      ),
              ),

              // LAYER 2: Crystal Water-Droplet Optical Lens (refracts & magnifies the scrolling
              //          content & glass dock beneath, while keeping icons razor-sharp on top!)
              Positioned(
                left: dropLeft,
                top: dropTop,
                width: dropW,
                height: dropH,
                child: IgnorePointer(
                  child: widget.liquidGlass
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: dropRadius,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: isDark
                                      ? (0.28 + pressT * 0.18)
                                      : (0.09 + pressT * 0.10),
                                ),
                                blurRadius: 12 + pressT * 10,
                                offset: Offset(0, 4 + pressT * 3),
                              ),
                              BoxShadow(
                                color: scheme.primary.withValues(
                                  alpha: (isDark ? 0.18 : 0.14) + pressT * 0.20,
                                ),
                                blurRadius: 14 + pressT * 10,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: dropRadius,
                            child: hasRealShader
                                ? BackdropFilter(
                                    filter: _buildGlassShaderFilter(
                                      rectPx: dropRectPx,
                                      mode: 1.0,
                                      pressT: pressT,
                                      stretchT: stretchT,
                                      isDark: isDark,
                                      radiusPx: dropRadiusVal * dpr,
                                      fallbackBlur: 6,
                                    ),
                                    child: const SizedBox.expand(),
                                  )
                                : CustomPaint(
                                    painter: _FallbackWaterDropPainter(
                                      pressProgress: pressT,
                                      stretchAmount: stretchT,
                                      isDark: isDark,
                                      primary: scheme.primary,
                                      tertiary: scheme.tertiary,
                                    ),
                                  ),
                          ),
                        )
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: dropRadius,
                            color: scheme.primary
                                .withValues(alpha: isDark ? 0.22 : 0.11),
                          ),
                        ),
                ),
              ),

              // LAYER 3: Razor-Sharp Tab Icons & Labels (always 100% legible, optically magnified
              //          as the crystal water droplet glides beneath them!)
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
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
        child: LayoutBuilder(
          builder: (context, constraints) => Center(
            heightFactor: 1,
            child: buildDockContent(constraints.maxWidth),
          ),
        ),
      ),
    );
  }
}

class _FallbackWaterDropPainter extends CustomPainter {
  const _FallbackWaterDropPainter({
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
    final rrect =
        RRect.fromRectAndRadius(rect, Radius.circular(size.height * 0.5));

    final fillPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0, -0.2),
        radius: 0.95,
        colors: [
          Colors.white.withValues(alpha: 0.02),
          primary.withValues(alpha: (isDark ? 0.14 : 0.09) + pressProgress * 0.08),
          Colors.white.withValues(alpha: isDark ? 0.20 : 0.36),
        ],
        stops: const [0.0, 0.72, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect, fillPaint);

    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3 + pressProgress * 0.5
      ..shader = SweepGradient(
        center: Alignment.center,
        transform: GradientRotation(-math.pi / 2 + stretchAmount * 0.4),
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.80 : 0.98),
          primary.withValues(alpha: 0.48 + pressProgress * 0.25),
          Colors.white.withValues(alpha: isDark ? 0.30 : 0.68),
          tertiary.withValues(alpha: 0.42 + pressProgress * 0.25),
          Colors.white.withValues(alpha: isDark ? 0.80 : 0.98),
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.7), borderPaint);
  }

  @override
  bool shouldRepaint(covariant _FallbackWaterDropPainter oldDelegate) =>
      oldDelegate.pressProgress != pressProgress ||
      oldDelegate.stretchAmount != stretchAmount ||
      oldDelegate.isDark != isDark;
}

class _DropletTabItem extends StatelessWidget {
  const _DropletTabItem({
    required this.destination,
    required this.proximity,
    required this.pressProgress,
  });

  final DropletNavDestination destination;
  final double proximity;
  final double pressProgress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = proximity > 0.5;
    final color = Color.lerp(
      scheme.onSurfaceVariant.withValues(alpha: 0.86),
      scheme.primary,
      proximity,
    )!;

    final scale =
        1.0 + (proximity * 0.10) + (proximity * pressProgress * 0.12);
    final lift = -1.2 * proximity * (1.0 + pressProgress * 0.9);

    return Center(
      child: Transform.translate(
        offset: Offset(0, lift),
        child: Transform.scale(
          scale: scale,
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
