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
import '../ui/liquid_glass/droplet_nav_bar.dart';
import '../ui/liquid_glass/liquid_glass_widgets.dart';
import 'providers.dart';
import 'theme.dart';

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

            return Scaffold(
              backgroundColor: Colors.transparent,
              body: Row(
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
                    liquidGlass: liquidGlass,
                  ),
                  Expanded(
                    child: IndexedStack(
                      index: safeDesktopIndex,
                      children: [
                        _buildDesktopTabNavigator(0, const DashboardScreen()),
                        _buildDesktopTabNavigator(
                          1,
                          const SubscriptionsScreen(embedded: true),
                        ),
                        _buildDesktopTabNavigator(2, const RoutingDnsScreen()),
                        _buildDesktopTabNavigator(
                          3,
                          ValueListenableBuilder<bool>(
                            valueListenable: _desktopMonitorActive,
                            builder: (_, active, _) => ConnectionsLogsScreen(
                              embedded: true,
                              isActive: active,
                            ),
                          ),
                        ),
                        _buildDesktopTabNavigator(4, const SettingsScreen()),
                      ],
                    ),
                  ),
                ],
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

/// FlClash / v2rayN-inspired modern desktop sidebar:
/// clean brand header, 5 destinations with active accent indicator,
/// live `本地:[mixed:10808]` & `局域网:[mixed:10808]` endpoint card,
/// 3-segment takeover switcher, and 1-click connect control.
class _DesktopSidebar extends ConsumerWidget {
  const _DesktopSidebar({
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.ui,
    required this.liquidGlass,
  });

  final List<DropletNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final AppUiState ui;
  final bool liquidGlass;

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
          SnackBar(content: Text('代理端口已切换为 mixed:$parsed')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final isBusy = ui.connectionState == VpnConnectionState.connecting ||
        ui.connectionState == VpnConnectionState.disconnecting;
    final currentMode = settings.takeoverMode;
    final port = settings.mixedPort;
    final allowLan = settings.allowLan;

    final sidebarBg = isDark
        ? scheme.surfaceContainerLow
        : MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);

    final badgeValues = <String?>[
      ui.activeGroupNodes.isNotEmpty ? '${ui.activeGroupNodes.length}' : null,
      ui.visibleGroups.length > 1 ? '${ui.visibleGroups.length}' : null,
      null,
      null,
      null,
    ];

    return RepaintBoundary(
      child: Container(
        width: 248,
        decoration: BoxDecoration(
          color: sidebarBg,
          border: Border(
            right: BorderSide(
              color: scheme.onSurface.withValues(alpha: 0.08),
              width: 0.7,
            ),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(14, 18, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Brand Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: scheme.onSurface.withValues(alpha: 0.08),
                        width: 0.7,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10.5),
                      child: Image.asset(
                        'assets/images/axiom_logo.png',
                        width: 36,
                        height: 36,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'AXIOM',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.4,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '${Platform.isWindows ? 'Win' : 'Desktop'} · v$kAxiomVersion',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (Platform.isWindows && ui.windowsIsAdmin) ...[
                              const SizedBox(width: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981)
                                      .withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: const Text(
                                  'ADMIN',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF10B981),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // 2. Navigation Destinations (scroll-safe at compact heights)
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
                      const SizedBox(height: 4),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // 3. Proxy Endpoint Readout Card (`本地:[mixed:10808]` / `局域网:[mixed:10808]`)
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
              decoration: BoxDecoration(
                color: blockBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: scheme.onSurface.withValues(alpha: 0.06),
                  width: 0.7,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isConnected
                              ? const Color(0xFF10B981)
                              : scheme.outline,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () {
                            Clipboard.setData(
                              ClipboardData(text: '127.0.0.1:$port'),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已复制本地代理地址 127.0.0.1:$port'),
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              '本地:[mixed:$port]',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: '修改代理端口',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () =>
                              _showQuickPortDialog(context, notifier, settings),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.edit_outlined,
                              size: 13.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => notifier.updateSettings(
                      settings.copyWith(allowLan: !allowLan),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: allowLan
                                  ? (isConnected
                                      ? const Color(0xFF10B981)
                                      : scheme.primary)
                                  : scheme.outline.withValues(alpha: 0.55),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              allowLan ? '局域网:[mixed:$port]' : '局域网:[未开启]',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: allowLan
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: allowLan
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: allowLan
                                  ? scheme.primary.withValues(alpha: 0.16)
                                  : scheme.onSurface.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              allowLan ? '已开' : '开启',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: allowLan
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // 4. Takeover Mode & Quick Connect Card
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: blockBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isConnected
                      ? scheme.primary.withValues(alpha: 0.35)
                      : scheme.onSurface.withValues(alpha: 0.06),
                  width: isConnected ? 1.0 : 0.7,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      for (final (idx, m) in const [
                        (0, InboundTakeoverMode.systemProxy),
                        (1, InboundTakeoverMode.tun),
                        (2, InboundTakeoverMode.proxyOnly),
                      ]) ...[
                        if (idx > 0) const SizedBox(width: 4),
                        Expanded(
                          child: _DesktopModePill(
                            label: switch (m) {
                              InboundTakeoverMode.systemProxy => '系统代理',
                              InboundTakeoverMode.tun => 'TUN',
                              InboundTakeoverMode.proxyOnly => '仅端口',
                            },
                            selected: currentMode == m,
                            needsAdmin: Platform.isWindows &&
                                m == InboundTakeoverMode.tun &&
                                !ui.windowsIsAdmin,
                            onTap: () =>
                                notifier.setTakeoverModeAndReconnectIfNeeded(m),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 9),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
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
                                Flexible(
                                  child: Text(
                                    isConnected
                                        ? '隧道运行中'
                                        : (isBusy ? '切换中...' : '待机未连接'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: isConnected
                                          ? const Color(0xFF10B981)
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            if (isConnected)
                              RepaintBoundary(
                                child: Consumer(
                                  builder: (context, ref, _) {
                                    final traffic =
                                        ref.watch(liveTrafficProvider);
                                    return Text(
                                      '↑${formatSpeed(traffic.upBytesPerSec)} ↓${formatSpeed(traffic.downBytesPerSec)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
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
                                (Platform.isWindows && settings.hotkeyEnabled)
                                    ? '快捷键 ${settings.hotkeyLabel}'
                                    : ui.activeGroup.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: scheme.outline,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: isConnected ? '断开代理' : '启动代理',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(11),
                          onTap: isBusy ? null : notifier.toggleConnect,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: isConnected
                                  ? scheme.primary
                                  : MifanSurfaceLevel.block.colorOf(scheme),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Center(
                              child: isBusy
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: isConnected
                                            ? scheme.onPrimary
                                            : scheme.primary,
                                      ),
                                    )
                                  : Icon(
                                      isConnected
                                          ? Icons.power_settings_new_rounded
                                          : Icons.play_arrow_rounded,
                                      size: 20,
                                      color: isConnected
                                          ? scheme.onPrimary
                                          : scheme.primary,
                                    ),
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
      ),
    );
  }
}

class _DesktopModePill extends StatelessWidget {
  const _DesktopModePill({
    required this.label,
    required this.selected,
    required this.needsAdmin,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool needsAdmin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    return Material(
      color: selected ? scheme.primary : cardBg,
      borderRadius: BorderRadius.circular(9),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (needsAdmin) ...[
                Icon(
                  Icons.shield_outlined,
                  size: 11,
                  color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 2),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fill = selected
        ? scheme.primary.withValues(alpha: isDark ? 0.16 : 0.10)
        : Colors.transparent;
    return Material(
      color: fill,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10.5),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 3,
                height: selected ? 18 : 0,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected ? destination.selectedIcon : destination.icon,
                size: 19.5,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  destination.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.8,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? scheme.primary : scheme.onSurface,
                  ),
                ),
              ),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? scheme.primary.withValues(alpha: 0.16)
                        : MifanSurfaceLevel.block.colorOf(scheme),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    badge!,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color:
                          selected ? scheme.primary : scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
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
