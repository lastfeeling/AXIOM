import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/subscription_group.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/desktop_chrome.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';
import '../../ui/local_profile_import.dart';
import '../settings/settings_subscreens.dart';
import 'subscription_subscreens.dart';

String _displayGroupName(SubscriptionGroup group) =>
    group.id == 'default' && group.name == 'Default Group'
        ? tr('Default Group')
        : group.name;

String _formatIntervalHours(int h) => h >= 24 && h % 24 == 0
    ? trArgs('{days}d', {'days': h ~/ 24})
    : trArgs('{hours}h', {'hours': h});

/// Unified single-column Profiles screen supporting both standalone profiles
/// and full-width Aggregated Groups with nested 1-per-row sources.
class SubscriptionsScreen extends ConsumerStatefulWidget {
  const SubscriptionsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<SubscriptionsScreen> createState() =>
      _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends ConsumerState<SubscriptionsScreen> {
  bool _searching = false;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final liquidGlass = settings.liquidGlassEnabled;
    final visible = ui.visibleGroups;
    final hasRemote = visible.any((g) => g.isRemote);
    final progress = ui.batchUpdateProgress;

    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? visible
        : visible.where((g) {
            if (g.name.toLowerCase().contains(q) ||
                _displayGroupName(g).toLowerCase().contains(q)) {
              return true;
            }
            return g.sources.any((s) => s.name.toLowerCase().contains(q));
          }).toList();

    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final hPad = isWide ? 24.0 : 16.0;
    final bPad = isWide ? 28.0 : (widget.embedded ? 116.0 : 96.0);

    Widget buildItem(SubscriptionGroup g) {
      final nodeCount = ui.nodesForGroup(g.id).length;
      final isSelected = g.id == ui.activeGroup.id;
      final refreshErr = ui.refreshErrorsByGroupId[g.id];

      if (g.isAggregated) {
        return _AggregatedSubscriptionCard(
          group: g,
          nodeCount: nodeCount,
          sourceNodeCountOf: (srcId) => ui.activeNodeCountForSource(g.id, srcId),
          selected: isSelected,
          liquidGlass: liquidGlass,
          isUpdating: ui.isUpdatingSubscription,
          refreshError: refreshErr,
          onTap: () {
            HapticFeedback.selectionClick();
            notifier.selectGroup(g.id);
          },
          onRefreshGroup: g.isRemote ? () => _refreshSingle(context, g) : null,
          onRefreshSource: (src) => _refreshSource(context, g.id, src),
          onManageSources: () => _pushPage(
            context,
            ManageAggregatedGroupScreen(groupId: g.id),
          ),
          onMoreActions: () => _showGroupActionSheet(context, g),
        );
      }

      return _CompactSubscriptionCard(
        group: g,
        settings: settings,
        nodeCount: nodeCount,
        selected: isSelected,
        liquidGlass: liquidGlass,
        isUpdating: ui.isUpdatingSubscription,
        refreshError: refreshErr,
        onTap: () {
          HapticFeedback.selectionClick();
          notifier.selectGroup(g.id);
        },
        onRefresh: g.isRemote ? () => _refreshSingle(context, g) : null,
        onMoreActions: () => _showGroupActionSheet(context, g),
      );
    }

    final bodyWidget = filtered.isEmpty
        ? Center(
            child: Text(
              q.isNotEmpty ? tr('No matching profiles') : tr('No profiles'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          )
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(hPad, isWide ? 16 : 8, hPad, bPad),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, idx) => buildItem(filtered[idx]),
              ),
            ),
          );

    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: isWide
          ? null
          : AppBar(
              title: _searching
                  ? TextField(
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: tr('Search profiles'),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    )
                  : Text(tr('Profiles')),
              actions: [
                if (visible.length >= 4 || _searching)
                  IconButton(
                    tooltip:
                        _searching ? tr('Close search') : tr('Search profiles'),
                    icon: Icon(
                      _searching ? Icons.close_rounded : Icons.search_rounded,
                    ),
                    onPressed: () => setState(() {
                      _searching = !_searching;
                      if (!_searching) _query = '';
                    }),
                  ),
                if (hasRemote)
                  progress != null
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${progress.completed}/${progress.total}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : IconButton(
                          tooltip: tr('Update All'),
                          icon: const Icon(Icons.sync_rounded),
                          onPressed: ui.isUpdatingSubscription
                              ? null
                              : () => _refreshAll(context),
                        ),
                IconButton(
                  tooltip: tr('Import File'),
                  icon: const Icon(Icons.upload_file_outlined),
                  onPressed: () => importLocalProfileWithDialog(context, ref),
                ),
                IconButton(
                  tooltip: tr('New Group'),
                  icon: const Icon(Icons.create_new_folder_outlined),
                  onPressed: () => _showNewGroupTypeSheet(context),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                    ),
                    onPressed: () => _showAddSubscriptionDialog(context),
                    icon: const Icon(Icons.add_link_rounded, size: 17),
                    label: Text(tr('Add Profile')),
                  ),
                ),
              ],
            ),
      body: isWide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DesktopSheetTopBar(
                  title: tr('Profiles'),
                  trailing: [
                    DesktopInlineSearch(
                      hintText: tr('Search profiles'),
                      value: _query,
                      width: MediaQuery.sizeOf(context).width >= 1040
                          ? 200
                          : 150,
                      onChanged: (v) => setState(() => _query = v),
                      onClear: () => setState(() => _query = ''),
                    ),
                    const SizedBox(width: 8),
                    if (hasRemote) ...[
                      DesktopActionButton(
                        label: progress != null
                            ? '${progress.completed}/${progress.total}'
                            : tr('Update All'),
                        leadingWidget: progress != null
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                ),
                              )
                            : null,
                        icon: progress != null ? null : Icons.sync_rounded,
                        onTap: ui.isUpdatingSubscription
                            ? null
                            : () => _refreshAll(context),
                      ),
                      const SizedBox(width: 8),
                    ],
                    DesktopIconButton(
                      icon: Icons.upload_file_outlined,
                      tooltip: tr('Import File'),
                      onTap: () => importLocalProfileWithDialog(context, ref),
                    ),
                    const SizedBox(width: 4),
                    DesktopIconButton(
                      icon: Icons.create_new_folder_outlined,
                      tooltip: tr('New Group'),
                      onTap: () => _showNewGroupTypeSheet(context),
                    ),
                    const SizedBox(width: 8),
                    DesktopActionButton(
                      label: tr('Add Profile'),
                      icon: Icons.add_link_rounded,
                      primary: true,
                      onTap: () => _showAddSubscriptionDialog(context),
                    ),
                  ],
                ),
                Expanded(child: bodyWidget),
              ],
            )
          : bodyWidget,
    );

    if (widget.embedded) return scaffold;
    return LiquidGlassBackdrop(
      enabled: liquidGlass,
      child: scaffold,
    );
  }

  void _pushPage(BuildContext context, Widget page) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  Future<void> _refreshSingle(
    BuildContext context,
    SubscriptionGroup group,
  ) async {
    try {
      final count = await ref
          .read(appStateProvider.notifier)
          .refreshSubscription(group.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              trArgs(
                'Updated "{name}" ({count} nodes)',
                {'name': _displayGroupName(group), 'count': count},
              ),
            ),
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

  Future<void> _refreshSource(
    BuildContext context,
    String aggGroupId,
    SubscriptionSource source,
  ) async {
    try {
      final count = await ref
          .read(appStateProvider.notifier)
          .refreshAggregatedSource(aggGroupId, source.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              trArgs(
                'Updated "{name}" ({count} nodes)',
                {'name': source.name, 'count': count},
              ),
            ),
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

  Future<void> _refreshAll(BuildContext context) async {
    final res =
        await ref.read(appStateProvider.notifier).refreshAllSubscriptions();
    if (!context.mounted) return;
    final msg = res.failed == 0
        ? trArgs('Updated all ({succeeded})', {'succeeded': res.succeeded})
        : trArgs(
            'Updated: {succeeded} succeeded, {failed} failed',
            {'succeeded': res.succeeded, 'failed': res.failed},
          );
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _showNewGroupTypeSheet(BuildContext context) async {
    final choice = await showAdaptiveModal<String>(
      context: context,
      desktopMaxWidth: 380,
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
                  tr('New Group'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SettingsSection(
                children: [
                  SettingsNavRow(
                    icon: Icons.upload_file_outlined,
                    title: tr('Import File'),
                    onTap: () => Navigator.pop(ctx, 'file'),
                  ),
                  SettingsNavRow(
                    icon: Icons.hub_rounded,
                    title: tr('Aggregated Group'),
                    onTap: () => Navigator.pop(ctx, 'agg'),
                  ),
                  SettingsNavRow(
                    icon: Icons.folder_outlined,
                    title: tr('Local Group'),
                    onTap: () => Navigator.pop(ctx, 'local'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (!context.mounted || choice == null) return;
    if (choice == 'file') {
      await importLocalProfileWithDialog(context, ref);
    } else if (choice == 'agg') {
      await _showCreateAggregatedGroupDialog(context);
    } else if (choice == 'local') {
      await _showAddLocalGroupDialog(context);
    }
  }

  Future<void> _showCreateAggregatedGroupDialog(
    BuildContext context, {
    String? preselectSingleGroupId,
  }) async {
    final ui = ref.read(appStateProvider);
    final singles = ui.data.groups
        .where((g) => g.id != 'default' && !g.isAggregated && g.isRemote)
        .toList();

    final nameCtrl = TextEditingController(text: tr('Core Cluster'));
    final urlCtrl = TextEditingController();
    final urlNameCtrl = TextEditingController();
    final selectedIds = <String>{
      ?preselectSingleGroupId,
    };
    bool useStandardPreset = true;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('Aggregated Group')),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: tr('Group Name'),
                      hintText: tr('e.g. Core Cluster'),
                    ),
                  ),
                  if (singles.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      tr('Merge Existing Profiles'),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final g in singles)
                          FilterChip(
                            showCheckmark: false,
                            label: Text(_displayGroupName(g)),
                            selected: selectedIds.contains(g.id),
                            onSelected: (v) => setLocal(() {
                              if (v) {
                                selectedIds.add(g.id);
                              } else {
                                selectedIds.remove(g.id);
                              }
                            }),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlNameCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Profile Name'),
                      hintText: tr('Optional'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: urlCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Subscription URL'),
                      hintText: 'https://example.com/profile',
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      tr('Standard Region Naming & Auto-Number'),
                      style: const TextStyle(fontSize: 14),
                    ),
                    value: useStandardPreset,
                    onChanged: (v) => setLocal(() => useStandardPreset = v),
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
              child: Text(tr('Create')),
            ),
          ],
        ),
      ),
    );

    if (ok == true && context.mounted) {
      final naming = useStandardPreset
          ? GroupNamingConfig(
              filterInfoNodes: true,
              stripEmoji: true,
              autoNumberDuplicates: true,
              rules: GroupNamingConfig.standardRegionPresets(),
            )
          : const GroupNamingConfig.aggregatedDefaults();

      final newUrl = urlCtrl.text.trim();
      await ref.read(appStateProvider.notifier).createAggregatedGroup(
            name: nameCtrl.text.trim(),
            mergeGroupIds: selectedIds.toList(),
            newSources: newUrl.isNotEmpty
                ? [
                    (
                      name: urlNameCtrl.text.trim().isEmpty
                          ? trArgs('Profile {index}', {'index': 1})
                          : urlNameCtrl.text.trim(),
                      url: newUrl,
                      userAgent: kDefaultSubscriptionUserAgent,
                      prefix: '',
                    ),
                  ]
                : const [],
            namingConfig: naming,
          );
    }
  }

  Future<void> _showMergeSingleIntoSheet(
    BuildContext context,
    SubscriptionGroup singleGroup,
  ) async {
    final aggGroups = ref
        .read(appStateProvider)
        .data
        .groups
        .where((g) => g.isAggregated)
        .toList();

    if (aggGroups.isEmpty) {
      await _showCreateAggregatedGroupDialog(
        context,
        preselectSingleGroupId: singleGroup.id,
      );
      return;
    }

    final choice = await showAdaptiveModal<String>(
      context: context,
      desktopMaxWidth: 400,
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
                  tr('Merge into Group'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SettingsSection(
                children: [
                  for (final g in aggGroups)
                    SettingsNavRow(
                      icon: Icons.hub_rounded,
                      title: _displayGroupName(g),
                      trailingValue: trArgs(
                        '{count} profiles',
                        {'count': g.sources.length},
                      ),
                      showChevron: false,
                      onTap: () => Navigator.pop(ctx, g.id),
                    ),
                  SettingsNavRow(
                    icon: Icons.add_rounded,
                    title: tr('New Aggregated Group'),
                    showChevron: false,
                    onTap: () => Navigator.pop(ctx, '_new'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (!context.mounted || choice == null) return;
    if (choice == '_new') {
      await _showCreateAggregatedGroupDialog(
        context,
        preselectSingleGroupId: singleGroup.id,
      );
    } else {
      await ref.read(appStateProvider.notifier).mergeSingleGroupIntoAggregated(
            singleGroupId: singleGroup.id,
            targetAggGroupId: choice,
          );
    }
  }

  Future<void> _showGroupActionSheet(
    BuildContext context,
    SubscriptionGroup group,
  ) async {
    final notifier = ref.read(appStateProvider.notifier);
    final action = await showAdaptiveModal<String>(
      context: context,
      desktopMaxWidth: 380,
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
                  _displayGroupName(group),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SettingsSection(
                children: [
                  SettingsNavRow(
                    icon: group.isPinned
                        ? Icons.push_pin_outlined
                        : Icons.push_pin_rounded,
                    title: group.isPinned ? tr('Unpin') : tr('Pin Group'),
                    showChevron: false,
                    onTap: () => Navigator.pop(ctx, 'pin'),
                  ),
                  if (group.isRemote)
                    SettingsNavRow(
                      icon: Icons.refresh_rounded,
                      title: tr('Update Now'),
                      showChevron: false,
                      onTap: () => Navigator.pop(ctx, 'refresh'),
                    ),
                  if (group.isAggregated)
                    SettingsNavRow(
                      icon: Icons.tune_rounded,
                      title: tr('Manage Profiles'),
                      onTap: () => Navigator.pop(ctx, 'manage'),
                    )
                  else ...[
                    if (group.isRemote)
                      SettingsNavRow(
                        icon: Icons.hub_rounded,
                        title: tr('Merge into Group'),
                        onTap: () => Navigator.pop(ctx, 'merge'),
                      ),
                    SettingsNavRow(
                      icon: Icons.edit_outlined,
                      title: tr('Edit Settings'),
                      onTap: () => Navigator.pop(ctx, 'edit'),
                    ),
                  ],
                  if (!group.isFullProfile)
                    SettingsNavRow(
                      icon: Icons.drive_file_rename_outline_rounded,
                      title: tr('Node Naming'),
                      onTap: () => Navigator.pop(ctx, 'naming'),
                    ),
                  if (group.isAggregated && group.sources.isNotEmpty)
                    SettingsNavRow(
                      icon: Icons.call_split_rounded,
                      title: tr('Ungroup'),
                      showChevron: false,
                      onTap: () => Navigator.pop(ctx, 'ungroup'),
                    ),
                  if (group.id != 'default')
                    SettingsNavRow(
                      icon: Icons.delete_outline,
                      title: group.isAggregated
                          ? tr('Delete Group')
                          : tr('Delete Profile'),
                      destructive: true,
                      showChevron: false,
                      onTap: () => Navigator.pop(ctx, 'delete'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (!context.mounted || action == null) return;
    switch (action) {
      case 'pin':
        await notifier.toggleGroupPinned(group.id);
      case 'refresh':
        await _refreshSingle(context, group);
      case 'manage':
        _pushPage(context, ManageAggregatedGroupScreen(groupId: group.id));
      case 'naming':
        _pushPage(context, NodeNamingScreen(groupId: group.id));
      case 'merge':
        await _showMergeSingleIntoSheet(context, group);
      case 'edit':
        await _showEditGroupDialog(context, group);
      case 'ungroup':
        final ok = await _confirmUngroupDialog(context, group);
        if (ok && context.mounted) {
          final count = await notifier.ungroupAggregatedGroup(group.id);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  trArgs('Ungrouped into {count} profiles', {'count': count}),
                ),
              ),
            );
          }
        }
      case 'delete':
        final ok = await _confirmDeleteGroupDialog(context, group);
        if (ok) {
          await notifier.deleteGroup(group.id);
        }
    }
  }

  Future<bool> _confirmUngroupDialog(
    BuildContext context,
    SubscriptionGroup group,
  ) async {
    final res = await showDialog<bool>(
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
    return res == true;
  }

  Future<bool> _confirmDeleteGroupDialog(
    BuildContext context,
    SubscriptionGroup group,
  ) async {
    final scheme = Theme.of(context).colorScheme;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          group.isAggregated ? tr('Delete Group') : tr('Delete Profile'),
        ),
        content: Text(
          group.isAggregated && group.sources.isNotEmpty
              ? trArgs(
                  'Delete "{name}" and all {count} sub-profiles and nodes? (Use "Ungroup" to keep sub-profiles.)',
                  {
                    'name': _displayGroupName(group),
                    'count': group.sources.length,
                  },
                )
              : trArgs(
                  'Delete "{name}" and all its nodes?',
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
    return res == true;
  }

  Future<void> _showAddLocalGroupDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Local Group')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            labelText: tr('Group Name'),
            hintText: tr('e.g. Self-Hosted'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Create')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(appStateProvider.notifier).addLocalGroup(ctrl.text);
    }
  }

  Future<void> _showAddSubscriptionDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final customUaCtrl = TextEditingController();
    String userAgent = kDefaultSubscriptionUserAgent;
    ProfileMode mode = ProfileMode.nodeList;
    bool autoUpdate = false;
    int customHours = 24;
    bool onlyConnected = false;
    final hoursCtrl = TextEditingController(text: customHours.toString());

    final uaOptions = [
      ('clash.meta/v1.19.36', 'Clash Meta'),
      ('mihomo/1.19.36', 'Mihomo'),
      ('sing-box 1.14.13', 'sing-box'),
      ('v2rayN/7.20', 'v2rayN'),
      ('__custom__', tr('Custom UA')),
    ];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          return AlertDialog(
            title: Text(tr('Add Profile')),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                    DropdownButtonFormField<String>(
                      initialValue: userAgent,
                      isExpanded: true,
                      decoration:
                          InputDecoration(labelText: tr('User-Agent')),
                      items: [
                        for (final opt in uaOptions)
                          DropdownMenuItem(
                            value: opt.$1,
                            child:
                                Text(opt.$2, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setLocal(() => userAgent = v);
                      },
                    ),
                    if (userAgent == '__custom__') ...[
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
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ProfileMode>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: ProfileMode.nodeList,
                            label: Text(tr('Node List')),
                          ),
                          ButtonSegment(
                            value: ProfileMode.fullProfile,
                            label: Text(tr('Full Config')),
                          ),
                        ],
                        selected: {mode},
                        onSelectionChanged: (s) =>
                            setLocal(() => mode = s.first),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        tr('Update When Connected'),
                        style: const TextStyle(fontSize: 14),
                      ),
                      value: onlyConnected,
                      onChanged: (v) => setLocal(() => onlyConnected = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        tr('Auto Update'),
                        style: const TextStyle(fontSize: 14),
                      ),
                      value: autoUpdate,
                      onChanged: (v) => setLocal(() => autoUpdate = v),
                    ),
                    if (autoUpdate) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final h in const [1, 6, 12, 24, 72, 168])
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              showCheckmark: false,
                              label: Text(_formatIntervalHours(h)),
                              selected: customHours == h,
                              onSelected: (_) => setLocal(() {
                                customHours = h;
                                hoursCtrl.text = '$h';
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: hoursCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: tr('Interval (Hours)'),
                          isDense: true,
                        ),
                        onChanged: (v) {
                          final parsed = int.tryParse(v.trim());
                          if (parsed != null && parsed >= 1) {
                            setLocal(() => customHours = parsed.clamp(1, 720));
                          }
                        },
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
                child: Text(tr('Save')),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true && urlCtrl.text.trim().isNotEmpty && context.mounted) {
      final resolvedUserAgent = userAgent == '__custom__'
          ? (customUaCtrl.text.trim().isEmpty
              ? kDefaultSubscriptionUserAgent
              : customUaCtrl.text.trim())
          : userAgent;
      try {
        final count =
            await ref.read(appStateProvider.notifier).addAndFetchSubscription(
                  name: nameCtrl.text.trim(),
                  url: urlCtrl.text.trim(),
                  userAgent: resolvedUserAgent,
                  profileMode: mode,
                  autoUpdateEnabled: autoUpdate,
                  customAutoUpdateHours: customHours,
                  updateOnlyWhenConnected: onlyConnected,
                );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                trArgs('Added profile ({count} nodes)', {'count': count}),
              ),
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

  Future<void> _showEditGroupDialog(
    BuildContext context,
    SubscriptionGroup group,
  ) async {
    final settings = ref.read(appStateProvider).data.settings;
    final initialDisplayName = _displayGroupName(group);
    final nameCtrl = TextEditingController(text: initialDisplayName);
    final urlCtrl = TextEditingController(text: group.url ?? '');
    final uaCtrl = TextEditingController(text: group.userAgent);
    ProfileMode mode = group.profileMode;
    NodeSortMode sortMode = group.sortMode;

    bool autoUpdate = group.effectiveAutoUpdateEnabled(
      globalDefault: settings.autoUpdateSubscriptions,
    );
    int customHours = group.effectiveAutoUpdateHours(
      globalDefaultHours: settings.autoUpdateIntervalHours,
    );
    bool onlyConnected = group.effectiveUpdateOnlyWhenConnected(
      globalDefault: settings.updateSubOnlyWhenConnected,
    );
    final hoursCtrl = TextEditingController(text: customHours.toString());

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final isRemoteUrl = urlCtrl.text.trim().isNotEmpty || group.isRemote;
          return AlertDialog(
            title: Text(tr('Edit Profile')),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(labelText: tr('Name')),
                    ),
                    if (group.isRemote) ...[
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
                        controller: uaCtrl,
                        decoration:
                            InputDecoration(labelText: tr('User-Agent')),
                      ),
                    ],
                    if (group.rawFormat != RawProfileFormat.none ||
                        group.isRemote) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<ProfileMode>(
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(
                              value: ProfileMode.nodeList,
                              label: Text(tr('Node List')),
                            ),
                            ButtonSegment(
                              value: ProfileMode.fullProfile,
                              label: Text(tr('Full Config')),
                            ),
                          ],
                          selected: {mode},
                          onSelectionChanged: (s) =>
                              setLocal(() => mode = s.first),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<NodeSortMode>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: NodeSortMode.defaultOrder,
                            label: Text(tr('Default')),
                          ),
                          ButtonSegment(
                            value: NodeSortMode.latency,
                            label: Text(tr('By Latency')),
                          ),
                          ButtonSegment(
                            value: NodeSortMode.name,
                            label: Text(tr('By Name')),
                          ),
                        ],
                        selected: {sortMode},
                        onSelectionChanged: (s) =>
                            setLocal(() => sortMode = s.first),
                      ),
                    ),
                    if (isRemoteUrl) ...[
                      const SizedBox(height: 10),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          tr('Update When Connected'),
                          style: const TextStyle(fontSize: 14),
                        ),
                        value: onlyConnected,
                        onChanged: (v) => setLocal(() => onlyConnected = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          tr('Auto Update'),
                          style: const TextStyle(fontSize: 14),
                        ),
                        value: autoUpdate,
                        onChanged: (v) => setLocal(() => autoUpdate = v),
                      ),
                      if (autoUpdate) ...[
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final h in const [1, 6, 12, 24, 72, 168])
                              ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                showCheckmark: false,
                                label: Text(_formatIntervalHours(h)),
                                selected: customHours == h,
                                onSelected: (_) => setLocal(() {
                                  customHours = h;
                                  hoursCtrl.text = '$h';
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: hoursCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: tr('Interval (Hours)'),
                            isDense: true,
                          ),
                          onChanged: (v) {
                            final parsed = int.tryParse(v.trim());
                            if (parsed != null && parsed >= 1) {
                              setLocal(
                                () => customHours = parsed.clamp(1, 720),
                              );
                            }
                          },
                        ),
                      ],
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
                child: Text(tr('Save')),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true) {
      final parsedHours = int.tryParse(hoursCtrl.text.trim()) ?? customHours;
      final editedName = nameCtrl.text.trim();
      final resolvedName = editedName.isEmpty
          ? group.name
          : (group.id == 'default' &&
                  group.name == 'Default Group' &&
                  editedName == initialDisplayName)
              ? 'Default Group'
              : editedName;
      await ref.read(appStateProvider.notifier).updateGroupMetadata(
            group.copyWith(
              name: resolvedName,
              url: group.isRemote ? urlCtrl.text.trim() : null,
              userAgent: group.isRemote
                  ? (uaCtrl.text.trim().isEmpty
                      ? kDefaultSubscriptionUserAgent
                      : uaCtrl.text.trim())
                  : null,
              profileMode: mode,
              sortMode: sortMode,
              autoUpdateEnabled: group.isRemote ? autoUpdate : null,
              customAutoUpdateHours:
                  group.isRemote ? parsedHours.clamp(1, 720) : null,
              updateOnlyWhenConnected: group.isRemote ? onlyConnected : null,
            ),
          );
    }
  }
}

// =============================================================================
// Full-Width Container Card for Aggregated Groups
// =============================================================================

class _AggregatedSubscriptionCard extends StatelessWidget {
  const _AggregatedSubscriptionCard({
    required this.group,
    required this.nodeCount,
    required this.sourceNodeCountOf,
    required this.selected,
    required this.liquidGlass,
    required this.isUpdating,
    required this.refreshError,
    required this.onTap,
    this.onRefreshGroup,
    required this.onRefreshSource,
    required this.onManageSources,
    required this.onMoreActions,
  });

  final SubscriptionGroup group;
  final int nodeCount;
  final int Function(String sourceId) sourceNodeCountOf;
  final bool selected;
  final bool liquidGlass;
  final bool isUpdating;
  final String? refreshError;
  final VoidCallback onTap;
  final VoidCallback? onRefreshGroup;
  final ValueChanged<SubscriptionSource> onRefreshSource;
  final VoidCallback onManageSources;
  final VoidCallback onMoreActions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final aggInfo = group.aggregatedTrafficInfo;

    return GestureDetector(
      onSecondaryTapUp: (_) => onMoreActions(),
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onMoreActions();
      },
      child: LiquidGlassCard(
        liquidGlass: liquidGlass,
        highlighted: selected,
        borderRadius: 20,
        padding: const EdgeInsets.fromLTRB(14, 11, 10, 12),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Row: Icon + Group Name + Pin + Node Count + Refresh + More
            Row(
              children: [
                Icon(
                  Icons.hub_rounded,
                  size: 19,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          _displayGroupName(group),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: selected ? scheme.primary : scheme.onSurface,
                          ),
                        ),
                      ),
                      if (group.isPinned) ...[
                        const SizedBox(width: 5),
                        Icon(
                          Icons.push_pin_rounded,
                          size: 13.5,
                          color: scheme.primary,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  trArgs('{count} nodes', {'count': nodeCount}),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (refreshError != null) ...[
                  const SizedBox(width: 6),
                  _MiniBadge(label: tr('Error'), color: scheme.error),
                ],
                if (onRefreshGroup != null)
                  SizedBox(
                    width: 32,
                    height: 30,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      iconSize: 19,
                      tooltip: tr('Update Group'),
                      onPressed: isUpdating ? null : onRefreshGroup,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ),
                SizedBox(
                  width: 32,
                  height: 30,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    iconSize: 19,
                    tooltip: tr('More Actions'),
                    onPressed: onMoreActions,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),

            if (aggInfo != null && aggInfo.totalBytes > 0) ...[
              const SizedBox(height: 3),
              Padding(
                padding: const EdgeInsets.only(left: 28, right: 6, bottom: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          trArgs(
                            'Total {used} / {total}',
                            {
                              'used': formatBytes(aggInfo.usedBytes),
                              'total': formatBytes(aggInfo.totalBytes),
                            },
                          ),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      trArgs(
                        '{count} profiles',
                        {'count': group.sources.length},
                      ),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Inner 1-per-row sub-subscription blocks
            if (group.sources.isEmpty) ...[
              const SizedBox(height: 6),
              Material(
                color: MifanSurfaceLevel.block.colorOf(scheme),
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onManageSources,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.add_link_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          tr('Add Profile'),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ] else
              for (final src in group.sources) ...[
                const SizedBox(height: 7),
                _AggregatedSourceRowBlock(
                  source: src,
                  nodeCount: sourceNodeCountOf(src.id),
                  isUpdating: isUpdating,
                  onRefresh: src.enabled && src.url.trim().isNotEmpty
                      ? () => onRefreshSource(src)
                      : null,
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _AggregatedSourceRowBlock extends StatelessWidget {
  const _AggregatedSourceRowBlock({
    required this.source,
    required this.nodeCount,
    required this.isUpdating,
    this.onRefresh,
  });

  final SubscriptionSource source;
  final int nodeCount;
  final bool isUpdating;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final info = source.trafficInfo;
    final hasTraffic = info != null && info.totalBytes > 0;
    final metaParts = <String>[
      if (info?.expireDate != null)
        info!.isExpired ? tr('Expired') : formatDateOnly(info.expireDate),
      if (source.lastUpdatedAt != null) formatTimestamp(source.lastUpdatedAt),
    ];

    final showSecondRow = source.enabled &&
        (hasTraffic || metaParts.isNotEmpty || source.lastError != null);

    return Opacity(
      opacity: source.enabled ? 1.0 : 0.55,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 9),
        decoration: BoxDecoration(
          color: MifanSurfaceLevel.block.colorOf(scheme),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    source.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (!source.enabled)
                  _MiniBadge(label: tr('Disabled'), color: scheme.outline)
                else ...[
                  Text(
                    trArgs('{count} nodes', {'count': nodeCount}),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (onRefresh != null) ...[
                    const SizedBox(width: 2),
                    SizedBox(
                      width: 28,
                      height: 26,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        iconSize: 16,
                        tooltip: tr('Update Profile'),
                        onPressed: isUpdating ? null : onRefresh,
                        icon: Icon(
                          Icons.refresh_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
            if (showSecondRow) ...[
              if (hasTraffic) ...[
                const SizedBox(height: 5),
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: info.usageRatio,
                      minHeight: 3.5,
                      backgroundColor: MifanSurfaceLevel.inset.colorOf(scheme),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Row(
                  children: [
                    if (hasTraffic)
                      Text(
                        '${formatBytes(info.usedBytes)} / ${formatBytes(info.totalBytes)}',
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    const Spacer(),
                    if (source.lastError != null)
                      _MiniBadge(label: tr('Failed'), color: scheme.error)
                    else if (metaParts.isNotEmpty)
                      Text(
                        metaParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: info?.isExpired == true
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Compact Single-Subscription Card
// =============================================================================

class _CompactSubscriptionCard extends StatelessWidget {
  const _CompactSubscriptionCard({
    required this.group,
    required this.settings,
    required this.nodeCount,
    required this.selected,
    required this.liquidGlass,
    required this.isUpdating,
    required this.refreshError,
    required this.onTap,
    this.onRefresh,
    required this.onMoreActions,
  });

  final SubscriptionGroup group;
  final AppSettings settings;
  final int nodeCount;
  final bool selected;
  final bool liquidGlass;
  final bool isUpdating;
  final String? refreshError;
  final VoidCallback onTap;
  final VoidCallback? onRefresh;
  final VoidCallback onMoreActions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final info = group.trafficInfo;
    final autoOn = group.isRemote &&
        group.effectiveAutoUpdateEnabled(
          globalDefault: settings.autoUpdateSubscriptions,
        );
    final autoHours = group.effectiveAutoUpdateHours(
      globalDefaultHours: settings.autoUpdateIntervalHours,
    );
    final onlyConn = group.isRemote &&
        group.effectiveUpdateOnlyWhenConnected(
          globalDefault: settings.updateSubOnlyWhenConnected,
        );

    final metaParts = <String>[
      if (group.isFullProfile) tr('Full Config') else tr('Node List'),
      if (group.lastUpdatedAt != null) formatTimestamp(group.lastUpdatedAt),
    ];

    return GestureDetector(
      onSecondaryTapUp: (_) => onMoreActions(),
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onMoreActions();
      },
      child: LiquidGlassCard(
        liquidGlass: liquidGlass,
        highlighted: selected,
        borderRadius: 20,
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  group.isFullProfile
                      ? Icons.layers_rounded
                      : (group.isRemote
                          ? Icons.cloud_done_outlined
                          : Icons.folder_outlined),
                  size: 19,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          _displayGroupName(group),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: selected ? scheme.primary : scheme.onSurface,
                          ),
                        ),
                      ),
                      if (group.isPinned) ...[
                        const SizedBox(width: 5),
                        Icon(
                          Icons.push_pin_rounded,
                          size: 13.5,
                          color: scheme.primary,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  trArgs('{count} nodes', {'count': nodeCount}),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (onRefresh != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 19,
                    tooltip: tr('Update Profile'),
                    onPressed: isUpdating ? null : onRefresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 19,
                  tooltip: tr('More Actions'),
                  onPressed: onMoreActions,
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (info != null && info.totalBytes > 0) ...[
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: info.usageRatio,
                        minHeight: 3.5,
                        backgroundColor: MifanSurfaceLevel.block.colorOf(scheme),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          '${formatBytes(info.usedBytes)} / ${formatBytes(info.totalBytes)}',
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const Spacer(),
                        if (info.expireDate != null)
                          Text(
                            info.isExpired
                                ? tr('Expired')
                                : formatDateOnly(info.expireDate),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: info.isExpired
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: info.isExpired
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (refreshError != null)
                    _MiniBadge(
                      label: tr('Failed'),
                      color: scheme.error,
                    )
                  else ...[
                    if (onlyConn)
                      _MiniBadge(
                        label: tr('Connected Only'),
                        color: const Color(0xFF10B981),
                      ),
                    if (autoOn) ...[
                      if (onlyConn) const SizedBox(width: 5),
                      _MiniBadge(
                        label: trArgs(
                          'Every {interval}',
                          {'interval': _formatIntervalHours(autoHours)},
                        ),
                        color: scheme.primary,
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
