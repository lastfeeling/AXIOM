import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/clash_api/exit_ip_prober.dart';
import '../../core/parser/node_display_cleaner.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../../models/telemetry.dart';
import '../../ui/icons/country_flag_icon.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

/// Taller, breathable Hero Connection Card with vector Country Flag, theme-primary
/// halo power toggle, live speed bar, and `[Flag + ISO] Exit IP` strip.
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
    final activeNode = ui.activeNode;
    final cleanedActive =
        (!group.isFullProfile && activeNode != null)
            ? NodeDisplayCleaner.clean(activeNode)
            : null;
    final isChainedActive =
        !group.isFullProfile && (activeNode?.isChained ?? false);

    final isSpacious = ui.data.settings.nodeListLayout == NodeListLayout.spacious;
    final String activeTitle;
    final String activeSubtitle;

    if (group.isFullProfile) {
      activeTitle = ui.activeDisplayNodeName;
      activeSubtitle = '${group.name} · 配置档分流';
    } else if (ui.isAutoFastestSelected) {
      activeTitle = ui.activeDisplayNodeName;
      activeSubtitle = '${group.name} · 自动最低延迟';
    } else if (cleanedActive != null) {
      activeTitle = isSpacious ? activeNode!.name : cleanedActive.fullCleanTitle;
      activeSubtitle = isSpacious
          ? activeNode!.protocol.displayName
          : cleanedActive.heroSubtitle;
    } else {
      activeTitle = '未选择节点';
      activeSubtitle = '${group.name} · $nodeCount 个节点';
    }

    final activeDelay = (!group.isFullProfile && !ui.isAutoFastestSelected)
        ? (activeNode?.latencyMs ?? activeNode?.tcpPingMs)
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
        activeSubtitle: activeSubtitle,
        activeDelay: activeDelay,
        selectionMode: selectionMode,
        isChainedActive: isChainedActive,
        showExitIpRow: showExitIpRow,
      );
    }

    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      highlighted: isConnected,
      borderRadius: 24,
      padding: const EdgeInsets.fromLTRB(18, 17, 18, 15),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 1. Status + Mode Badges
                    Row(
                      children: [
                        Container(
                          width: 8.5,
                          height: 8.5,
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
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: isConnected
                                ? const Color(0xFF10B981)
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                        if (group.isFullProfile) ...[
                          const SizedBox(width: 8),
                          _HeroMiniBadge(
                            label: '配置档',
                            color: scheme.onSurfaceVariant,
                            bgColor: MifanSurfaceLevel.block.colorOf(scheme),
                          ),
                        ] else if (selectionMode ==
                            NodeSelectionMode.smart) ...[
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
                    const SizedBox(height: 11),

                    // 2. Clean Node Title + Subtitle (single flag lives on Exit IP row to avoid duplication)
                    Text(
                      activeTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      activeSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),

              // Theme-Primary Glowing Halo Power Button (never error red!)
              _HaloPowerButton(
                isConnected: isConnected,
                isBusy: isBusy,
                onTap: () {
                  HapticFeedback.mediumImpact();
                  notifier.toggleConnect();
                },
              ),
            ],
          ),

          const SizedBox(height: 13),

          // 3. Speed Readout Row
          Row(
            children: [
              Expanded(
                child: isConnected
                    ? RepaintBoundary(
                        child: Consumer(
                          builder: (context, ref, _) {
                            final traffic = ref.watch(liveTrafficProvider);
                            return Row(
                              children: [
                                Text(
                                  '↑ ${formatSpeed(traffic.upBytesPerSec)}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                Container(
                                  width: 1,
                                  height: 11,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  color:
                                      scheme.onSurface.withValues(alpha: 0.12),
                                ),
                                Text(
                                  '↓ ${formatSpeed(traffic.downBytesPerSec)}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      )
                    : Text(
                        '${group.name} · $nodeCount 个节点',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
              ),
              if (!showExitIpRow && activeDelay != null && activeDelay > 0)
                _LatencyPill(delayMs: activeDelay),
            ],
          ),

          // 4. Exit IP & Flag/Country Badge Row
          if (showExitIpRow) ...[
            const SizedBox(height: 11),
            Divider(
              height: 0.6,
              thickness: 0.6,
              color: scheme.onSurface.withValues(alpha: 0.08),
            ),
            const SizedBox(height: 10),
            _ExitIpStrip(
              exitIp: ui.exitIp,
              isProbing: ui.isProbingExitIp,
              error: ui.exitIpError,
              activeDelayMs: activeDelay,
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
    required String activeSubtitle,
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
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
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
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (activeDelay != null && activeDelay > 0) ...[
                      const SizedBox(width: 8),
                      _LatencyPill(delayMs: activeDelay),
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
                const SizedBox(height: 4),
                if (isConnected)
                  RepaintBoundary(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final traffic = ref.watch(liveTrafficProvider);
                        return Text(
                          '${ui.connectionState.displayName} · $activeSubtitle · ↑ ${formatSpeed(traffic.upBytesPerSec)}  ↓ ${formatSpeed(traffic.downBytesPerSec)}',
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
                    '${ui.connectionState.displayName} · $activeSubtitle',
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
              constraints: const BoxConstraints(maxWidth: 280),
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
                      activeDelayMs: null,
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
              backgroundColor: isConnected
                  ? scheme.primary
                  : MifanSurfaceLevel.block.colorOf(scheme),
              foregroundColor:
                  isConnected ? scheme.onPrimary : scheme.onSurface,
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
              ),
            ),
            onPressed: isBusy ? null : notifier.toggleConnect,
            icon: isBusy
                ? SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: isConnected ? scheme.onPrimary : scheme.primary,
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

class _HaloPowerButton extends StatelessWidget {
  const _HaloPowerButton({
    required this.isConnected,
    required this.isBusy,
    required this.onTap,
  });

  final bool isConnected;
  final bool isBusy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final haloColor = isConnected
        ? scheme.primary.withValues(alpha: 0.14)
        : scheme.onSurface.withValues(alpha: 0.05);
    final fillColor = isConnected
        ? scheme.primary
        : MifanSurfaceLevel.block.colorOf(scheme);
    final fgColor = isConnected ? scheme.onPrimary : scheme.primary;

    return GestureDetector(
      onTap: isBusy ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        width: 62,
        height: 62,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: haloColor,
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: fillColor,
            boxShadow: isConnected
                ? [
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.32),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : const [],
          ),
          child: Center(
            child: isBusy
                ? SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: fgColor,
                    ),
                  )
                : Icon(
                    Icons.power_settings_new_rounded,
                    color: fgColor,
                    size: 26,
                  ),
          ),
        ),
      ),
    );
  }
}

class _LatencyPill extends StatelessWidget {
  const _LatencyPill({required this.delayMs});

  final int delayMs;

  @override
  Widget build(BuildContext context) {
    final color = MifanTheme.latencyColor(delayMs, context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        formatLatency(delayMs),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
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

/// Clickable multi-source racing Exit IP strip with `[Flag + ISO Code]` pill.
class _ExitIpStrip extends StatelessWidget {
  const _ExitIpStrip({
    required this.exitIp,
    required this.isProbing,
    required this.error,
    required this.activeDelayMs,
    required this.canRefresh,
    this.compact = false,
    required this.onRefresh,
  });

  final ExitIpInfo? exitIp;
  final bool isProbing;
  final String? error;
  final int? activeDelayMs;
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
          if (!compact) const Spacer(),
          if (!compact && activeDelayMs != null && activeDelayMs! > 0)
            _LatencyPill(delayMs: activeDelayMs!),
        ],
      );
    } else if (info != null) {
      final code = info.normalizedCountryCode;
      content = Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          if (code.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.11),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CountryFlagIcon(
                    countryCode: code,
                    width: 17,
                    height: 12,
                    borderRadius: 2.5,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    code,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: scheme.primary,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 9),
          ] else ...[
            Icon(Icons.public_rounded, size: 15, color: scheme.primary),
            const SizedBox(width: 6),
          ],
          if (compact)
            Flexible(
              child: Text(
                info.ip,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            )
          else
            Expanded(
              child: Text(
                info.ip,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          if (!compact && activeDelayMs != null && activeDelayMs! > 0) ...[
            const SizedBox(width: 8),
            _LatencyPill(delayMs: activeDelayMs!),
          ],
          if (canRefresh) ...[
            const SizedBox(width: 8),
            isProbing
                ? SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.7,
                      color: scheme.primary,
                    ),
                  )
                : Icon(
                    Icons.refresh_rounded,
                    size: 16,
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
          if (!compact && activeDelayMs != null && activeDelayMs! > 0) ...[
            const SizedBox(width: 8),
            _LatencyPill(delayMs: activeDelayMs!),
          ],
          if (canRefresh) ...[
            const SizedBox(width: 8),
            Icon(
              Icons.refresh_rounded,
              size: 16,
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

/// Two-tier icon-enhanced Dashboard mode controls aligned with `设计.md`:
/// 1) Taller vertical-icon Routing Preset bar (`规则 | 海外 | 全局 | 直连`)
/// 2) Sleek inline-icon Selection Mode capsule bar (`手动 | 自动 | 智能`)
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

  static (IconData, String) _presetSpec(RoutingPreset p) => switch (p) {
        RoutingPreset.bypassLanAndCn => (Icons.view_in_ar_rounded, '规则'),
        RoutingPreset.gfwOnly => (Icons.flight_takeoff_rounded, '海外'),
        RoutingPreset.globalProxy => (Icons.language_rounded, '全局'),
        RoutingPreset.directAll => (Icons.link_rounded, '直连'),
      };

  static (IconData, String) _selectionSpec(NodeSelectionMode m) => switch (m) {
        NodeSelectionMode.manual => (Icons.touch_app_outlined, '手动'),
        NodeSelectionMode.auto => (Icons.hdr_auto_outlined, '自动'),
        NodeSelectionMode.smart => (Icons.auto_awesome_rounded, '智能'),
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final isWide = MediaQuery.sizeOf(context).width >= 820;

    // 1. Primary Routing Preset Card (tall vertical Icon + Label tiles)
    const presets = RoutingPreset.values;
    final routingBar = Container(
      height: isWide ? 56 : 62,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          for (var i = 0; i < presets.length; i++) ...[
            Expanded(
              child: _buildRoutingItem(
                scheme: scheme,
                preset: presets[i],
                selected: routingPreset == presets[i],
                horizontalLayout: isWide,
              ),
            ),
            if (i < presets.length - 1)
              Opacity(
                opacity: (routingPreset == presets[i] ||
                        routingPreset == presets[i + 1])
                    ? 0.0
                    : 1.0,
                child: Container(
                  width: 0.8,
                  height: 22,
                  color: scheme.onSurface.withValues(alpha: 0.08),
                ),
              ),
          ],
        ],
      ),
    );

    // 2. Secondary Selection Mode Capsule Bar (inline Icon + Label pills)
    const modes = NodeSelectionMode.values;
    final selectionBar = Container(
      height: isWide ? 56 : 42,
      padding: const EdgeInsets.all(3.5),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          for (var i = 0; i < modes.length; i++) ...[
            Expanded(
              child: _buildSelectionItem(
                scheme: scheme,
                mode: modes[i],
                selected: selectionMode == modes[i],
              ),
            ),
            if (i < modes.length - 1)
              Opacity(
                opacity: (selectionMode == modes[i] ||
                        selectionMode == modes[i + 1])
                    ? 0.0
                    : 1.0,
                child: Container(
                  width: 0.8,
                  height: 16,
                  color: scheme.onSurface.withValues(alpha: 0.08),
                ),
              ),
          ],
        ],
      ),
    );

    if (isWide) {
      return Row(
        children: [
          Expanded(flex: 11, child: routingBar),
          const SizedBox(width: 12),
          Expanded(flex: 9, child: selectionBar),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        routingBar,
        const SizedBox(height: 9),
        selectionBar,
      ],
    );
  }

  Widget _buildRoutingItem({
    required ColorScheme scheme,
    required RoutingPreset preset,
    required bool selected,
    required bool horizontalLayout,
  }) {
    final (icon, label) = _presetSpec(preset);
    final fg = selected ? scheme.onPrimary : scheme.onSurface;
    final iconColor = selected ? scheme.onPrimary : scheme.onSurfaceVariant;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (selected) return;
        HapticFeedback.selectionClick();
        onRoutingPresetChanged(preset);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? scheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.28),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : const [],
        ),
        alignment: Alignment.center,
        child: horizontalLayout
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: iconColor),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20, color: iconColor),
                  const SizedBox(height: 3),
                  Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildSelectionItem({
    required ColorScheme scheme,
    required NodeSelectionMode mode,
    required bool selected,
  }) {
    final (icon, label) = _selectionSpec(mode);
    final fg = selected ? scheme.onPrimary : scheme.onSurface;
    final iconColor = selected ? scheme.onPrimary : scheme.onSurfaceVariant;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (selected) return;
        HapticFeedback.selectionClick();
        onSelectionModeChanged(mode);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? scheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(12.5),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.25),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : const [],
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: iconColor),
            const SizedBox(width: 5),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact multi-subscription picker bar with extracted package summary, sort control,
/// and global region collapse/expand toggle.
class GroupPickerBar extends StatelessWidget {
  const GroupPickerBar({
    super.key,
    required this.activeGroup,
    required this.nodeCount,
    required this.groupCount,
    required this.collapsed,
    this.packageSummary = '',
    required this.onOpenPicker,
    required this.onSortSelected,
    required this.onToggleCollapse,
  });

  final SubscriptionGroup activeGroup;
  final int nodeCount;
  final int groupCount;
  final bool collapsed;
  final String packageSummary;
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
                        child: Row(
                          children: [
                            Flexible(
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
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            if (packageSummary.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  packageSummary,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: scheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (groupCount > 1) ...[
                        const SizedBox(width: 6),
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
                      color:
                          collapsed ? scheme.primary : scheme.onSurfaceVariant,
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

/// Plan B Collapsible Regional Node Group Card:
/// - Collapsed: compact 1-line country bar (`[JP] 🇯🇵 日本 9 · 最快 335ms ⌄`)
/// - Expanded: rounded card containing header + 2/3/4-column cleaned node tiles
class RegionalNodeSectionCard extends StatelessWidget {
  const RegionalNodeSectionCard({
    super.key,
    required this.bucket,
    required this.expanded,
    required this.selectedNodeId,
    required this.testingNodeIds,
    required this.sourceNamesById,
    this.nodeListLayout = NodeListLayout.standard,
    required this.onToggleExpand,
    required this.onSelectNode,
    required this.onNodeContextMenu,
  });

  final RegionalNodeBucket bucket;
  final bool expanded;
  final String? selectedNodeId;
  final Set<String> testingNodeIds;
  final Map<String, String> sourceNamesById;
  final NodeListLayout nodeListLayout;
  final VoidCallback onToggleExpand;
  final ValueChanged<ProxyNode> onSelectNode;
  final void Function(Offset globalPosition, ProxyNode node) onNodeContextMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);
    final activeItem = selectedNodeId != null
        ? bucket.items
            .where((item) => item.node.id == selectedNodeId)
            .firstOrNull
        : null;
    final hasActive = activeItem != null;
    final codeLabel = bucket.countryCode.isNotEmpty ? bucket.countryCode : '节点';
    final fastest = bucket.fastestLatencyMs;

    final headerRow = Row(
      children: [
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 36,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 3.5),
                  decoration: BoxDecoration(
                    color: hasActive
                        ? scheme.primary.withValues(alpha: 0.12)
                        : blockBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    codeLabel,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color:
                          hasActive ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              if (bucket.countryCode.isNotEmpty) ...[
                const SizedBox(width: 8),
                CountryFlagIcon(
                  countryCode: bucket.countryCode,
                  width: 20,
                  height: 14,
                  borderRadius: 3,
                ),
              ],
              const SizedBox(width: 8),
              if (!expanded && activeItem != null) ...[
                Text(
                  bucket.regionName,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${bucket.items.length}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.11),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      nodeListLayout == NodeListLayout.spacious
                          ? activeItem.node.name
                          : activeItem.regionalShortTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                ),
              ] else ...[
                Flexible(
                  child: Text(
                    bucket.regionName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${bucket.items.length}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 10),
        if (fastest != null && fastest > 0)
          Text(
            '最快 ${formatLatency(fastest)}',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: MifanTheme.latencyColor(fastest, context),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        const SizedBox(width: 4),
        AnimatedRotation(
          turns: expanded ? 0.0 : 0.5,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: Icon(
            Icons.keyboard_arrow_up_rounded,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );

    if (!expanded) {
      return Material(
        color: cardBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: hasActive
              ? BorderSide(
                  color: scheme.primary.withValues(alpha: 0.40),
                  width: 1,
                )
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onToggleExpand();
          },
          child: SizedBox(
            height: 48,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: headerRow,
            ),
          ),
        ),
      );
    }

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                HapticFeedback.selectionClick();
                onToggleExpand();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: headerRow,
              ),
            ),
            const SizedBox(height: 9),
            LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final isSpacious = nodeListLayout == NodeListLayout.spacious;
                final cols = isSpacious
                    ? 1
                    : (w >= 980
                        ? 5
                        : (w >= 720 ? 4 : (w >= 500 ? 3 : 2)));
                const gap = 8.0;
                final tileWidth = (w - gap * (cols - 1)) / cols;

                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final cleaned in bucket.items)
                      _buildRegionalTile(cleaned, tileWidth, isSpacious),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRegionalTile(
    CleanedNodeDisplay cleaned,
    double width,
    bool isSpacious,
  ) {
    final node = cleaned.node;
    final delay = node.latencyMs ?? node.tcpPingMs;
    final srcLabel =
        node.sourceId != null ? sourceNamesById[node.sourceId] : null;
    final rawSub = srcLabel != null && srcLabel.isNotEmpty
        ? '$srcLabel · ${node.protocol.displayName}'
        : node.protocol.displayName;

    final tile = UnifiedNodeGridTile(
      width: width,
      label: isSpacious ? node.name : cleaned.regionalShortTitle,
      customSubLabel:
          isSpacious ? rawSub : cleaned.buildSubtitle(sourceLabel: srcLabel),
      memberNode: node,
      selected: node.id == selectedNodeId,
      isTesting: testingNodeIds.contains(node.id),
      delayMs: delay,
      nestedInCard: true,
      showProtocolIcon: true,
      spacious: isSpacious,
      onTap: () {
        HapticFeedback.selectionClick();
        onSelectNode(node);
      },
    );

    return GestureDetector(
      onSecondaryTapUp: (d) => onNodeContextMenu(d.globalPosition, node),
      onLongPressStart: (d) {
        HapticFeedback.mediumImpact();
        onNodeContextMenu(d.globalPosition, node);
      },
      child: tile,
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

/// Unified equal-width 2-column (mobile) / 3-5 column (tablet/desktop) node & policy tile.
/// Neutral-grey metadata subtitle eliminates visual color clashes with semantic latency colors.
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
    this.customSubLabel,
    this.delayMs,
    this.nestedInCard = true,
    this.showProtocolIcon = false,
    this.spacious = false,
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
  final String? customSubLabel;
  final int? delayMs;
  final bool nestedInCard;
  final bool showProtocolIcon;
  final bool spacious;
  final VoidCallback? onTap;

  static IconData _protocolIcon(ProxyNode node) {
    if (node.isChained) return Icons.link_rounded;
    return switch (node.protocol) {
      ProxyProtocol.hysteria2 || ProxyProtocol.tuic => Icons.dns_outlined,
      _ => Icons.bolt_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final upper = label.toUpperCase();

    final String subLabel;
    final Color subColor;
    if (customSubLabel != null && customSubLabel!.isNotEmpty) {
      subLabel = customSubLabel!;
      subColor = (memberNode != null && memberNode!.isChained)
          ? scheme.primary
          : scheme.onSurfaceVariant;
    } else if (isAutoFastest) {
      subLabel = '自动 · 最低延迟';
      subColor = scheme.primary;
    } else if (memberNode != null && memberNode!.isChained) {
      final base = '链式 · ${memberNode!.protocol.displayName}';
      subLabel = (sourceLabel != null && sourceLabel!.isNotEmpty)
          ? '$sourceLabel · $base'
          : base;
      subColor = scheme.primary;
    } else if (memberNode != null) {
      final cleaned = NodeDisplayCleaner.clean(memberNode!);
      subLabel = cleaned.buildSubtitle(sourceLabel: sourceLabel);
      subColor = scheme.onSurfaceVariant;
    } else if (upper == 'DIRECT') {
      subLabel = '直连';
      subColor = const Color(0xFF10B981);
    } else if (upper.startsWith('REJECT')) {
      subLabel = '拦截';
      subColor = scheme.error;
    } else if (isPolicyGroup) {
      subLabel = '策略组';
      subColor = scheme.tertiary;
    } else {
      subLabel = '节点';
      subColor = scheme.onSurfaceVariant;
    }

    final restingFill = nestedInCard
        ? MifanSurfaceLevel.block.colorOf(scheme)
        : MifanSurfaceLevel.card.colorOf(scheme);
    final bgColor = selected
        ? scheme.primary.withValues(alpha: isDark ? 0.22 : 0.11)
        : restingFill;

    final Widget tileBody = Column(
      mainAxisSize: spacious ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment:
              spacious ? CrossAxisAlignment.start : CrossAxisAlignment.center,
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
                maxLines: spacious ? 3 : 1,
                softWrap: spacious,
                overflow: spacious ? TextOverflow.visible : TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: spacious ? 13.5 : 13,
                  height: 1.25,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected ? scheme.primary : scheme.onSurface,
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 6),
              Icon(
                Icons.check_circle_rounded,
                size: 15,
                color: scheme.primary,
              ),
            ],
          ],
        ),
        if (spacious) const SizedBox(height: 6) else const Spacer(),
        Row(
          children: [
            Expanded(
              child: Text(
                subLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: subColor,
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
                  fontSize: 11.5,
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
    );

    final card = Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: selected
            ? BorderSide(
                color: scheme.primary.withValues(alpha: isDark ? 0.72 : 0.55),
                width: 1.2,
              )
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: spacious ? 12 : 10,
            vertical: spacious ? 10 : 7.5,
          ),
          child: (showProtocolIcon && memberNode != null)
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      _protocolIcon(memberNode!),
                      size: 17,
                      color:
                          selected ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 9),
                    Expanded(child: tileBody),
                  ],
                )
              : tileBody,
        ),
      ),
    );

    if (spacious) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: width,
          maxWidth: width,
          minHeight: 58,
        ),
        child: card,
      );
    }

    return SizedBox(
      width: width,
      height: 58,
      child: card,
    );
  }
}
