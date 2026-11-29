import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../models/subscription_group.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

class SubscriptionsScreen extends ConsumerWidget {
  const SubscriptionsScreen({super.key, this.embedded = false});

  /// True when displayed directly inside the bottom Liquid Glass navigation bar.
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final settings = ui.data.settings;
    final liquidGlass = settings.liquidGlassEnabled;

    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('订阅'),
        actions: [
          IconButton(
            tooltip: '新建本地分组',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: () => _showAddLocalGroupDialog(context, ref),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
              onPressed: () => _showAddSubscriptionDialog(context, ref),
              icon: const Icon(Icons.add_link_rounded, size: 18),
              label: const Text('添加订阅'),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView.separated(
            padding: EdgeInsets.fromLTRB(16, 10, 16, embedded ? 116 : 96),
            itemCount: ui.data.groups.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, idx) {
              final g = ui.data.groups[idx];
              final nodeCount = ui.nodesForGroup(g.id).length;
              final isSelected = g.id == ui.activeGroup.id;
              return _SubscriptionCard(
                group: g,
                settings: settings,
                nodeCount: nodeCount,
                selected: isSelected,
                liquidGlass: liquidGlass,
                isUpdating: ui.isUpdatingSubscription,
                onTap: () => notifier.selectGroup(g.id),
                onRefresh: g.isRemote
                    ? () async {
                        try {
                          final count =
                              await notifier.refreshSubscription(g.id);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已更新「${g.name}」，共 $count 个节点'),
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
                      }
                    : null,
                onEdit: () => _showEditGroupDialog(context, ref, g),
                onDelete: g.id == 'default'
                    ? null
                    : () => notifier.deleteGroup(g.id),
              );
            },
          ),
        ),
      ),
      floatingActionButton: embedded
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _showAddSubscriptionDialog(context, ref),
              icon: const Icon(Icons.cloud_download_outlined),
              label: const Text('添加订阅'),
            ),
    );

    if (embedded) return scaffold;
    return LiquidGlassBackdrop(
      enabled: liquidGlass,
      child: scaffold,
    );
  }

  Future<void> _showAddLocalGroupDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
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

  Future<void> _showAddSubscriptionDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final settings = ref.read(appStateProvider).data.settings;
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    String userAgent = 'clash.meta/v1.18.0';
    ProfileMode mode = ProfileMode.nodeList;
    bool? autoUpdateOverride;
    int? customHours;
    bool? onlyConnectedOverride;
    final hoursCtrl = TextEditingController(
      text: settings.autoUpdateIntervalHours.toString(),
    );

    const uaOptions = [
      ('clash.meta/v1.18.0', 'Clash Meta / Mihomo（推荐兼容大部分机场）'),
      ('sing-box 1.14.6', 'sing-box 原生客户端'),
      ('v2rayN/7.0', 'v2rayN (Base64 节点列表)'),
      ('v2rayNG/1.9.0', 'v2rayNG'),
    ];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final effectiveAuto =
              autoUpdateOverride ?? settings.autoUpdateSubscriptions;
          final effectiveHours = customHours ?? settings.autoUpdateIntervalHours;
          final effectiveOnlyConnected =
              onlyConnectedOverride ?? settings.updateSubOnlyWhenConnected;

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
                        labelText: '订阅备注（可留空自动识别）',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: '订阅链接 URL *',
                        hintText: 'https://...',
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: userAgent,
                      isExpanded: true,
                      decoration:
                          const InputDecoration(labelText: '请求 User-Agent'),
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
                    SegmentedButton<ProfileMode>(
                      segments: const [
                        ButtonSegment(
                          value: ProfileMode.nodeList,
                          label: Text('节点列表模式'),
                          icon: Icon(Icons.list_alt_rounded),
                        ),
                        ButtonSegment(
                          value: ProfileMode.fullProfile,
                          label: Text('完整配置档'),
                          icon: Icon(Icons.layers_rounded),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: (s) =>
                          setLocal(() => mode = s.first),
                    ),
                    const SizedBox(height: 12),
                    const Divider(height: 1),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '仅在连接时更新（防 IP 泄露）',
                        style: TextStyle(fontSize: 13.5),
                      ),
                      subtitle: Text(
                        onlyConnectedOverride == null ? '当前跟随全局设置' : '本分组单独设置',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      value: effectiveOnlyConnected,
                      onChanged: (v) =>
                          setLocal(() => onlyConnectedOverride = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '开启本分组自动更新',
                        style: TextStyle(fontSize: 13.5),
                      ),
                      subtitle: Text(
                        autoUpdateOverride == null ? '当前跟随全局设置' : '本分组单独设置',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      value: effectiveAuto,
                      onChanged: (v) =>
                          setLocal(() => autoUpdateOverride = v),
                    ),
                    if (effectiveAuto) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final h in const [1, 6, 12, 24, 72, 168])
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                h >= 24 && h % 24 == 0
                                    ? '${h ~/ 24}天'
                                    : '${h}h',
                              ),
                              selected: effectiveHours == h,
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
                          labelText: '自定义更新间隔（小时，1~720）',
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
                  autoUpdateEnabled: autoUpdateOverride,
                  customAutoUpdateHours: customHours,
                  updateOnlyWhenConnected: onlyConnectedOverride,
                );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('订阅添加成功，解析出 $count 个节点')),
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
    WidgetRef ref,
    SubscriptionGroup group,
  ) async {
    final settings = ref.read(appStateProvider).data.settings;
    final nameCtrl = TextEditingController(text: group.name);
    final urlCtrl = TextEditingController(text: group.url ?? '');
    final uaCtrl = TextEditingController(text: group.userAgent);
    ProfileMode mode = group.profileMode;
    NodeSortMode sortMode = group.sortMode;

    bool? autoUpdateOverride = group.autoUpdateEnabled;
    int? customHoursOverride = group.customAutoUpdateHours;
    bool? onlyConnectedOverride = group.updateOnlyWhenConnected;
    final hoursCtrl = TextEditingController(
      text: group
          .effectiveAutoUpdateHours(
            globalDefaultHours: settings.autoUpdateIntervalHours,
          )
          .toString(),
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final isRemoteUrl = urlCtrl.text.trim().isNotEmpty || group.isRemote;
          final effectiveAuto =
              autoUpdateOverride ?? settings.autoUpdateSubscriptions;
          final effectiveHours =
              customHoursOverride ?? settings.autoUpdateIntervalHours;
          final effectiveOnlyConnected =
              onlyConnectedOverride ?? settings.updateSubOnlyWhenConnected;
          final hasCustom = autoUpdateOverride != null ||
              customHoursOverride != null ||
              onlyConnectedOverride != null;

          return AlertDialog(
            title: const Text('编辑分组 / 订阅'),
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
                      SegmentedButton<ProfileMode>(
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
                    ],
                    const SizedBox(height: 12),
                    const Text(
                      '本分组节点排序方式（测真延迟后自动按延迟排序）',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 6),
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
                      const SizedBox(height: 14),
                      const Divider(height: 1),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Text(
                            '本分组更新与防泄露设置',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          const Spacer(),
                          if (hasCustom)
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: () => setLocal(() {
                                autoUpdateOverride = null;
                                customHoursOverride = null;
                                onlyConnectedOverride = null;
                                hoursCtrl.text =
                                    settings.autoUpdateIntervalHours.toString();
                              }),
                              child: const Text('恢复跟随全局'),
                            ),
                        ],
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          '仅在连接时更新（防 IP 地址泄露）',
                          style: TextStyle(fontSize: 13.5),
                        ),
                        subtitle: Text(
                          onlyConnectedOverride == null
                              ? '跟随全局（当前：${settings.updateSubOnlyWhenConnected ? '开启' : '关闭'}）'
                              : '本分组单独设置 · 连接时强制走本地代理隧道拉取',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        value: effectiveOnlyConnected,
                        onChanged: (v) =>
                            setLocal(() => onlyConnectedOverride = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          '开启此分组自动更新',
                          style: TextStyle(fontSize: 13.5),
                        ),
                        subtitle: Text(
                          autoUpdateOverride == null
                              ? '跟随全局（当前：${settings.autoUpdateSubscriptions ? '开启' : '关闭'}）'
                              : '本分组单独设置',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        value: effectiveAuto,
                        onChanged: (v) =>
                            setLocal(() => autoUpdateOverride = v),
                      ),
                      if (effectiveAuto) ...[
                        const SizedBox(height: 4),
                        Text(
                          '自动更新间隔时间（当前：每 $effectiveHours 小时）',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final h in const [1, 6, 12, 24, 72, 168])
                              ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  h >= 24 && h % 24 == 0
                                      ? '${h ~/ 24}天'
                                      : '${h}h',
                                ),
                                selected: effectiveHours == h,
                                onSelected: (_) => setLocal(() {
                                  customHoursOverride = h;
                                  hoursCtrl.text = '$h';
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: hoursCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: '自定义更新间隔（小时，1~720）',
                            isDense: true,
                          ),
                          onChanged: (v) {
                            final parsed = int.tryParse(v.trim());
                            if (parsed != null && parsed >= 1) {
                              setLocal(
                                () =>
                                    customHoursOverride = parsed.clamp(1, 720),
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
      await ref.read(appStateProvider.notifier).updateGroupMetadata(
            group.copyWith(
              name: nameCtrl.text.trim().isEmpty
                  ? group.name
                  : nameCtrl.text.trim(),
              url: group.isRemote ? urlCtrl.text.trim() : group.url,
              userAgent: uaCtrl.text.trim().isEmpty
                  ? group.userAgent
                  : uaCtrl.text.trim(),
              profileMode: mode,
              sortMode: sortMode,
              autoUpdateEnabled: autoUpdateOverride,
              clearAutoUpdateEnabled: autoUpdateOverride == null,
              customAutoUpdateHours: customHoursOverride,
              clearCustomAutoUpdateHours: customHoursOverride == null,
              updateOnlyWhenConnected: onlyConnectedOverride,
              clearUpdateOnlyWhenConnected: onlyConnectedOverride == null,
            ),
          );
    }
  }
}

class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard({
    required this.group,
    required this.settings,
    required this.nodeCount,
    required this.selected,
    required this.liquidGlass,
    required this.isUpdating,
    required this.onTap,
    required this.onEdit,
    this.onRefresh,
    this.onDelete,
  });

  final SubscriptionGroup group;
  final AppSettings settings;
  final int nodeCount;
  final bool selected;
  final bool liquidGlass;
  final bool isUpdating;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback? onRefresh;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final traffic = group.trafficInfo;
    final autoOn = group.isRemote &&
        group.effectiveAutoUpdateEnabled(
          globalDefault: settings.autoUpdateSubscriptions,
        );
    final autoHours = group.effectiveAutoUpdateHours(
      globalDefaultHours: settings.autoUpdateIntervalHours,
    );
    final onlyConnected = group.isRemote &&
        group.effectiveUpdateOnlyWhenConnected(
          globalDefault: settings.updateSubOnlyWhenConnected,
        );

    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      highlighted: selected,
      borderRadius: 18,
      padding: const EdgeInsets.all(14),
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
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      '${group.profileMode.displayName} · $nodeCount 个节点 · ${group.sortMode.displayName}'
                      '${group.lastUpdatedAt != null ? ' · 更新于 ${_fmtTime(group.lastUpdatedAt!)}' : ''}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (onRefresh != null)
                IconButton(
                  tooltip: '更新订阅',
                  onPressed: isUpdating ? null : onRefresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              IconButton(
                tooltip: '编辑分组与自动更新',
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined),
              ),
              if (onDelete != null)
                IconButton(
                  tooltip: '删除',
                  onPressed: onDelete,
                  icon: Icon(Icons.delete_outline, color: scheme.error),
                ),
            ],
          ),
          if (onlyConnected || autoOn) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (onlyConnected)
                  _PolicyPill(
                    icon: Icons.shield_outlined,
                    label: group.updateOnlyWhenConnected != null
                        ? '仅连接更新 (独立)'
                        : '仅连接更新',
                    color: const Color(0xFF10B981),
                  ),
                if (autoOn)
                  _PolicyPill(
                    icon: Icons.schedule_rounded,
                    label:
                        '每 ${autoHours >= 24 && autoHours % 24 == 0 ? '${autoHours ~/ 24}天' : '${autoHours}h'} 自动更新'
                        '${group.autoUpdateEnabled != null || group.customAutoUpdateHours != null ? ' (独立)' : ''}',
                    color: scheme.primary,
                  ),
              ],
            ),
          ],
          if (traffic != null && traffic.totalBytes > 0) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '流量：${formatBytes(traffic.usedBytes)} / ${formatBytes(traffic.totalBytes)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (traffic.expireDate != null)
                  Text(
                    '到期：${traffic.expireDate!.year}-${traffic.expireDate!.month.toString().padLeft(2, '0')}-${traffic.expireDate!.day.toString().padLeft(2, '0')}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: traffic.usageRatio,
                minHeight: 6,
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _fmtTime(DateTime dt) =>
      '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

class _PolicyPill extends StatelessWidget {
  const _PolicyPill({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.28), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
