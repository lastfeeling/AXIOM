import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/dashboard/dashboard_screen.dart';
import '../features/routing_dns/routing_dns_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/subscriptions/subscriptions_screen.dart';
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
    DashboardScreen(),
    SubscriptionsScreen(embedded: true),
    RoutingDnsScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final uiState = ref.watch(appStateProvider);
    final liquidGlass = uiState.data.settings.liquidGlassEnabled;

    ref.listen<AppUiState>(appStateProvider, (prev, next) {
      if (next.lastError != null && next.lastError != prev?.lastError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.lastError!),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    });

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
                  NavigationRail(
                    backgroundColor: liquidGlass
                        ? Colors.white.withValues(
                            alpha: Theme.of(context).brightness ==
                                    Brightness.dark
                                ? 0.04
                                : 0.45,
                          )
                        : null,
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: (i) =>
                        setState(() => _selectedIndex = i),
                    labelType: NavigationRailLabelType.all,
                    leading: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.asset(
                              'assets/images/axiom_logo.png',
                              width: 44,
                              height: 44,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'AXIOM',
                            style: Theme.of(context)
                                .textTheme
                                .labelMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.1,
                                ),
                          ),
                        ],
                      ),
                    ),
                    destinations: [
                      for (final d in _destinations)
                        NavigationRailDestination(
                          icon: Icon(d.icon),
                          selectedIcon: Icon(d.selectedIcon),
                          label: Text(d.label),
                        ),
                    ],
                  ),
                  const VerticalDivider(width: 1),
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
