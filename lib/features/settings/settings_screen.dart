import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/constants/app_version.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/telemetry.dart';
import '../connections_logs/connections_logs_screen.dart';
import '../theme/theme_screen.dart';
import 'settings_subscreens.dart';

enum _SettingsPane { theme, network, core, desktop, backup, about }

/// FlClash Tools-inspired minimalist grouped Settings screen:
/// - Mobile (`width < 820`): clean grouped rows pushing sub-screens.
/// - Desktop (`width >= 820`): native Windows 11 Master-Detail split view
///   so switching between 主题 / 网络 / 内核 / 桌面 / 备份 / 关于 stays inline
///   without hiding the main desktop sidebar.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  _SettingsPane _selectedPane = _SettingsPane.theme;

  String _coreShortName(CoreEngineType core) => switch (core) {
        CoreEngineType.singBox => 'sing-box',
        CoreEngineType.xray => 'Xray',
        CoreEngineType.mihomo => 'Mihomo',
      };

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final settings = ui.data.settings;
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final width = MediaQuery.sizeOf(context).width;

    // Wide desktop: native Master-Detail two-pane settings
    if (width >= 820) {
      return _buildDesktopMasterDetail(context, ui, settings);
    }

    void pushPage(Widget page) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => page),
      );
    }

    final isWide = width >= 720;
    final hPad = isWide ? 24.0 : 16.0;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isWide ? 920 : 760),
          child: ListView(
            padding: EdgeInsets.fromLTRB(hPad, 8, hPad, isWide ? 28 : 112),
            children: [
              // 1. Monitoring (desktop already exposes `连接与日志` directly in the left sidebar)
              if (!isWide) ...[
                SettingsSection(
                  children: [
                    SettingsNavRow(
                      icon: Icons.insights_rounded,
                      title: '连接与日志',
                      trailingWidget: isConnected
                          ? RepaintBoundary(
                              child: Consumer(
                                builder: (context, ref, _) {
                                  final traffic =
                                      ref.watch(liveTrafficProvider);
                                  return Text(
                                    '↑${formatSpeed(traffic.upBytesPerSec)} ↓${formatSpeed(traffic.downBytesPerSec)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            )
                          : null,
                      onTap: () => pushPage(const ConnectionsLogsScreen()),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
              ],

              // 2. Settings
              SettingsSection(
                title: '设置',
                children: [
                  SettingsNavRow(
                    icon: Icons.palette_outlined,
                    title: '主题',
                    trailingWidget: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: settings.primaryColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    onTap: () => pushPage(const ThemeScreen()),
                  ),
                  SettingsNavRow(
                    icon: Icons.lan_outlined,
                    title: '网络',
                    trailingValue:
                        '${settings.takeoverMode.shortLabel} · ${settings.mixedPort}',
                    onTap: () => pushPage(const NetworkSettingsScreen()),
                  ),
                  SettingsNavRow(
                    icon: Icons.memory_rounded,
                    title: '内核',
                    trailingValue: _coreShortName(settings.activeCore),
                    onTap: () => pushPage(const CoreSettingsScreen()),
                  ),
                  if (Platform.isWindows)
                    SettingsNavRow(
                      icon: Icons.desktop_windows_outlined,
                      title: '桌面',
                      trailingValue: ui.windowsIsAdmin ? '管理员' : null,
                      onTap: () => pushPage(const DesktopSettingsScreen()),
                    ),
                  SettingsNavRow(
                    icon: Icons.backup_outlined,
                    title: '备份与恢复',
                    onTap: () => pushPage(const BackupRestoreScreen()),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // 3. Other
              SettingsSection(
                title: '其他',
                children: [
                  SettingsNavRow(
                    icon: Icons.info_outline_rounded,
                    title: '关于',
                    trailingValue: 'v$kAxiomVersion',
                    onTap: () => pushPage(const AboutScreen()),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopMasterDetail(
    BuildContext context,
    AppUiState ui,
    AppSettings settings,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final items = <({
      _SettingsPane pane,
      IconData icon,
      String title,
      String? subtitle,
      Widget? trailing,
    })>[
      (
        pane: _SettingsPane.theme,
        icon: Icons.palette_outlined,
        title: '主题',
        subtitle: settings.themePreference.displayName,
        trailing: Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: settings.primaryColor,
            shape: BoxShape.circle,
          ),
        ),
      ),
      (
        pane: _SettingsPane.network,
        icon: Icons.lan_outlined,
        title: '网络',
        subtitle: 'mixed:${settings.mixedPort}',
        trailing: null,
      ),
      (
        pane: _SettingsPane.core,
        icon: Icons.memory_rounded,
        title: '内核',
        subtitle: _coreShortName(settings.activeCore),
        trailing: null,
      ),
      if (Platform.isWindows)
        (
          pane: _SettingsPane.desktop,
          icon: Icons.desktop_windows_outlined,
          title: '桌面',
          subtitle: ui.windowsIsAdmin ? '管理员权限' : '托盘与自启',
          trailing: null,
        ),
      (
        pane: _SettingsPane.backup,
        icon: Icons.backup_outlined,
        title: '备份与恢复',
        subtitle: 'JSON 导入导出',
        trailing: null,
      ),
      (
        pane: _SettingsPane.about,
        icon: Icons.info_outline_rounded,
        title: '关于',
        subtitle: 'v$kAxiomVersion',
        trailing: null,
      ),
    ];

    final activePane = items.any((i) => i.pane == _selectedPane)
        ? _selectedPane
        : _SettingsPane.theme;

    final detailWidget = switch (activePane) {
      _SettingsPane.theme => const ThemeScreen(embedded: true),
      _SettingsPane.network => const NetworkSettingsScreen(embedded: true),
      _SettingsPane.core => const CoreSettingsScreen(embedded: true),
      _SettingsPane.desktop => const DesktopSettingsScreen(embedded: true),
      _SettingsPane.backup => const BackupRestoreScreen(embedded: true),
      _SettingsPane.about => const AboutScreen(embedded: true),
    };

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Row(
        children: [
          Container(
            width: 212,
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(
                  color: scheme.onSurface.withValues(alpha: 0.08),
                  width: 0.7,
                ),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(14, 18, 12, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(10, 0, 8, 14),
                  child: Text(
                    '设置',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 4),
                    itemBuilder: (context, idx) {
                      final item = items[idx];
                      final selected = item.pane == activePane;
                      final isDark =
                          Theme.of(context).brightness == Brightness.dark;
                      return Material(
                        color: selected
                            ? scheme.primary
                                .withValues(alpha: isDark ? 0.16 : 0.10)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () =>
                              setState(() => _selectedPane = item.pane),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  item.icon,
                                  size: 19,
                                  color: selected
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: selected
                                              ? FontWeight.w700
                                              : FontWeight.w400,
                                          color: selected
                                              ? scheme.primary
                                              : scheme.onSurface,
                                        ),
                                      ),
                                      if (item.subtitle != null)
                                        Text(
                                          item.subtitle!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (item.trailing != null) ...[
                                  const SizedBox(width: 6),
                                  item.trailing!,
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
          ),
          Expanded(child: detailWidget),
        ],
      ),
    );
  }
}
