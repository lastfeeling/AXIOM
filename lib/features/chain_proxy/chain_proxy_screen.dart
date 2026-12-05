import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/clash_api/chain_diagnostics.dart';
import '../../core/compiler/singbox_config_compiler.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/utils/formatters.dart';
import '../../models/proxy_node.dart';
import '../../models/subscription_group.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

String _displayGroupName(SubscriptionGroup group) =>
    group.id == 'default' && group.name == 'Default Group'
        ? tr('Default Group')
        : group.name;

/// Opens the hop-by-hop Chain Proxy connectivity & exit IP diagnostic modal.
Future<void> showChainDiagnosisModal(
  BuildContext context, {
  required ProxyNode chainedNode,
  ChainDiagnosisReport? initialReport,
}) {
  return showAdaptiveModal<void>(
    context: context,
    desktopMaxWidth: 480,
    builder: (_) => ChainDiagnosisSheet(
      chainedNode: chainedNode,
      initialReport: initialReport,
    ),
  );
}

/// Chain Proxy builder: creates a brand-new standalone chained node (`relay -> landing`)
/// inside the target group (auto-named or custom-named) without mutating source nodes.
class ChainProxyScreen extends ConsumerStatefulWidget {
  const ChainProxyScreen({
    super.key,
    this.initialGroupId,
    this.allowGroupSelection = true,
  });

  final String? initialGroupId;
  final bool allowGroupSelection;

  @override
  ConsumerState<ChainProxyScreen> createState() => _ChainProxyScreenState();
}

class _ChainProxyScreenState extends ConsumerState<ChainProxyScreen> {
  String? _targetGroupId;
  String? _relayId;
  String? _landingId;
  final TextEditingController _nameController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _targetGroupId = widget.initialGroupId;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickNode({
    required String title,
    required List<ProxyNode> nodes,
    required Map<String, SubscriptionGroup> groupById,
    required String? selectedId,
    required ValueChanged<String> onSelected,
  }) async {
    final picked = await showAdaptiveModal<String>(
      context: context,
      desktopMaxWidth: 520,
      builder: (_) => _SearchableNodePickerSheet(
        title: title,
        nodes: nodes,
        groupById: groupById,
        selectedId: selectedId,
      ),
    );
    if (picked != null && mounted) {
      onSelected(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final groups = ui.data.groups;
    final groupById = {for (final g in groups) g.id: g};
    final nodes = ui.data.nodes;
    final byId = {for (final n in nodes) n.id: n};
    final liquidGlass = ui.data.settings.liquidGlassEnabled;

    final resolvedGroupId =
        (_targetGroupId != null && groupById.containsKey(_targetGroupId))
            ? _targetGroupId!
            : ui.activeGroup.id;
    final targetGroup = groupById[resolvedGroupId] ?? ui.activeGroup;

    final relayNode = _relayId != null ? byId[_relayId] : null;
    final landingNode = _landingId != null ? byId[_landingId] : null;
    final autoNamePreview = (relayNode != null && landingNode != null)
        ? '${relayNode.name} -> ${landingNode.name}'
        : tr('Auto: Relay -> Exit');

    final chainedNodes = nodes
        .where(
          (n) =>
              n.isChained &&
              (widget.allowGroupSelection || n.groupId == targetGroup.id),
        )
        .toList();

    final relayGroup = relayNode != null ? groupById[relayNode.groupId] : null;
    final landingGroup =
        landingNode != null ? groupById[landingNode.groupId] : null;

    return Scaffold(
      appBar: AppBar(title: Text(tr('Chain Proxy'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              // Builder Card
              LiquidGlassCard(
                liquidGlass: liquidGlass,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Target group row / selector
                    if (widget.allowGroupSelection) ...[
                      DropdownButtonFormField<String>(
                        key: ValueKey(resolvedGroupId),
                        initialValue: resolvedGroupId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: tr('Target Group'),
                          prefixIcon:
                              const Icon(Icons.folder_outlined, size: 20),
                        ),
                        items: [
                          for (final g in groups)
                            DropdownMenuItem(
                              value: g.id,
                              child: Text(
                                _displayGroupName(g),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _targetGroupId = v);
                          }
                        },
                      ),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: MifanSurfaceLevel.block.colorOf(scheme),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              size: 18,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              tr('Target Group'),
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            Flexible(
                              child: Text(
                                _displayGroupName(targetGroup),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),

                    // Relay node selector
                    _NodePickerTile(
                      stepBadge: '1',
                      label: tr('Relay Node'),
                      node: relayNode,
                      groupName: relayGroup != null
                          ? _displayGroupName(relayGroup)
                          : null,
                      onTap: nodes.isEmpty
                          ? null
                          : () => _pickNode(
                                title: tr('Select Relay Node'),
                                nodes: nodes,
                                groupById: groupById,
                                selectedId: _relayId,
                                onSelected: (id) =>
                                    setState(() => _relayId = id),
                              ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Center(
                        child: Icon(
                          Icons.arrow_downward_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),

                    // Landing / Exit node selector
                    _NodePickerTile(
                      stepBadge: '2',
                      label: tr('Exit Node'),
                      node: landingNode,
                      groupName: landingGroup != null
                          ? _displayGroupName(landingGroup)
                          : null,
                      onTap: nodes.isEmpty
                          ? null
                          : () => _pickNode(
                                title: tr('Select Exit Node'),
                                nodes: nodes,
                                groupById: groupById,
                                selectedId: _landingId,
                                onSelected: (id) =>
                                    setState(() => _landingId = id),
                              ),
                    ),
                    const SizedBox(height: 12),

                    // Custom or automatic node name
                    TextField(
                      controller: _nameController,
                      decoration: InputDecoration(
                        labelText: tr('Node Name (Optional)'),
                        hintText: autoNamePreview,
                        prefixIcon: const Icon(Icons.edit_outlined, size: 19),
                      ),
                    ),
                    const SizedBox(height: 14),

                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: (relayNode != null && landingNode != null)
                            ? () async {
                                HapticFeedback.selectionClick();
                                final res = await notifier.createChainedNode(
                                  targetGroupId: targetGroup.id,
                                  relayNodeId: relayNode.id,
                                  landingNodeId: landingNode.id,
                                  customName: _nameController.text,
                                );
                                if (!context.mounted) return;
                                if (res.error != null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(tr(res.error!))),
                                  );
                                } else if (res.node != null) {
                                  _nameController.clear();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        trArgs(
                                          'Added "{node}" to "{group}"',
                                          {
                                            'node': res.node!.name,
                                            'group':
                                                _displayGroupName(targetGroup),
                                          },
                                        ),
                                      ),
                                    ),
                                  );
                                }
                              }
                            : null,
                        icon: const Icon(Icons.add_link_rounded),
                        label: Text(tr('Add Chained Node')),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Existing Chained Nodes Header
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  widget.allowGroupSelection
                      ? trArgs(
                          'Chained Nodes ({count})',
                          {'count': chainedNodes.length},
                        )
                      : trArgs(
                          '{group} · Chained Nodes ({count})',
                          {
                            'group': _displayGroupName(targetGroup),
                            'count': chainedNodes.length,
                          },
                        ),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),

              if (chainedNodes.isEmpty)
                LiquidGlassCard(
                  liquidGlass: liquidGlass,
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      tr('No chained nodes'),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ),
                )
              else
                for (final chained in chainedNodes)
                  _ChainItemCard(
                    chainedNode: chained,
                    groupName: groupById[chained.groupId] != null
                        ? _displayGroupName(groupById[chained.groupId]!)
                        : tr('Default Group'),
                    liquidGlass: liquidGlass,
                    chain: ChainProxyValidator.resolveChain(chained, byId),
                    onDiagnose: () {
                      HapticFeedback.selectionClick();
                      showChainDiagnosisModal(context, chainedNode: chained);
                    },
                    onUse: () async {
                      HapticFeedback.selectionClick();
                      await notifier.selectChainedNode(chained.id);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            trArgs(
                              'Selected "{name}"',
                              {'name': chained.name},
                            ),
                          ),
                        ),
                      );
                    },
                    onDelete: () async {
                      HapticFeedback.selectionClick();
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(tr('Delete Chained Node')),
                          content: Text(
                            trArgs(
                              'Delete "{name}"?',
                              {'name': chained.name},
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: Text(tr('Cancel')),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    Theme.of(ctx).colorScheme.error,
                                foregroundColor:
                                    Theme.of(ctx).colorScheme.onError,
                              ),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: Text(tr('Delete')),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) {
                        await notifier.deleteNode(chained.id);
                      }
                    },
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NodePickerTile extends StatelessWidget {
  const _NodePickerTile({
    required this.stepBadge,
    required this.label,
    required this.node,
    required this.groupName,
    this.onTap,
  });

  final String stepBadge;
  final String label;
  final ProxyNode? node;
  final String? groupName;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);

    return Material(
      color: blockBg,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: node != null
                      ? scheme.primary
                      : scheme.onSurfaceVariant.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Text(
                    stepBadge,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: node != null
                          ? scheme.onPrimary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      node != null ? node!.name : tr('Select node'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight:
                            node != null ? FontWeight.w700 : FontWeight.w500,
                        color: node != null
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                    if (node != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        '${groupName ?? ''} · ${node!.protocol.displayName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchableNodePickerSheet extends StatefulWidget {
  const _SearchableNodePickerSheet({
    required this.title,
    required this.nodes,
    required this.groupById,
    required this.selectedId,
  });

  final String title;
  final List<ProxyNode> nodes;
  final Map<String, SubscriptionGroup> groupById;
  final String? selectedId;

  @override
  State<_SearchableNodePickerSheet> createState() =>
      _SearchableNodePickerSheetState();
}

class _SearchableNodePickerSheetState
    extends State<_SearchableNodePickerSheet> {
  String _query = '';
  String? _filterGroupId;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered = widget.nodes.where((n) {
      if (_filterGroupId != null && n.groupId != _filterGroupId) return false;
      if (q.isEmpty) return true;
      return n.name.toLowerCase().contains(q) ||
          n.protocol.displayName.toLowerCase().contains(q) ||
          n.server.toLowerCase().contains(q);
    }).toList();

    final presentGroups = widget.groupById.values
        .where((g) => widget.nodes.any((n) => n.groupId == g.id))
        .toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(
              children: [
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                hintText: tr('Search nodes'),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          if (presentGroups.length > 1) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                scrollDirection: Axis.horizontal,
                children: [
                  ChoiceChip(
                    label: Text(tr('All')),
                    showCheckmark: false,
                    selected: _filterGroupId == null,
                    onSelected: (_) => setState(() => _filterGroupId = null),
                  ),
                  const SizedBox(width: 6),
                  for (final g in presentGroups) ...[
                    ChoiceChip(
                      label: Text(_displayGroupName(g)),
                      showCheckmark: false,
                      selected: _filterGroupId == g.id,
                      onSelected: (_) => setState(() => _filterGroupId = g.id),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Expanded(
            child: ListView.separated(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              itemCount: filtered.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, idx) {
                final n = filtered[idx];
                final isSelected = n.id == widget.selectedId;
                final delay = n.latencyMs ?? n.tcpPingMs;
                final grp = widget.groupById[n.groupId];
                final gName = grp != null ? _displayGroupName(grp) : '';
                return Material(
                  color: isSelected
                      ? scheme.primary.withValues(alpha: 0.14)
                      : MifanSurfaceLevel.card.colorOf(scheme),
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => Navigator.pop(context, n.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  n.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: isSelected
                                        ? scheme.primary
                                        : scheme.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$gName · ${n.protocol.displayName}${n.isChained ? ' · ${tr('Chained')}' : ''}',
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
                          if (delay != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              formatLatency(delay),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: MifanTheme.latencyColor(delay, context),
                              ),
                            ),
                          ],
                          if (isSelected) ...[
                            const SizedBox(width: 6),
                            Icon(
                              Icons.check_rounded,
                              size: 18,
                              color: scheme.primary,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ChainItemCard extends StatelessWidget {
  const _ChainItemCard({
    required this.chainedNode,
    required this.groupName,
    required this.liquidGlass,
    required this.chain,
    required this.onDiagnose,
    required this.onUse,
    required this.onDelete,
  });

  final ProxyNode chainedNode;
  final String groupName;
  final bool liquidGlass;
  final List<ProxyNode> chain;
  final VoidCallback onDiagnose;
  final VoidCallback onUse;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);
    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  chainedNode.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: blockBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  groupName,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 5,
            runSpacing: 6,
            children: [
              _HopPill(
                label: tr('Local'),
                bg: blockBg,
                fg: scheme.onSurfaceVariant,
              ),
              for (final hop in chain) ...[
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 14,
                  color: scheme.onSurfaceVariant,
                ),
                _HopPill(
                  label: hop.id == chainedNode.id
                      ? '${hop.protocol.displayName} · ${hop.endpointSummary}'
                      : hop.name,
                  bg: hop.id == chainedNode.id
                      ? scheme.primary.withValues(alpha: 0.14)
                      : blockBg,
                  fg: hop.id == chainedNode.id
                      ? scheme.primary
                      : scheme.onSurface,
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: onDelete,
                  child: Text(
                    tr('Delete'),
                    style: TextStyle(color: scheme.error),
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: onDiagnose,
                  icon: const Icon(Icons.troubleshoot_rounded, size: 16),
                  label: Text(tr('Diagnose')),
                ),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  onPressed: onUse,
                  child: Text(tr('Select')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HopPill extends StatelessWidget {
  const _HopPill({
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
      constraints: const BoxConstraints(maxWidth: 190),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

/// Interactive hop-by-hop connectivity & exit IP diagnostic sheet for chained proxies.
class ChainDiagnosisSheet extends ConsumerStatefulWidget {
  const ChainDiagnosisSheet({
    super.key,
    required this.chainedNode,
    this.initialReport,
  });

  final ProxyNode chainedNode;
  final ChainDiagnosisReport? initialReport;

  @override
  ConsumerState<ChainDiagnosisSheet> createState() =>
      _ChainDiagnosisSheetState();
}

class _ChainDiagnosisSheetState extends ConsumerState<ChainDiagnosisSheet> {
  List<ChainHopDiagResult> _hops = const [];
  ChainDiagnosisReport? _report;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialReport != null) {
      _report = widget.initialReport;
      _hops = widget.initialReport!.hops;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runDiagnosis();
      });
    }
  }

  Future<void> _runDiagnosis() async {
    if (_running) return;
    setState(() {
      _running = true;
      _report = null;
    });
    final report = await ref.read(appStateProvider.notifier).diagnoseChainNode(
      widget.chainedNode.id,
      onProgress: (progress) {
        if (!mounted) return;
        setState(() => _hops = progress);
      },
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _report = report;
      _hops = report.hops;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);
    final report = _report;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Chain Diagnosis'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: blockBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    widget.chainedNode.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_hops.isNotEmpty)
            Material(
              color: cardBg,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < _hops.length; i++) ...[
                    _ChainDiagHopTile(hop: _hops[i]),
                    if (i != _hops.length - 1)
                      Divider(
                        height: 0.6,
                        thickness: 0.6,
                        indent: 54,
                        endIndent: 16,
                        color: scheme.onSurface.withValues(alpha: 0.08),
                      ),
                  ],
                ],
              ),
            )
          else if (_running)
            Material(
              color: cardBg,
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      tr('Starting diagnostic core'),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (report != null) ...[
            const SizedBox(height: 12),
            _ChainDiagSummaryBanner(report: report),
          ],
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(tr('Close')),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _running ? null : _runDiagnosis,
                child: Text(_running ? tr('Diagnosing') : tr('Retest')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChainDiagHopTile extends StatelessWidget {
  const _ChainDiagHopTile({required this.hop});

  final ChainHopDiagResult hop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const okColor = Color(0xFF10B981);

    final Widget leadingIcon = switch (hop.status) {
      ChainHopDiagStatus.pending => Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: MifanSurfaceLevel.block.colorOf(scheme),
          ),
          child: Center(
            child: Text(
              '${hop.hopIndex + 1}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ChainHopDiagStatus.testing => SizedBox(
          width: 26,
          height: 26,
          child: Center(
            child: SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.primary,
              ),
            ),
          ),
        ),
      ChainHopDiagStatus.passed => Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: okColor.withValues(alpha: 0.14),
          ),
          child: const Icon(Icons.check_rounded, size: 16, color: okColor),
        ),
      ChainHopDiagStatus.failed => Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.error.withValues(alpha: 0.14),
          ),
          child: Icon(Icons.close_rounded, size: 16, color: scheme.error),
        ),
    };

    final isLanding = hop.hopIndex == hop.totalHops - 1;
    final roleColor = isLanding ? scheme.primary : scheme.tertiary;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          leadingIcon,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: roleColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        tr(hop.roleLabel),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: roleColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        hop.nodeName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _buildDetailLine(context, scheme),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (hop.status == ChainHopDiagStatus.passed && hop.delayMs != null)
            Text(
              formatLatency(hop.delayMs!),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: MifanTheme.latencyColor(hop.delayMs!, context),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            )
          else if (hop.status == ChainHopDiagStatus.failed)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: scheme.error.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                tr('Unreachable'),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDetailLine(BuildContext context, ColorScheme scheme) {
    if (hop.status == ChainHopDiagStatus.pending) {
      return Text(
        tr('Waiting'),
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      );
    }
    if (hop.status == ChainHopDiagStatus.testing) {
      return Text(
        tr('Testing connectivity & exit IP'),
        style: TextStyle(fontSize: 12, color: scheme.primary),
      );
    }
    if (hop.status == ChainHopDiagStatus.failed) {
      return Text(
        hop.errorMessage != null
            ? tr(hop.errorMessage!)
            : tr('Connection failed'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: scheme.error),
      );
    }
    final info = hop.exitIp;
    if (info != null) {
      final code = info.normalizedCountryCode;
      return Row(
        children: [
          if (code.isNotEmpty) ...[
            Text(
              code,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: scheme.primary,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Expanded(
            child: Text(
              '${tr(info.regionDisplayName)} · ${info.ip}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      );
    }
    return Text(
      tr('Connected'),
      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
    );
  }
}

class _ChainDiagSummaryBanner extends StatelessWidget {
  const _ChainDiagSummaryBanner({required this.report});

  final ChainDiagnosisReport report;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const okColor = Color(0xFF10B981);
    const warnColor = Color(0xFFF59E0B);

    final Color tone;
    final IconData icon;
    final String text;

    if (report.fatalError != null) {
      tone = scheme.error;
      icon = Icons.error_outline_rounded;
      text = tr(report.fatalError!);
    } else if (report.firstFailedHop != null) {
      final f = report.firstFailedHop!;
      tone = scheme.error;
      icon = Icons.link_off_rounded;
      text = trArgs(
        'Hop {hop} ({role}) unreachable',
        {'hop': f.hopIndex + 1, 'role': tr(f.roleLabel)},
      );
    } else if (report.exitIpChanged == false) {
      tone = warnColor;
      icon = Icons.info_outline_rounded;
      text = tr('Chain connected · Exit IP matches relay');
    } else if (report.exitIpChanged == true) {
      tone = okColor;
      icon = Icons.verified_rounded;
      text = tr('Chain verified · Exit IP active');
    } else {
      tone = okColor;
      icon = Icons.check_circle_outline_rounded;
      text = tr('Chain connected');
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: tone),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: tone,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
