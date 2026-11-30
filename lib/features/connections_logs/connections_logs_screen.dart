import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/utils/formatters.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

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

    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text(widget.embedded ? '连接与日志' : '实时监控与内核日志'),
        actions: [
          if (ui.lastCompiledConfigJson != null)
            IconButton(
              tooltip: '查看编译生成的 sing-box JSON',
              icon: const Icon(Icons.code_rounded),
              onPressed: () =>
                  _showCompiledConfigModal(context, ui.lastCompiledConfigJson!),
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: '活跃连接 ($connCount)'),
            Tab(text: '内核日志 ($logCount)'),
          ],
        ),
      ),
      body: TabBarView(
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
      ),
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
            borderRadius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
                              '累计 ↑ ${formatBytes(traffic.totalUpBytes)} · ↓ ${formatBytes(traffic.totalDownBytes)}',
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
                  label: const Text('全部断开'),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 4),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: '过滤域名、IP、应用包名或规则...',
              isDense: true,
            ),
            onChanged: (v) => setState(() => _connQuery = v),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: isWide ? 36 : 100),
                    child: Text(
                      ui.connectionState == VpnConnectionState.connected
                          ? '当前暂无活跃连接'
                          : '连接代理后将实时展示活跃连接与分流链路',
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
                      borderRadius: 16,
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
                          tooltip: '断开该连接',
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

  Widget _buildLogsTab(
    BuildContext context,
    List<CoreLogEntry> logs,
    AppStateNotifier notifier, {
    required bool isWide,
  }) {
    final filtered = _logLevelFilter == 'all'
        ? logs
        : logs
            .where((l) => l.level.toLowerCase().contains(_logLevelFilter))
            .toList();
    final hPad = isWide ? 24.0 : 16.0;
    final bPad = isWide ? 28.0 : 112.0;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 6),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final lv in const ['all', 'info', 'warn', 'error'])
                      ChoiceChip(
                        label: Text(lv.toUpperCase()),
                        selected: _logLevelFilter == lv,
                        onSelected: (_) => setState(() => _logLevelFilter = lv),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '复制日志',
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
                          const SnackBar(content: Text('已复制全部日志')),
                        );
                      },
              ),
              IconButton(
                tooltip: '清空日志',
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: notifier.clearLogs,
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: isWide ? 36 : 100),
                    child: const Text('暂无运行日志'),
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
        final content = Column(
          children: [
            ListTile(
              title: const Text(
                '当前编译的 sing-box 配置 JSON',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '复制 JSON',
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: displayJson));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制 JSON 配置')),
                      );
                    },
                  ),
                  if (isWide)
                    IconButton(
                      tooltip: '关闭',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: SelectableText(
                  displayJson,
                  style: TextStyle(
                    fontFamily:
                        Platform.isWindows ? 'Cascadia Mono' : 'monospace',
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

        if (isWide) return SizedBox(height: 580, child: content);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.8,
          builder: (_, _) => content,
        );
      },
    );
  }
}
