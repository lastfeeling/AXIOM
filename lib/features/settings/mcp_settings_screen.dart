import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/mcp/axiom_mcp_server.dart';
import '../../models/app_settings.dart';
import '../../ui/adaptive_modal.dart';
import 'settings_subscreens.dart';

class McpSettingsScreen extends ConsumerStatefulWidget {
  const McpSettingsScreen({
    super.key,
    this.embedded = false,
    this.auditRecords = const <McpAuditRecord>[],
  });

  final bool embedded;
  final List<McpAuditRecord> auditRecords;

  static String statusLabel(AppSettings settings) {
    if (!settings.mcpEnabled) return tr('Off');
    return '127.0.0.1:${settings.mcpPort}';
  }

  @override
  ConsumerState<McpSettingsScreen> createState() => _McpSettingsScreenState();
}

class _McpSettingsScreenState extends ConsumerState<McpSettingsScreen> {
  String _selectedClient = 'antigravity';

  static String _maskToken(String token) {
    final trimmed = token.trim();
    if (trimmed.isEmpty) return tr('Not Set');
    if (trimmed.length <= 10) return '••••••••';
    return '${trimmed.substring(0, 4)}••••${trimmed.substring(trimmed.length - 4)}';
  }

  static String _formatHms(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Future<void> _editPortModal(
    BuildContext context, {
    required AppSettings settings,
    required AppStateNotifier notifier,
  }) async {
    final ctrl = TextEditingController(text: '${settings.mcpPort}');
    String? errorText;

    final nextPort = await showAdaptiveModal<int>(
      context: context,
      desktopMaxWidth: 400,
      builder: (BuildContext ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final fieldBg = MifanSurfaceLevel.inset.colorOf(scheme);
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocal) {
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
                  children: <Widget>[
                    Text(
                      tr('Listen Port'),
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
                      child: TextField(
                        controller: ctrl,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        inputFormatters: <TextInputFormatter>[
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                        ),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          hintText: '1024 - 65535',
                          hintStyle: TextStyle(
                            fontSize: 14,
                            color: scheme.onSurfaceVariant
                                .withValues(alpha: 0.65),
                          ),
                        ),
                        onChanged: (_) {
                          if (errorText != null) {
                            setLocal(() => errorText = null);
                          }
                        },
                        onSubmitted: (String raw) {
                          final parsed = int.tryParse(raw.trim());
                          if (parsed == null ||
                              parsed < 1024 ||
                              parsed > 65535) {
                            setLocal(
                              () => errorText =
                                  tr('Enter a valid port (1024-65535)'),
                            );
                            return;
                          }
                          Navigator.pop(ctx, parsed);
                        },
                      ),
                    ),
                    if (errorText != null) ...<Widget>[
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
                      children: <Widget>[
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: Text(tr('Cancel')),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () {
                            final parsed = int.tryParse(ctrl.text.trim());
                            if (parsed == null ||
                                parsed < 1024 ||
                                parsed > 65535) {
                              setLocal(
                                () => errorText =
                                    tr('Enter a valid port (1024-65535)'),
                              );
                              return;
                            }
                            Navigator.pop(ctx, parsed);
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

    if (nextPort != null && nextPort != settings.mcpPort) {
      await notifier.updateSettings(settings.copyWith(mcpPort: nextPort));
    }
  }

  Future<void> _copyOrInitializeToken(
    BuildContext context, {
    required AppSettings settings,
    required AppStateNotifier notifier,
  }) async {
    var token = settings.mcpBearerToken.trim();
    if (token.isEmpty) {
      token = AxiomMcpServer.generateSecureToken();
      await notifier.updateSettings(settings.copyWith(mcpBearerToken: token));
    }
    await Clipboard.setData(ClipboardData(text: token));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Token copied'))),
    );
  }

  Future<void> _rotateToken(
    BuildContext context, {
    required AppSettings settings,
    required AppStateNotifier notifier,
  }) async {
    HapticFeedback.selectionClick();
    final nextToken = AxiomMcpServer.generateSecureToken();
    await notifier.updateSettings(settings.copyWith(mcpBearerToken: nextToken));
    await Clipboard.setData(ClipboardData(text: nextToken));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Token rotated'))),
    );
  }

  Future<void> _copyClientConfig(
    BuildContext context, {
    required AppSettings settings,
    required AppStateNotifier notifier,
  }) async {
    var token = settings.mcpBearerToken.trim();
    if (token.isEmpty) {
      token = AxiomMcpServer.generateSecureToken();
      await notifier.updateSettings(settings.copyWith(mcpBearerToken: token));
    }
    final snippet = AxiomMcpServer.buildClientConfigSnippet(
      client: _selectedClient,
      port: settings.mcpPort,
      bearerToken: token,
    );
    await Clipboard.setData(ClipboardData(text: snippet));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Config copied to clipboard'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final scheme = Theme.of(context).colorScheme;
    final maskedToken = _maskToken(settings.mcpBearerToken);
    final snippet = AxiomMcpServer.buildClientConfigSnippet(
      client: _selectedClient,
      port: settings.mcpPort,
      bearerToken: settings.mcpBearerToken,
    );
    final monoFont = Platform.isWindows ? 'Consolas' : 'monospace';

    final badgeColor =
        settings.mcpEnabled ? const Color(0xFF10B981) : scheme.onSurfaceVariant;
    final statusBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        settings.mcpEnabled ? tr('On') : tr('Off'),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: badgeColor,
        ),
      ),
    );

    return ValueListenableBuilder<List<McpAuditRecord>>(
      valueListenable: AxiomMcpController.instance.auditRecordsListenable,
      builder: (BuildContext context, List<McpAuditRecord> liveAudit, _) {
        final effectiveAudit = widget.auditRecords.isNotEmpty
            ? widget.auditRecords
            : liveAudit;
        final recentTen = effectiveAudit.take(10).toList(growable: false);

        return SettingsSubscreenShell(
          title: tr('Local MCP'),
          embedded: widget.embedded,
          trailingAction: statusBadge,
          children: <Widget>[
            // 1. Server controls & credentials
            SettingsSection(
              children: <Widget>[
                SettingsSwitchRow(
                  icon: Icons.hub_outlined,
                  title: tr('Enable MCP'),
                  value: settings.mcpEnabled,
                  onChanged: (bool v) {
                    final token = (v && settings.mcpBearerToken.trim().isEmpty)
                        ? AxiomMcpServer.generateSecureToken()
                        : settings.mcpBearerToken;
                    notifier.updateSettings(
                      settings.copyWith(
                        mcpEnabled: v,
                        mcpBearerToken: token,
                      ),
                    );
                  },
                ),
                SettingsSwitchRow(
                  icon: Icons.edit_note_rounded,
                  title: tr('Allow Write'),
                  value: settings.mcpAllowWrite,
                  onChanged: (bool v) => notifier.updateSettings(
                    settings.copyWith(mcpAllowWrite: v),
                  ),
                ),
                SettingsNavRow(
                  icon: Icons.numbers_rounded,
                  title: tr('Listen Port'),
                  trailingValue: '127.0.0.1:${settings.mcpPort}',
                  onTap: () => _editPortModal(
                    context,
                    settings: settings,
                    notifier: notifier,
                  ),
                ),
                SettingsNavRow(
                  icon: Icons.key_rounded,
                  title: tr('Access Token'),
                  showChevron: false,
                  trailingWidget: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        maskedToken,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: tr('Rotate Token'),
                        icon: Icon(
                          Icons.refresh_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                        onPressed: () => _rotateToken(
                          context,
                          settings: settings,
                          notifier: notifier,
                        ),
                      ),
                    ],
                  ),
                  onTap: () => _copyOrInitializeToken(
                    context,
                    settings: settings,
                    notifier: notifier,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // 2. Client Config Snippet Generator
            SettingsSection(
              title: tr('Client Config'),
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const <ButtonSegment<String>>[
                          ButtonSegment<String>(
                            value: 'antigravity',
                            label: Text('Antigravity'),
                          ),
                          ButtonSegment<String>(
                            value: 'claude',
                            label: Text('Claude'),
                          ),
                          ButtonSegment<String>(
                            value: 'cursor',
                            label: Text('Cursor'),
                          ),
                          ButtonSegment<String>(
                            value: 'codex',
                            label: Text('Codex'),
                          ),
                        ],
                        selected: <String>{_selectedClient},
                        onSelectionChanged: (Set<String> next) {
                          if (next.isEmpty) return;
                          HapticFeedback.selectionClick();
                          setState(() => _selectedClient = next.first);
                        },
                      ),
                      const SizedBox(height: 12),
                      Container(
                        decoration: BoxDecoration(
                          color: MifanSurfaceLevel.inset.colorOf(scheme),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.all(12),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SelectableText(
                            snippet,
                            style: TextStyle(
                              fontFamily: monoFont,
                              fontSize: 12.5,
                              height: 1.45,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SettingsNavRow(
                  icon: Icons.copy_rounded,
                  title: tr('Copy Config'),
                  showChevron: false,
                  onTap: () => _copyClientConfig(
                    context,
                    settings: settings,
                    notifier: notifier,
                  ),
                ),
              ],
            ),

            // 3. Recent AI Tool Calls Audit Trail
            if (recentTen.isNotEmpty) ...<Widget>[
              const SizedBox(height: 18),
              SettingsSection(
                title: tr('Recent Calls'),
                children: <Widget>[
                  for (final rec in recentTen)
                    SettingsNavRow(
                      icon: rec.isWrite
                          ? Icons.edit_outlined
                          : Icons.visibility_outlined,
                      title: '${_formatHms(rec.timestamp)} · ${rec.toolName}',
                      showChevron: false,
                      trailingWidget: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: (rec.ok
                                  ? const Color(0xFF10B981)
                                  : scheme.error)
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          rec.ok ? 'OK' : tr('Error'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: rec.ok
                                ? const Color(0xFF10B981)
                                : scheme.error,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}
