import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/compiler/singbox_config_compiler.dart';
import '../../core/utils/formatters.dart';
import '../../models/proxy_node.dart';
import '../../models/subscription_group.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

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
        ? '${relayNode.name} ➔ ${landingNode.name}'
        : '留空自动命名：前置 ➔ 落地';

    final chainedNodes = nodes
        .where(
          (n) =>
              n.isChained &&
              (widget.allowGroupSelection || n.groupId == targetGroup.id),
        )
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('链式代理')),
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
                        decoration: const InputDecoration(
                          labelText: '添加到分组',
                          prefixIcon: Icon(Icons.folder_outlined, size: 20),
                        ),
                        items: [
                          for (final g in groups)
                            DropdownMenuItem(
                              value: g.id,
                              child: Text(
                                g.name,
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
                              '目标分组',
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            Flexible(
                              child: Text(
                                targetGroup.name,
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
                      label: '前置中转节点',
                      node: relayNode,
                      groupName: relayNode != null
                          ? groupById[relayNode.groupId]?.name
                          : null,
                      onTap: nodes.isEmpty
                          ? null
                          : () => _pickNode(
                                title: '选择前置中转节点',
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

                    // Landing node selector
                    _NodePickerTile(
                      stepBadge: '2',
                      label: '最终落地节点',
                      node: landingNode,
                      groupName: landingNode != null
                          ? groupById[landingNode.groupId]?.name
                          : null,
                      onTap: nodes.isEmpty
                          ? null
                          : () => _pickNode(
                                title: '选择最终落地节点',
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
                        labelText: '节点名称（可选）',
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
                                    SnackBar(content: Text(res.error!)),
                                  );
                                } else if (res.node != null) {
                                  _nameController.clear();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        '已在「${targetGroup.name}」新增节点：${res.node!.name}',
                                      ),
                                    ),
                                  );
                                }
                              }
                            : null,
                        icon: const Icon(Icons.add_link_rounded),
                        label: const Text('新增链式节点'),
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
                      ? '已创建的链式节点 (${chainedNodes.length})'
                      : '「${targetGroup.name}」中的链式节点 (${chainedNodes.length})',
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
                      '暂无链式节点',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ),
                )
              else
                for (final chained in chainedNodes)
                  _ChainItemCard(
                    chainedNode: chained,
                    groupName: groupById[chained.groupId]?.name ?? '默认分组',
                    liquidGlass: liquidGlass,
                    chain: ChainProxyValidator.resolveChain(chained, byId),
                    onUse: () async {
                      HapticFeedback.selectionClick();
                      await notifier.selectChainedNode(chained.id);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('已选用链式节点：${chained.name}')),
                      );
                    },
                    onDelete: () async {
                      HapticFeedback.selectionClick();
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('删除链式节点'),
                          content: Text('确认删除「${chained.name}」？'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    Theme.of(ctx).colorScheme.error,
                                foregroundColor:
                                    Theme.of(ctx).colorScheme.onError,
                              ),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('删除'),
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
                      node != null ? node!.name : '点击选择节点',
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
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded, size: 20),
                hintText: '搜索节点名称、协议或地址',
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
                    label: const Text('全部'),
                    showCheckmark: false,
                    selected: _filterGroupId == null,
                    onSelected: (_) => setState(() => _filterGroupId = null),
                  ),
                  const SizedBox(width: 6),
                  for (final g in presentGroups) ...[
                    ChoiceChip(
                      label: Text(g.name),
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
                final gName = widget.groupById[n.groupId]?.name ?? '';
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
                                  '$gName · ${n.protocol.displayName}${n.isChained ? ' · 链式' : ''}',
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
    required this.onUse,
    required this.onDelete,
  });

  final ProxyNode chainedNode;
  final String groupName;
  final bool liquidGlass;
  final List<ProxyNode> chain;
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
              _HopPill(label: '本机', bg: blockBg, fg: scheme.onSurfaceVariant),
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
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: onDelete,
                child: Text(
                  '删除',
                  style: TextStyle(color: scheme.error),
                ),
              ),
              const SizedBox(width: 6),
              FilledButton.tonal(
                onPressed: onUse,
                child: const Text('选用'),
              ),
            ],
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
