import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/adapter/singbox_adapter.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/telemetry.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';
import '../connections_logs/connections_logs_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final liquidGlass = settings.liquidGlassEnabled;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
            children: [
              // 0. AXIOM Brand Identity Card
              LiquidGlassCard(
                liquidGlass: liquidGlass,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.asset(
                        'assets/images/axiom_logo.png',
                        width: 48,
                        height: 48,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'AXIOM',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Universal Multi-Core Proxy Engine · v1.0.13',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 1. Liquid Glass & Theme Appearance
              LiquidGlassCard(
                liquidGlass: liquidGlass,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '界面视觉与外观',
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: Icon(
                        Icons.blur_on_rounded,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text(
                        '液态玻璃界面 (Liquid Glass)',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        '开启磨砂折射背景与水滴液态底栏；关闭后切换为省电纯色现代界面',
                      ),
                      value: settings.liquidGlassEnabled,
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        notifier.setLiquidGlassEnabled(v);
                      },
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ThemePreference>(
                        segments: const [
                          ButtonSegment(
                            value: ThemePreference.system,
                            label: Text('跟随系统'),
                          ),
                          ButtonSegment(
                            value: ThemePreference.light,
                            label: Text('浅色'),
                          ),
                          ButtonSegment(
                            value: ThemePreference.dark,
                            label: Text('深色'),
                          ),
                        ],
                        selected: {settings.themePreference},
                        onSelectionChanged: (s) => notifier.updateSettings(
                          settings.copyWith(themePreference: s.first),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 1.5 Subscription Update Privacy & Auto-Update Defaults
              LiquidGlassCard(
                liquidGlass: liquidGlass,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '订阅更新与防 IP 泄露',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '仅在连接时更新订阅（防 IP 地址泄露）',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        '开启后未连接代理时禁止更新，已连接时强制经本地代理隧道拉取，防止暴露真实 IP',
                      ),
                      value: settings.updateSubOnlyWhenConnected,
                      onChanged: (v) => notifier.updateSettings(
                        settings.copyWith(updateSubOnlyWhenConnected: v),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '启用订阅自动更新（全局默认）',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        '定时检查并更新到期订阅；各分组可在「订阅 -> 编辑分组」中单独开关和设置时间',
                      ),
                      value: settings.autoUpdateSubscriptions,
                      onChanged: (v) => notifier.updateSettings(
                        settings.copyWith(autoUpdateSubscriptions: v),
                      ),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('默认自动更新间隔'),
                      subtitle: Text(
                        '每 ${settings.autoUpdateIntervalHours} 小时（点击可输入自定义小时数）',
                      ),
                      trailing: const Icon(Icons.edit_outlined, size: 18),
                      onTap: () => _editInt(
                        context,
                        title: '默认自动更新间隔 (1~720 小时)',
                        initial: settings.autoUpdateIntervalHours,
                        onSave: (v) => notifier.updateSettings(
                          settings.copyWith(
                            autoUpdateIntervalHours: v.clamp(1, 720),
                          ),
                        ),
                      ),
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final h in const [1, 6, 12, 24, 72, 168])
                          ChoiceChip(
                            label: Text(
                              h >= 24 && h % 24 == 0
                                  ? '${h ~/ 24} 天'
                                  : '$h 小时',
                            ),
                            selected: settings.autoUpdateIntervalHours == h,
                            onSelected: (_) => notifier.updateSettings(
                              settings.copyWith(autoUpdateIntervalHours: h),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 2. Live Connections & Core Logs Monitor (moved cleanly into Settings)
              LiquidGlassCard(
                liquidGlass: liquidGlass,
                child: ListTile(
                  leading: Icon(
                    Icons.insights_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: const Text(
                    '实时监控与内核日志',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: ui.connectionState == VpnConnectionState.connected
                      ? RepaintBoundary(
                          child: Consumer(
                            builder: (context, ref, _) {
                              final traffic = ref.watch(liveTrafficProvider);
                              return Text(
                                '隧道运行中 · ↑ ${formatSpeed(traffic.upBytesPerSec)}  ↓ ${formatSpeed(traffic.downBytesPerSec)}',
                              );
                            },
                          ),
                        )
                      : const Text('查看活跃连接、分流链路、sing-box 运行日志与编译配置'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ConnectionsLogsScreen(),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // 2.5 Windows Desktop System Integration (Tray, UAC TUN, Boot Auto-Start, Hotkey)
              if (Platform.isWindows) ...[
                LiquidGlassCard(
                  liquidGlass: liquidGlass,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Windows 桌面与系统集成',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: (ui.windowsIsAdmin
                                      ? const Color(0xFF10B981)
                                      : Theme.of(context).colorScheme.primary)
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              ui.windowsIsAdmin ? '管理员权限 (TUN 就绪)' : '标准用户权限',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: ui.windowsIsAdmin
                                    ? const Color(0xFF10B981)
                                    : Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('关闭主窗口时最小化到系统托盘'),
                        subtitle: const Text('后台保持代理运行，可通过右下角托盘图标唤醒或右键切换'),
                        value: settings.closeToTray,
                        onChanged: (v) => notifier.updateSettings(
                          settings.copyWith(closeToTray: v),
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('开机自动启动 AXIOM'),
                        subtitle: const Text('写入当前用户启动项，无需后台系统服务'),
                        value: ui.windowsAutoStart,
                        onChanged: notifier.setWindowsAutoStart,
                      ),
                      const ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.keyboard_command_key_rounded),
                        title: Text('全局快捷键'),
                        subtitle: Text('按 Ctrl + Alt + A 可在任意窗口一键连接 / 断开代理'),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          if (!ui.windowsIsAdmin)
                            FilledButton.tonalIcon(
                              onPressed: notifier.relaunchWindowsAsAdmin,
                              icon: const Icon(
                                Icons.admin_panel_settings_outlined,
                                size: 18,
                              ),
                              label: const Text('以管理员身份重启 (用于 TUN 模式)'),
                            ),
                          OutlinedButton.icon(
                            onPressed: notifier.exitWindowsAppCleanly,
                            icon: Icon(
                              Icons.power_settings_new_rounded,
                              size: 18,
                              color: Theme.of(context).colorScheme.error,
                            ),
                            label: Text(
                              '断开并彻底退出 AXIOM',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // 3. Multi-Core Engine Selection
              LiquidGlassCard(
                liquidGlass: liquidGlass,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '代理内核引擎（抽象多内核架构）',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        if (Platform.isAndroid)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              ui.androidLibboxAvailable
                                  ? 'libbox v1.14.6'
                                  : '缺少 libbox.aar',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    RadioGroup<CoreEngineType>(
                      groupValue: settings.activeCore,
                      onChanged: (v) {
                        if (v != null) {
                          notifier.updateSettings(
                            settings.copyWith(activeCore: v),
                          );
                        }
                      },
                      child: Column(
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
                                return RadioListTile<CoreEngineType>(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(core.displayName),
                                  subtitle: (!Platform.isAndroid &&
                                          core != CoreEngineType.singBox &&
                                          !canUse)
                                      ? Text(
                                          '将 ${core == CoreEngineType.mihomo ? 'mihomo.exe' : 'xray.exe'} 放入程序目录 cores/ 文件夹后即可启用',
                                          style: const TextStyle(fontSize: 11.5),
                                        )
                                      : null,
                                  value: core,
                                  enabled: canUse,
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 4. Network, Ports & TUN
              LiquidGlassCard(
                liquidGlass: liquidGlass,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '入站端口与 TUN 隧道',
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<InboundTakeoverMode>(
                      key: ValueKey(settings.takeoverMode),
                      initialValue: settings.takeoverMode,
                      decoration: const InputDecoration(labelText: '流量接管方式'),
                      items: [
                        for (final m in InboundTakeoverMode.values)
                          DropdownMenuItem(
                            value: m,
                            child: Text(
                              Platform.isWindows &&
                                      m == InboundTakeoverMode.tun &&
                                      !ui.windowsIsAdmin
                                  ? '${m.displayName} (切换将请求管理员权限)'
                                  : m.displayName,
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          notifier.setTakeoverModeAndReconnectIfNeeded(v);
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('混合代理端口'),
                            subtitle: Text('${settings.mixedPort}'),
                            onTap: () => _editInt(
                              context,
                              title: '混合代理端口',
                              initial: settings.mixedPort,
                              onSave: (v) => notifier.updateSettings(
                                settings.copyWith(mixedPort: v),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Clash 控制端口'),
                            subtitle: Text('${settings.clashApiPort}'),
                            onTap: () => _editInt(
                              context,
                              title: 'Clash API 端口',
                              initial: settings.clashApiPort,
                              onSave: (v) => notifier.updateSettings(
                                settings.copyWith(clashApiPort: v),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('允许局域网设备连接 (Allow LAN)'),
                      value: settings.allowLan,
                      onChanged: (v) => notifier.updateSettings(
                        settings.copyWith(allowLan: v),
                      ),
                    ),
                    DropdownButtonFormField<TunStack>(
                      initialValue: settings.tunStack,
                      decoration: const InputDecoration(labelText: 'TUN 协议栈'),
                      items: [
                        for (final s in TunStack.values)
                          DropdownMenuItem(
                            value: s,
                            child: Text(s.name.toUpperCase()),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          notifier.updateSettings(
                            settings.copyWith(tunStack: v),
                          );
                        }
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('严格路由 (Strict Route)'),
                      value: settings.strictRoute,
                      onChanged: (v) => notifier.updateSettings(
                        settings.copyWith(strictRoute: v),
                      ),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('真连接测速 URL'),
                      subtitle: Text(settings.urlTestUrl),
                      trailing: const Icon(Icons.edit_outlined, size: 19),
                      onTap: () => _editString(
                        context,
                        title: 'HTTP 204 测速地址',
                        initial: settings.urlTestUrl,
                        onSave: (v) => notifier.updateSettings(
                          settings.copyWith(urlTestUrl: v),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 5. Backup & Restore
              LiquidGlassCard(
                liquidGlass: liquidGlass,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.backup_outlined),
                      title: const Text('导出全部配置备份 (JSON)'),
                      subtitle: const Text('复制所有分组、节点、链式代理与分流规则到剪贴板'),
                      onTap: () {
                        final json = notifier.exportBackupJson();
                        Clipboard.setData(ClipboardData(text: json));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已将完整备份复制到剪贴板')),
                        );
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.restore_rounded),
                      title: const Text('从剪贴板恢复 JSON 备份'),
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
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editInt(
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

  Future<void> _editString(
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
}
