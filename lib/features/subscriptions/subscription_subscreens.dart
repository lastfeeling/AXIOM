import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/parser/node_rename_engine.dart';
import '../../core/utils/formatters.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/subscription_group.dart';
import '../../ui/adaptive_modal.dart';
import '../settings/settings_subscreens.dart';

const _uaOptions = [
  ('clash.meta/v1.18.0', 'Clash Meta'),
  ('sing-box 1.14.6', 'sing-box'),
  ('v2rayN/7.0', 'v2rayN'),
  ('v2rayNG/1.9.0', 'v2rayNG'),
];

// =============================================================================
// Sub-Screen 1: Manage Aggregated Subscription Group (`管理订阅`)
// =============================================================================

class ManageAggregatedGroupScreen extends ConsumerWidget {
  const ManageAggregatedGroupScreen({
    super.key,
    required this.groupId,
  });

  final String groupId;

  String _formatHours(int h) =>
      h >= 24 && h % 24 == 0 ? '${h ~/ 24}天' : '${h}h';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final group =
        ui.data.groups.where((g) => g.id == groupId).firstOrNull;

    if (group == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('管理订阅')),
        body: const SizedBox.shrink(),
      );
    }

    final autoOn = group.effectiveAutoUpdateEnabled(
      globalDefault: settings.autoUpdateSubscriptions,
    );
    final autoHours = group.effectiveAutoUpdateHours(
      globalDefaultHours: settings.autoUpdateIntervalHours,
    );
    final onlyConn = group.effectiveUpdateOnlyWhenConnected(
      globalDefault: settings.updateSubOnlyWhenConnected,
    );

    final mergeableSingles = ui.data.groups
        .where((g) => g.id != 'default' && !g.isAggregated && g.isRemote)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('管理订阅'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NodeNamingScreen(groupId: group.id),
                ),
              );
            },
            child: const Text('节点命名'),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              SettingsSection(
                title: '分组设置',
                children: [
                  SettingsNavRow(
                    icon: Icons.drive_file_rename_outline_rounded,
                    title: '分组名称',
                    trailingValue: group.name,
                    onTap: () => _editGroupNameDialog(context, notifier, group),
                  ),
                  SettingsNavRow(
                    icon: Icons.schedule_rounded,
                    title: '定时更新',
                    trailingValue:
                        autoOn ? '每 ${_formatHours(autoHours)}' : '关闭',
                    onTap: () => _editAutoUpdateDialog(
                      context,
                      notifier,
                      group,
                      autoOn: autoOn,
                      autoHours: autoHours,
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.shield_outlined,
                    title: '仅连接更新',
                    value: onlyConn,
                    onChanged: (v) => notifier.updateGroupMetadata(
                      group.copyWith(updateOnlyWhenConnected: v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: '子订阅 (${group.sources.length})',
                children: [
                  for (int i = 0; i < group.sources.length; i++)
                    _ManagedSourceRow(
                      source: group.sources[i],
                      nodeCount: ui.activeNodeCountForSource(
                        group.id,
                        group.sources[i].id,
                      ),
                      canMoveUp: i > 0,
                      canMoveDown: i < group.sources.length - 1,
                      onMoveUp: () => notifier.reorderAggregatedSource(
                        group.id,
                        i,
                        i - 1,
                      ),
                      onMoveDown: () => notifier.reorderAggregatedSource(
                        group.id,
                        i,
                        i + 1,
                      ),
                      onToggle: (v) => notifier.updateAggregatedSource(
                        group.id,
                        group.sources[i].copyWith(enabled: v),
                      ),
                      onEdit: () => _showEditSourceDialog(
                        context,
                        ref,
                        group.id,
                        group.sources[i],
                      ),
                      onSplitOut: () async {
                        final src = group.sources[i];
                        await notifier.splitSourceOutOfAggregated(
                          aggGroupId: group.id,
                          sourceId: src.id,
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('已拆出「${src.name}」')),
                          );
                        }
                      },
                      onDelete: () async {
                        final src = group.sources[i];
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('删除子订阅'),
                            content: Text('确认删除「${src.name}」及其节点？'),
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
                          await notifier.deleteAggregatedSource(
                            group.id,
                            src.id,
                          );
                        }
                      },
                    ),
                  SettingsNavRow(
                    icon: Icons.add_link_rounded,
                    title: '添加订阅链接',
                    showChevron: false,
                    onTap: () => _showAddSourceDialog(context, ref, group.id),
                  ),
                  if (mergeableSingles.isNotEmpty)
                    SettingsNavRow(
                      icon: Icons.merge_type_rounded,
                      title: '并入已有订阅',
                      trailingValue: '${mergeableSingles.length} 个',
                      showChevron: false,
                      onTap: () => _showMergeSinglesSheet(
                        context,
                        ref,
                        group.id,
                        mergeableSingles,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                children: [
                  if (group.sources.isNotEmpty)
                    SettingsNavRow(
                      icon: Icons.call_split_rounded,
                      title: '解散分组',
                      showChevron: false,
                      onTap: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('解散分组'),
                            content: Text(
                              '将「${group.name}」拆回 ${group.sources.length} 个独立订阅，并恢复原始节点名称？',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('取消'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('解散'),
                              ),
                            ],
                          ),
                        );
                        if (ok == true && context.mounted) {
                          await notifier.ungroupAggregatedGroup(group.id);
                          if (context.mounted) {
                            Navigator.pop(context);
                          }
                        }
                      },
                    ),
                  SettingsNavRow(
                    icon: Icons.delete_outline,
                    title: '删除分组',
                    destructive: true,
                    showChevron: false,
                    onTap: () async {
                      final scheme = Theme.of(context).colorScheme;
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('删除分组'),
                          content: Text(
                            group.sources.isNotEmpty
                                ? '确认删除「${group.name}」及其包含的 ${group.sources.length} 个子订阅与节点？'
                                : '确认删除「${group.name}」？',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: scheme.error,
                                foregroundColor: scheme.onError,
                              ),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('删除'),
                            ),
                          ],
                        ),
                      );
                      if (ok == true && context.mounted) {
                        await notifier.deleteGroup(group.id);
                        if (context.mounted) {
                          Navigator.pop(context);
                        }
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editGroupNameDialog(
    BuildContext context,
    AppStateNotifier notifier,
    SubscriptionGroup group,
  ) async {
    final ctrl = TextEditingController(text: group.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('分组名称'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await notifier.updateGroupMetadata(
        group.copyWith(name: ctrl.text.trim()),
      );
    }
  }

  Future<void> _editAutoUpdateDialog(
    BuildContext context,
    AppStateNotifier notifier,
    SubscriptionGroup group, {
    required bool autoOn,
    required int autoHours,
  }) async {
    bool enabled = autoOn;
    final hoursCtrl = TextEditingController(text: autoHours.toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('定时更新'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用定时更新'),
                  value: enabled,
                  onChanged: (v) => setLocal(() => enabled = v),
                ),
                if (enabled) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: hoursCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '间隔小时',
                      hintText: '24',
                    ),
                  ),
                ],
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
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      final hrs = (int.tryParse(hoursCtrl.text.trim()) ?? autoHours).clamp(
        1,
        720,
      );
      await notifier.updateGroupMetadata(
        group.copyWith(
          autoUpdateEnabled: enabled,
          customAutoUpdateHours: hrs,
        ),
      );
    }
  }

  Future<void> _showAddSourceDialog(
    BuildContext context,
    WidgetRef ref,
    String aggGroupId,
  ) async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final prefixCtrl = TextEditingController();
    String ua = 'clash.meta/v1.18.0';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('添加订阅链接'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: '订阅名称'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: '订阅 URL',
                      hintText: 'https://...',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: prefixCtrl,
                    decoration: const InputDecoration(
                      labelText: '节点前缀',
                      hintText: '可选，如 主力 · ',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: ua,
                    decoration: const InputDecoration(labelText: 'User-Agent'),
                    items: [
                      for (final opt in _uaOptions)
                        DropdownMenuItem(value: opt.$1, child: Text(opt.$2)),
                    ],
                    onChanged: (v) {
                      if (v != null) setLocal(() => ua = v);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('添加'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && urlCtrl.text.trim().isNotEmpty) {
      try {
        final count = await ref
            .read(appStateProvider.notifier)
            .addSourceToAggregatedGroup(
              aggGroupId: aggGroupId,
              name: nameCtrl.text.trim(),
              url: urlCtrl.text.trim(),
              userAgent: ua,
              prefix: prefixCtrl.text,
            );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已拉取 $count 个节点')),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(e.toString().replaceFirst('Bad state: ', '')),
            ),
          );
        }
      }
    }
  }

  Future<void> _showEditSourceDialog(
    BuildContext context,
    WidgetRef ref,
    String aggGroupId,
    SubscriptionSource source,
  ) async {
    final nameCtrl = TextEditingController(text: source.name);
    final urlCtrl = TextEditingController(text: source.url);
    final prefixCtrl = TextEditingController(text: source.prefix);
    final uaCtrl = TextEditingController(text: source.userAgent);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑子订阅'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: '订阅名称'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: '订阅 URL'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: prefixCtrl,
                  decoration: const InputDecoration(
                    labelText: '节点前缀',
                    hintText: '可选，如 主力 · ',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: uaCtrl,
                  decoration: const InputDecoration(labelText: 'User-Agent'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );

    if (ok == true) {
      await ref.read(appStateProvider.notifier).updateAggregatedSource(
            aggGroupId,
            source.copyWith(
              name: nameCtrl.text.trim().isEmpty
                  ? source.name
                  : nameCtrl.text.trim(),
              url: urlCtrl.text.trim(),
              prefix: prefixCtrl.text,
              userAgent: uaCtrl.text.trim().isEmpty
                  ? source.userAgent
                  : uaCtrl.text.trim(),
            ),
          );
    }
  }

  Future<void> _showMergeSinglesSheet(
    BuildContext context,
    WidgetRef ref,
    String aggGroupId,
    List<SubscriptionGroup> singles,
  ) async {
    final picked = await showAdaptiveModal<SubscriptionGroup>(
      context: context,
      desktopMaxWidth: 420,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 6, bottom: 12),
                child: Text(
                  '并入已有订阅',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              SettingsSection(
                children: [
                  for (final g in singles)
                    SettingsNavRow(
                      icon: Icons.cloud_done_outlined,
                      title: g.name,
                      trailingValue:
                          '${ref.read(appStateProvider).nodesForGroup(g.id).length} 节点',
                      showChevron: false,
                      onTap: () => Navigator.pop(ctx, g),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (picked != null) {
      await ref.read(appStateProvider.notifier).mergeSingleGroupIntoAggregated(
            singleGroupId: picked.id,
            targetAggGroupId: aggGroupId,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已并入「${picked.name}」')),
        );
      }
    }
  }
}

class _ManagedSourceRow extends StatelessWidget {
  const _ManagedSourceRow({
    required this.source,
    required this.nodeCount,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onToggle,
    required this.onEdit,
    required this.onSplitOut,
    required this.onDelete,
  });

  final SubscriptionSource source;
  final int nodeCount;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onSplitOut;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final prefixHint =
        source.prefix.trim().isNotEmpty ? '${source.prefix.trim()} · ' : '';

    return InkWell(
      onTap: onEdit,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 54),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          child: Row(
            children: [
              Transform.scale(
                scale: 0.82,
                child: Switch(value: source.enabled, onChanged: onToggle),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: source.enabled
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      '$prefixHint$nodeCount 节点',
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
              if (canMoveUp)
                IconButton(
                  tooltip: '上移',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  icon: const Icon(Icons.arrow_upward_rounded),
                  onPressed: onMoveUp,
                ),
              if (canMoveDown)
                IconButton(
                  tooltip: '下移',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  icon: const Icon(Icons.arrow_downward_rounded),
                  onPressed: onMoveDown,
                ),
              IconButton(
                tooltip: '拆为独立订阅',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                icon: Icon(
                  Icons.call_split_rounded,
                  color: scheme.onSurfaceVariant,
                ),
                onPressed: onSplitOut,
              ),
              IconButton(
                tooltip: '删除',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                icon: Icon(Icons.delete_outline, color: scheme.error),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Sub-Screen 2: Node Cleaning, Regex Renaming & Live Preview (`节点命名`)
// =============================================================================

class NodeNamingScreen extends ConsumerStatefulWidget {
  const NodeNamingScreen({
    super.key,
    required this.groupId,
  });

  final String groupId;

  @override
  ConsumerState<NodeNamingScreen> createState() => _NodeNamingScreenState();
}

class _NodeNamingScreenState extends ConsumerState<NodeNamingScreen> {
  GroupNamingConfig? _draft;

  static const _sampleFallbackNodes = <ProxyNode>[
    ProxyNode(
      id: 's0',
      groupId: '_sample',
      name: '官网: example.com 剩余流量 128GB',
      protocol: ProxyProtocol.vless,
      server: '1.1.1.1',
      port: 443,
    ),
    ProxyNode(
      id: 's1',
      groupId: '_sample',
      name: '[主力] 香港 IEPL 专线 01 [1.5x]',
      protocol: ProxyProtocol.vless,
      server: 'hk1.example.com',
      port: 443,
    ),
    ProxyNode(
      id: 's2',
      groupId: '_sample',
      name: 'HK-BGP-Premium-Node-3',
      protocol: ProxyProtocol.trojan,
      server: 'hk2.example.com',
      port: 443,
    ),
    ProxyNode(
      id: 's3',
      groupId: '_sample',
      name: 'Tokyo 日本高速节点 A',
      protocol: ProxyProtocol.anytls,
      server: 'jp1.example.com',
      port: 443,
    ),
    ProxyNode(
      id: 's4',
      groupId: '_sample',
      name: 'US-LosAngeles-GIA-02',
      protocol: ProxyProtocol.vless,
      server: 'us1.example.com',
      port: 443,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final group =
        ui.data.groups.where((g) => g.id == widget.groupId).firstOrNull;

    if (group == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('节点命名')),
        body: const SizedBox.shrink(),
      );
    }

    final draft = _draft ??= group.namingConfig;
    final realCandidates = ui.allPreviewNodesForGroup(group.id);
    final usingSamples = realCandidates.isEmpty;
    final previewInput = usingSamples ? _sampleFallbackNodes : realCandidates;
    final sourcesById = {for (final s in group.sources) s.id: s};
    final previews = NodeRenameEngine.preview(
      nodes: previewInput,
      config: draft,
      sourcesById: sourcesById,
    );
    final keptCount = previews.where((p) => !p.filteredOut).length;
    final shownPreviews =
        previews.length > 40 ? previews.sublist(0, 40) : previews;

    return Scaffold(
      appBar: AppBar(
        title: const Text('节点命名'),
        actions: [
          TextButton(
            onPressed: () {
              final existingPatterns = {
                for (final r in draft.rules) r.pattern.trim(),
              };
              final presets = GroupNamingConfig.standardRegionPresets()
                  .where((p) => !existingPatterns.contains(p.pattern.trim()))
                  .map((p) => p.copyWith(id: generateId('rn')))
                  .toList();
              setState(() {
                _draft = draft.copyWith(
                  filterInfoNodes: true,
                  stripEmoji: true,
                  autoNumberDuplicates: true,
                  rules: [...draft.rules, ...presets],
                );
              });
            },
            child: const Text('插入预设'),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              onPressed: () async {
                await notifier.updateGroupNamingConfig(group.id, draft);
                if (context.mounted) {
                  Navigator.pop(context);
                }
              },
              child: const Text('保存'),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              SettingsSection(
                title: '快捷清洗',
                children: [
                  SettingsSwitchRow(
                    icon: Icons.filter_alt_outlined,
                    title: '过滤提示节点',
                    value: draft.filterInfoNodes,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(filterInfoNodes: v),
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.cleaning_services_outlined,
                    title: '去除 Emoji',
                    value: draft.stripEmoji,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(stripEmoji: v),
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.format_list_numbered_rounded,
                    title: '同名自动编号',
                    value: draft.autoNumberDuplicates,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(autoNumberDuplicates: v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: '过滤条件',
                children: [
                  SettingsNavRow(
                    icon: Icons.block_outlined,
                    title: '排除正则',
                    trailingValue: draft.excludePattern.isEmpty
                        ? '未设置'
                        : draft.excludePattern,
                    onTap: () => _editPatternDialog(
                      context,
                      title: '排除正则',
                      initial: draft.excludePattern,
                      hint: '如 倍率|测试|3x',
                      onSave: (v) => setState(
                        () => _draft = draft.copyWith(excludePattern: v),
                      ),
                    ),
                  ),
                  SettingsNavRow(
                    icon: Icons.check_circle_outline_rounded,
                    title: '仅保留正则',
                    trailingValue: draft.includePattern.isEmpty
                        ? '未设置'
                        : draft.includePattern,
                    onTap: () => _editPatternDialog(
                      context,
                      title: '仅保留正则',
                      initial: draft.includePattern,
                      hint: '如 香港|日本|新加坡|美国',
                      onSave: (v) => setState(
                        () => _draft = draft.copyWith(includePattern: v),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: '正则重命名 (${draft.rules.length})',
                children: [
                  for (int i = 0; i < draft.rules.length; i++)
                    _RenameRuleRow(
                      rule: draft.rules[i],
                      canMoveUp: i > 0,
                      canMoveDown: i < draft.rules.length - 1,
                      onToggle: (v) {
                        final next = [...draft.rules];
                        next[i] = next[i].copyWith(enabled: v);
                        setState(() => _draft = draft.copyWith(rules: next));
                      },
                      onEdit: () => _showRuleDialog(
                        context,
                        initial: draft.rules[i],
                        onSave: (updated) {
                          final next = [...draft.rules];
                          next[i] = updated;
                          setState(() => _draft = draft.copyWith(rules: next));
                        },
                      ),
                      onMoveUp: () {
                        final next = [...draft.rules];
                        final item = next.removeAt(i);
                        next.insert(i - 1, item);
                        setState(() => _draft = draft.copyWith(rules: next));
                      },
                      onMoveDown: () {
                        final next = [...draft.rules];
                        final item = next.removeAt(i);
                        next.insert(i + 1, item);
                        setState(() => _draft = draft.copyWith(rules: next));
                      },
                      onDelete: () {
                        final next = [...draft.rules]..removeAt(i);
                        setState(() => _draft = draft.copyWith(rules: next));
                      },
                    ),
                  SettingsNavRow(
                    icon: Icons.add_rounded,
                    title: '添加规则',
                    showChevron: false,
                    onTap: () => _showRuleDialog(
                      context,
                      onSave: (created) {
                        setState(
                          () => _draft = draft.copyWith(
                            rules: [...draft.rules, created],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: usingSamples
                    ? '实时预览 · 示例 ($keptCount/${previews.length})'
                    : '实时预览 ($keptCount/${previews.length})',
                children: [
                  for (final item in shownPreviews)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 5,
                            child: Text(
                              item.originalName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: scheme.onSurfaceVariant,
                                decoration: item.filteredOut
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (item.filteredOut)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.error.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '已过滤',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.error,
                                ),
                              ),
                            )
                          else ...[
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 14,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 4,
                              child: Text(
                                item.newName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: item.newName != item.originalName
                                      ? scheme.primary
                                      : scheme.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editPatternDialog(
    BuildContext context, {
    required String title,
    required String initial,
    required String hint,
    required ValueChanged<String> onSave,
  }) async {
    final ctrl = TextEditingController(text: initial);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(
              hintText: hint,
              suffixIcon: IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: ctrl.clear,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (ok == true) {
      onSave(ctrl.text.trim());
    }
  }

  Future<void> _showRuleDialog(
    BuildContext context, {
    NodeRenameRule? initial,
    required ValueChanged<NodeRenameRule> onSave,
  }) async {
    final patCtrl = TextEditingController(text: initial?.pattern ?? '');
    final repCtrl = TextEditingController(text: initial?.replacement ?? '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(initial == null ? '添加规则' : '编辑规则'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: patCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '匹配正则',
                  hintText: r'如 ^.*(香港|HK).*?(\d+).*$',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: repCtrl,
                decoration: const InputDecoration(
                  labelText: '替换模板',
                  hintText: r'支持 $1 $2 与 {sub}，留空则删除匹配内容',
                ),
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
            child: const Text('确定'),
          ),
        ],
      ),
    );

    if (ok == true && patCtrl.text.trim().isNotEmpty) {
      onSave(
        NodeRenameRule(
          id: initial?.id ?? generateId('rn'),
          pattern: patCtrl.text.trim(),
          replacement: repCtrl.text,
          enabled: initial?.enabled ?? true,
        ),
      );
    }
  }
}

class _RenameRuleRow extends StatelessWidget {
  const _RenameRuleRow({
    required this.rule,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onToggle,
    required this.onEdit,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onDelete,
  });

  final NodeRenameRule rule;
  final bool canMoveUp;
  final bool canMoveDown;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final repLabel = rule.replacement.isEmpty ? '删除匹配' : rule.replacement;

    return InkWell(
      onTap: onEdit,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          child: Row(
            children: [
              Transform.scale(
                scale: 0.82,
                child: Switch(value: rule.enabled, onChanged: onToggle),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      repLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      rule.pattern,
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
              if (canMoveUp)
                IconButton(
                  tooltip: '上移',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  icon: const Icon(Icons.arrow_upward_rounded),
                  onPressed: onMoveUp,
                ),
              if (canMoveDown)
                IconButton(
                  tooltip: '下移',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  icon: const Icon(Icons.arrow_downward_rounded),
                  onPressed: onMoveDown,
                ),
              IconButton(
                tooltip: '删除',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                icon: Icon(Icons.delete_outline, color: scheme.error),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
