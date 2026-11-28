import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../../models/telemetry.dart';
import '../chain_proxy/chain_proxy_screen.dart';
import '../node_editor/node_editor_screen.dart';
import '../node_editor/qr_share_sheet.dart';
import '../scanner/qr_scanner_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  String _searchQuery = '';
  bool _searching = false;

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final group = ui.activeGroup;
    final allNodesById = {for (final n in ui.data.nodes) n.id: n};

    final filteredNodes = ui.activeGroupNodes.where((n) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return n.name.toLowerCase().contains(q) ||
          n.server.toLowerCase().contains(q) ||
          n.protocol.displayName.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '搜索节点名称、地址或协议...',
                  border: InputBorder.none,
                  filled: false,
                ),
                onChanged: (v) => setState(() => _searchQuery = v),
              )
            : Row(
                children: [
                  const Text(
                    'Mifan',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 8),
                  _StatusBadge(state: ui.connectionState),
                ],
              ),
        actions: [
          IconButton(
            tooltip: _searching ? '关闭搜索' : '搜索节点',
            icon: Icon(_searching ? Icons.close : Icons.search_rounded),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                if (!_searching) _searchQuery = '';
              });
            },
          ),
          PopupMenuButton<String>(
            tooltip: '测速与排序',
            icon: ui.isTestingLatency
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.speed_rounded),
            onSelected: (value) async {
              switch (value) {
                case 'urltest':
                  final note = await notifier.runUrlTestForActiveGroup();
                  if (note != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(note)),
                    );
                  }
                case 'tcpping':
                  await notifier.runTcpPingForActiveGroup();
                case 'sort':
                  await notifier.sortActiveGroupByLatency();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'urltest',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.bolt_rounded),
                  title: Text('真连接延迟测速 (HTTP 204)'),
                ),
              ),
              PopupMenuItem(
                value: 'tcpping',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.network_ping_rounded),
                  title: Text('快速 TCP 握手测速'),
                ),
              ),
              PopupMenuItem(
                value: 'sort',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.sort_rounded),
                  title: Text('按延迟升序排列'),
                ),
              ),
            ],
          ),
          PopupMenuButton<String>(
            tooltip: '导入或新建节点',
            icon: const Icon(Icons.add_circle_outline_rounded),
            onSelected: (value) async {
              switch (value) {
                case 'clipboard':
                  await _importFromClipboard(context);
                case 'qr':
                  await _openQrScanner(context);
                case 'manual':
                  await _openNodeEditor(context, null);
                case 'paste_full':
                  await _openRawTextImportDialog(context);
                case 'chain':
                  if (context.mounted) {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ChainProxyScreen(),
                      ),
                    );
                  }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'clipboard',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.content_paste_go_rounded),
                  title: Text('从剪贴板一键导入'),
                ),
              ),
              PopupMenuItem(
                value: 'qr',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.qr_code_scanner_rounded),
                  title: Text('扫描二维码 / 相册识图'),
                ),
              ),
              PopupMenuItem(
                value: 'manual',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit_note_rounded),
                  title: Text('手动新建节点'),
                ),
              ),
              PopupMenuItem(
                value: 'paste_full',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.data_object_rounded),
                  title: Text('导入文本 / YAML / JSON 配置'),
                ),
              ),
              PopupMenuItem(
                value: 'chain',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.link_rounded),
                  title: Text('链式代理（中转 → 落地）'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          // Horizontal Group Selector Bar
          SizedBox(
            height: 48,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              scrollDirection: Axis.horizontal,
              itemCount: ui.data.groups.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final g = ui.data.groups[idx];
                final selected = g.id == group.id;
                final count = ui.nodesForGroup(g.id).length;
                return ChoiceChip(
                  selected: selected,
                  label: Text(
                    g.isFullProfile ? '⚙ ${g.name}' : '${g.name} ($count)',
                  ),
                  onSelected: (_) => notifier.selectGroup(g.id),
                );
              },
            ),
          ),

          // Subscription Traffic & Expiry Banner (when available)
          if (group.trafficInfo != null || group.isRemote)
            _SubscriptionTrafficCard(
              group: group,
              isUpdating: ui.isUpdatingSubscription,
              onRefresh: group.isRemote
                  ? () async {
                      try {
                        final count = await notifier.refreshSubscription(group.id);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('订阅已更新，共 $count 个节点')),
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('更新失败: $e')),
                          );
                        }
                      }
                    }
                  : null,
            ),

          // Main Content Area
          Expanded(
            child: group.isFullProfile
                ? _buildFullProfileView(context, ui, notifier, group)
                : _buildNodeListView(
                    context,
                    ui,
                    notifier,
                    filteredNodes,
                    allNodesById,
                  ),
          ),

          // Bottom Persistent Control Dock
          _ConnectionControlDock(ui: ui),
        ],
      ),
    );
  }

  Widget _buildFullProfileView(
    BuildContext context,
    AppUiState ui,
    AppStateNotifier notifier,
    SubscriptionGroup group,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
      children: [
        Card(
          color: scheme.secondaryContainer.withValues(alpha: 0.45),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(Icons.layers_rounded, color: scheme.secondary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '完整配置档模式 (${group.rawFormat.displayName})',
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '原样保留上游策略组与分流规则；连接后可在下方直接切换策略组。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (ui.proxyGroups.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Icon(
                    Icons.account_tree_outlined,
                    size: 40,
                    color: scheme.outline,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    ui.connectionState == VpnConnectionState.connected
                        ? '已连接完整配置档'
                        : '点击下方连接开关启动内核后，将在此实时展示可切换策略组',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          )
        else
          for (final pg in ui.proxyGroups)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ExpansionTile(
                title: Text(
                  pg.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text('${pg.type} · 当前: ${pg.now}'),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final member in pg.all)
                          ChoiceChip(
                            label: Text(member),
                            selected: pg.now == member,
                            onSelected: (_) =>
                                notifier.selectClashGroupProxy(pg.name, member),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildNodeListView(
    BuildContext context,
    AppUiState ui,
    AppStateNotifier notifier,
    List<ProxyNode> nodes,
    Map<String, ProxyNode> allNodesById,
  ) {
    if (nodes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.public_off_rounded,
                size: 56,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                _searchQuery.isNotEmpty ? '没有匹配的节点' : '当前分组还没有节点',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                '支持 VLESS/REALITY、VMess、Trojan、SS、Hysteria2、TUIC、Clash YAML 与 sing-box JSON',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => _importFromClipboard(context),
                    icon: const Icon(Icons.content_paste_go_rounded),
                    label: const Text('剪贴板导入'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _openQrScanner(context),
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    label: const Text('扫码导入'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _openNodeEditor(context, null),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('手动新建'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final selectedId = ui.activeNode?.id;
    return LayoutBuilder(
      builder: (context, constraints) {
        final useGrid = constraints.maxWidth >= 760;
        if (useGrid) {
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 420,
              mainAxisExtent: 104,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: nodes.length,
            itemBuilder: (context, idx) => _NodeCard(
              node: nodes[idx],
              relayNode: nodes[idx].detourNodeId != null
                  ? allNodesById[nodes[idx].detourNodeId]
                  : null,
              selected: nodes[idx].id == selectedId,
              onSelect: () => notifier.selectNode(nodes[idx].id),
              onEdit: () => _openNodeEditor(context, nodes[idx]),
              onShare: () => _showQrShare(context, nodes[idx]),
              onDelete: () => notifier.deleteNode(nodes[idx].id),
            ),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
          itemCount: nodes.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, idx) => _NodeCard(
            node: nodes[idx],
            relayNode: nodes[idx].detourNodeId != null
                ? allNodesById[nodes[idx].detourNodeId]
                : null,
            selected: nodes[idx].id == selectedId,
            onSelect: () => notifier.selectNode(nodes[idx].id),
            onEdit: () => _openNodeEditor(context, nodes[idx]),
            onShare: () => _showQrShare(context, nodes[idx]),
            onDelete: () => notifier.deleteNode(nodes[idx].id),
          ),
        );
      },
    );
  }

  Future<void> _importFromClipboard(BuildContext context) async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('剪贴板为空')),
        );
      }
      return;
    }
    final res = await ref.read(appStateProvider.notifier).importRawText(text);
    if (!context.mounted) return;
    if (res.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.error!)),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('成功导入 ${res.importedCount} 个节点')),
      );
    }
  }

  Future<void> _openQrScanner(BuildContext context) async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const QrScannerScreen()),
    );
    if (result == null || result.trim().isEmpty || !context.mounted) return;
    final res = await ref.read(appStateProvider.notifier).importRawText(result);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.error ?? '扫码成功，导入 ${res.importedCount} 个节点',
        ),
      ),
    );
  }

  Future<void> _openNodeEditor(BuildContext context, ProxyNode? existing) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NodeEditorScreen(initialNode: existing),
      ),
    );
  }

  void _showQrShare(BuildContext context, ProxyNode node) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => QrShareSheet(node: node),
    );
  }

  Future<void> _openRawTextImportDialog(BuildContext context) async {
    final controller = TextEditingController();
    bool asFullProfile = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('导入链接 / YAML / JSON 配置'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    hintText:
                        '粘贴 vless:// / vmess:// / hy2:// / 订阅 URL / Clash YAML / sing-box JSON',
                  ),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('作为完整配置档运行（保留原策略组与规则）'),
                  subtitle: const Text('适用于 Clash YAML 或 sing-box JSON'),
                  value: asFullProfile,
                  onChanged: (v) => setLocal(() => asFullProfile = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('导入'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true && context.mounted) {
      final res = await ref.read(appStateProvider.notifier).importRawText(
            controller.text,
            asFullProfileIfPossible: asFullProfile,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res.error ??
                  (res.importedFullProfile
                      ? '已导入完整配置档（含 ${res.importedCount} 个节点）'
                      : '成功导入 ${res.importedCount} 个节点'),
            ),
          ),
        );
      }
    }
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.state});
  final VpnConnectionState state;

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg) = switch (state) {
      VpnConnectionState.connected => (
          const Color(0xFF16A34A).withValues(alpha: 0.16),
          const Color(0xFF16A34A),
        ),
      VpnConnectionState.connecting || VpnConnectionState.disconnecting => (
          const Color(0xFFD97706).withValues(alpha: 0.16),
          const Color(0xFFD97706),
        ),
      VpnConnectionState.error => (
          Theme.of(context).colorScheme.errorContainer,
          Theme.of(context).colorScheme.error,
        ),
      VpnConnectionState.disconnected => (
          Theme.of(context).colorScheme.surfaceContainerHighest,
          Theme.of(context).colorScheme.outline,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        state.displayName,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

class _SubscriptionTrafficCard extends StatelessWidget {
  const _SubscriptionTrafficCard({
    required this.group,
    required this.isUpdating,
    this.onRefresh,
  });

  final SubscriptionGroup group;
  final bool isUpdating;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final info = group.trafficInfo;
    final scheme = Theme.of(context).colorScheme;
    final days = info?.remainingDays;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      info != null && info.totalBytes > 0
                          ? '已用 ${formatBytes(info.usedBytes)} / ${formatBytes(info.totalBytes)}'
                          : '远程订阅：${group.name}',
                      style: Theme.of(context)
                          .textTheme
                          .labelLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (days != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: days <= 3
                            ? scheme.errorContainer
                            : scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        days < 0 ? '已到期' : '剩 $days 天',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: days <= 3
                              ? scheme.error
                              : scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  if (onRefresh != null) ...[
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        iconSize: 18,
                        tooltip: '刷新订阅',
                        onPressed: isUpdating ? null : onRefresh,
                        icon: isUpdating
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.refresh_rounded),
                      ),
                    ),
                  ],
                ],
              ),
              if (info != null && info.totalBytes > 0) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: info.usageRatio,
                    minHeight: 5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NodeCard extends StatelessWidget {
  const _NodeCard({
    required this.node,
    required this.relayNode,
    required this.selected,
    required this.onSelect,
    required this.onEdit,
    required this.onShare,
    required this.onDelete,
  });

  final ProxyNode node;
  final ProxyNode? relayNode;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onEdit;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final delay = node.latencyMs ?? node.tcpPingMs;
    final isRealUrlTest = node.latencyMs != null;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected
              ? scheme.primary
              : scheme.outlineVariant.withValues(alpha: 0.45),
          width: selected ? 1.8 : 1,
        ),
      ),
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.28)
          : Theme.of(context).cardTheme.color,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          child: Row(
            children: [
              // Active indicator bar
              Container(
                width: 4,
                height: 44,
                decoration: BoxDecoration(
                  color: selected ? scheme.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: node.protocol.badgeColor
                                .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            node.protocol.displayName,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: node.protocol.badgeColor,
                            ),
                          ),
                        ),
                        if (node.tls == TlsSecurityType.reality) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.tertiaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'REALITY',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: scheme.onTertiaryContainer,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            node.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      relayNode != null
                          ? '🔗 ${relayNode!.name} ➔ ${node.endpointSummary}'
                          : '${node.endpointSummary} · ${node.transport.displayName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: relayNode != null
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatLatency(delay),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: MifanTheme.latencyColor(delay, context),
                    ),
                  ),
                  if (delay != null)
                    Text(
                      isRealUrlTest ? 'URL' : 'TCP',
                      style: TextStyle(
                        fontSize: 9,
                        color: scheme.outline,
                      ),
                    ),
                ],
              ),
              PopupMenuButton<String>(
                iconSize: 20,
                onSelected: (v) {
                  switch (v) {
                    case 'edit':
                      onEdit();
                    case 'share':
                      onShare();
                    case 'delete':
                      onDelete();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('编辑节点 / 链式代理')),
                  PopupMenuItem(value: 'share', child: Text('分享二维码 / 链接')),
                  PopupMenuItem(value: 'delete', child: Text('删除节点')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectionControlDock extends ConsumerWidget {
  const _ConnectionControlDock({required this.ui});
  final AppUiState ui;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(appStateProvider.notifier);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final isBusy = ui.connectionState == VpnConnectionState.connecting ||
        ui.connectionState == VpnConnectionState.disconnecting;

    final activeTitle = ui.activeGroup.isFullProfile
        ? ui.activeGroup.name
        : (ui.activeNode?.name ?? '未选择节点');

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isConnected
            ? scheme.primaryContainer.withValues(alpha: 0.65)
            : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isConnected
              ? scheme.primary.withValues(alpha: 0.5)
              : scheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        activeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _cycleRoutingPreset(ref),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surface.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          ui.data.routing.preset.shortName,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  isConnected
                      ? '↑ ${formatSpeed(ui.traffic.upBytesPerSec)}   ↓ ${formatSpeed(ui.traffic.downBytesPerSec)}  ·  ${ui.data.routing.dnsMode == DnsMode.fakeIp ? 'FakeIP' : 'Real-IP'}'
                      : '模式: ${ui.data.settings.takeoverMode.displayName} · 端口 ${ui.data.settings.mixedPort}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: isConnected ? scheme.error : scheme.primary,
              foregroundColor: isConnected ? scheme.onError : scheme.onPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: isBusy ? null : notifier.toggleConnect,
            icon: isBusy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    isConnected
                        ? Icons.power_settings_new_rounded
                        : Icons.play_arrow_rounded,
                  ),
            label: Text(
              isConnected ? '断开' : (isBusy ? '处理中' : '连接'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  void _cycleRoutingPreset(WidgetRef ref) {
    final current = ui.data.routing.preset;
    const values = RoutingPreset.values;
    final next = values[(values.indexOf(current) + 1) % values.length];
    ref
        .read(appStateProvider.notifier)
        .updateRouting(ui.data.routing.copyWith(preset: next));
  }
}
