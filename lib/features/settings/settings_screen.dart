import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/constants/app_version.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/telemetry.dart';
import '../../ui/desktop_chrome.dart';
import '../../ui/icons/service_brand_icons.dart';
import '../connections_logs/connections_logs_screen.dart';
import '../theme/theme_screen.dart';
import 'settings_subscreens.dart';
import 'tailscale_settings_screen.dart';

enum _SettingsPane {
  theme,
  network,
  tailscale,
  core,
  resources,
  desktop,
  backup,
  about,
}

/// FlClash Tools-inspired minimalist grouped Settings screen:
/// - Mobile (`width < 720`): clean grouped rows pushing sub-screens.
/// - Desktop (`width >= 720`): native Windows 11 Master-Detail split view
///   so switching between Appearance / Network / Core / Desktop / Backup / About
///   stays inline without hiding the main desktop sidebar.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  _SettingsPane _selectedPane = _SettingsPane.theme;

  Future<void> _pickLanguage(BuildContext context, AppSettings settings) async {
    final notifier = ref.read(appStateProvider.notifier);
    final chosen = await showSettingsOptionSheet<AppLanguage>(
      context,
      title: tr('Language'),
      current: settings.language,
      options: [
        (AppLanguage.en, 'English'),
        (AppLanguage.zh, AppLanguage.zh.nativeLabel),
      ],
    );
    if (chosen != null && chosen != settings.language) {
      await notifier.updateSettings(settings.copyWith(language: chosen));
    }
  }

  Future<void> _checkUpdatesNow(BuildContext context) async {
    final res = await ref
        .read(appStateProvider.notifier)
        .checkForAppUpdate(manual: true);
    if (!context.mounted) return;
    if (res.statusMessage != null && res.statusMessage!.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.statusMessage!)),
      );
    }
  }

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
      appBar: AppBar(title: Text(tr('Settings'))),
      body: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isWide ? 960 : 760),
          child: ListView(
            padding: EdgeInsets.fromLTRB(hPad, 8, hPad, isWide ? 28 : 112),
            children: [
              // 1. Monitoring (desktop already exposes Monitor directly in the left sidebar)
              if (!isWide) ...[
                SettingsSection(
                  children: [
                    SettingsNavRow(
                      icon: Icons.insights_rounded,
                      title: tr('Monitor'),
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

              // 2. Settings & Appearance
              SettingsSection(
                title: tr('Settings'),
                children: [
                  SettingsNavRow(
                    icon: Icons.palette_outlined,
                    title: tr('Appearance'),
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
                    icon: Icons.language_rounded,
                    title: tr('Language'),
                    trailingValue: settings.language.nativeLabel,
                    onTap: () => _pickLanguage(context, settings),
                  ),
                  SettingsNavRow(
                    icon: Icons.lan_outlined,
                    title: tr('Network & Inbound'),
                    trailingValue:
                        '${settings.takeoverMode.shortLabel} · ${settings.mixedPort}',
                    onTap: () => pushPage(const NetworkSettingsScreen()),
                  ),
                  SettingsNavRow(
                    leading: ServiceBrandIcon.tailscale(size: 24),
                    title: 'Tailscale',
                    trailingValue: TailscaleSettingsScreen.statusLabel(ui),
                    onTap: () => pushPage(const TailscaleSettingsScreen()),
                  ),
                  SettingsNavRow(
                    icon: Icons.memory_rounded,
                    title: tr('Core & Rules'),
                    trailingValue: 'sing-box',
                    onTap: () => pushPage(const CoreSettingsScreen()),
                  ),
                  SettingsNavRow(
                    icon: Icons.folder_zip_outlined,
                    title: tr('Resources'),
                    trailingValue: (ui.rulesetStatus != null &&
                            ui.rulesetStatus!.totalBytes > 0)
                        ? formatBytes(ui.rulesetStatus!.totalBytes)
                            .replaceAll(' ', '')
                        : trArgs('{count} sets', {
                            'count': ui.rulesetStatus?.installedCount ?? 0,
                          }),
                    onTap: () => pushPage(const ResourcesSettingsScreen()),
                  ),
                  if (Platform.isWindows)
                    SettingsNavRow(
                      icon: Icons.desktop_windows_outlined,
                      title: tr('Desktop'),
                      trailingValue: ui.windowsIsAdmin ? tr('Admin') : null,
                      onTap: () => pushPage(const DesktopSettingsScreen()),
                    ),
                  SettingsNavRow(
                    icon: Icons.backup_outlined,
                    title: tr('Backup & Restore'),
                    onTap: () => pushPage(const BackupRestoreScreen()),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // 3. Other
              SettingsSection(
                title: tr('Other'),
                children: [
                  if (Platform.isAndroid || Platform.isWindows)
                    SettingsSwitchRow(
                      icon: Icons.system_update_outlined,
                      title: tr('Auto Update'),
                      value: settings.autoCheckUpdates,
                      onChanged: (v) => ref
                          .read(appStateProvider.notifier)
                          .setAutoCheckUpdates(v),
                    ),
                  if (Platform.isAndroid || Platform.isWindows)
                    SettingsNavRow(
                      icon: Icons.update_rounded,
                      title: tr('Check Updates'),
                      trailingValue: ui.availableUpdate != null
                          ? 'v${ui.availableUpdate!.version}'
                          : 'v$kAxiomVersion',
                      trailingWidget: ui.isCheckingUpdate
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : null,
                      onTap: ui.isCheckingUpdate
                          ? null
                          : () => _checkUpdatesNow(context),
                    ),
                  SettingsNavRow(
                    icon: Icons.info_outline_rounded,
                    title: tr('About'),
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
        title: tr('Appearance'),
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
        title: tr('Network & Inbound'),
        trailing: null,
      ),
      (
        pane: _SettingsPane.tailscale,
        icon: Icons.hub_outlined,
        title: 'Tailscale',
        trailing: settings.tailscale.enabled
            ? Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: (ui.tailscaleAuthUrl != null &&
                          ui.tailscaleAuthUrl!.isNotEmpty)
                      ? scheme.tertiary
                      : const Color(0xFF10B981),
                  shape: BoxShape.circle,
                ),
              )
            : null,
      ),
      (
        pane: _SettingsPane.core,
        icon: Icons.memory_rounded,
        title: tr('Core & Rules'),
        trailing: null,
      ),
      (
        pane: _SettingsPane.resources,
        icon: Icons.folder_zip_outlined,
        title: tr('Resources'),
        trailing: null,
      ),
      if (Platform.isWindows)
        (
          pane: _SettingsPane.desktop,
          icon: Icons.desktop_windows_outlined,
          title: tr('Desktop'),
          trailing: null,
        ),
      (
        pane: _SettingsPane.backup,
        icon: Icons.backup_outlined,
        title: tr('Backup & Restore'),
        trailing: null,
      ),
      (
        pane: _SettingsPane.about,
        icon: Icons.info_outline_rounded,
        title: tr('About'),
        trailing: null,
      ),
    ];

    final activePane = items.any((i) => i.pane == _selectedPane)
        ? _selectedPane
        : _SettingsPane.theme;

    final detailWidget = KeyedSubtree(
      key: ValueKey((activePane, settings.language)),
      child: switch (activePane) {
        _SettingsPane.theme => const ThemeScreen(embedded: true),
        _SettingsPane.network => const NetworkSettingsScreen(embedded: true),
        _SettingsPane.tailscale =>
          const TailscaleSettingsScreen(embedded: true),
        _SettingsPane.core => const CoreSettingsScreen(embedded: true),
        _SettingsPane.resources =>
          const ResourcesSettingsScreen(embedded: true),
        _SettingsPane.desktop => const DesktopSettingsScreen(embedded: true),
        _SettingsPane.backup => const BackupRestoreScreen(embedded: true),
        _SettingsPane.about => const AboutScreen(embedded: true),
      },
    );

    final dk = AxiomDesktopColors.of(context);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DesktopSheetTopBar(
            title: tr('Settings'),
            trailing: [
              DesktopActionButton(
                label: settings.language.nativeLabel,
                icon: Icons.language_rounded,
                onTap: () => _pickLanguage(context, settings),
              ),
            ],
          ),
          Expanded(
            child: Row(
              children: [
                Container(
                  width: 208,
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
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 145),
                        curve: Curves.easeOutCubic,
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
                Expanded(
                  child: MediaQuery.maybeDisableAnimationsOf(context) == true
                      ? detailWidget
                      : AnimatedSwitcher(
                          duration: const Duration(milliseconds: 170),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, anim) {
                            return FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, 0.014),
                                  end: Offset.zero,
                                ).animate(anim),
                                child: child,
                              ),
                            );
                          },
                          child: detailWidget,
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
