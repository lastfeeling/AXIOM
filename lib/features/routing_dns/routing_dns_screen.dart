import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/parser/profile_structure_parser.dart';
import '../../core/utils/formatters.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../../ui/adaptive_modal.dart';
import '../chain_proxy/chain_proxy_screen.dart';
import '../per_app_proxy/per_app_proxy_screen.dart';
import '../settings/settings_subscreens.dart';

/// Mode-aware minimalist Routing screen aligned with FlClash's clean grouped aesthetic:
/// - Active Full Profile -> displays that profile's native rules with search & target filter.
/// - Active Node List group -> single-row mode switcher + custom rules + concise built-in rules.
/// - Low-frequency DNS & Sniff settings moved cleanly into [DnsAdvancedScreen].
class RoutingDnsScreen extends ConsumerStatefulWidget {
  const RoutingDnsScreen({super.key});

  @override
  ConsumerState<RoutingDnsScreen> createState() => _RoutingDnsScreenState();
}

class _RoutingDnsScreenState extends ConsumerState<RoutingDnsScreen> {
  String _ruleTargetFilter = 'ALL';
  String _ruleSearchQuery = '';
  String? _lastFullProfileGroupId;

  String _presetShortTabLabel(RoutingPreset preset) => switch (preset) {
        RoutingPreset.bypassLanAndCn => '规则',
        RoutingPreset.gfwOnly => '海外',
        RoutingPreset.globalProxy => '全局',
        RoutingPreset.directAll => '直连',
      };

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final routing = ui.data.routing;
    final group = ui.activeGroup;
    final chainCount = ui.data.nodes.where((n) => n.isChained).length;

    if (group.id != _lastFullProfileGroupId) {
      _lastFullProfileGroupId = group.id;
      _ruleTargetFilter = 'ALL';
      _ruleSearchQuery = '';
    }

    void pushPage(Widget page) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => page),
      );
    }

    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final hPad = isWide ? 24.0 : 16.0;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('分流')),
      body: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isWide ? 960 : 760),
          child: ListView(
            padding: EdgeInsets.fromLTRB(hPad, 8, hPad, isWide ? 28 : 112),
            children: [
              // 1. Common Tools Group (Per-App / Process, Chain Proxy, DNS & Sniff)
              SettingsSection(
                children: [
                  SettingsNavRow(
                    icon: Platform.isAndroid
                        ? Icons.apps_rounded
                        : Icons.terminal_rounded,
                    title: Platform.isAndroid ? '分应用代理' : '按进程分流',
                    trailingValue: Platform.isAndroid
                        ? (routing.perAppConfig.mode == PerAppProxyMode.off
                            ? '全部应用'
                            : '已选 ${routing.perAppConfig.packages.length} 个')
                        : '${routing.customRules.where((r) => r.matchType == RuleMatchType.processName).length} 条',
                    onTap: () {
                      if (Platform.isAndroid) {
                        pushPage(const PerAppProxyScreen());
                      } else {
                        _showDesktopProcessRuleSheet(context, ref);
                      }
                    },
                  ),
                  SettingsNavRow(
                    icon: Icons.link_rounded,
                    title: '链式代理',
                    trailingValue: chainCount > 0 ? '$chainCount 条' : null,
                    onTap: () => pushPage(
                      ChainProxyScreen(
                        initialGroupId: group.id,
                        allowGroupSelection: true,
                      ),
                    ),
                  ),
                  SettingsNavRow(
                    icon: Icons.dns_outlined,
                    title: 'DNS 与嗅探',
                    trailingValue: routing.dnsMode == DnsMode.fakeIp
                        ? 'FakeIP'
                        : 'Real-IP',
                    onTap: () => pushPage(const DnsAdvancedScreen()),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // 2. Mode-Aware Rules Section
              if (group.isFullProfile)
                ..._buildFullProfileRulesSection(context, group)
              else
                ..._buildNodeModeRulesSection(context, ui, notifier),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildFullProfileRulesSection(
    BuildContext context,
    SubscriptionGroup group,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final structure = ProfileStructureParser.parse(group);
    final q = _ruleSearchQuery.trim().toLowerCase();

    final topTargets = structure.ruleCountByTarget.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final filteredRules = structure.rules.where((r) {
      if (_ruleTargetFilter != 'ALL' && r.target != _ruleTargetFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      return r.payload.toLowerCase().contains(q) ||
          r.type.toLowerCase().contains(q) ||
          r.target.toLowerCase().contains(q);
    }).toList();

    final shownRules = filteredRules.length > 200
        ? filteredRules.sublist(0, 200)
        : filteredRules;

    return [
      Padding(
        padding: const EdgeInsets.only(left: 14, right: 6, bottom: 8),
        child: Row(
          children: [
            Icon(Icons.layers_rounded, size: 15, color: scheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '当前使用「${group.name}」自带规则 (${structure.rules.length})',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
      TextField(
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search_rounded, size: 20),
          hintText: '搜索域名、GeoSite、IP 或目标策略',
          isDense: true,
          fillColor: MifanSurfaceLevel.card.colorOf(scheme),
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
              showCheckmark: false,
              selected: _ruleTargetFilter == 'ALL',
              onSelected: (_) => setState(() => _ruleTargetFilter = 'ALL'),
            ),
            const SizedBox(width: 6),
            for (final entry in topTargets.take(10)) ...[
              ChoiceChip(
                label: Text('${entry.key} (${entry.value})'),
                showCheckmark: false,
                selected: _ruleTargetFilter == entry.key,
                onSelected: (_) =>
                    setState(() => _ruleTargetFilter = entry.key),
              ),
              const SizedBox(width: 6),
            ],
          ],
        ),
      ),
      const SizedBox(height: 10),
      if (shownRules.isEmpty)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 28),
          decoration: BoxDecoration(
            color: MifanSurfaceLevel.card.colorOf(scheme),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Center(
            child: Text(
              '没有匹配的规则',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        )
      else
        Material(
          color: MifanSurfaceLevel.card.colorOf(scheme),
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < shownRules.length; i++) ...[
                _ProfileRuleRow(rule: shownRules[i]),
                if (i < shownRules.length - 1)
                  Divider(
                    height: 0.6,
                    thickness: 0.6,
                    indent: 14,
                    endIndent: 14,
                    color: scheme.onSurface.withValues(alpha: 0.08),
                  ),
              ],
            ],
          ),
        ),
    ];
  }

  List<Widget> _buildNodeModeRulesSection(
    BuildContext context,
    AppUiState ui,
    AppStateNotifier notifier,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final routing = ui.data.routing;
    final builtIns = routing.effectiveBuiltInPolicies;
    final nodesById = {for (final n in ui.data.nodes) n.id: n};

    return [
      // Single-row 4-segment Routing Preset selector (never wraps!)
      Padding(
        padding: const EdgeInsets.only(left: 14, bottom: 7),
        child: Text(
          '分流模式',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
      SizedBox(
        width: double.infinity,
        child: SegmentedButton<RoutingPreset>(
          showSelectedIcon: false,
          segments: [
            for (final preset in RoutingPreset.values)
              ButtonSegment(
                value: preset,
                label: Text(_presetShortTabLabel(preset)),
              ),
          ],
          selected: {routing.preset},
          onSelectionChanged: (s) {
            HapticFeedback.selectionClick();
            notifier.updateRouting(routing.copyWith(preset: s.first));
          },
        ),
      ),
      const SizedBox(height: 18),

      // Custom Rules
      Padding(
        padding: const EdgeInsets.only(left: 14, right: 4, bottom: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '自定义规则 (${routing.customRules.length})',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () => _showAddRuleDialog(context, ref),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('添加', style: TextStyle(fontSize: 12.5)),
            ),
          ],
        ),
      ),
      if (routing.customRules.isEmpty)
        Material(
          color: MifanSurfaceLevel.card.colorOf(scheme),
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: Text(
                '暂无自定义规则',
                style: TextStyle(
                  fontSize: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        )
      else
        SettingsSection(
          children: [
            for (int i = 0; i < routing.customRules.length; i++)
              _CustomRuleRow(
                rule: routing.customRules[i],
                targetNodeName: routing.customRules[i].targetNodeId != null
                    ? nodesById[routing.customRules[i].targetNodeId]?.name
                    : null,
                onToggle: (enabled) {
                  final next = [...routing.customRules];
                  next[i] = next[i].copyWith(enabled: enabled);
                  notifier.updateRouting(routing.copyWith(customRules: next));
                },
                onDelete: () {
                  final next = [...routing.customRules]..removeAt(i);
                  notifier.updateRouting(routing.copyWith(customRules: next));
                },
              ),
          ],
        ),
      const SizedBox(height: 18),

      // Built-In Rules (clean single-line grouped card, zero subtitle clutter!)
      SettingsSection(
        title: '内置规则',
        children: [
          for (final policy in builtIns)
            _BuiltInPolicyRow(
              policy: policy,
              targetNodeName: policy.targetNodeId != null
                  ? nodesById[policy.targetNodeId]?.name
                  : null,
              onToggle: (v) =>
                  notifier.updateBuiltInRulePolicy(policy.category, enabled: v),
              onConfigureAction: () =>
                  _showPolicyActionSheet(context, ref, policy),
            ),
        ],
      ),
    ];
  }

  Future<void> _showPolicyActionSheet(
    BuildContext context,
    WidgetRef ref,
    BuiltInRulePolicy policy,
  ) async {
    final ui = ref.read(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    RuleActionType selectedAction = policy.action;
    String? targetNodeId = policy.targetNodeId;
    String? filterGroupId = ui.activeGroup.id;
    final groups = ui.visibleGroups;

    await showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 460,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final groupNodes = filterGroupId == null
              ? ui.data.nodes
              : ui.data.nodes.where((n) => n.groupId == filterGroupId).toList();
          final validValue =
              groupNodes.any((n) => n.id == targetNodeId) ? targetNodeId : null;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${policy.category.emoji} ${policy.category.title}',
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final a in RuleActionType.values)
                        ChoiceChip(
                          showCheckmark: false,
                          label: Text(a.displayName),
                          selected: selectedAction == a,
                          onSelected: (_) =>
                              setLocal(() => selectedAction = a),
                        ),
                    ],
                  ),
                  if (selectedAction == RuleActionType.specificNode) ...[
                    const SizedBox(height: 14),
                    if (groups.length > 1) ...[
                      DropdownButtonFormField<String?>(
                        initialValue:
                            groups.any((g) => g.id == filterGroupId)
                                ? filterGroupId
                                : null,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '所属分组'),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('全部分组'),
                          ),
                          for (final g in groups)
                            DropdownMenuItem<String?>(
                              value: g.id,
                              child: Text(
                                g.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) => setLocal(() => filterGroupId = v),
                      ),
                      const SizedBox(height: 10),
                    ],
                    DropdownButtonFormField<String>(
                      key: ValueKey((filterGroupId, validValue)),
                      initialValue: validValue,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '指定节点'),
                      items: [
                        for (final n in groupNodes)
                          DropdownMenuItem(
                            value: n.id,
                            child: Text(
                              '${n.isChained ? '[链式] ' : ''}${n.name}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setLocal(() => targetNodeId = v),
                    ),
                  ],
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        notifier.updateBuiltInRulePolicy(
                          policy.category,
                          action: selectedAction,
                          targetNodeId:
                              selectedAction == RuleActionType.specificNode
                                  ? targetNodeId
                                  : null,
                          clearTargetNode:
                              selectedAction != RuleActionType.specificNode,
                        );
                        Navigator.pop(ctx);
                      },
                      child: const Text('应用'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showAddRuleDialog(BuildContext context, WidgetRef ref) async {
    final ui = ref.read(appStateProvider);
    RuleMatchType matchType = RuleMatchType.domainSuffix;
    RuleActionType action = RuleActionType.proxy;
    String? targetNodeId;
    final valCtrl = TextEditingController();
    final remarkCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('新增自定义规则'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<RuleMatchType>(
                    initialValue: matchType,
                    decoration: const InputDecoration(labelText: '匹配类型'),
                    items: [
                      for (final t in RuleMatchType.values)
                        DropdownMenuItem(value: t, child: Text(t.displayName)),
                    ],
                    onChanged: (v) {
                      if (v != null) setLocal(() => matchType = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: valCtrl,
                    decoration: InputDecoration(
                      labelText: '匹配值 *',
                      hintText: switch (matchType) {
                        RuleMatchType.domainSuffix => '如 openai.com',
                        RuleMatchType.domainKeyword => '如 github',
                        RuleMatchType.domainFull => '如 api.example.com',
                        RuleMatchType.ipCidr => '如 1.1.1.0/24',
                        RuleMatchType.packageName => '如 org.telegram.messenger',
                        RuleMatchType.processName => '如 chrome.exe',
                        RuleMatchType.geoSite => '如 geosite-cn',
                        RuleMatchType.geoIp => '如 geoip-cn',
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<RuleActionType>(
                    initialValue: action,
                    decoration: const InputDecoration(labelText: '命中动作'),
                    items: [
                      for (final a in RuleActionType.values)
                        DropdownMenuItem(value: a, child: Text(a.displayName)),
                    ],
                    onChanged: (v) {
                      if (v != null) setLocal(() => action = v);
                    },
                  ),
                  if (action == RuleActionType.specificNode) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: targetNodeId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '指定节点'),
                      items: [
                        for (final n in ui.data.nodes)
                          DropdownMenuItem(
                            value: n.id,
                            child: Text(n.name, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) => setLocal(() => targetNodeId = v),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: remarkCtrl,
                    decoration: const InputDecoration(labelText: '备注（可选）'),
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

    if (ok == true && valCtrl.text.trim().isNotEmpty) {
      final newRule = CustomRouteRule(
        id: generateId('rule'),
        matchType: matchType,
        value: valCtrl.text.trim(),
        action: action,
        targetNodeId: targetNodeId,
        remark: remarkCtrl.text.trim(),
      );
      final routing = ref.read(appStateProvider).data.routing;
      await ref.read(appStateProvider.notifier).updateRouting(
            routing.copyWith(customRules: [...routing.customRules, newRule]),
          );
    }
  }

  Future<void> _showDesktopProcessRuleSheet(
    BuildContext context,
    WidgetRef ref,
  ) async {
    const presets = <(String, String)>[
      ('Telegram.exe', 'Telegram'),
      ('Discord.exe', 'Discord'),
      ('chrome.exe', 'Chrome'),
      ('msedge.exe', 'Edge'),
      ('Code.exe', 'VS Code'),
      ('Cursor.exe', 'Cursor'),
      ('steam.exe', 'Steam'),
      ('git.exe', 'Git'),
    ];
    final customCtrl = TextEditingController();
    RuleActionType action = RuleActionType.proxy;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('按进程分流'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<RuleActionType>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: RuleActionType.proxy,
                        label: Text('代理'),
                      ),
                      ButtonSegment(
                        value: RuleActionType.direct,
                        label: Text('直连'),
                      ),
                      ButtonSegment(
                        value: RuleActionType.reject,
                        label: Text('拦截'),
                      ),
                    ],
                    selected: {action},
                    onSelectionChanged: (s) => setLocal(() => action = s.first),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final item in presets)
                      ActionChip(
                        label: Text(item.$2),
                        onPressed: () async {
                          final routing =
                              ref.read(appStateProvider).data.routing;
                          final rule = CustomRouteRule(
                            id: generateId('proc'),
                            matchType: RuleMatchType.processName,
                            value: item.$1,
                            action: action,
                            remark: item.$2,
                          );
                          await ref
                              .read(appStateProvider.notifier)
                              .updateRouting(
                                routing.copyWith(
                                  customRules: [...routing.customRules, rule],
                                ),
                              );
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: customCtrl,
                  decoration: const InputDecoration(
                    labelText: '进程名（如 qbittorrent.exe）',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('关闭'),
            ),
            FilledButton(
              onPressed: () async {
                final v = customCtrl.text.trim();
                if (v.isEmpty) return;
                final routing = ref.read(appStateProvider).data.routing;
                final rule = CustomRouteRule(
                  id: generateId('proc'),
                  matchType: RuleMatchType.processName,
                  value: v,
                  action: action,
                );
                await ref.read(appStateProvider.notifier).updateRouting(
                      routing.copyWith(
                        customRules: [...routing.customRules, rule],
                      ),
                    );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('添加'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dedicated FlClash-style sub-screen for DNS, Sniff, and IPv6 settings.
class DnsAdvancedScreen extends ConsumerWidget {
  const DnsAdvancedScreen({super.key});

  Future<void> _editString(
    BuildContext context, {
    required String title,
    required String initial,
    required String hint,
    required Future<void> Function(String) onSave,
  }) async {
    final ctrl = TextEditingController(text: initial);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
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
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await onSave(ctrl.text.trim());
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final routing = ui.data.routing;

    return Scaffold(
      appBar: AppBar(title: const Text('DNS 与嗅探')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<DnsMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: DnsMode.realIpSplit,
                      label: Text('Real-IP 防污染'),
                    ),
                    ButtonSegment(
                      value: DnsMode.fakeIp,
                      label: Text('FakeIP 极速'),
                    ),
                  ],
                  selected: {routing.dnsMode},
                  onSelectionChanged: (s) => notifier.updateRouting(
                    routing.copyWith(dnsMode: s.first),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: 'DNS 服务器',
                children: [
                  SettingsNavRow(
                    icon: Icons.public_rounded,
                    title: '远程 DNS',
                    trailingValue: routing.remoteDnsServer,
                    onTap: () => _editString(
                      context,
                      title: '远程 DNS / DoH',
                      initial: routing.remoteDnsServer,
                      hint: '1.1.1.1 或 https://dns.google/dns-query',
                      onSave: (v) => notifier.updateRouting(
                        routing.copyWith(remoteDnsServer: v),
                      ),
                    ),
                  ),
                  SettingsNavRow(
                    icon: Icons.home_outlined,
                    title: '直连 DNS',
                    trailingValue: routing.directDnsServer,
                    onTap: () => _editString(
                      context,
                      title: '国内直连 DNS',
                      initial: routing.directDnsServer,
                      hint: '223.5.5.5 或 119.29.29.29',
                      onSave: (v) => notifier.updateRouting(
                        routing.copyWith(directDnsServer: v),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: '高级',
                children: [
                  SettingsSwitchRow(
                    icon: Icons.troubleshoot_rounded,
                    title: '协议嗅探 (Sniff)',
                    value: routing.sniffEnabled,
                    onChanged: (v) => notifier.updateRouting(
                      routing.copyWith(sniffEnabled: v),
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.looks_6_outlined,
                    title: 'IPv6 路由',
                    value: routing.ipv6Enabled,
                    onChanged: (v) => notifier.updateRouting(
                      routing.copyWith(ipv6Enabled: v),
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
}

class _ProfileRuleRow extends StatelessWidget {
  const _ProfileRuleRow({required this.rule});

  final StaticProfileRule rule;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final upper = rule.target.toUpperCase();
    final Color targetColor = upper == 'DIRECT'
        ? const Color(0xFF10B981)
        : (upper.contains('REJECT') ? scheme.error : scheme.primary);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: MifanSurfaceLevel.block.colorOf(scheme),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              rule.type,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              rule.payload,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            constraints: const BoxConstraints(maxWidth: 110),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
            decoration: BoxDecoration(
              color: targetColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(
              rule.target,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: targetColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomRuleRow extends StatelessWidget {
  const _CustomRuleRow({
    required this.rule,
    required this.targetNodeName,
    required this.onToggle,
    required this.onDelete,
  });

  final CustomRouteRule rule;
  final String? targetNodeName;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final actionText = rule.action == RuleActionType.specificNode &&
            targetNodeName != null
        ? targetNodeName!
        : rule.action.displayName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      child: Row(
        children: [
          Transform.scale(
            scale: 0.84,
            child: Switch(value: rule.enabled, onChanged: onToggle),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rule.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${rule.matchType.displayName} → $actionText',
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
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 19,
            icon: Icon(Icons.delete_outline, color: scheme.error),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

class _BuiltInPolicyRow extends StatelessWidget {
  const _BuiltInPolicyRow({
    required this.policy,
    required this.targetNodeName,
    required this.onToggle,
    required this.onConfigureAction,
  });

  final BuiltInRulePolicy policy;
  final String? targetNodeName;
  final ValueChanged<bool> onToggle;
  final VoidCallback onConfigureAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final Color badgeColor = switch (policy.action) {
      RuleActionType.reject => scheme.error,
      RuleActionType.direct => const Color(0xFF10B981),
      RuleActionType.proxy => scheme.primary,
      RuleActionType.specificNode => scheme.tertiary,
    };
    final String badgeLabel = policy.action == RuleActionType.specificNode &&
            targetNodeName != null
        ? targetNodeName!
        : policy.action.displayName;

    return InkWell(
      onTap: onConfigureAction,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 10, 6),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Center(
                  child: Text(
                    policy.category.emoji,
                    style: const TextStyle(fontSize: 18),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  policy.category.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                constraints: const BoxConstraints(maxWidth: 92),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badgeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: badgeColor,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Transform.scale(
                scale: 0.84,
                child: Switch(value: policy.enabled, onChanged: onToggle),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
