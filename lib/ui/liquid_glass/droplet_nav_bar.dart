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
/// - Layer 1 (Dock Capsule): Real GLSL SDF bezel refraction + frost + RGB dispersion via `ImageFilter.shader`
/// - Layer 2 (Tab Bar): Icons & labels sitting directly beneath the crystal lens
/// - Layer 3 (Water-Droplet Lens): Real GLSL convex liquid lens via `ImageFilter.shader` that physically
///   magnifies, bends, ripples, and chromatically disperses the REAL icons and scrolling cards underneath
///   when resting, pressed down, or dragged smoothly across tabs with `SpringSimulation` physics!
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

  ui.FragmentProgram? _program;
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
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant DropletLiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && !_pointerActive) {
      _targetSlotPos = widget.selectedIndex.toDouble();
      _springTo(_targetSlotPos);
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

    // Tactile instant water-droplet swell & concentric GPU ripple on touch!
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

  ui.ImageFilter _buildDockFilter({
    required double dpr,
    required bool isDark,
    required double radiusDp,
  }) {
    final prog = _program;
    if (prog != null && ui.ImageFilter.isShaderFilterSupported) {
      final shader = prog.fragmentShader()
        ..setFloat(0, 1.0) // uSize.x (overridden by Impeller)
        ..setFloat(1, 1.0) // uSize.y (overridden by Impeller)
        ..setFloat(2, 0.0) // uMode = 0 (Liquid Glass Dock)
        ..setFloat(3, 0.0) // uPress
        ..setFloat(4, 0.0) // uStretch
        ..setFloat(5, isDark ? 1.0 : 0.0) // uIsDark
        ..setFloat(6, radiusDp * dpr); // uRadiusPx
      return ui.ImageFilter.shader(
        shader,
        filterQuality: FilterQuality.medium,
      );
    }
    return ui.ImageFilter.blur(sigmaX: 26, sigmaY: 26);
  }

  ui.ImageFilter _buildDropletLensFilter({
    required double dpr,
    required bool isDark,
    required double pressT,
    required double stretchT,
    required double radiusDp,
  }) {
    final prog = _program;
    if (prog != null && ui.ImageFilter.isShaderFilterSupported) {
      final shader = prog.fragmentShader()
        ..setFloat(0, 1.0) // uSize.x (overridden by Impeller)
        ..setFloat(1, 1.0) // uSize.y (overridden by Impeller)
        ..setFloat(2, 1.0) // uMode = 1 (Crystal Water-Droplet Optical Lens)
        ..setFloat(3, pressT) // uPress (magnification + live GPU ripple!)
        ..setFloat(4, stretchT) // uStretch (fluid drag distortion)
        ..setFloat(5, isDark ? 1.0 : 0.0) // uIsDark
        ..setFloat(6, radiusDp * dpr); // uRadiusPx
      return ui.ImageFilter.shader(
        shader,
        filterQuality: FilterQuality.medium,
      );
    }
    return ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dpr = MediaQuery.devicePixelRatioOf(context);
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

      // Compute real pixel dimensions of the water droplet (no bitmap scaling blur!)
      final baseDropW = slotWidth;
      const baseDropH = barHeight - baseVPad * 2;
      final extraW = baseDropW * (pressT * 0.14 + stretchT * 0.18);
      final extraH = baseDropH * (pressT * 0.22 - stretchT * 0.10);
      final dropW = (baseDropW + extraW).clamp(baseDropW * 0.92, baseDropW * 1.34);
      final dropH = (baseDropH + extraH).clamp(baseDropH * 0.84, baseDropH * 1.28);

      final clampedPos = pos.clamp(-0.14, (count - 1) + 0.14);
      final slotCenterX = hPadding + (clampedPos + 0.5) * slotWidth;
      final dropLeft = slotCenterX - (dropW / 2);
      final dropTop = (barHeight - dropH) / 2;
      final dropRadiusVal = dropH * 0.5;
      final dropRadius = BorderRadius.circular(dropRadiusVal);

      final hasRealShader =
          _program != null && ui.ImageFilter.isShaderFilterSupported;

      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _onPointerDown(e, hPadding, slotWidth),
        onPointerMove: (e) => _onPointerMove(e, hPadding, slotWidth),
        onPointerUp: _onPointerFinish,
        onPointerCancel: _onPointerFinish,
        child: SizedBox(
          width: dockTotalWidth,
          height: barHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 1. Floating Liquid Glass Dock Shell (real GPU SDF refraction when liquidGlass is on)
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
                                      .withValues(alpha: 0.12),
                              blurRadius: 28,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: dockRadius,
                          child: BackdropFilter(
                            filter: _buildDockFilter(
                              dpr: dpr,
                              isDark: isDark,
                              radiusDp: dockRadiusVal,
                            ),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: dockRadius,
                                color: hasRealShader
                                    ? Colors.transparent
                                    : (isDark
                                        ? const Color(0xFF131B2C)
                                            .withValues(alpha: 0.58)
                                        : Colors.white
                                            .withValues(alpha: 0.62)),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.16)
                                      : Colors.white.withValues(alpha: 0.88),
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

              // 2. Clean Solid Selection Pill (ONLY when liquidGlass == false)
              if (!widget.liquidGlass)
                Positioned(
                  left: dropLeft,
                  top: dropTop,
                  width: dropW,
                  height: dropH,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: dropRadius,
                        color: scheme.primary
                            .withValues(alpha: isDark ? 0.22 : 0.11),
                      ),
                    ),
                  ),
                ),

              // 3. Tab Icons & Labels (rendered underneath the crystal GPU lens in liquidGlass mode
              //    so the sliding liquid glass droplet PHYSICALLY refracts & magnifies them!)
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
                          hasGpuLens: widget.liquidGlass && hasRealShader,
                        ),
                      ),
                  ],
                ),
              ),

              // 4. CoolApk / iOS 26 GPU Crystal Water-Droplet Optical Lens OVERLAY!
              if (widget.liquidGlass)
                Positioned(
                  left: dropLeft,
                  top: dropTop,
                  width: dropW,
                  height: dropH,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: dropRadius,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDark
                                  ? (0.26 + pressT * 0.18)
                                  : (0.08 + pressT * 0.09),
                            ),
                            blurRadius: 12 + pressT * 10,
                            offset: Offset(0, 4 + pressT * 3),
                          ),
                          BoxShadow(
                            color: scheme.primary.withValues(
                              alpha: (isDark ? 0.16 : 0.12) + pressT * 0.20,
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
                                filter: _buildDropletLensFilter(
                                  dpr: dpr,
                                  isDark: isDark,
                                  pressT: pressT,
                                  stretchT: stretchT,
                                  radiusDp: dropRadiusVal,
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
                    ),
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

/// Fallback crystal water-drop painter used only when Impeller `ImageFilter.shader`
/// is unavailable (e.g. unit/widget test Skia host).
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
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(size.height * 0.5));

    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3 + pressProgress * 0.5
      ..shader = SweepGradient(
        center: Alignment.center,
        transform: GradientRotation(-math.pi / 2 + stretchAmount * 0.4),
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.80 : 0.96),
          primary.withValues(alpha: 0.45 + pressProgress * 0.25),
          Colors.white.withValues(alpha: isDark ? 0.30 : 0.65),
          tertiary.withValues(alpha: 0.40 + pressProgress * 0.25),
          Colors.white.withValues(alpha: isDark ? 0.80 : 0.96),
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
    required this.hasGpuLens,
  });

  final DropletNavDestination destination;
  final double proximity;
  final double pressProgress;
  final bool hasGpuLens;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = proximity > 0.5;
    final color = Color.lerp(
      scheme.onSurfaceVariant.withValues(alpha: 0.82),
      scheme.primary,
      proximity,
    )!;

    // When GPU lens is active, the shader itself already adds spherical magnification,
    // so we apply a subtle crisp companion lift for maximum tactile polish.
    final scale = hasGpuLens
        ? (1.0 + proximity * 0.05 + proximity * pressProgress * 0.04)
        : (1.0 + proximity * 0.10 + proximity * pressProgress * 0.10);
    final lift = -1.0 * proximity * (1.0 + pressProgress * 0.8);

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
