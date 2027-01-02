import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/parser/node_rename_engine.dart';
import '../../core/utils/formatters.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/subscription_group.dart';
import '../../ui/adaptive_modal.dart';
import '../settings/settings_subscreens.dart';

String _displayGroupName(SubscriptionGroup group) =>
    group.id == 'default' && group.name == 'Default Group'
        ? tr('Default Group')
        : group.name;

List<(String, String)> _buildUaOptions() => [
      ('clash.meta/v1.19.36', 'Clash Meta'),
      ('mihomo/1.19.36', 'Mihomo'),
      ('sing-box 1.14.13', 'sing-box'),
      ('v2rayN/7.20', 'v2rayN'),
      ('__custom__', tr('Custom UA')),
    ];

// =============================================================================
// Sub-Screen 1: Manage Aggregated Group
// =============================================================================

class ManageAggregatedGroupScreen extends ConsumerWidget {
  const ManageAggregatedGroupScreen({
    super.key,
    required this.groupId,
  });

  final String groupId;

  String _formatHours(int h) => h >= 24 && h % 24 == 0
      ? trArgs('{days}d', {'days': h ~/ 24})
      : trArgs('{hours}h', {'hours': h});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final group =
        ui.data.groups.where((g) => g.id == groupId).firstOrNull;

    if (group == null) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('Manage Profiles'))),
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
        title: Text(tr('Manage Profiles')),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NodeNamingScreen(groupId: group.id),
                ),
              );
            },
            child: Text(tr('Node Naming')),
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
                title: tr('Group Settings'),
                children: [
                  SettingsNavRow(
                    icon: Icons.drive_file_rename_outline_rounded,
                    title: tr('Group Name'),
                    trailingValue: _displayGroupName(group),
                    onTap: () => _editGroupNameDialog(context, notifier, group),
                  ),
                  SettingsNavRow(
                    icon: Icons.schedule_rounded,
                    title: tr('Auto Update'),
                    trailingValue: autoOn
                        ? trArgs(
                            'Every {interval}',
                            {'interval': _formatHours(autoHours)},
                          )
                        : tr('Off'),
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
                    title: tr('Update When Connected'),
                    value: onlyConn,
                    onChanged: (v) => notifier.updateGroupMetadata(
                      group.copyWith(updateOnlyWhenConnected: v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: trArgs(
                  'Sub-Profiles ({count})',
                  {'count': group.sources.length},
                ),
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
                            SnackBar(
                              content: Text(
                                trArgs(
                                  'Split out "{name}"',
                                  {'name': src.name},
                                ),
                              ),
                            ),
                          );
                        }
                      },
                      onDelete: () async {
                        final src = group.sources[i];
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(tr('Delete Sub-Profile')),
                            content: Text(
                              trArgs(
                                'Delete "{name}" and its nodes?',
                                {'name': src.name},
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
                          await notifier.deleteAggregatedSource(
                            group.id,
                            src.id,
                          );
                        }
                      },
                    ),
                  SettingsNavRow(
                    icon: Icons.add_link_rounded,
                    title: tr('Add Subscription URL'),
                    showChevron: false,
                    onTap: () => _showAddSourceDialog(context, ref, group.id),
                  ),
                  if (mergeableSingles.isNotEmpty)
                    SettingsNavRow(
                      icon: Icons.merge_type_rounded,
                      title: tr('Merge Existing Profiles'),
                      trailingValue: '${mergeableSingles.length}',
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
                      title: tr('Ungroup'),
                      showChevron: false,
                      onTap: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(tr('Ungroup')),
                            content: Text(
                              trArgs(
                                'Split "{name}" back into {count} standalone profiles and restore original node names?',
                                {
                                  'name': _displayGroupName(group),
                                  'count': group.sources.length,
                                },
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: Text(tr('Cancel')),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: Text(tr('Split')),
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
                    title: tr('Delete Group'),
                    destructive: true,
                    showChevron: false,
                    onTap: () async {
                      final scheme = Theme.of(context).colorScheme;
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(tr('Delete Group')),
                          content: Text(
                            group.sources.isNotEmpty
                                ? trArgs(
                                    'Delete "{name}" and all {count} sub-profiles and nodes?',
                                    {
                                      'name': _displayGroupName(group),
                                      'count': group.sources.length,
                                    },
                                  )
                                : trArgs(
                                    'Delete "{name}"?',
                                    {'name': _displayGroupName(group)},
                                  ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: Text(tr('Cancel')),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: scheme.error,
                                foregroundColor: scheme.onError,
                              ),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: Text(tr('Delete')),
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
    final initialDisplayName = _displayGroupName(group);
    final ctrl = TextEditingController(text: initialDisplayName);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Group Name')),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Save')),
          ),
        ],
      ),
    );
    final trimmed = ctrl.text.trim();
    if (ok == true && trimmed.isNotEmpty) {
      final resolvedName = (group.id == 'default' &&
              group.name == 'Default Group' &&
              trimmed == initialDisplayName)
          ? 'Default Group'
          : trimmed;
      await notifier.updateGroupMetadata(
        group.copyWith(name: resolvedName),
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
          title: Text(tr('Auto Update')),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Enable Auto Update')),
                  value: enabled,
                  onChanged: (v) => setLocal(() => enabled = v),
                ),
                if (enabled) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: hoursCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: tr('Interval (Hours)'),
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
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Save')),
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
    final customUaCtrl = TextEditingController();
    String ua = kDefaultSubscriptionUserAgent;
    final uaOptions = _buildUaOptions();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('Add Subscription URL')),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Profile Name'),
                      hintText: tr('e.g. Core Cluster'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: tr('Subscription URL'),
                      hintText: 'https://example.com/profile',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: prefixCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Node Prefix'),
                      hintText: tr('Optional, e.g. Core · '),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: ua,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr('User-Agent')),
                    items: [
                      for (final opt in uaOptions)
                        DropdownMenuItem(
                          value: opt.$1,
                          child: Text(opt.$2, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setLocal(() => ua = v);
                    },
                  ),
                  if (ua == '__custom__') ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: customUaCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Custom User-Agent'),
                        hintText: 'mihomo/1.19.36',
                        isDense: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Add')),
            ),
          ],
        ),
      ),
    );

    if (ok == true && urlCtrl.text.trim().isNotEmpty) {
      final resolvedUa = ua == '__custom__'
          ? (customUaCtrl.text.trim().isEmpty
              ? kDefaultSubscriptionUserAgent
              : customUaCtrl.text.trim())
          : ua;
      try {
        final count = await ref
            .read(appStateProvider.notifier)
            .addSourceToAggregatedGroup(
              aggGroupId: aggGroupId,
              name: nameCtrl.text.trim(),
              url: urlCtrl.text.trim(),
              userAgent: resolvedUa,
              prefix: prefixCtrl.text,
            );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(trArgs('Fetched {count} nodes', {'count': count})),
            ),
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
        title: Text(tr('Edit Sub-Profile')),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(labelText: tr('Profile Name')),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: tr('Subscription URL'),
                    hintText: 'https://example.com/profile',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: prefixCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Node Prefix'),
                    hintText: tr('Optional, e.g. Core · '),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: uaCtrl,
                  decoration: InputDecoration(labelText: tr('User-Agent')),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Save')),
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
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 12),
                child: Text(
                  tr('Merge Existing Profiles'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SettingsSection(
                children: [
                  for (final g in singles)
                    SettingsNavRow(
                      icon: Icons.cloud_done_outlined,
                      title: _displayGroupName(g),
                      trailingValue: trArgs(
                        '{count} nodes',
                        {
                          'count': ref
                              .read(appStateProvider)
                              .nodesForGroup(g.id)
                              .length,
                        },
                      ),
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
          SnackBar(
            content: Text(
              trArgs('Merged "{name}"', {'name': _displayGroupName(picked)}),
            ),
          ),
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
                      '$prefixHint${trArgs('{count} nodes', {'count': nodeCount})}',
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
                  tooltip: tr('Move Up'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  icon: const Icon(Icons.arrow_upward_rounded),
                  onPressed: onMoveUp,
                ),
              if (canMoveDown)
                IconButton(
                  tooltip: tr('Move Down'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  icon: const Icon(Icons.arrow_downward_rounded),
                  onPressed: onMoveDown,
                ),
              IconButton(
                tooltip: tr('Split Profile'),
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                icon: Icon(
                  Icons.call_split_rounded,
                  color: scheme.onSurfaceVariant,
                ),
                onPressed: onSplitOut,
              ),
              IconButton(
                tooltip: tr('Delete'),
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
// Sub-Screen 2: Node Cleaning, Regex Renaming & Live Preview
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
      name: 'Portal: example.com - 128GB Remaining',
      protocol: ProxyProtocol.vless,
      server: '1.1.1.1',
      port: 443,
    ),
    ProxyNode(
      id: 's1',
      groupId: '_sample',
      name: '[Core] Hong Kong BGP 01 [1.5x]',
      protocol: ProxyProtocol.vless,
      server: 'hk1.example.com',
      port: 443,
    ),
    ProxyNode(
      id: 's2',
      groupId: '_sample',
      name: 'HK-Cloud-Edge-Node-03',
      protocol: ProxyProtocol.trojan,
      server: 'hk2.example.com',
      port: 443,
    ),
    ProxyNode(
      id: 's3',
      groupId: '_sample',
      name: 'Tokyo-JP-Relay-Node-A',
      protocol: ProxyProtocol.anytls,
      server: 'jp1.example.com',
      port: 443,
    ),
    ProxyNode(
      id: 's4',
      groupId: '_sample',
      name: 'US-LosAngeles-Core-02',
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
        appBar: AppBar(title: Text(tr('Node Naming'))),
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
        title: Text(tr('Node Naming')),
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
            child: Text(tr('Presets')),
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
              child: Text(tr('Save')),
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
                title: tr('Quick Clean'),
                children: [
                  SettingsSwitchRow(
                    icon: Icons.filter_alt_outlined,
                    title: tr('Filter Info Nodes'),
                    value: draft.filterInfoNodes,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(filterInfoNodes: v),
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.cleaning_services_outlined,
                    title: tr('Strip Emoji'),
                    value: draft.stripEmoji,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(stripEmoji: v),
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.format_list_numbered_rounded,
                    title: tr('Auto-Number Duplicates'),
                    value: draft.autoNumberDuplicates,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(autoNumberDuplicates: v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: tr('Filter Rules'),
                children: [
                  SettingsNavRow(
                    icon: Icons.block_outlined,
                    title: tr('Exclude Regex'),
                    trailingValue: draft.excludePattern.isEmpty
                        ? tr('Not Set')
                        : draft.excludePattern,
                    onTap: () => _editPatternDialog(
                      context,
                      title: tr('Exclude Regex'),
                      initial: draft.excludePattern,
                      hint: tr('e.g. trial|test|3x'),
                      onSave: (v) => setState(
                        () => _draft = draft.copyWith(excludePattern: v),
                      ),
                    ),
                  ),
                  SettingsNavRow(
                    icon: Icons.check_circle_outline_rounded,
                    title: tr('Include Regex'),
                    trailingValue: draft.includePattern.isEmpty
                        ? tr('Not Set')
                        : draft.includePattern,
                    onTap: () => _editPatternDialog(
                      context,
                      title: tr('Include Regex'),
                      initial: draft.includePattern,
                      hint: tr('e.g. HK|JP|SG|US'),
                      onSave: (v) => setState(
                        () => _draft = draft.copyWith(includePattern: v),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: trArgs(
                  'Regex Rename ({count})',
                  {'count': draft.rules.length},
                ),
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
                    title: tr('Add Rule'),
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
                    ? trArgs(
                        'Live Preview · Sample ({kept}/{total})',
                        {'kept': keptCount, 'total': previews.length},
                      )
                    : trArgs(
                        'Live Preview ({kept}/{total})',
                        {'kept': keptCount, 'total': previews.length},
                      ),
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
                                tr('Filtered'),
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
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('OK')),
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
        title: Text(initial == null ? tr('Add Rule') : tr('Edit Rule')),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: patCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: tr('Match Regex'),
                  hintText: tr(r'e.g. ^.*(Hong Kong|HK).*?(\d+).*$'),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: repCtrl,
                decoration: InputDecoration(
                  labelText: tr('Replacement'),
                  hintText: tr(r'Supports $1, $2, {sub}; empty deletes match'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('OK')),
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
    final repLabel = rule.replacement.isEmpty
        ? tr('Delete Match')
        : rule.replacement;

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
                  tooltip: tr('Move Up'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  icon: const Icon(Icons.arrow_upward_rounded),
                  onPressed: onMoveUp,
                ),
              if (canMoveDown)
                IconButton(
                  tooltip: tr('Move Down'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  icon: const Icon(Icons.arrow_downward_rounded),
                  onPressed: onMoveDown,
                ),
              IconButton(
                tooltip: tr('Delete'),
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
