import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/utils/formatters.dart';
import '../../models/telemetry.dart';

class ConnectionsLogsScreen extends ConsumerStatefulWidget {
  const ConnectionsLogsScreen({super.key});

  @override
  ConsumerState<ConnectionsLogsScreen> createState() =>
      _ConnectionsLogsScreenState();
}

class _ConnectionsLogsScreenState extends ConsumerState<ConnectionsLogsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  String _connQuery = '';
  String _logLevelFilter = 'all';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '连接与日志',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          if (ui.lastCompiledConfigJson != null)
            IconButton(
              tooltip: '查看生成的 sing-box 配置 JSON',
              icon: const Icon(Icons.code_rounded),
              onPressed: () =>
                  _showCompiledConfigModal(context, ui.lastCompiledConfigJson!),
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: '活跃连接 (${ui.connections.length})'),
            Tab(text: '内核日志 (${ui.logs.length})'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildConnectionsTab(context, ui, notifier),
          _buildLogsTab(context, ui, notifier),
        ],
      ),
    );
  }

  Widget _buildConnectionsTab(
    BuildContext context,
    AppUiState ui,
    AppStateNotifier notifier,
  ) {
    final filtered = ui.connections.where((c) {
      if (_connQuery.trim().isEmpty) return true;
      final q = _connQuery.toLowerCase();
      return c.displayTarget.toLowerCase().contains(q) ||
          c.processOrApp.toLowerCase().contains(q) ||
          c.rule.toLowerCase().contains(q);
    }).toList()
      ..sort(
        (a, b) => (b.uploadBytes + b.downloadBytes)
            .compareTo(a.uploadBytes + a.downloadBytes),
      );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '实时 ↑ ${formatSpeed(ui.traffic.upBytesPerSec)}   ↓ ${formatSpeed(ui.traffic.downBytesPerSec)}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '本次累计 ↑ ${formatBytes(ui.traffic.totalUpBytes)} · ↓ ${formatBytes(ui.traffic.totalDownBytes)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: ui.connections.isEmpty
                        ? null
                        : notifier.closeAllConnections,
                    icon: const Icon(Icons.close_fullscreen_rounded, size: 16),
                    label: const Text('全部断开'),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: '过滤域名、IP、应用或匹配规则...',
              isDense: true,
            ),
            onChanged: (v) => setState(() => _connQuery = v),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    ui.connectionState == VpnConnectionState.connected
                        ? '当前暂无活跃连接'
                        : '连接代理后将实时展示活跃连接与路由链路',
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final conn = filtered[idx];
                    return Card(
                      child: ListTile(
                        title: Text(
                          conn.displayTarget,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Text(
                              '${conn.network} · 规则: ${conn.rule}'
                              '${conn.chains.isNotEmpty ? ' · 链路: ${conn.chains.reversed.join(' → ')}' : ''}',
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
    AppUiState ui,
    AppStateNotifier notifier,
  ) {
    final filtered = ui.logs.where((l) {
      if (_logLevelFilter == 'all') return true;
      return l.level.toLowerCase().contains(_logLevelFilter);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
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
              ? const Center(child: Text('暂无运行日志'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                  itemCount: filtered.length,
                  itemBuilder: (context, idx) {
                    final entry = filtered[filtered.length - 1 - idx];
                    final lv = entry.level.toLowerCase();
                    final lvColor = lv.contains('err')
                        ? Theme.of(context).colorScheme.error
                        : (lv.contains('warn')
                            ? const Color(0xFFD97706)
                            : Theme.of(context).colorScheme.primary);
                    final ts =
                        '${entry.timestamp.hour.toString().padLeft(2, '0')}:'
                        '${entry.timestamp.minute.toString().padLeft(2, '0')}:'
                        '${entry.timestamp.second.toString().padLeft(2, '0')}';

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: SelectableText.rich(
                        TextSpan(
                          style: const TextStyle(
                            fontFamily: 'monospace',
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
      ],
    );
  }

  void _showCompiledConfigModal(BuildContext context, String jsonText) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        builder: (_, scrollCtrl) => Column(
          children: [
            ListTile(
              title: const Text(
                '当前编译的 sing-box 配置 JSON',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.copy_rounded),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: jsonText));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已复制 JSON 配置')),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                controller: scrollCtrl,
                padding: const EdgeInsets.all(14),
                child: SelectableText(
                  jsonText,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
