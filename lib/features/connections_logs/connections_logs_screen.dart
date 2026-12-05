import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/utils/formatters.dart';
import '../../models/routing_config.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/compact_search_field.dart';
import '../../ui/desktop_chrome.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';
import '../settings/settings_subscreens.dart';

class ConnectionsLogsScreen extends ConsumerStatefulWidget {
  const ConnectionsLogsScreen({
    super.key,
    this.embedded = false,
    this.isActive = true,
  });

  final bool embedded;
  final bool isActive;

  @override
  ConsumerState<ConnectionsLogsScreen> createState() =>
      _ConnectionsLogsScreenState();
}

class _ConnectionsLogsScreenState extends ConsumerState<ConnectionsLogsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final AppStateNotifier _notifier;
  bool _watchingMonitor = false;
  String _connQuery = '';
  String _logQuery = '';
  String _logLevelFilter = 'all';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _notifier = ref.read(appStateProvider.notifier);
    if (widget.isActive) {
      _watchingMonitor = true;
      Future.microtask(_notifier.enterMonitorScreen);
    }
  }

  @override
  void didUpdateWidget(covariant ConnectionsLogsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      if (widget.isActive && !_watchingMonitor) {
        _watchingMonitor = true;
        Future.microtask(_notifier.enterMonitorScreen);
      } else if (!widget.isActive && _watchingMonitor) {
        _watchingMonitor = false;
        _notifier.exitMonitorScreen();
      }
    }
  }

  @override
  void dispose() {
    if (_watchingMonitor) {
      _watchingMonitor = false;
      _notifier.exitMonitorScreen();
    }
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final connCount =
        ref.watch(appStateProvider.select((s) => s.connections.length));
    final logCount = ref.watch(appStateProvider.select((s) => s.logs.length));
    final liquidGlass = ui.data.settings.liquidGlassEnabled;
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    final tabBody = TabBarView(
      controller: _tabController,
      children: [
        Consumer(
          builder: (context, ref, _) {
            final connections = ref.watch(
              appStateProvider.select((s) => s.connections),
            );
            return _buildConnectionsTab(
              context,
              ui,
              connections,
              _notifier,
              liquidGlass,
              isWide: isWide,
            );
          },
        ),
        Consumer(
          builder: (context, ref, _) {
            final logs = ref.watch(appStateProvider.select((s) => s.logs));
            return _buildLogsTab(context, logs, _notifier, isWide: isWide);
          },
        ),
      ],
    );

    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: isWide
          ? null
          : AppBar(
              title: Text(tr('Monitor')),
              actions: [
                if (ui.lastCompiledConfigJson != null)
                  IconButton(
                    tooltip: tr('Config Preview'),
                    icon: const Icon(Icons.code_rounded),
                    onPressed: () => _showCompiledConfigModal(
                      context,
                      ui.lastCompiledConfigJson!,
                    ),
                  ),
              ],
              bottom: TabBar(
                controller: _tabController,
                tabs: [
                  Tab(
                    text: trArgs('Connections ({count})', {'count': connCount}),
                  ),
                  Tab(text: trArgs('Logs ({count})', {'count': logCount})),
                ],
              ),
            ),
      body: isWide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AnimatedBuilder(
                  animation: _tabController,
                  builder: (context, _) => DesktopSheetTopBar(
                    title: tr('Monitor'),
                    leadingExtras: [
                      DesktopSegmentBar<int>(
                        selected: _tabController.index,
                        onChanged: (idx) => _tabController.animateTo(idx),
                        items: [
                          (
                            value: 0,
                            label: trArgs('Connections ({count})', {
                              'count': connCount,
                            }),
                            icon: null,
                          ),
                          (
                            value: 1,
                            label: trArgs('Logs ({count})', {
                              'count': logCount,
                            }),
                            icon: null,
                          ),
                        ],
                      ),
                    ],
                    trailing: [
                      if (ui.lastCompiledConfigJson != null)
                        DesktopActionButton(
                          label: tr('Config Preview'),
                          icon: Icons.code_rounded,
                          onTap: () => _showCompiledConfigModal(
                            context,
                            ui.lastCompiledConfigJson!,
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(child: tabBody),
              ],
            )
          : tabBody,
    );

    if (widget.embedded) return scaffold;
    return LiquidGlassBackdrop(
      enabled: liquidGlass,
      child: scaffold,
    );
  }

  Widget _buildConnectionsTab(
    BuildContext context,
    AppUiState ui,
    List<ActiveConnection> connections,
    AppStateNotifier notifier,
    bool liquidGlass, {
    required bool isWide,
  }) {
    final q = _connQuery.trim().toLowerCase();
    final filtered = (q.isEmpty
            ? [...connections]
            : connections
                .where(
                  (c) =>
                      c.displayTarget.toLowerCase().contains(q) ||
                      c.processOrApp.toLowerCase().contains(q) ||
                      c.rule.toLowerCase().contains(q),
                )
                .toList())
      ..sort(
        (a, b) => (b.uploadBytes + b.downloadBytes)
            .compareTo(a.uploadBytes + a.downloadBytes),
      );
    final hPad = isWide ? 24.0 : 16.0;
    final bPad = isWide ? 28.0 : 112.0;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 6),
          child: LiquidGlassCard(
            liquidGlass: liquidGlass,
            borderRadius: 20,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: RepaintBoundary(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final traffic = ref.watch(liveTrafficProvider);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '↑ ${formatSpeed(traffic.upBytesPerSec)}   ↓ ${formatSpeed(traffic.downBytesPerSec)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              trArgs('Total ↑ {up} · ↓ {down}', {
                                'up': formatBytes(traffic.totalUpBytes),
                                'down': formatBytes(traffic.totalDownBytes),
                              }),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: connections.isEmpty
                      ? null
                      : notifier.closeAllConnections,
                  icon: const Icon(Icons.close_fullscreen_rounded, size: 16),
                  label: Text(tr('Close All')),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 4),
          child: CompactSearchField(
            hintText: tr('Search connections'),
            value: _connQuery,
            onChanged: (v) => setState(() => _connQuery = v),
            onClear: () => setState(() => _connQuery = ''),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: isWide ? 36 : 100),
                    child: Text(
                      tr('No active connections'),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: EdgeInsets.fromLTRB(hPad, 8, hPad, bPad),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final conn = filtered[idx];
                    return LiquidGlassCard(
                      liquidGlass: liquidGlass,
                      borderRadius: 20,
                      onTap: () =>
                          _showConnectionRuleSheet(context, conn, notifier),
                      child: ListTile(
                        title: Text(
                          conn.displayTarget,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 3),
                            Text(
                              '${conn.network} · ${conn.rule}'
                              '${conn.chains.isNotEmpty ? ' · ${conn.chains.reversed.join(' → ')}' : ''}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${conn.processOrApp.isNotEmpty ? '${conn.processOrApp} · ' : ''}'
                              '↑${formatBytes(conn.uploadBytes)}  ↓${formatBytes(conn.downloadBytes)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                        trailing: IconButton(
                          tooltip: tr('Close connection'),
                          icon: Icon(
                            Icons.cancel_outlined,
                            color: Theme.of(context).colorScheme.error,
                          ),
                          onPressed: () => notifier.closeConnection(conn.id),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  static String _extractRootDomain(String host) {
    final h = host.trim().toLowerCase();
    final parts = h.split('.').where((s) => s.isNotEmpty).toList();
    if (parts.length <= 2) return h;
    const multiPartTlds = {
      'com.cn',
      'net.cn',
      'org.cn',
      'gov.cn',
      'edu.cn',
      'co.jp',
      'co.uk',
      'com.hk',
      'com.tw',
      'co.kr',
    };
    final lastTwo = '${parts[parts.length - 2]}.${parts.last}';
    if (multiPartTlds.contains(lastTwo) && parts.length >= 3) {
      return '${parts[parts.length - 3]}.$lastTwo';
    }
    return lastTwo;
  }

  static String _extractProcessBasename(String rawProcess) {
    final normalized = rawProcess.trim().replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  Future<void> _showConnectionRuleSheet(
    BuildContext context,
    ActiveConnection conn,
    AppStateNotifier notifier,
  ) async {
    final candidates = <({String label, RuleMatchType type, String value})>[];
    final host = conn.host.trim().toLowerCase();
    if (host.isNotEmpty) {
      final root = _extractRootDomain(host);
      candidates.add((
        label: tr('Domain Suffix'),
        type: RuleMatchType.domainSuffix,
        value: root,
      ));
      if (root != host) {
        candidates.add((
          label: tr('Full Domain'),
          type: RuleMatchType.domainFull,
          value: host,
        ));
      }
    } else if (conn.destinationIp.trim().isNotEmpty) {
      final ip = conn.destinationIp.trim();
      final cidr = ip.contains(':') ? '$ip/128' : '$ip/32';
      candidates.add((
        label: tr('Destination IP'),
        type: RuleMatchType.ipCidr,
        value: cidr,
      ));
    }

    final procRaw = conn.processOrApp.trim();
    if (procRaw.isNotEmpty) {
      final base = _extractProcessBasename(procRaw);
      if (base.isNotEmpty) {
        final isAndroidPkg = Platform.isAndroid ||
            (base.contains('.') && !base.toLowerCase().endsWith('.exe'));
        candidates.add((
          label: isAndroidPkg ? tr('Package Name') : tr('Process Name'),
          type: isAndroidPkg
              ? RuleMatchType.packageName
              : RuleMatchType.processName,
          value: base,
        ));
      }
    }

    if (candidates.isEmpty) return;

    int selectedIdx = 0;
    await showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 420,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final scheme = Theme.of(ctx).colorScheme;
          final current = candidates[selectedIdx];

          Future<void> applyAction(RuleActionType action) async {
            await notifier.upsertQuickCustomRule(
              matchType: current.type,
              value: current.value,
              action: action,
            );
            await notifier.closeConnection(conn.id);
            if (ctx.mounted) Navigator.pop(ctx);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    trArgs('Rule added: {value} → {action}', {
                      'value': current.value,
                      'action': action.displayName,
                    }),
                  ),
                ),
              );
            }
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 6, bottom: 4),
                    child: Text(
                      current.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (conn.chains.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 6, bottom: 10),
                      child: Text(
                        conn.chains.reversed.join(' → '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (candidates.length > 1) ...[
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<int>(
                        showSelectedIcon: false,
                        segments: [
                          for (int i = 0; i < candidates.length; i++)
                            ButtonSegment(
                              value: i,
                              label: Text(candidates[i].label),
                            ),
                        ],
                        selected: {selectedIdx},
                        onSelectionChanged: (s) =>
                            setLocal(() => selectedIdx = s.first),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  SettingsSection(
                    children: [
                      SettingsNavRow(
                        icon: Icons.public_rounded,
                        title: tr('Route via Proxy'),
                        showChevron: false,
                        onTap: () => applyAction(RuleActionType.proxy),
                      ),
                      SettingsNavRow(
                        icon: Icons.bolt_rounded,
                        title: tr('Route Direct'),
                        showChevron: false,
                        onTap: () => applyAction(RuleActionType.direct),
                      ),
                      SettingsNavRow(
                        icon: Icons.block_rounded,
                        title: tr('Block Traffic'),
                        destructive: true,
                        showChevron: false,
                        onTap: () => applyAction(RuleActionType.reject),
                      ),
                      SettingsNavRow(
                        icon: Icons.cancel_outlined,
                        title: tr('Close Connection'),
                        showChevron: false,
                        onTap: () {
                          notifier.closeConnection(conn.id);
                          Navigator.pop(ctx);
                        },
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

  Widget _buildLogsTab(
    BuildContext context,
    List<CoreLogEntry> logs,
    AppStateNotifier notifier, {
    required bool isWide,
  }) {
    final lq = _logQuery.trim().toLowerCase();
    final filtered = logs.where((l) {
      if (_logLevelFilter != 'all' &&
          !l.level.toLowerCase().contains(_logLevelFilter)) {
        return false;
      }
      if (lq.isEmpty) return true;
      return l.message.toLowerCase().contains(lq) ||
          l.level.toLowerCase().contains(lq);
    }).toList();
    final hPad = isWide ? 24.0 : 16.0;
    final bPad = isWide ? 28.0 : 112.0;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 4),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final item in [
                        ('all', tr('All')),
                        ('info', tr('Info')),
                        ('warn', tr('Warn')),
                        ('error', tr('Error')),
                      ]) ...[
                        CompactFilterPill(
                          label: item.$2,
                          selected: _logLevelFilter == item.$1,
                          onTap: () =>
                              setState(() => _logLevelFilter = item.$1),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: tr('Copy'),
                icon: const Icon(Icons.copy_all_rounded),
                onPressed: filtered.isEmpty
                    ? null
                    : () {
                        final txt = filtered
                            .map((e) =>
                                '[${e.timestamp.toIso8601String()}] [${e.level}] ${e.message}')
                            .join('\n');
                        Clipboard.setData(ClipboardData(text: txt));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(tr('Logs copied to clipboard'))),
                        );
                      },
              ),
              IconButton(
                tooltip: tr('Clear'),
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: notifier.clearLogs,
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 4),
          child: CompactSearchField(
            hintText: tr('Search logs'),
            value: _logQuery,
            onChanged: (v) => setState(() => _logQuery = v),
            onClear: () => setState(() => _logQuery = ''),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: isWide ? 36 : 100),
                    child: Text(
                      tr('No logs yet'),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : SelectionArea(
                  child: ListView.builder(
                    padding: EdgeInsets.fromLTRB(hPad, 4, hPad, bPad),
                    itemCount: filtered.length,
                    itemBuilder: (context, idx) {
                      final entry = filtered[filtered.length - 1 - idx];
                      final lv = entry.level.toLowerCase();
                      final lvColor = lv.contains('err')
                          ? Theme.of(context).colorScheme.error
                          : (lv.contains('warn')
                              ? const Color(0xFFF59E0B)
                              : Theme.of(context).colorScheme.primary);
                      final ts =
                          '${entry.timestamp.hour.toString().padLeft(2, '0')}:'
                          '${entry.timestamp.minute.toString().padLeft(2, '0')}:'
                          '${entry.timestamp.second.toString().padLeft(2, '0')}';

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text.rich(
                          TextSpan(
                            style: TextStyle(
                              fontFamily: Platform.isWindows
                                  ? 'Cascadia Mono'
                                  : 'monospace',
                              fontFamilyFallback: Platform.isWindows
                                  ? const ['Consolas', 'Microsoft YaHei UI']
                                  : null,
                              fontSize: 12,
                            ),
                            children: [
                              TextSpan(
                                text: '[$ts] ',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.outline,
                                ),
                              ),
                              TextSpan(
                                text: '[${entry.level.toUpperCase()}] ',
                                style: TextStyle(
                                  color: lvColor,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              TextSpan(text: entry.message),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  void _showCompiledConfigModal(BuildContext context, String rawJsonText) {
    String displayJson = rawJsonText;
    try {
      final decoded = jsonDecode(rawJsonText);
      displayJson = const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {}

    final isWide = MediaQuery.sizeOf(context).width >= 720;
    showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 720,
      desktopMaxHeightFactor: 0.86,
      builder: (ctx) {
        Widget buildContent(ScrollController? scrollController) => Column(
              children: [
                ListTile(
                  title: Text(
                    tr('Config Preview'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: tr('Copy'),
                        icon: const Icon(Icons.copy_rounded),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: displayJson));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr('Config copied to clipboard')),
                            ),
                          );
                        },
                      ),
                      if (isWide)
                        IconButton(
                          tooltip: tr('Close'),
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scrollController,
                    padding: const EdgeInsets.all(14),
                    child: SelectableText(
                      displayJson,
                      style: TextStyle(
                        fontFamily: Platform.isWindows
                            ? 'Cascadia Mono'
                            : 'monospace',
                        fontFamilyFallback: Platform.isWindows
                            ? const ['Consolas', 'Microsoft YaHei UI']
                            : null,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ),
              ],
            );

        if (isWide) return SizedBox(height: 580, child: buildContent(null));
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.8,
          builder: (_, scrollController) => buildContent(scrollController),
        );
      },
    );
  }
}
