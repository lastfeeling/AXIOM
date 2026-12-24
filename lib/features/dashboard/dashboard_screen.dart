import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/parser/node_display_cleaner.dart';
import '../../core/parser/profile_structure_parser.dart';
import '../../core/parser/uri_parser.dart';
import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/subscription_group.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/compact_search_field.dart';
import '../../ui/desktop_chrome.dart';
import '../../ui/local_profile_import.dart';
import '../../ui/motion_primitives.dart';
import '../../app/theme.dart';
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
  static final Expando<String> _nodeSearchIndex =
      Expando<String>('nodeSearchIndex');

  static String _searchKeyFor(ProxyNode n) {
    final cached = _nodeSearchIndex[n];
    if (cached != null) return cached;
    final cleaned = NodeDisplayCleaner.clean(n);
    final built =
        '${n.name}\n${cleaned.fullCleanTitle}\n${cleaned.regionName}\n${n.server}\n${n.protocol.displayName}'
            .toLowerCase();
    _nodeSearchIndex[n] = built;
    return built;
  }

  String _searchQuery = '';
  bool _searching = false;
  String? _syncedGroupId;
  bool? _syncedWide;
  final Set<String> _expandedRegions = <String>{};
  String? _syncedPolicyProfileId;
  final Set<String> _expandedPolicyGroups = <String>{};

  List<ProxyNode>? _memoBucketSourceNodes;
  String? _memoBucketActiveId;
  List<RegionalNodeBucket>? _memoRegionBuckets;

  void _syncPolicyGroupExpansion(
    String groupId,
    List<StaticPolicyGroup> policyGroups,
  ) {
    if (_syncedPolicyProfileId == groupId) return;
    _syncedPolicyProfileId = groupId;
    _expandedPolicyGroups.clear();
    for (var i = 0; i < policyGroups.length && i < 2; i++) {
      _expandedPolicyGroups.add(policyGroups[i].name);
    }
  }

  Future<void> _triggerGroupUrlTest(
    BuildContext context,
    AppStateNotifier notifier,
  ) async {
    final note = await notifier.runUrlTestForActiveGroup();
    if (note != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(note)),
      );
    }
  }

  void _syncRegionalExpansion({
    required String groupId,
    required List<RegionalNodeBucket> buckets,
    required int totalNodeCount,
    required bool isWide,
  }) {
    if (_syncedGroupId == groupId && _syncedWide == isWide) return;
    _syncedGroupId = groupId;
    _syncedWide = isWide;
    _expandedRegions.clear();
    if (buckets.isNotEmpty) {
      final expandAll = isWide
          ? totalNodeCount <= 24
          : (buckets.length == 1 || totalNodeCount <= 8);
      if (expandAll) {
        for (final b in buckets) {
          _expandedRegions.add(b.key);
        }
      } else {
        _expandedRegions.add(buckets.first.key);
      }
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
        : [
            for (final n in groupNodes)
              if (_searchKeyFor(n).contains(q)) n,
          ];

    final selectedId = ui.isAutoFastestSelected ? null : ui.activeNode?.id;
    late final List<RegionalNodeBucket> regionBuckets;
    if (group.isFullProfile) {
      regionBuckets = const <RegionalNodeBucket>[];
    } else if (identical(_memoBucketSourceNodes, groupNodes) &&
        _memoBucketActiveId == selectedId &&
        _memoRegionBuckets != null) {
      regionBuckets = _memoRegionBuckets!;
    } else {
      regionBuckets = NodeDisplayCleaner.groupByRegion(
        groupNodes,
        activeNodeId: selectedId,
      );
      _memoBucketSourceNodes = groupNodes;
      _memoBucketActiveId = selectedId;
      _memoRegionBuckets = regionBuckets;
    }

    final isWide = MediaQuery.sizeOf(context).width >= 720;

    if (!group.isFullProfile) {
      _syncRegionalExpansion(
        groupId: group.id,
        buckets: regionBuckets,
        totalNodeCount: groupNodes.length,
        isWide: isWide,
      );
    }

    final packageSummary = NodeDisplayCleaner.extractSubscriptionSummary(
      group,
      ui.allPreviewNodesForGroup(group.id),
    );
    final trafficInfo = group.aggregatedTrafficInfo ?? group.trafficInfo;
    final quotaRatio = (trafficInfo != null && trafficInfo.totalBytes > 0)
        ? trafficInfo.usageRatio
        : null;
    final hasAnyLatency = groupNodes.any(
      (n) => (n.latencyMs ?? n.tcpPingMs ?? 0) > 0,
    );
    final showRegionalInsideShell =
        !(_searching && q.isNotEmpty) &&
        !group.isFullProfile &&
        groupNodes.isNotEmpty;
    final showSrc = ui.data.settings.showNodeSource && group.isAggregated;
    final sourceNamesById = showSrc
        ? {for (final s in group.sources) s.id: s.name}
        : const <String, String>{};

    if (isWide) {
      return _buildDesktopWorkspace(
        context: context,
        ui: ui,
        notifier: notifier,
        group: group,
        visibleGroups: visibleGroups,
        groupNodes: groupNodes,
        filteredNodes: filteredNodes,
        regionBuckets: regionBuckets,
        selectedId: selectedId,
        packageSummary: packageSummary,
        hasAnyLatency: hasAnyLatency,
        showRegionalInsideShell: showRegionalInsideShell,
        sourceNamesById: sourceNamesById,
        liquidGlass: liquidGlass,
        q: q,
      );
    }

    const hPad = 16.0;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: AnimatedSwitcher(
          duration: const Duration(milliseconds: 175),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.centerLeft,
            children: [
              ...previousChildren,
              if (currentChild != null) currentChild,
            ],
          ),
          child: _searching
              ? TextField(
                  key: const ValueKey<String>('search_input'),
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: tr('Search nodes, host, or protocol'),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                  ),
                  onChanged: (v) => setState(() => _searchQuery = v),
                )
              : isWide
                  ? Text(
                      tr('Nodes'),
                      key: const ValueKey<String>('wide_title'),
                    )
                  : Row(
                      key: const ValueKey<String>('brand_title'),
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
        ),
        actions: [
          if (isWide && MediaQuery.sizeOf(context).width >= 900)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SizedBox(
                width: 214,
                child: CompactSearchField(
                  hintText: tr('Search nodes'),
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
              tooltip: _searching ? tr('Close search') : tr('Search nodes'),
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 160),
                transitionBuilder: (child, anim) => RotationTransition(
                  turns: Tween<double>(begin: 0.85, end: 1.0).animate(anim),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: Icon(
                  _searching ? Icons.close_rounded : Icons.search_rounded,
                  key: ValueKey<bool>(_searching),
                ),
              ),
              onPressed: () {
                setState(() {
                  _searching = !_searching;
                  if (!_searching) _searchQuery = '';
                });
              },
            ),
          IconButton(
            tooltip: tr('Test Latency'),
            icon: ui.isTestingLatency
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.speed_rounded),
            onPressed: ui.isTestingLatency
                ? null
                : () => _triggerGroupUrlTest(context, notifier),
          ),
          PopupMenuButton<String>(
            tooltip: tr('Import or Create'),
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
              PopupMenuItem(
                value: 'file',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.upload_file_outlined),
                  title: Text(tr('Import Local File')),
                ),
              ),
              PopupMenuItem(
                value: 'clipboard',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.content_paste_go_rounded),
                  title: Text(tr('Import URI')),
                ),
              ),
              if (Platform.isAndroid || Platform.isIOS)
                PopupMenuItem(
                  value: 'qr',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.qr_code_scanner_rounded),
                    title: Text(tr('Scan QR')),
                  ),
                ),
              PopupMenuItem(
                value: 'paste_full',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.data_object_rounded),
                  title: Text(tr('Paste Config')),
                ),
              ),
              PopupMenuItem(
                value: 'manual',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.edit_note_rounded),
                  title: Text(tr('Manual Node')),
                ),
              ),
              PopupMenuItem(
                value: 'chain',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.link_rounded),
                  title: Text(tr('New Chain Proxy')),
                ),
              ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          // 1. Expressive Hero Connection Card + Exit IP Strip
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 8),
              child: HeroConnectionCard(
                ui: ui,
                liquidGlass: liquidGlass,
              ),
            ),
          ),

          // 2. Compact Single-Row Routing Preset Bar (Node List mode)
          if (!group.isFullProfile)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 8),
                child: DashboardRoutingModeBar(
                  routingPreset: ui.data.routing.preset,
                  onRoutingPresetChanged: notifier.setRoutingPreset,
                ),
              ),
            ),

          // 3. Unified Node Shell Card (Group Picker + Quota + Strategy + Merged Regions)
          Builder(
            builder: (context) {
              final shellCard = UnifiedNodeShellCard(
                activeGroup: group,
                nodeCount: groupNodes.length,
                groupCount: visibleGroups.length,
                hasAnyLatency: hasAnyLatency,
                isTestingLatency: ui.isTestingLatency,
                packageSummary: packageSummary,
                quotaRatio: quotaRatio,
                showStrategyStrip: !group.isFullProfile,
                selectionMode: ui.isPreviewingOtherGroup
                    ? null
                    : ui.effectiveNodeSelectionMode,
                onSelectionModeChanged: notifier.setNodeSelectionMode,
                onOpenPicker: () => _openGroupPicker(context, ui, notifier),
                onSortSelected: (mode) =>
                    notifier.setGroupSortMode(group.id, mode),
                onQuickSpeedTest: () => _triggerGroupUrlTest(context, notifier),
                buckets: showRegionalInsideShell ? regionBuckets : const [],
                expandedRegions: _expandedRegions,
                selectedNodeId: selectedId,
                testingNodeIds: ui.testingNodeIds,
                sourceNamesById: sourceNamesById,
                nodeListLayout: ui.data.settings.nodeListLayout,
                onToggleRegion: (regionKey) {
                  setState(() {
                    if (_expandedRegions.contains(regionKey)) {
                      _expandedRegions.remove(regionKey);
                    } else {
                      _expandedRegions.add(regionKey);
                    }
                  });
                },
                onSelectNode: (node) => notifier.selectNode(node.id),
                onPickFastestNode: (node) async {
                  await notifier.selectNode(node.id);
                  if (context.mounted) {
                    final cleanName =
                        NodeDisplayCleaner.clean(node).fullCleanTitle;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          trArgs('Switched to fastest: {name}', {
                            'name': cleanName,
                          }),
                        ),
                      ),
                    );
                  }
                },
                onNodeContextMenu: (pos, node) =>
                    _showNodeContextMenu(context, pos, node),
              );
              if (shellCard.hasLargeExpandedBucket) {
                return shellCard.buildLazyCardSliver(
                  context: context,
                  hPad: hPad,
                );
              }
              return SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    hPad,
                    0,
                    hPad,
                    showRegionalInsideShell ? 0 : 10,
                  ),
                  child: shellCard,
                ),
              );
            },
          ),

          // 4. Fallback Body: Search Results / Full Profile Policy Groups / Empty State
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
            ),

          SliverToBoxAdapter(child: SizedBox(height: isWide ? 28 : 104)),
        ],
      ),
    );
  }

  Widget _buildDesktopWorkspace({
    required BuildContext context,
    required AppUiState ui,
    required AppStateNotifier notifier,
    required SubscriptionGroup group,
    required List<SubscriptionGroup> visibleGroups,
    required List<ProxyNode> groupNodes,
    required List<ProxyNode> filteredNodes,
    required List<RegionalNodeBucket> regionBuckets,
    required String? selectedId,
    required String packageSummary,
    required bool hasAnyLatency,
    required bool showRegionalInsideShell,
    required Map<String, String> sourceNamesById,
    required bool liquidGlass,
    required String q,
  }) {
    final dk = AxiomDesktopColors.of(context);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final effectiveSort = (!hasAnyLatency &&
            group.sortMode == NodeSortMode.latency)
        ? NodeSortMode.defaultOrder
        : group.sortMode;
    final screenWidth = MediaQuery.sizeOf(context).width;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Integrated 56dp Architectural Top Bar
          DesktopSheetTopBar(
            title: tr('Nodes'),
            leadingExtras: [
              Material(
                color: dk.subtleBg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: dk.border, width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: visibleGroups.length > 1
                      ? () => _openGroupPicker(context, ui, notifier)
                      : null,
                  hoverColor: dk.hoverBg,
                  child: SizedBox(
                    height: 32,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: screenWidth >= 1040 ? 180 : 120,
                            ),
                            child: Text(
                              displayGroupName(group),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: dk.ink,
                              ),
                            ),
                          ),
                          if (packageSummary.isNotEmpty &&
                              screenWidth >= 1020) ...[
                            const SizedBox(width: 8),
                            Text(
                              packageSummary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: dk.ink3,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                          if (visibleGroups.length > 1) ...[
                            const SizedBox(width: 5),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: dk.ink2,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (group.isRemote) ...[
                const SizedBox(width: 4),
                DesktopIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: tr('Update Subscription'),
                  onTap: ui.isUpdatingSubscription
                      ? null
                      : () async {
                          try {
                            final count =
                                await notifier.refreshSubscription(group.id);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    trArgs('Updated "{name}" ({count} nodes)', {
                                      'name': displayGroupName(group),
                                      'count': count,
                                    }),
                                  ),
                                ),
                              );
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    e.toString().replaceFirst('Bad state: ', ''),
                                  ),
                                ),
                              );
                            }
                          }
                        },
                ),
              ],
            ],
            trailing: [
              DesktopInlineSearch(
                hintText: tr('Search nodes...'),
                value: _searchQuery,
                width: screenWidth >= 1080 ? 220 : 165,
                onChanged: (v) => setState(() {
                  _searchQuery = v;
                  _searching = v.trim().isNotEmpty;
                }),
                onClear: () => setState(() {
                  _searchQuery = '';
                  _searching = false;
                }),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: tr('Test Latency'),
                child: DesktopActionButton(
                  label: tr('Ping'),
                  leadingWidget: ui.isTestingLatency
                      ? const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 1.8),
                        )
                      : null,
                  icon: ui.isTestingLatency ? null : Icons.speed_rounded,
                  onTap: ui.isTestingLatency
                      ? null
                      : () => _triggerGroupUrlTest(context, notifier),
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<String>(
                tooltip: tr('Import or Create'),
                onSelected: (value) async {
                  switch (value) {
                    case 'file':
                      await importLocalProfileWithDialog(context, ref);
                    case 'clipboard':
                      await _importFromClipboard(context);
                    case 'paste_full':
                      await _openRawTextImportDialog(context);
                    case 'manual':
                      await _openNodeEditor(context, null);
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
                  PopupMenuItem(
                    value: 'file',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.upload_file_outlined),
                      title: Text(tr('Import Local File')),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'clipboard',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.content_paste_go_rounded),
                      title: Text(tr('Import URI')),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'paste_full',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.data_object_rounded),
                      title: Text(tr('Paste Config')),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'manual',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.edit_note_rounded),
                      title: Text(tr('Manual Node')),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'chain',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.link_rounded),
                      title: Text(tr('New Chain Proxy')),
                    ),
                  ),
                ],
                child: AbsorbPointer(
                  child: DesktopActionButton(
                    label: tr('Import'),
                    icon: Icons.add_rounded,
                    onTap: () {},
                  ),
                ),
              ),
            ],
          ),

          // 2. Scrollable Architectural Command Deck + Control Strip + Precision Matrix
          Expanded(
            child: CustomScrollView(
              slivers: [
                // Full-bleed Command Deck with 6-layer Launch Actuator
                SliverToBoxAdapter(
                  child: HeroConnectionCard(
                    ui: ui,
                    liquidGlass: liquidGlass,
                  ),
                ),

                // Compact Single-Row Control Strip (Routing + Mode + Sort)
                SliverToBoxAdapter(
                  child: DesktopNodeControlStrip(
                    showRoutingAndStrategy: !group.isFullProfile,
                    routingPreset: ui.data.routing.preset,
                    onRoutingPresetChanged: notifier.setRoutingPreset,
                    selectionMode: ui.isPreviewingOtherGroup
                        ? null
                        : ui.effectiveNodeSelectionMode,
                    onSelectionModeChanged: notifier.setNodeSelectionMode,
                    sortMode: effectiveSort,
                    onSortSelected: (mode) =>
                        notifier.setGroupSortMode(group.id, mode),
                  ),
                ),

                // Precision Regional Node Matrix / Search / Full Profile / Empty State
                if (showRegionalInsideShell)
                  ...DesktopPrecisionNodeMatrix(
                    buckets: regionBuckets,
                    expandedRegions: _expandedRegions,
                    selectedNodeId: selectedId,
                    isConnected: isConnected,
                    testingNodeIds: ui.testingNodeIds,
                    sourceNamesById: sourceNamesById,
                    nodeListLayout: ui.data.settings.nodeListLayout,
                    onToggleRegion: (regionKey) {
                      setState(() {
                        if (_expandedRegions.contains(regionKey)) {
                          _expandedRegions.remove(regionKey);
                        } else {
                          _expandedRegions.add(regionKey);
                        }
                      });
                    },
                    onSelectNode: (node) => notifier.selectNode(node.id),
                    onDoubleTapNode: (node) async {
                      await notifier.selectNode(node.id);
                      if (!isConnected) {
                        await notifier.toggleConnect();
                      }
                    },
                    onPickFastestNode: (node) async {
                      await notifier.selectNode(node.id);
                      if (context.mounted) {
                        final cleanName =
                            NodeDisplayCleaner.clean(node).fullCleanTitle;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              trArgs('Switched to fastest: {name}', {
                                'name': cleanName,
                              }),
                            ),
                          ),
                        );
                      }
                    },
                    onNodeContextMenu: (pos, node) =>
                        _showNodeContextMenu(context, pos, node),
                  ).buildSlivers(context)
                else if (_searching && q.isNotEmpty)
                  _buildUnifiedNodeGridSliver(
                    context: context,
                    ui: ui,
                    notifier: notifier,
                    nodes: filteredNodes,
                    includeAutoFastest: false,
                    hPad: 24,
                    isWide: true,
                  )
                else if (group.isFullProfile) ...[
                  const SliverToBoxAdapter(child: SizedBox(height: 14)),
                  ..._buildFullProfilePolicySlivers(
                    context: context,
                    ui: ui,
                    notifier: notifier,
                    group: group,
                    liquidGlass: liquidGlass,
                    hPad: 24,
                    isWide: true,
                  ),
                ] else
                  _buildUnifiedNodeGridSliver(
                    context: context,
                    ui: ui,
                    notifier: notifier,
                    nodes: const [],
                    includeAutoFastest: false,
                    hPad: 24,
                    isWide: true,
                  ),

                const SliverToBoxAdapter(child: SizedBox(height: 28)),
              ],
            ),
          ),
        ],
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

    _syncPolicyGroupExpansion(group.id, structure.policyGroups);
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final isSpacious =
        ui.data.settings.nodeListLayout == NodeListLayout.spacious;
    final tileExtent =
        UnifiedNodeGridTile.preferredExtent(context, spacious: isSpacious);
    final innerW = (MediaQuery.sizeOf(context).width -
            (isWide ? 248.0 : 0.0) -
            hPad * 2 -
            24.0)
        .clamp(160.0, 4000.0);
    final cols = isSpacious
        ? 1
        : (innerW >= 860 ? 4 : (innerW >= 560 ? 3 : 2));
    const gap = 8.0;

    final slivers = <Widget>[];
    if (ui.isPreviewingOtherGroup) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 10),
          sliver: SliverToBoxAdapter(
            child: Material(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.activateFullProfileGroup(group.id);
                },
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline_rounded,
                        size: 19,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          tr('Use Profile'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    for (var idx = 0; idx < structure.policyGroups.length; idx++) {
      final pg = structure.policyGroups[idx];
      final expanded = _expandedPolicyGroups.contains(pg.name);
      final live = liveGroupMap[pg.name];
      final currentSelected =
          (ui.connectionState == VpnConnectionState.connected &&
                  !ui.isPreviewingOtherGroup &&
                  live != null &&
                  live.now.isNotEmpty)
              ? (live.now == 'direct' ? 'DIRECT' : live.now)
              : (group.selectedGroupOverrides[pg.name] ?? pg.defaultMember);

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
          for (int i = 0; i < orderedMembers.length; i++) orderedMembers[i]: i,
        };
        orderedMembers.sort((a, b) {
          final ra = sortedNodeRank[a];
          final rb = sortedNodeRank[b];
          if (ra == null && rb == null) {
            return (origIdx[a] ?? 0).compareTo(origIdx[b] ?? 0);
          }
          if (ra == null) return -1;
          if (rb == null) return 1;
          return ra.compareTo(rb);
        });
      }

      Widget buildMemberTile(String member) {
        final memberNode = nodeByName[member];
        final isTestingMember =
            memberNode != null && ui.testingNodeIds.contains(memberNode.id);
        final memberDelay = latencyByNodeName[member];

        final tile = UnifiedNodeGridTile(
          label: member,
          customSubLabel: (isSpacious && memberNode != null)
              ? memberNode.protocol.displayName
              : null,
          memberNode: memberNode,
          isPolicyGroup: groupNameSet.contains(member),
          selected: !ui.isPreviewingOtherGroup && currentSelected == member,
          isTesting: isTestingMember,
          delayMs: memberDelay,
          nestedInCard: true,
          spacious: isSpacious,
          onTap: pg.isSelectable
              ? () {
                  HapticFeedback.selectionClick();
                  notifier.selectClashGroupProxy(pg.name, member);
                }
              : null,
        );

        if (memberNode == null) return tile;
        return GestureDetector(
          onSecondaryTapUp: (d) => _showNodeContextMenu(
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
      }

      final headerWidget = Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() {
              if (_expandedPolicyGroups.contains(pg.name)) {
                _expandedPolicyGroups.remove(pg.name);
              } else {
                _expandedPolicyGroups.add(pg.name);
              }
            });
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        pg.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        currentSelected,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedRotation(
                  turns: expanded ? 0.0 : 0.5,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: Icon(
                    Icons.keyboard_arrow_up_rounded,
                    size: 22,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      final isLargeGroup =
          orderedMembers.length > UnifiedNodeShellCard.kLazySliverBucketThreshold;

      final List<Widget> groupInnerSlivers;
      if (!isLargeGroup) {
        Widget smallBody;
        if (cols == 1) {
          smallBody = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < orderedMembers.length; i++) ...[
                if (i > 0) const SizedBox(height: gap),
                SizedBox(
                  height: tileExtent,
                  child: buildMemberTile(orderedMembers[i]),
                ),
              ],
            ],
          );
        } else {
          final rows = <Widget>[];
          for (var start = 0; start < orderedMembers.length; start += cols) {
            if (rows.isNotEmpty) rows.add(const SizedBox(height: gap));
            final rowChildren = <Widget>[];
            for (var col = 0; col < cols; col++) {
              if (col > 0) rowChildren.add(const SizedBox(width: gap));
              final itemIdx = start + col;
              if (itemIdx < orderedMembers.length) {
                rowChildren.add(
                  Expanded(child: buildMemberTile(orderedMembers[itemIdx])),
                );
              } else {
                rowChildren.add(const Expanded(child: SizedBox.shrink()));
              }
            }
            rows.add(
              SizedBox(
                height: tileExtent,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: rowChildren,
                ),
              ),
            );
          }
          smallBody = Column(mainAxisSize: MainAxisSize.min, children: rows);
        }

        groupInnerSlivers = [
          SliverToBoxAdapter(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                headerWidget,
                AxiomCollapsibleSection(
                  key: ValueKey<String>('pg_${group.id}_${pg.name}'),
                  expanded: expanded,
                  itemCount: orderedMembers.length,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 14),
                    child: smallBody,
                  ),
                ),
              ],
            ),
          ),
        ];
      } else {
        groupInnerSlivers = [
          SliverToBoxAdapter(child: headerWidget),
          if (expanded)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 14),
              sliver: cols == 1
                  ? SliverFixedExtentList.builder(
                      itemExtent: tileExtent + gap,
                      itemCount: orderedMembers.length,
                      itemBuilder: (context, mIdx) => Padding(
                        padding: const EdgeInsets.only(bottom: gap),
                        child: buildMemberTile(orderedMembers[mIdx]),
                      ),
                    )
                  : SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisExtent: tileExtent,
                        crossAxisSpacing: gap,
                        mainAxisSpacing: gap,
                      ),
                      itemCount: orderedMembers.length,
                      itemBuilder: (context, mIdx) =>
                          buildMemberTile(orderedMembers[mIdx]),
                    ),
            ),
        ];
      }

      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            hPad,
            idx == 0 ? 0 : 10,
            hPad,
            0,
          ),
          sliver: DecoratedSliver(
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(20),
            ),
            sliver: SliverMainAxisGroup(slivers: groupInnerSlivers),
          ),
        ),
      );
    }

    return slivers;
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
                _searchQuery.isNotEmpty
                    ? tr('No matching nodes')
                    : tr('No nodes yet'),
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
                    label: Text(tr('Import URI')),
                  ),
                  if (Platform.isAndroid || Platform.isIOS)
                    FilledButton.tonalIcon(
                      onPressed: () => _openQrScanner(context),
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                      label: Text(tr('Scan QR')),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: () => _openRawTextImportDialog(context),
                      icon: const Icon(Icons.data_object_rounded, size: 18),
                      label: Text(tr('Paste Config')),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => _openNodeEditor(context, null),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(tr('Add Node')),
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

    final tileExtent = UnifiedNodeGridTile.preferredExtent(context);

    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: hPad),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisExtent: tileExtent,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        itemCount: totalCount,
        itemBuilder: (context, idx) {
          if (includeAutoFastest && idx == 0) {
            return UnifiedNodeGridTile(
              width: double.infinity,
              label: tr('Auto Select'),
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
        PopupMenuItem(
          value: 'chain_diag',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.troubleshoot_rounded, size: 19),
            title: Text(tr('Chain Diagnostics')),
          ),
        ),
      PopupMenuItem(
        value: 'urltest',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.bolt_rounded, size: 19),
          title: Text(tr('Test URL Latency')),
        ),
      ),
      PopupMenuItem(
        value: 'connect_now',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.play_circle_outline_rounded, size: 19),
          title: Text(tr('Select & Connect')),
        ),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'copy_link',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.copy_rounded, size: 19),
          title: Text(tr('Copy Share URI')),
        ),
      ),
      PopupMenuItem(
        value: 'share',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.qr_code_rounded, size: 19),
          title: Text(tr('Share QR Code')),
        ),
      ),
      if (!isPolicyGroupChip) ...[
        PopupMenuItem(
          value: 'edit',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.edit_outlined, size: 19),
            title: Text(tr('Edit Node')),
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
                title: Text(
                  tr('Delete Node'),
                  style: TextStyle(color: errColor),
                ),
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
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(tr('Copied share URI')),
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
            title: Text(tr('Delete Node')),
            content: Text(trArgs('Delete "{name}"?', {'name': node.name})),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('Cancel')),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Delete')),
              ),
            ],
          ),
        );
        if (ok == true) {
          await notifier.deleteNode(node.id);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tr('Node deleted'))),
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
          SnackBar(content: Text(tr('Clipboard is empty'))),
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
                    ? trArgs('Imported full profile ({count} nodes)', {
                        'count': res.importedCount,
                      })
                    : trArgs('Imported {count} nodes', {
                        'count': res.importedCount,
                      })),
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
          SnackBar(
            content: Text(
              res.error ??
                  trArgs('Imported {count} nodes via QR', {
                    'count': res.importedCount,
                  }),
            ),
          ),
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
          title: Text(tr('Import Profile / URI')),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  maxLines: 7,
                  decoration: InputDecoration(
                    hintText: tr(
                      'Paste subscription URL, Clash YAML, sing-box JSON, or share links',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Run as Full Profile')),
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
              label: Text(tr('Choose File')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Import')),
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
                      ? trArgs('Imported full profile ({count} nodes)', {
                          'count': res.importedCount,
                        })
                      : trArgs('Imported {count} nodes', {
                          'count': res.importedCount,
                        })),
            ),
          ),
        );
      }
    }
  }
}
