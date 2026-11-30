import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/subscription_group.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

/// Multi-subscription scalable Subscriptions screen:
/// compact 2-3 line cards (6-7 visible per screen), search, pin-to-top,
/// long-press / overflow action sheet, and 4-worker concurrent fault-tolerant batch refresh.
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
        : visible
            .where((g) => g.name.toLowerCase().contains(q))
            .toList();

    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final hPad = isWide ? 24.0 : 16.0;
    final bPad = isWide ? 28.0 : (widget.embedded ? 116.0 : 96.0);

    Widget buildCard(SubscriptionGroup g) {
      final nodeCount = ui.nodesForGroup(g.id).length;
      final isSelected = g.id == ui.activeGroup.id;
      final refreshErr = ui.refreshErrorsByGroupId[g.id];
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

    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '搜索订阅名称',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
                onChanged: (v) => setState(() => _query = v),
              )
            : const Text('订阅'),
        actions: [
          if (visible.length >= 4 || _searching)
            IconButton(
              tooltip: _searching ? '关闭搜索' : '搜索订阅',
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
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${progress.completed}/${progress.total}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : IconButton(
                    tooltip: '全部更新',
                    icon: const Icon(Icons.sync_rounded),
                    onPressed: ui.isUpdatingSubscription
                        ? null
                        : () => _refreshAll(context),
                  ),
          IconButton(
            tooltip: '新建本地分组',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: () => _showAddLocalGroupDialog(context),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              ),
              onPressed: () => _showAddSubscriptionDialog(context),
              icon: const Icon(Icons.add_link_rounded, size: 17),
              label: const Text('添加订阅'),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (filtered.isEmpty) {
            return Center(
              child: Text(
                q.isNotEmpty ? '没有匹配的订阅' : '暂无订阅',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            );
          }

          final useTwoCols = constraints.maxWidth >= 740 && filtered.length >= 2;
          if (useTwoCols) {
            final rowCount = (filtered.length + 1) ~/ 2;
            return ListView.separated(
              padding: EdgeInsets.fromLTRB(hPad, 8, hPad, bPad),
              itemCount: rowCount,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, rowIdx) {
                final leftIdx = rowIdx * 2;
                final rightIdx = leftIdx + 1;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: buildCard(filtered[leftIdx])),
                    const SizedBox(width: 10),
                    Expanded(
                      child: rightIdx < filtered.length
                          ? buildCard(filtered[rightIdx])
                          : const SizedBox.shrink(),
                    ),
                  ],
                );
              },
            );
          }

          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(hPad, 8, hPad, bPad),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, idx) => buildCard(filtered[idx]),
              ),
            ),
          );
        },
      ),
    );

    if (widget.embedded) return scaffold;
    return LiquidGlassBackdrop(
      enabled: liquidGlass,
      child: scaffold,
    );
  }

  Future<void> _refreshSingle(
    BuildContext context,
    SubscriptionGroup group,
  ) async {
    try {
      final count =
          await ref.read(appStateProvider.notifier).refreshSubscription(group.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已更新「${group.name}」，共 $count 个节点')),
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
        ? '全部更新完成：${res.succeeded} 个成功'
        : '更新完成：${res.succeeded} 个成功，${res.failed} 个失败';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _showGroupActionSheet(
    BuildContext context,
    SubscriptionGroup group,
  ) async {
    final notifier = ref.read(appStateProvider.notifier);
    final action = await showAdaptiveModal<String>(
      context: context,
      desktopMaxWidth: 380,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 8),
                  child: Text(
                    group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                ListTile(
                  leading: Icon(
                    group.isPinned
                        ? Icons.push_pin_outlined
                        : Icons.push_pin_rounded,
                  ),
                  title: Text(group.isPinned ? '取消置顶' : '置顶订阅'),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  onTap: () => Navigator.pop(ctx, 'pin'),
                ),
                if (group.isRemote)
                  ListTile(
                    leading: const Icon(Icons.refresh_rounded),
                    title: const Text('立即更新'),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    onTap: () => Navigator.pop(ctx, 'refresh'),
                  ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('编辑订阅设置'),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  onTap: () => Navigator.pop(ctx, 'edit'),
                ),
                if (group.id != 'default')
                  ListTile(
                    leading: Icon(Icons.delete_outline, color: scheme.error),
                    title: Text(
                      '删除订阅',
                      style: TextStyle(color: scheme.error),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    onTap: () => Navigator.pop(ctx, 'delete'),
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (!context.mounted || action == null) return;
    switch (action) {
      case 'pin':
        await notifier.toggleGroupPinned(group.id);
      case 'refresh':
        await _refreshSingle(context, group);
      case 'edit':
        await _showEditGroupDialog(context, group);
      case 'delete':
        await notifier.deleteGroup(group.id);
    }
  }

  Future<void> _showAddLocalGroupDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建本地分组'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '分组名称',
            hintText: '如: 自建落地节点',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('创建'),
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
    String userAgent = 'clash.meta/v1.18.0';
    ProfileMode mode = ProfileMode.nodeList;
    bool autoUpdate = false;
    int customHours = 24;
    bool onlyConnected = false;
    final hoursCtrl = TextEditingController(text: customHours.toString());

    const uaOptions = [
      ('clash.meta/v1.18.0', 'Clash Meta / Mihomo（推荐）'),
      ('sing-box 1.14.6', 'sing-box 原生'),
      ('v2rayN/7.0', 'v2rayN (Base64)'),
      ('v2rayNG/1.9.0', 'v2rayNG'),
    ];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          return AlertDialog(
            title: const Text('添加远程订阅'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: '订阅备注（可留空）',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: '订阅 URL *',
                        hintText: 'https://...',
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: userAgent,
                      isExpanded: true,
                      decoration:
                          const InputDecoration(labelText: 'User-Agent'),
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
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ProfileMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: ProfileMode.nodeList,
                            label: Text('节点列表'),
                          ),
                          ButtonSegment(
                            value: ProfileMode.fullProfile,
                            label: Text('完整配置档'),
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
                      title: const Text(
                        '仅在连接时更新（防 IP 泄露）',
                        style: TextStyle(fontSize: 13.5),
                      ),
                      value: onlyConnected,
                      onChanged: (v) => setLocal(() => onlyConnected = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '自动定时更新',
                        style: TextStyle(fontSize: 13.5),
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
                              label: Text(
                                h >= 24 && h % 24 == 0
                                    ? '${h ~/ 24}天'
                                    : '${h}h',
                              ),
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
                        decoration: const InputDecoration(
                          labelText: '间隔（小时，1~720）',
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
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('拉取并保存'),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true && urlCtrl.text.trim().isNotEmpty && context.mounted) {
      try {
        final count =
            await ref.read(appStateProvider.notifier).addAndFetchSubscription(
                  name: nameCtrl.text.trim(),
                  url: urlCtrl.text.trim(),
                  userAgent: userAgent,
                  profileMode: mode,
                  autoUpdateEnabled: autoUpdate,
                  customAutoUpdateHours: customHours,
                  updateOnlyWhenConnected: onlyConnected,
                );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已添加订阅，共 $count 个节点')),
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
    final nameCtrl = TextEditingController(text: group.name);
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
            title: const Text('编辑订阅'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: '名称'),
                    ),
                    if (group.isRemote) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: urlCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(labelText: '订阅 URL'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: uaCtrl,
                        decoration:
                            const InputDecoration(labelText: 'User-Agent'),
                      ),
                    ],
                    if (group.rawFormat != RawProfileFormat.none ||
                        group.isRemote) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<ProfileMode>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: ProfileMode.nodeList,
                              label: Text('节点列表'),
                            ),
                            ButtonSegment(
                              value: ProfileMode.fullProfile,
                              label: Text('完整配置档'),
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
                        segments: const [
                          ButtonSegment(
                            value: NodeSortMode.defaultOrder,
                            label: Text('默认排序'),
                          ),
                          ButtonSegment(
                            value: NodeSortMode.latency,
                            label: Text('按延迟'),
                          ),
                          ButtonSegment(
                            value: NodeSortMode.name,
                            label: Text('按名称'),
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
                        title: const Text(
                          '仅在连接时更新（防 IP 泄露）',
                          style: TextStyle(fontSize: 13.5),
                        ),
                        value: onlyConnected,
                        onChanged: (v) => setLocal(() => onlyConnected = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          '自动定时更新',
                          style: TextStyle(fontSize: 13.5),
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
                                label: Text(
                                  h >= 24 && h % 24 == 0
                                      ? '${h ~/ 24}天'
                                      : '${h}h',
                                ),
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
                          decoration: const InputDecoration(
                            labelText: '间隔（小时，1~720）',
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
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true) {
      final parsedHours = int.tryParse(hoursCtrl.text.trim()) ?? customHours;
      await ref.read(appStateProvider.notifier).updateGroupMetadata(
            group.copyWith(
              name: nameCtrl.text.trim().isEmpty
                  ? group.name
                  : nameCtrl.text.trim(),
              url: group.isRemote ? urlCtrl.text.trim() : null,
              userAgent: group.isRemote ? uaCtrl.text.trim() : null,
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

/// Compact multi-subscription card: high density (6–7 per screen), clean traffic bar,
/// single refresh button, overflow / long-press sheet for pin/edit/delete.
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

  String _formatHours(int h) =>
      h >= 24 && h % 24 == 0 ? '${h ~/ 24}天' : '${h}h';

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
      if (group.isFullProfile) '完整配置' else '节点列表',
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
        borderRadius: 18,
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: Icon + Name + Pin + Node count + Refresh + More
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
                          group.name,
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
                  '$nodeCount 节点',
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
                    tooltip: '更新订阅',
                    onPressed: isUpdating ? null : onRefresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 19,
                  tooltip: '更多操作',
                  onPressed: onMoreActions,
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),

            // Row 2: Compact Traffic Bar (when provided by subscription)
            if (info != null && info.totalBytes > 0) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: info.usageRatio,
                        minHeight: 4,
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
                                ? '已过期'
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

            // Row 3: Concise Meta & Compact Policy Tags
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 8),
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
                      label: '更新失败',
                      color: scheme.error,
                    )
                  else ...[
                    if (onlyConn)
                      const _MiniBadge(
                        label: '仅连接',
                        color: Color(0xFF10B981),
                      ),
                    if (autoOn) ...[
                      if (onlyConn) const SizedBox(width: 5),
                      _MiniBadge(
                        label: '每 ${_formatHours(autoHours)}',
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
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
