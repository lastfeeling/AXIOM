import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/adapter/singbox_adapter.dart';
import '../../core/adapter/windows_desktop_bridge.dart';
import '../../core/clash_api/smart_auto_stop.dart';
import '../../core/constants/app_version.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/storage/ruleset_manager.dart';
import '../../core/storage/webdav_sync_service.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/compact_search_field.dart';
import 'mcp_settings_screen.dart';
import 'network_diagnostics_screen.dart';
import 'ruleset_inspector_screen.dart';
import 'smart_auto_stop_screen.dart';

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
    this.leading,
    required this.title,
    this.trailingValue,
    this.trailingWidget,
    this.showChevron = true,
    this.destructive = false,
    this.enabled = true,
    this.onTap,
  });

  final IconData? icon;
  final Widget? leading;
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
              if (leading != null) ...[
                SizedBox(width: 24, child: Center(child: leading!)),
                const SizedBox(width: 14),
              ] else if (icon != null) ...[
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
    this.leading,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final IconData? icon;
  final Widget? leading;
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
              if (leading != null) ...[
                SizedBox(width: 24, child: Center(child: leading!)),
                const SizedBox(width: 14),
              ] else if (icon != null) ...[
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

Future<T?> showSettingsOptionSheet<T>(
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
                    tr('Cancel'),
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

class SettingsSubscreenShell extends StatelessWidget {
  const SettingsSubscreenShell({
    super.key,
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

typedef _SubscreenShell = SettingsSubscreenShell;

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
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () {
              final p = int.tryParse(ctrl.text.trim());
              if (p == null || p < 1 || p > 65535) {
                setLocal(
                  () => errorText = tr('Enter a valid port (1-65535)'),
                );
                return;
              }
              validated = p;
              Navigator.pop(ctx, true);
            },
            child: Text(tr('Save')),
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
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.isEmpty) {
                setLocal(() => errorText = tr('Value cannot be empty'));
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: Text(tr('Save')),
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
// Sub-Screen 1: Network & Inbound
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
      title: tr('Network & Inbound'),
      embedded: embedded,
      children: [
        SettingsSection(
          title: tr('Proxy & Ports'),
          children: [
            SettingsNavRow(
              icon: Icons.swap_horiz_rounded,
              title: tr('Traffic Takeover'),
              trailingValue: settings.takeoverMode.shortLabel,
              onTap: () async {
                final picked =
                    await showSettingsOptionSheet<InboundTakeoverMode>(
                  context,
                  title: tr('Traffic Takeover'),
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
              title: tr('Mixed Port'),
              trailingValue: '${settings.mixedPort}',
              onTap: () => _editIntDialog(
                context,
                title: tr('Mixed Port'),
                initial: settings.mixedPort,
                onSave: (v) => notifier.updateSettings(
                  settings.copyWith(mixedPort: v),
                ),
              ),
            ),
            SettingsNavRow(
              icon: Icons.api_rounded,
              title: tr('Control Port'),
              trailingValue: '${settings.clashApiPort}',
              onTap: () => _editIntDialog(
                context,
                title: tr('Control Port'),
                initial: settings.clashApiPort,
                onSave: (v) => notifier.updateSettings(
                  settings.copyWith(clashApiPort: v),
                ),
              ),
            ),
            SettingsSwitchRow(
              icon: Icons.wifi_tethering_rounded,
              title: tr('Allow LAN'),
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
              title: tr('Stack'),
              trailingValue: settings.tunStack.name.toUpperCase(),
              onTap: () async {
                final picked = await showSettingsOptionSheet<TunStack>(
                  context,
                  title: tr('TUN Stack'),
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
              title: tr('Strict Route'),
              value: settings.strictRoute,
              onChanged: (v) => notifier.updateSettings(
                settings.copyWith(strictRoute: v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: tr('Latency Test'),
          children: [
            SettingsNavRow(
              icon: Icons.speed_rounded,
              title: tr('Latency Test URL'),
              trailingValue: settings.urlTestUrl
                  .replaceFirst(RegExp(r'^https?://'), ''),
              onTap: () => _editStringDialog(
                context,
                title: tr('Latency Test URL'),
                initial: settings.urlTestUrl,
                onSave: (v) => notifier.updateSettings(
                  settings.copyWith(urlTestUrl: v),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: tr('Automation & Diagnostics'),
          children: [
            SettingsNavRow(
              icon: Icons.wifi_protected_setup_rounded,
              title: tr('Smart Auto-Stop'),
              trailingValue: SmartAutoStopScreen.statusLabel(settings),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SmartAutoStopScreen(
                    onQuickDetectNetwork: () async {
                      final snap = await PhysicalNetworkProber.probe();
                      return <String>[
                        if (snap.suggestedGatewayRule != null)
                          snap.suggestedGatewayRule!,
                        if (snap.suggestedSubnetRule != null)
                          snap.suggestedSubnetRule!,
                      ];
                    },
                  ),
                ),
              ),
            ),
            SettingsNavRow(
              icon: Icons.troubleshoot_rounded,
              title: tr('Diagnostics'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const NetworkDiagnosticsScreen(),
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
// Sub-Screen 2: Core & Rules
// =============================================================================

class CoreSettingsScreen extends ConsumerWidget {
  const CoreSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  String _logLevelLabel(String level) => switch (level.toLowerCase()) {
        'debug' => tr('Debug'),
        'warn' => tr('Warn'),
        'error' => tr('Error'),
        _ => tr('Info'),
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final statusTag = Platform.isAndroid
        ? (ui.androidLibboxAvailable ? 'v$kSingBoxVersion' : tr('Not Ready'))
        : (SingBoxCoreAdapter.resolveDesktopBinary('sing-box') != null
            ? 'v$kSingBoxVersion'
            : tr('Not Found'));

    return _SubscreenShell(
      title: tr('Core & Rules'),
      embedded: embedded,
      children: [
        SettingsSection(
          title: tr('Proxy Core'),
          children: [
            SettingsNavRow(
              icon: Icons.memory_rounded,
              title: 'sing-box',
              trailingValue: statusTag,
              showChevron: false,
            ),
            SettingsNavRow(
              icon: Icons.article_outlined,
              title: tr('Log Level'),
              trailingValue: _logLevelLabel(settings.logLevel),
              onTap: () async {
                final picked = await showSettingsOptionSheet<String>(
                  context,
                  title: tr('Log Level'),
                  current: settings.logLevel,
                  options: [
                    ('info', tr('Info')),
                    ('warn', tr('Warn')),
                    ('error', tr('Error')),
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
// Sub-Screen 3: Backup & Restore
// =============================================================================

class BackupRestoreScreen extends ConsumerWidget {
  const BackupRestoreScreen({super.key, this.embedded = false});

  final bool embedded;

  static String _webDavStatusLabel(AppSettings s) {
    if (!s.hasWebDavConfigured) return tr('Not Set');
    final uri = Uri.tryParse(s.webdavUrl.trim());
    return uri?.host.isNotEmpty == true ? uri!.host : tr('Configured');
  }

  static String? _lastSyncLabel(DateTime? dt) {
    if (dt == null) return null;
    final diff = DateTime.now().difference(dt);
    if (diff.isNegative || diff.inMinutes < 1) return tr('Just now');
    if (diff.inHours < 1) return trArgs('{n}m ago', {'n': diff.inMinutes});
    if (diff.inDays < 1) return trArgs('{n}h ago', {'n': diff.inHours});
    return trArgs('{n}d ago', {'n': diff.inDays});
  }

  Future<void> _showWebDavConfigModal(
    BuildContext context,
    AppSettings settings,
    AppStateNotifier notifier,
  ) async {
    final urlCtrl = TextEditingController(text: settings.webdavUrl);
    final userCtrl = TextEditingController(text: settings.webdavUsername);
    final passCtrl = TextEditingController(text: settings.webdavPassword);
    final pathCtrl = TextEditingController(text: settings.webdavRemotePath);
    bool obscure = true;
    bool testing = false;
    String? testStatus;
    bool testOk = false;

    await showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 460,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final scheme = Theme.of(ctx).colorScheme;
          return Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 18,
              bottom: MediaQuery.viewInsetsOf(ctx).bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr('WebDAV Server'),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'URL',
                      hintText: 'https://dav.jianguoyun.com/dav/',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: userCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Username'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    obscureText: obscure,
                    decoration: InputDecoration(
                      labelText: tr('Password'),
                      suffixIcon: IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setLocal(() => obscure = !obscure),
                        icon: Icon(
                          obscure
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 19,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: pathCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Remote Path'),
                      hintText: 'AXIOM/axiom_sync.json',
                    ),
                  ),
                  if (testStatus != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      testStatus!,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: testOk ? const Color(0xFF10B981) : scheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      OutlinedButton(
                        onPressed: testing
                            ? null
                            : () async {
                                setLocal(() {
                                  testing = true;
                                  testStatus = null;
                                });
                                try {
                                  await notifier.testWebDavConnection(
                                    WebDavConfig(
                                      url: urlCtrl.text.trim(),
                                      username: userCtrl.text.trim(),
                                      password: passCtrl.text,
                                      remotePath: pathCtrl.text.trim().isEmpty
                                          ? 'AXIOM/axiom_sync.json'
                                          : pathCtrl.text.trim(),
                                    ),
                                  );
                                  setLocal(() {
                                    testOk = true;
                                    testStatus = tr('Connection successful');
                                  });
                                } catch (e) {
                                  setLocal(() {
                                    testOk = false;
                                    testStatus = e
                                        .toString()
                                        .replaceFirst('HttpException: ', '')
                                        .replaceFirst('FormatException: ', '');
                                  });
                                } finally {
                                  setLocal(() => testing = false);
                                }
                              },
                        child: Text(testing ? tr('Testing...') : tr('Test')),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(tr('Cancel')),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final nextUrl = urlCtrl.text.trim();
                          await notifier.updateSettings(
                            settings.copyWith(
                              webdavUrl: nextUrl,
                              webdavUsername: userCtrl.text.trim(),
                              webdavPassword: passCtrl.text,
                              webdavRemotePath: pathCtrl.text.trim().isEmpty
                                  ? 'AXIOM/axiom_sync.json'
                                  : pathCtrl.text.trim(),
                              webdavAutoSync:
                                  nextUrl.isEmpty ? false : settings.webdavAutoSync,
                            ),
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                        child: Text(tr('Save')),
                      ),
                    ],
                  ),
                ],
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
    final settings = ui.data.settings;
    final syncing = ui.isSyncingWebDav;
    final notifier = ref.read(appStateProvider.notifier);
    return _SubscreenShell(
      title: tr('Backup & Restore'),
      embedded: embedded,
      children: [
        SettingsSection(
          title: tr('Cloud Sync'),
          children: [
            SettingsNavRow(
              icon: Icons.cloud_outlined,
              title: tr('WebDAV Server'),
              trailingValue: _webDavStatusLabel(settings),
              onTap: () => _showWebDavConfigModal(context, settings, notifier),
            ),
            SettingsSwitchRow(
              icon: Icons.sync_rounded,
              title: tr('Auto Sync'),
              value: settings.webdavAutoSync && settings.hasWebDavConfigured,
              onChanged: (v) {
                if (v && !settings.hasWebDavConfigured) {
                  _showWebDavConfigModal(context, settings, notifier);
                  return;
                }
                notifier.updateSettings(
                  settings.copyWith(webdavAutoSync: v),
                );
              },
            ),
            SettingsNavRow(
              icon: Icons.cloud_upload_outlined,
              title: tr('Upload Backup'),
              trailingValue: syncing ? null : _lastSyncLabel(settings.webdavLastSyncAt),
              trailingWidget: syncing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              showChevron: false,
              onTap: syncing
                  ? null
                  : () async {
                      if (!settings.hasWebDavConfigured) {
                        await _showWebDavConfigModal(context, settings, notifier);
                        return;
                      }
                      try {
                        await notifier.uploadBackupToWebDav();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr('Uploaded backup to WebDAV')),
                            ),
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                trArgs('Sync failed: {error}', {'error': e}),
                              ),
                            ),
                          );
                        }
                      }
                    },
            ),
            SettingsNavRow(
              icon: Icons.cloud_download_outlined,
              title: tr('Restore Cloud'),
              showChevron: false,
              onTap: syncing
                  ? null
                  : () async {
                      if (!settings.hasWebDavConfigured) {
                        await _showWebDavConfigModal(context, settings, notifier);
                        return;
                      }
                      try {
                        await notifier.restoreBackupFromWebDav();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr('Restored backup from WebDAV')),
                            ),
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                trArgs('Restore failed: {error}', {'error': e}),
                              ),
                            ),
                          );
                        }
                      }
                    },
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: tr('Backup File'),
          children: [
            SettingsNavRow(
              icon: Icons.save_alt_rounded,
              title: tr('Export Backup File'),
              trailingValue: 'JSON',
              showChevron: false,
              onTap: () async {
                final ok = await notifier.exportBackupToFile();
                if (ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('Backup file saved'))),
                  );
                }
              },
            ),
            SettingsNavRow(
              icon: Icons.folder_open_rounded,
              title: tr('Restore from File'),
              trailingValue: 'JSON',
              showChevron: false,
              onTap: () async {
                try {
                  final ok = await notifier.importBackupFromFile();
                  if (ok == true && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('Backup restored'))),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          trArgs('Restore failed: {error}', {'error': e}),
                        ),
                      ),
                    );
                  }
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: tr('Clipboard'),
          children: [
            SettingsNavRow(
              icon: Icons.upload_outlined,
              title: tr('Copy to Clipboard'),
              showChevron: false,
              onTap: () {
                final json = notifier.exportBackupJson();
                Clipboard.setData(ClipboardData(text: json));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('Backup copied to clipboard'))),
                );
              },
            ),
            SettingsNavRow(
              icon: Icons.download_outlined,
              title: tr('Restore from Clipboard'),
              showChevron: false,
              onTap: () async {
                final clip = await Clipboard.getData(Clipboard.kTextPlain);
                final raw = clip?.text ?? '';
                if (raw.trim().isEmpty) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('Clipboard is empty'))),
                    );
                  }
                  return;
                }
                try {
                  await notifier.importBackupJson(raw);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('Backup restored'))),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          trArgs('Restore failed: {error}', {'error': e}),
                        ),
                      ),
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
// Sub-Screen 4: Windows Desktop Integration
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
                    Text(
                      tr('Shortcut Settings'),
                      style: const TextStyle(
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
                            tr('Press Ctrl or Alt + any key to record'),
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
                          child: Text(tr('Cancel')),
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
                          child: Text(tr('Save')),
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
      title: tr('Desktop'),
      embedded: embedded,
      children: [
        SettingsSection(
          title: tr('Window & Startup'),
          children: [
            SettingsSwitchRow(
              icon: Icons.vertical_align_bottom_rounded,
              title: tr('Close to Tray'),
              value: settings.closeToTray,
              onChanged: (v) => notifier.updateSettings(
                settings.copyWith(closeToTray: v),
              ),
            ),
            SettingsSwitchRow(
              icon: Icons.power_settings_new_rounded,
              title: tr('Launch at Startup'),
              value: ui.windowsAutoStart,
              onChanged: notifier.setWindowsAutoStart,
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: tr('Shortcuts'),
          children: [
            SettingsSwitchRow(
              icon: Icons.keyboard_command_key_rounded,
              title: tr('Global Hotkey'),
              value: settings.hotkeyEnabled,
              onChanged: (v) => notifier.updateSettings(
                settings.copyWith(hotkeyEnabled: v),
              ),
            ),
            if (settings.hotkeyEnabled)
              SettingsNavRow(
                icon: Icons.edit_note_rounded,
                title: tr('Trigger Key'),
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
                        ? trArgs('Conflict · {hotkey}', {
                            'hotkey': settings.hotkeyLabel,
                          })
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
          title: tr('Automation & AI'),
          children: [
            SettingsNavRow(
              icon: Icons.hub_outlined,
              title: tr('Local MCP'),
              trailingValue: McpSettingsScreen.statusLabel(settings),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const McpSettingsScreen(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: tr('Permissions & Process'),
          children: [
            SettingsSwitchRow(
              icon: Icons.verified_user_outlined,
              title: tr('Service Mode'),
              value: ui.windowsTunServiceRunning,
              onChanged: (v) async {
                final ok = await notifier.setWindowsTunServiceEnabled(v);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? (v
                              ? tr('TUN Service installed and running')
                              : tr('TUN Service uninstalled'))
                          : tr('Service operation cancelled or failed'),
                    ),
                  ),
                );
              },
            ),
            SettingsNavRow(
              icon: Icons.apps_outage_rounded,
              title: tr('UWP Loopback'),
              onTap: () => _showUwpLoopbackModal(context),
            ),
            SettingsNavRow(
              icon: Icons.admin_panel_settings_outlined,
              title: tr('Privilege'),
              trailingValue: ui.windowsIsAdmin
                  ? tr('Admin')
                  : (ui.windowsTunServiceRunning
                      ? tr('Service')
                      : tr('Run as Admin')),
              showChevron: !ui.windowsIsAdmin && !ui.windowsTunServiceRunning,
              onTap: (ui.windowsIsAdmin || ui.windowsTunServiceRunning)
                  ? null
                  : notifier.relaunchWindowsAsAdmin,
            ),
            SettingsNavRow(
              icon: Icons.logout_rounded,
              title: tr('Quit AXIOM'),
              destructive: true,
              showChevron: false,
              onTap: notifier.exitWindowsAppCleanly,
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _showUwpLoopbackModal(BuildContext context) {
    return showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 520,
      builder: (_) => const _UwpLoopbackSheet(),
    );
  }
}

class _UwpLoopbackSheet extends StatefulWidget {
  const _UwpLoopbackSheet();

  @override
  State<_UwpLoopbackSheet> createState() => _UwpLoopbackSheetState();
}

class _UwpLoopbackSheetState extends State<_UwpLoopbackSheet> {
  List<WindowsUwpAppInfo> _apps = const [];
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = await WindowsDesktopBridge.listUwpLoopbackApps();
    if (mounted) {
      setState(() {
        _apps = list;
        _loading = false;
      });
    }
  }

  Future<void> _toggleApp(WindowsUwpAppInfo app, bool next) async {
    setState(() {
      _apps = [
        for (final item in _apps)
          if (item.sid == app.sid) item.copyWith(exempt: next) else item,
      ];
    });
    final ok = await WindowsDesktopBridge.setUwpLoopbackExempt(
      sid: app.sid,
      exempt: next,
    );
    if (!ok && mounted) {
      setState(() {
        _apps = [
          for (final item in _apps)
            if (item.sid == app.sid) item.copyWith(exempt: !next) else item,
        ];
      });
    }
  }

  Future<void> _exemptFiltered(List<WindowsUwpAppInfo> targets) async {
    final pending = targets.where((a) => !a.exempt).toList();
    if (pending.isEmpty) return;
    setState(() => _loading = true);
    for (final app in pending) {
      await WindowsDesktopBridge.setUwpLoopbackExempt(
        sid: app.sid,
        exempt: true,
      );
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _apps
        : _apps
            .where(
              (a) =>
                  a.displayName.toLowerCase().contains(q) ||
                  a.packageFamily.toLowerCase().contains(q),
            )
            .toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('UWP Loopback'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!_loading && filtered.any((a) => !a.exempt))
                TextButton(
                  onPressed: () => _exemptFiltered(filtered),
                  child: Text(tr('Exempt All')),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 10),
          CompactSearchField(
            hintText: tr('Search apps'),
            value: _query,
            onChanged: (v) => setState(() => _query = v),
            onClear: () => setState(() => _query = ''),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 380),
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 36),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
                    ),
                  )
                : filtered.isEmpty
                    ? Material(
                        color: MifanSurfaceLevel.block.colorOf(scheme),
                        borderRadius: BorderRadius.circular(16),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 16,
                          ),
                          child: Text(
                            tr('No UWP containers found'),
                            style: TextStyle(
                              fontSize: 13.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    : Material(
                        color: MifanSurfaceLevel.block.colorOf(scheme),
                        borderRadius: BorderRadius.circular(18),
                        clipBehavior: Clip.antiAlias,
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 0.6,
                            thickness: 0.6,
                            indent: 16,
                            endIndent: 16,
                            color: scheme.onSurface.withValues(alpha: 0.08),
                          ),
                          itemBuilder: (_, idx) {
                            final app = filtered[idx];
                            return ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 50),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  6,
                                  10,
                                  6,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Text(
                                            app.displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          Text(
                                            app.packageFamily,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Transform.scale(
                                      scale: 0.82,
                                      child: Switch(
                                        value: app.exempt,
                                        onChanged: (v) => _toggleApp(app, v),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Sub-Screen 5: FlClash-style About
// =============================================================================

class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final settings = ui.data.settings;
    final notifier = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);

    Future<void> checkNow() async {
      final res = await notifier.checkForAppUpdate(manual: true);
      if (!context.mounted) return;
      if (res.statusMessage != null && res.statusMessage!.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.statusMessage!)),
        );
      }
    }

    return _SubscreenShell(
      title: tr('About'),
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
        if (Platform.isWindows || Platform.isAndroid) ...[
          SettingsSection(
            title: tr('Updates'),
            children: [
              SettingsSwitchRow(
                icon: Icons.system_update_outlined,
                title: tr('Auto Update'),
                value: settings.autoCheckUpdates,
                onChanged: notifier.setAutoCheckUpdates,
              ),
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
                onTap: ui.isCheckingUpdate ? null : checkNow,
              ),
            ],
          ),
          const SizedBox(height: 18),
        ],
        SettingsSection(
          children: [
            SettingsNavRow(
              icon: Icons.memory_rounded,
              title: tr('Core Engine'),
              trailingValue: 'sing-box (libbox)',
              showChevron: false,
            ),
            SettingsNavRow(
              icon: Icons.layers_outlined,
              title: tr('Formats'),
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
// 6. Resources (Geo / SRS rule-sets & auto-update)
// =============================================================================

class ResourcesSettingsScreen extends ConsumerWidget {
  const ResourcesSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  static String _relativeTime(DateTime? dt) {
    if (dt == null) return tr('Built-in');
    final diff = DateTime.now().difference(dt);
    if (diff.isNegative || diff.inMinutes < 2) return tr('Just now');
    if (diff.inHours < 1) {
      return trArgs('{n}m ago', {'n': diff.inMinutes});
    }
    if (diff.inDays < 1) {
      return trArgs('{n}h ago', {'n': diff.inHours});
    }
    return trArgs('{n}d ago', {'n': diff.inDays});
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

    Future<void> runUpdate({String? tagPrefix, String? label}) async {
      final targetLabel = label ?? tr('All resources');
      final res = await notifier.updateRulesetsOnline(tagPrefix: tagPrefix);
      if (!context.mounted) return;
      final msg = res.failed == 0
          ? trArgs('{label} updated ({count})', {
              'label': targetLabel,
              'count': res.succeeded,
            })
          : trArgs('Updated {succeeded}, failed {failed}', {
              'succeeded': res.succeeded,
              'failed': res.failed,
            });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }

    final refreshButton = Tooltip(
      message: progress != null
          ? trArgs('Updating {done}/{total}', {
              'done': progress.completed,
              'total': progress.total,
            })
          : tr('Update All'),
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
      title: tr('Resources'),
      embedded: embedded,
      trailingAction: refreshButton,
      children: [
        SettingsSection(
          dividerIndent: 16,
          children: [
            SettingsSwitchRow(
              title: tr('Auto Update'),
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
                  '${_relativeTime(status?.geoipUpdatedAt)} · ${trArgs('{count} sets', {'count': geoipCount})}',
              sizeText: _compactSize(status?.geoipBytes ?? 0),
              enabled: progress == null,
              onTap: () => runUpdate(tagPrefix: 'geoip-', label: 'GEOIP'),
            ),
            _GeoResourceRow(
              title: 'GEOSITE',
              subtitle:
                  '${_relativeTime(status?.geositeUpdatedAt)} · ${trArgs('{count} sets', {'count': geositeCount})}',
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
                    content: Text(
                      ok
                          ? tr('Routing cache cleared')
                          : tr('Disconnect first before clearing cache'),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          children: [
            SettingsNavRow(
              icon: Icons.manage_search_rounded,
              title: tr('Inspect Rules'),
              trailingValue: trArgs('{count} sets', {
                'count': status?.installedCount ??
                    RulesetManager.allRuleSetTags.length,
              }),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RuleSetInspectorScreen(),
                  ),
                );
              },
            ),
          ],
        ),
        if (routing.customRemoteRuleSets.isNotEmpty) ...[
          const SizedBox(height: 18),
          SettingsSection(
            title: tr('Remote Rule Sets'),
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
