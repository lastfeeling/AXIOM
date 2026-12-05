import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/constants/app_version.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/telemetry.dart';
import '../../ui/desktop_chrome.dart';
import '../connections_logs/connections_logs_screen.dart';
import '../theme/theme_screen.dart';
import 'settings_subscreens.dart';

enum _SettingsPane { theme, network, core, resources, desktop, backup, about }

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

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final settings = ui.data.settings;
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final width = MediaQuery.sizeOf(context).width;

    // Wide desktop: native Master-Detail two-pane settings
    if (width >= 720) {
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
          constraints: BoxConstraints(maxWidth: isWide ? 960 : 760),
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
                    trailingValue: 'sing-box',
                    onTap: () => pushPage(const CoreSettingsScreen()),
                  ),
                  SettingsNavRow(
                    icon: Icons.folder_zip_outlined,
                    title: '资源',
                    trailingValue: (ui.rulesetStatus != null &&
                            ui.rulesetStatus!.totalBytes > 0)
                        ? formatBytes(ui.rulesetStatus!.totalBytes)
                            .replaceAll(' ', '')
                        : '${ui.rulesetStatus?.installedCount ?? 0} 份',
                    onTap: () => pushPage(const ResourcesSettingsScreen()),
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
      Widget? trailing,
    })>[
      (
        pane: _SettingsPane.theme,
        icon: Icons.palette_outlined,
        title: '主题',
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
        trailing: null,
      ),
      (
        pane: _SettingsPane.core,
        icon: Icons.memory_rounded,
        title: '内核',
        trailing: null,
      ),
      (
        pane: _SettingsPane.resources,
        icon: Icons.folder_zip_outlined,
        title: '资源',
        trailing: null,
      ),
      if (Platform.isWindows)
        (
          pane: _SettingsPane.desktop,
          icon: Icons.desktop_windows_outlined,
          title: '桌面',
          trailing: null,
        ),
      (
        pane: _SettingsPane.backup,
        icon: Icons.backup_outlined,
        title: '备份与恢复',
        trailing: null,
      ),
      (
        pane: _SettingsPane.about,
        icon: Icons.info_outline_rounded,
        title: '关于',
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
      _SettingsPane.resources => const ResourcesSettingsScreen(embedded: true),
      _SettingsPane.desktop => const DesktopSettingsScreen(embedded: true),
      _SettingsPane.backup => const BackupRestoreScreen(embedded: true),
      _SettingsPane.about => const AboutScreen(embedded: true),
    };

    final dk = AxiomDesktopColors.of(context);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DesktopSheetTopBar(title: '设置'),
          Expanded(
            child: Row(
              children: [
                Container(
                  width: 196,
                  decoration: BoxDecoration(
                    color: dk.subtleBg,
                    border: Border(
                      right: BorderSide(color: dk.border, width: 1),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 14),
                  child: ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (context, idx) {
                      final item = items[idx];
                      final selected = item.pane == activePane;
                      final fill = selected
                          ? (dk.isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : dk.sheetBg)
                          : Colors.transparent;
                      return Container(
                        decoration: BoxDecoration(
                          color: fill,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: (selected && !dk.isDark)
                              ? [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.045),
                                    blurRadius: 3,
                                    offset: const Offset(0, 1),
                                  ),
                                ]
                              : const [],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () =>
                                setState(() => _selectedPane = item.pane),
                            hoverColor: dk.hoverBg,
                            child: SizedBox(
                              height: 36,
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                child: Row(
                                  children: [
                                    Icon(
                                      item.icon,
                                      size: 17,
                                      color: selected
                                          ? scheme.primary
                                          : dk.ink2,
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Text(
                                        item.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: selected
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          color: selected ? dk.ink : dk.ink2,
                                        ),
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
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Expanded(child: detailWidget),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
