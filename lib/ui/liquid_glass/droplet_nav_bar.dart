import 'dart:ui';

import 'package:flutter/material.dart';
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

/// CoolApk / iOS 26 inspired floating Liquid Glass Bottom Bar with an interactive
/// sliding water-droplet bubble (`水滴气泡`) that stretches organically as you drag or switch tabs.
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
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late double _fromPos;
  late double _toPos;
  double _currentPos = 0.0;
  bool _isDragging = false;
  double _dragVelocityNorm = 0.0;

  @override
  void initState() {
    super.initState();
    _fromPos = widget.selectedIndex.toDouble();
    _toPos = widget.selectedIndex.toDouble();
    _currentPos = _toPos;
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    )..addListener(() {
        if (!_isDragging) {
          final t = Curves.easeOutBack.transform(_animController.value);
          setState(() {
            _currentPos = _fromPos + (_toPos - _fromPos) * t;
          });
        }
      });
  }

  @override
  void didUpdateWidget(covariant DropletLiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && !_isDragging) {
      _animateTo(widget.selectedIndex.toDouble());
    }
  }

  void _animateTo(double target) {
    _fromPos = _currentPos;
    _toPos = target;
    _animController
      ..reset()
      ..forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  void _handleDragUpdate(DragUpdateDetails details, double slotWidth) {
    final count = widget.destinations.length;
    if (slotWidth <= 0 || count <= 1) return;

    final deltaPos = details.delta.dx / slotWidth;
    final nextPos = (_currentPos + deltaPos).clamp(0.0, (count - 1).toDouble());
    final nearest = nextPos.round();
    final velocityBoost = (details.delta.dx.abs() / 16.0).clamp(0.0, 1.0);

    setState(() {
      _isDragging = true;
      _currentPos = nextPos;
      _dragVelocityNorm = (_dragVelocityNorm * 0.65) + (velocityBoost * 0.35);
    });

    if (nearest != widget.selectedIndex) {
      HapticFeedback.selectionClick();
      widget.onSelected(nearest);
    }
  }

  void _handleDragEnd(DragEndDetails details) {
    final target =
        _currentPos.round().clamp(0, widget.destinations.length - 1);
    setState(() {
      _isDragging = false;
      _dragVelocityNorm = 0.0;
    });
    if (target != widget.selectedIndex) {
      HapticFeedback.selectionClick();
      widget.onSelected(target);
    }
    _animateTo(target.toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final count = widget.destinations.length;

    // Organic droplet stretch during slide or spring transition
    final animMotion = _animController.isAnimating
        ? (1.0 - (_animController.value - 0.5).abs() * 2.0).clamp(0.0, 1.0)
        : 0.0;
    final stretchFactor =
        _isDragging ? (0.08 + _dragVelocityNorm * 0.16) : (animMotion * 0.12);
    final dropletScaleX = 1.0 + stretchFactor;
    final dropletScaleY = 1.0 - (stretchFactor * 0.38);

    final dockRadius = BorderRadius.circular(32);

    Widget buildInner(double maxWidth) {
      const hPadding = 6.0;
      const vPadding = 5.0;
      const barHeight = 64.0;
      final usableWidth = (maxWidth - hPadding * 2).clamp(120.0, 460.0);
      final slotWidth = usableWidth / count;
      final dropletLeft = hPadding + (_currentPos * slotWidth);

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) {
          _animController.stop();
          setState(() {
            _isDragging = true;
            _dragVelocityNorm = 0.25;
          });
          HapticFeedback.lightImpact();
        },
        onHorizontalDragUpdate: (d) => _handleDragUpdate(d, slotWidth),
        onHorizontalDragEnd: _handleDragEnd,
        child: SizedBox(
          width: usableWidth + hPadding * 2,
          height: barHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Sliding Water-Droplet Bubble
              Positioned(
                left: dropletLeft,
                top: vPadding,
                width: slotWidth,
                height: barHeight - vPadding * 2,
                child: Transform.scale(
                  scaleX: dropletScaleX,
                  scaleY: dropletScaleY,
                  child: _WaterDropletBubble(
                    liquidGlass: widget.liquidGlass,
                    isDragging: _isDragging,
                    isDark: isDark,
                    primary: scheme.primary,
                  ),
                ),
              ),

              // Foreground Tab Icons + Short Labels
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: hPadding),
                child: Row(
                  children: [
                    for (int i = 0; i < count; i++)
                      Expanded(
                        child: _DropletTabItem(
                          destination: widget.destinations[i],
                          proximity:
                              (1.0 - (_currentPos - i).abs()).clamp(0.0, 1.0),
                          onTap: () {
                            if (i != widget.selectedIndex) {
                              HapticFeedback.selectionClick();
                              widget.onSelected(i);
                            }
                            _animateTo(i.toDouble());
                          },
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

    final barDecoration = widget.liquidGlass
        ? BoxDecoration(
            borderRadius: dockRadius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [
                      Colors.white.withValues(alpha: 0.14),
                      Colors.white.withValues(alpha: 0.06),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.78),
                      Colors.white.withValues(alpha: 0.52),
                    ],
            ),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.92),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.45)
                    : const Color(0xFF0F172A).withValues(alpha: 0.12),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          )
        : BoxDecoration(
            borderRadius: dockRadius,
            color: isDark
                ? const Color(0xFF1C222D)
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
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final container = Container(
              decoration: barDecoration,
              child: buildInner(constraints.maxWidth),
            );

            return Center(
              heightFactor: 1,
              child: widget.liquidGlass
                  ? ClipRRect(
                      borderRadius: dockRadius,
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                        child: container,
                      ),
                    )
                  : container,
            );
          },
        ),
      ),
    );
  }
}

class _WaterDropletBubble extends StatelessWidget {
  const _WaterDropletBubble({
    required this.liquidGlass,
    required this.isDragging,
    required this.isDark,
    required this.primary,
  });

  final bool liquidGlass;
  final bool isDragging;
  final bool isDark;
  final Color primary;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(27);

    if (!liquidGlass) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          borderRadius: radius,
          color: primary.withValues(alpha: isDark ? 0.28 : 0.16),
        ),
      );
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: isDragging ? 0.34 : 0.25),
                  primary.withValues(alpha: isDragging ? 0.38 : 0.28),
                  primary.withValues(alpha: 0.14),
                ]
              : [
                  Colors.white.withValues(alpha: 0.96),
                  primary.withValues(alpha: isDragging ? 0.24 : 0.16),
                  Colors.white.withValues(alpha: 0.65),
                ],
        ),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: isDragging ? 0.62 : 0.42)
              : Colors.white.withValues(alpha: 0.98),
          width: isDragging ? 1.5 : 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: primary.withValues(
              alpha: isDark
                  ? (isDragging ? 0.38 : 0.22)
                  : (isDragging ? 0.25 : 0.14),
            ),
            blurRadius: isDragging ? 18 : 12,
            spreadRadius: isDragging ? 1 : 0,
          ),
        ],
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: Container(
          margin: const EdgeInsets.only(top: 3, left: 14, right: 14),
          height: 5,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            gradient: LinearGradient(
              colors: [
                Colors.white.withValues(alpha: 0.0),
                Colors.white.withValues(alpha: isDark ? 0.48 : 0.85),
                Colors.white.withValues(alpha: 0.0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DropletTabItem extends StatelessWidget {
  const _DropletTabItem({
    required this.destination,
    required this.proximity,
    required this.onTap,
  });

  final DropletNavDestination destination;
  final double proximity;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = proximity > 0.5;
    final color = Color.lerp(
      scheme.onSurfaceVariant.withValues(alpha: 0.78),
      scheme.primary,
      proximity,
    )!;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.scale(
              scale: 1.0 + (proximity * 0.10),
              child: Icon(
                active ? destination.selectedIcon : destination.icon,
                size: 22,
                color: color,
              ),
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
    );
  }
}
