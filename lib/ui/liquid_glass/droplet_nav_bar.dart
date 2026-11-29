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

/// Shared lazy loader for the C1-smooth Liquid Glass GLSL FragmentProgram.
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

/// Floating Liquid Glass Water-Droplet Bottom Navigation Bar (1:1 port of compose-liquid-glass-nav-bar):
///
/// - **Layer 0 (Floating 64dp Frosted Dock)**: Isolated `RepaintBoundary` + single `BackdropFilter` blur
///   + translucent frost tint + diagonal specular rim border (NEVER wrapped in the droplet shader!).
/// - **Layer 1 (Single-Layer Crystal Water Droplet `CustomPaint`, BEHIND icons)**:
///   Bright crystal-glass capsule with curved top meniscus sheen and diagonal Fresnel stroke;
///   zero milky washout over active icons and zero dark overlapping shadow artifact.
/// - **Layer 2 (Transparent Icon+Label Row with On-Demand C1-Smooth GLSL Lens)**:
///   ZERO shader/offscreen overhead at rest! Activates a single cached `FragmentShader` via
///   `ImageFiltered` ONLY while pressing, dragging, or gliding for convex zoom, meniscus bend,
///   RGB prismatic dispersion, top gloss, and 45° Fresnel highlight.
/// - **Decoupled Slide-to-Switch (`0.55` threshold)**:
///   Dragging glides smoothly at 120Hz with velocity-linked jelly stretch, subtle 4dp dock pull,
///   and per-tab haptic ticks while keeping the page above completely stationary (zero mid-drag lag!);
///   page switches cleanly only on tap or release past `0.55` tab width.
class DropletLiquidGlassNavBar extends StatefulWidget {
  const DropletLiquidGlassNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.liquidGlass,
    this.switchDragThreshold = 0.55,
  });

  final List<DropletNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool liquidGlass;
  final double switchDragThreshold;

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

  ui.FragmentShader? _cachedShader;

  int? _activePointerId;
  bool _isTouching = false;
  bool _isDragging = false;
  bool _isTapGliding = false;
  int _dragStartTab = 0;
  double _pointerDownX = 0.0;
  double _lastPointerX = 0.0;
  double _maxPointerMove = 0.0;
  double _dragFingerPos = 0.0;
  int _lastHapticTab = 0;

  static const _dockHeight = 64.0;
  static const _verticalBleed = 6.0;
  static const _innerPad = 4.0;
  static const _touchSlop = 8.0;

  static const _glideSpring = SpringDescription(
    mass: 1.0,
    stiffness: 480.0,
    damping: 34.2, // ~0.78 damping ratio
  );
  static const _snapBackSpring = SpringDescription(
    mass: 1.0,
    stiffness: 520.0,
    damping: 32.8, // ~0.72 damping ratio
  );
  static const _pullBackSpring = SpringDescription(
    mass: 1.0,
    stiffness: 340.0,
    damping: 24.0, // ~0.65 damping ratio
  );

  @override
  void initState() {
    super.initState();
    final initial = widget.selectedIndex.toDouble();
    _dragFingerPos = initial;
    _lastHapticTab = widget.selectedIndex;

    _posController = AnimationController.unbounded(vsync: this, value: initial);
    _pressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 115),
      reverseDuration: const Duration(milliseconds: 220),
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
            _cachedShader = prog.fragmentShader();
          });
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant DropletLiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && !_isDragging) {
      _glideToTab(widget.selectedIndex);
    }
  }

  void _syncActiveLens() {
    final active = _isTouching || _isDragging || _isTapGliding;
    if (active) {
      if (_pressController.status != AnimationStatus.forward &&
          _pressController.value < 1.0) {
        _pressController.forward();
      }
    } else {
      if (_pressController.status != AnimationStatus.reverse &&
          _pressController.value > 0.0) {
        _pressController.reverse();
      }
    }
  }

  void _animateVelocityTo(double target) {
    final sim = SpringSimulation(
      const SpringDescription(mass: 1.0, stiffness: 320.0, damping: 18.6),
      _velController.value,
      target,
      0.0,
    );
    _velController.animateWith(sim);
  }

  void _glideToTab(int tabIndex) {
    final lastIdx = math.max(0, widget.destinations.length - 1);
    final target = tabIndex.toDouble().clamp(0.0, lastIdx.toDouble());
    if ((_posController.value - target).abs() <= 0.005) return;

    _isTapGliding = true;
    _syncActiveLens();
    final dir = (target - _posController.value).clamp(-1.4, 1.4);
    _animateVelocityTo(dir * 0.65);

    final sim = SpringSimulation(_glideSpring, _posController.value, target, 0);
    _posController.animateWith(sim).whenComplete(() {
      if (!mounted) return;
      _isTapGliding = false;
      _animateVelocityTo(0.0);
      _syncActiveLens();
    });
  }

  @override
  void dispose() {
    _cachedShader?.dispose();
    _posController.dispose();
    _pressController.dispose();
    _velController.dispose();
    _pullController.dispose();
    super.dispose();
  }

  double _xToContinuousPos(double localX, double tabWidth, int lastIdx) {
    return ((localX - _innerPad) / tabWidth - 0.5)
        .clamp(0.0, lastIdx.toDouble());
  }

  int _xToTabIndex(double localX, double tabWidth, int lastIdx) {
    return ((localX - _innerPad) / tabWidth).floor().clamp(0, lastIdx);
  }

  void _onPointerDown(PointerDownEvent event, double tabWidth) {
    if (_activePointerId != null || widget.destinations.isEmpty) return;
    _activePointerId = event.pointer;
    _isTouching = true;
    _isDragging = false;
    _dragStartTab = widget.selectedIndex;
    _pointerDownX = event.localPosition.dx;
    _lastPointerX = _pointerDownX;
    _maxPointerMove = 0.0;
    _dragFingerPos = _posController.value;
    _lastHapticTab = _dragStartTab;
    _syncActiveLens();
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

      final rawVel = (deltaX / (tabWidth * 0.24)).clamp(-1.4, 1.4);
      _velController.value = (_velController.value * 0.62) + (rawVel * 0.38);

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

    if (!wasDragging) {
      final tapped = _xToTabIndex(_pointerDownX, tabWidth, lastIdx);
      HapticFeedback.selectionClick();
      if (tapped != widget.selectedIndex) {
        widget.onSelected(tapped);
        _glideToTab(tapped);
      } else {
        _syncActiveLens();
      }
    } else {
      final candidateTab = _dragFingerPos.round().clamp(0, lastIdx);
      final switched = candidateTab != _dragStartTab &&
          (_dragFingerPos - _dragStartTab).abs() >= widget.switchDragThreshold;
      if (switched) {
        widget.onSelected(candidateTab);
        _glideToTab(candidateTab);
      } else {
        // Partial drag (< 0.55 tab width): spring smoothly back without switching page
        _syncActiveLens();
        final sim = SpringSimulation(
          _snapBackSpring,
          _dragFingerPos,
          widget.selectedIndex.toDouble(),
          0.0,
        );
        _posController.animateWith(sim);
      }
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
        ? const Color(0xFFDCE4F5).withValues(alpha: 0.78)
        : const Color(0xFF1F2937).withValues(alpha: 0.78);
    final count = widget.destinations.length;
    final lastIdx = math.max(0, count - 1);
    final dockRadius = BorderRadius.circular(32);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final totalWidth = constraints.maxWidth.clamp(220.0, 460.0);
            final usableWidth = math.max(1.0, totalWidth - _innerPad * 2);
            final tabWidth = usableWidth / count;

            return Center(
              heightFactor: 1.0,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) => _onPointerDown(e, tabWidth),
                onPointerMove: (e) => _onPointerMove(e, tabWidth),
                onPointerUp: (e) => _onPointerFinish(e, tabWidth),
                onPointerCancel: (e) => _onPointerFinish(e, tabWidth),
                child: SizedBox(
                  width: totalWidth,
                  height: _dockHeight + _verticalBleed * 2,
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _combinedAnim,
                      builder: (context, _) {
                        final dropletPos =
                            (_isDragging ? _dragFingerPos : _posController.value)
                                .clamp(0.0, lastIdx.toDouble());
                        final pressProgress =
                            Curves.easeOutCubic.transform(_pressController.value);
                        final smoothVel = _velController.value.clamp(-1.4, 1.4);

                        // Balanced liquid swell & horizontal velocity stretch — stays neatly inside 64dp dock
                        final baseSwellX = 1.0 + 0.10 * pressProgress;
                        final baseSwellY = 1.0 + 0.08 * pressProgress;
                        final velClamped = (smoothVel * 0.14).clamp(-0.16, 0.16);
                        final dropScaleX =
                            (baseSwellX / (1.0 - velClamped.abs() * 0.68))
                                .clamp(1.0, 1.24);
                        final dropScaleY =
                            (baseSwellY * (1.0 - velClamped.abs() * 0.18))
                                .clamp(0.96, 1.10);

                        // Subtle horizontal panel pull (max 4dp) + micro dock press scale (6dp)
                        final pullFrac =
                            (_pullController.value / totalWidth).clamp(-1.0, 1.0);
                        final panelOffset = 4.0 *
                            pullFrac.sign *
                            Curves.easeOut.transform(pullFrac.abs());
                        final dockScale =
                            1.0 + (6.0 / totalWidth) * pressProgress;

                        // Droplet capsule bounds strictly clamped inside 64dp dock (dropHalfH <= 0.465 * 64)
                        final baseDropW = math.max(tabWidth * 0.90, 48.0);
                        const baseDropH = _dockHeight - 10.0;
                        final dropHalfW = math.min(
                          baseDropW * dropScaleX * 0.5,
                          totalWidth * 0.42,
                        );
                        final dropHalfH = math.min(
                          baseDropH * dropScaleY * 0.5,
                          _dockHeight * 0.465,
                        );
                        const edgePad = 3.0;
                        final minCx = dropHalfW + edgePad;
                        final maxCx =
                            math.max(minCx, totalWidth - dropHalfW - edgePad);
                        final dropCenterX =
                            (_innerPad + (dropletPos + 0.5) * tabWidth)
                                .clamp(minCx, maxCx);
                        const dropCenterY = _dockHeight * 0.5;

                        // On-demand GPU optical lens: ZERO overhead when idle!
                        final shader = _cachedShader;
                        final useGpuLens = widget.liquidGlass &&
                            shader != null &&
                            ui.ImageFilter.isShaderFilterSupported &&
                            (pressProgress > 0.008 || smoothVel.abs() > 0.008);

                        if (useGpuLens) {
                          shader
                            ..setFloat(0, 1.0) // uSize.x (auto-filled by Impeller)
                            ..setFloat(1, 1.0) // uSize.y (auto-filled by Impeller)
                            ..setFloat(2, dropCenterX / totalWidth)
                            ..setFloat(3, dropCenterY / _dockHeight)
                            ..setFloat(4, dropHalfW / totalWidth)
                            ..setFloat(5, dropHalfH / _dockHeight)
                            ..setFloat(6, pressProgress.clamp(0.0, 1.0))
                            ..setFloat(7, isDark ? 1.0 : 0.0)
                            ..setFloat(8, smoothVel.clamp(-1.0, 1.0));
                        }

                        // Layer 2 (ABOVE droplet): Transparent icon/label row with on-demand GLSL refraction
                        Widget iconRow = Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: _innerPad,
                          ),
                          child: Row(
                            children: [
                              for (int i = 0; i < count; i++)
                                Expanded(
                                  child: _DropletTabItem(
                                    destination: widget.destinations[i],
                                    proximity: (1.0 - (dropletPos - i).abs())
                                        .clamp(0.0, 1.0),
                                    accentColor: accentColor,
                                    inactiveColor: inactiveColor,
                                  ),
                                ),
                            ],
                          ),
                        );

                        if (useGpuLens) {
                          iconRow = ImageFiltered(
                            imageFilter: ui.ImageFilter.shader(
                              shader,
                              filterQuality: FilterQuality.medium,
                            ),
                            child: iconRow,
                          );
                        }

                        return Center(
                          child: Transform(
                            alignment: Alignment.center,
                            transform: Matrix4.identity()
                              ..translateByDouble(panelOffset, 0.0, 0.0, 1.0)
                              ..scaleByDouble(dockScale, dockScale, 1.0, 1.0),
                            child: SizedBox(
                              width: totalWidth,
                              height: _dockHeight,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: dockRadius,
                                  boxShadow: [
                                    BoxShadow(
                                      color: isDark
                                          ? Colors.black.withValues(alpha: 0.48)
                                          : const Color(0xFF1E3A5F)
                                              .withValues(alpha: 0.14),
                                      blurRadius: 20,
                                      offset: const Offset(0, 7),
                                    ),
                                  ],
                                ),
                                child: ClipRRect(
                                  borderRadius: dockRadius,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      // Layer 0: Floating 64dp frosted glass dock (separate from droplet shader!)
                                      if (widget.liquidGlass)
                                        BackdropFilter(
                                          filter: ui.ImageFilter.blur(
                                            sigmaX: 22,
                                            sigmaY: 22,
                                          ),
                                          child: CustomPaint(
                                            painter: _DockGlassSurfacePainter(
                                              isDark: isDark,
                                            ),
                                          ),
                                        )
                                      else
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            borderRadius: dockRadius,
                                            color: isDark
                                                ? const Color(0xFF161F30)
                                                : Colors.white,
                                            border: Border.all(
                                              color: scheme.outlineVariant
                                                  .withValues(alpha: 0.7),
                                            ),
                                          ),
                                        ),

                                      // Layer 1 (BEHIND icons): Single luminous crystal water droplet capsule
                                      IgnorePointer(
                                        child: CustomPaint(
                                          painter: _CrystalDropletPainter(
                                            centerX: dropCenterX,
                                            centerY: dropCenterY,
                                            halfW: dropHalfW,
                                            halfH: dropHalfH,
                                            pressProgress: pressProgress,
                                            isDark: isDark,
                                            liquidGlass: widget.liquidGlass,
                                            accentColor: accentColor,
                                          ),
                                        ),
                                      ),

                                      // Layer 2 (ABOVE droplet): Razor-sharp transparent icons + on-demand optical lens
                                      iconRow,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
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

/// Paints the frosted glass tint + diagonal specular rim border for Layer 0 (Dock Box).
class _DockGlassSurfacePainter extends CustomPainter {
  const _DockGlassSurfacePainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(32));

    // Translucent frosted glass tint matching compose-liquid-glass-nav-bar
    final bgPaint = Paint()
      ..color = isDark
          ? const Color(0xFF131926).withValues(alpha: 0.56)
          : const Color(0xFFFAFAFC).withValues(alpha: 0.58);
    canvas.drawRRect(rrect, bgPaint);

    // 1.0dp diagonal specular rim border
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                Colors.white.withValues(alpha: 0.42),
                Colors.white.withValues(alpha: 0.10),
                Colors.white.withValues(alpha: 0.28),
              ]
            : [
                Colors.white.withValues(alpha: 0.95),
                Colors.white.withValues(alpha: 0.38),
                Colors.white.withValues(alpha: 0.82),
              ],
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.5), rimPaint);
  }

  @override
  bool shouldRepaint(covariant _DockGlassSurfacePainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

/// Single-layer luminous crystal water-droplet capsule drawn strictly BEHIND the icon row
/// (exact 1:1 port of Layer 1 Canvas in `LiquidGlassDropletNavBar.kt`: zero dark overlap,
/// crisp top sheen, and diagonal Fresnel crystalline stroke).
class _CrystalDropletPainter extends CustomPainter {
  const _CrystalDropletPainter({
    required this.centerX,
    required this.centerY,
    required this.halfW,
    required this.halfH,
    required this.pressProgress,
    required this.isDark,
    required this.liquidGlass,
    required this.accentColor,
  });

  final double centerX;
  final double centerY;
  final double halfW;
  final double halfH;
  final double pressProgress;
  final bool isDark;
  final bool liquidGlass;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (halfW <= 1 || halfH <= 1) return;
    final left = centerX - halfW;
    final top = centerY - halfH;
    final w = halfW * 2;
    final h = halfH * 2;
    final rect = Rect.fromLTWH(left, top, w, h);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(h * 0.5));

    if (!liquidGlass) {
      canvas.drawRRect(
        rrect,
        Paint()..color = accentColor.withValues(alpha: isDark ? 0.22 : 0.12),
      );
      return;
    }

    // 1. Single bright crystal glass vertical gradient
    final bodyPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(left, top),
        Offset(left, top + h),
        isDark
            ? [
                Colors.white.withValues(alpha: 0.22 + 0.08 * pressProgress),
                const Color(0xFF93C5FD)
                    .withValues(alpha: 0.11 + 0.05 * pressProgress),
              ]
            : [
                Colors.white.withValues(alpha: 0.88 + 0.08 * pressProgress),
                const Color(0xFFEFF6FF)
                    .withValues(alpha: 0.68 + 0.12 * pressProgress),
              ],
      );
    canvas.drawRRect(rrect, bodyPaint);

    // 2. Curved top meniscus specular sheen (44% height)
    final sheenH = h * 0.44;
    final sheenW = math.max(1.0, w - 4.0);
    final sheenRect = Rect.fromLTWH(left + 2.0, top + 1.0, sheenW, sheenH);
    final sheenPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(left, top),
        Offset(left, top + sheenH),
        [
          Colors.white.withValues(alpha: isDark ? 0.20 : 0.58),
          Colors.transparent,
        ],
      );
    canvas.drawRRect(
      RRect.fromRectAndRadius(sheenRect, Radius.circular(sheenH * 0.5)),
      sheenPaint,
    );

    // 3. Crisp 1.2dp diagonal Fresnel crystalline stroke
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = ui.Gradient.linear(
        Offset(left, top),
        Offset(left + w, top + h),
        isDark
            ? [
                Colors.white.withValues(alpha: 0.58),
                const Color(0xFF93C5FD).withValues(alpha: 0.20),
                Colors.white.withValues(alpha: 0.42),
              ]
            : [
                Colors.white.withValues(alpha: 0.98),
                const Color(0xFF60A5FA).withValues(alpha: 0.26),
                Colors.white.withValues(alpha: 0.90),
              ],
        const [0.0, 0.5, 1.0],
      );
    canvas.drawRRect(rrect, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _CrystalDropletPainter oldDelegate) =>
      oldDelegate.centerX != centerX ||
      oldDelegate.halfW != halfW ||
      oldDelegate.halfH != halfH ||
      oldDelegate.pressProgress != pressProgress ||
      oldDelegate.isDark != isDark ||
      oldDelegate.liquidGlass != liquidGlass;
}

class _DropletTabItem extends StatelessWidget {
  const _DropletTabItem({
    required this.destination,
    required this.proximity,
    required this.accentColor,
    required this.inactiveColor,
  });

  final DropletNavDestination destination;
  final double proximity;
  final Color accentColor;
  final Color inactiveColor;

  @override
  Widget build(BuildContext context) {
    final active = proximity > 0.5;
    final tint = Color.lerp(inactiveColor, accentColor, proximity)!;
    final itemScale = 0.96 + 0.07 * proximity;

    return Center(
      child: Transform.scale(
        scale: itemScale,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              active ? destination.selectedIcon : destination.icon,
              size: 20,
              color: tint,
            ),
            const SizedBox(height: 1),
            Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.clip,
              style: TextStyle(
                fontSize: 10,
                height: 1.2,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: tint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
