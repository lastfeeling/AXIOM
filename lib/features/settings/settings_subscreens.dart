import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/adapter/singbox_adapter.dart';
import '../../core/constants/app_version.dart';
import '../../models/app_settings.dart';

// =============================================================================
// FlClash-style Minimalist Grouped List Primitives
// =============================================================================

class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    this.title,
    required this.children,
  });

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(left: 14, bottom: 7),
            child: Text(
              title!,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        Material(
          color: cardBg,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < children.length; i++) ...[
                children[i],
                if (i < children.length - 1)
                  Divider(
                    height: 0.6,
                    thickness: 0.6,
                    indent: 52,
                    endIndent: 16,
                    color: scheme.onSurface.withValues(alpha: 0.08),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class SettingsNavRow extends StatelessWidget {
  const SettingsNavRow({
    super.key,
    this.icon,
    required this.title,
    this.trailingValue,
    this.trailingWidget,
    this.showChevron = true,
    this.destructive = false,
    this.enabled = true,
    this.onTap,
  });

  final IconData? icon;
  final String title;
  final String? trailingValue;
  final Widget? trailingWidget;
  final bool showChevron;
  final bool destructive;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fgColor = !enabled
        ? scheme.onSurface.withValues(alpha: 0.36)
        : (destructive ? scheme.error : scheme.onSurface);
    final iconColor = !enabled
        ? scheme.onSurfaceVariant.withValues(alpha: 0.36)
        : (destructive ? scheme.error : scheme.onSurfaceVariant);

    return InkWell(
      onTap: enabled ? onTap : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              if (icon != null) ...[
                SizedBox(
                  width: 24,
                  child: Icon(icon, size: 21, color: iconColor),
                ),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: fgColor,
                  ),
                ),
              ),
              if (trailingWidget != null) ...[
                const SizedBox(width: 8),
                trailingWidget!,
              ],
              if (trailingValue != null) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    trailingValue!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              if (showChevron) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final IconData? icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onChanged(!value);
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          child: Row(
            children: [
              if (icon != null) ...[
                SizedBox(
                  width: 24,
                  child: Icon(icon, size: 21, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              Switch(
                value: value,
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  onChanged(v);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingsCheckRow extends StatelessWidget {
  const SettingsCheckRow({
    super.key,
    this.icon,
    required this.title,
    this.trailingValue,
    required this.selected,
    this.enabled = true,
    required this.onTap,
  });

  final IconData? icon;
  final String title;
  final String? trailingValue;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SettingsNavRow(
      icon: icon,
      title: title,
      trailingValue: trailingValue,
      showChevron: false,
      enabled: enabled,
      trailingWidget: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: selected ? 1.0 : 0.0,
        child: Icon(Icons.check_rounded, size: 20, color: scheme.primary),
      ),
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
    );
  }
}

Future<T?> _showOptionSheet<T>(
  BuildContext context, {
  required String title,
  required List<(T, String)> options,
  required T current,
}) {
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 12),
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SettingsSection(
                children: [
                  for (final (val, label) in options)
                    SettingsCheckRow(
                      title: label,
                      selected: val == current,
                      onTap: () => Navigator.pop(ctx, val),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(
                    '取消',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _editIntDialog(
  BuildContext context, {
  required String title,
  required int initial,
  required Future<void> Function(int) onSave,
}) async {
  final ctrl = TextEditingController(text: initial.toString());
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        keyboardType: TextInputType.number,
        autofocus: true,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('保存'),
        ),
      ],
    ),
  );
  final parsed = int.tryParse(ctrl.text.trim());
  if (ok == true && parsed != null && parsed > 0 && parsed <= 65535) {
    await onSave(parsed);
  }
}

Future<void> _editStringDialog(
  BuildContext context, {
  required String title,
  required String initial,
  required Future<void> Function(String) onSave,
}) async {
  final ctrl = TextEditingController(text: initial);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(controller: ctrl, autofocus: true),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('保存'),
        ),
      ],
    ),
  );
  if (ok == true && ctrl.text.trim().isNotEmpty) {
    await onSave(ctrl.text.trim());
  }
}

// =============================================================================
// Sub-Screen 1: Network & Ports (`网络`)
// =============================================================================

class NetworkSettingsScreen extends ConsumerWidget {
  const NetworkSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;

    return Scaffold(
      appBar: AppBar(title: const Text('网络')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              SettingsSection(
                title: '代理与端口',
                children: [
                  SettingsNavRow(
                    icon: Icons.swap_horiz_rounded,
                    title: '流量接管',
                    trailingValue: settings.takeoverMode.shortLabel,
                    onTap: () async {
                      final picked = await _showOptionSheet<InboundTakeoverMode>(
                        context,
                        title: '流量接管',
                        current: settings.takeoverMode,
                        options: [
                          for (final m in InboundTakeoverMode.values)
                            (m, m.shortLabel),
                        ],
                      );
                      if (picked != null) {
                        await notifier
                            .setTakeoverModeAndReconnectIfNeeded(picked);
                      }
                    },
                  ),
                  SettingsNavRow(
                    icon: Icons.numbers_rounded,
                    title: '混合端口',
                    trailingValue: '${settings.mixedPort}',
                    onTap: () => _editIntDialog(
                      context,
                      title: '混合端口',
                      initial: settings.mixedPort,
                      onSave: (v) => notifier.updateSettings(
                        settings.copyWith(mixedPort: v),
                      ),
                    ),
                  ),
                  SettingsNavRow(
                    icon: Icons.api_rounded,
                    title: '控制端口',
                    trailingValue: '${settings.clashApiPort}',
                    onTap: () => _editIntDialog(
                      context,
                      title: 'Clash API 端口',
                      initial: settings.clashApiPort,
                      onSave: (v) => notifier.updateSettings(
                        settings.copyWith(clashApiPort: v),
                      ),
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.wifi_tethering_rounded,
                    title: '允许局域网',
                    value: settings.allowLan,
                    onChanged: (v) => notifier.updateSettings(
                      settings.copyWith(allowLan: v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: 'TUN',
                children: [
                  SettingsNavRow(
                    icon: Icons.layers_outlined,
                    title: '协议栈',
                    trailingValue: settings.tunStack.name.toUpperCase(),
                    onTap: () async {
                      final picked = await _showOptionSheet<TunStack>(
                        context,
                        title: 'TUN 协议栈',
                        current: settings.tunStack,
                        options: [
                          for (final s in TunStack.values)
                            (s, s.name.toUpperCase()),
                        ],
                      );
                      if (picked != null) {
                        await notifier.updateSettings(
                          settings.copyWith(tunStack: picked),
                        );
                      }
                    },
                  ),
                  SettingsSwitchRow(
                    icon: Icons.alt_route_rounded,
                    title: '严格路由',
                    value: settings.strictRoute,
                    onChanged: (v) => notifier.updateSettings(
                      settings.copyWith(strictRoute: v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: '延迟测试',
                children: [
                  SettingsNavRow(
                    icon: Icons.speed_rounded,
                    title: '测速地址',
                    trailingValue: settings.urlTestUrl
                        .replaceFirst(RegExp(r'^https?://'), ''),
                    onTap: () => _editStringDialog(
                      context,
                      title: '测速 URL',
                      initial: settings.urlTestUrl,
                      onSave: (v) => notifier.updateSettings(
                        settings.copyWith(urlTestUrl: v),
                      ),
                    ),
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

// =============================================================================
// Sub-Screen 2: Proxy Core (`内核`)
// =============================================================================

class CoreSettingsScreen extends ConsumerWidget {
  const CoreSettingsScreen({super.key});

  String _coreShortName(CoreEngineType core) => switch (core) {
        CoreEngineType.singBox => 'sing-box',
        CoreEngineType.xray => 'Xray-core',
        CoreEngineType.mihomo => 'Mihomo',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;

    return Scaffold(
      appBar: AppBar(title: const Text('内核')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              SettingsSection(
                title: '代理内核',
                children: [
                  for (final core in CoreEngineType.values)
                    Builder(
                      builder: (context) {
                        final canUse = core == CoreEngineType.singBox ||
                            (Platform.isWindows &&
                                SingBoxCoreAdapter.resolveDesktopBinary(
                                      core == CoreEngineType.mihomo
                                          ? 'mihomo'
                                          : 'xray',
                                    ) !=
                                    null);
                        final tag = core == CoreEngineType.singBox &&
                                Platform.isAndroid
                            ? (ui.androidLibboxAvailable
                                ? 'v$kSingBoxVersion'
                                : '未就绪')
                            : (canUse ? null : '未安装');
                        return SettingsCheckRow(
                          icon: Icons.memory_rounded,
                          title: _coreShortName(core),
                          trailingValue: tag,
                          selected: settings.activeCore == core,
                          enabled: canUse,
                          onTap: () => notifier.updateSettings(
                            settings.copyWith(activeCore: core),
                          ),
                        );
                      },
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

// =============================================================================
// Sub-Screen 3: Backup & Restore (`备份与恢复`)
// =============================================================================

class BackupRestoreScreen extends ConsumerWidget {
  const BackupRestoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(appStateProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const Text('备份与恢复')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              SettingsSection(
                title: '剪贴板',
                children: [
                  SettingsNavRow(
                    icon: Icons.upload_outlined,
                    title: '导出配置备份',
                    trailingValue: 'JSON',
                    showChevron: false,
                    onTap: () {
                      final json = notifier.exportBackupJson();
                      Clipboard.setData(ClipboardData(text: json));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制配置备份到剪贴板')),
                      );
                    },
                  ),
                  SettingsNavRow(
                    icon: Icons.download_outlined,
                    title: '从剪贴板恢复',
                    showChevron: false,
                    onTap: () async {
                      final clip =
                          await Clipboard.getData(Clipboard.kTextPlain);
                      final raw = clip?.text ?? '';
                      if (raw.trim().isEmpty) return;
                      try {
                        await notifier.importBackupJson(raw);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('备份恢复成功')),
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('恢复失败: $e')),
                          );
                        }
                      }
                    },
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

// =============================================================================
// Sub-Screen 4: Windows Desktop Integration (`桌面`)
// =============================================================================

class DesktopSettingsScreen extends ConsumerWidget {
  const DesktopSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;

    return Scaffold(
      appBar: AppBar(title: const Text('桌面')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              SettingsSection(
                title: '窗口与启动',
                children: [
                  SettingsSwitchRow(
                    icon: Icons.vertical_align_bottom_rounded,
                    title: '关闭时最小化到托盘',
                    value: settings.closeToTray,
                    onChanged: (v) => notifier.updateSettings(
                      settings.copyWith(closeToTray: v),
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.power_settings_new_rounded,
                    title: '开机自动启动',
                    value: ui.windowsAutoStart,
                    onChanged: notifier.setWindowsAutoStart,
                  ),
                  const SettingsNavRow(
                    icon: Icons.keyboard_command_key_rounded,
                    title: '全局快捷键',
                    trailingValue: 'Ctrl+Alt+A',
                    showChevron: false,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: '权限与进程',
                children: [
                  SettingsNavRow(
                    icon: Icons.admin_panel_settings_outlined,
                    title: '运行权限',
                    trailingValue: ui.windowsIsAdmin ? '管理员' : '以管理员重启',
                    showChevron: !ui.windowsIsAdmin,
                    onTap: ui.windowsIsAdmin
                        ? null
                        : notifier.relaunchWindowsAsAdmin,
                  ),
                  SettingsNavRow(
                    icon: Icons.logout_rounded,
                    title: '退出 AXIOM',
                    destructive: true,
                    showChevron: false,
                    onTap: notifier.exitWindowsAppCleanly,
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

// =============================================================================
// Sub-Screen 5: FlClash-style About (`关于`)
// =============================================================================

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);

    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
            children: [
              Column(
                children: [
                  Container(
                    width: 92,
                    height: 92,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.asset('assets/images/axiom_logo.png'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'AXIOM',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.6,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      _AboutPill(
                        label: 'v$kAxiomVersion',
                        bg: scheme.primary,
                        fg: scheme.onPrimary,
                      ),
                      _AboutPill(
                        label: 'sing-box $kSingBoxVersion',
                        bg: blockBg,
                        fg: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 28),
              const SettingsSection(
                children: [
                  SettingsNavRow(
                    icon: Icons.memory_rounded,
                    title: '核心引擎',
                    trailingValue: 'sing-box (libbox)',
                    showChevron: false,
                  ),
                  SettingsNavRow(
                    icon: Icons.layers_outlined,
                    title: '配置兼容',
                    trailingValue: 'Clash · sing-box · URI',
                    showChevron: false,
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

class _AboutPill extends StatelessWidget {
  const _AboutPill({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
