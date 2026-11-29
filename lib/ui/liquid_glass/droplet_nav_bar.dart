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

/// 1:1 Coolapk / Kyant0 AndroidLiquidGlass Floating Water-Droplet Navigation Bar:
///
/// - **At Rest**: Floating `64dp` Liquid Glass capsule with curved-rim Snell's Law background
///   refraction + frosted porcelain interior + calm subtle resting pill on the active tab.
/// - **On Press (`PointerDown`) & Slide (`PointerMove`)**:
///   1. Resting pill vanishes and inflates immediately into an `82dp × 106dp` protruding
///      crystal water-droplet convex lens that breaks `9dp` above & below the `64dp` dock
///      and overhangs smoothly at the left/right ends.
///   2. Live `BackdropFilter` 3D Snell's Law dome shader refracts the scrolling page content
///      behind the bar AND the dock's top/bottom borders with Cauchy RGB rainbow dispersion.
///   3. Pixel-exact dual-tone icon/label split: portions of icons/text OUTSIDE the droplet stay
///      normal size & dark/neutral, while portions INSIDE the droplet turn accent blue, magnify
///      `1.21x`, and bend optically along the curved droplet meniscus!
///   4. Touching DOWN anywhere immediately inflates & springs the water droplet to your finger;
///      dragging tracks 1:1 with volume-conserving liquid stretch & dock pull while keeping
///      the page above stationary until release.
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
  late final AnimationController _velController;
  late final AnimationController _pullController;
  late final Listenable _combinedAnim;

  ui.FragmentShader? _dockShader;
  ui.FragmentShader? _backdropLensShader;
  ui.FragmentShader? _iconLensShader;

  int? _activePointerId;
  bool _isTouching = false;
  bool _isDragging = false;
  bool _isTapGliding = false;
  double _pointerDownX = 0.0;
  double _lastPointerX = 0.0;
  double _maxPointerMove = 0.0;
  double _dragFingerPos = 0.0;
  int _lastHapticTab = 0;

  static const _dockHeight = 64.0;
  static const _verticalBleed = 14.0;
  static const _sideMargin = 14.0;
  static const _innerPad = 4.0;
  static const _touchSlop = 6.0;

  static const _pressInSpring = SpringDescription(
    mass: 1.0,
    stiffness: 640.0,
    damping: 36.0, // crisp inflate with lively feel
  );
  static const _pressOutSpring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 34.0,
  );
  static const _glideSpring = SpringDescription(
    mass: 1.0,
    stiffness: 520.0,
    damping: 36.5, // ~0.80 damping ratio
  );
  static const _pullBackSpring = SpringDescription(
    mass: 1.0,
    stiffness: 360.0,
    damping: 24.0,
  );

  @override
  void initState() {
    super.initState();
    final initial = widget.selectedIndex.toDouble();
    _dragFingerPos = initial;
    _lastHapticTab = widget.selectedIndex;

    _posController = AnimationController.unbounded(vsync: this, value: initial);
    _pressController =
        AnimationController.unbounded(vsync: this, value: 0.0);
    _velController = AnimationController.unbounded(vsync: this, value: 0.0);
    _pullController = AnimationController.unbounded(vsync: this, value: 0.0);

    _combinedAnim = Listenable.merge([
      _posController,
      _pressController,
      _velController,
      _pullController,
    ]);

    if (ui.ImageFilter.isShaderFilterSupported) {
      _LiquidGlassShaderCache.load().then((prog) {
        if (mounted && prog != null) {
          setState(() {
            _dockShader = prog.fragmentShader();
            _backdropLensShader = prog.fragmentShader();
            _iconLensShader = prog.fragmentShader();
          });
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant DropletLiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex &&
        !_isDragging &&
        !_isTouching) {
      _glideToTab(widget.selectedIndex);
    }
  }

  void _syncActiveLens() {
    final active = _isTouching || _isDragging || _isTapGliding;
    final target = active ? 1.0 : 0.0;
    if ((_pressController.value - target).abs() <= 0.004 &&
        !_pressController.isAnimating) {
      _pressController.value = target;
      return;
    }
    final sim = SpringSimulation(
      active ? _pressInSpring : _pressOutSpring,
      _pressController.value,
      target,
      0.0,
    );
    _pressController.animateWith(sim);
  }

  void _animateVelocityTo(double target) {
    final sim = SpringSimulation(
      const SpringDescription(mass: 1.0, stiffness: 320.0, damping: 18.0),
      _velController.value,
      target,
      0.0,
    );
    _velController.animateWith(sim);
  }

  void _glideToTab(int tabIndex, {bool keepPressed = false}) {
    final lastIdx = math.max(0, widget.destinations.length - 1);
    final target = tabIndex.toDouble().clamp(0.0, lastIdx.toDouble());
    final dist = (target - _posController.value).abs();

    if (dist <= 0.01) {
      _posController.value = target;
      if (!keepPressed) {
        _isTapGliding = false;
        _syncActiveLens();
      }
      return;
    }

    if (!keepPressed) {
      _isTapGliding = true;
    }
    _syncActiveLens();

    final dir = (target - _posController.value).clamp(-1.5, 1.5);
    _animateVelocityTo(dir * 0.72);

    final sim = SpringSimulation(_glideSpring, _posController.value, target, 0);
    _posController.animateWith(sim).whenComplete(() {
      if (!mounted) return;
      _animateVelocityTo(0.0);
      if (!_isTouching && !_isDragging) {
        _isTapGliding = false;
        _syncActiveLens();
      }
    });
  }

  @override
  void dispose() {
    _dockShader?.dispose();
    _backdropLensShader?.dispose();
    _iconLensShader?.dispose();
    _posController.dispose();
    _pressController.dispose();
    _velController.dispose();
    _pullController.dispose();
    super.dispose();
  }

  /// Converts localX (in outer full-width coordinates) to continuous tab position,
  /// including subtle rubber-band past 0..lastIdx just like Coolapk!
  double _xToContinuousPos(double localX, double tabWidth, int lastIdx) {
    final dockLocalX = localX - _sideMargin - _innerPad;
    final raw = dockLocalX / tabWidth - 0.5;
    if (raw < 0.0) {
      return -0.18 * (1.0 - math.exp(raw * 2.5));
    }
    if (raw > lastIdx) {
      final over = raw - lastIdx;
      return lastIdx + 0.18 * (1.0 - math.exp(-over * 2.5));
    }
    return raw;
  }

  int _xToTabIndex(double localX, double tabWidth, int lastIdx) {
    final dockLocalX = localX - _sideMargin - _innerPad;
    return (dockLocalX / tabWidth).floor().clamp(0, lastIdx);
  }

  void _onPointerDown(PointerDownEvent event, double tabWidth) {
    if (_activePointerId != null || widget.destinations.isEmpty) return;
    final count = widget.destinations.length;
    final lastIdx = math.max(0, count - 1);

    _activePointerId = event.pointer;
    _isTouching = true;
    _isDragging = false;
    _isTapGliding = false;
    _pointerDownX = event.localPosition.dx;
    _lastPointerX = _pointerDownX;
    _maxPointerMove = 0.0;

    final downTab = _xToTabIndex(_pointerDownX, tabWidth, lastIdx);
    _dragFingerPos = downTab.toDouble();
    _lastHapticTab = downTab;

    HapticFeedback.selectionClick();
    _syncActiveLens();

    // Coolapk exact behavior: touching DOWN on any tab immediately inflates AND
    // springs the crystal water-droplet right under your finger!
    if ((downTab - _posController.value).abs() > 0.02) {
      _glideToTab(downTab, keepPressed: true);
    }
  }

  void _onPointerMove(PointerMoveEvent event, double tabWidth) {
    if (event.pointer != _activePointerId || tabWidth <= 0) return;
    final count = widget.destinations.length;
    if (count <= 1) return;
    final lastIdx = count - 1;

    final curX = event.localPosition.dx;
    final totalMove = (curX - _pointerDownX).abs();
    if (totalMove > _maxPointerMove) _maxPointerMove = totalMove;

    if (!_isDragging && _maxPointerMove >= _touchSlop) {
      _isDragging = true;
      _isTapGliding = false;
      _posController.stop();
      _pullController.stop();
    }

    if (_isDragging) {
      final deltaX = curX - _lastPointerX;
      _lastPointerX = curX;
      final pos = _xToContinuousPos(curX, tabWidth, lastIdx);
      _dragFingerPos = pos;
      _posController.value = pos;
      _pullController.value = _pullController.value + deltaX;

      final rawVel = (deltaX / (tabWidth * 0.22)).clamp(-1.4, 1.4);
      _velController.value = (_velController.value * 0.58) + (rawVel * 0.42);

      final nearest = pos.round().clamp(0, lastIdx);
      if (nearest != _lastHapticTab) {
        _lastHapticTab = nearest;
        HapticFeedback.selectionClick();
      }
    } else {
      _lastPointerX = curX;
    }
  }

  void _onPointerFinish(PointerEvent event, double tabWidth) {
    if (event.pointer != _activePointerId) return;
    final count = widget.destinations.length;
    final lastIdx = math.max(0, count - 1);
    final wasDragging = _isDragging;

    _activePointerId = null;
    _isTouching = false;
    _isDragging = false;
    _animateVelocityTo(0.0);

    final targetTab = wasDragging
        ? _dragFingerPos.round().clamp(0, lastIdx)
        : _xToTabIndex(_pointerDownX, tabWidth, lastIdx);

    if (targetTab != widget.selectedIndex) {
      widget.onSelected(targetTab);
    }

    // If droplet is still gliding toward targetTab (e.g. fast tap), keep lens inflated
    // until it arrives; otherwise deflate smoothly right into targetTab!
    if ((_posController.value - targetTab).abs() > 0.12) {
      _glideToTab(targetTab, keepPressed: false);
    } else {
      _isTapGliding = false;
      _syncActiveLens();
      final sim = SpringSimulation(
        _glideSpring,
        _posController.value,
        targetTab.toDouble(),
        0.0,
      );
      _posController.animateWith(sim);
    }

    final pullSim = SpringSimulation(
      _pullBackSpring,
      _pullController.value,
      0.0,
      0.0,
    );
    _pullController.animateWith(pullSim);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.destinations.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? const Color(0xFF60A5FA) : scheme.primary;
    final inactiveColor = isDark
        ? const Color(0xFFE8EEF9)
        : const Color(0xFF111827);
    final count = widget.destinations.length;
    final lastIdx = math.max(0, count - 1);
    const totalHeight = _dockHeight + _verticalBleed * 2; // 92dp unclipped arena
    final dockRadius = BorderRadius.circular(32);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final outerWidth = constraints.maxWidth.clamp(248.0, 488.0);
            final dockWidth = math.max(180.0, outerWidth - _sideMargin * 2);
            final usableWidth = math.max(1.0, dockWidth - _innerPad * 2);
            final tabWidth = usableWidth / count;

            return Center(
              heightFactor: 1.0,
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (e) => _onPointerDown(e, tabWidth),
                onPointerMove: (e) => _onPointerMove(e, tabWidth),
                onPointerUp: (e) => _onPointerFinish(e, tabWidth),
                onPointerCancel: (e) => _onPointerFinish(e, tabWidth),
                child: SizedBox(
                  width: outerWidth,
                  height: totalHeight,
                  child: AnimatedBuilder(
                    animation: _combinedAnim,
                    builder: (context, _) {
                      final dropletPos = _isDragging
                          ? _dragFingerPos
                          : _posController.value
                              .clamp(-0.22, lastIdx.toDouble() + 0.22);
                      final rawPress = _pressController.value;
                      final pressClamped = rawPress.clamp(0.0, 1.0);
                      final pressOvershoot = rawPress.clamp(0.0, 1.08);
                      final smoothVel = _velController.value.clamp(-1.4, 1.4);

                      // Subtle Coolapk elastic dock pull & micro press scale
                      final pullFrac =
                          (_pullController.value / dockWidth).clamp(-1.0, 1.0);
                      final panelOffset = 4.5 *
                          pullFrac.sign *
                          Curves.easeOut.transform(pullFrac.abs());
                      final dockScale =
                          1.0 + (4.0 / dockWidth) * pressClamped;

                      // 1. Resting Pill vs. Protruding 82dp × 106dp Water-Droplet Geometry!
                      // At rest (press=0): 54dp tall, 0.94 * tabWidth inside the 64dp dock.
                      // Pressed/Sliding (press=1): 82dp tall (+9dp above & +9dp below dock!),
                      // ~1.30 * tabWidth wide, plus volume-conserving velocity stretch!
                      final restW = math.max(tabWidth * 0.94, 52.0);
                      const restH = 54.0;
                      final activeW = math.min(
                        math.max(tabWidth * 1.30, 98.0),
                        dockWidth * 0.44,
                      );
                      const activeH = 82.0;

                      final velStretch = (smoothVel * 0.15).clamp(-0.18, 0.18);
                      final curW = ui.lerpDouble(restW, activeW, pressOvershoot)! *
                          (1.0 + velStretch.abs() * 0.65);
                      final curH = ui.lerpDouble(restH, activeH, pressOvershoot)! *
                          (1.0 - velStretch.abs() * 0.22);

                      final dropHalfW =
                          math.min(curW * 0.5, outerWidth * 0.46);
                      final dropHalfH =
                          math.min(curH * 0.5, totalHeight * 0.47);

                      // Centered directly over the tab (allowed to overhang dock ends by ~8dp!)
                      final minCx = dropHalfW + 2.0;
                      final maxCx = math.max(minCx, outerWidth - dropHalfW - 2.0);
                      final dropCenterX = (_sideMargin +
                              _innerPad +
                              (dropletPos + 0.5) * tabWidth +
                              panelOffset)
                          .clamp(minCx, maxCx);
                      const dropCenterY = totalHeight * 0.5;

                      final dropletRect = Rect.fromCenter(
                        center: Offset(dropCenterX, dropCenterY),
                        width: dropHalfW * 2,
                        height: dropHalfH * 2,
                      );
                      final dropletRRect = RRect.fromRectAndRadius(
                        dropletRect,
                        Radius.circular(dropHalfH),
                      );

                      final shaderSupported = widget.liquidGlass &&
                          ui.ImageFilter.isShaderFilterSupported;
                      final dockShader = _dockShader;
                      final backdropShader = _backdropLensShader;
                      final iconShader = _iconLensShader;

                      final showActiveDroplet = pressClamped > 0.015;
                      final useGpuDroplet = showActiveDroplet &&
                          shaderSupported &&
                          backdropShader != null &&
                          iconShader != null;

                      if (shaderSupported && dockShader != null) {
                        dockShader
                          ..setFloat(0, 1.0)
                          ..setFloat(1, 1.0)
                          ..setFloat(2, 0.5)
                          ..setFloat(3, 0.5)
                          ..setFloat(4, 0.5)
                          ..setFloat(5, 0.5)
                          ..setFloat(6, 0.0)
                          ..setFloat(7, isDark ? 1.0 : 0.0)
                          ..setFloat(8, 0.0)
                          ..setFloat(9, 2.0); // Mode 2.0: 64dp Dock Curved Rim
                      }

                      if (useGpuDroplet) {
                        final cxNorm = dropCenterX / outerWidth;
                        const cyNorm = dropCenterY / totalHeight;
                        final hwNorm = dropHalfW / outerWidth;
                        final hhNorm = dropHalfH / totalHeight;

                        backdropShader
                          ..setFloat(0, 1.0)
                          ..setFloat(1, 1.0)
                          ..setFloat(2, cxNorm)
                          ..setFloat(3, cyNorm)
                          ..setFloat(4, hwNorm)
                          ..setFloat(5, hhNorm)
                          ..setFloat(6, pressClamped)
                          ..setFloat(7, isDark ? 1.0 : 0.0)
                          ..setFloat(8, smoothVel.clamp(-1.0, 1.0))
                          ..setFloat(9, 0.0); // Mode 0.0: Backdrop Snell's Lens

                        iconShader
                          ..setFloat(0, 1.0)
                          ..setFloat(1, 1.0)
                          ..setFloat(2, cxNorm)
                          ..setFloat(3, cyNorm)
                          ..setFloat(4, hwNorm)
                          ..setFloat(5, hhNorm)
                          ..setFloat(6, pressClamped)
                          ..setFloat(7, isDark ? 1.0 : 0.0)
                          ..setFloat(8, smoothVel.clamp(-1.0, 1.0))
                          ..setFloat(9, 1.0); // Mode 1.0: Accent Icon Lens
                      }

                      // Base Dock Icon Row:
                      // - At rest: selected tab is accentColor, others inactiveColor.
                      // - When active droplet is shown: ALL base icons are inactiveColor AND
                      //   clipped OUT under the droplet so zero dark ghost bleeds inside!
                      Widget baseIconRow = Padding(
                        padding:
                            const EdgeInsets.symmetric(horizontal: _innerPad),
                        child: Row(
                          children: [
                            for (int i = 0; i < count; i++)
                              Expanded(
                                child: _NavTabLabel(
                                  destination: widget.destinations[i],
                                  selected: !showActiveDroplet &&
                                      i == widget.selectedIndex,
                                  color: (!showActiveDroplet &&
                                          i == widget.selectedIndex)
                                      ? accentColor
                                      : inactiveColor,
                                ),
                              ),
                          ],
                        ),
                      );

                      if (showActiveDroplet) {
                        // Convert dropletRRect into dock-local coordinates for hole-punch clip
                        final dockLocalRRect = dropletRRect.shift(
                          Offset(
                            -(_sideMargin + panelOffset),
                            -_verticalBleed,
                          ),
                        );
                        baseIconRow = ClipPath(
                          clipper: _OutsideDropletHoleClipper(dockLocalRRect),
                          child: baseIconRow,
                        );
                      }

                      // Resting calm Coolapk grey pill (fades out rapidly as droplet inflates!)
                      final restPillOpacity =
                          (1.0 - pressClamped * 3.2).clamp(0.0, 1.0);
                      final restPillCenterX = _innerPad +
                          (dropletPos.clamp(0.0, lastIdx.toDouble()) + 0.5) *
                              tabWidth;

                      // Layer 1: Centered 64dp Floating Dock
                      final dockWidget = Positioned(
                        left: _sideMargin + panelOffset,
                        top: _verticalBleed,
                        width: dockWidth,
                        height: _dockHeight,
                        child: Transform.scale(
                          scale: dockScale,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: dockRadius,
                              // Outer-ONLY soft elevation halo (ZERO pixels inside glass!)
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: isDark ? 0.34 : 0.075,
                                  ),
                                  blurRadius: 18,
                                  spreadRadius: 0,
                                  blurStyle: BlurStyle.outer,
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: dockRadius,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (widget.liquidGlass) ...[
                                    BackdropFilter(
                                      filter: ui.ImageFilter.blur(
                                        sigmaX: 11,
                                        sigmaY: 11,
                                      ),
                                      child: const SizedBox.expand(),
                                    ),
                                    if (shaderSupported && dockShader != null)
                                      BackdropFilter(
                                        filter:
                                            ui.ImageFilter.shader(dockShader),
                                        child: const SizedBox.expand(),
                                      )
                                    else
                                      CustomPaint(
                                        painter: _FallbackDockGlassPainter(
                                          isDark: isDark,
                                        ),
                                      ),
                                  ] else
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: dockRadius,
                                        color: isDark
                                            ? const Color(0xFF151E2F)
                                            : Colors.white,
                                        border: Border.all(
                                          color: scheme.outlineVariant
                                              .withValues(alpha: 0.7),
                                        ),
                                      ),
                                    ),

                                  // Calm Coolapk resting pill (visible only when idle!)
                                  if (restPillOpacity > 0.01)
                                    IgnorePointer(
                                      child: CustomPaint(
                                        painter: _RestingCoolapkPillPainter(
                                          centerX: restPillCenterX,
                                          centerY: _dockHeight * 0.5,
                                          width: restW,
                                          height: restH,
                                          opacity: restPillOpacity,
                                          isDark: isDark,
                                          accentColor: accentColor,
                                          liquidGlass: widget.liquidGlass,
                                        ),
                                      ),
                                    ),

                                  baseIconRow,
                                ],
                              ),
                            ),
                          ),
                        ),
                      );

                      // Layer 2: Active Protruding 3D Water-Droplet Optical Lens (above & outside dock!)
                      Widget? activeDropletLayer;
                      if (showActiveDroplet) {
                        // Accent-colored icon row aligned 1:1 with dock inside the 92dp arena.
                        // _BoundsAnchorPainter forces Impeller's ImageFiltered texture to span
                        // the exact (0,0)..(outerWidth,totalHeight) coordinate space!
                        Widget accentOverlayRow = CustomPaint(
                          painter: const _BoundsAnchorPainter(),
                          child: SizedBox(
                            width: outerWidth,
                            height: totalHeight,
                            child: Stack(
                              children: [
                                Positioned(
                                  left: _sideMargin + panelOffset,
                                  top: _verticalBleed,
                                  width: dockWidth,
                                  height: _dockHeight,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: _innerPad,
                                    ),
                                    child: Row(
                                      children: [
                                        for (int i = 0; i < count; i++)
                                          Expanded(
                                            child: _NavTabLabel(
                                              destination:
                                                  widget.destinations[i],
                                              selected: true,
                                              color: accentColor,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );

                        if (useGpuDroplet) {
                          activeDropletLayer = IgnorePointer(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                // 2a. Outer-only 3D floating halo around protruding droplet
                                CustomPaint(
                                  painter: _DropletOuterHaloPainter(
                                    rrect: dropletRRect,
                                    press: pressClamped,
                                    isDark: isDark,
                                  ),
                                ),
                                // 2b. Live Snell's Law + Cauchy Dispersion Backdrop Refraction!
                                ClipRect(
                                  child: BackdropFilter(
                                    filter: ui.ImageFilter.shader(
                                      backdropShader,
                                    ),
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                                // 2c. Magnified (1.21x) & Meniscus-Bent Accent Icon+Label Row!
                                ImageFiltered(
                                  imageFilter: ui.ImageFilter.shader(
                                    iconShader,
                                    filterQuality: FilterQuality.medium,
                                  ),
                                  child: accentOverlayRow,
                                ),
                              ],
                            ),
                          );
                        } else {
                          // Clean fallback when liquidGlass is off or shaders unsupported
                          activeDropletLayer = IgnorePointer(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                CustomPaint(
                                  painter: _DropletFallbackPainter(
                                    rrect: dropletRRect,
                                    isDark: isDark,
                                    liquidGlass: widget.liquidGlass,
                                    accentColor: accentColor,
                                  ),
                                ),
                                ClipRRect(
                                  borderRadius:
                                      BorderRadius.circular(dropHalfH),
                                  clipper: _SingleRRectClipper(dropletRRect),
                                  child: Transform.scale(
                                    scale: 1.0 + 0.14 * pressClamped,
                                    origin: Offset(
                                      dropCenterX - outerWidth * 0.5,
                                      0,
                                    ),
                                    child: accentOverlayRow,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                      }

                      return Stack(
                        clipBehavior: Clip.none,
                        fit: StackFit.expand,
                        children: [
                          dockWidget,
                          if (activeDropletLayer != null) activeDropletLayer,
                        ],
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NavTabLabel extends StatelessWidget {
  const _NavTabLabel({
    required this.destination,
    required this.selected,
    required this.color,
  });

  final DropletNavDestination destination;
  final bool selected;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            selected ? destination.selectedIcon : destination.icon,
            size: 22,
            color: color,
          ),
          const SizedBox(height: 1.5),
          Text(
            destination.label,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.15,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Punches a droplet-shaped hole in the base inactive icon row so no dark icon ghost
/// shows behind the magnified accent icon inside the water droplet!
class _OutsideDropletHoleClipper extends CustomClipper<Path> {
  const _OutsideDropletHoleClipper(this.holeRRect);

  final RRect holeRRect;

  @override
  Path getClip(Size size) {
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(holeRRect);
  }

  @override
  bool shouldReclip(covariant _OutsideDropletHoleClipper oldClipper) =>
      oldClipper.holeRRect != holeRRect;
}

class _SingleRRectClipper extends CustomClipper<RRect> {
  const _SingleRRectClipper(this.target);

  final RRect target;

  @override
  RRect getClip(Size size) => target;

  @override
  bool shouldReclip(covariant _SingleRRectClipper oldClipper) =>
      oldClipper.target != target;
}

/// Calm, clean Coolapk resting pill at rest (`#E6EAE8` subtle mist grey in Light mode).
class _RestingCoolapkPillPainter extends CustomPainter {
  const _RestingCoolapkPillPainter({
    required this.centerX,
    required this.centerY,
    required this.width,
    required this.height,
    required this.opacity,
    required this.isDark,
    required this.accentColor,
    required this.liquidGlass,
  });

  final double centerX;
  final double centerY;
  final double width;
  final double height;
  final double opacity;
  final bool isDark;
  final Color accentColor;
  final bool liquidGlass;

  @override
  void paint(Canvas canvas, Size size) {
    if (width <= 1 || height <= 1 || opacity <= 0.005) return;
    final rect = Rect.fromCenter(
      center: Offset(centerX, centerY),
      width: width,
      height: height,
    );
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(height * 0.5));

    final Color fill = !liquidGlass
        ? accentColor.withValues(alpha: (isDark ? 0.22 : 0.12) * opacity)
        : (isDark
            ? Colors.white.withValues(alpha: 0.12 * opacity)
            : const Color(0xFF0F172A).withValues(alpha: 0.068 * opacity));

    canvas.drawRRect(rrect, Paint()..color = fill);
  }

  @override
  bool shouldRepaint(covariant _RestingCoolapkPillPainter oldDelegate) =>
      oldDelegate.centerX != centerX ||
      oldDelegate.opacity != opacity ||
      oldDelegate.isDark != isDark ||
      oldDelegate.liquidGlass != liquidGlass;
}

/// Paints strictly an OUTER-ONLY floating shadow halo around the protruding water droplet
/// (`BlurStyle.outer` leaves interior alpha = 0.0, so zero greyness bleeds inside!).
class _DropletOuterHaloPainter extends CustomPainter {
  const _DropletOuterHaloPainter({
    required this.rrect,
    required this.press,
    required this.isDark,
  });

  final RRect rrect;
  final double press;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (press <= 0.01) return;
    final paint = Paint()
      ..color = Colors.black.withValues(
        alpha: (isDark ? 0.34 : 0.085) * press,
      )
      ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 11);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _DropletOuterHaloPainter oldDelegate) =>
      oldDelegate.rrect != rrect ||
      oldDelegate.press != press ||
      oldDelegate.isDark != isDark;
}

class _FallbackDockGlassPainter extends CustomPainter {
  const _FallbackDockGlassPainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(32));
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = isDark
            ? const Color(0xFF121A2B).withValues(alpha: 0.56)
            : Colors.white.withValues(alpha: 0.66),
    );
    canvas.drawRRect(
      rrect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = Colors.white.withValues(alpha: isDark ? 0.28 : 0.88),
    );
  }

  @override
  bool shouldRepaint(covariant _FallbackDockGlassPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

class _DropletFallbackPainter extends CustomPainter {
  const _DropletFallbackPainter({
    required this.rrect,
    required this.isDark,
    required this.liquidGlass,
    required this.accentColor,
  });

  final RRect rrect;
  final bool isDark;
  final bool liquidGlass;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (!liquidGlass) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = isDark ? const Color(0xFF1E293B) : Colors.white,
      );
      canvas.drawRRect(
        rrect.deflate(0.6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = accentColor.withValues(alpha: 0.5),
      );
      return;
    }
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = isDark
            ? Colors.white.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.82),
    );
    canvas.drawRRect(
      rrect.deflate(0.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: isDark ? 0.5 : 0.95),
    );
  }

  @override
  bool shouldRepaint(covariant _DropletFallbackPainter oldDelegate) =>
      oldDelegate.rrect != rrect ||
      oldDelegate.isDark != isDark ||
      oldDelegate.liquidGlass != liquidGlass;
}

/// Anchors the offscreen DisplayList bounds of `ImageFiltered` to `(0,0)..(width,height)`
/// so Impeller never shrinks `uSize` to the tight bounding box of the centered icons.
class _BoundsAnchorPainter extends CustomPainter {
  const _BoundsAnchorPainter();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = Paint()..color = const Color(0x01FFFFFF);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 1, 1), p);
    canvas.drawRect(
      Rect.fromLTWH(size.width - 1, size.height - 1, 1, 1),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _BoundsAnchorPainter oldDelegate) => false;
}
