import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/formatters.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/routing_dns/routing_dns_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/subscriptions/subscriptions_screen.dart';
import '../models/app_settings.dart';
import '../models/telemetry.dart';
import '../ui/liquid_glass/droplet_nav_bar.dart';
import '../ui/liquid_glass/liquid_glass_widgets.dart';
import 'providers.dart';

class AdaptiveShell extends ConsumerStatefulWidget {
  const AdaptiveShell({super.key});

  @override
  ConsumerState<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends ConsumerState<AdaptiveShell> {
  int _selectedIndex = 0;

  static const _destinations = <DropletNavDestination>[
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

  static const _pages = <Widget>[
    RepaintBoundary(child: DashboardScreen()),
    RepaintBoundary(child: SubscriptionsScreen(embedded: true)),
    RepaintBoundary(child: RoutingDnsScreen()),
    RepaintBoundary(child: SettingsScreen()),
  ];

  @override
  Widget build(BuildContext context) {
    final uiState = ref.watch(uiCoreStateProvider);
    final liquidGlass = uiState.data.settings.liquidGlassEnabled;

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

    if (!uiState.initialized) {
      return LiquidGlassBackdrop(
        enabled: liquidGlass,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Image.asset(
                    'assets/images/axiom_logo.png',
                    width: 64,
                    height: 64,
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
            return Scaffold(
              backgroundColor: Colors.transparent,
              body: Row(
                children: [
                  _DesktopSidebar(
                    destinations: _destinations,
                    selectedIndex: _selectedIndex,
                    onSelected: (i) => setState(() => _selectedIndex = i),
                    ui: uiState,
                    liquidGlass: liquidGlass,
                  ),
                  Expanded(
                    child: IndexedStack(
                      index: _selectedIndex,
                      children: _pages,
                    ),
                  ),
                ],
              ),
            );
          }

          return Scaffold(
            backgroundColor: Colors.transparent,
            extendBody: true,
            body: IndexedStack(
              index: _selectedIndex,
              children: _pages,
            ),
            bottomNavigationBar: DropletLiquidGlassNavBar(
              destinations: _destinations,
              selectedIndex: _selectedIndex,
              liquidGlass: liquidGlass,
              onSelected: (i) => setState(() => _selectedIndex = i),
            ),
          );
        },
      ),
    );
  }
}

/// Real optical frosted-glass sidebar for Windows / Desktop & Tablet layouts.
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final notifier = ref.read(appStateProvider.notifier);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final currentMode = ui.data.settings.takeoverMode;

    final sidebarContent = Container(
      width: 232,
      decoration: BoxDecoration(
        gradient: liquidGlass
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? [
                        Colors.white.withValues(alpha: 0.10),
                        Colors.white.withValues(alpha: 0.03),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.40),
                        Colors.white.withValues(alpha: 0.20),
                      ],
              )
            : null,
        color: liquidGlass
            ? null
            : (isDark ? const Color(0xFF121928) : Colors.white),
        border: Border(
          right: BorderSide(
            color: liquidGlass
                ? (isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.white.withValues(alpha: 0.82))
                : scheme.outlineVariant.withValues(alpha: 0.5),
            width: 1.0,
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(14, 20, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Brand Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.asset(
                    'assets/images/axiom_logo.png',
                    width: 38,
                    height: 38,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'AXIOM',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.4,
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            Platform.isWindows ? 'Windows' : 'Desktop',
                            style: TextStyle(
                              fontSize: 11,
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (Platform.isWindows && ui.windowsIsAdmin) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981)
                                    .withValues(alpha: 0.18),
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
          const SizedBox(height: 22),

          // 2. Navigation Destinations
          for (int i = 0; i < destinations.length; i++) ...[
            _SidebarNavTile(
              destination: destinations[i],
              selected: selectedIndex == i,
              liquidGlass: liquidGlass,
              onTap: () => onSelected(i),
            ),
            const SizedBox(height: 5),
          ],

          const Spacer(),

          // 3. Bottom Quick Mode Switcher & Live Telemetry Card
          LiquidGlassCard(
            liquidGlass: liquidGlass,
            borderRadius: 16,
            padding: const EdgeInsets.all(12),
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
                            : scheme.outline,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        isConnected ? '隧道运行中' : '待机未连接',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isConnected
                              ? const Color(0xFF10B981)
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (Platform.isWindows)
                      Text(
                        'Ctrl+Alt+A',
                        style: TextStyle(
                          fontSize: 10,
                          color: scheme.outline,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
                if (isConnected) ...[
                  const SizedBox(height: 6),
                  RepaintBoundary(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final traffic = ref.watch(liveTrafficProvider);
                        return Text(
                          '↑ ${formatSpeed(traffic.upBytesPerSec)}  ↓ ${formatSpeed(traffic.downBytesPerSec)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final m in const [
                      InboundTakeoverMode.systemProxy,
                      InboundTakeoverMode.tun,
                      InboundTakeoverMode.proxyOnly,
                    ])
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () =>
                            notifier.setTakeoverModeAndReconnectIfNeeded(m),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: currentMode == m
                                ? scheme.primary.withValues(alpha: 0.18)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: currentMode == m
                                  ? scheme.primary.withValues(alpha: 0.62)
                                  : scheme.outlineVariant.withValues(alpha: 0.6),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (Platform.isWindows &&
                                  m == InboundTakeoverMode.tun &&
                                  !ui.windowsIsAdmin) ...[
                                Icon(
                                  Icons.shield_outlined,
                                  size: 11,
                                  color: currentMode == m
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 2),
                              ],
                              Text(
                                m.shortLabel,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: currentMode == m
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: currentMode == m
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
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

    // Sidebar sits in a side-by-side Row with no scrolling content beneath it;
    // skipping a redundant full-height σ24 BackdropFilter saves desktop GPU cost with identical visuals.
    return RepaintBoundary(child: sidebarContent);
  }
}

class _SidebarNavTile extends StatelessWidget {
  const _SidebarNavTile({
    required this.destination,
    required this.selected,
    required this.liquidGlass,
    required this.onTap,
  });

  final DropletNavDestination destination;
  final bool selected;
  final bool liquidGlass;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: selected && liquidGlass
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? [
                        scheme.primary.withValues(alpha: 0.24),
                        scheme.primary.withValues(alpha: 0.10),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.56),
                        Colors.white.withValues(alpha: 0.30),
                      ],
              ),
              border: Border.all(
                color: isDark
                    ? scheme.primary.withValues(alpha: 0.48)
                    : Colors.white.withValues(alpha: 0.92),
                width: 1.1,
              ),
            )
          : null,
      child: Material(
        color: selected && !liquidGlass
            ? scheme.primary.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(
                  selected ? destination.selectedIcon : destination.icon,
                  size: 20,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Text(
                  destination.label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? scheme.primary : scheme.onSurface,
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
