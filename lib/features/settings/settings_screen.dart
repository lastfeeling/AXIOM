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

/// FlClash Tools-inspired minimalist grouped Settings screen:
/// zero duplicate entries (Per-App & Chain Proxy live in Routing / Dashboard),
/// zero cluttered descriptions, shared version constants.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  String _coreShortName(CoreEngineType core) => switch (core) {
        CoreEngineType.singBox => 'sing-box',
        CoreEngineType.xray => 'Xray',
        CoreEngineType.mihomo => 'Mihomo',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final settings = ui.data.settings;
    final isConnected = ui.connectionState == VpnConnectionState.connected;

    void pushPage(Widget page) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => page),
      );
    }

    final isWide = MediaQuery.sizeOf(context).width >= 720;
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
}
