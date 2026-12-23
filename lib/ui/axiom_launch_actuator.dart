import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/l10n/app_i18n.dart';

/// Unified Zero-Text FlClash-inspired M3 Squircle Launch Actuator shared
/// identically across Windows Desktop (`52x52`, `r=16..17`) and Mobile
/// (`58x58`, `r=18..19`), implementing 6 choreographed motion layers:
///
/// 1. Magnetic pointer tracking (`±3.4dp`) + glyph parallax (`±2.2dp`) + spotlight
/// 2. `90°` elastic squircle rotor twist (`0° -> 96° -> 90°`) + press squish (`0.88x`)
/// 3. Dual staggered one-shot ignition burst waves (`0ms` & `100ms`)
/// 4. Continuous rhythmic sonar heartbeat halos while connected (`2.8s` staggered)
/// 5. Living 3-stop aurora silk mesh fill + `1.5dp` fiber-optic perimeter comet
/// 6. Exact 60-120fps `90°` split-wing Play (`>`) <-> Pause (`||`) vector morph
///    transitioning seamlessly into counter-phase uplink/downlink capsule breathing
class AxiomLaunchActuator extends StatefulWidget {
  const AxiomLaunchActuator({
    super.key,
    required this.isConnected,
    required this.isBusy,
    required this.onToggle,
    this.isMobile = false,
    this.isMonochrome = false,
  });

  final bool isConnected;
  final bool isBusy;
  final VoidCallback onToggle;
  final bool isMobile;
  final bool isMonochrome;

  @override
  State<AxiomLaunchActuator> createState() => _AxiomLaunchActuatorState();
}

class _AxiomLaunchActuatorState extends State<AxiomLaunchActuator>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // Primary morph controller: 0.0 (Idle Play) <-> 1.0 (Connected Pause)
  late final AnimationController _morphController;
  // One-shot dual shockwave burst controller on connect ignition
  late final AnimationController _burstController;
  // Continuous low-overhead ambient loop (aurora, comet, sonar, capsule pulse)
  late final AnimationController _ambientController;
  // Press squish controller (`1.0 -> 0.88 -> 1.0`)
  late final AnimationController _pressController;

  bool _hovered = false;
  bool _appResumed = true;
  Offset _pointerNorm = Offset.zero; // [-1, 1] x [-1, 1]

  bool get _isMorphOn => widget.isConnected || widget.isBusy;

  double get _targetMorph =>
      widget.isConnected ? 1.0 : (widget.isBusy ? 0.48 : 0.0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _morphController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
      reverseDuration: const Duration(milliseconds: 370),
      value: _targetMorph,
    );

    _burstController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
    );

    // 8.4s post-ignition / wake cycle (3x 2.8s sonar/comet, 2x 4.2s aurora)
    // that settles cleanly to 0% idle GPU once completed unless busy or hovered.
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 8400),
    );

    _pressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 105),
      reverseDuration: const Duration(milliseconds: 340),
    );

    if (widget.isBusy) {
      _ambientController.repeat();
    } else if (widget.isConnected) {
      _ambientController.forward(from: 0.0);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _appResumed) return;
    _appResumed = resumed;
    _syncAmbientTicker(wakeBurst: resumed && widget.isConnected);
  }

  void _wakeAmbient() {
    final reduceMotion =
        mounted && MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (!_appResumed || reduceMotion || !_isMorphOn) return;
    if (widget.isBusy) {
      if (!_ambientController.isAnimating) {
        _ambientController.repeat();
      }
    } else if (!_ambientController.isAnimating) {
      _ambientController.forward(from: 0.0);
    }
  }

  void _syncAmbientTicker({bool wakeBurst = false}) {
    final reduceMotion =
        mounted && MediaQuery.maybeDisableAnimationsOf(context) == true;
    final shouldAllow = _appResumed && !reduceMotion && _isMorphOn;
    if (!shouldAllow) {
      if (_ambientController.isAnimating) {
        _ambientController.stop();
      }
      return;
    }
    if (widget.isBusy) {
      _ambientController.repeat();
    } else if (wakeBurst) {
      _ambientController.forward(from: 0.0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAmbientTicker();
  }

  @override
  void didUpdateWidget(covariant AxiomLaunchActuator oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) == true;

    if (!oldWidget.isConnected && widget.isConnected && !reduceMotion) {
      _burstController.forward(from: 0.0);
    }

    final target = _targetMorph;
    if ((target - _morphController.value).abs() > 0.001 ||
        oldWidget.isConnected != widget.isConnected ||
        oldWidget.isBusy != widget.isBusy) {
      if (reduceMotion) {
        _morphController.value = target;
      } else if (target >= 0.999) {
        _morphController.animateTo(
          1.0,
          duration: const Duration(milliseconds: 440),
        );
      } else if (target <= 0.001) {
        _morphController.animateTo(
          0.0,
          duration: const Duration(milliseconds: 360),
        );
      } else {
        _morphController.animateTo(
          target,
          duration: const Duration(milliseconds: 240),
        );
      }
    }

    final becameActive =
        (!oldWidget.isConnected && widget.isConnected) ||
        (oldWidget.isBusy && !widget.isBusy && widget.isConnected);
    _syncAmbientTicker(wakeBurst: becameActive);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _morphController.dispose();
    _burstController.dispose();
    _ambientController.dispose();
    _pressController.dispose();
    super.dispose();
  }

  void _handlePointerMove(PointerEvent event, double dimension) {
    if (widget.isMobile || dimension <= 0) return;
    final nx = ((event.localPosition.dx / dimension) * 2 - 1).clamp(-1.0, 1.0);
    final ny = ((event.localPosition.dy / dimension) * 2 - 1).clamp(-1.0, 1.0);
    final next = Offset(nx, ny);
    if ((next - _pointerNorm).distanceSquared > 0.0004) {
      setState(() => _pointerNorm = next);
    }
  }

  void _handlePointerExit() {
    if (_hovered || _pointerNorm != Offset.zero) {
      setState(() {
        _hovered = false;
        _pointerNorm = Offset.zero;
      });
    }
  }

  static double _easeOutBack(double t) {
    const s = 1.38;
    final u = t - 1.0;
    return u * u * ((s + 1.0) * u + s) + 1.0;
  }

  static double _easeOutCubic(double t) {
    final u = 1.0 - t;
    return 1.0 - u * u * u;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final dim = widget.isMobile ? 58.0 : 52.0;
    final glyphDim = widget.isMobile ? 26.0 : 23.0;
    final baseRadius = widget.isMobile ? 18.0 : 16.0;
    final activeRadius = widget.isMobile ? 19.0 : 17.0;

    final magOffset = reduceMotion
        ? Offset.zero
        : Offset(_pointerNorm.dx * 3.4, _pointerNorm.dy * 3.4);
    final parallaxOffset = reduceMotion
        ? Offset.zero
        : Offset(_pointerNorm.dx * 2.2, _pointerNorm.dy * 2.2);

    return RepaintBoundary(
      child: Semantics(
        button: true,
        toggled: widget.isConnected,
        enabled: !widget.isBusy,
        label: widget.isConnected ? tr('Disconnect') : tr('Connect'),
        child: Tooltip(
          message: widget.isConnected ? tr('Disconnect') : tr('Connect'),
          waitDuration: const Duration(milliseconds: 500),
          child: MouseRegion(
            cursor: widget.isBusy
                ? SystemMouseCursors.progress
                : SystemMouseCursors.click,
            onEnter: (_) {
              setState(() => _hovered = true);
              _wakeAmbient();
            },
            onHover: (e) => _handlePointerMove(e, dim),
            onExit: (_) => _handlePointerExit(),
            child: Focus(
              child: Builder(
                builder: (focusCtx) {
                  final hasFocus = Focus.of(focusCtx).hasFocus;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: widget.isBusy
                        ? null
                        : (_) {
                            _pressController.forward();
                            _wakeAmbient();
                          },
                    onTapUp: widget.isBusy
                        ? null
                        : (_) {
                            _pressController.reverse();
                            HapticFeedback.mediumImpact();
                            widget.onToggle();
                          },
                    onTapCancel: () => _pressController.reverse(),
                    child: SizedBox.square(
                      dimension: dim,
                      child: AnimatedBuilder(
                        animation: Listenable.merge([
                          _morphController,
                          _burstController,
                          _ambientController,
                          _pressController,
                        ]),
                        builder: (context, _) {
                          final rawMorph = _morphController.value;
                          final morph = reduceMotion
                              ? rawMorph
                              : (widget.isConnected
                                  ? _easeOutBack(rawMorph)
                                  : _easeOutCubic(rawMorph));
                          final clampedMorph = morph.clamp(0.0, 1.0);

                          final pressT = _pressController.value;
                          final hoverScale =
                              (_hovered && !reduceMotion) ? 1.035 : 1.0;
                          final pressScale =
                              1.0 - 0.12 * Curves.easeOutCubic.transform(pressT);
                          final totalScale = hoverScale * pressScale;

                          final amb = _ambientController.value;
                          // Smoothly converge continuous ambient waves to 0% idle GPU at end of 8.4s cycle
                          final dynamicEnergy = widget.isBusy
                              ? 1.0
                              : (_ambientController.isAnimating
                                  ? (amb < 0.74
                                      ? 1.0
                                      : ((1.0 - amb) / 0.26).clamp(0.0, 1.0))
                                  : 0.0);

                          final isSettledActive = widget.isConnected &&
                              !widget.isBusy &&
                              rawMorph >= 0.999 &&
                              !_hovered &&
                              !reduceMotion &&
                              dynamicEnergy > 0.01;

                          double leftScaleY = 1.0;
                          double rightScaleY = 1.0;
                          if (isSettledActive) {
                            final waveCycle = (amb * 5.0) % 1.0;
                            leftScaleY =
                                1.0 + (_capsuleWaveA(waveCycle) - 1.0) * dynamicEnergy;
                            rightScaleY =
                                1.0 + (_capsuleWaveB(waveCycle) - 1.0) * dynamicEnergy;
                          }

                          final radius = baseRadius +
                              (activeRadius - baseRadius) * clampedMorph;

                          // Ambient breathing shadow strength
                          final breathePhase = (0.5 -
                                  0.5 * math.cos(amb * 3.0 * math.pi * 2)) *
                              dynamicEnergy;
                          final cometTurns =
                              (amb * (widget.isBusy ? 9.0 : 3.0)) % 1.0;
                          final auroraPhase = (amb * 2.0) % 1.0;
                          final sonar1 = (amb * 3.0) % 1.0;
                          final sonar2 = (sonar1 + 0.5) % 1.0;

                        return Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.center,
                          children: [
                            // Focus ring for keyboard accessibility
                            if (hasFocus)
                              Positioned(
                                left: -4,
                                top: -4,
                                right: -4,
                                bottom: -4,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(
                                        radius + 4,
                                      ),
                                      border: Border.all(
                                        color: scheme.primary,
                                        width: 2,
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                            // Layers 3 & 4: Continuous Sonar Halos + Dual Ignition Bursts
                            if (!reduceMotion &&
                                ((clampedMorph > 0.05 && dynamicEnergy > 0.01) ||
                                    _burstController.isAnimating))
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: CustomPaint(
                                    painter: _SonarAndBurstPainter(
                                      color: scheme.primary,
                                      isDark: isDark,
                                      radius: activeRadius,
                                      activeOpacity: widget.isConnected
                                          ? clampedMorph * dynamicEnergy
                                          : 0.0,
                                      sonar1: sonar1,
                                      sonar2: sonar2,
                                      burstProgress:
                                          _burstController.isAnimating
                                              ? _burstController.value
                                              : 0.0,
                                    ),
                                  ),
                                ),
                              ),

                            // Magnetic pull + Elastic press container
                            TweenAnimationBuilder<Offset>(
                              tween: Tween<Offset>(end: magOffset),
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              builder: (context, animatedMag, child) {
                                return Transform.translate(
                                  offset: animatedMag,
                                  child: Transform.scale(
                                    scale: totalScale,
                                    child: child,
                                  ),
                                );
                              },
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  // Layer 2 & 5: 90° Elastic Twisting Squircle + Aurora Mesh + Comet
                                  Transform.rotate(
                                    angle: reduceMotion
                                        ? 0.0
                                        : (math.pi / 2) * morph,
                                    child: CustomPaint(
                                      size: Size.square(dim),
                                      painter: _SquircleAuroraVesselPainter(
                                        primary: scheme.primary,
                                        tertiary: scheme.tertiary,
                                        onPrimary: scheme.onPrimary,
                                        isDark: isDark,
                                        isMonochrome: widget.isMonochrome,
                                        radius: radius,
                                        fillProgress: clampedMorph,
                                        auroraPhase: auroraPhase,
                                        breathePhase: breathePhase,
                                        cometTurns: cometTurns,
                                        cometOpacity: dynamicEnergy,
                                        spotNorm: _pointerNorm,
                                        hovered: _hovered,
                                      ),
                                    ),
                                  ),

                                  // Layer 6: Parallax 90° Split-Wing Vector Morph + Live Pulse
                                  TweenAnimationBuilder<Offset>(
                                    tween: Tween<Offset>(end: parallaxOffset),
                                    duration: const Duration(milliseconds: 200),
                                    curve: Curves.easeOutCubic,
                                    builder: (context, animatedPar, child) {
                                      return Transform.translate(
                                        offset: animatedPar,
                                        child: child,
                                      );
                                    },
                                    child: CustomPaint(
                                      size: Size.square(glyphDim),
                                      painter: _PlayPauseTwinWingPainter(
                                        progress: morph,
                                        color: Color.lerp(
                                          scheme.primary,
                                          scheme.onPrimary,
                                          clampedMorph,
                                        )!,
                                        leftScaleY: leftScaleY,
                                        rightScaleY: rightScaleY,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ),
    );
  }

  static double _capsuleWaveA(double t) {
    // 0 -> 1.0, 0.35 -> 0.72, 0.70 -> 1.07, 1.0 -> 1.0
    if (t < 0.35) {
      final p = Curves.easeInOut.transform(t / 0.35);
      return 1.0 + (0.72 - 1.0) * p;
    }
    if (t < 0.70) {
      final p = Curves.easeInOut.transform((t - 0.35) / 0.35);
      return 0.72 + (1.07 - 0.72) * p;
    }
    final p = Curves.easeInOut.transform((t - 0.70) / 0.30);
    return 1.07 + (1.0 - 1.07) * p;
  }

  static double _capsuleWaveB(double t) {
    // 0 -> 0.80, 0.45 -> 1.08, 0.80 -> 0.70, 1.0 -> 0.80
    if (t < 0.45) {
      final p = Curves.easeInOut.transform(t / 0.45);
      return 0.80 + (1.08 - 0.80) * p;
    }
    if (t < 0.80) {
      final p = Curves.easeInOut.transform((t - 0.45) / 0.35);
      return 1.08 + (0.70 - 1.08) * p;
    }
    final p = Curves.easeInOut.transform((t - 0.80) / 0.20);
    return 0.70 + (0.80 - 0.70) * p;
  }
}

/// Paints the dual one-shot ignition shockwaves and continuous concentric sonar
/// heartbeat halos behind the squircle vessel (zero hard wireframe outlines).
class _SonarAndBurstPainter extends CustomPainter {
  const _SonarAndBurstPainter({
    required this.color,
    required this.isDark,
    required this.radius,
    required this.activeOpacity,
    required this.sonar1,
    required this.sonar2,
    required this.burstProgress,
  });

  final Color color;
  final bool isDark;
  final double radius;
  final double activeOpacity;
  final double sonar1;
  final double sonar2;
  final double burstProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    // 1. Continuous staggered sonar halos
    if (activeOpacity > 0.01) {
      for (final phase in [sonar1, sonar2]) {
        final eased = Curves.easeOut.transform(phase);
        final scale = 0.98 + 0.40 * eased;
        final alpha = (isDark ? 0.30 : 0.22) *
            activeOpacity *
            math.pow(1.0 - phase, 1.45);
        if (alpha <= 0.005) continue;
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.scale(scale);
        canvas.translate(-center.dx, -center.dy);
        final rrect = RRect.fromRectAndRadius(
          Offset.zero & size,
          Radius.circular(radius),
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = color.withValues(alpha: alpha)
            ..style = PaintingStyle.fill
            ..isAntiAlias = true,
        );
        canvas.restore();
      }
    }

    // 2. Dual staggered one-shot ignition burst ripples
    if (burstProgress > 0.001 && burstProgress < 0.999) {
      _paintBurst(
        canvas,
        size,
        center,
        t: (burstProgress / 0.89).clamp(0.0, 1.0),
        maxScale: 1.66,
        maxAngle: 32 * math.pi / 180,
        baseAlpha: 0.44,
      );
      if (burstProgress > 0.13) {
        _paintBurst(
          canvas,
          size,
          center,
          t: ((burstProgress - 0.13) / 0.84).clamp(0.0, 1.0),
          maxScale: 1.42,
          maxAngle: -18 * math.pi / 180,
          baseAlpha: 0.34,
        );
      }
    }
  }

  void _paintBurst(
    Canvas canvas,
    Size size,
    Offset center, {
    required double t,
    required double maxScale,
    required double maxAngle,
    required double baseAlpha,
  }) {
    if (t <= 0 || t >= 1) return;
    final eased = Curves.easeOutExpo.transform(t);
    final scale = 0.90 + (maxScale - 0.90) * eased;
    final angle = maxAngle * eased;
    final alpha = baseAlpha * (1.0 - eased);
    if (alpha <= 0.005) return;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.scale(scale);
    canvas.translate(-center.dx, -center.dy);
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          color.withValues(alpha: 0.0),
          color.withValues(alpha: alpha),
        ],
        stops: const [0.42, 1.0],
      ).createShader(Offset.zero & size)
      ..isAntiAlias = true;
    canvas.drawRRect(rrect, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SonarAndBurstPainter old) =>
      old.color != color ||
      old.isDark != isDark ||
      old.activeOpacity != activeOpacity ||
      old.sonar1 != sonar1 ||
      old.sonar2 != sonar2 ||
      old.burstProgress != burstProgress;
}

/// Paints the borderless M3 tonal squircle, blooming living aurora liquid mesh,
/// breathing ambient elevation shadow, and 1.5dp rotating fiber-optic comet.
class _SquircleAuroraVesselPainter extends CustomPainter {
  const _SquircleAuroraVesselPainter({
    required this.primary,
    required this.tertiary,
    required this.onPrimary,
    required this.isDark,
    required this.isMonochrome,
    required this.radius,
    required this.fillProgress,
    required this.auroraPhase,
    required this.breathePhase,
    required this.cometTurns,
    this.cometOpacity = 1.0,
    required this.spotNorm,
    required this.hovered,
  });

  final Color primary;
  final Color tertiary;
  final Color onPrimary;
  final bool isDark;
  final bool isMonochrome;
  final double radius;
  final double fillProgress;
  final double auroraPhase;
  final double breathePhase;
  final double cometTurns;
  final double cometOpacity;
  final Offset spotNorm;
  final bool hovered;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    // 1. Soft breathing ambient shadow when active
    if (fillProgress > 0.05) {
      final shadowAlpha = (0.24 + 0.14 * breathePhase) * fillProgress;
      final shadowBlur = 8.0 + 5.0 * breathePhase;
      canvas.save();
      canvas.translate(0, 4.0 + 2.0 * breathePhase);
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = primary.withValues(alpha: shadowAlpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadowBlur),
      );
      canvas.restore();
    }

    // Clip all interior layers to the sculpted superellipse squircle
    canvas.save();
    canvas.clipRRect(rrect);

    // 2. Idle M3 Tonal Surface (`primaryContainer` wash + cursor spotlight)
    final idleAlpha = isDark
        ? (hovered ? 0.24 : 0.17)
        : (hovered ? 0.16 : 0.11);
    canvas.drawRect(rect, Paint()..color = primary.withValues(alpha: idleAlpha));

    if (fillProgress < 0.95) {
      final spotCenter = Alignment(spotNorm.dx * 0.75, spotNorm.dy * 0.75);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            center: spotCenter,
            radius: 0.88,
            colors: [
              primary.withValues(alpha: (isDark ? 0.20 : 0.13) * (1 - fillProgress)),
              primary.withValues(alpha: 0.0),
            ],
          ).createShader(rect),
      );
    }

    // 3. Blooming Living Aurora Silk Mesh when Active
    if (fillProgress > 0.01) {
      final bloomScale = 0.36 + 0.64 * Curves.easeOutCubic.transform(fillProgress);
      final center = Offset(size.width / 2, size.height / 2);

      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(bloomScale);
      canvas.translate(-center.dx, -center.dy);

      final drift = math.sin(auroraPhase * math.pi * 2);
      final drift2 = math.cos(auroraPhase * math.pi * 2);

      final List<Color> stops;
      if (isMonochrome) {
        stops = [
          primary.withValues(alpha: fillProgress),
          Color.lerp(primary, isDark ? Colors.white : const Color(0xFF3F3F46), 0.18)!
              .withValues(alpha: fillProgress),
          primary.withValues(alpha: fillProgress),
        ];
      } else {
        final cyanHighlight = Color.lerp(primary, const Color(0xFF38BDF8), 0.36)!;
        final violetDepth = Color.lerp(primary, tertiary, 0.34)!;
        stops = [
          primary.withValues(alpha: fillProgress),
          cyanHighlight.withValues(alpha: fillProgress),
          violetDepth.withValues(alpha: fillProgress),
        ];
      }

      final auroraPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment(-0.9 + 0.55 * drift, -0.9 + 0.45 * drift2),
          end: Alignment(0.95 - 0.45 * drift, 0.95 - 0.55 * drift2),
          colors: stops,
          stops: const [0.0, 0.48, 1.0],
        ).createShader(rect);
      canvas.drawRRect(rrect, auroraPaint);

      // Soft upper-left silk specular bloom (modern diffused, never plastic glare)
      final sheenPaint = Paint()
        ..shader = RadialGradient(
          center: Alignment(-0.45 + 0.25 * drift, -0.55 + 0.2 * drift2),
          radius: 0.82,
          colors: [
            Colors.white.withValues(alpha: 0.24 * fillProgress),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(rect);
      canvas.drawRect(rect, sheenPaint);
      canvas.restore();
    }

    // 4. 1.5dp Rotating Fiber-Optic Squircle Perimeter Comet
    if (fillProgress > 0.12 && cometOpacity > 0.01) {
      final cometColor =
          (isMonochrome && isDark) ? const Color(0xFF09090B) : Colors.white;
      final startAngle = cometTurns * math.pi * 2;
      final cometAlpha = fillProgress * cometOpacity;
      final cometStroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..isAntiAlias = true
        ..shader = SweepGradient(
          startAngle: 0.0,
          endAngle: math.pi * 2,
          transform: GradientRotation(startAngle),
          colors: [
            cometColor.withValues(alpha: 0.0),
            cometColor.withValues(alpha: 0.0),
            cometColor.withValues(alpha: 0.22 * cometAlpha),
            cometColor.withValues(alpha: 0.88 * cometAlpha),
            cometColor.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.58, 0.78, 0.95, 1.0],
        ).createShader(rect);
      canvas.drawRRect(rrect.deflate(0.8), cometStroke);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_SquircleAuroraVesselPainter old) =>
      old.primary != primary ||
      old.tertiary != tertiary ||
      old.isDark != isDark ||
      old.isMonochrome != isMonochrome ||
      old.radius != radius ||
      old.fillProgress != fillProgress ||
      old.auroraPhase != auroraPhase ||
      old.breathePhase != breathePhase ||
      old.cometTurns != cometTurns ||
      old.cometOpacity != cometOpacity ||
      old.spotNorm != spotNorm ||
      old.hovered != hovered;
}

/// Direct 60-120fps Flutter port of FlClash's `AppGlyphs.playPause(progress)`:
/// continuously splits a rounded Play triangle into twin aerodynamic wings while
/// rotating `90°` (`π/2 * progress`, including `easeOutBack` overshoot bounce)
/// into twin vertical capsules that support live counter-phase breathing.
class _PlayPauseTwinWingPainter extends CustomPainter {
  const _PlayPauseTwinWingPainter({
    required this.progress,
    required this.color,
    required this.leftScaleY,
    required this.rightScaleY,
  });

  final double progress;
  final Color color;
  final double leftScaleY;
  final double rightScaleY;

  static Offset _turnVertex(double x, double y, double angle) {
    final dx = x - 12.0;
    final dy = y - 12.0;
    final c = math.cos(angle);
    final s = math.sin(angle);
    return Offset(12.0 + dx * c - dy * s, 12.0 + dx * s + dy * c);
  }

  static Path _roundedPolygon(List<Offset> rawPts, List<double> radii, double scale) {
    final pts = <Offset>[];
    final rList = <double>[];
    for (var i = 0; i < rawPts.length; i++) {
      final prev = pts.isNotEmpty ? pts.last : rawPts.last;
      if (pts.isEmpty || (rawPts[i] - prev).distance > 0.04) {
        pts.add(rawPts[i]);
        rList.add(radii[i]);
      }
    }
    final n = pts.length;
    final path = Path();
    if (n < 3) return path;

    for (var i = 0; i < n; i++) {
      final pPrev = pts[(i - 1 + n) % n];
      final pCurr = pts[i];
      final pNext = pts[(i + 1) % n];
      final v1 = pPrev - pCurr;
      final v2 = pNext - pCurr;
      final len1 = v1.distance == 0 ? 1.0 : v1.distance;
      final len2 = v2.distance == 0 ? 1.0 : v2.distance;
      final cut = math.min(rList[i], math.min(len1 * 0.48, len2 * 0.48));
      final start = pCurr + (v1 / len1) * cut;
      final end = pCurr + (v2 / len2) * cut;
      if (i == 0) {
        path.moveTo(start.dx * scale, start.dy * scale);
      } else {
        path.lineTo(start.dx * scale, start.dy * scale);
      }
      if (cut > 0.02) {
        path.quadraticBezierTo(
          pCurr.dx * scale,
          pCurr.dy * scale,
          end.dx * scale,
          end.dy * scale,
        );
      }
    }
    path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24.0;
    final fold = progress.clamp(0.0, 1.0);
    final turn = (math.pi / 2) * progress;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    if (fold <= 0.002) {
      final tri = [
        _turnVertex(8.2, 5.55, turn),
        _turnVertex(19.05, 12.0, turn),
        _turnVertex(8.2, 18.45, turn),
      ];
      canvas.drawPath(_roundedPolygon(tri, const [1.45, 1.45, 1.45], scale), paint);
      return;
    }

    double lerp(double a, double b) => a + (b - a) * fold;
    final seamOverlap = 0.24 * (1.0 - fold);
    final innerR = 1.22 * ((fold - 0.06) / 0.34).clamp(0.0, 1.0);

    // Upper half rotates +90° into the Right vertical capsule
    final upper = [
      _turnVertex(lerp(8.2, 5.8), lerp(5.55, 6.8), turn),
      _turnVertex(lerp(19.05, 18.2), lerp(12.0, 6.8), turn),
      _turnVertex(lerp(19.05, 18.2), lerp(12.0 + seamOverlap, 9.3), turn),
      _turnVertex(lerp(8.2, 5.8), lerp(12.0 + seamOverlap, 9.3), turn),
    ];

    // Lower half rotates +90° into the Left vertical capsule
    final lower = [
      _turnVertex(lerp(8.2, 5.8), lerp(12.0 - seamOverlap, 14.7), turn),
      _turnVertex(lerp(19.05, 18.2), lerp(12.0 - seamOverlap, 14.7), turn),
      _turnVertex(lerp(19.05, 18.2), lerp(12.0, 17.2), turn),
      _turnVertex(lerp(8.2, 5.8), lerp(18.45, 17.2), turn),
    ];

    final rightPath = _roundedPolygon(upper, [1.25, 1.25, innerR, innerR], scale);
    final leftPath = _roundedPolygon(lower, [innerR, innerR, 1.25, 1.25], scale);

    final midY = size.height / 2;

    canvas.save();
    if (leftScaleY != 1.0) {
      canvas.translate(0, midY);
      canvas.scale(1.0, leftScaleY);
      canvas.translate(0, -midY);
    }
    canvas.drawPath(leftPath, paint);
    canvas.restore();

    canvas.save();
    if (rightScaleY != 1.0) {
      canvas.translate(0, midY);
      canvas.scale(1.0, rightScaleY);
      canvas.translate(0, -midY);
    }
    canvas.drawPath(rightPath, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlayPauseTwinWingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.leftScaleY != leftScaleY ||
      old.rightScaleY != rightScaleY;
}

/// Right-to-left luminous ignition light sweep overlay triggered across the
/// Desktop Command Deck and Mobile Hero Card whenever a connection activates.
class AxiomDeckIgnitionSweep extends StatefulWidget {
  const AxiomDeckIgnitionSweep({
    super.key,
    required this.isConnected,
    required this.color,
  });

  final bool isConnected;
  final Color color;

  @override
  State<AxiomDeckIgnitionSweep> createState() => _AxiomDeckIgnitionSweepState();
}

class _AxiomDeckIgnitionSweepState extends State<AxiomDeckIgnitionSweep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 740),
  );

  @override
  void didUpdateWidget(covariant AxiomDeckIgnitionSweep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isConnected && widget.isConnected) {
      if (MediaQuery.maybeDisableAnimationsOf(context) != true) {
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value;
          if (!_controller.isAnimating || t <= 0.001 || t >= 0.999) {
            return const SizedBox.shrink();
          }
          final eased = Curves.easeOutExpo.transform(t);
          final opacity = t < 0.22
              ? (t / 0.22)
              : (1.0 - ((t - 0.22) / 0.78)).clamp(0.0, 1.0);
          final alignX = 0.85 - 1.75 * eased;
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(alignX, 0.0),
                radius: 1.15,
                colors: [
                  widget.color.withValues(
                    alpha: (isDark ? 0.24 : 0.16) * opacity,
                  ),
                  widget.color.withValues(
                    alpha: (isDark ? 0.07 : 0.04) * opacity,
                  ),
                  widget.color.withValues(alpha: 0.0),
                ],
                stops: const [0.0, 0.45, 0.78],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Live emerald status beacon dot with subtle radar pulse when connected.
class AxiomStatusBeacon extends StatefulWidget {
  const AxiomStatusBeacon({
    super.key,
    required this.isConnected,
    this.isBusy = false,
    this.size = 8.0,
  });

  final bool isConnected;
  final bool isBusy;
  final double size;

  @override
  State<AxiomStatusBeacon> createState() => _AxiomStatusBeaconState();
}

class _AxiomStatusBeaconState extends State<AxiomStatusBeacon>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5400),
  );
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.isBusy) {
      _controller.repeat();
    } else if (widget.isConnected) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _syncTicker(wake: _appResumed && widget.isConnected);
  }

  void _syncTicker({bool wake = false}) {
    final reduceMotion =
        mounted && MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (!_appResumed || reduceMotion || (!widget.isConnected && !widget.isBusy)) {
      if (_controller.isAnimating) {
        _controller.stop();
        _controller.value = 0.0;
      }
      return;
    }
    if (widget.isBusy) {
      if (!_controller.isAnimating) _controller.repeat();
    } else if (wake) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant AxiomStatusBeacon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isConnected != widget.isConnected ||
        oldWidget.isBusy != widget.isBusy) {
      _syncTicker(wake: !oldWidget.isConnected && widget.isConnected);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dotColor = widget.isConnected
        ? const Color(0xFF10B981)
        : (widget.isBusy ? const Color(0xFFF59E0B) : scheme.outline);

    return RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final raw = _controller.value;
            final p = (raw * 3.0) % 1.0;
            final activeAnim = _controller.isAnimating &&
                (widget.isConnected || widget.isBusy);
            final fadeTail = widget.isBusy
                ? 1.0
                : (raw < 0.72 ? 1.0 : ((1.0 - raw) / 0.28).clamp(0.0, 1.0));
            final spread = activeAnim && p < 0.72
                ? 6.0 * Curves.easeOut.transform(p / 0.72)
                : 0.0;
            final ringAlpha = activeAnim && p < 0.72
                ? 0.44 * (1.0 - Curves.easeOut.transform(p / 0.72)) * fadeTail
                : 0.0;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dotColor,
                boxShadow: ringAlpha > 0.01
                    ? [
                        BoxShadow(
                          color: dotColor.withValues(alpha: ringAlpha),
                          spreadRadius: spread,
                          blurRadius: 0,
                        ),
                      ]
                    : const [],
              ),
            );
          },
        ),
      ),
    );
  }
}
