import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/parser/node_display_cleaner.dart';
import '../../core/parser/profile_structure_parser.dart';
import '../../core/parser/uri_parser.dart';
import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/subscription_group.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/compact_search_field.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';
import '../../ui/local_profile_import.dart';
import '../chain_proxy/chain_proxy_screen.dart';
import '../node_editor/node_editor_screen.dart';
import '../node_editor/qr_share_sheet.dart';
import '../scanner/qr_scanner_screen.dart';
import 'dashboard_widgets.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  String _searchQuery = '';
  bool _searching = false;
  String? _syncedGroupId;
  bool? _syncedGlobalCollapsed;
  final Set<String> _expandedRegions = <String>{};

  void _syncRegionalExpansion({
    required String groupId,
    required bool globalCollapsed,
    required List<RegionalNodeBucket> buckets,
    required int totalNodeCount,
  }) {
    if (_syncedGroupId == groupId &&
        _syncedGlobalCollapsed == globalCollapsed) {
      return;
    }
    _syncedGroupId = groupId;
    _syncedGlobalCollapsed = globalCollapsed;
    _expandedRegions.clear();
    if (!globalCollapsed && buckets.isNotEmpty) {
      if (buckets.length == 1 || totalNodeCount <= 8) {
        for (final b in buckets) {
          _expandedRegions.add(b.key);
        }
      } else {
        _expandedRegions.add(buckets.first.key);
      }
    }
  }

  Future<void> _handleGlobalCollapseToggle(
    AppUiState ui,
    AppStateNotifier notifier,
    List<RegionalNodeBucket> buckets,
    int totalNodeCount,
  ) async {
    if (ui.activeGroup.isFullProfile) {
      await notifier.toggleDashboardNodesCollapsed();
      return;
    }
    final shouldCollapseAll = _expandedRegions.isNotEmpty;
    setState(() {
      _expandedRegions.clear();
      if (!shouldCollapseAll && buckets.isNotEmpty) {
        if (buckets.length == 1 || totalNodeCount <= 8) {
          for (final b in buckets) {
            _expandedRegions.add(b.key);
          }
        } else {
          _expandedRegions.add(buckets.first.key);
        }
      }
      _syncedGlobalCollapsed = shouldCollapseAll;
    });
    if (ui.data.settings.dashboardNodesCollapsed != shouldCollapseAll) {
      await notifier.updateSettings(
        ui.data.settings.copyWith(dashboardNodesCollapsed: shouldCollapseAll),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final liquidGlass = ui.data.settings.liquidGlassEnabled;
    final group = ui.activeGroup;
    final visibleGroups = ui.visibleGroups;
    final groupNodes = ui.activeGroupNodes;
    final q = _searchQuery.trim().toLowerCase();

    final filteredNodes = q.isEmpty
        ? groupNodes
        : groupNodes
            .where(
              (n) =>
                  n.name.toLowerCase().contains(q) ||
                  NodeDisplayCleaner.clean(n)
                      .fullCleanTitle
                      .toLowerCase()
                      .contains(q) ||
                  n.server.toLowerCase().contains(q) ||
                  n.protocol.displayName.toLowerCase().contains(q),
            )
            .toList();

    final selectedId = ui.isAutoFastestSelected ? null : ui.activeNode?.id;
    final regionBuckets = !group.isFullProfile
        ? NodeDisplayCleaner.groupByRegion(
            groupNodes,
            activeNodeId: selectedId,
          )
        : const <RegionalNodeBucket>[];

    if (!group.isFullProfile) {
      _syncRegionalExpansion(
        groupId: group.id,
        globalCollapsed: ui.data.settings.dashboardNodesCollapsed,
        buckets: regionBuckets,
        totalNodeCount: groupNodes.length,
      );
    }

    final packageSummary = NodeDisplayCleaner.extractSubscriptionSummary(
      group,
      ui.allPreviewNodesForGroup(group.id),
    );
    final isEffectivelyCollapsed = group.isFullProfile
        ? ui.data.settings.dashboardNodesCollapsed
        : (_expandedRegions.isEmpty && regionBuckets.isNotEmpty);

    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final hPad = isWide ? 24.0 : 16.0;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '搜索节点名称、地址或协议',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
                onChanged: (v) => setState(() => _searchQuery = v),
              )
            : isWide
                ? const Text('节点')
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8.5),
                          border: Border.all(
                            color: scheme.onSurface.withValues(alpha: 0.09),
                            width: 0.7,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.asset(
                            'assets/images/axiom_logo.png',
                            width: 28,
                            height: 28,
                          ),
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
          if (isWide && MediaQuery.sizeOf(context).width >= 900)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SizedBox(
                width: 214,
                child: CompactSearchField(
                  hintText: '搜索节点',
                  value: _searchQuery,
                  onChanged: (v) => setState(() {
                    _searchQuery = v;
                    _searching = v.trim().isNotEmpty;
                  }),
                  onClear: () => setState(() {
                    _searchQuery = '';
                    _searching = false;
                  }),
                ),
              ),
            )
          else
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
            tooltip: '延迟测速',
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
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'urltest',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.bolt_rounded),
                  title: Text('真连接测速 (HTTP 204)'),
                ),
              ),
              PopupMenuItem(
                value: 'tcpping',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.network_ping_rounded),
                  title: Text('TCP 握手测速'),
                ),
              ),
            ],
          ),
          PopupMenuButton<String>(
            tooltip: '导入或新建',
            icon: const Icon(Icons.add_rounded),
            onSelected: (value) async {
              switch (value) {
                case 'file':
                  await importLocalProfileWithDialog(context, ref);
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
                        builder: (_) => ChainProxyScreen(
                          initialGroupId: group.id,
                          allowGroupSelection: false,
                        ),
                      ),
                    );
                  }
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'file',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.upload_file_outlined),
                  title: Text('导入本地文件'),
                ),
              ),
              const PopupMenuItem(
                value: 'clipboard',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.content_paste_go_rounded),
                  title: Text('剪贴板导入'),
                ),
              ),
              if (Platform.isAndroid || Platform.isIOS)
                const PopupMenuItem(
                  value: 'qr',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.qr_code_scanner_rounded),
                    title: Text('扫码导入'),
                  ),
                ),
              const PopupMenuItem(
                value: 'paste_full',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.data_object_rounded),
                  title: Text('粘贴配置文本'),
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
                value: 'chain',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.link_rounded),
                  title: Text('新建链式代理'),
                ),
              ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          // 1. Clean Hero Connection Card + Exit IP Strip
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 10),
              child: HeroConnectionCard(
                ui: ui,
                liquidGlass: liquidGlass,
              ),
            ),
          ),

          // 2. Routing Preset & Selection Mode Controls (Node List mode)
          if (!group.isFullProfile)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 10),
                child: DashboardModeControlCard(
                  routingPreset: ui.data.routing.preset,
                  selectionMode: ui.effectiveNodeSelectionMode,
                  onRoutingPresetChanged: notifier.setRoutingPreset,
                  onSelectionModeChanged: notifier.setNodeSelectionMode,
                ),
              ),
            ),

          // 3. Multi-Subscription Group Picker Bar + Package Summary + Sort + Collapse Toggle
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 12),
              child: GroupPickerBar(
                activeGroup: group,
                nodeCount: groupNodes.length,
                groupCount: visibleGroups.length,
                collapsed: isEffectivelyCollapsed && !(_searching && q.isNotEmpty),
                packageSummary: packageSummary,
                onOpenPicker: () => _openGroupPicker(context, ui, notifier),
                onSortSelected: (mode) =>
                    notifier.setGroupSortMode(group.id, mode),
                onToggleCollapse: () => _handleGlobalCollapseToggle(
                  ui,
                  notifier,
                  regionBuckets,
                  groupNodes.length,
                ),
              ),
            ),
          ),

          // 4. Main Body: Search Results / Full Profile Groups / Plan B Regional Collapsible List
          if (_searching && q.isNotEmpty)
            _buildUnifiedNodeGridSliver(
              context: context,
              ui: ui,
              notifier: notifier,
              nodes: filteredNodes,
              includeAutoFastest: false,
              hPad: hPad,
              isWide: isWide,
            )
          else if (group.isFullProfile) ...[
            if (!ui.data.settings.dashboardNodesCollapsed)
              ..._buildFullProfilePolicySlivers(
                context: context,
                ui: ui,
                notifier: notifier,
                group: group,
                liquidGlass: liquidGlass,
                hPad: hPad,
                isWide: isWide,
              ),
          ] else if (groupNodes.isEmpty)
            _buildUnifiedNodeGridSliver(
              context: context,
              ui: ui,
              notifier: notifier,
              nodes: const [],
              includeAutoFastest: false,
              hPad: hPad,
              isWide: isWide,
            )
          else
            _buildRegionalNodeSliverList(
              context: context,
              ui: ui,
              notifier: notifier,
              buckets: regionBuckets,
              selectedNodeId: selectedId,
              hPad: hPad,
            ),

          SliverToBoxAdapter(child: SizedBox(height: isWide ? 28 : 112)),
        ],
      ),
    );
  }

  Widget _buildRegionalNodeSliverList({
    required BuildContext context,
    required AppUiState ui,
    required AppStateNotifier notifier,
    required List<RegionalNodeBucket> buckets,
    required String? selectedNodeId,
    required double hPad,
  }) {
    final activeGroup = ui.activeGroup;
    final showSrc = ui.data.settings.showNodeSource && activeGroup.isAggregated;
    final sourceNamesById = showSrc
        ? {for (final s in activeGroup.sources) s.id: s.name}
        : const <String, String>{};

    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: hPad),
      sliver: SliverList.separated(
        itemCount: buckets.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, idx) {
          final bucket = buckets[idx];
          final isExpanded = _expandedRegions.contains(bucket.key);
          return RegionalNodeSectionCard(
            bucket: bucket,
            expanded: isExpanded,
            selectedNodeId: selectedNodeId,
            testingNodeIds: ui.testingNodeIds,
            sourceNamesById: sourceNamesById,
            nodeListLayout: ui.data.settings.nodeListLayout,
            onToggleExpand: () {
              setState(() {
                if (isExpanded) {
                  _expandedRegions.remove(bucket.key);
                } else {
                  _expandedRegions.add(bucket.key);
                }
              });
            },
            onSelectNode: (node) => notifier.selectNode(node.id),
            onNodeContextMenu: (pos, node) =>
                _showNodeContextMenu(context, pos, node),
          );
        },
      ),
    );
  }

  void _openGroupPicker(
    BuildContext context,
    AppUiState ui,
    AppStateNotifier notifier,
  ) {
    final visible = ui.visibleGroups;
    if (visible.length <= 1) return;
    showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 440,
      builder: (_) => GroupPickerSheet(
        groups: visible,
        activeGroupId: ui.activeGroup.id,
        nodeCountOf: (id) => ui.nodesForGroup(id).length,
        onSelected: (id) => notifier.selectGroup(id),
      ),
    );
  }

  /// Full Profile policy groups rendered cleanly with uniform 2/3/4/5-column grid tiles.
  /// (Profile rules now live in the mode-aware Routing tab!)
  List<Widget> _buildFullProfilePolicySlivers({
    required BuildContext context,
    required AppUiState ui,
    required AppStateNotifier notifier,
    required SubscriptionGroup group,
    required bool liquidGlass,
    required double hPad,
    required bool isWide,
  }) {
    final structure = ProfileStructureParser.parse(group);
    final scheme = Theme.of(context).colorScheme;
    final liveGroupMap = {for (final pg in ui.proxyGroups) pg.name: pg};
    final groupNameSet = {for (final pg in structure.policyGroups) pg.name};
    final nodeByName = <String, ProxyNode>{
      for (final n in ui.activeGroupNodes) n.name: n,
    };
    final latencyByNodeName = <String, int>{
      for (final n in ui.activeGroupNodes)
        if ((n.latencyMs ?? n.tcpPingMs) != null)
          n.name: (n.latencyMs ?? n.tcpPingMs)!,
    };
    final sortedNodeRank = <String, int>{
      for (int i = 0; i < ui.activeGroupNodes.length; i++)
        ui.activeGroupNodes[i].name: i,
    };

    if (structure.policyGroups.isEmpty) {
      return [
        _buildUnifiedNodeGridSliver(
          context: context,
          ui: ui,
          notifier: notifier,
          nodes: ui.activeGroupNodes,
          includeAutoFastest: false,
          hPad: hPad,
          isWide: isWide,
        ),
      ];
    }

    return [
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: hPad),
        sliver: SliverList.separated(
          itemCount: structure.policyGroups.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, idx) {
            final pg = structure.policyGroups[idx];
            final live = liveGroupMap[pg.name];
            final currentSelected =
                (ui.connectionState == VpnConnectionState.connected &&
                        live != null &&
                        live.now.isNotEmpty)
                    ? (live.now == 'direct' ? 'DIRECT' : live.now)
                    : (group.selectedGroupOverrides[pg.name] ??
                        pg.defaultMember);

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
                    vertical: 2,
                  ),
                  title: Text(
                    pg.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      currentSelected,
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
                      padding: const EdgeInsets.fromLTRB(12, 2, 12, 14),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final orderedMembers = [...pg.members];
                          if (pg.isSelectable) {
                            for (final chained in ui.activeGroupNodes) {
                              if (chained.isChained &&
                                  chained.name != pg.name &&
                                  !orderedMembers.contains(chained.name)) {
                                orderedMembers.add(chained.name);
                              }
                            }
                          }
                          if (group.sortMode != NodeSortMode.defaultOrder) {
                            final origIdx = <String, int>{
                              for (int i = 0; i < orderedMembers.length; i++)
                                orderedMembers[i]: i,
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

                          final maxW = constraints.maxWidth;
                          final isSpacious = ui.data.settings.nodeListLayout ==
                              NodeListLayout.spacious;
                          final cols = isSpacious
                              ? 1
                              : (maxW >= 860 ? 4 : (maxW >= 560 ? 3 : 2));
                          const gap = 8.0;
                          final tileWidth =
                              ((maxW - gap * (cols - 1)) / cols)
                                  .floorToDouble()
                                  .clamp(110.0, maxW);

                          return Wrap(
                            spacing: gap,
                            runSpacing: gap,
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

                                    final tile = UnifiedNodeGridTile(
                                      width: tileWidth,
                                      label: member,
                                      customSubLabel: (isSpacious &&
                                              memberNode != null)
                                          ? memberNode.protocol.displayName
                                          : null,
                                      memberNode: memberNode,
                                      isPolicyGroup:
                                          groupNameSet.contains(member),
                                      selected: currentSelected == member,
                                      isTesting: isTestingMember,
                                      delayMs: memberDelay,
                                      nestedInCard: true,
                                      spacious: isSpacious,
                                      onTap: pg.isSelectable
                                          ? () {
                                              HapticFeedback.selectionClick();
                                              notifier.selectClashGroupProxy(
                                                pg.name,
                                                member,
                                              );
                                            }
                                          : null,
                                    );

                                    if (memberNode == null) return tile;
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
                                      child: tile,
                                    );
                                  },
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ];
  }

  /// Unified 2/3/4/5-column node grid for Node List groups and search results.
  Widget _buildUnifiedNodeGridSliver({
    required BuildContext context,
    required AppUiState ui,
    required AppStateNotifier notifier,
    required List<ProxyNode> nodes,
    required bool includeAutoFastest,
    required double hPad,
    required bool isWide,
  }) {
    if (nodes.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(28, 24, 28, isWide ? 36 : 120),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.hub_outlined,
                size: 52,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                _searchQuery.isNotEmpty ? '没有匹配的节点' : '暂无节点',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => _importFromClipboard(context),
                    icon: const Icon(Icons.content_paste_go_rounded, size: 18),
                    label: const Text('剪贴板导入'),
                  ),
                  if (Platform.isAndroid || Platform.isIOS)
                    FilledButton.tonalIcon(
                      onPressed: () => _openQrScanner(context),
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                      label: const Text('扫码导入'),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: () => _openRawTextImportDialog(context),
                      icon: const Icon(Icons.data_object_rounded, size: 18),
                      label: const Text('粘贴配置'),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => _openNodeEditor(context, null),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('手动新建'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final isAutoSelected = ui.isAutoFastestSelected;
    final selectedId = isAutoSelected ? null : ui.activeNode?.id;
    final activeGroup = ui.activeGroup;
    final showSrc = ui.data.settings.showNodeSource && activeGroup.isAggregated;
    final isSpacious =
        ui.data.settings.nodeListLayout == NodeListLayout.spacious;
    final sourceNamesById = showSrc
        ? {for (final s in activeGroup.sources) s.id: s.name}
        : const <String, String>{};

    if (isSpacious) {
      return SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: hPad),
        sliver: SliverList.separated(
          itemCount: nodes.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, idx) {
            final node = nodes[idx];
            final delay = node.latencyMs ?? node.tcpPingMs;
            final srcLabel = showSrc && node.sourceId != null
                ? sourceNamesById[node.sourceId]
                : null;
            final rawSub = srcLabel != null && srcLabel.isNotEmpty
                ? '$srcLabel · ${node.protocol.displayName}'
                : node.protocol.displayName;
            final tile = UnifiedNodeGridTile(
              width: double.infinity,
              label: node.name,
              customSubLabel: rawSub,
              memberNode: node,
              sourceLabel: srcLabel,
              selected: node.id == selectedId,
              isTesting: ui.testingNodeIds.contains(node.id),
              delayMs: delay,
              nestedInCard: false,
              showProtocolIcon: true,
              spacious: true,
              onTap: () {
                HapticFeedback.selectionClick();
                notifier.selectNode(node.id);
              },
            );
            return GestureDetector(
              onSecondaryTapUp: (d) =>
                  _showNodeContextMenu(context, d.globalPosition, node),
              onLongPressStart: (d) {
                HapticFeedback.mediumImpact();
                _showNodeContextMenu(context, d.globalPosition, node);
              },
              child: tile,
            );
          },
        ),
      );
    }

    final contentW =
        MediaQuery.sizeOf(context).width - (isWide ? 248.0 : 0.0) - hPad * 2;
    final cols = contentW >= 1120
        ? 5
        : (contentW >= 820 ? 4 : (contentW >= 540 ? 3 : 2));
    final totalCount = nodes.length + (includeAutoFastest ? 1 : 0);

    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: hPad),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisExtent: 58,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        itemCount: totalCount,
        itemBuilder: (context, idx) {
          if (includeAutoFastest && idx == 0) {
            return UnifiedNodeGridTile(
              width: double.infinity,
              label: '自动选择',
              selected: isAutoSelected,
              isTesting: false,
              isAutoFastest: true,
              nestedInCard: false,
              onTap: () {
                HapticFeedback.selectionClick();
                notifier.selectAutoFastest();
              },
            );
          }
          final node = nodes[includeAutoFastest ? idx - 1 : idx];
          final cleaned = NodeDisplayCleaner.clean(node);
          final delay = node.latencyMs ?? node.tcpPingMs;
          final srcLabel =
              showSrc && node.sourceId != null ? sourceNamesById[node.sourceId] : null;
          final tile = UnifiedNodeGridTile(
            width: double.infinity,
            label: cleaned.fullCleanTitle,
            customSubLabel: cleaned.buildSubtitle(sourceLabel: srcLabel),
            memberNode: node,
            sourceLabel: srcLabel,
            selected: node.id == selectedId,
            isTesting: ui.testingNodeIds.contains(node.id),
            delayMs: delay,
            nestedInCard: false,
            showProtocolIcon: true,
            onTap: () {
              HapticFeedback.selectionClick();
              notifier.selectNode(node.id);
            },
          );
          return GestureDetector(
            onSecondaryTapUp: (d) =>
                _showNodeContextMenu(context, d.globalPosition, node),
            onLongPressStart: (d) {
              HapticFeedback.mediumImpact();
              _showNodeContextMenu(context, d.globalPosition, node);
            },
            child: tile,
          );
        },
      ),
    );
  }

  static List<PopupMenuEntry<String>> _buildNodePopupMenuItems({
    bool isPolicyGroupChip = false,
    bool isChained = false,
  }) {
    return [
      if (isChained)
        const PopupMenuItem(
          value: 'chain_diag',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.troubleshoot_rounded, size: 19),
            title: Text('链式逐跳诊断'),
          ),
        ),
      const PopupMenuItem(
        value: 'urltest',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.bolt_rounded, size: 19),
          title: Text('测真连接延迟'),
        ),
      ),
      const PopupMenuItem(
        value: 'tcpping',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.network_ping_rounded, size: 19),
          title: Text('TCP 握手测速'),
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
          title: Text('二维码分享'),
        ),
      ),
      if (!isPolicyGroupChip) ...[
        const PopupMenuItem(
          value: 'edit',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.edit_outlined, size: 19),
            title: Text('编辑节点'),
          ),
        ),
        PopupMenuItem(
          value: 'delete',
          child: Builder(
            builder: (ctx) {
              final errColor = Theme.of(ctx).colorScheme.error;
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_outline, size: 19, color: errColor),
                title: Text('删除节点', style: TextStyle(color: errColor)),
              );
            },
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
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: _buildNodePopupMenuItems(
        isPolicyGroupChip: fullProfileGroupName != null && !node.isChained,
        isChained: node.isChained,
      ),
    );
    if (action != null && context.mounted) {
      await _handleNodeMenuAction(
        context,
        node,
        action,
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
      case 'chain_diag':
        if (context.mounted) {
          await showChainDiagnosisModal(context, chainedNode: node);
        }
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
        } else {
          await notifier.selectNode(node.id);
        }
        await notifier.connect();
      case 'copy_link':
        final uri = ShareUriParser.toShareUri(node);
        await Clipboard.setData(ClipboardData(text: uri));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              duration: Duration(seconds: 2),
              content: Text('已复制节点分享链接'),
            ),
          );
        }
      case 'share':
        await showAdaptiveModal<void>(
          context: context,
          desktopMaxWidth: 400,
          builder: (_) => QrShareSheet(node: node),
        );
      case 'edit':
        await _openNodeEditor(context, node);
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('删除节点'),
            content: Text('确认删除「${node.name}」？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('删除'),
              ),
            ],
          ),
        );
        if (ok == true) {
          await notifier.deleteNode(node.id);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('已删除节点')),
            );
          }
        }
    }
  }

  Future<void> _importFromClipboard(BuildContext context) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('剪贴板为空')),
        );
      }
      return;
    }
    final res = await ref.read(appStateProvider.notifier).importRawText(text);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.error ??
                (res.importedFullProfile
                    ? '已导入完整配置档 (${res.importedCount} 节点)'
                    : '已导入 ${res.importedCount} 个节点'),
          ),
        ),
      );
    }
  }

  Future<void> _openQrScanner(BuildContext context) async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const QrScannerScreen()),
    );
    if (scanned != null && scanned.trim().isNotEmpty && context.mounted) {
      final res =
          await ref.read(appStateProvider.notifier).importRawText(scanned);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.error ?? '扫码导入 ${res.importedCount} 个节点')),
        );
      }
    }
  }

  Future<void> _openNodeEditor(BuildContext context, ProxyNode? editing) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => NodeEditorScreen(initialNode: editing),
      ),
    );
  }

  Future<void> _openRawTextImportDialog(BuildContext context) async {
    final controller = TextEditingController();
    bool asFullProfile = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('导入配置 / 订阅'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    hintText:
                        '粘贴订阅 URL / Clash YAML / sing-box JSON 或节点链接',
                  ),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('作为完整配置档运行'),
                  value: asFullProfile,
                  onChanged: (v) => setLocal(() => asFullProfile = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                Navigator.pop(ctx, false);
                await importLocalProfileWithDialog(context, ref);
              },
              icon: const Icon(Icons.upload_file_outlined, size: 17),
              label: const Text('选择文件'),
            ),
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
                      ? '已导入完整配置档 (${res.importedCount} 节点)'
                      : '已导入 ${res.importedCount} 个节点'),
            ),
          ),
        );
      }
    }
  }
}
