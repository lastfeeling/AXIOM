import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/theme.dart';
import '../ui/motion_primitives.dart';

/// Shared Architectural Inset-Sheet surface & hairline tokens for Windows / wide
/// desktop (`width >= 720`), faithfully mirroring AXIOM's redesigned Desktop UI
/// while respecting Light, Dark, Pure Black OLED, and all 4 color styles.
class AxiomDesktopColors {
  const AxiomDesktopColors._({
    required this.railBg,
    required this.sheetBg,
    required this.subtleBg,
    required this.hoverBg,
    required this.border,
    required this.borderStrong,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.isDark,
  });

  final Color railBg;
  final Color sheetBg;
  final Color subtleBg;
  final Color hoverBg;
  final Color border;
  final Color borderStrong;
  final Color ink;
  final Color ink2;
  final Color ink3;
  final bool isDark;

  static AxiomDesktopColors of(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final isOled = isDark && scheme.surface == Colors.black;

    final pageColor = MifanSurfaceLevel.page.colorOf(scheme);
    final cardColor = MifanSurfaceLevel.card.colorOf(scheme);
    final blockColor = MifanSurfaceLevel.block.colorOf(scheme);

    if (!isDark) {
      return AxiomDesktopColors._(
        railBg: Color.lerp(pageColor, const Color(0xFFF5F6F8), 0.5)!,
        sheetBg: Color.lerp(cardColor, Colors.white, 0.65)!,
        subtleBg: Color.lerp(cardColor, blockColor, 0.52)!,
        hoverBg: const Color(0xFF111827).withValues(alpha: 0.04),
        border: const Color(0xFF111827).withValues(alpha: 0.08),
        borderStrong: const Color(0xFF111827).withValues(alpha: 0.17),
        ink: scheme.onSurface,
        ink2: scheme.onSurfaceVariant,
        ink3: scheme.outline,
        isDark: false,
      );
    }

    if (isOled) {
      return AxiomDesktopColors._(
        railBg: Colors.black,
        sheetBg: const Color(0xFF0A0B10),
        subtleBg: const Color(0xFF12141B),
        hoverBg: Colors.white.withValues(alpha: 0.055),
        border: Colors.white.withValues(alpha: 0.09),
        borderStrong: Colors.white.withValues(alpha: 0.18),
        ink: scheme.onSurface,
        ink2: scheme.onSurfaceVariant,
        ink3: scheme.outline,
        isDark: true,
      );
    }

    return AxiomDesktopColors._(
      railBg: Color.lerp(scheme.surfaceContainerLowest, const Color(0xFF0B0D11), 0.55)!,
      sheetBg: Color.lerp(scheme.surfaceContainerLow, const Color(0xFF12151C), 0.55)!,
      subtleBg: Color.lerp(scheme.surfaceContainer, const Color(0xFF171B24), 0.5)!,
      hoverBg: Colors.white.withValues(alpha: 0.045),
      border: Colors.white.withValues(alpha: 0.08),
      borderStrong: Colors.white.withValues(alpha: 0.17),
      ink: scheme.onSurface,
      ink2: scheme.onSurfaceVariant,
      ink3: scheme.outline,
      isDark: true,
    );
  }
}

/// Integrated `56dp` Desktop Top Bar pinned to the top edge of the Inset Sheet
/// with a `1px` bottom hairline divider.
class DesktopSheetTopBar extends StatelessWidget {
  const DesktopSheetTopBar({
    super.key,
    required this.title,
    this.leadingExtras = const [],
    this.trailing = const [],
  });

  final String title;
  final List<Widget> leadingExtras;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final dk = AxiomDesktopColors.of(context);
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: dk.sheetBg,
        border: Border(
          bottom: BorderSide(color: dk.border, width: 1),
        ),
      ),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              color: dk.ink,
            ),
          ),
          if (leadingExtras.isNotEmpty) ...[
            const SizedBox(width: 12),
            Container(width: 1, height: 16, color: dk.border),
            const SizedBox(width: 12),
            ...leadingExtras,
          ],
          const Spacer(),
          ...trailing,
        ],
      ),
    );
  }
}

/// Compact architectural outline button (`32dp` height, `8dp` radius) used in
/// Desktop top bars (Ping, + Import, Update All, New Group, Config Preview).
class DesktopActionButton extends StatelessWidget {
  const DesktopActionButton({
    super.key,
    required this.label,
    this.icon,
    this.leadingWidget,
    this.primary = false,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final Widget? leadingWidget;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dk = AxiomDesktopColors.of(context);
    final bg = primary ? scheme.primary : dk.sheetBg;
    final fg = primary ? scheme.onPrimary : dk.ink;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: primary
            ? BorderSide.none
            : BorderSide(color: dk.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: primary
            ? Colors.white.withValues(alpha: 0.08)
            : dk.hoverBg,
        child: SizedBox(
          height: 32,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leadingWidget != null) ...[
                  leadingWidget!,
                  const SizedBox(width: 6),
                ] else if (icon != null) ...[
                  Icon(icon, size: 15, color: fg),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Crisp `32dp` icon-only desktop toolbar button (Refresh, Import, etc.).
class DesktopIconButton extends StatelessWidget {
  const DesktopIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.size = 32,
    this.iconSize = 16,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final dk = AxiomDesktopColors.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: dk.hoverBg,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, size: iconSize, color: dk.ink2),
          ),
        ),
      ),
    );
  }
}

/// Recessed compact segmented switcher (Rule | Abroad | Global | Direct,
/// Manual | Auto | Smart, Default | Latency | Name, System | TUN | Port)
/// matching desktop-pro.css `.dk-seg`.
class DesktopSegmentBar<T> extends StatelessWidget {
  const DesktopSegmentBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
    this.expand = false,
  });

  final List<({T value, String label, IconData? icon})> items;
  final T? selected;
  final ValueChanged<T> onChanged;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final dk = AxiomDesktopColors.of(context);
    final activeBg = dk.isDark
        ? Colors.white.withValues(alpha: 0.10)
        : dk.sheetBg;

    if (expand && items.isNotEmpty) {
      final selectedIdx = selected == null
          ? -1
          : items.indexWhere((e) => e.value == selected);
      final int? safeIdx = selectedIdx >= 0 ? selectedIdx : null;
      return AxiomSlidingSegmentedTrack(
        count: items.length,
        selectedIndex: safeIdx,
        height: 26,
        trackRadius: 8,
        thumbRadius: 6,
        trackPadding: 2,
        gap: 2,
        trackColor: dk.subtleBg,
        thumbColor: activeBg,
        trackBorder: Border.all(color: dk.border, width: 1),
        thumbShadows: !dk.isDark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.07),
                  blurRadius: 2,
                  offset: const Offset(0, 1),
                ),
              ]
            : const [],
        onSelect: (idx) {
          final target = items[idx].value;
          if (target == selected) return;
          HapticFeedback.selectionClick();
          onChanged(target);
        },
        itemBuilder: (context, idx, isSelected) {
          final item = items[idx];
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (item.icon != null) ...[
                  Icon(
                    item.icon,
                    size: 12,
                    color: isSelected ? dk.ink : dk.ink2,
                  ),
                  const SizedBox(width: 3),
                ],
                Flexible(
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    style: TextStyle(
                      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
                      fontSize: 12,
                      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                      color: isSelected ? dk.ink : dk.ink2,
                    ),
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    }

    final children = <Widget>[
      for (final item in items)
        _buildSegment(
          context: context,
          dk: dk,
          activeBg: activeBg,
          item: item,
          isSelected: item.value == selected,
        ),
    ];

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: dk.subtleBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: dk.border, width: 1),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: expand
            ? [for (final c in children) Expanded(child: c)]
            : children,
      ),
    );
  }

  Widget _buildSegment({
    required BuildContext context,
    required AxiomDesktopColors dk,
    required Color activeBg,
    required ({T value, String label, IconData? icon}) item,
    required bool isSelected,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (isSelected) return;
        HapticFeedback.selectionClick();
        onChanged(item.value);
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          height: 26,
          padding: EdgeInsets.symmetric(horizontal: expand ? 4 : 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? activeBg : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            boxShadow: (isSelected && !dk.isDark)
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.07),
                      blurRadius: 2,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : const [],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (item.icon != null) ...[
                Icon(
                  item.icon,
                  size: 12,
                  color: isSelected ? dk.ink : dk.ink2,
                ),
                const SizedBox(width: 3),
              ],
              Flexible(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    color: isSelected ? dk.ink : dk.ink2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact inline desktop search box (`32dp` height, `8dp` radius) for top bars.
class DesktopInlineSearch extends StatefulWidget {
  const DesktopInlineSearch({
    super.key,
    required this.hintText,
    required this.value,
    required this.onChanged,
    required this.onClear,
    this.width = 216,
  });

  final String hintText;
  final String value;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final double width;

  @override
  State<DesktopInlineSearch> createState() => _DesktopInlineSearchState();
}

class _DesktopInlineSearchState extends State<DesktopInlineSearch> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );

  @override
  void didUpdateWidget(covariant DesktopInlineSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dk = AxiomDesktopColors.of(context);
    return Container(
      width: widget.width,
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: dk.subtleBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: dk.border, width: 1),
      ),
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 15, color: dk.ink3),
          const SizedBox(width: 7),
          Expanded(
            child: TextField(
              controller: _controller,
              onChanged: widget.onChanged,
              style: TextStyle(fontSize: 12.5, color: dk.ink),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.zero,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                hintText: widget.hintText,
                hintStyle: TextStyle(fontSize: 12.5, color: dk.ink3),
              ),
            ),
          ),
          if (widget.value.isNotEmpty)
            GestureDetector(
              onTap: widget.onClear,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Icon(Icons.close_rounded, size: 14, color: dk.ink3),
              ),
            ),
        ],
      ),
    );
  }
}
