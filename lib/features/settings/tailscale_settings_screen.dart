import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/adapter/singbox_adapter.dart';
import '../../core/l10n/app_i18n.dart';
import '../../models/app_settings.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/icons/service_brand_icons.dart';
import 'settings_subscreens.dart';

class TailscaleSettingsScreen extends ConsumerWidget {
  const TailscaleSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  static String statusLabel(AppUiState ui) {
    final ts = ui.data.settings.tailscale;
    if (!ts.enabled) return tr('Off');
    if (ui.tailscaleAuthUrl != null && ui.tailscaleAuthUrl!.isNotEmpty) {
      return tr('Auth Pending');
    }
    return tr('On');
  }

  static String _maskSecret(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.length <= 8) return '••••••••';
    return '${trimmed.substring(0, 6)}••••${trimmed.substring(trimmed.length - 3)}';
  }

  static String _controlServerDisplay(TailscaleConfig ts) {
    final url = ts.normalizedControlUrl;
    if (url.isEmpty) return tr('Official');
    final uri = Uri.tryParse(url);
    if (uri != null && uri.host.isNotEmpty) {
      final hostPort = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
      return hostPort.length <= 20 ? hostPort : tr('Custom');
    }
    return url.length <= 20 ? url : tr('Custom');
  }

  static String _magicDnsDisplay(TailscaleConfig ts) {
    final suffixes = ts.normalizedMagicDnsSuffixes;
    final custom = suffixes.where((s) => s != 'ts.net').toList();
    if (custom.isEmpty) return 'ts.net';
    if (custom.length == 1 && custom.first.length <= 20) {
      return custom.first;
    }
    return trArgs('{count} items', {'count': suffixes.length});
  }

  static String _compactListDisplay(List<String> items) {
    if (items.isEmpty) return tr('None');
    if (items.length == 1 && items.first.length <= 20) {
      return items.first;
    }
    return trArgs('{count} items', {'count': items.length});
  }

  static String? _validateControlUrl(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return tr('Enter a valid http:// or https:// URL');
    }
    return null;
  }

  static String? _validateSubnets(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final tokens = trimmed
        .split(RegExp(r'[,\n;]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final valid = TailscaleConfig.normalizeCidrs(
      trimmed,
      disallowDefaultRoute: true,
    );
    if (valid.length != tokens.length) {
      return tr('Enter valid non-default CIDR blocks (e.g. 192.168.1.0/24)');
    }
    return null;
  }

  Future<void> _editFieldModal(
    BuildContext context, {
    required String title,
    required String initialValue,
    required String hintText,
    required Future<void> Function(String) onSave,
    String? Function(String)? validator,
    bool obscureText = false,
    int maxLines = 1,
  }) async {
    final ctrl = TextEditingController(text: initialValue);
    String? errorText;
    bool obscured = obscureText;

    final saved = await showAdaptiveModal<String>(
      context: context,
      desktopMaxWidth: 440,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final fieldBg = MifanSurfaceLevel.inset.colorOf(scheme);
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  16,
                  20,
                  MediaQuery.viewInsetsOf(ctx).bottom + 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 2,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: ctrl,
                              autofocus: true,
                              obscureText: obscured,
                              maxLines: obscured ? 1 : maxLines,
                              minLines: 1,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                              ),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                hintText: hintText,
                                hintStyle: TextStyle(
                                  fontSize: 14,
                                  color: scheme.onSurfaceVariant
                                      .withValues(alpha: 0.65),
                                ),
                              ),
                              onChanged: (_) {
                                setLocal(() {
                                  errorText = null;
                                });
                              },
                            ),
                          ),
                          if (obscureText)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              color: scheme.onSurfaceVariant,
                              icon: Icon(
                                obscured
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () =>
                                  setLocal(() => obscured = !obscured),
                            ),
                          if (ctrl.text.isNotEmpty)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              color: scheme.onSurfaceVariant,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                ctrl.clear();
                                setLocal(() => errorText = null);
                              },
                            ),
                        ],
                      ),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          errorText!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: scheme.error,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: Text(tr('Cancel')),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () {
                            final val = ctrl.text.trim();
                            final err = validator?.call(val);
                            if (err != null) {
                              setLocal(() => errorText = err);
                              return;
                            }
                            Navigator.pop(ctx, val);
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
        );
      },
    );

    if (saved != null) {
      await onSave(saved);
    }
  }

  Future<void> _confirmResetIdentity(
    BuildContext context,
    AppStateNotifier notifier,
  ) async {
    final confirmed = await showAdaptiveModal<bool>(
      context: context,
      desktopMaxWidth: 400,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr('Reset Identity'),
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  tr('Clear local Tailscale node keys and require re-authentication on next connect?'),
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.45,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(tr('Cancel')),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.error,
                        foregroundColor: scheme.onError,
                      ),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(tr('Confirm')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (confirmed == true) {
      final ok = await notifier.resetTailscaleIdentity();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? tr('Tailscale device identity cleared')
                : tr('Failed to clear Tailscale identity'),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final ts = ui.data.settings.tailscale;
    final authUrl = ui.tailscaleAuthUrl;
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final isConnecting = ui.connectionState == VpnConnectionState.connecting;
    final scheme = Theme.of(context).colorScheme;

    final statusBadgeColor = !ts.enabled
        ? scheme.onSurfaceVariant
        : (authUrl != null && authUrl.isNotEmpty
            ? scheme.tertiary
            : const Color(0xFF10B981));

    final statusBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: statusBadgeColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        statusLabel(ui),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: statusBadgeColor,
        ),
      ),
    );

    final tags = ts.normalizedAdvertiseTags;
    final remoteSubnets = ts.normalizedExtraSubnetCidrs;
    final sharedSubnets = ts.normalizedAdvertiseRoutes;
    final exitNode = ts.normalizedExitNode;

    return SettingsSubscreenShell(
      title: 'Tailscale',
      embedded: embedded,
      trailingAction: statusBadge,
      children: [
        // 1. Master switch & interactive browser login actions
        SettingsSection(
          children: [
            SettingsSwitchRow(
              leading: ServiceBrandIcon.tailscale(size: 24),
              title: tr('Enable Mesh'),
              value: ts.enabled,
              onChanged: (v) =>
                  notifier.updateTailscaleConfig(ts.copyWith(enabled: v)),
            ),
            if (ts.enabled && !isConnected)
              SettingsNavRow(
                icon: Icons.power_settings_new_rounded,
                title: isConnecting ? tr('Connecting...') : tr('Connect Now'),
                enabled: !isConnecting,
                showChevron: !isConnecting,
                trailingWidget: isConnecting
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value:
                              MediaQuery.maybeDisableAnimationsOf(context) ==
                                      true
                                  ? 0.65
                                  : null,
                        ),
                      )
                    : null,
                onTap: () async {
                  await notifier.connect();
                  if (!context.mounted) return;
                  final err = ref.read(appStateProvider).lastError;
                  if (err != null && err.trim().isNotEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(err)),
                    );
                  }
                },
              ),
            if (ts.enabled &&
                isConnected &&
                ts.usesInteractiveLogin &&
                !ui.tailscaleConnected &&
                (authUrl == null || authUrl.isEmpty))
              SettingsNavRow(
                icon: Icons.sync_rounded,
                title: tr('Fetching Auth Link'),
                showChevron: false,
                enabled: false,
                trailingWidget: SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: MediaQuery.maybeDisableAnimationsOf(context) == true
                        ? 0.65
                        : null,
                  ),
                ),
              ),
            if (ts.enabled && authUrl != null && authUrl.isNotEmpty) ...[
              SettingsNavRow(
                icon: Icons.open_in_browser_rounded,
                title: tr('Web Login'),
                trailingValue: Uri.tryParse(authUrl)?.host ?? '',
                onTap: () async {
                  final opened =
                      await SingBoxCoreAdapter.openExternalUrl(authUrl);
                  if (!opened && context.mounted) {
                    await Clipboard.setData(ClipboardData(text: authUrl));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('Auth URL copied'))),
                    );
                  }
                },
              ),
              SettingsNavRow(
                icon: Icons.copy_rounded,
                title: tr('Copy Link'),
                showChevron: false,
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: authUrl));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('Auth URL copied'))),
                  );
                },
              ),
            ],
          ],
        ),
        const SizedBox(height: 18),

        // 2. Authentication & Self-Hosted Control Plane (Headscale)
        SettingsSection(
          title: tr('Access'),
          children: [
            SettingsNavRow(
              icon: Icons.dns_outlined,
              title: tr('Control Server'),
              trailingValue: _controlServerDisplay(ts),
              onTap: () => _editFieldModal(
                context,
                title: tr('Control Server'),
                initialValue: ts.controlUrl,
                hintText: 'https://headscale.example.com',
                validator: _validateControlUrl,
                onSave: (v) =>
                    notifier.updateTailscaleConfig(ts.copyWith(controlUrl: v)),
              ),
            ),
            SettingsNavRow(
              icon: Icons.vpn_key_outlined,
              title: tr('Auth Key'),
              trailingValue: ts.authKey.trim().isEmpty
                  ? tr('Web Login')
                  : _maskSecret(ts.authKey),
              onTap: () => _editFieldModal(
                context,
                title: tr('Auth Key'),
                initialValue: ts.authKey,
                hintText: 'tskey-auth-...',
                obscureText: true,
                onSave: (v) =>
                    notifier.updateTailscaleConfig(ts.copyWith(authKey: v)),
              ),
            ),
            SettingsNavRow(
              icon: Icons.devices_outlined,
              title: tr('Device Name'),
              trailingValue: ts.hostname.trim().isEmpty
                  ? ts.effectiveHostname(isAndroid: Platform.isAndroid)
                  : ts.hostname.trim(),
              onTap: () => _editFieldModal(
                context,
                title: tr('Device Name'),
                initialValue: ts.hostname,
                hintText: ts.effectiveHostname(isAndroid: Platform.isAndroid),
                onSave: (v) =>
                    notifier.updateTailscaleConfig(ts.copyWith(hostname: v)),
              ),
            ),
            SettingsNavRow(
              icon: Icons.alternate_email_rounded,
              title: 'MagicDNS',
              trailingValue: _magicDnsDisplay(ts),
              onTap: () => _editFieldModal(
                context,
                title: 'MagicDNS',
                initialValue: ts.magicDnsSuffix,
                hintText: 'ts.net, tailnet.example.com',
                onSave: (v) => notifier.updateTailscaleConfig(
                  ts.copyWith(magicDnsSuffix: v.isEmpty ? 'ts.net' : v),
                ),
              ),
            ),
            SettingsNavRow(
              icon: Icons.sell_outlined,
              title: tr('ACL Tags'),
              trailingValue: _compactListDisplay(tags),
              onTap: () => _editFieldModal(
                context,
                title: tr('ACL Tags'),
                initialValue: ts.advertiseTagsRaw,
                hintText: 'tag:axiom',
                onSave: (v) => notifier.updateTailscaleConfig(
                  ts.copyWith(advertiseTagsRaw: v),
                ),
              ),
            ),
            SettingsSwitchRow(
              icon: Icons.swap_calls_rounded,
              title: tr('Proxy Control'),
              value: ts.detourViaProxy,
              onChanged: (v) => notifier.updateTailscaleConfig(
                ts.copyWith(detourViaProxy: v),
              ),
            ),
            SettingsSwitchRow(
              icon: Icons.timer_outlined,
              title: tr('Ephemeral Node'),
              value: ts.ephemeral,
              onChanged: (v) =>
                  notifier.updateTailscaleConfig(ts.copyWith(ephemeral: v)),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // 3. Subnets & Exit Node
        SettingsSection(
          title: tr('Subnets & Exit'),
          children: [
            SettingsSwitchRow(
              icon: Icons.call_received_rounded,
              title: tr('Accept Routes'),
              value: ts.acceptRoutes,
              onChanged: (v) =>
                  notifier.updateTailscaleConfig(ts.copyWith(acceptRoutes: v)),
            ),
            SettingsNavRow(
              icon: Icons.hub_outlined,
              title: tr('Remote Subnets'),
              trailingValue: _compactListDisplay(remoteSubnets),
              onTap: () => _editFieldModal(
                context,
                title: tr('Remote Subnets'),
                initialValue: ts.extraSubnetCidrsRaw,
                hintText: '192.168.50.0/24',
                maxLines: 3,
                validator: _validateSubnets,
                onSave: (v) => notifier.updateTailscaleConfig(
                  ts.copyWith(extraSubnetCidrsRaw: v),
                ),
              ),
            ),
            SettingsNavRow(
              icon: Icons.call_made_rounded,
              title: tr('Share Subnets'),
              trailingValue: _compactListDisplay(sharedSubnets),
              onTap: () => _editFieldModal(
                context,
                title: tr('Share Subnets'),
                initialValue: ts.advertiseRoutesRaw,
                hintText: '192.168.1.0/24',
                maxLines: 3,
                validator: _validateSubnets,
                onSave: (v) => notifier.updateTailscaleConfig(
                  ts.copyWith(advertiseRoutesRaw: v),
                ),
              ),
            ),
            SettingsNavRow(
              icon: Icons.public_rounded,
              title: tr('Mesh Exit'),
              trailingValue: exitNode.isEmpty ? tr('None') : exitNode,
              onTap: () => _editFieldModal(
                context,
                title: tr('Mesh Exit'),
                initialValue: ts.exitNode,
                hintText: '100.100.1.2',
                onSave: (v) => notifier.updateTailscaleConfig(
                  ts.copyWith(
                    exitNode: v,
                    advertiseExitNode:
                        v.isNotEmpty ? false : ts.advertiseExitNode,
                  ),
                ),
              ),
            ),
            if (exitNode.isNotEmpty)
              SettingsSwitchRow(
                icon: Icons.home_work_outlined,
                title: tr('Local LAN Direct'),
                value: ts.exitNodeAllowLanAccess,
                onChanged: (v) => notifier.updateTailscaleConfig(
                  ts.copyWith(exitNodeAllowLanAccess: v),
                ),
              ),
            if (exitNode.isEmpty)
              SettingsSwitchRow(
                icon: Icons.router_outlined,
                title: tr('Share as Exit'),
                value: ts.advertiseExitNode,
                onChanged: (v) => notifier.updateTailscaleConfig(
                  ts.copyWith(advertiseExitNode: v),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),

        // 4. Maintenance
        SettingsSection(
          title: tr('Maintenance'),
          children: [
            SettingsNavRow(
              icon: Icons.restart_alt_rounded,
              title: tr('Reset Identity'),
              destructive: true,
              showChevron: false,
              onTap: () => _confirmResetIdentity(context, notifier),
            ),
          ],
        ),
      ],
    );
  }
}
