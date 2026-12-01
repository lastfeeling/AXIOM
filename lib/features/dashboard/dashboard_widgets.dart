import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/clash_api/exit_ip_prober.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../../models/telemetry.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

/// Clean Hero Connection Card with integrated racing Exit IP & Region row.
class HeroConnectionCard extends ConsumerWidget {
  const HeroConnectionCard({
    super.key,
    required this.ui,
    required this.liquidGlass,
  });

  final AppUiState ui;
  final bool liquidGlass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(appStateProvider.notifier);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final isBusy = ui.connectionState == VpnConnectionState.connecting ||
        ui.connectionState == VpnConnectionState.disconnecting;
    final group = ui.activeGroup;
    final nodeCount = ui.activeGroupNodes.length;
    final selectionMode = ui.effectiveNodeSelectionMode;
    final isChainedActive =
        !group.isFullProfile && (ui.activeNode?.isChained ?? false);

    final activeTitle = group.isFullProfile
        ? ui.activeDisplayNodeName
        : (ui.isAutoFastestSelected
            ? ui.activeDisplayNodeName
            : (ui.activeNode?.name ?? '未选择节点'));

    final activeDelay = (!group.isFullProfile && !ui.isAutoFastestSelected)
        ? (ui.activeNode?.latencyMs ?? ui.activeNode?.tcpPingMs)
        : null;

    final showExitIpRow = isConnected ||
        ui.exitIp != null ||
        ui.isProbingExitIp ||
        ui.exitIpError != null;

    final isWide = MediaQuery.sizeOf(context).width >= 720;

    if (isWide) {
      return _buildDesktopStatusBar(
        context: context,
        scheme: scheme,
        notifier: notifier,
        isConnected: isConnected,
        isBusy: isBusy,
        group: group,
        nodeCount: nodeCount,
        activeTitle: activeTitle,
        activeDelay: activeDelay,
        selectionMode: selectionMode,
        isChainedActive: isChainedActive,
        showExitIpRow: showExitIpRow,
      );
    }

    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      highlighted: isConnected,
      borderRadius: 20,
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isConnected
                                ? const Color(0xFF10B981)
                                : (isBusy
                                    ? const Color(0xFFF59E0B)
                                    : scheme.outline),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          ui.connectionState.displayName,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isConnected
                                ? const Color(0xFF10B981)
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                        if (group.isFullProfile) ...[
                          const SizedBox(width: 7),
                          _HeroMiniBadge(
                            label: '配置档',
                            color: scheme.onSurfaceVariant,
                            bgColor: MifanSurfaceLevel.block.colorOf(scheme),
                          ),
                        ] else if (selectionMode ==
                            NodeSelectionMode.smart) ...[
                          const SizedBox(width: 7),
                          _HeroMiniBadge(
                            label: '智能避障',
                            color: scheme.tertiary,
                            bgColor: scheme.tertiary.withValues(alpha: 0.12),
                          ),
                        ],
                        if (isChainedActive) ...[
                          const SizedBox(width: 6),
                          _HeroMiniBadge(
                            label: '链式',
                            color: scheme.primary,
                            bgColor: scheme.primary.withValues(alpha: 0.12),
                          ),
                        ],
                        if (!Platform.isAndroid && !Platform.isIOS) ...[
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () {
                              const modes = [
                                InboundTakeoverMode.systemProxy,
                                InboundTakeoverMode.tun,
                                InboundTakeoverMode.proxyOnly,
                              ];
                              final nextMode = modes[(modes.indexOf(
                                          ui.data.settings.takeoverMode) +
                                      1) %
                                  modes.length];
                              notifier.setTakeoverModeAndReconnectIfNeeded(
                                nextMode,
                              );
                            },
                            child: _HeroMiniBadge(
                              label: ui.data.settings.takeoverMode.shortLabel,
                              color: scheme.onSurfaceVariant,
                              bgColor: MifanSurfaceLevel.block.colorOf(scheme),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            activeTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 17.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        if (activeDelay != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            formatLatency(activeDelay),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color:
                                  MifanTheme.latencyColor(activeDelay, context),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    if (isConnected)
                      RepaintBoundary(
                        child: Consumer(
                          builder: (context, ref, _) {
                            final traffic = ref.watch(liveTrafficProvider);
                            return Text(
                              '↑ ${formatSpeed(traffic.upBytesPerSec)}   ↓ ${formatSpeed(traffic.downBytesPerSec)}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            );
                          },
                        ),
                      )
                    else
                      Text(
                        '${group.name} · $nodeCount 个节点',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: isBusy
                    ? null
                    : () {
                        HapticFeedback.mediumImpact();
                        notifier.toggleConnect();
                      },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isConnected ? scheme.error : scheme.primary,
                    boxShadow: [
                      BoxShadow(
                        color: (isConnected ? scheme.error : scheme.primary)
                            .withValues(alpha: 0.28),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Center(
                    child: isBusy
                        ? SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: isConnected
                                  ? scheme.onError
                                  : scheme.onPrimary,
                            ),
                          )
                        : Icon(
                            isConnected
                                ? Icons.power_settings_new_rounded
                                : Icons.play_arrow_rounded,
                            color:
                                isConnected ? scheme.onError : scheme.onPrimary,
                            size: 28,
                          ),
                  ),
                ),
              ),
            ],
          ),
          if (showExitIpRow) ...[
            const SizedBox(height: 11),
            Divider(
              height: 0.6,
              thickness: 0.6,
              color: scheme.onSurface.withValues(alpha: 0.08),
            ),
            const SizedBox(height: 8),
            _ExitIpStrip(
              exitIp: ui.exitIp,
              isProbing: ui.isProbingExitIp,
              error: ui.exitIpError,
              canRefresh: isConnected,
              onRefresh: () {
                HapticFeedback.selectionClick();
                notifier.refreshExitIp();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDesktopStatusBar({
    required BuildContext context,
    required ColorScheme scheme,
    required AppStateNotifier notifier,
    required bool isConnected,
    required bool isBusy,
    required SubscriptionGroup group,
    required int nodeCount,
    required String activeTitle,
    required int? activeDelay,
    required NodeSelectionMode selectionMode,
    required bool isChainedActive,
    required bool showExitIpRow,
  }) {
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);

    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      highlighted: isConnected,
      borderRadius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isConnected
                  ? const Color(0xFF10B981)
                  : (isBusy ? const Color(0xFFF59E0B) : scheme.outline),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        activeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (activeDelay != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        formatLatency(activeDelay),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: MifanTheme.latencyColor(activeDelay, context),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                    if (!group.isFullProfile &&
                        selectionMode == NodeSelectionMode.smart) ...[
                      const SizedBox(width: 8),
                      _HeroMiniBadge(
                        label: '智能避障',
                        color: scheme.tertiary,
                        bgColor: scheme.tertiary.withValues(alpha: 0.12),
                      ),
                    ],
                    if (isChainedActive) ...[
                      const SizedBox(width: 6),
                      _HeroMiniBadge(
                        label: '链式',
                        color: scheme.primary,
                        bgColor: scheme.primary.withValues(alpha: 0.12),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                if (isConnected)
                  RepaintBoundary(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final traffic = ref.watch(liveTrafficProvider);
                        return Text(
                          '${ui.connectionState.displayName} · ↑ ${formatSpeed(traffic.upBytesPerSec)}  ↓ ${formatSpeed(traffic.downBytesPerSec)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        );
                      },
                    ),
                  )
                else
                  Text(
                    '${ui.connectionState.displayName} · ${group.name} ($nodeCount 个节点)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (showExitIpRow) ...[
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Material(
                color: blockBg,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: isConnected ? notifier.refreshExitIp : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: _ExitIpStrip(
                      exitIp: ui.exitIp,
                      isProbing: ui.isProbingExitIp,
                      error: ui.exitIpError,
                      canRefresh: isConnected,
                      compact: true,
                      onRefresh: null,
                    ),
                  ),
                ),
              ),
            ),
          ] else if (group.isFullProfile) ...[
            const SizedBox(width: 10),
            _HeroMiniBadge(
              label: '配置档分流',
              color: scheme.onSurfaceVariant,
              bgColor: blockBg,
            ),
          ],
          const SizedBox(width: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: isConnected ? scheme.error : scheme.primary,
              foregroundColor: isConnected ? scheme.onError : scheme.onPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: isBusy ? null : notifier.toggleConnect,
            icon: isBusy
                ? SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: isConnected ? scheme.onError : scheme.onPrimary,
                    ),
                  )
                : Icon(
                    isConnected
                        ? Icons.power_settings_new_rounded
                        : Icons.play_arrow_rounded,
                    size: 18,
                  ),
            label: Text(
              isConnected ? '断开代理' : '启动代理',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroMiniBadge extends StatelessWidget {
  const _HeroMiniBadge({
    required this.label,
    required this.color,
    required this.bgColor,
  });

  final String label;
  final Color color;
  final Color bgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

/// Clickable multi-source racing Exit IP & ISO Country Code readout (zero Unicode emojis).
class _ExitIpStrip extends StatelessWidget {
  const _ExitIpStrip({
    required this.exitIp,
    required this.isProbing,
    required this.error,
    required this.canRefresh,
    this.compact = false,
    required this.onRefresh,
  });

  final ExitIpInfo? exitIp;
  final bool isProbing;
  final String? error;
  final bool canRefresh;
  final bool compact;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final info = exitIp;

    Widget content;
    if (isProbing && info == null) {
      content = Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: scheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '检测出口 IP',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    } else if (info != null) {
      final code = info.normalizedCountryCode;
      final region = info.regionDisplayName;
      content = Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          Icon(
            Icons.public_rounded,
            size: 15,
            color: scheme.primary,
          ),
          const SizedBox(width: 6),
          if (code.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                code,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                  letterSpacing: 0.3,
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          if (compact)
            Flexible(
              child: Text(
                info.ip,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            )
          else
            Expanded(
              child: Text(
                '$region · ${info.ip}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          if (canRefresh) ...[
            const SizedBox(width: 6),
            isProbing
                ? SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: scheme.primary,
                    ),
                  )
                : Icon(
                    Icons.refresh_rounded,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
          ],
        ],
      );
    } else {
      content = Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          Icon(
            Icons.public_off_rounded,
            size: 15,
            color: error != null ? scheme.error : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          if (compact)
            Flexible(
              child: Text(
                error != null ? '出口检测失败 · 重试' : '检测出口 IP',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: error != null ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            )
          else
            Expanded(
              child: Text(
                error != null ? '出口检测失败 · 重试' : '检测出口 IP',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: error != null ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ),
          if (canRefresh) ...[
            const SizedBox(width: 6),
            Icon(
              Icons.refresh_rounded,
              size: 14,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ],
      );
    }

    if (onRefresh == null) return content;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canRefresh ? onRefresh : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
          child: content,
        ),
      ),
    );
  }
}

/// Compact Dashboard mode controls:
/// - 分流: `规则 | 海外 | 全局 | 直连`
/// - 选路: `手动 | 自动 | 智能`
class DashboardModeControlCard extends StatelessWidget {
  const DashboardModeControlCard({
    super.key,
    required this.routingPreset,
    required this.selectionMode,
    required this.onRoutingPresetChanged,
    required this.onSelectionModeChanged,
  });

  final RoutingPreset routingPreset;
  final NodeSelectionMode selectionMode;
  final ValueChanged<RoutingPreset> onRoutingPresetChanged;
  final ValueChanged<NodeSelectionMode> onSelectionModeChanged;

  static String _presetShortLabel(RoutingPreset p) => switch (p) {
        RoutingPreset.bypassLanAndCn => '规则',
        RoutingPreset.gfwOnly => '海外',
        RoutingPreset.globalProxy => '全局',
        RoutingPreset.directAll => '直连',
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    final segStyle = ButtonStyle(
      visualDensity: const VisualDensity(horizontal: -3, vertical: -2.5),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding:
          const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)),
      side: WidgetStatePropertyAll(
        BorderSide(color: scheme.onSurface.withValues(alpha: 0.10), width: 0.8),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
    const segTextStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
    );

    final routingRow = Row(
      children: [
        SizedBox(
          width: 34,
          child: Text(
            '模式',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: SegmentedButton<RoutingPreset>(
            showSelectedIcon: false,
            style: segStyle,
            segments: [
              for (final preset in RoutingPreset.values)
                ButtonSegment<RoutingPreset>(
                  value: preset,
                  label: Text(
                    _presetShortLabel(preset),
                    maxLines: 1,
                    softWrap: false,
                    style: segTextStyle,
                  ),
                ),
            ],
            selected: {routingPreset},
            onSelectionChanged: (values) {
              if (values.isEmpty) return;
              HapticFeedback.selectionClick();
              onRoutingPresetChanged(values.first);
            },
          ),
        ),
      ],
    );

    final selectionRow = Row(
      children: [
        SizedBox(
          width: 34,
          child: Text(
            '选路',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: SegmentedButton<NodeSelectionMode>(
            showSelectedIcon: false,
            style: segStyle,
            segments: [
              for (final mode in NodeSelectionMode.values)
                ButtonSegment<NodeSelectionMode>(
                  value: mode,
                  label: Text(
                    mode.shortLabel,
                    maxLines: 1,
                    softWrap: false,
                    style: segTextStyle,
                  ),
                ),
            ],
            selected: {selectionMode},
            onSelectionChanged: (values) {
              if (values.isEmpty) return;
              HapticFeedback.selectionClick();
              onSelectionModeChanged(values.first);
            },
          ),
        ),
      ],
    );

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: isWide
            ? Row(
                children: [
                  Expanded(flex: 11, child: routingRow),
                  const SizedBox(width: 16),
                  Expanded(flex: 9, child: selectionRow),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  routingRow,
                  const SizedBox(height: 9),
                  selectionRow,
                ],
              ),
      ),
    );
  }
}

/// Compact multi-subscription picker bar with sort control and collapse toggle:
/// `[ 📂 ActiveGroup (147) ▾ ]  [ ⇅ ]  [ ⌃ ]`
class GroupPickerBar extends StatelessWidget {
  const GroupPickerBar({
    super.key,
    required this.activeGroup,
    required this.nodeCount,
    required this.groupCount,
    required this.collapsed,
    required this.onOpenPicker,
    required this.onSortSelected,
    required this.onToggleCollapse,
  });

  final SubscriptionGroup activeGroup;
  final int nodeCount;
  final int groupCount;
  final bool collapsed;
  final VoidCallback onOpenPicker;
  final ValueChanged<NodeSortMode> onSortSelected;
  final VoidCallback onToggleCollapse;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    return Row(
      children: [
        Expanded(
          child: Material(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onOpenPicker,
              child: SizedBox(
                height: 44,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Icon(
                        activeGroup.isAggregated
                            ? Icons.hub_rounded
                            : (activeGroup.isFullProfile
                                ? Icons.layers_rounded
                                : (activeGroup.isRemote
                                    ? Icons.cloud_done_outlined
                                    : Icons.folder_outlined)),
                        size: 18,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          activeGroup.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: blockBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '$nodeCount',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (groupCount > 1) ...[
                        const SizedBox(width: 4),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        if (!collapsed) ...[
          if (isWide)
            Container(
              height: 44,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final mode in NodeSortMode.values)
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onSortSelected(mode);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: activeGroup.sortMode == mode
                              ? scheme.primary.withValues(alpha: 0.14)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          switch (mode) {
                            NodeSortMode.defaultOrder => '默认',
                            NodeSortMode.latency => '延迟',
                            NodeSortMode.name => '名称',
                          },
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: activeGroup.sortMode == mode
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: activeGroup.sortMode == mode
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            )
          else
            Material(
              color: cardBg,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: PopupMenuButton<NodeSortMode>(
                tooltip: '节点排序：${activeGroup.sortMode.shortLabel}',
                onSelected: (mode) {
                  HapticFeedback.selectionClick();
                  onSortSelected(mode);
                },
                itemBuilder: (_) => [
                  for (final mode in NodeSortMode.values)
                    CheckedPopupMenuItem<NodeSortMode>(
                      value: mode,
                      checked: activeGroup.sortMode == mode,
                      child: Text(mode.displayName),
                    ),
                ],
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(
                    Icons.swap_vert_rounded,
                    size: 20,
                    color: activeGroup.sortMode == NodeSortMode.defaultOrder
                        ? scheme.onSurfaceVariant
                        : scheme.primary,
                  ),
                ),
              ),
            ),
          const SizedBox(width: 8),
        ],
        Material(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Tooltip(
            message: collapsed ? '展开节点列表' : '收起节点列表',
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                onToggleCollapse();
              },
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: AnimatedRotation(
                    turns: collapsed ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.keyboard_arrow_up_rounded,
                      size: 22,
                      color: collapsed
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Searchable bottom sheet for switching between many subscriptions/groups (10–50+).
class GroupPickerSheet extends StatefulWidget {
  const GroupPickerSheet({
    super.key,
    required this.groups,
    required this.activeGroupId,
    required this.nodeCountOf,
    required this.onSelected,
  });

  final List<SubscriptionGroup> groups;
  final String activeGroupId;
  final int Function(String groupId) nodeCountOf;
  final ValueChanged<String> onSelected;

  @override
  State<GroupPickerSheet> createState() => _GroupPickerSheetState();
}

class _GroupPickerSheetState extends State<GroupPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.groups
        : widget.groups
            .where((g) => g.name.toLowerCase().contains(q))
            .toList();

    return DraggableScrollableSheet(
      initialChildSize: widget.groups.length > 6 ? 0.72 : 0.50,
      minChildSize: 0.36,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 12, 8),
            child: Row(
              children: [
                Text(
                  '切换分组 (${widget.groups.length})',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          if (widget.groups.length >= 5)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded, size: 20),
                  hintText: '搜索订阅或分组',
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          Expanded(
            child: ListView.separated(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
              itemCount: filtered.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, idx) {
                final g = filtered[idx];
                final selected = g.id == widget.activeGroupId;
                final count = widget.nodeCountOf(g.id);
                final info = g.aggregatedTrafficInfo;
                return Material(
                  color: selected
                      ? scheme.primary.withValues(alpha: 0.13)
                      : MifanSurfaceLevel.card.colorOf(scheme),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: selected
                        ? BorderSide(
                            color: scheme.primary.withValues(alpha: 0.65),
                            width: 1.3,
                          )
                        : BorderSide.none,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      Navigator.pop(context);
                      widget.onSelected(g.id);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                g.isAggregated
                                    ? Icons.hub_rounded
                                    : (g.isFullProfile
                                        ? Icons.layers_rounded
                                        : (g.isRemote
                                            ? Icons.cloud_done_outlined
                                            : Icons.folder_outlined)),
                                size: 18,
                                color: selected
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  g.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: selected
                                        ? scheme.primary
                                        : scheme.onSurface,
                                  ),
                                ),
                              ),
                              if (g.isPinned) ...[
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.push_pin_rounded,
                                  size: 14,
                                  color: scheme.primary,
                                ),
                              ],
                              const SizedBox(width: 8),
                              Text(
                                '$count 节点',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              if (selected) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                              ],
                            ],
                          ),
                          if (info != null && info.totalBytes > 0) ...[
                            const SizedBox(height: 7),
                            Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(3),
                                    child: LinearProgressIndicator(
                                      value: info.usageRatio,
                                      minHeight: 3.5,
                                      backgroundColor:
                                          MifanSurfaceLevel.block.colorOf(scheme),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  '${formatBytes(info.usedBytes)} / ${formatBytes(info.totalBytes)}',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: scheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Unified equal-width 2-column (mobile) / 3-4 column (tablet/desktop) node & policy tile.
/// Used identically for BOTH Full Profile policy groups and Node List groups!
class UnifiedNodeGridTile extends StatelessWidget {
  const UnifiedNodeGridTile({
    super.key,
    required this.width,
    required this.label,
    required this.selected,
    required this.isTesting,
    this.memberNode,
    this.isPolicyGroup = false,
    this.isAutoFastest = false,
    this.sourceLabel,
    this.delayMs,
    this.nestedInCard = true,
    this.onTap,
  });

  final double width;
  final String label;
  final bool selected;
  final bool isTesting;
  final ProxyNode? memberNode;
  final bool isPolicyGroup;
  final bool isAutoFastest;
  final String? sourceLabel;
  final int? delayMs;

  /// True inside a Full Profile ExpansionTile card (`block` surface);
  /// False when placed directly on the page background (`card` surface).
  final bool nestedInCard;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final upper = label.toUpperCase();

    final String baseSubLabel;
    final Color subColor;
    if (isAutoFastest) {
      baseSubLabel = '自动 · 最低延迟';
      subColor = scheme.primary;
    } else if (memberNode != null && memberNode!.isChained) {
      baseSubLabel = '链式 · ${memberNode!.protocol.displayName}';
      subColor = scheme.primary;
    } else if (memberNode != null) {
      baseSubLabel = memberNode!.protocol.displayName;
      subColor = memberNode!.protocol.badgeColor;
    } else if (upper == 'DIRECT') {
      baseSubLabel = '直连';
      subColor = const Color(0xFF10B981);
    } else if (upper.startsWith('REJECT')) {
      baseSubLabel = '拦截';
      subColor = scheme.error;
    } else if (isPolicyGroup) {
      baseSubLabel = '策略组';
      subColor = scheme.tertiary;
    } else {
      baseSubLabel = '节点';
      subColor = scheme.outline;
    }

    final subLabel = (sourceLabel != null && sourceLabel!.isNotEmpty)
        ? '$sourceLabel · $baseSubLabel'
        : baseSubLabel;

    final restingFill = nestedInCard
        ? MifanSurfaceLevel.block.colorOf(scheme)
        : MifanSurfaceLevel.card.colorOf(scheme);
    final bgColor = selected
        ? scheme.primary.withValues(alpha: isDark ? 0.22 : 0.13)
        : restingFill;

    return SizedBox(
      width: width,
      height: 58,
      child: Material(
        color: bgColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: selected
              ? BorderSide(
                  color: scheme.primary.withValues(alpha: isDark ? 0.72 : 0.68),
                  width: 1.4,
                )
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (isAutoFastest) ...[
                      Icon(
                        Icons.bolt_rounded,
                        size: 14,
                        color: selected ? scheme.primary : scheme.onSurface,
                      ),
                      const SizedBox(width: 3),
                    ],
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.2,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected ? scheme.primary : scheme.onSurface,
                        ),
                      ),
                    ),
                    if (selected) ...[
                      const SizedBox(width: 4),
                      Icon(
                        Icons.check_circle_rounded,
                        size: 14,
                        color: scheme.primary,
                      ),
                    ],
                  ],
                ),
                const Spacer(),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        subLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: subColor.withValues(alpha: isDark ? 0.90 : 0.88),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    if (isTesting)
                      const SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    else if (delayMs != null)
                      Text(
                        formatLatency(delayMs),
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: MifanTheme.latencyColor(delayMs, context),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      )
                    else if (memberNode != null)
                      Text(
                        '--',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: scheme.outline.withValues(alpha: 0.6),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
