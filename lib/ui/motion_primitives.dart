import 'package:flutter/material.dart';

/// Collapsible accordion body that animates height + opacity smoothly on expand
/// and collapse (exit faster than entrance), unmounting its child completely
/// once dismissed so collapsed regional buckets incur zero layout cost.
class AxiomCollapsibleSection extends StatefulWidget {
  const AxiomCollapsibleSection({
    super.key,
    required this.expanded,
    required this.child,
    this.itemCount = 0,
  });

  final bool expanded;
  final Widget child;
  final int itemCount;

  @override
  State<AxiomCollapsibleSection> createState() =>
      _AxiomCollapsibleSectionState();
}

class _AxiomCollapsibleSectionState extends State<AxiomCollapsibleSection>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  Duration get _expandDuration => Duration(
        milliseconds: widget.itemCount > 36 ? 145 : 210,
      );

  Duration get _collapseDuration => Duration(
        milliseconds: widget.itemCount > 36 ? 115 : 165,
      );

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _expandDuration,
      reverseDuration: _collapseDuration,
      value: widget.expanded ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant AxiomCollapsibleSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = _expandDuration;
    _controller.reverseDuration = _collapseDuration;

    if (widget.expanded != oldWidget.expanded) {
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) == true;
      if (reduceMotion) {
        _controller.value = widget.expanded ? 1.0 : 0.0;
      } else if (widget.expanded) {
        _controller.forward();
      } else {
        _controller.reverse();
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
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        if (_controller.isDismissed && !widget.expanded) {
          return const SizedBox.shrink();
        }
        final isExpanding = widget.expanded;
        final curvedHeight = isExpanding
            ? Curves.easeOutCubic.transform(_controller.value)
            : Curves.easeInOutCubic.transform(_controller.value);
        final curvedOpacity = Curves.easeOut.transform(
          ((_controller.value - 0.10) / 0.90).clamp(0.0, 1.0),
        );

        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: curvedHeight,
            child: Opacity(
              opacity: curvedOpacity,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// Preserves all child tab states and scroll positions inside an [IndexedStack]
/// while playing a crisp directional fade-through + micro-glide on tab switch.
class AxiomIndexedFadeStack extends StatefulWidget {
  const AxiomIndexedFadeStack({
    super.key,
    required this.index,
    required this.children,
    this.axis = Axis.horizontal,
  });

  final int index;
  final List<Widget> children;
  final Axis axis;

  @override
  State<AxiomIndexedFadeStack> createState() => _AxiomIndexedFadeStackState();
}

class _AxiomIndexedFadeStackState extends State<AxiomIndexedFadeStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  double _direction = 1.0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 175),
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant AxiomIndexedFadeStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index) {
      _direction = widget.index > oldWidget.index ? 1.0 : -1.0;
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) == true;
      if (reduceMotion) {
        _controller.value = 1.0;
      } else {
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
    return AnimatedBuilder(
      animation: _controller,
      child: IndexedStack(
        index: widget.index,
        children: widget.children,
      ),
      builder: (context, child) {
        final raw = _controller.value;
        if (raw >= 0.999) return child!;
        final t = Curves.easeOutCubic.transform(raw);
        final opacity = (0.76 + 0.24 * t).clamp(0.0, 1.0);
        final shift = (1.0 - t) * (widget.axis == Axis.horizontal ? 5.5 : 4.5) * _direction;
        final offset = widget.axis == Axis.horizontal
            ? Offset(shift, 0)
            : Offset(0, shift);
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: offset,
            child: child,
          ),
        );
      },
    );
  }
}

/// Compact inline value / badge switcher that crossfades and micro-glides (`3dp`)
/// when text or status changes, keeping alignment pinned to prevent horizontal jitter.
class AxiomSmoothValueSwitcher extends StatelessWidget {
  const AxiomSmoothValueSwitcher({
    super.key,
    required this.child,
    this.alignment = Alignment.centerLeft,
    this.duration = const Duration(milliseconds: 165),
  });

  final Widget child;
  final AlignmentGeometry alignment;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (reduceMotion) return child;

    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) {
        return Stack(
          alignment: alignment,
          children: <Widget>[
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        );
      },
      transitionBuilder: (child, animation) {
        final slide = Tween<Offset>(
          begin: const Offset(0, 0.14),
          end: Offset.zero,
        ).animate(animation);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: slide,
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// Equal-slot segmented track with a physical sliding pill thumb (`AnimatedPositioned`).
class AxiomSlidingSegmentedTrack extends StatelessWidget {
  const AxiomSlidingSegmentedTrack({
    super.key,
    required this.count,
    required this.selectedIndex,
    required this.height,
    required this.trackRadius,
    required this.thumbRadius,
    required this.trackColor,
    required this.thumbColor,
    this.trackPadding = 3.5,
    this.gap = 3.0,
    this.trackBorder,
    this.thumbShadows = const [],
    required this.itemBuilder,
    required this.onSelect,
  });

  final int count;
  final int? selectedIndex;
  final double height;
  final double trackRadius;
  final double thumbRadius;
  final Color trackColor;
  final Color thumbColor;
  final double trackPadding;
  final double gap;
  final BoxBorder? trackBorder;
  final List<BoxShadow> thumbShadows;
  final Widget Function(BuildContext context, int index, bool selected)
      itemBuilder;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) == true;
    final hasSelection =
        selectedIndex != null && selectedIndex! >= 0 && selectedIndex! < count;
    final clampedIndex = hasSelection ? selectedIndex!.clamp(0, count - 1) : 0;

    return Container(
      padding: EdgeInsets.all(trackPadding),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(trackRadius),
        border: trackBorder,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final totalGap = gap * (count - 1);
          final slotWidth =
              ((constraints.maxWidth - totalGap) / count).clamp(0.0, double.infinity);
          final thumbLeft = clampedIndex * (slotWidth + gap);

          return SizedBox(
            height: height,
            child: Stack(
              children: [
                if (hasSelection)
                  AnimatedPositioned(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 195),
                    curve: Curves.easeOutCubic,
                    left: thumbLeft,
                    top: 0,
                    bottom: 0,
                    width: slotWidth,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: thumbColor,
                          borderRadius: BorderRadius.circular(thumbRadius),
                          boxShadow: thumbShadows,
                        ),
                      ),
                    ),
                  ),
                Row(
                  children: [
                    for (var i = 0; i < count; i++) ...[
                      if (i > 0) SizedBox(width: gap),
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onSelect(i),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: SizedBox(
                              height: height,
                              child: Center(
                                child: itemBuilder(
                                  context,
                                  i,
                                  hasSelection && i == clampedIndex,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Crisp Windows / Desktop horizontal shared-axis page transition (`14dp` glide + fade).
class AxiomDesktopPageTransitionsBuilder extends PageTransitionsBuilder {
  const AxiomDesktopPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (route.isFirst ||
        MediaQuery.maybeDisableAnimationsOf(context) == true) {
      return child;
    }
    final curvedIn = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final curvedSecondary = CurvedAnimation(
      parent: secondaryAnimation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return SlideTransition(
      position: Tween<Offset>(
        begin: Offset.zero,
        end: const Offset(-0.018, 0),
      ).animate(curvedSecondary),
      child: FadeTransition(
        opacity: curvedIn,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.024, 0),
            end: Offset.zero,
          ).animate(curvedIn),
          child: child,
        ),
      ),
    );
  }
}
