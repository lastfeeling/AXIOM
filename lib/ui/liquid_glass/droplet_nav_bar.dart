import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../models/app_settings.dart';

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

/// FlClash / iOS-27 optical Liquid Glass Floating & Docked Navigation Bar.
///
/// Combines FlClash's real 2-mode GPU Liquid Glass architecture with crisp
/// zero-lag tactile physics:
/// 1. **Dock Pill Glass (`uMode = 0.0`)**: Frosted haze (`sigma 13.5`) + inward
///    circular-bevel refraction + saturation boost + curved top/bottom rim +
///    `0.67dp` outer hairline + (in `ultra` tier) 5-point adaptive luma contrast
///    so icons stay sharp over any scrolled card, plus outside-only iOS ambient shadow.
/// 2. **Raised Optical Lens (`uMode = 1.0`)**: On press/drag, lifts `+4.0dp`
///    above/below the 62dp dock with outward `-4.3dp` refraction, `1.12x`
///    magnification, and (in `ultra` tier) prismatic R/B dispersion along the meniscus.
/// 3. **3-Tier Quality & Floating/Docked Toggle**:
///    - `LiquidGlassMode.none`: solid FlClash floating pill with zero shader cost.
///    - `LiquidGlassMode.standard`: bevel refraction + frosted glass, no dispersion.
///    - `LiquidGlassMode.ultra`: full dispersion + 5-point adaptive luma contrast.
///    - `floating == false`: edge-to-edge docked navigation bar.
class DropletLiquidGlassNavBar extends StatefulWidget {
  const DropletLiquidGlassNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.glassMode = LiquidGlassMode.ultra,
    this.floating = true,
    this.liquidGlass,
  });

  final List<DropletNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final LiquidGlassMode glassMode;
  final bool floating;

  /// Legacy convenience override kept for backward compatibility.
  final bool? liquidGlass;

  LiquidGlassMode get effectiveGlassMode {
    if (liquidGlass != null) {
      return liquidGlass!
          ? (glassMode == LiquidGlassMode.none
              ? LiquidGlassMode.ultra
              : glassMode)
          : LiquidGlassMode.none;
    }
    return glassMode;
  }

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

  ui.FragmentShader? _dockGlassShader;
  ui.FragmentShader? _lensGlassShader;

  int? _activePointerId;
  bool _isTouching = false;
  bool _isDragging = false;
  int _lastEmittedIndex = 0;
  int? _glideTargetTab;
  double _pointerDownX = 0.0;
  double _lastPointerX = 0.0;
  double _maxPointerMove = 0.0;
  double _dragFingerPos = 0.0;
  int _lastHapticTab = 0;
  int _deflateGeneration = 0;
  Timer? _microPopTimer;

  // Calibrated iOS-27 / FlClash floating dock geometry:
  // 62dp pill dock, 52dp resting platter, ~96dp x 70dp active raised lens (+4.0dp bleed)
  static const _dockHeight = 62.0;
  static const _verticalBleed = 10.0;
  static const _sideMargin = 16.0;
  static const _innerPad = 4.0;
  static const _touchSlop = 6.0;

  static const _glideTolerance = Tolerance(distance: 0.008, velocity: 0.04);
  static const _pullBackSpring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 32.0,
  );

  @override
  void initState() {
    super.initState();
    final initial = widget.selectedIndex.toDouble();
    _lastEmittedIndex = widget.selectedIndex;
    _dragFingerPos = initial;
    _lastHapticTab = widget.selectedIndex;

    _posController = AnimationController.unbounded(vsync: this, value: initial);
    _pressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 75),
      reverseDuration: const Duration(milliseconds: 95),
      value: 0.0,
    );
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
            _dockGlassShader = prog.fragmentShader();
            _lensGlassShader = prog.fragmentShader();
          });
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant DropletLiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex != _lastEmittedIndex) {
      _lastEmittedIndex = widget.selectedIndex;
      if (!_isDragging && !_isTouching) {
        _glideToTab(widget.selectedIndex, releaseAfterTap: true);
      }
    }
  }

  void _inflateLens() {
    _deflateGeneration++;
    _microPopTimer?.cancel();
    _microPopTimer = null;
    if (_pressController.status != AnimationStatus.forward &&
        _pressController.value < 1.0) {
      _pressController.animateTo(
        1.0,
        duration: const Duration(milliseconds: 75),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _deflateLens({bool allowBriefPop = false}) {
    final gen = ++_deflateGeneration;
    _microPopTimer?.cancel();
    _microPopTimer = null;

    if (_pressController.value <= 0.001 && !_pressController.isAnimating) {
      return;
    }

    void runReverse() {
      if (!mounted || gen != _deflateGeneration) return;
      if (_isTouching || _isDragging) return;
      _pressController.animateBack(
        0.0,
        duration: const Duration(milliseconds: 95),
        curve: Curves.easeInOutCubic,
      );
    }

    if (allowBriefPop && _pressController.value < 0.62) {
      _microPopTimer = Timer(const Duration(milliseconds: 25), runReverse);
    } else {
      runReverse();
    }
  }

  void _animateVelocityTo(double target) {
    final sim = SpringSimulation(
      const SpringDescription(mass: 1.0, stiffness: 460.0, damping: 34.0),
      _velController.value,
      target,
      0.0,
      tolerance: _glideTolerance,
    );
    _velController.animateWith(sim);
  }

  void _glideToTab(
    int tabIndex, {
    required bool releaseAfterTap,
  }) {
    final lastIdx = math.max(0, widget.destinations.length - 1);
    final clampedTab = tabIndex.clamp(0, lastIdx);
    final target = clampedTab.toDouble();
    final dist = (target - _posController.value).abs();

    if (dist <= 0.015) {
      _glideTargetTab = null;
      _posController.value = target;
      if (releaseAfterTap) {
        _deflateLens(allowBriefPop: false);
      }
      return;
    }

    if (releaseAfterTap &&
        _posController.isAnimating &&
        _glideTargetTab == clampedTab) {
      _deflateLens(allowBriefPop: true);
      return;
    }

    _glideTargetTab = clampedTab;
    final dir = (target - _posController.value).clamp(-1.2, 1.2);
    _animateVelocityTo(dir * 0.45);

    final glideMs = (80 + dist * 30).round().clamp(85, 160);
    _posController
        .animateTo(
          target,
          duration: Duration(milliseconds: glideMs),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
      if (!mounted) return;
      if (_glideTargetTab == clampedTab) {
        _glideTargetTab = null;
      }
      _animateVelocityTo(0.0);
    });

    if (releaseAfterTap) {
      _deflateLens(allowBriefPop: true);
    }
  }

  @override
  void dispose() {
    _microPopTimer?.cancel();
    _dockGlassShader?.dispose();
    _lensGlassShader?.dispose();
    _posController.dispose();
    _pressController.dispose();
    _velController.dispose();
    _pullController.dispose();
    super.dispose();
  }

  double _xToContinuousPos(double localX, double tabWidth, int lastIdx) {
    final dockLocalX = localX - _sideMargin - _innerPad;
    final raw = dockLocalX / tabWidth - 0.5;
    if (raw < 0.0) {
      return -0.16 * (1.0 - math.exp(raw * 2.5));
    }
    if (raw > lastIdx) {
      final over = raw - lastIdx;
      return lastIdx + 0.16 * (1.0 - math.exp(-over * 2.5));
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
    _pointerDownX = event.localPosition.dx;
    _lastPointerX = _pointerDownX;
    _maxPointerMove = 0.0;

    final downTab = _xToTabIndex(_pointerDownX, tabWidth, lastIdx);
    _dragFingerPos = downTab.toDouble();
    _lastHapticTab = downTab;

    HapticFeedback.selectionClick();
    _inflateLens();

    if ((downTab - _posController.value).abs() > 0.02) {
      _glideToTab(downTab, releaseAfterTap: false);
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
      _glideTargetTab = null;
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

    final didSwitchTab = targetTab != widget.selectedIndex;
    if (didSwitchTab) {
      _lastEmittedIndex = targetTab;
      widget.onSelected(targetTab);
    }

    if ((_posController.value - targetTab).abs() > 0.015) {
      _glideToTab(targetTab, releaseAfterTap: true);
    } else {
      _glideTargetTab = null;
      _posController.value = targetTab.toDouble();
      _deflateLens(allowBriefPop: false);
    }

    if (_pullController.value.abs() > 0.2) {
      final pullSim = SpringSimulation(
        _pullBackSpring,
        _pullController.value,
        0.0,
        0.0,
        tolerance: _glideTolerance,
      );
      _pullController.animateWith(pullSim);
    } else {
      _pullController.value = 0.0;
    }
  }

  Widget _buildDockedBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = MifanSurfaceLevel.floatingOf(scheme).colorOf(scheme);
    final pillFill =
        isDark ? scheme.surfaceContainerHighest : MifanSurfaceLevel.inset.colorOf(scheme);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(
          top: BorderSide(
            color: scheme.onSurface.withValues(alpha: 0.09),
            width: 0.6,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: _dockHeight,
          child: Row(
            children: [
              for (int i = 0; i < widget.destinations.length; i++)
                Expanded(
                  child: _DockedNavItem(
                    destination: widget.destinations[i],
                    selected: i == widget.selectedIndex,
                    pillFill: pillFill,
                    accentColor: scheme.primary,
                    inactiveColor: scheme.onSurfaceVariant,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _lastEmittedIndex = i;
                      _posController.value = i.toDouble();
                      widget.onSelected(i);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.destinations.isEmpty) return const SizedBox.shrink();
    if (!widget.floating) return _buildDockedBar(context);

    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassMode = widget.effectiveGlassMode;
    final isGlass = glassMode != LiquidGlassMode.none;
    final isUltra = glassMode == LiquidGlassMode.ultra;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 4.0);

    final accentColor = scheme.primary;
    final inactiveColor = isGlass
        ? scheme.onSurface.withValues(alpha: isDark ? 0.82 : 0.72)
        : scheme.onSurfaceVariant;
    final solidDockColor = MifanSurfaceLevel.floatingOf(scheme).colorOf(scheme);
    final solidPlatterColor = isDark
        ? scheme.surfaceContainerHighest
        : MifanSurfaceLevel.inset.colorOf(scheme);

    final count = widget.destinations.length;
    final lastIdx = math.max(0, count - 1);
    const totalHeight = _dockHeight + _verticalBleed * 2; // 82dp unclipped arena
    final dockRadius = BorderRadius.circular(_dockHeight * 0.5);

    final dockShader = _dockGlassShader;
    final useGpuDock = isGlass &&
        ui.ImageFilter.isShaderFilterSupported &&
        dockShader != null;

    if (useGpuDock) {
      dockShader
        ..setFloat(0, 1.0)
        ..setFloat(1, 1.0)
        ..setFloat(2, 1.0)
        ..setFloat(3, isDark ? 1.0 : 0.0)
        ..setFloat(4, 0.0)
        ..setFloat(5, 0.0) // uMode = 0.0 -> FlClash Pill Dock Glass
        ..setFloat(6, isUltra ? 1.0 : 0.0)
        ..setFloat(7, dpr);
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final outerWidth = constraints.maxWidth.clamp(248.0, 468.0);
            final dockWidth = math.max(180.0, outerWidth - _sideMargin * 2);
            final usableWidth = math.max(1.0, dockWidth - _innerPad * 2);
            final tabWidth = usableWidth / count;

            final cachedAllInactiveRow = RepaintBoundary(
              child: SizedBox(
                width: dockWidth,
                height: _dockHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _innerPad),
                  child: Row(
                    children: [
                      for (int i = 0; i < count; i++)
                        Expanded(
                          child: _NavTabLabel(
                            destination: widget.destinations[i],
                            selected: false,
                            color: inactiveColor,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );

            final cachedRestingRow = RepaintBoundary(
              child: SizedBox(
                width: dockWidth,
                height: _dockHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _innerPad),
                  child: Row(
                    children: [
                      for (int i = 0; i < count; i++)
                        Expanded(
                          child: _NavTabLabel(
                            destination: widget.destinations[i],
                            selected: i == widget.selectedIndex,
                            color: i == widget.selectedIndex
                                ? accentColor
                                : inactiveColor,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );

            final cachedAllAccentRow = RepaintBoundary(
              child: SizedBox(
                width: dockWidth,
                height: _dockHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _innerPad),
                  child: Row(
                    children: [
                      for (int i = 0; i < count; i++)
                        Expanded(
                          child: _NavTabLabel(
                            destination: widget.destinations[i],
                            selected: true,
                            color: accentColor,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );

            final Widget staticDockSurface;
            if (!isGlass) {
              staticDockSurface = ColoredBox(color: solidDockColor);
            } else if (useGpuDock) {
              // Real FlClash two-stage frosted + optical bevel refraction dock pill:
              // 1) Soft haze blur (sigma 13.5)
              // 2) iOS-27 inward circular-bevel refraction + adaptive luma + rim + hairline
              staticDockSurface = Stack(
                fit: StackFit.expand,
                children: [
                  BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 13.5, sigmaY: 13.5),
                    child: const SizedBox.expand(),
                  ),
                  BackdropFilter(
                    filter: ui.ImageFilter.shader(dockShader),
                    child: const SizedBox.expand(),
                  ),
                ],
              );
            } else {
              staticDockSurface = BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: CustomPaint(
                  painter: _DockCrystalFallbackPainter(isDark: isDark),
                  child: const SizedBox.expand(),
                ),
              );
            }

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
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _combinedAnim,
                      builder: (context, _) {
                        final dropletPos = _isDragging
                            ? _dragFingerPos
                            : _posController.value
                                .clamp(-0.20, lastIdx.toDouble() + 0.20);
                        final pressClamped =
                            _pressController.value.clamp(0.0, 1.0);
                        final smoothVel = _velController.value.clamp(-1.4, 1.4);

                        final pullFrac =
                            (_pullController.value / dockWidth).clamp(-1.0, 1.0);
                        final panelOffset = 4.0 *
                            pullFrac.sign *
                            Curves.easeOut.transform(pullFrac.abs());

                        final restW = math.min(
                          math.max(tabWidth * 0.90, 52.0),
                          86.0,
                        );
                        const restH = 52.0;
                        final activeW = math.min(
                          math.max(tabWidth * 1.08, 86.0),
                          math.min(dockWidth * 0.30, 100.0),
                        );
                        const activeH = 70.0;

                        final velStretch =
                            (smoothVel * 0.08).clamp(-0.09, 0.09);
                        final curW =
                            ui.lerpDouble(restW, activeW, pressClamped)! *
                                (1.0 + velStretch.abs() * 0.42);
                        final curH =
                            ui.lerpDouble(restH, activeH, pressClamped)! *
                                (1.0 - velStretch.abs() * 0.14);

                        final dropHalfW =
                            math.min(curW * 0.5, outerWidth * 0.46);
                        final dropHalfH =
                            math.min(curH * 0.5, totalHeight * 0.47);

                        final minCx = dropHalfW + 2.0;
                        final maxCx =
                            math.max(minCx, outerWidth - dropHalfW - 2.0);
                        final dropCenterX = (_sideMargin +
                                _innerPad +
                                (dropletPos + 0.5) * tabWidth +
                                panelOffset)
                            .clamp(minCx, maxCx);
                        const dropCenterY = totalHeight * 0.5;

                        final dropLeft = dropCenterX - dropHalfW;
                        final dropTop = dropCenterY - dropHalfH;
                        final dropW = dropHalfW * 2;
                        final dropH = dropHalfH * 2;
                        final dropletRadius = Radius.circular(dropHalfH);
                        final dropletRRect = RRect.fromRectAndRadius(
                          Rect.fromLTWH(dropLeft, dropTop, dropW, dropH),
                          dropletRadius,
                        );
                        final dockRRect = RRect.fromRectAndRadius(
                          Rect.fromLTWH(
                            _sideMargin + panelOffset,
                            _verticalBleed,
                            dockWidth,
                            _dockHeight,
                          ),
                          const Radius.circular(_dockHeight * 0.5),
                        );

                        final showActiveDroplet = pressClamped > 0.04;
                        final lensShader = _lensGlassShader;
                        final useGpuLens = showActiveDroplet &&
                            isGlass &&
                            ui.ImageFilter.isShaderFilterSupported &&
                            lensShader != null;

                        if (useGpuLens) {
                          lensShader
                            ..setFloat(0, 1.0)
                            ..setFloat(1, 1.0)
                            ..setFloat(2, pressClamped)
                            ..setFloat(3, isDark ? 1.0 : 0.0)
                            ..setFloat(4, smoothVel.clamp(-1.0, 1.0))
                            ..setFloat(5, 1.0) // uMode = 1.0 -> Raised Lens
                            ..setFloat(6, isUltra ? 1.0 : 0.0)
                            ..setFloat(7, dpr);
                        }

                        final restPillOpacity =
                            (1.0 - pressClamped * 3.0).clamp(0.0, 1.0);
                        final restPillCenterX = _innerPad +
                            (dropletPos.clamp(0.0, lastIdx.toDouble()) + 0.5) *
                                tabWidth;

                        Widget dockForeground;
                        if (showActiveDroplet) {
                          final dockLocalHole = RRect.fromRectAndRadius(
                            Rect.fromLTWH(
                              dropLeft - (_sideMargin + panelOffset),
                              dropTop - _verticalBleed,
                              dropW,
                              dropH,
                            ),
                            dropletRadius,
                          );
                          dockForeground = ClipPath(
                            clipper: _OutsideDropletHoleClipper(dockLocalHole),
                            child: cachedAllInactiveRow,
                          );
                        } else {
                          dockForeground = cachedRestingRow;
                        }

                        // Layer 0: Outside-only iOS ambient shadow (never clouds translucent glass!)
                        final dockShadowLayer = IgnorePointer(
                          child: CustomPaint(
                            painter: _OutsideDockShadowPainter(
                              rrect: dockRRect,
                              isDark: isDark,
                            ),
                          ),
                        );

                        // Layer 1: Centered 62dp Floating Dock
                        final dockWidget = Positioned(
                          left: _sideMargin + panelOffset,
                          top: _verticalBleed,
                          width: dockWidth,
                          height: _dockHeight,
                          child: ClipRRect(
                            borderRadius: dockRadius,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                staticDockSurface,
                                RepaintBoundary(
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (restPillOpacity > 0.01)
                                        CustomPaint(
                                          painter: _RestingFlClashPlatterPainter(
                                            centerX: restPillCenterX,
                                            centerY: _dockHeight * 0.5,
                                            width: restW,
                                            height: restH,
                                            opacity: restPillOpacity,
                                            isDark: isDark,
                                            isGlass: isGlass,
                                            solidFill: solidPlatterColor,
                                          ),
                                        ),
                                      dockForeground,
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );

                        // Layer 2: Localized Protruding Optical Raised Lens
                        Widget? activeDropletWidget;
                        if (showActiveDroplet) {
                          final zoomScale = 1.0 + 0.12 * pressClamped;
                          final dockOffsetX =
                              (_sideMargin + panelOffset) - dropLeft;
                          final dockOffsetY = _verticalBleed - dropTop;
                          final centerInDockX = dropHalfW - dockOffsetX;
                          final centerInDockY = dropHalfH - dockOffsetY;

                          final magnifiedAccentIcons = Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                left: dockOffsetX,
                                top: dockOffsetY,
                                width: dockWidth,
                                height: _dockHeight,
                                child: Transform.scale(
                                  scale: zoomScale,
                                  alignment: Alignment.topLeft,
                                  origin: Offset(centerInDockX, centerInDockY),
                                  child: cachedAllAccentRow,
                                ),
                              ),
                            ],
                          );

                          activeDropletWidget = Positioned(
                            left: dropLeft,
                            top: dropTop,
                            width: dropW,
                            height: dropH,
                            child: IgnorePointer(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(dropHalfH),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (useGpuLens)
                                      BackdropFilter(
                                        filter: ui.ImageFilter.shader(
                                          lensShader,
                                        ),
                                        child: const SizedBox.expand(),
                                      )
                                    else
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: !isGlass
                                              ? solidPlatterColor
                                              : (isDark
                                                  ? Colors.white
                                                      .withValues(alpha: 0.18)
                                                  : Colors.white
                                                      .withValues(alpha: 0.86)),
                                          borderRadius:
                                              BorderRadius.circular(dropHalfH),
                                          border: isGlass
                                              ? Border.all(
                                                  color: Colors.white.withValues(
                                                    alpha: isDark ? 0.36 : 0.88,
                                                  ),
                                                  width: 0.9,
                                                )
                                              : null,
                                        ),
                                      ),
                                    magnifiedAccentIcons,
                                  ],
                                ),
                              ),
                            ),
                          );
                        }

                        return Stack(
                          clipBehavior: Clip.none,
                          fit: StackFit.expand,
                          children: [
                            dockShadowLayer,
                            dockWidget,
                            if (showActiveDroplet)
                              IgnorePointer(
                                child: CustomPaint(
                                  painter: _ZeroAllocFeatherHaloPainter(
                                    rrect: dropletRRect,
                                    press: pressClamped,
                                    isDark: isDark,
                                  ),
                                ),
                              ),
                            ?activeDropletWidget,
                          ],
                        );
                      },
                    ),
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

class _DockedNavItem extends StatelessWidget {
  const _DockedNavItem({
    required this.destination,
    required this.selected,
    required this.pillFill,
    required this.accentColor,
    required this.inactiveColor,
    required this.onTap,
  });

  final DropletNavDestination destination;
  final bool selected;
  final Color pillFill;
  final Color accentColor;
  final Color inactiveColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = selected ? accentColor : inactiveColor;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashFactory: InkSparkle.splashFactory,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              width: 56,
              height: 30,
              decoration: BoxDecoration(
                color: selected ? pillFill : Colors.transparent,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(
                selected ? destination.selectedIcon : destination.icon,
                size: 21,
                color: ink,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.clip,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.15,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: ink,
              ),
            ),
          ],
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

/// Casts soft iOS ambient drop shadows strictly OUTSIDE the floating dock pill
/// so shadows never bleed into or muddy translucent Liquid Glass.
class _OutsideDockShadowPainter extends CustomPainter {
  const _OutsideDockShadowPainter({
    required this.rrect,
    required this.isDark,
  });

  final RRect rrect;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final outer = (Offset.zero & size).inflate(36);
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(outer)
          ..addRRect(rrect),
      );

    final strength = isDark ? 2.4 : 1.0;
    final widePaint = Paint()
      ..color = Colors.black.withValues(alpha: (0.08 * strength).clamp(0.0, 0.30))
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14);
    final tightPaint = Paint()
      ..color = Colors.black.withValues(alpha: (0.045 * strength).clamp(0.0, 0.18))
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2);

    canvas.drawRRect(rrect.shift(const Offset(0, 6)), widePaint);
    canvas.drawRRect(rrect.shift(const Offset(0, 1)), tightPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _OutsideDockShadowPainter oldDelegate) =>
      oldDelegate.rrect != rrect || oldDelegate.isDark != isDark;
}

class _DockCrystalFallbackPainter extends CustomPainter {
  const _DockCrystalFallbackPainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(size.height * 0.5));

    final bgPaint = Paint()
      ..color = isDark
          ? const Color(0xFF1F232C).withValues(alpha: 0.62)
          : const Color(0xFFF6F6F9).withValues(alpha: 0.72);
    canvas.drawRRect(rrect, bgPaint);

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark
            ? [
                Colors.white.withValues(alpha: 0.24),
                Colors.white.withValues(alpha: 0.06),
                Colors.white.withValues(alpha: 0.16),
              ]
            : [
                Colors.white.withValues(alpha: 0.88),
                Colors.black.withValues(alpha: 0.06),
                Colors.white.withValues(alpha: 0.60),
              ],
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.4), rimPaint);
  }

  @override
  bool shouldRepaint(covariant _DockCrystalFallbackPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

/// FlClash neutral resting platter: subtle neutral well beneath the selected icon
/// so `scheme.primary` carries the sole color focus.
class _RestingFlClashPlatterPainter extends CustomPainter {
  const _RestingFlClashPlatterPainter({
    required this.centerX,
    required this.centerY,
    required this.width,
    required this.height,
    required this.opacity,
    required this.isDark,
    required this.isGlass,
    required this.solidFill,
  });

  final double centerX;
  final double centerY;
  final double width;
  final double height;
  final double opacity;
  final bool isDark;
  final bool isGlass;
  final Color solidFill;

  @override
  void paint(Canvas canvas, Size size) {
    if (width <= 1 || height <= 1 || opacity <= 0.005) return;
    final rect = Rect.fromCenter(
      center: Offset(centerX, centerY),
      width: width,
      height: height,
    );
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(height * 0.5));

    final Color fill;
    if (!isGlass) {
      fill = solidFill.withValues(alpha: solidFill.a * opacity);
    } else if (isDark) {
      fill = Colors.white.withValues(alpha: 0.13 * opacity);
    } else {
      fill = const Color(0xFF14161D).withValues(alpha: 0.075 * opacity);
    }

    canvas.drawRRect(rrect, Paint()..color = fill);
  }

  @override
  bool shouldRepaint(covariant _RestingFlClashPlatterPainter oldDelegate) =>
      oldDelegate.centerX != centerX ||
      oldDelegate.width != width ||
      oldDelegate.height != height ||
      oldDelegate.opacity != opacity ||
      oldDelegate.isDark != isDark ||
      oldDelegate.isGlass != isGlass ||
      oldDelegate.solidFill != solidFill;
}

/// Zero-allocation outer feather halo around the raised optical lens.
class _ZeroAllocFeatherHaloPainter extends CustomPainter {
  const _ZeroAllocFeatherHaloPainter({
    required this.rrect,
    required this.press,
    required this.isDark,
  });

  final RRect rrect;
  final double press;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (press <= 0.02) return;
    final baseAlpha = (isDark ? 0.14 : 0.042) * press;
    final p1 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = Colors.black.withValues(alpha: baseAlpha);
    final p2 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..color = Colors.black.withValues(alpha: baseAlpha * 0.42);
    canvas.drawRRect(rrect.inflate(1.0), p1);
    canvas.drawRRect(rrect.inflate(3.0), p2);
  }

  @override
  bool shouldRepaint(covariant _ZeroAllocFeatherHaloPainter oldDelegate) =>
      oldDelegate.rrect != rrect ||
      oldDelegate.press != press ||
      oldDelegate.isDark != isDark;
}
