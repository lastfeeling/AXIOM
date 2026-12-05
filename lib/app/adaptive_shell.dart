import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_version.dart';
import '../core/utils/formatters.dart';
import '../features/connections_logs/connections_logs_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/routing_dns/routing_dns_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/subscriptions/subscriptions_screen.dart';
import '../models/app_settings.dart';
import '../models/telemetry.dart';
import '../ui/axiom_launch_actuator.dart';
import '../ui/desktop_chrome.dart';
import '../ui/liquid_glass/droplet_nav_bar.dart';
import '../ui/liquid_glass/liquid_glass_widgets.dart';
import 'providers.dart';

enum _ShellTab { dashboard, subscriptions, routing, monitor, settings }

class AdaptiveShell extends ConsumerStatefulWidget {
  const AdaptiveShell({super.key});

  @override
  ConsumerState<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends ConsumerState<AdaptiveShell> {
  _ShellTab _activeTab = _ShellTab.dashboard;

  // Per-tab nested Navigators on Desktop so pushing detail routes (Chain Proxy,
  // DNS, Node Editor) NEVER covers or hides `_DesktopSidebar`!
  final List<GlobalKey<NavigatorState>> _desktopNavKeys = List.generate(
    5,
    (_) => GlobalKey<NavigatorState>(),
  );
  final ValueNotifier<bool> _desktopMonitorActive = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _desktopMonitorActive.dispose();
    super.dispose();
  }

  Widget _buildDesktopTabNavigator(int index, Widget rootChild) {
    return RepaintBoundary(
      child: Navigator(
        key: _desktopNavKeys[index],
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => rootChild,
        ),
      ),
    );
  }

  static const _mobileTabs = <_ShellTab>[
    _ShellTab.dashboard,
    _ShellTab.subscriptions,
    _ShellTab.routing,
    _ShellTab.settings,
  ];

  static const _desktopTabs = <_ShellTab>[
    _ShellTab.dashboard,
    _ShellTab.subscriptions,
    _ShellTab.routing,
    _ShellTab.monitor,
    _ShellTab.settings,
  ];

  static const _mobileDestinations = <DropletNavDestination>[
    DropletNavDestination(
      label: '节点',
      icon: Icons.hub_outlined,
      selectedIcon: Icons.hub_rounded,
    ),
    DropletNavDestination(
      label: '订阅',
      icon: Icons.cloud_sync_outlined,
      selectedIcon: Icons.cloud_sync_rounded,
    ),
    DropletNavDestination(
      label: '分流',
      icon: Icons.alt_route_outlined,
      selectedIcon: Icons.alt_route_rounded,
    ),
    DropletNavDestination(
      label: '设置',
      icon: Icons.tune_outlined,
      selectedIcon: Icons.tune_rounded,
    ),
  ];

  static const _desktopDestinations = <DropletNavDestination>[
    DropletNavDestination(
      label: '节点',
      icon: Icons.hub_outlined,
      selectedIcon: Icons.hub_rounded,
    ),
    DropletNavDestination(
      label: '订阅',
      icon: Icons.cloud_sync_outlined,
      selectedIcon: Icons.cloud_sync_rounded,
    ),
    DropletNavDestination(
      label: '分流',
      icon: Icons.alt_route_outlined,
      selectedIcon: Icons.alt_route_rounded,
    ),
    DropletNavDestination(
      label: '连接与日志',
      icon: Icons.insights_outlined,
      selectedIcon: Icons.insights_rounded,
    ),
    DropletNavDestination(
      label: '设置',
      icon: Icons.tune_outlined,
      selectedIcon: Icons.tune_rounded,
    ),
  ];

  static const _mobilePages = <Widget>[
    RepaintBoundary(child: DashboardScreen()),
    RepaintBoundary(child: SubscriptionsScreen(embedded: true)),
    RepaintBoundary(child: RoutingDnsScreen()),
    RepaintBoundary(child: SettingsScreen()),
  ];

  @override
  Widget build(BuildContext context) {
    final uiState = ref.watch(uiCoreStateProvider);
    final settings = uiState.data.settings;
    final glassMode = settings.effectiveLiquidGlassMode;
    final liquidGlass = settings.liquidGlassEnabled;
    final floatingBar = settings.floatingNavBar;

    ref.listen<String?>(
      appStateProvider.select((s) => s.lastError),
      (prev, next) {
        if (next != null && next != prev) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(next),
              backgroundColor: Theme.of(context).colorScheme.error,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
    );

    ref.listen<String?>(
      appStateProvider.select((s) => s.lastNotice),
      (prev, next) {
        if (next != null && next != prev) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(next),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
    );

    if (!uiState.initialized) {
      return LiquidGlassBackdrop(
        enabled: liquidGlass,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: Colors.black.withValues(alpha: 0.08),
                      width: 0.8,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(17.5),
                    child: Image.asset(
                      'assets/images/axiom_logo.png',
                      width: 64,
                      height: 64,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                const SizedBox(height: 12),
                const Text('正在初始化 AXIOM 代理引擎...'),
              ],
            ),
          ),
        ),
      );
    }

    return LiquidGlassBackdrop(
      enabled: liquidGlass,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 720;
          if (isWide) {
            final desktopIndex = _desktopTabs.indexOf(_activeTab);
            final safeDesktopIndex = desktopIndex >= 0 ? desktopIndex : 0;
            final monitorActive = _activeTab == _ShellTab.monitor;
            if (_desktopMonitorActive.value != monitorActive) {
              _desktopMonitorActive.value = monitorActive;
            }

            final dk = AxiomDesktopColors.of(context);
            final connState = uiState.connectionState;
            final isBusy = connState == VpnConnectionState.connecting ||
                connState == VpnConnectionState.disconnecting;

            return CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.keyA,
                  control: true,
                  shift: true,
                ): () {
                  if (!isBusy) {
                    ref.read(appStateProvider.notifier).toggleConnect();
                  }
                },
              },
              child: Scaffold(
                backgroundColor: liquidGlass ? Colors.transparent : dk.railBg,
                body: ColoredBox(
                  color: liquidGlass
                      ? dk.railBg.withValues(alpha: dk.isDark ? 0.86 : 0.88)
                      : dk.railBg,
                  child: Row(
                    children: [
                      _DesktopSidebar(
                        destinations: _desktopDestinations,
                        selectedIndex: safeDesktopIndex,
                        onSelected: (i) {
                          if (i == safeDesktopIndex) {
                            _desktopNavKeys[i]
                                .currentState
                                ?.popUntil((route) => route.isFirst);
                          } else {
                            setState(() => _activeTab = _desktopTabs[i]);
                          }
                        },
                        ui: uiState,
                      ),
                      Expanded(
                        child: Container(
                          margin: const EdgeInsets.fromLTRB(0, 10, 10, 10),
                          decoration: BoxDecoration(
                            color: dk.sheetBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: dk.border, width: 1),
                            boxShadow: dk.isDark
                                ? const []
                                : [
                                    BoxShadow(
                                      color: Colors.black
                                          .withValues(alpha: 0.035),
                                      blurRadius: 12,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: IndexedStack(
                            index: safeDesktopIndex,
                            children: [
                              _buildDesktopTabNavigator(
                                0,
                                const DashboardScreen(),
                              ),
                              _buildDesktopTabNavigator(
                                1,
                                const SubscriptionsScreen(embedded: true),
                              ),
                              _buildDesktopTabNavigator(
                                2,
                                const RoutingDnsScreen(),
                              ),
                              _buildDesktopTabNavigator(
                                3,
                                ValueListenableBuilder<bool>(
                                  valueListenable: _desktopMonitorActive,
                                  builder: (_, active, _) =>
                                      ConnectionsLogsScreen(
                                    embedded: true,
                                    isActive: active,
                                  ),
                                ),
                              ),
                              _buildDesktopTabNavigator(
                                4,
                                const SettingsScreen(),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          if (_desktopMonitorActive.value) {
            _desktopMonitorActive.value = false;
          }

          final mobileIdx = _mobileTabs.indexOf(_activeTab);
          final safeMobileIdx = mobileIdx >= 0 ? mobileIdx : 3;

          return Scaffold(
            backgroundColor: Colors.transparent,
            extendBody: floatingBar,
            body: IndexedStack(
              index: safeMobileIdx,
              children: _mobilePages,
            ),
            bottomNavigationBar: DropletLiquidGlassNavBar(
              destinations: _mobileDestinations,
              selectedIndex: safeMobileIdx,
              glassMode: glassMode,
              floating: floatingBar,
              onSelected: (i) => setState(() => _activeTab = _mobileTabs[i]),
            ),
          );
        },
      ),
    );
  }
}

/// Architectural Inset-Sheet Desktop Sidebar Rail:
/// Clean `224dp` rail with compact brand header, 5 hairline-calm destinations,
/// compact takeover segmented pill (`系统 | TUN | 端口`), single-line proxy
/// endpoint readout (`127.0.0.1:10808`), and live active-node status footer.
class _DesktopSidebar extends ConsumerWidget {
  const _DesktopSidebar({
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.ui,
  });

  final List<DropletNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final AppUiState ui;

  Future<void> _showQuickPortDialog(
    BuildContext context,
    AppStateNotifier notifier,
    AppSettings settings,
  ) async {
    final ctrl = TextEditingController(text: settings.mixedPort.toString());
    String? errorText;
    int? parsed;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('代理端口'),
          content: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: InputDecoration(
              hintText: '10808',
              errorText: errorText,
            ),
            onChanged: (_) {
              if (errorText != null) setLocal(() => errorText = null);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final p = int.tryParse(ctrl.text.trim());
                if (p == null || p < 1 || p > 65535) {
                  setLocal(() => errorText = '请输入 1-65535 端口');
                  return;
                }
                parsed = p;
                Navigator.pop(ctx, true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && parsed != null) {
      await notifier.updateSettings(settings.copyWith(mixedPort: parsed));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('代理端口已更新为 $parsed')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final dk = AxiomDesktopColors.of(context);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final isBusy = ui.connectionState == VpnConnectionState.connecting ||
        ui.connectionState == VpnConnectionState.disconnecting;
    final currentMode = settings.takeoverMode;
    final port = settings.mixedPort;
    final allowLan = settings.allowLan;

    final connCount = ref.watch(
      appStateProvider.select((s) => s.connections.length),
    );

    final badgeValues = <String?>[
      ui.activeGroupNodes.isNotEmpty ? '${ui.activeGroupNodes.length}' : null,
      ui.visibleGroups.isNotEmpty ? '${ui.visibleGroups.length}' : null,
      null,
      connCount > 0 ? '$connCount' : null,
      null,
    ];

    return RepaintBoundary(
      child: SizedBox(
        width: 224,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Compact Brand Header (`Logo + AXIOM + v1.0.x`)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 6, 18),
                child: Row(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: dk.border, width: 0.8),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(7.2),
                        child: Image.asset(
                          'assets/images/axiom_logo.png',
                          width: 26,
                          height: 26,
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        'AXIOM',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                          color: dk.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (Platform.isWindows && ui.windowsIsAdmin) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Text(
                          'ADM',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF10B981),
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      'v$kAxiomVersion',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: dk.ink3,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),

              // 2. Navigation Destinations
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (int i = 0; i < destinations.length; i++) ...[
                        _SidebarNavTile(
                          destination: destinations[i],
                          selected: selectedIndex == i,
                          badge: i < badgeValues.length ? badgeValues[i] : null,
                          onTap: () => onSelected(i),
                        ),
                        const SizedBox(height: 2),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // 3. Compact Rail Footer (Takeover Segmented + Endpoint + Live Status)
              Container(
                padding: const EdgeInsets.only(top: 12),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: dk.border, width: 1)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 3-Segment Takeover Switcher (`系统 | TUN | 端口`)
                    DesktopSegmentBar<InboundTakeoverMode>(
                      expand: true,
                      selected: currentMode,
                      onChanged: (m) =>
                          notifier.setTakeoverModeAndReconnectIfNeeded(m),
                      items: [
                        (
                          value: InboundTakeoverMode.systemProxy,
                          label: '系统',
                          icon: null,
                        ),
                        (
                          value: InboundTakeoverMode.tun,
                          label: 'TUN',
                          icon: (Platform.isWindows && !ui.windowsIsAdmin)
                              ? Icons.shield_outlined
                              : null,
                        ),
                        (
                          value: InboundTakeoverMode.proxyOnly,
                          label: '端口',
                          icon: null,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Single-line Endpoint Readout (`127.0.0.1:10808` + `本机/局域网` + Edit)
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () {
                              final addr =
                                  '${allowLan ? '0.0.0.0' : '127.0.0.1'}:$port';
                              Clipboard.setData(ClipboardData(text: addr));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('已复制代理地址 $addr')),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                                vertical: 3,
                              ),
                              child: Text(
                                '${allowLan ? '0.0.0.0' : '127.0.0.1'}:$port',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: dk.ink2,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Material(
                          color: allowLan
                              ? scheme.primary.withValues(alpha: 0.14)
                              : dk.subtleBg,
                          borderRadius: BorderRadius.circular(6),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => notifier.updateSettings(
                              settings.copyWith(allowLan: !allowLan),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              child: Text(
                                allowLan ? '局域网' : '本机',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: allowLan ? scheme.primary : dk.ink2,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        DesktopIconButton(
                          icon: Icons.edit_outlined,
                          tooltip: '修改代理端口',
                          size: 26,
                          iconSize: 13.5,
                          onTap: () =>
                              _showQuickPortDialog(context, notifier, settings),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Single-line Live Connection & Active Node Status
                    Container(
                      padding: const EdgeInsets.only(top: 8),
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: dk.border, width: 1),
                        ),
                      ),
                      child: Row(
                        children: [
                          AxiomStatusBeacon(
                            isConnected: isConnected,
                            isBusy: isBusy,
                            size: 7.5,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              isConnected
                                  ? ui.activeDisplayNodeName
                                  : (isBusy ? '切换中...' : '未连接'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isConnected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: isConnected ? dk.ink : dk.ink3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (isConnected)
                            RepaintBoundary(
                              child: Consumer(
                                builder: (context, ref, _) {
                                  final traffic =
                                      ref.watch(liveTrafficProvider);
                                  return Text(
                                    '↓${formatSpeed(traffic.downBytesPerSec)}',
                                    maxLines: 1,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF10B981),
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            )
                          else
                            Text(
                              '—',
                              style: TextStyle(fontSize: 11.5, color: dk.ink3),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarNavTile extends StatelessWidget {
  const _SidebarNavTile({
    required this.destination,
    required this.selected,
    this.badge,
    required this.onTap,
  });

  final DropletNavDestination destination;
  final bool selected;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dk = AxiomDesktopColors.of(context);
    final fill = selected
        ? (dk.isDark
            ? Colors.white.withValues(alpha: 0.08)
            : dk.sheetBg)
        : Colors.transparent;

    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(9),
        boxShadow: (selected && !dk.isDark)
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.045),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ]
            : const [],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          hoverColor: dk.hoverBg,
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Icon(
                    selected ? destination.selectedIcon : destination.icon,
                    size: 17.5,
                    color: selected ? scheme.primary : dk.ink2,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      destination.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                        color: selected ? dk.ink : dk.ink2,
                      ),
                    ),
                  ),
                  if (badge != null)
                    Text(
                      badge!,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: selected ? dk.ink2 : dk.ink3,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
