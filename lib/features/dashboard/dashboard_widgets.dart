import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/clash_api/service_unlock_prober.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/parser/node_display_cleaner.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../../models/telemetry.dart';
import '../../ui/axiom_launch_actuator.dart';
import '../../ui/desktop_chrome.dart';
import '../../ui/icons/country_flag_icon.dart';
import '../../ui/icons/service_brand_icons.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';
import '../../ui/motion_primitives.dart';
import '../../ui/service_unlock_sheet.dart';

/// Resolves the localized display name for the default built-in group.
String displayGroupName(SubscriptionGroup group) {
  if (group.id == 'default' &&
      (group.name == 'Default Group' || group.name == 'default')) {
    return tr('Default Group');
  }
  return group.name;
}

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
    final group = ui.connectionGroup;
    final isPreviewingOther = ui.isPreviewingOtherGroup;
    final nodeCount = ui.connectionGroupNodes.length;
    final selectionMode = ui.effectiveNodeSelectionMode;
    final activeNode = ui.activeNode;
    final cleanedActive =
        (!group.isFullProfile && activeNode != null)
            ? NodeDisplayCleaner.clean(activeNode)
            : null;
    final isChainedActive =
        !group.isFullProfile && (activeNode?.isChained ?? false);

    final isSpacious = ui.data.settings.nodeListLayout == NodeListLayout.spacious;
    final groupLabel = displayGroupName(group);
    final String activeTitle;
    final String activeSubtitle;

    if (group.isFullProfile) {
      activeTitle = ui.activeDisplayNodeName;
      activeSubtitle = trArgs('{group} · Profile Routing', {
        'group': groupLabel,
      });
    } else if (ui.isAutoFastestSelected) {
      activeTitle = ui.activeDisplayNodeName;
      activeSubtitle = trArgs('{group} · Auto Lowest Ping', {
        'group': groupLabel,
      });
    } else if (cleanedActive != null) {
      activeTitle = isSpacious ? activeNode!.name : cleanedActive.fullCleanTitle;
      final baseSub = isSpacious
          ? activeNode!.protocol.displayName
          : cleanedActive.heroSubtitle;
      activeSubtitle = isPreviewingOther ? '$groupLabel · $baseSub' : baseSub;
    } else {
      activeTitle = tr('No Node Selected');
      activeSubtitle = trArgs('{group} · {count} nodes', {
        'group': groupLabel,
        'count': nodeCount,
      });
    }

    final activeDelay = (!group.isFullProfile && !ui.isAutoFastestSelected)
        ? (activeNode?.latencyMs ?? activeNode?.tcpPingMs)
        : null;

    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final isMonochrome =
        ui.data.settings.colorStyle == ThemeColorStyle.monochrome;

    if (isWide) {
      return _buildDesktopCommandDeck(
        context: context,
        scheme: scheme,
        notifier: notifier,
        isConnected: isConnected,
        isBusy: isBusy,
        isMonochrome: isMonochrome,
        group: group,
        activeTitle: activeTitle,
        activeSubtitle: activeSubtitle,
        activeDelay: activeDelay,
        selectionMode: selectionMode,
        isChainedActive: isChainedActive,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ExpressiveHeroCard(
          liquidGlass: liquidGlass,
          isConnected: isConnected,
          isBusy: isBusy,
          isMonochrome: isMonochrome,
          statusText: ui.connectionState.displayName,
          isFullProfile: group.isFullProfile,
          isSmartMode: !group.isFullProfile &&
              selectionMode == NodeSelectionMode.smart,
          isChainedActive: isChainedActive,
          takeoverLabel: (!Platform.isAndroid && !Platform.isIOS)
              ? ui.data.settings.takeoverMode.shortLabel
              : null,
          onCycleTakeoverMode: () {
            const modes = [
              InboundTakeoverMode.systemProxy,
              InboundTakeoverMode.tun,
              InboundTakeoverMode.proxyOnly,
            ];
            final nextMode = modes[
                (modes.indexOf(ui.data.settings.takeoverMode) + 1) %
                    modes.length];
            notifier.setTakeoverModeAndReconnectIfNeeded(nextMode);
          },
          activeTitle: activeTitle,
          activeSubtitle: activeSubtitle,
          activeDelay: activeDelay,
          onToggleConnect: () {
            HapticFeedback.mediumImpact();
            notifier.toggleConnect();
          },
        ),
        const SizedBox(height: 8),
        _HeroBentoTwinStrip(
          ui: ui,
          liquidGlass: liquidGlass,
          isDesktop: false,
          onRefreshExitIp: () {
            HapticFeedback.selectionClick();
            if (isConnected) {
              notifier.refreshExitIp();
            }
          },
          onOpenUnlockSheet: (startInEditMode) {
            HapticFeedback.selectionClick();
            showServiceUnlockSheet(
              context: context,
              startInEditMode: startInEditMode,
            );
          },
        ),
      ],
    );
  }

  Widget _buildDesktopCommandDeck({
    required BuildContext context,
    required ColorScheme scheme,
    required AppStateNotifier notifier,
    required bool isConnected,
    required bool isBusy,
    required bool isMonochrome,
    required SubscriptionGroup group,
    required String activeTitle,
    required String activeSubtitle,
    required int? activeDelay,
    required NodeSelectionMode selectionMode,
    required bool isChainedActive,
  }) {
    final dk = AxiomDesktopColors.of(context);
    final takeoverFull = switch (ui.data.settings.takeoverMode) {
      InboundTakeoverMode.tun => tr('TUN Adapter'),
      InboundTakeoverMode.systemProxy => tr('System Proxy'),
      InboundTakeoverMode.proxyOnly => tr('Proxy Port Only'),
    };

    Widget buildMetrics({required bool compact}) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _DesktopMetricColumn(
            label: tr('Node Latency'),
            first: compact,
            width: 84,
            child: Text(
              (activeDelay != null && activeDelay != 0)
                  ? formatLatency(activeDelay)
                  : '—',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: (activeDelay != null && activeDelay != 0)
                    ? (isConnected
                        ? MifanTheme.latencyColor(activeDelay, context)
                        : dk.ink2)
                    : dk.ink3,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          _DesktopMetricColumn(
            label: tr('Traffic'),
            width: 186,
            child: isConnected
                ? RepaintBoundary(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final traffic = ref.watch(liveTrafficProvider);
                        return FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '↓ ${formatSpeed(traffic.downBytesPerSec)} / ↑ ${formatSpeed(traffic.upBytesPerSec)}',
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: dk.ink,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  )
                : Text(
                    '0.0 KB/s',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: dk.ink3,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrowDeck = constraints.maxWidth < 820;

        final primaryBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                AxiomStatusBeacon(
                  isConnected: isConnected,
                  isBusy: isBusy,
                  size: 7.5,
                ),
                const SizedBox(width: 7),
                AxiomSmoothValueSwitcher(
                  child: Text(
                    ui.connectionState.displayName,
                    key: ValueKey<String>(ui.connectionState.displayName),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isConnected
                          ? const Color(0xFF10B981)
                          : dk.ink3,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text('·', style: TextStyle(fontSize: 12, color: dk.ink3)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    takeoverFull,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: dk.ink2,
                    ),
                  ),
                ),
                if (!group.isFullProfile &&
                    selectionMode == NodeSelectionMode.smart) ...[
                  const SizedBox(width: 6),
                  Text(
                    '· ${tr('Failover')}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: scheme.tertiary,
                    ),
                  ),
                ],
                if (isChainedActive) ...[
                  const SizedBox(width: 6),
                  Text(
                    '· ${tr('Chain')}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: scheme.primary,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            AxiomSmoothValueSwitcher(
              child: Text(
                activeTitle,
                key: ValueKey<String>(activeTitle),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 20,
                  height: 1.22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: dk.ink,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              activeSubtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: dk.ink3,
              ),
            ),
          ],
        );

        final actuator = AxiomLaunchActuator(
          isConnected: isConnected,
          isBusy: isBusy,
          isMobile: false,
          isMonochrome: isMonochrome,
          onToggle: notifier.toggleConnect,
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    isConnected
                        ? scheme.primary
                            .withValues(alpha: dk.isDark ? 0.08 : 0.05)
                        : dk.subtleBg,
                    dk.sheetBg,
                  ],
                ),
                border: Border(
                  bottom: BorderSide(color: dk.border, width: 1),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AxiomDeckIgnitionSweep(
                      isConnected: isConnected,
                      color: scheme.primary,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 18,
                    ),
                    child: narrowDeck
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(child: primaryBlock),
                                  const SizedBox(width: 16),
                                  actuator,
                                ],
                              ),
                              const SizedBox(height: 12),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: buildMetrics(compact: true),
                              ),
                            ],
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(child: primaryBlock),
                              const SizedBox(width: 18),
                              buildMetrics(compact: false),
                              const SizedBox(width: 20),
                              actuator,
                            ],
                          ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: dk.subtleBg,
                border: Border(
                  bottom: BorderSide(color: dk.border, width: 1),
                ),
              ),
              child: _HeroBentoTwinStrip(
                ui: ui,
                liquidGlass: false,
                isDesktop: true,
                onRefreshExitIp: isConnected ? notifier.refreshExitIp : null,
                onOpenUnlockSheet: (startInEditMode) => showServiceUnlockSheet(
                  context: context,
                  startInEditMode: startInEditMode,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DesktopMetricColumn extends StatelessWidget {
  const _DesktopMetricColumn({
    required this.label,
    required this.child,
    required this.width,
    this.first = false,
  });

  final String label;
  final Widget child;
  final double width;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final dk = AxiomDesktopColors.of(context);
    return Container(
      margin: EdgeInsets.only(left: first ? 0 : 16),
      padding: EdgeInsets.only(left: first ? 0 : 16),
      decoration: first
          ? null
          : BoxDecoration(
              border: Border(left: BorderSide(color: dk.border, width: 1)),
            ),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: dk.ink3,
              ),
            ),
            const SizedBox(height: 3),
            child,
          ],
        ),
      ),
    );
  }
}

/// Mobile Hero Connection Card paired with the unified zero-text 6-layer
/// `AxiomLaunchActuator`, right-to-left `AxiomDeckIgnitionSweep`, clean
/// primary-tinted ambient glow, and smooth `AnimatedSize` Exit IP glide.
class _ExpressiveHeroCard extends StatelessWidget {
  const _ExpressiveHeroCard({
    required this.liquidGlass,
    required this.isConnected,
    required this.isBusy,
    required this.isMonochrome,
    required this.statusText,
    required this.isFullProfile,
    required this.isSmartMode,
    required this.isChainedActive,
    required this.takeoverLabel,
    required this.onCycleTakeoverMode,
    required this.activeTitle,
    required this.activeSubtitle,
    required this.activeDelay,
    required this.onToggleConnect,
  });

  final bool liquidGlass;
  final bool isConnected;
  final bool isBusy;
  final bool isMonochrome;
  final String statusText;
  final bool isFullProfile;
  final bool isSmartMode;
  final bool isChainedActive;
  final String? takeoverLabel;
  final VoidCallback onCycleTakeoverMode;
  final String activeTitle;
  final String activeSubtitle;
  final int? activeDelay;
  final VoidCallback onToggleConnect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      highlighted: false,
      borderRadius: 24,
      padding: EdgeInsets.zero,
      child: Stack(
        children: [
          // 1. Subtle primary-tinted orbital ambient wash + Ignition Sweep
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: IgnorePointer(
                child: Stack(
                  children: [
                    Positioned(
                      right: -48,
                      top: -52,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 360),
                        curve: Curves.easeOutCubic,
                        width: 210,
                        height: 210,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              scheme.primary.withValues(
                                alpha: isConnected
                                    ? (isDark ? 0.16 : 0.10)
                                    : (isDark ? 0.07 : 0.05),
                              ),
                              scheme.primary.withValues(alpha: 0.0),
                            ],
                            stops: const [0.0, 0.70],
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: AxiomDeckIgnitionSweep(
                        isConnected: isConnected,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 2. Foreground Hero Content
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 16, 14),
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
                          // Status + Mode Badges
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            runSpacing: 5,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AxiomStatusBeacon(
                                    isConnected: isConnected,
                                    isBusy: isBusy,
                                    size: 8.5,
                                  ),
                                  const SizedBox(width: 7),
                                  AxiomSmoothValueSwitcher(
                                    child: Text(
                                      statusText,
                                      key: ValueKey<String>(statusText),
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: isConnected
                                            ? const Color(0xFF10B981)
                                            : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (isFullProfile)
                                _HeroMiniBadge(
                                  label: tr('Profile'),
                                  color: scheme.onSurfaceVariant,
                                  bgColor:
                                      MifanSurfaceLevel.block.colorOf(scheme),
                                )
                              else if (isSmartMode)
                                _HeroMiniBadge(
                                  label: tr('Failover'),
                                  color: scheme.tertiary,
                                  bgColor:
                                      scheme.tertiary.withValues(alpha: 0.12),
                                ),
                              if (isChainedActive)
                                _HeroMiniBadge(
                                  label: tr('Chain'),
                                  color: scheme.primary,
                                  bgColor:
                                      scheme.primary.withValues(alpha: 0.12),
                                ),
                              if (takeoverLabel != null)
                                GestureDetector(
                                  onTap: onCycleTakeoverMode,
                                  child: _HeroMiniBadge(
                                    label: takeoverLabel!,
                                    color: scheme.onSurfaceVariant,
                                    bgColor:
                                        MifanSurfaceLevel.block.colorOf(scheme),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 9),

                          // 1-2 line Node Title + snug Latency Pill
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Flexible(
                                fit: FlexFit.loose,
                                child: AxiomSmoothValueSwitcher(
                                  child: Text(
                                    activeTitle,
                                    key: ValueKey<String>(activeTitle),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      height: 1.25,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                ),
                              ),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 160),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(
                                  opacity: anim,
                                  child: ScaleTransition(
                                    scale: Tween<double>(
                                      begin: 0.90,
                                      end: 1.0,
                                    ).animate(anim),
                                    child: child,
                                  ),
                                ),
                                child: (activeDelay != null && activeDelay != 0)
                                    ? Padding(
                                        key: ValueKey<int>(activeDelay!),
                                        padding: const EdgeInsets.only(left: 8),
                                        child:
                                            _LatencyPill(delayMs: activeDelay!),
                                      )
                                    : const SizedBox.shrink(
                                        key: ValueKey<String>('no_delay'),
                                      ),
                              ),
                            ],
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

                    // 3. Unified Zero-Text 6-Layer Choreographed Launch Actuator
                    AxiomLaunchActuator(
                      isConnected: isConnected,
                      isBusy: isBusy,
                      isMobile: true,
                      isMonochrome: isMonochrome,
                      onToggle: onToggleConnect,
                    ),
                  ],
                ),

                const SizedBox(height: 11),

                // Speed Readout Row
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
                                        color: scheme.onSurface
                                            .withValues(alpha: 0.12),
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
                          : Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '↑ 0.0 KB/s',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        color: scheme.onSurfaceVariant
                                            .withValues(alpha: 0.72),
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
                                      color: scheme.onSurface
                                          .withValues(alpha: 0.10),
                                    ),
                                    Text(
                                      '↓ 0.0 KB/s',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        color: scheme.onSurfaceVariant
                                            .withValues(alpha: 0.72),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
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

/// Symmetric 1:1 Bento Twin Sub-Tiles (`Exit IP` | `Service Unlock`) paired
/// below an undivided Hero Connection Card / Desktop Command Deck.
class _HeroBentoTwinStrip extends StatelessWidget {
  const _HeroBentoTwinStrip({
    required this.ui,
    required this.liquidGlass,
    required this.isDesktop,
    required this.onRefreshExitIp,
    required this.onOpenUnlockSheet,
  });

  final AppUiState ui;
  final bool liquidGlass;
  final bool isDesktop;
  final VoidCallback? onRefreshExitIp;
  final ValueChanged<bool> onOpenUnlockSheet;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final selectedServices =
        UnlockServiceId.resolveSelected(ui.data.settings.unlockCheckServices);

    return Row(
      children: [
        Expanded(
          child: _buildExitTile(
            context: context,
            scheme: scheme,
            isConnected: isConnected,
          ),
        ),
        SizedBox(width: isDesktop ? 10 : 8),
        Expanded(
          child: _buildUnlockTile(
            context: context,
            scheme: scheme,
            isConnected: isConnected,
            selectedServices: selectedServices,
          ),
        ),
      ],
    );
  }

  Widget _wrapTile({
    required BuildContext context,
    required ColorScheme scheme,
    required VoidCallback? onTap,
    VoidCallback? onLongPress,
    required Widget child,
  }) {
    final radius = isDesktop ? 14.0 : 18.0;
    if (isDesktop) {
      final dk = AxiomDesktopColors.of(context);
      return Material(
        color: dk.sheetBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: dk.border, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          hoverColor: dk.hoverBg,
          child: SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: child,
            ),
          ),
        ),
      );
    }

    final mobileTileHeight =
        (MediaQuery.textScalerOf(context).scale(29.0) + 33.0)
            .clamp(62.0, 128.0);
    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      borderRadius: radius,
      padding: EdgeInsets.zero,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: onLongPress,
        child: SizedBox(
          height: mobileTileHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _buildExitTile({
    required BuildContext context,
    required ColorScheme scheme,
    required bool isConnected,
  }) {
    final info = ui.exitIp;
    final code = info?.normalizedCountryCode ?? '';
    final probing = ui.isProbingExitIp;
    final err = ui.exitIpError;

    void copyIpIfAvailable() {
      if (info == null || info.ip.isEmpty) return;
      HapticFeedback.mediumImpact();
      Clipboard.setData(ClipboardData(text: info.ip));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Copied to clipboard'))),
      );
    }

    if (isDesktop) {
      final dk = AxiomDesktopColors.of(context);
      return _wrapTile(
        context: context,
        scheme: scheme,
        onTap: isConnected ? onRefreshExitIp : null,
        onLongPress: copyIpIfAvailable,
        child: Row(
          children: [
            if (isConnected && code.isNotEmpty) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CountryFlagIcon(
                      countryCode: code,
                      width: 16,
                      height: 11,
                      borderRadius: 2.2,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      code,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Exit IP'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: dk.ink3,
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  AxiomSmoothValueSwitcher(
                    child: FittedBox(
                      key: ValueKey<String>(
                        '${isConnected}_${probing}_${info?.ip}_${err != null}',
                      ),
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        !isConnected
                            ? tr('Offline')
                            : (probing && info == null
                                ? tr('Checking...')
                                : (info?.ip ??
                                    (err != null ? tr('Retry') : tr('Check')))),
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight:
                              isConnected ? FontWeight.w700 : FontWeight.w500,
                          color: !isConnected
                              ? dk.ink3
                              : (err != null && info == null
                                  ? scheme.error
                                  : dk.ink),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (isConnected)
              probing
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
                      size: 15.5,
                      color: dk.ink3,
                    ),
          ],
        ),
      );
    }

    // Mobile Bento Left Tile
    return _wrapTile(
      context: context,
      scheme: scheme,
      onTap: isConnected ? onRefreshExitIp : null,
      onLongPress: copyIpIfAvailable,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Exit IP'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (isConnected && code.isNotEmpty) ...[
                CountryFlagIcon(
                  countryCode: code,
                  width: 15,
                  height: 10.5,
                  borderRadius: 2.2,
                ),
                const SizedBox(width: 4),
                Text(
                  code,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: scheme.primary,
                  ),
                ),
              ],
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AxiomSmoothValueSwitcher(
                    child: FittedBox(
                      key: ValueKey<String>(
                        '${isConnected}_${probing}_${info?.ip}_${err != null}',
                      ),
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        !isConnected
                            ? tr('Offline')
                            : (probing && info == null
                                ? tr('Checking...')
                                : (info?.ip ??
                                    (err != null ? tr('Retry') : tr('Check')))),
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              isConnected ? FontWeight.w700 : FontWeight.w500,
                          letterSpacing: -0.2,
                          color: !isConnected
                              ? scheme.onSurfaceVariant.withValues(alpha: 0.75)
                              : (err != null && info == null
                                  ? scheme.error
                                  : scheme.onSurface),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (isConnected) ...[
                const SizedBox(width: 4),
                probing
                    ? SizedBox(
                        width: 12.5,
                        height: 12.5,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.7,
                          color: scheme.primary,
                        ),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        size: 14.5,
                        color: scheme.onSurfaceVariant,
                      ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildUnlockTile({
    required BuildContext context,
    required ColorScheme scheme,
    required bool isConnected,
    required List<UnlockServiceId> selectedServices,
  }) {
    final n = selectedServices.length;
    final results = ui.unlockResults;
    final probing = ui.isProbingUnlocks;

    int passCount = 0;
    bool allUnlocked = n > 0;
    final regions = <String>[];
    for (final svc in selectedServices) {
      final r = results[svc];
      if (r != null && r.status.isAvailable) {
        passCount++;
        final reg = r.normalizedRegion;
        if (reg.isNotEmpty && !regions.contains(reg)) {
          regions.add(reg);
        }
      }
      if (r == null || r.status != UnlockStatus.unlocked) {
        allUnlocked = false;
      }
    }

    // Surface restricted / partial services first so issues are never hidden inside `+N`.
    final sortedForStack = [...selectedServices]..sort((a, b) {
        int rank(UnlockServiceId s) {
          final st = results[s]?.status;
          if (st == UnlockStatus.restricted || st == UnlockStatus.failed) {
            return 0;
          }
          if (st == UnlockStatus.partial) return 1;
          return 2;
        }

        return rank(a).compareTo(rank(b));
      });

    final hasAnyCompletedResult = selectedServices.any((svc) {
      final r = results[svc];
      return r != null && r.status != UnlockStatus.probing;
    });
    final anyProbing = probing ||
        selectedServices.any(
          (svc) => results[svc]?.status == UnlockStatus.probing,
        );
    final regionSummary = !isConnected
        ? ''
        : (!hasAnyCompletedResult
            ? (anyProbing ? tr('Checking...') : tr('Check'))
            : (regions.isNotEmpty
                ? regions.take(2).join(' · ')
                : tr('Restricted')));

    final Color countColor;
    if (!isConnected || !hasAnyCompletedResult) {
      countColor = scheme.onSurfaceVariant;
    } else if (allUnlocked) {
      countColor = const Color(0xFF10B981);
    } else if (passCount == 0) {
      countColor = scheme.error;
    } else {
      countColor = const Color(0xFFF59E0B);
    }

    if (isDesktop) {
      final dk = AxiomDesktopColors.of(context);
      return _wrapTile(
        context: context,
        scheme: scheme,
        onTap: () => onOpenUnlockSheet(n == 0),
        child: LayoutBuilder(
          builder: (context, tileConstraints) {
            final showExpandedCapsules = isConnected &&
                n <= 3 &&
                (hasAnyCompletedResult || anyProbing) &&
                tileConstraints.maxWidth >= 430;
            final showCapsuleNames = tileConstraints.maxWidth >= 520;
            return Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Service Unlock'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: dk.ink3,
                        ),
                      ),
                      const SizedBox(height: 1.5),
                      if (n == 0)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.add_rounded,
                              size: 14,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                tr('Add Service'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        AxiomSmoothValueSwitcher(
                          child: Text(
                            !isConnected
                                ? trArgs('{count} selected', {'count': n})
                                : (!hasAnyCompletedResult
                                    ? (anyProbing
                                        ? tr('Checking...')
                                        : tr('Check'))
                                    : (regionSummary.isNotEmpty
                                        ? '$passCount/$n · $regionSummary'
                                        : '$passCount/$n')),
                            key: ValueKey<String>(
                              '${isConnected}_${anyProbing}_${hasAnyCompletedResult}_${passCount}_$regionSummary',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: isConnected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: !isConnected
                                  ? dk.ink3
                                  : (!hasAnyCompletedResult
                                      ? dk.ink2
                                      : countColor),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (n > 0) ...[
                  const SizedBox(width: 10),
                  if (showExpandedCapsules)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < selectedServices.length; i++) ...[
                          if (i > 0) const SizedBox(width: 5),
                          _DirectServiceCapsule(
                            service: selectedServices[i],
                            result: results[selectedServices[i]],
                            probing: anyProbing,
                            showShortName: showCapsuleNames,
                          ),
                        ],
                      ],
                    )
                  else
                    _OverlappingBrandStack(
                      services: sortedForStack,
                      results: results,
                      showDots: isConnected && hasAnyCompletedResult,
                      maxVisible: 5,
                      badgeSize: 22,
                      ringColor: dk.sheetBg,
                    ),
                ],
              ],
            );
          },
        ),
      );
    }

    // Mobile Bento Right Tile
    return _wrapTile(
      context: context,
      scheme: scheme,
      onTap: () => onOpenUnlockSheet(n == 0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Service Unlock'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (n > 0)
                AxiomSmoothValueSwitcher(
                  alignment: Alignment.centerRight,
                  child: Text(
                    !isConnected
                        ? '$n'
                        : (!hasAnyCompletedResult
                            ? (anyProbing ? '···' : '—')
                            : '$passCount/$n'),
                    key: ValueKey<String>(
                      '${isConnected}_${anyProbing}_${hasAnyCompletedResult}_${passCount}_$n',
                    ),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: countColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
          if (n == 0)
            Row(
              children: [
                Icon(Icons.add_rounded, size: 15, color: scheme.primary),
                const SizedBox(width: 3),
                Expanded(
                  child: Text(
                    tr('Add Service'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            )
          else if (isConnected &&
              n <= 2 &&
              (hasAnyCompletedResult || anyProbing))
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              child: Row(
                children: [
                  for (int i = 0; i < selectedServices.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    _DirectServiceCapsule(
                      service: selectedServices[i],
                      result: results[selectedServices[i]],
                      probing: anyProbing,
                      showShortName: false,
                    ),
                  ],
                ],
              ),
            )
          else
            Row(
              children: [
                _OverlappingBrandStack(
                  services: sortedForStack,
                  results: results,
                  showDots: isConnected && hasAnyCompletedResult,
                  maxVisible: 4,
                  badgeSize: 20.5,
                  ringColor: MifanSurfaceLevel.card.colorOf(scheme),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        regionSummary,
                        maxLines: 1,
                        softWrap: false,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _DirectServiceCapsule extends StatelessWidget {
  const _DirectServiceCapsule({
    required this.service,
    required this.result,
    required this.probing,
    required this.showShortName,
  });

  final UnlockServiceId service;
  final ServiceUnlockResult? result;
  final bool probing;
  final bool showShortName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final st = result?.status;
    final tag =
        result != null ? result!.badgeText : (probing ? '···' : '—');
    final tagColor =
        st != null ? unlockStatusColor(st, scheme) : scheme.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2.5),
      decoration: BoxDecoration(
        color: MifanSurfaceLevel.block.colorOf(scheme),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ServiceBrandIcon.forUnlockService(service: service, size: 15),
          if (showShortName) ...[
            const SizedBox(width: 4),
            Text(
              service.shortName,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(width: 3.5),
          Text(
            tag,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: tagColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _OverlappingBrandStack extends StatelessWidget {
  const _OverlappingBrandStack({
    required this.services,
    required this.results,
    required this.showDots,
    required this.maxVisible,
    required this.badgeSize,
    required this.ringColor,
  });

  final List<UnlockServiceId> services;
  final Map<UnlockServiceId, ServiceUnlockResult> results;
  final bool showDots;
  final int maxVisible;
  final double badgeSize;
  final Color ringColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visibleCount =
        services.length <= maxVisible ? services.length : (maxVisible - 1);
    final extra = services.length - visibleCount;
    final totalSlots = visibleCount + (extra > 0 ? 1 : 0);
    final step = badgeSize - 4.0;
    final width = totalSlots <= 0 ? 0.0 : badgeSize + (totalSlots - 1) * step;

    return SizedBox(
      width: width,
      height: badgeSize + 2,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (int i = 0; i < visibleCount; i++)
            Positioned(
              left: i * step,
              top: 1,
              child: _BrandBadgeWithDot(
                service: services[i],
                status: showDots ? results[services[i]]?.status : null,
                size: badgeSize,
                ringColor: ringColor,
              ),
            ),
          if (extra > 0)
            Positioned(
              left: visibleCount * step,
              top: 1,
              child: Container(
                width: badgeSize,
                height: badgeSize,
                decoration: BoxDecoration(
                  color: MifanSurfaceLevel.block.colorOf(scheme),
                  borderRadius: BorderRadius.circular(badgeSize * 0.28),
                  border: Border.all(color: ringColor, width: 1.4),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '+$extra',
                    maxLines: 1,
                    softWrap: false,
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BrandBadgeWithDot extends StatelessWidget {
  const _BrandBadgeWithDot({
    required this.service,
    required this.status,
    required this.size,
    required this.ringColor,
  });

  final UnlockServiceId service;
  final UnlockStatus? status;
  final double size;
  final Color ringColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(size * 0.28 + 1),
              border: Border.all(color: ringColor, width: 1.3),
            ),
            child: ServiceBrandIcon.forUnlockService(
              service: service,
              size: size - 2.6,
            ),
          ),
          if (status != null && status != UnlockStatus.probing)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: 6.5,
                height: 6.5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: unlockStatusColor(status!, scheme),
                  border: Border.all(color: ringColor, width: 1.2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Compact single-row flat Routing Preset bar (`Rule | Abroad | Global | Direct`).
/// Adheres to the 3-tier corner radius hierarchy: outer card 20dp, inner pill 14dp.
class DashboardRoutingModeBar extends StatelessWidget {
  const DashboardRoutingModeBar({
    super.key,
    required this.routingPreset,
    required this.onRoutingPresetChanged,
  });

  final RoutingPreset routingPreset;
  final ValueChanged<RoutingPreset> onRoutingPresetChanged;

  static (IconData, String) _presetSpec(RoutingPreset p) => switch (p) {
        RoutingPreset.bypassLanAndCn => (Icons.alt_route_rounded, tr('Rule')),
        RoutingPreset.gfwOnly => (Icons.flight_takeoff_rounded, tr('Abroad')),
        RoutingPreset.globalProxy => (Icons.language_rounded, tr('Global')),
        RoutingPreset.directAll => (Icons.near_me_outlined, tr('Direct')),
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    const presets = RoutingPreset.values;
    final selectedIdx = presets.indexOf(routingPreset);

    return AxiomSlidingSegmentedTrack(
      count: presets.length,
      selectedIndex: selectedIdx >= 0 ? selectedIdx : 0,
      height: 42,
      trackRadius: 20,
      thumbRadius: 14,
      trackPadding: 3.5,
      gap: 3.0,
      trackColor: cardBg,
      thumbColor: scheme.primary,
      onSelect: (idx) {
        final target = presets[idx];
        if (target == routingPreset) return;
        HapticFeedback.selectionClick();
        onRoutingPresetChanged(target);
      },
      itemBuilder: (context, idx, selected) {
        final (icon, label) = _presetSpec(presets[idx]);
        final fg = selected ? scheme.onPrimary : scheme.onSurface;
        final iconColor = selected ? scheme.onPrimary : scheme.onSurfaceVariant;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16.5, color: iconColor),
                const SizedBox(width: 4.5),
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 155),
                  curve: Curves.easeOutCubic,
                  style: TextStyle(
                    fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: fg,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Unified 20dp Node Section Card merging:
/// 1) Group picker header + icon-only sort dropdown + optional quick speed-test CTA
/// 2) Dedicated quota progress row (never crushes group name)
/// 3) Embedded 3-way selection strategy strip (`Manual | Auto | Smart`)
/// 4) Hairline-divided collapsible regional rows (`Flag + Region + Count`, `Active` badge,
///    expanded-only clickable `Fastest` pill, and equal-height multi-column node grid)
class UnifiedNodeShellCard extends StatelessWidget {
  const UnifiedNodeShellCard({
    super.key,
    required this.activeGroup,
    required this.nodeCount,
    required this.groupCount,
    required this.hasAnyLatency,
    required this.isTestingLatency,
    this.packageSummary = '',
    this.quotaRatio,
    this.showStrategyStrip = true,
    required this.selectionMode,
    required this.onSelectionModeChanged,
    required this.onOpenPicker,
    required this.onSortSelected,
    this.onQuickSpeedTest,
    this.buckets = const [],
    this.expandedRegions = const {},
    this.selectedNodeId,
    this.testingNodeIds = const {},
    this.sourceNamesById = const {},
    this.nodeListLayout = NodeListLayout.standard,
    this.onToggleRegion,
    this.onSelectNode,
    this.onPickFastestNode,
    this.onNodeContextMenu,
  });

  final SubscriptionGroup activeGroup;
  final int nodeCount;
  final int groupCount;
  final bool hasAnyLatency;
  final bool isTestingLatency;
  final String packageSummary;
  final double? quotaRatio;
  final bool showStrategyStrip;
  final NodeSelectionMode? selectionMode;
  final ValueChanged<NodeSelectionMode> onSelectionModeChanged;
  final VoidCallback onOpenPicker;
  final ValueChanged<NodeSortMode> onSortSelected;
  final VoidCallback? onQuickSpeedTest;
  final List<RegionalNodeBucket> buckets;
  final Set<String> expandedRegions;
  final String? selectedNodeId;
  final Set<String> testingNodeIds;
  final Map<String, String> sourceNamesById;
  final NodeListLayout nodeListLayout;
  final ValueChanged<String>? onToggleRegion;
  final ValueChanged<ProxyNode>? onSelectNode;
  final ValueChanged<ProxyNode>? onPickFastestNode;
  final void Function(Offset globalPosition, ProxyNode node)? onNodeContextMenu;

  static (IconData, String) _selectionSpec(NodeSelectionMode m) => switch (m) {
        NodeSelectionMode.manual => (Icons.touch_app_outlined, tr('Manual')),
        NodeSelectionMode.auto => (Icons.hdr_auto_outlined, tr('Auto')),
        NodeSelectionMode.smart => (Icons.psychology_outlined, tr('Smart')),
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);
    final dividerColor = scheme.onSurface.withValues(alpha: 0.08);
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    // Avoid falsely highlighting the sort icon as "sorted by latency" when no node has latency yet
    final effectiveSort = (!hasAnyLatency &&
            activeGroup.sortMode == NodeSortMode.latency)
        ? NodeSortMode.defaultOrder
        : activeGroup.sortMode;

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Group Picker Header + Quick Test + Pure Icon Sort Dropdown
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: groupCount > 1 ? onOpenPicker : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 5,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            activeGroup.isAggregated
                                ? Icons.hub_outlined
                                : (activeGroup.isFullProfile
                                    ? Icons.layers_outlined
                                    : (activeGroup.isRemote
                                        ? Icons.cloud_done_outlined
                                        : Icons.folder_outlined)),
                            size: 18,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            fit: FlexFit.loose,
                            child: Text(
                              displayGroupName(activeGroup),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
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
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          if (groupCount > 1) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 19,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (!hasAnyLatency &&
                    nodeCount > 0 &&
                    onQuickSpeedTest != null) ...[
                  const SizedBox(width: 6),
                  Material(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: isTestingLatency ? null : onQuickSpeedTest,
                      child: SizedBox(
                        height: 36,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isTestingLatency)
                                SizedBox(
                                  width: 13,
                                  height: 13,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: scheme.primary,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.bolt_outlined,
                                  size: 15,
                                  color: scheme.primary,
                                ),
                              const SizedBox(width: 3),
                              Text(
                                tr('Ping'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                if (isWide)
                  Container(
                    height: 36,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: blockBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final mode in NodeSortMode.values)
                          InkWell(
                            borderRadius: BorderRadius.circular(9),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              onSortSelected(mode);
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: effectiveSort == mode
                                    ? (isDark
                                        ? scheme.primary.withValues(alpha: 0.18)
                                        : cardBg)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(
                                switch (mode) {
                                  NodeSortMode.defaultOrder => tr('Default'),
                                  NodeSortMode.latency => tr('Latency'),
                                  NodeSortMode.name => tr('Name'),
                                },
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: effectiveSort == mode
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: effectiveSort == mode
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
                    color: effectiveSort == NodeSortMode.defaultOrder
                        ? blockBg
                        : scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: PopupMenuButton<NodeSortMode>(
                      tooltip: tr('Sort Nodes'),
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
                        width: 36,
                        height: 36,
                        child: Icon(
                          Icons.swap_vert_rounded,
                          size: 19,
                          color: effectiveSort == NodeSortMode.defaultOrder
                              ? scheme.onSurfaceVariant
                              : scheme.primary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // 2. Dedicated Quota Row (never squeezes group name)
          if (packageSummary.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 14, 9),
              child: Row(
                children: [
                  if (quotaRatio != null) ...[
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: quotaRatio!.clamp(0.0, 1.0),
                          minHeight: 4,
                          backgroundColor: blockBg,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            scheme.primary.withValues(alpha: 0.78),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Text(
                    packageSummary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),

          // 3. Embedded Selection Strategy Strip (`Manual | Auto | Smart`)
          if (showStrategyStrip)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: AxiomSlidingSegmentedTrack(
                count: NodeSelectionMode.values.length,
                selectedIndex: selectionMode == null
                    ? null
                    : NodeSelectionMode.values
                        .indexOf(selectionMode!)
                        .clamp(0, 2),
                height: 36,
                trackRadius: 14,
                thumbRadius: 11,
                trackPadding: 3.0,
                gap: 3.0,
                trackColor: blockBg,
                thumbColor:
                    isDark ? scheme.primary.withValues(alpha: 0.18) : cardBg,
                thumbShadows: !isDark
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ]
                    : const [],
                onSelect: (idx) {
                  final target = NodeSelectionMode.values[idx];
                  if (target == selectionMode) return;
                  HapticFeedback.selectionClick();
                  onSelectionModeChanged(target);
                },
                itemBuilder: (context, idx, selected) {
                  final (icon, label) =
                      _selectionSpec(NodeSelectionMode.values[idx]);
                  final fg = selected ? scheme.primary : scheme.onSurfaceVariant;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 15.5, color: fg),
                          const SizedBox(width: 5),
                          AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 150),
                            curve: Curves.easeOutCubic,
                            style: TextStyle(
                              fontFamily: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.fontFamily,
                              fontSize: 12.5,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w600,
                              color: fg,
                            ),
                            child: Text(
                              label,
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

          // 4. Merged Hairline-Divided Regional Rows inside the same 20dp card
          if (buckets.isNotEmpty) ...[
            Divider(height: 0.6, thickness: 0.6, color: dividerColor),
            for (var i = 0; i < buckets.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  indent: 14,
                  endIndent: 14,
                  color: dividerColor,
                ),
              _buildRegionSection(
                context: context,
                scheme: scheme,
                bucket: buckets[i],
                expanded: expandedRegions.contains(buckets[i].key),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildRegionSection({
    required BuildContext context,
    required ColorScheme scheme,
    required RegionalNodeBucket bucket,
    required bool expanded,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildRegionHeaderOnly(
          context: context,
          scheme: scheme,
          bucket: bucket,
          expanded: expanded,
        ),
        AxiomCollapsibleSection(
          key: ValueKey<String>('region_${bucket.key}'),
          expanded: expanded,
          itemCount: bucket.items.length,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final isSpacious = nodeListLayout == NodeListLayout.spacious;
                final tileExtent = UnifiedNodeGridTile.preferredExtent(
                  context,
                  spacious: isSpacious,
                );
                final cols = isSpacious
                    ? 1
                    : (w >= 980
                        ? 5
                        : (w >= 720 ? 4 : (w >= 500 ? 3 : 2)));
                const gap = 8.0;

                if (cols == 1) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < bucket.items.length; i++) ...[
                        if (i > 0) const SizedBox(height: gap),
                        SizedBox(
                          height: tileExtent,
                          child: _buildRegionalTile(bucket.items[i], true),
                        ),
                      ],
                    ],
                  );
                }

                final rows = <Widget>[];
                for (var start = 0;
                    start < bucket.items.length;
                    start += cols) {
                  if (rows.isNotEmpty) {
                    rows.add(const SizedBox(height: gap));
                  }
                  final rowChildren = <Widget>[];
                  for (var col = 0; col < cols; col++) {
                    if (col > 0) rowChildren.add(const SizedBox(width: gap));
                    final idx = start + col;
                    if (idx < bucket.items.length) {
                      rowChildren.add(
                        Expanded(
                          child: _buildRegionalTile(bucket.items[idx], false),
                        ),
                      );
                    } else {
                      rowChildren.add(const Expanded(child: SizedBox.shrink()));
                    }
                  }
                  rows.add(
                    SizedBox(
                      height: tileExtent,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: rowChildren,
                      ),
                    ),
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: rows,
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRegionalTile(CleanedNodeDisplay cleaned, bool isSpacious) {
    final node = cleaned.node;
    final delay = node.latencyMs ?? node.tcpPingMs;
    final srcLabel =
        node.sourceId != null ? sourceNamesById[node.sourceId] : null;
    final rawSub = srcLabel != null && srcLabel.isNotEmpty
        ? '$srcLabel · ${node.protocol.displayName}'
        : node.protocol.displayName;

    final tile = UnifiedNodeGridTile(
      label: isSpacious ? node.name : cleaned.regionalShortTitle,
      customSubLabel:
          isSpacious ? rawSub : cleaned.buildSubtitle(sourceLabel: srcLabel),
      memberNode: node,
      selected: node.id == selectedNodeId,
      isTesting: testingNodeIds.contains(node.id),
      delayMs: delay,
      nestedInCard: true,
      spacious: isSpacious,
      onTap: () {
        HapticFeedback.selectionClick();
        onSelectNode?.call(node);
      },
    );

    if (onNodeContextMenu == null) return tile;
    return GestureDetector(
      onSecondaryTapUp: (d) => onNodeContextMenu!(d.globalPosition, node),
      onLongPressStart: (d) {
        HapticFeedback.mediumImpact();
        onNodeContextMenu!(d.globalPosition, node);
      },
      child: tile,
    );
  }

  static const int kLazySliverBucketThreshold = 36;

  bool get hasLargeExpandedBucket => buckets.any(
        (b) =>
            expandedRegions.contains(b.key) &&
            b.items.length > kLazySliverBucketThreshold,
      );

  /// Viewport-virtualized Sliver equivalent of [UnifiedNodeShellCard] when an
  /// expanded regional bucket contains a large number of nodes (`> 36`), so even
  /// a 10,000-node bucket builds only visible viewport tiles inside the 20dp card.
  Widget buildLazyCardSliver({
    required BuildContext context,
    required double hPad,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final dividerColor = scheme.onSurface.withValues(alpha: 0.08);
    final isSpacious = nodeListLayout == NodeListLayout.spacious;
    final tileExtent =
        UnifiedNodeGridTile.preferredExtent(context, spacious: isSpacious);
    final innerWidth =
        (MediaQuery.sizeOf(context).width - hPad * 2 - 24).clamp(160.0, 4000.0);
    final cols = isSpacious
        ? 1
        : (innerWidth >= 980
            ? 5
            : (innerWidth >= 720 ? 4 : (innerWidth >= 500 ? 3 : 2)));

    final cardSlivers = <Widget>[
      // Shell Header + Quota + Strategy Strip (reuses exact widget with empty buckets)
      SliverToBoxAdapter(
        child: UnifiedNodeShellCard(
          activeGroup: activeGroup,
          nodeCount: nodeCount,
          groupCount: groupCount,
          hasAnyLatency: hasAnyLatency,
          isTestingLatency: isTestingLatency,
          packageSummary: packageSummary,
          quotaRatio: quotaRatio,
          showStrategyStrip: showStrategyStrip,
          selectionMode: selectionMode,
          onSelectionModeChanged: onSelectionModeChanged,
          onOpenPicker: onOpenPicker,
          onSortSelected: onSortSelected,
          onQuickSpeedTest: onQuickSpeedTest,
          buckets: const [],
        ),
      ),
    ];

    if (buckets.isNotEmpty) {
      cardSlivers.add(
        SliverToBoxAdapter(
          child: Divider(height: 0.6, thickness: 0.6, color: dividerColor),
        ),
      );
      for (var i = 0; i < buckets.length; i++) {
        final bucket = buckets[i];
        final expanded = expandedRegions.contains(bucket.key);
        if (i > 0) {
          cardSlivers.add(
            SliverToBoxAdapter(
              child: Divider(
                height: 0.6,
                thickness: 0.6,
                indent: 14,
                endIndent: 14,
                color: dividerColor,
              ),
            ),
          );
        }
        if (bucket.items.length <= kLazySliverBucketThreshold) {
          cardSlivers.add(
            SliverToBoxAdapter(
              child: _buildRegionSection(
                context: context,
                scheme: scheme,
                bucket: bucket,
                expanded: expanded,
              ),
            ),
          );
        } else {
          cardSlivers.add(
            SliverToBoxAdapter(
              child: _buildRegionHeaderOnly(
                context: context,
                scheme: scheme,
                bucket: bucket,
                expanded: expanded,
              ),
            ),
          );
          if (expanded) {
            cardSlivers.add(
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                sliver: cols == 1
                    ? SliverFixedExtentList.builder(
                        itemExtent: tileExtent + 8.0,
                        itemCount: bucket.items.length,
                        itemBuilder: (context, idx) => Padding(
                          padding: const EdgeInsets.only(bottom: 8.0),
                          child: _buildRegionalTile(bucket.items[idx], true),
                        ),
                      )
                    : SliverGrid.builder(
                        gridDelegate:
                            SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisExtent: tileExtent,
                          crossAxisSpacing: 8.0,
                          mainAxisSpacing: 8.0,
                        ),
                        itemCount: bucket.items.length,
                        itemBuilder: (context, idx) =>
                            _buildRegionalTile(bucket.items[idx], false),
                      ),
              ),
            );
          }
        }
      }
    }

    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: hPad),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(20),
        ),
        sliver: SliverMainAxisGroup(slivers: cardSlivers),
      ),
    );
  }

  Widget _buildRegionHeaderOnly({
    required BuildContext context,
    required ColorScheme scheme,
    required RegionalNodeBucket bucket,
    required bool expanded,
  }) {
    final hasActive = selectedNodeId != null &&
        bucket.items.any((item) => item.node.id == selectedNodeId);
    final fastest = bucket.fastestLatencyMs;
    final fastestNode = bucket.fastestNode;
    final fastestColor = fastest != null && fastest > 0
        ? MifanTheme.latencyColor(fastest, context)
        : null;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onToggleRegion?.call(bucket.key);
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 46),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      if (bucket.countryCode.isNotEmpty) ...[
                        CountryFlagIcon(
                          countryCode: bucket.countryCode,
                          width: 20,
                          height: 14,
                          borderRadius: 3,
                        ),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        flex: 3,
                        child: Text(
                          tr(bucket.regionName),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        flex: 1,
                        child: Text(
                          '${bucket.items.length}',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (!expanded && hasActive) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          flex: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              tr('Active'),
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (fastest != null && fastest > 0 && fastestColor != null)
                  (expanded &&
                          fastestNode != null &&
                          onPickFastestNode != null)
                      ? Material(
                          color: fastestColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              onPickFastestNode!(fastestNode);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              child: Text(
                                trArgs('Fastest {ms}', {
                                  'ms': formatLatency(fastest),
                                }),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: fastestColor,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )
                      : Text(
                          trArgs('Best {ms}', {
                            'ms': formatLatency(fastest),
                          }),
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: fastestColor,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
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
            ),
          ),
        ),
      ),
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
            .where(
              (g) =>
                  g.name.toLowerCase().contains(q) ||
                  displayGroupName(g).toLowerCase().contains(q),
            )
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
                  trArgs('Switch Group ({count})', {
                    'count': widget.groups.length,
                  }),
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
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  hintText: tr('Search profiles or groups'),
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
                                  displayGroupName(g),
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
                                trArgs('{count} nodes', {'count': count}),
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
/// Removes uninformative left protocol icons to maximize title room; uses 4-tier WCAG AA latency colors.
class UnifiedNodeGridTile extends StatefulWidget {
  const UnifiedNodeGridTile({
    super.key,
    this.width,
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
    this.spacious = false,
    this.onTap,
  });

  final double? width;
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
  final bool spacious;
  final VoidCallback? onTap;

  /// Deterministic text-scale-aware height eliminating `IntrinsicHeight` passes
  /// while guaranteeing zero text clipping across `0.8x`–`2.0x` font scaling.
  static double preferredExtent(
    BuildContext context, {
    bool spacious = false,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    final titleLines = spacious ? 3 : 2;
    final scaledText =
        scaler.scale(13.5 * 1.35 * titleLines + 11.5 * 1.36);
    return (scaledText + (spacious ? 27.0 : 25.0)).ceilToDouble();
  }

  @override
  State<UnifiedNodeGridTile> createState() => _UnifiedNodeGridTileState();
}

class _UnifiedNodeGridTileState extends State<UnifiedNodeGridTile> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) == true;
    final upper = widget.label.toUpperCase();
    final isChained = widget.memberNode?.isChained ?? false;

    final String subLabel;
    final Color subColor;
    if (widget.customSubLabel != null && widget.customSubLabel!.isNotEmpty) {
      subLabel = widget.customSubLabel!;
      subColor = isChained ? scheme.primary : scheme.onSurfaceVariant;
    } else if (widget.isAutoFastest) {
      subLabel = tr('Auto · Lowest Ping');
      subColor = scheme.primary;
    } else if (isChained) {
      final base = trArgs('Chain · {proto}', {
        'proto': widget.memberNode!.protocol.displayName,
      });
      subLabel = (widget.sourceLabel != null && widget.sourceLabel!.isNotEmpty)
          ? '${widget.sourceLabel} · $base'
          : base;
      subColor = scheme.primary;
    } else if (widget.memberNode != null) {
      final cleaned = NodeDisplayCleaner.clean(widget.memberNode!);
      subLabel = cleaned.buildSubtitle(sourceLabel: widget.sourceLabel);
      subColor = scheme.onSurfaceVariant;
    } else if (upper == 'DIRECT') {
      subLabel = tr('Direct');
      subColor = const Color(0xFF10B981);
    } else if (upper.startsWith('REJECT')) {
      subLabel = tr('Block');
      subColor = scheme.error;
    } else if (widget.isPolicyGroup) {
      subLabel = tr('Policy Group');
      subColor = scheme.tertiary;
    } else {
      subLabel = tr('Node');
      subColor = scheme.onSurfaceVariant;
    }

    final restingFill = widget.nestedInCard
        ? MifanSurfaceLevel.block.colorOf(scheme)
        : MifanSurfaceLevel.card.colorOf(scheme);
    final bgColor = widget.selected
        ? scheme.primary.withValues(alpha: isDark ? 0.22 : 0.11)
        : restingFill;

    final Widget latencySlot;
    if (widget.isTesting) {
      latencySlot = const SizedBox(
        key: ValueKey<String>('testing'),
        width: 11,
        height: 11,
        child: CircularProgressIndicator(strokeWidth: 1.8),
      );
    } else if (widget.delayMs != null) {
      latencySlot = Text(
        formatLatency(widget.delayMs),
        key: ValueKey<String>('delay_${widget.delayMs}'),
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: MifanTheme.latencyColor(widget.delayMs, context),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    } else if (widget.memberNode != null) {
      latencySlot = Text(
        tr('N/A'),
        key: const ValueKey<String>('na'),
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.78),
        ),
      );
    } else {
      latencySlot = const SizedBox.shrink(key: ValueKey<String>('empty'));
    }

    final Widget tileBody = Column(
      mainAxisSize: MainAxisSize.max,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.isAutoFastest) ...[
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(
                  Icons.bolt_outlined,
                  size: 14,
                  color: widget.selected ? scheme.primary : scheme.onSurface,
                ),
              ),
              const SizedBox(width: 3),
            ] else if (isChained) ...[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.link_rounded,
                  size: 13.5,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Text(
                widget.label,
                maxLines: widget.spacious ? 3 : 2,
                softWrap: true,
                overflow: widget.spacious
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: widget.spacious ? 14 : 13.5,
                  height: 1.26,
                  fontWeight:
                      widget.selected ? FontWeight.w700 : FontWeight.w600,
                  color: widget.selected ? scheme.primary : scheme.onSurface,
                ),
              ),
            ),
            AnimatedSwitcher(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 145),
              transitionBuilder: (child, anim) => ScaleTransition(
                scale: anim,
                child: FadeTransition(opacity: anim, child: child),
              ),
              child: widget.selected
                  ? Padding(
                      key: const ValueKey<bool>(true),
                      padding: const EdgeInsets.only(left: 5, top: 1),
                      child: Icon(
                        Icons.check_circle_rounded,
                        size: 15,
                        color: scheme.primary,
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey<bool>(false)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                subLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: subColor,
                ),
              ),
            ),
            const SizedBox(width: 6),
            AnimatedSwitcher(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.90, end: 1.0).animate(anim),
                  child: child,
                ),
              ),
              child: latencySlot,
            ),
          ],
        ),
      ],
    );

    final card = AnimatedScale(
      scale: (_pressed && !reduceMotion) ? 0.978 : 1.0,
      duration: const Duration(milliseconds: 95),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 155),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            onHighlightChanged: (v) {
              if (_pressed != v) setState(() => _pressed = v);
            },
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.spacious ? 12 : 11,
                vertical: widget.spacious ? 10 : 8.5,
              ),
              child: tileBody,
            ),
          ),
        ),
      ),
    );

    if (widget.width != null) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: widget.width!,
          maxWidth: widget.width!,
          minHeight: 60,
        ),
        child: card,
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: card,
    );
  }
}

/// Compact `44dp` Desktop Control Strip (`Routing` + `Mode` + `Sort`) anchored cleanly
/// under the Command Deck with a `1px` bottom hairline divider.
class DesktopNodeControlStrip extends StatelessWidget {
  const DesktopNodeControlStrip({
    super.key,
    required this.showRoutingAndStrategy,
    required this.routingPreset,
    required this.onRoutingPresetChanged,
    required this.selectionMode,
    required this.onSelectionModeChanged,
    required this.sortMode,
    required this.onSortSelected,
  });

  final bool showRoutingAndStrategy;
  final RoutingPreset routingPreset;
  final ValueChanged<RoutingPreset> onRoutingPresetChanged;
  final NodeSelectionMode? selectionMode;
  final ValueChanged<NodeSelectionMode> onSelectionModeChanged;
  final NodeSortMode sortMode;
  final ValueChanged<NodeSortMode> onSortSelected;

  @override
  Widget build(BuildContext context) {
    final dk = AxiomDesktopColors.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      decoration: BoxDecoration(
        color: dk.sheetBg,
        border: Border(bottom: BorderSide(color: dk.border, width: 1)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        runAlignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 8,
        children: [
          if (showRoutingAndStrategy)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 14,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('Routing'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: dk.ink3,
                      ),
                    ),
                    const SizedBox(width: 8),
                    DesktopSegmentBar<RoutingPreset>(
                      selected: routingPreset,
                      onChanged: onRoutingPresetChanged,
                      items: [
                        (
                          value: RoutingPreset.bypassLanAndCn,
                          label: tr('Rule'),
                          icon: null,
                        ),
                        (
                          value: RoutingPreset.gfwOnly,
                          label: tr('Abroad'),
                          icon: null,
                        ),
                        (
                          value: RoutingPreset.globalProxy,
                          label: tr('Global'),
                          icon: null,
                        ),
                        (
                          value: RoutingPreset.directAll,
                          label: tr('Direct'),
                          icon: null,
                        ),
                      ],
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('Mode'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: dk.ink3,
                      ),
                    ),
                    const SizedBox(width: 8),
                    DesktopSegmentBar<NodeSelectionMode>(
                      selected: selectionMode,
                      onChanged: onSelectionModeChanged,
                      items: [
                        (
                          value: NodeSelectionMode.manual,
                          label: tr('Manual'),
                          icon: null,
                        ),
                        (
                          value: NodeSelectionMode.auto,
                          label: tr('Auto'),
                          icon: null,
                        ),
                        (
                          value: NodeSelectionMode.smart,
                          label: tr('Smart'),
                          icon: null,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            )
          else
            Text(
              tr('Profile Routing Mode'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: dk.ink3,
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tr('Sort'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: dk.ink3,
                ),
              ),
              const SizedBox(width: 8),
              DesktopSegmentBar<NodeSortMode>(
                selected: sortMode,
                onChanged: onSortSelected,
                items: [
                  (
                    value: NodeSortMode.defaultOrder,
                    label: tr('Default'),
                    icon: null,
                  ),
                  (
                    value: NodeSortMode.latency,
                    label: tr('Latency'),
                    icon: null,
                  ),
                  (
                    value: NodeSortMode.name,
                    label: tr('Name'),
                    icon: null,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Precision Desktop Regional Node Matrix (`1px` neutral hairline grid cells,
/// Idle-Selected vs Connected-Selected visual hierarchy, ZERO blue wireframes).
class DesktopPrecisionNodeMatrix extends StatelessWidget {
  const DesktopPrecisionNodeMatrix({
    super.key,
    required this.buckets,
    required this.expandedRegions,
    required this.selectedNodeId,
    required this.isConnected,
    required this.testingNodeIds,
    required this.sourceNamesById,
    required this.nodeListLayout,
    required this.onToggleRegion,
    required this.onSelectNode,
    required this.onDoubleTapNode,
    required this.onPickFastestNode,
    required this.onNodeContextMenu,
  });

  final List<RegionalNodeBucket> buckets;
  final Set<String> expandedRegions;
  final String? selectedNodeId;
  final bool isConnected;
  final Set<String> testingNodeIds;
  final Map<String, String> sourceNamesById;
  final NodeListLayout nodeListLayout;
  final ValueChanged<String> onToggleRegion;
  final ValueChanged<ProxyNode> onSelectNode;
  final ValueChanged<ProxyNode> onDoubleTapNode;
  final ValueChanged<ProxyNode> onPickFastestNode;
  final void Function(Offset globalPosition, ProxyNode node) onNodeContextMenu;

  @override
  Widget build(BuildContext context) {
    final dk = AxiomDesktopColors.of(context);
    final isSpacious = nodeListLayout == NodeListLayout.spacious;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < buckets.length; i++) ...[
            if (i > 0) const SizedBox(height: 18),
            _buildBucket(context, dk, buckets[i], isSpacious),
          ],
        ],
      ),
    );
  }

  Widget _buildBucket(
    BuildContext context,
    AxiomDesktopColors dk,
    RegionalNodeBucket bucket,
    bool isSpacious,
  ) {
    final expanded = expandedRegions.contains(bucket.key);
    final fastest = bucket.fastestLatencyMs;
    final fastestNode = bucket.fastestNode;
    final fastestColor = fastest != null && fastest > 0
        ? MifanTheme.latencyColor(fastest, context)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => onToggleRegion(bucket.key),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            child: Row(
              children: [
                if (bucket.countryCode.isNotEmpty) ...[
                  CountryFlagIcon(
                    countryCode: bucket.countryCode,
                    width: 19,
                    height: 13.5,
                    borderRadius: 3,
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  tr(bucket.regionName),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: dk.ink,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${bucket.items.length}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: dk.ink3,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(),
                AnimatedRotation(
                  turns: expanded ? 0.0 : 0.5,
                  duration: const Duration(milliseconds: 160),
                  child: Icon(
                    Icons.keyboard_arrow_up_rounded,
                    size: 18,
                    color: dk.ink3,
                  ),
                ),
                if (fastest != null &&
                    fastest > 0 &&
                    fastestColor != null &&
                    fastestNode != null) ...[
                  const SizedBox(width: 10),
                  Material(
                    color: dk.subtleBg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                      side: BorderSide(color: dk.border, width: 1),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => onPickFastestNode(fastestNode),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3.5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${tr('Fastest')} ',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: dk.ink2,
                              ),
                            ),
                            Text(
                              formatLatency(fastest),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: fastestColor,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        AxiomCollapsibleSection(
          key: ValueKey<String>('region_${bucket.key}'),
          expanded: expanded,
          itemCount: bucket.items.length,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final cellExtent = DesktopPrecisionNodeCell.preferredExtent(context);
              final cols = isSpacious
                  ? 1
                  : (w >= 960
                      ? 4
                      : (w >= 680 ? 3 : (w >= 440 ? 2 : 1)));
              const gap = 10.0;

              final rows = <Widget>[];
              for (var start = 0; start < bucket.items.length; start += cols) {
                if (rows.isNotEmpty) rows.add(const SizedBox(height: gap));
                final cells = <Widget>[];
                for (var col = 0; col < cols; col++) {
                  if (col > 0) cells.add(const SizedBox(width: gap));
                  final idx = start + col;
                  if (idx < bucket.items.length) {
                    cells.add(
                      Expanded(
                        child: _buildDesktopCell(bucket.items[idx], isSpacious),
                      ),
                    );
                  } else {
                    cells.add(const Expanded(child: SizedBox.shrink()));
                  }
                }
                rows.add(
                  SizedBox(
                    height: cellExtent,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: cells,
                    ),
                  ),
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: rows,
              );
            },
          ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopCell(CleanedNodeDisplay cleaned, bool isSpacious) {
    final node = cleaned.node;
    final srcLabel =
        node.sourceId != null ? sourceNamesById[node.sourceId] : null;
    final sub = isSpacious
        ? (srcLabel != null && srcLabel.isNotEmpty
            ? '$srcLabel · ${node.protocol.displayName}'
            : node.protocol.displayName)
        : cleaned.buildSubtitle(sourceLabel: srcLabel);

    return DesktopPrecisionNodeCell(
      title: isSpacious ? node.name : cleaned.regionalShortTitle,
      subtitle: sub,
      delayMs: node.latencyMs ?? node.tcpPingMs,
      selected: node.id == selectedNodeId,
      connectedActive: isConnected && node.id == selectedNodeId,
      isChained: node.isChained,
      isTesting: testingNodeIds.contains(node.id),
      onTap: () => onSelectNode(node),
      onDoubleTap: () => onDoubleTapNode(node),
      onContextMenu: (pos) => onNodeContextMenu(pos, node),
    );
  }

  /// Emits viewport-virtualized Slivers directly into Desktop's [CustomScrollView]
  /// so large regional buckets (`> 36` nodes, up to 10,000+) only instantiate
  /// visible cells via [SliverGrid.builder], while small buckets keep smooth
  /// [AxiomCollapsibleSection] animations.
  List<Widget> buildSlivers(BuildContext context) {
    final dk = AxiomDesktopColors.of(context);
    final isSpacious = nodeListLayout == NodeListLayout.spacious;
    final cellExtent = DesktopPrecisionNodeCell.preferredExtent(context);
    // Desktop workspace has 248dp left sidebar + 24dp*2 horizontal padding
    final availW =
        (MediaQuery.sizeOf(context).width - 248.0 - 48.0).clamp(240.0, 4000.0);
    final cols = isSpacious
        ? 1
        : (availW >= 960 ? 4 : (availW >= 680 ? 3 : (availW >= 440 ? 2 : 1)));
    const gap = 10.0;

    final slivers = <Widget>[];
    for (var i = 0; i < buckets.length; i++) {
      final bucket = buckets[i];
      final expanded = expandedRegions.contains(bucket.key);
      final topPad = i == 0 ? 16.0 : 18.0;
      if (bucket.items.length <= UnifiedNodeShellCard.kLazySliverBucketThreshold) {
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.fromLTRB(24, topPad, 24, 0),
            sliver: SliverToBoxAdapter(
              child: _buildBucket(context, dk, bucket, isSpacious),
            ),
          ),
        );
      } else {
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.fromLTRB(24, topPad, 24, 0),
            sliver: SliverToBoxAdapter(
              child: _buildDesktopBucketHeaderOnly(context, dk, bucket, expanded),
            ),
          ),
        );
        if (expanded) {
          slivers.add(
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisExtent: cellExtent,
                  crossAxisSpacing: gap,
                  mainAxisSpacing: gap,
                ),
                itemCount: bucket.items.length,
                itemBuilder: (context, idx) =>
                    _buildDesktopCell(bucket.items[idx], isSpacious),
              ),
            ),
          );
        }
      }
    }
    return slivers;
  }

  Widget _buildDesktopBucketHeaderOnly(
    BuildContext context,
    AxiomDesktopColors dk,
    RegionalNodeBucket bucket,
    bool expanded,
  ) {
    final fastest = bucket.fastestLatencyMs;
    final fastestNode = bucket.fastestNode;
    final fastestColor = fastest != null && fastest > 0
        ? MifanTheme.latencyColor(fastest, context)
        : null;

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onToggleRegion(bucket.key),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        child: Row(
          children: [
            if (bucket.countryCode.isNotEmpty) ...[
              CountryFlagIcon(
                countryCode: bucket.countryCode,
                width: 19,
                height: 13.5,
                borderRadius: 3,
              ),
              const SizedBox(width: 8),
            ],
            Text(
              tr(bucket.regionName),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: dk.ink,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '${bucket.items.length}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: dk.ink3,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            AnimatedRotation(
              turns: expanded ? 0.0 : 0.5,
              duration: const Duration(milliseconds: 160),
              child: Icon(
                Icons.keyboard_arrow_up_rounded,
                size: 18,
                color: dk.ink3,
              ),
            ),
            if (fastest != null &&
                fastest > 0 &&
                fastestColor != null &&
                fastestNode != null) ...[
              const SizedBox(width: 10),
              Material(
                color: dk.subtleBg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7),
                  side: BorderSide(color: dk.border, width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onPickFastestNode(fastestNode),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3.5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${tr('Fastest')} ',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: dk.ink2,
                          ),
                        ),
                        Text(
                          formatLatency(fastest),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: fastestColor,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Single `1px` neutral hairline Desktop node cell matching `desktop-pro.css`:
/// - Resting: `dk.sheetBg` + `1px dk.border`
/// - Idle Selected: neutral high-contrast `dk.ink` contour + hollow dot
/// - Connected Selected: soft tonal `scheme.primary` wash + neutral `dk.borderStrong`
///   + emerald active dot (NEVER a blue wireframe outline!)
class DesktopPrecisionNodeCell extends StatefulWidget {
  const DesktopPrecisionNodeCell({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.connectedActive,
    this.delayMs,
    this.isChained = false,
    this.isTesting = false,
    required this.onTap,
    required this.onDoubleTap,
    required this.onContextMenu,
  });

  final String title;
  final String subtitle;
  final int? delayMs;
  final bool selected;
  final bool connectedActive;
  final bool isChained;
  final bool isTesting;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final ValueChanged<Offset> onContextMenu;

  static double preferredExtent(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final scaledText = scaler.scale(13.0 * 1.42 + 11.5 * 1.42);
    return (scaledText + 34.0).clamp(68.0, 220.0).ceilToDouble();
  }

  @override
  State<DesktopPrecisionNodeCell> createState() =>
      _DesktopPrecisionNodeCellState();
}

class _DesktopPrecisionNodeCellState extends State<DesktopPrecisionNodeCell> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dk = AxiomDesktopColors.of(context);

    final Color bg;
    final Color borderColor;
    final double borderWidth;

    if (widget.connectedActive) {
      bg = scheme.primary.withValues(alpha: dk.isDark ? 0.16 : 0.085);
      borderColor = dk.borderStrong;
      borderWidth = 1.0;
    } else if (widget.selected) {
      bg = _hovered ? dk.hoverBg : dk.subtleBg;
      borderColor = dk.ink.withValues(alpha: dk.isDark ? 0.72 : 0.65);
      borderWidth = 1.1;
    } else {
      bg = _hovered ? dk.subtleBg : dk.sheetBg;
      borderColor = _hovered ? dk.borderStrong : dk.border;
      borderWidth = 1.0;
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        onDoubleTap: () {
          HapticFeedback.mediumImpact();
          widget.onDoubleTap();
        },
        onSecondaryTapUp: (d) => widget.onContextMenu(d.globalPosition),
        child: AnimatedScale(
          scale: (_pressed &&
                  MediaQuery.maybeDisableAnimationsOf(context) != true)
              ? 0.982
              : 1.0,
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 145),
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minHeight: 62),
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: borderColor, width: borderWidth),
            ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Status Indicator Dot: Emerald solid (Connected), Hollow ink ring (Idle Selected), Muted dot (Default)
                  if (widget.connectedActive)
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF10B981),
                      ),
                    )
                  else if (widget.selected)
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: dk.ink, width: 1.6),
                      ),
                    )
                  else
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dk.ink3.withValues(alpha: 0.36),
                      ),
                    ),
                  const SizedBox(width: 7),
                  if (widget.isChained) ...[
                    Icon(
                      Icons.link_rounded,
                      size: 13,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: (widget.selected || widget.connectedActive)
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: dk.ink,
                      ),
                    ),
                  ),
                  if (_hovered)
                    Builder(
                      builder: (btnCtx) => InkWell(
                        borderRadius: BorderRadius.circular(5),
                        onTap: () {
                          final box = btnCtx.findRenderObject() as RenderBox?;
                          final pos = box != null
                              ? box.localToGlobal(box.size.center(Offset.zero))
                              : Offset.zero;
                          widget.onContextMenu(pos);
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.more_horiz_rounded,
                            size: 15,
                            color: dk.ink2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: dk.ink3,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 145),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(
                        scale:
                            Tween<double>(begin: 0.90, end: 1.0).animate(anim),
                        child: child,
                      ),
                    ),
                    child: widget.isTesting
                        ? const SizedBox(
                            key: ValueKey<String>('testing'),
                            width: 11,
                            height: 11,
                            child: CircularProgressIndicator(strokeWidth: 1.7),
                          )
                        : (widget.delayMs != null
                            ? Text(
                                formatLatency(widget.delayMs),
                                key: ValueKey<String>('d_${widget.delayMs}'),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: MifanTheme.latencyColor(
                                    widget.delayMs,
                                    context,
                                  ),
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              )
                            : Text(
                                tr('N/A'),
                                key: const ValueKey<String>('na'),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: dk.ink3.withValues(alpha: 0.78),
                                ),
                              )),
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
