import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/adapter/singbox_adapter.dart';
import '../../core/constants/app_version.dart';
import '../../core/storage/ruleset_manager.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';

// =============================================================================
// FlClash-style Minimalist Grouped List Primitives
// =============================================================================

class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    this.title,
    this.dividerIndent = 52,
    required this.children,
  });

  final String? title;
  final double dividerIndent;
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
                    indent: dividerIndent,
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
  return showAdaptiveModal<T>(
    context: context,
    desktopMaxWidth: 380,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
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

class _SubscreenShell extends StatelessWidget {
  const _SubscreenShell({
    required this.title,
    required this.embedded,
    required this.children,
    this.topPadding = 8,
    this.trailingAction,
  });

  final String title;
  final bool embedded;
  final List<Widget> children;
  final double topPadding;
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context) {
    final list = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            embedded ? 28 : 16,
            embedded ? 20 : topPadding,
            embedded ? 28 : 16,
            36,
          ),
          children: [
            if (embedded) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  ?trailingAction,
                ],
              ),
              const SizedBox(height: 16),
            ],
            ...children,
          ],
        ),
      ),
    );

    if (embedded) return list;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (trailingAction != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: trailingAction!,
            ),
        ],
      ),
      body: list,
    );
  }
}

Future<void> _editIntDialog(
  BuildContext context, {
  required String title,
  required int initial,
  required Future<void> Function(int) onSave,
}) async {
  final ctrl = TextEditingController(text: initial.toString());
  String? errorText;
  int? validated;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '1 - 65535',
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
              validated = p;
              Navigator.pop(ctx, true);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  if (ok == true && validated != null) {
    await onSave(validated!);
  }
}

Future<void> _editStringDialog(
  BuildContext context, {
  required String title,
  required String initial,
  required Future<void> Function(String) onSave,
}) async {
  final ctrl = TextEditingController(text: initial);
  String? errorText;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(errorText: errorText),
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
              final v = ctrl.text.trim();
              if (v.isEmpty) {
                setLocal(() => errorText = '内容不能为空');
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('保存'),
          ),
        ],
      ),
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
  const NetworkSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;

    return _SubscreenShell(
      title: '网络',
      embedded: embedded,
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
                  await notifier.setTakeoverModeAndReconnectIfNeeded(picked);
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
                title: '控制端口',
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
                    for (final s in TunStack.values) (s, s.name.toUpperCase()),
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
                title: '测速地址',
                initial: settings.urlTestUrl,
                onSave: (v) => notifier.updateSettings(
                  settings.copyWith(urlTestUrl: v),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// Sub-Screen 2: Proxy Core (`内核`)
// =============================================================================

class CoreSettingsScreen extends ConsumerWidget {
  const CoreSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  String _logLevelLabel(String level) => switch (level.toLowerCase()) {
        'debug' => '调试',
        'warn' => '警告',
        'error' => '错误',
        _ => '信息',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final statusTag = Platform.isAndroid
        ? (ui.androidLibboxAvailable ? 'v$kSingBoxVersion' : '未就绪')
        : (SingBoxCoreAdapter.resolveDesktopBinary('sing-box') != null
            ? 'v$kSingBoxVersion'
            : '未检测到');

    return _SubscreenShell(
      title: '内核',
      embedded: embedded,
      children: [
        SettingsSection(
          title: '代理内核',
          children: [
            SettingsNavRow(
              icon: Icons.memory_rounded,
              title: 'sing-box',
              trailingValue: statusTag,
              showChevron: false,
            ),
            SettingsNavRow(
              icon: Icons.article_outlined,
              title: '日志等级',
              trailingValue: _logLevelLabel(settings.logLevel),
              onTap: () async {
                final picked = await _showOptionSheet<String>(
                  context,
                  title: '日志等级',
                  current: settings.logLevel,
                  options: const [
                    ('info', '信息'),
                    ('warn', '警告'),
                    ('error', '错误'),
                  ],
                );
                if (picked != null) {
                  await notifier.updateSettings(
                    settings.copyWith(logLevel: picked),
                  );
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// Sub-Screen 3: Backup & Restore (`备份与恢复`)
// =============================================================================

class BackupRestoreScreen extends ConsumerWidget {
  const BackupRestoreScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(appStateProvider.notifier);
    return _SubscreenShell(
      title: '备份与恢复',
      embedded: embedded,
      children: [
        SettingsSection(
          title: '备份文件',
          children: [
            SettingsNavRow(
              icon: Icons.save_alt_rounded,
              title: '导出备份文件',
              trailingValue: 'JSON',
              showChevron: false,
              onTap: () async {
                final ok = await notifier.exportBackupToFile();
                if (ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('备份文件已保存')),
                  );
                }
              },
            ),
            SettingsNavRow(
              icon: Icons.folder_open_rounded,
              title: '从文件恢复',
              trailingValue: 'JSON',
              showChevron: false,
              onTap: () async {
                try {
                  final ok = await notifier.importBackupFromFile();
                  if (ok == true && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('备份恢复成功')),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('恢复失败：$e')),
                    );
                  }
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: '剪贴板',
          children: [
            SettingsNavRow(
              icon: Icons.upload_outlined,
              title: '导出到剪贴板',
              showChevron: false,
              onTap: () {
                final json = notifier.exportBackupJson();
                Clipboard.setData(ClipboardData(text: json));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已复制备份到剪贴板')),
                );
              },
            ),
            SettingsNavRow(
              icon: Icons.download_outlined,
              title: '从剪贴板恢复',
              showChevron: false,
              onTap: () async {
                final clip = await Clipboard.getData(Clipboard.kTextPlain);
                final raw = clip?.text ?? '';
                if (raw.trim().isEmpty) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('剪贴板为空')),
                    );
                  }
                  return;
                }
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
                      SnackBar(content: Text('恢复失败：$e')),
                    );
                  }
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// Sub-Screen 4: Windows Desktop Integration (`桌面`)
// =============================================================================

class DesktopSettingsScreen extends ConsumerWidget {
  const DesktopSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  static const _hotkeyPresets = <({String label, int mods, int vk})>[
    (label: 'Ctrl+Alt+S', mods: kWinModCtrl | kWinModAlt, vk: 0x53),
    (label: 'Ctrl+Shift+A', mods: kWinModCtrl | kWinModShift, vk: 0x41),
    (label: 'Ctrl+Alt+P', mods: kWinModCtrl | kWinModAlt, vk: 0x50),
    (label: 'Ctrl+Alt+A', mods: kWinModCtrl | kWinModAlt, vk: 0x41),
  ];

  static ({int vk, String name})? _resolveWinVk(LogicalKeyboardKey key) {
    final label = key.keyLabel.toUpperCase();
    if (label.length == 1) {
      final code = label.codeUnitAt(0);
      if (code >= 0x41 && code <= 0x5A) {
        return (vk: code, name: label);
      }
      if (code >= 0x30 && code <= 0x39) {
        return (vk: code, name: label);
      }
    }
    final fKeys = <LogicalKeyboardKey, (int, String)>{
      LogicalKeyboardKey.f1: (0x70, 'F1'),
      LogicalKeyboardKey.f2: (0x71, 'F2'),
      LogicalKeyboardKey.f3: (0x72, 'F3'),
      LogicalKeyboardKey.f4: (0x73, 'F4'),
      LogicalKeyboardKey.f5: (0x74, 'F5'),
      LogicalKeyboardKey.f6: (0x75, 'F6'),
      LogicalKeyboardKey.f7: (0x76, 'F7'),
      LogicalKeyboardKey.f8: (0x77, 'F8'),
      LogicalKeyboardKey.f9: (0x78, 'F9'),
      LogicalKeyboardKey.f10: (0x79, 'F10'),
      LogicalKeyboardKey.f11: (0x7A, 'F11'),
      LogicalKeyboardKey.f12: (0x7B, 'F12'),
      LogicalKeyboardKey.space: (0x20, 'Space'),
      LogicalKeyboardKey.backquote: (0xC0, '`'),
    };
    final hit = fKeys[key];
    return hit != null ? (vk: hit.$1, name: hit.$2) : null;
  }

  Future<void> _showHotkeyRecorderModal(
    BuildContext context,
    AppSettings settings,
    AppStateNotifier notifier,
  ) async {
    int draftMods = settings.hotkeyModifiers;
    int draftVk = settings.hotkeyVk;
    String draftLabel = settings.hotkeyLabel;

    await showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 420,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final scheme = Theme.of(ctx).colorScheme;
          return Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent) return KeyEventResult.ignored;
              final resolved = _resolveWinVk(event.logicalKey);
              if (resolved == null) return KeyEventResult.ignored;
              final hw = HardwareKeyboard.instance;
              int mods = 0;
              final parts = <String>[];
              if (hw.isControlPressed) {
                mods |= kWinModCtrl;
                parts.add('Ctrl');
              }
              if (hw.isAltPressed) {
                mods |= kWinModAlt;
                parts.add('Alt');
              }
              if (hw.isShiftPressed) {
                mods |= kWinModShift;
                parts.add('Shift');
              }
              if ((mods & (kWinModCtrl | kWinModAlt)) == 0) {
                return KeyEventResult.ignored;
              }
              parts.add(resolved.name);
              setLocal(() {
                draftMods = mods;
                draftVk = resolved.vk;
                draftLabel = parts.join('+');
              });
              return KeyEventResult.handled;
            },
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '快捷键设置',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 18,
                      ),
                      decoration: BoxDecoration(
                        color: MifanSurfaceLevel.block.colorOf(scheme),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        children: [
                          Text(
                            draftLabel,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '请直接按下 Ctrl / Alt 加任意键录入',
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final p in _hotkeyPresets)
                          ChoiceChip(
                            showCheckmark: false,
                            label: Text(p.label),
                            selected: draftLabel == p.label,
                            onSelected: (_) => setLocal(() {
                              draftMods = p.mods;
                              draftVk = p.vk;
                              draftLabel = p.label;
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            await notifier.updateSettings(
                              settings.copyWith(
                                hotkeyEnabled: true,
                                hotkeyModifiers: draftMods,
                                hotkeyVk: draftVk,
                                hotkeyLabel: draftLabel,
                              ),
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                          child: const Text('保存'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final scheme = Theme.of(context).colorScheme;

    return _SubscreenShell(
      title: '桌面',
      embedded: embedded,
      children: [
        SettingsSection(
          title: '窗口与启动',
          children: [
            SettingsSwitchRow(
              icon: Icons.vertical_align_bottom_rounded,
              title: '最小化到托盘',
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
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: '快捷键',
          children: [
            SettingsSwitchRow(
              icon: Icons.keyboard_command_key_rounded,
              title: '全局快捷键',
              value: settings.hotkeyEnabled,
              onChanged: (v) => notifier.updateSettings(
                settings.copyWith(hotkeyEnabled: v),
              ),
            ),
            if (settings.hotkeyEnabled)
              SettingsNavRow(
                icon: Icons.edit_note_rounded,
                title: '触发按键',
                trailingWidget: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: (ui.windowsHotkeyConflict
                            ? scheme.error
                            : scheme.primary)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    ui.windowsHotkeyConflict
                        ? '冲突 · ${settings.hotkeyLabel}'
                        : settings.hotkeyLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: ui.windowsHotkeyConflict
                          ? scheme.error
                          : scheme.primary,
                    ),
                  ),
                ),
                onTap: () =>
                    _showHotkeyRecorderModal(context, settings, notifier),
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
              trailingValue: ui.windowsIsAdmin ? '管理员' : '提权重启',
              showChevron: !ui.windowsIsAdmin,
              onTap: ui.windowsIsAdmin ? null : notifier.relaunchWindowsAsAdmin,
            ),
            SettingsNavRow(
              icon: Icons.logout_rounded,
              title: '退出应用',
              destructive: true,
              showChevron: false,
              onTap: notifier.exitWindowsAppCleanly,
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// Sub-Screen 5: FlClash-style About (`关于`)
// =============================================================================

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);

    return _SubscreenShell(
      title: '关于',
      embedded: embedded,
      topPadding: 20,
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
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: scheme.onSurface.withValues(alpha: 0.08),
                    width: 0.7,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13.5),
                  child: Image.asset('assets/images/axiom_logo.png'),
                ),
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

// =============================================================================
// 6. Resources (`资源` — Geo / SRS rule-sets & auto-update)
// =============================================================================

class ResourcesSettingsScreen extends ConsumerWidget {
  const ResourcesSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  static String _relativeTime(DateTime? dt) {
    if (dt == null) return '内置';
    final diff = DateTime.now().difference(dt);
    if (diff.isNegative || diff.inMinutes < 2) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    return '${diff.inDays} 天前';
  }

  static String _compactSize(int bytes) {
    if (bytes <= 0) return '0 KB';
    return formatBytes(bytes).replaceAll(' ', '');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final routing = ui.data.routing;
    final status = ui.rulesetStatus;
    final progress = ui.rulesetUpdateProgress;
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final scheme = Theme.of(context).colorScheme;

    Future<void> runUpdate({String? tagPrefix, String label = '全部资源'}) async {
      final res = await notifier.updateRulesetsOnline(tagPrefix: tagPrefix);
      if (!context.mounted) return;
      final msg = res.failed == 0
          ? '$label已更新 (${res.succeeded})'
          : '已更新 ${res.succeeded} 份，${res.failed} 份失败';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }

    final refreshButton = Tooltip(
      message: progress != null
          ? '更新中 ${progress.completed}/${progress.total}'
          : '全部更新',
      child: Material(
        color: MifanSurfaceLevel.card.colorOf(scheme),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: progress != null ? null : () => runUpdate(),
          child: SizedBox(
            width: 38,
            height: 38,
            child: Center(
              child: progress != null
                  ? SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: progress.total > 0
                            ? progress.completed / progress.total
                            : null,
                      ),
                    )
                  : Icon(
                      Icons.sync_rounded,
                      size: 20,
                      color: scheme.onSurface,
                    ),
            ),
          ),
        ),
      ),
    );

    final geoipCount = status?.geoipCount ??
        RulesetManager.allRuleSetTags
            .where((t) => t.startsWith('geoip-'))
            .length;
    final geositeCount = status?.geositeCount ??
        RulesetManager.allRuleSetTags
            .where((t) => t.startsWith('geosite-'))
            .length;

    return _SubscreenShell(
      title: '资源',
      embedded: embedded,
      trailingAction: refreshButton,
      children: [
        SettingsSection(
          dividerIndent: 16,
          children: [
            SettingsSwitchRow(
              title: '自动更新',
              value: settings.autoUpdateRulesets,
              onChanged: (v) => notifier.updateSettings(
                settings.copyWith(autoUpdateRulesets: v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: 'Geo',
          dividerIndent: 16,
          children: [
            _GeoResourceRow(
              title: 'GEOIP',
              subtitle:
                  '${_relativeTime(status?.geoipUpdatedAt)} · $geoipCount 份',
              sizeText: _compactSize(status?.geoipBytes ?? 0),
              enabled: progress == null,
              onTap: () => runUpdate(tagPrefix: 'geoip-', label: 'GEOIP'),
            ),
            _GeoResourceRow(
              title: 'GEOSITE',
              subtitle:
                  '${_relativeTime(status?.geositeUpdatedAt)} · $geositeCount 份',
              sizeText: _compactSize(status?.geositeBytes ?? 0),
              enabled: progress == null,
              onTap: () => runUpdate(tagPrefix: 'geosite-', label: 'GEOSITE'),
            ),
            _GeoResourceRow(
              title: 'CACHE',
              subtitle: status != null && status.cacheDbBytes > 0
                  ? '${_relativeTime(status.cacheDbUpdatedAt)} · cache.db'
                  : 'cache.db',
              sizeText: _compactSize(status?.cacheDbBytes ?? 0),
              enabled: !isConnected && (status?.cacheDbBytes ?? 0) > 0,
              onTap: () async {
                final ok = await notifier.clearRulesetCacheDb();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(ok ? '已清理路由缓存' : '请先断开代理后再清理缓存'),
                  ),
                );
              },
            ),
          ],
        ),
        if (routing.customRemoteRuleSets.isNotEmpty) ...[
          const SizedBox(height: 18),
          SettingsSection(
            title: '远程规则集',
            dividerIndent: 16,
            children: [
              for (final rs in routing.customRemoteRuleSets)
                _GeoResourceRow(
                  title: rs.tag,
                  subtitle: rs.format == 'binary' ? 'SRS' : 'JSON',
                  sizeText: rs.action.displayName,
                  enabled: false,
                  onTap: null,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _GeoResourceRow extends StatelessWidget {
  const _GeoResourceRow({
    required this.title,
    required this.subtitle,
    required this.sizeText,
    required this.enabled,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String sizeText;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: enabled ? onTap : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 62),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                sizeText,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
