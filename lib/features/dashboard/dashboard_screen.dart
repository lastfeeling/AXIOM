import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/parser/profile_structure_parser.dart';
import '../../core/parser/uri_parser.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../../models/telemetry.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';
import '../chain_proxy/chain_proxy_screen.dart';
import '../node_editor/node_editor_screen.dart';
import '../node_editor/qr_share_sheet.dart';
import '../scanner/qr_scanner_screen.dart';
import '../subscriptions/subscriptions_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  String _searchQuery = '';
  bool _searching = false;

  // Full-profile offline inspector state: 0 = Policy Groups, 1 = Rules list
  int _fullProfileViewTab = 0;
  String _ruleTargetFilter = 'ALL';
  String _ruleSearchQuery = '';

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final liquidGlass = ui.data.settings.liquidGlassEnabled;
    final group = ui.activeGroup;
    final groupNodes = ui.activeGroupNodes;
    final allNodesById = {for (final n in ui.data.nodes) n.id: n};
    final q = _searchQuery.trim().toLowerCase();

    final filteredNodes = q.isEmpty
        ? groupNodes
        : groupNodes
            .where(
              (n) =>
                  n.name.toLowerCase().contains(q) ||
                  n.server.toLowerCase().contains(q) ||
                  n.protocol.displayName.toLowerCase().contains(q),
            )
            .toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '搜索节点名称、地址或协议...',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  filled: false,
                ),
                onChanged: (v) => setState(() => _searchQuery = v),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.asset(
                      'assets/images/axiom_logo.png',
                      width: 28,
                      height: 28,
                    ),
                  ),
                  const SizedBox(width: 9),
                  const Text(
                    'AXIOM',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.4,
                    ),
                  ),
                ],
              ),
        actions: [
          IconButton(
            tooltip: _searching ? '关闭搜索' : '搜索节点',
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                if (!_searching) _searchQuery = '';
              });
            },
          ),
          PopupMenuButton<String>(
            tooltip: '测速与分组排序',
            icon: ui.isTestingLatency
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.bolt_rounded),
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
                case 'sort_default':
                  await notifier.setGroupSortMode(
                    group.id,
                    NodeSortMode.defaultOrder,
                  );
                case 'sort_latency':
                  await notifier.setGroupSortMode(
                    group.id,
                    NodeSortMode.latency,
                  );
                case 'sort_name':
                  await notifier.setGroupSortMode(
                    group.id,
                    NodeSortMode.name,
                  );
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'urltest',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.bolt_rounded),
                  title: Text('分组真连接测速 (测完自动排序)'),
                ),
              ),
              const PopupMenuItem(
                value: 'tcpping',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.network_ping_rounded),
                  title: Text('快速 TCP 握手测速'),
                ),
              ),
              const PopupMenuDivider(),
              CheckedPopupMenuItem(
                value: 'sort_default',
                checked: group.sortMode == NodeSortMode.defaultOrder,
                child: const Text('排序：默认顺序'),
              ),
              CheckedPopupMenuItem(
                value: 'sort_latency',
                checked: group.sortMode == NodeSortMode.latency,
                child: const Text('排序：按延迟升序'),
              ),
              CheckedPopupMenuItem(
                value: 'sort_name',
                checked: group.sortMode == NodeSortMode.name,
                child: const Text('排序：按名称 A-Z'),
              ),
            ],
          ),
          PopupMenuButton<String>(
            tooltip: '导入或新建',
            icon: const Icon(Icons.add_rounded),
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
                case 'subs':
                  if (context.mounted) {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SubscriptionsScreen(),
                      ),
                    );
                  }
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
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'clipboard',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.content_paste_go_rounded),
                  title: Text('从剪贴板一键导入'),
                ),
              ),
              if (Platform.isAndroid || Platform.isIOS)
                const PopupMenuItem(
                  value: 'qr',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.qr_code_scanner_rounded),
                    title: Text('扫描二维码 / 相册识图'),
                  ),
                ),
              const PopupMenuItem(
                value: 'subs',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.cloud_sync_outlined),
                  title: Text('管理远程订阅 / 配置档'),
                ),
              ),
              const PopupMenuItem(
                value: 'manual',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit_note_rounded),
                  title: Text('手动新建节点'),
                ),
              ),
              const PopupMenuItem(
                value: 'paste_full',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.data_object_rounded),
                  title: Text('导入 Clash YAML / sing-box JSON'),
                ),
              ),
              const PopupMenuItem(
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
          const SizedBox(width: 4),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          // 1. Modern Hero Connection Card
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: _HeroConnectionCard(
                ui: ui,
                liquidGlass: liquidGlass,
              ),
            ),
          ),

          // 2. Group Switcher + Subscriptions Manager Shortcut
          SliverToBoxAdapter(
            child: SizedBox(
              height: 44,
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                scrollDirection: Axis.horizontal,
                children: [
                  for (final g in ui.data.groups) ...[
                    ChoiceChip(
                      selected: g.id == group.id,
                      showCheckmark: false,
                      avatar: g.isFullProfile
                          ? Icon(
                              Icons.layers_rounded,
                              size: 15,
                              color: g.id == group.id
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).colorScheme.outline,
                            )
                          : null,
                      label: Text(
                        g.isFullProfile
                            ? g.name
                            : '${g.name} (${ui.nodesForGroup(g.id).length})',
                      ),
                      onSelected: (_) {
                        setState(() {
                          _ruleTargetFilter = 'ALL';
                          _ruleSearchQuery = '';
                        });
                        notifier.selectGroup(g.id);
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),

          // 2.5 Per-Group Sort Mode Bar (默认 / 按延迟 / 按名称 + 一键真延迟测速自动排序)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
              child: Row(
                children: [
                  Icon(
                    Icons.swap_vert_rounded,
                    size: 16,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final mode in NodeSortMode.values) ...[
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                showCheckmark: false,
                                label: Text(
                                  mode.shortLabel,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                selected: group.sortMode == mode,
                                onSelected: (_) {
                                  HapticFeedback.selectionClick();
                                  notifier.setGroupSortMode(group.id, mode);
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (!group.isFullProfile && filteredNodes.isNotEmpty)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                      onPressed: ui.isTestingLatency
                          ? null
                          : () async {
                              final note =
                                  await notifier.runUrlTestForActiveGroup();
                              if (note != null && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(note)),
                                );
                              }
                            },
                      icon: ui.isTestingLatency
                          ? const SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.bolt_rounded, size: 16),
                      label: const Text(
                        '测真延迟',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // 3. Inline Subscription Traffic & Expiry Card
          if (group.trafficInfo != null || group.isRemote)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                child: _SubscriptionTrafficBanner(
                  group: group,
                  liquidGlass: liquidGlass,
                  isUpdating: ui.isUpdatingSubscription,
                  onRefresh: group.isRemote
                      ? () async {
                          try {
                            final count =
                                await notifier.refreshSubscription(group.id);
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
              ),
            ),

          // 4. Main Content: Offline-Ready Full Profile Rules & Groups OR Node Cards
          if (group.isFullProfile)
            ..._buildFullProfileSlivers(
              context,
              ui,
              notifier,
              group,
              liquidGlass,
            )
          else
            _buildNodeListSliver(
              context,
              ui,
              notifier,
              filteredNodes,
              allNodesById,
              liquidGlass,
            ),

          // Bottom breathing space so scrolled cards float smoothly under the Liquid Glass Droplet Bar
          const SliverToBoxAdapter(child: SizedBox(height: 112)),
        ],
      ),
    );
  }

  List<Widget> _buildFullProfileSlivers(
    BuildContext context,
    AppUiState ui,
    AppStateNotifier notifier,
    SubscriptionGroup group,
    bool liquidGlass,
  ) {
    final structure = ProfileStructureParser.parse(group);
    final liveGroupMap = {for (final pg in ui.proxyGroups) pg.name: pg};
    final scheme = Theme.of(context).colorScheme;
    final groupNodes = ui.activeGroupNodes;
    final nodeByName = <String, ProxyNode>{
      for (final n in groupNodes) n.name: n,
    };
    final sortedNodeRank = <String, int>{
      for (int i = 0; i < groupNodes.length; i++) groupNodes[i].name: i,
    };
    final latencyByNodeName = <String, int?>{
      for (final n in groupNodes) n.name: (n.latencyMs ?? n.tcpPingMs),
    };
    final q = _searchQuery.trim().toLowerCase();
    final fullProfileFilteredNodes = q.isEmpty
        ? groupNodes
        : groupNodes
            .where(
              (n) =>
                  n.name.toLowerCase().contains(q) ||
                  n.server.toLowerCase().contains(q) ||
                  n.protocol.displayName.toLowerCase().contains(q),
            )
            .toList();
    final allNodesById = {for (final n in ui.data.nodes) n.id: n};

    // Collect distinct rule targets for quick filtering
    final topTargets = structure.ruleCountByTarget.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final filteredRules = structure.rules.where((r) {
      if (_ruleTargetFilter != 'ALL' && r.target != _ruleTargetFilter) {
        return false;
      }
      if (_ruleSearchQuery.trim().isEmpty) return true;
      final q = _ruleSearchQuery.toLowerCase();
      return r.payload.toLowerCase().contains(q) ||
          r.target.toLowerCase().contains(q) ||
          r.type.toLowerCase().contains(q);
    }).toList();

    final groupNameSet = structure.policyGroups.map((g) => g.name).toSet();

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LiquidGlassCard(
                liquidGlass: liquidGlass,
                borderRadius: 16,
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.layers_rounded, color: scheme.primary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '完整配置档 (${group.rawFormat.displayName})',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${structure.policyGroups.length} 个策略组 · ${structure.rules.length} 条分流规则（未连接可预选与测真延迟）',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                      onPressed: ui.isTestingLatency
                          ? null
                          : () async {
                              final note =
                                  await notifier.runUrlTestForActiveGroup();
                              if (note != null && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(note)),
                                );
                              }
                            },
                      icon: ui.isTestingLatency
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.bolt_rounded, size: 16),
                      label: const Text(
                        '测真延迟',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: 0,
                      icon: const Icon(Icons.account_tree_rounded, size: 16),
                      label: Text('策略组 (${structure.policyGroups.length})'),
                    ),
                    ButtonSegment(
                      value: 2,
                      icon: const Icon(Icons.bolt_rounded, size: 16),
                      label: Text('节点 (${ui.activeGroupNodes.length})'),
                    ),
                    ButtonSegment(
                      value: 1,
                      icon: const Icon(Icons.rule_folder_rounded, size: 16),
                      label: Text('分流规则 (${structure.rules.length})'),
                    ),
                  ],
                  selected: {_fullProfileViewTab},
                  onSelectionChanged: (s) =>
                      setState(() => _fullProfileViewTab = s.first),
                ),
              ),
            ],
          ),
        ),
      ),

      // Sub-tab 0: Policy Groups with immediate offline/online node selection + live latency badges!
      if (_fullProfileViewTab == 0)
        if (structure.policyGroups.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  '该配置档未包含可切换策略组',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            sliver: SliverList.separated(
              itemCount: structure.policyGroups.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, idx) {
                final pg = structure.policyGroups[idx];
                final live = liveGroupMap[pg.name];
                final currentSelected = (ui.connectionState ==
                            VpnConnectionState.connected &&
                        live != null &&
                        live.now.isNotEmpty)
                    ? (live.now == 'direct' ? 'DIRECT' : live.now)
                    : (group.selectedGroupOverrides[pg.name] ??
                        pg.defaultMember);
                final matchedRules = structure.ruleCountByTarget[pg.name] ?? 0;

                return LiquidGlassCard(
                  liquidGlass: liquidGlass,
                  borderRadius: 18,
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      dividerColor: Colors.transparent,
                    ),
                    child: ExpansionTile(
                      initiallyExpanded: idx < 2,
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              pg.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          if (matchedRules > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.secondaryContainer
                                    .withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '$matchedRules 条规则',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSecondaryContainer,
                                ),
                              ),
                            ),
                        ],
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          '${pg.type} · 当前选中: $currentSelected',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Builder(
                              builder: (context) {
                                final orderedMembers = [...pg.members];
                                if (group.sortMode !=
                                    NodeSortMode.defaultOrder) {
                                  final origIdx = <String, int>{
                                    for (int i = 0; i < pg.members.length; i++)
                                      pg.members[i]: i,
                                  };
                                  orderedMembers.sort((a, b) {
                                    final ra = sortedNodeRank[a];
                                    final rb = sortedNodeRank[b];
                                    if (ra == null && rb == null) {
                                      return (origIdx[a] ?? 0)
                                          .compareTo(origIdx[b] ?? 0);
                                    }
                                    if (ra == null) return -1;
                                    if (rb == null) return 1;
                                    return ra.compareTo(rb);
                                  });
                                }

                                return Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final member in orderedMembers)
                                      Builder(
                                        builder: (context) {
                                          final memberNode = nodeByName[member];
                                          final isTestingMember = memberNode !=
                                                  null &&
                                              ui.testingNodeIds
                                                  .contains(memberNode.id);
                                          final memberDelay =
                                              latencyByNodeName[member];

                                          final chip = ChoiceChip(
                                            label: isTestingMember
                                                ? Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Text(member),
                                                      const SizedBox(width: 6),
                                                      const SizedBox(
                                                        width: 11,
                                                        height: 11,
                                                        child:
                                                            CircularProgressIndicator(
                                                          strokeWidth: 1.8,
                                                        ),
                                                      ),
                                                    ],
                                                  )
                                                : (memberDelay == null
                                                    ? Text(member)
                                                    : Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          Text(member),
                                                          const SizedBox(
                                                            width: 5,
                                                          ),
                                                          Text(
                                                            formatLatency(
                                                              memberDelay,
                                                            ),
                                                            style: TextStyle(
                                                              fontSize: 11,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              color: MifanTheme
                                                                  .latencyColor(
                                                                memberDelay,
                                                                context,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      )),
                                            selected: currentSelected == member,
                                            onSelected: pg.isSelectable
                                                ? (_) {
                                                    HapticFeedback
                                                        .selectionClick();
                                                    notifier
                                                        .selectClashGroupProxy(
                                                      pg.name,
                                                      member,
                                                    );
                                                  }
                                                : null,
                                          );

                                          if (memberNode == null) return chip;
                                          return GestureDetector(
                                            onSecondaryTapUp: (d) =>
                                                _showNodeContextMenu(
                                              context,
                                              d.globalPosition,
                                              memberNode,
                                              fullProfileGroupName: pg.name,
                                            ),
                                            onLongPressStart: (d) {
                                              HapticFeedback.mediumImpact();
                                              _showNodeContextMenu(
                                                context,
                                                d.globalPosition,
                                                memberNode,
                                                fullProfileGroupName: pg.name,
                                              );
                                            },
                                            child: chip,
                                          );
                                        },
                                      ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          )
      else if (_fullProfileViewTab == 2)
        _buildNodeListSliver(
          context,
          ui,
          notifier,
          fullProfileFilteredNodes,
          allNodesById,
          liquidGlass,
        )
      else ...[
        // Sub-tab 1: Full Profile Rules Viewer & Filter
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: '搜索域名、GeoSite、IP 或目标分组...',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _ruleSearchQuery = v),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      ChoiceChip(
                        label: Text('全部 (${structure.rules.length})'),
                        selected: _ruleTargetFilter == 'ALL',
                        onSelected: (_) =>
                            setState(() => _ruleTargetFilter = 'ALL'),
                      ),
                      const SizedBox(width: 6),
                      for (final entry in topTargets.take(10)) ...[
                        ChoiceChip(
                          label: Text('${entry.key} (${entry.value})'),
                          selected: _ruleTargetFilter == entry.key,
                          onSelected: (_) =>
                              setState(() => _ruleTargetFilter = entry.key),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.separated(
            itemCount: filteredRules.length > 200 ? 200 : filteredRules.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (context, idx) {
              final r = filteredRules[idx];
              final canPickTarget = groupNameSet.contains(r.target);
              return LiquidGlassCard(
                liquidGlass: liquidGlass,
                borderRadius: 14,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                onTap: canPickTarget
                    ? () {
                        setState(() => _fullProfileViewTab = 0);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            duration: const Duration(seconds: 2),
                            content: Text('已切换至策略组，可直接为「${r.target}」选择节点'),
                          ),
                        );
                      }
                    : null,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest
                            .withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        r.type,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        r.payload,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: r.target.toUpperCase() == 'DIRECT'
                            ? const Color(0xFF10B981).withValues(alpha: 0.16)
                            : (r.target.toUpperCase().contains('REJECT')
                                ? scheme.error.withValues(alpha: 0.16)
                                : scheme.primary.withValues(alpha: 0.16)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        r.target,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: r.target.toUpperCase() == 'DIRECT'
                              ? const Color(0xFF10B981)
                              : (r.target.toUpperCase().contains('REJECT')
                                  ? scheme.error
                                  : scheme.primary),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    ];
  }

  Widget _buildNodeListSliver(
    BuildContext context,
    AppUiState ui,
    AppStateNotifier notifier,
    List<ProxyNode> nodes,
    Map<String, ProxyNode> allNodesById,
    bool liquidGlass,
  ) {
    if (nodes.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 120),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.hub_outlined,
                size: 56,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                _searchQuery.isNotEmpty ? '没有匹配的节点' : '当前分组还没有节点',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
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
                  if (Platform.isAndroid || Platform.isIOS)
                    FilledButton.tonalIcon(
                      onPressed: () => _openQrScanner(context),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: const Text('扫码导入'),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: () => _openRawTextImportDialog(context),
                      icon: const Icon(Icons.data_object_rounded),
                      label: const Text('粘贴配置 / 订阅'),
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
    final isDesktopGrid = MediaQuery.sizeOf(context).width >= 960;
    if (isDesktopGrid) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 480,
            mainAxisExtent: 74,
            crossAxisSpacing: 12,
            mainAxisSpacing: 10,
          ),
          itemCount: nodes.length,
          itemBuilder: (context, idx) {
            final node = nodes[idx];
            return _NodeGlassCard(
              node: node,
              relayNode: node.detourNodeId != null
                  ? allNodesById[node.detourNodeId]
                  : null,
              selected: node.id == selectedId,
              isTestingSingleNode: ui.testingNodeIds.contains(node.id),
              liquidGlass: liquidGlass,
              onSelect: () {
                HapticFeedback.selectionClick();
                notifier.selectNode(node.id);
              },
              onContextMenuAt: (pos) =>
                  _showNodeContextMenu(context, pos, node),
              onMenuAction: (action) =>
                  _handleNodeMenuAction(context, node, action),
            );
          },
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      sliver: SliverList.separated(
        itemCount: nodes.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, idx) {
          final node = nodes[idx];
          return _NodeGlassCard(
            node: node,
            relayNode: node.detourNodeId != null
                ? allNodesById[node.detourNodeId]
                : null,
            selected: node.id == selectedId,
            isTestingSingleNode: ui.testingNodeIds.contains(node.id),
            liquidGlass: liquidGlass,
            onSelect: () {
              HapticFeedback.selectionClick();
              notifier.selectNode(node.id);
            },
            onContextMenuAt: (pos) =>
                _showNodeContextMenu(context, pos, node),
            onMenuAction: (action) =>
                _handleNodeMenuAction(context, node, action),
          );
        },
      ),
    );
  }

  static List<PopupMenuEntry<String>> _buildNodePopupMenuItems({
    bool isPolicyGroupChip = false,
  }) {
    return [
      const PopupMenuItem(
        value: 'urltest',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.bolt_rounded, size: 19),
          title: Text('测真连接延迟 (HTTP 204)'),
        ),
      ),
      const PopupMenuItem(
        value: 'tcpping',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.network_ping_rounded, size: 19),
          title: Text('快速 TCP 握手测速'),
        ),
      ),
      const PopupMenuItem(
        value: 'connect_now',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.play_circle_outline_rounded, size: 19),
          title: Text('选中并立即连接'),
        ),
      ),
      const PopupMenuDivider(),
      const PopupMenuItem(
        value: 'copy_link',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.copy_rounded, size: 19),
          title: Text('复制分享链接'),
        ),
      ),
      const PopupMenuItem(
        value: 'share',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.qr_code_rounded, size: 19),
          title: Text('分享二维码'),
        ),
      ),
      if (!isPolicyGroupChip) ...[
        const PopupMenuItem(
          value: 'edit',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.edit_outlined, size: 19),
            title: Text('编辑节点 / 链式代理'),
          ),
        ),
        const PopupMenuItem(
          value: 'duplicate',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.control_point_duplicate_rounded, size: 19),
            title: Text('克隆节点副本'),
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'delete',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.delete_outline_rounded,
              size: 19,
              color: Color(0xFFEF4444),
            ),
            title: Text(
              '删除节点',
              style: TextStyle(color: Color(0xFFEF4444)),
            ),
          ),
        ),
      ],
    ];
  }

  Future<void> _showNodeContextMenu(
    BuildContext context,
    Offset globalPosition,
    ProxyNode node, {
    String? fullProfileGroupName,
  }) async {
    final overlay =
        Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        globalPosition & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: _buildNodePopupMenuItems(
        isPolicyGroupChip: fullProfileGroupName != null,
      ),
    );
    if (selected != null && context.mounted) {
      await _handleNodeMenuAction(
        context,
        node,
        selected,
        fullProfileGroupName: fullProfileGroupName,
      );
    }
  }

  Future<void> _handleNodeMenuAction(
    BuildContext context,
    ProxyNode node,
    String action, {
    String? fullProfileGroupName,
  }) async {
    final notifier = ref.read(appStateProvider.notifier);
    switch (action) {
      case 'urltest':
        final msg = await notifier.runUrlTestForSingleNode(node.id);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(msg),
            ),
          );
        }
      case 'tcpping':
        final msg = await notifier.runTcpPingForSingleNode(node.id);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(msg),
            ),
          );
        }
      case 'connect_now':
        if (fullProfileGroupName != null) {
          await notifier.selectClashGroupProxy(fullProfileGroupName, node.name);
          if (ref.read(appStateProvider).connectionState !=
              VpnConnectionState.connected) {
            await notifier.connect();
          }
        } else {
          await notifier.selectAndConnectNode(node.id);
        }
      case 'copy_link':
        final uri = ShareUriParser.toShareUri(node);
        await Clipboard.setData(ClipboardData(text: uri));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已复制「${node.name}」分享链接')),
          );
        }
      case 'share':
        if (context.mounted) {
          _showQrShare(context, node);
        }
      case 'edit':
        if (context.mounted) {
          await _openNodeEditor(context, node);
        }
      case 'duplicate':
        final copy = await notifier.duplicateNode(node.id);
        if (copy != null && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已克隆节点：${copy.name}')),
          );
        }
      case 'delete':
        await notifier.deleteNode(node.id);
    }
  }

  Future<void> _importFromClipboard(BuildContext context) async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('剪贴板为空')));
      }
      return;
    }
    final res = await ref.read(appStateProvider.notifier).importRawText(text);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.error ?? '成功导入 ${res.importedCount} 个节点'),
      ),
    );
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
        content: Text(res.error ?? '扫码成功，导入 ${res.importedCount} 个节点'),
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
    bool asFullProfile = true;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('导入配置 / 链接'),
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
                        '粘贴订阅 URL / Clash YAML / sing-box JSON 或 vless:// 等分享链接',
                  ),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('作为完整配置档运行（保留原策略组与分流规则）'),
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

class _HeroConnectionCard extends ConsumerWidget {
  const _HeroConnectionCard({
    required this.ui,
    required this.liquidGlass,
  });

  final AppUiState ui;
  final bool liquidGlass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(appStateProvider.notifier);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final isBusy = ui.connectionState == VpnConnectionState.connecting ||
        ui.connectionState == VpnConnectionState.disconnecting;

    final activeTitle = ui.activeGroup.isFullProfile
        ? ui.activeDisplayNodeName
        : (ui.activeNode?.name ?? '未选择节点');

    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      highlighted: isConnected,
      enableBackdropBlur: true,
      borderRadius: 24,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isConnected
                            ? const Color(0xFF10B981)
                            : (isBusy
                                ? const Color(0xFFF59E0B)
                                : scheme.outline),
                        boxShadow: isConnected
                            ? [
                                BoxShadow(
                                  color: const Color(0xFF10B981)
                                      .withValues(alpha: 0.6),
                                  blurRadius: 8,
                                ),
                              ]
                            : null,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      ui.connectionState.displayName,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isConnected
                            ? const Color(0xFF10B981)
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () {
                        const values = RoutingPreset.values;
                        final next = values[
                            (values.indexOf(ui.data.routing.preset) + 1) %
                                values.length];
                        notifier.updateRouting(
                          ui.data.routing.copyWith(preset: next),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          ui.data.routing.preset.shortName,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ),
                    if (!Platform.isAndroid && !Platform.isIOS) ...[
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () {
                          const modes = [
                            InboundTakeoverMode.systemProxy,
                            InboundTakeoverMode.tun,
                            InboundTakeoverMode.proxyOnly,
                          ];
                          final nextMode = modes[
                              (modes.indexOf(ui.data.settings.takeoverMode) +
                                      1) %
                                  modes.length];
                          notifier.setTakeoverModeAndReconnectIfNeeded(
                            nextMode,
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.tertiary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            ui.data.settings.takeoverMode.shortLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: scheme.tertiary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  activeTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 6),
                if (isConnected)
                  RepaintBoundary(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final traffic = ref.watch(liveTrafficProvider);
                        return Text(
                          '↑ ${formatSpeed(traffic.upBytesPerSec)}   ↓ ${formatSpeed(traffic.downBytesPerSec)}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(fontWeight: FontWeight.w500),
                        );
                      },
                    ),
                  )
                else
                  Text(
                    '${ui.data.routing.dnsMode == DnsMode.fakeIp ? 'FakeIP' : 'Real-IP DNS'} · Mixed :${ui.data.settings.mixedPort}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // Glowing modern tactile connect toggle
          GestureDetector(
            onTap: isBusy
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    notifier.toggleConnect();
                  },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 62,
              height: 62,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isConnected
                      ? const [Color(0xFFEF4444), Color(0xFFDC2626)]
                      : [scheme.primary, scheme.tertiary],
                ),
                boxShadow: [
                  BoxShadow(
                    color: (isConnected ? const Color(0xFFEF4444) : scheme.primary)
                        .withValues(alpha: 0.38),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Center(
                child: isBusy
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        isConnected
                            ? Icons.power_settings_new_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubscriptionTrafficBanner extends StatelessWidget {
  const _SubscriptionTrafficBanner({
    required this.group,
    required this.liquidGlass,
    required this.isUpdating,
    this.onRefresh,
  });

  final SubscriptionGroup group;
  final bool liquidGlass;
  final bool isUpdating;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final info = group.trafficInfo;
    final days = info?.remainingDays;
    final scheme = Theme.of(context).colorScheme;

    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      borderRadius: 16,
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
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (days != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: (days <= 3 ? scheme.error : scheme.primary)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    days < 0 ? '已到期' : '剩 $days 天',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: days <= 3 ? scheme.error : scheme.primary,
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
    );
  }
}

class _NodeGlassCard extends StatelessWidget {
  const _NodeGlassCard({
    required this.node,
    required this.relayNode,
    required this.selected,
    required this.isTestingSingleNode,
    required this.liquidGlass,
    required this.onSelect,
    required this.onContextMenuAt,
    required this.onMenuAction,
  });

  final ProxyNode node;
  final ProxyNode? relayNode;
  final bool selected;
  final bool isTestingSingleNode;
  final bool liquidGlass;
  final VoidCallback onSelect;
  final ValueChanged<Offset> onContextMenuAt;
  final ValueChanged<String> onMenuAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final delay = node.latencyMs ?? node.tcpPingMs;
    final isRealUrlTest = node.latencyMs != null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapUp: (d) => onContextMenuAt(d.globalPosition),
      onLongPressStart: (d) {
        HapticFeedback.mediumImpact();
        onContextMenuAt(d.globalPosition);
      },
      child: LiquidGlassCard(
        liquidGlass: liquidGlass,
        highlighted: selected,
        borderRadius: 18,
        padding: const EdgeInsets.fromLTRB(12, 11, 4, 11),
        onTap: onSelect,
        child: Row(
          children: [
            Container(
              width: 4,
              height: 40,
              decoration: BoxDecoration(
                color: selected ? scheme.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color:
                              node.protocol.badgeColor.withValues(alpha: 0.16),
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
                            color: scheme.tertiary.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'REALITY',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: scheme.tertiary,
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
                            fontWeight: FontWeight.w700,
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
            if (isTestingSingleNode)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatLatency(delay),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: MifanTheme.latencyColor(delay, context),
                    ),
                  ),
                  if (delay != null)
                    Text(
                      isRealUrlTest ? 'URL' : 'TCP',
                      style: TextStyle(fontSize: 9.5, color: scheme.outline),
                    ),
                ],
              ),
            PopupMenuButton<String>(
              iconSize: 20,
              tooltip: '节点操作 (右键或长按卡片亦可唤出)',
              onSelected: onMenuAction,
              itemBuilder: (_) => _DashboardScreenState._buildNodePopupMenuItems(),
            ),
          ],
        ),
      ),
    );
  }
}
