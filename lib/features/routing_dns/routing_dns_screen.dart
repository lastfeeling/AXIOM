import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/utils/formatters.dart';
import '../../models/routing_config.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';
import '../chain_proxy/chain_proxy_screen.dart';
import '../per_app_proxy/per_app_proxy_screen.dart';

class RoutingDnsScreen extends ConsumerStatefulWidget {
  const RoutingDnsScreen({super.key});

  @override
  ConsumerState<RoutingDnsScreen> createState() => _RoutingDnsScreenState();
}

class _RoutingDnsScreenState extends ConsumerState<RoutingDnsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final liquidGlass = ui.data.settings.liquidGlassEnabled;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('分流与规则'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: '内置聚合分流'),
            Tab(text: '自定义与 DNS'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildBuiltInRulesTab(context, ui, liquidGlass),
          _buildCustomAndDnsTab(context, ui, liquidGlass),
        ],
      ),
    );
  }

  Widget _buildBuiltInRulesTab(
    BuildContext context,
    AppUiState ui,
    bool liquidGlass,
  ) {
    final notifier = ref.read(appStateProvider.notifier);
    final routing = ui.data.routing;
    final builtIns = routing.effectiveBuiltInPolicies;
    final nodesById = {for (final n in ui.data.nodes) n.id: n};
    final scheme = Theme.of(context).colorScheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
          children: [
            // Routing Preset Selector
            LiquidGlassCard(
              liquidGlass: liquidGlass,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '基础分流模式',
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in RoutingPreset.values)
                        ChoiceChip(
                          label: Text(preset.shortName),
                          selected: routing.preset == preset,
                          onSelected: (_) => notifier.updateRouting(
                            routing.copyWith(preset: preset),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    routing.preset.displayName,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Quick Per-App (Android) / Process Split (Windows) & Chain Proxy Row
            Row(
              children: [
                Expanded(
                  child: LiquidGlassCard(
                    liquidGlass: liquidGlass,
                    borderRadius: 18,
                    padding: const EdgeInsets.all(14),
                    onTap: () {
                      if (Platform.isAndroid) {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PerAppProxyScreen(),
                          ),
                        );
                      } else {
                        _showDesktopProcessRuleSheet(context, ref);
                      }
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Platform.isAndroid
                              ? Icons.apps_rounded
                              : Icons.terminal_rounded,
                          color: scheme.primary,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          Platform.isAndroid ? '分应用代理' : '按进程分流 (.exe)',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          Platform.isAndroid
                              ? (routing.perAppConfig.mode ==
                                      PerAppProxyMode.off
                                  ? '当前接管全部应用'
                                  : '已选 ${routing.perAppConfig.packages.length} 个应用')
                              : '已配置 ${routing.customRules.where((r) => r.matchType == RuleMatchType.processName).length} 条进程规则',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: LiquidGlassCard(
                    liquidGlass: liquidGlass,
                    borderRadius: 18,
                    padding: const EdgeInsets.all(14),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ChainProxyScreen(),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.link_rounded, color: scheme.tertiary),
                        const SizedBox(height: 8),
                        const Text(
                          '链式代理',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '已配置 ${ui.data.nodes.where((n) => n.isChained).length} 条中转链',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Built-in Comprehensive Aggregated Rule Matrix (20 MetaCubeX .srs rule-sets)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '内置全量聚合规则库 (MetaCubeX 20 规则集)',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '离线内置主流服务 `.srs` 规则，点击右侧策略标签可绑定专属节点或链式落地',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            for (final policy in builtIns) ...[
              _BuiltInCategoryCard(
                policy: policy,
                liquidGlass: liquidGlass,
                targetNodeName: policy.targetNodeId != null
                    ? nodesById[policy.targetNodeId]?.name
                    : null,
                onToggle: (v) =>
                    notifier.updateBuiltInRulePolicy(policy.category, enabled: v),
                onConfigureAction: () =>
                    _showPolicyActionSheet(context, ref, policy),
              ),
              const SizedBox(height: 8),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCustomAndDnsTab(
    BuildContext context,
    AppUiState ui,
    bool liquidGlass,
  ) {
    final notifier = ref.read(appStateProvider.notifier);
    final routing = ui.data.routing;
    final nodesById = {for (final n in ui.data.nodes) n.id: n};

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
          children: [
            LiquidGlassCard(
              liquidGlass: liquidGlass,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'DNS 防泄露策略',
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<DnsMode>(
                      segments: const [
                        ButtonSegment(
                          value: DnsMode.realIpSplit,
                          label: Text('Real-IP 防污染'),
                          icon: Icon(Icons.verified_user_outlined),
                        ),
                        ButtonSegment(
                          value: DnsMode.fakeIp,
                          label: Text('FakeIP 极速'),
                          icon: Icon(Icons.flash_on_rounded),
                        ),
                      ],
                      selected: {routing.dnsMode},
                      onSelectionChanged: (s) => notifier.updateRouting(
                        routing.copyWith(dnsMode: s.first),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('远程加密 DNS (海外走代理隧道)'),
                    subtitle: Text(routing.remoteDnsServer),
                    trailing: const Icon(Icons.edit_outlined, size: 19),
                    onTap: () => _editTextSetting(
                      context,
                      title: '远程 DoH / DNS',
                      initial: routing.remoteDnsServer,
                      hint: '如 1.1.1.1 或 https://dns.google/dns-query',
                      onSave: (v) => notifier.updateRouting(
                        routing.copyWith(remoteDnsServer: v),
                      ),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('国内直连 DNS'),
                    subtitle: Text(routing.directDnsServer),
                    trailing: const Icon(Icons.edit_outlined, size: 19),
                    onTap: () => _editTextSetting(
                      context,
                      title: '国内直连 DNS',
                      initial: routing.directDnsServer,
                      hint: '如 223.5.5.5 或 119.29.29.29',
                      onSave: (v) => notifier.updateRouting(
                        routing.copyWith(directDnsServer: v),
                      ),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('协议嗅探 (Sniff)'),
                    subtitle: const Text('还原真实域名提高分流精准度'),
                    value: routing.sniffEnabled,
                    onChanged: (v) => notifier.updateRouting(
                      routing.copyWith(sniffEnabled: v),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('IPv6 双栈路由'),
                    value: routing.ipv6Enabled,
                    onChanged: (v) => notifier.updateRouting(
                      routing.copyWith(ipv6Enabled: v),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            LiquidGlassCard(
              liquidGlass: liquidGlass,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '自定义分流规则 (${routing.customRules.length})',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => _showAddRuleDialog(context, ref),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('新增规则'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (routing.customRules.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: Text(
                          '自定义规则优先级高于内置规则，可按域名、IP CIDR、应用包名或进程名精确分流',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  else
                    for (int i = 0; i < routing.customRules.length; i++)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Switch(
                          value: routing.customRules[i].enabled,
                          onChanged: (enabled) {
                            final next = [...routing.customRules];
                            next[i] = next[i].copyWith(enabled: enabled);
                            notifier.updateRouting(
                              routing.copyWith(customRules: next),
                            );
                          },
                        ),
                        title: Text(
                          routing.customRules[i].value,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${routing.customRules[i].matchType.displayName} → '
                          '${routing.customRules[i].action == RuleActionType.specificNode && routing.customRules[i].targetNodeId != null ? (nodesById[routing.customRules[i].targetNodeId]?.name ?? '指定节点') : routing.customRules[i].action.displayName}',
                        ),
                        trailing: IconButton(
                          icon: Icon(
                            Icons.delete_outline,
                            color: Theme.of(context).colorScheme.error,
                          ),
                          onPressed: () {
                            final next = [...routing.customRules]..removeAt(i);
                            notifier.updateRouting(
                              routing.copyWith(customRules: next),
                            );
                          },
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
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

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${policy.category.emoji} ${policy.category.title}',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  policy.category.subtitle,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final a in RuleActionType.values)
                      ChoiceChip(
                        label: Text(a.displayName),
                        selected: selectedAction == a,
                        onSelected: (_) => setLocal(() => selectedAction = a),
                      ),
                  ],
                ),
                if (selectedAction == RuleActionType.specificNode) ...[
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    initialValue: ui.data.nodes.any((n) => n.id == targetNodeId)
                        ? targetNodeId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: '选择专属出站节点或链式落地节点',
                    ),
                    items: [
                      for (final n in ui.data.nodes)
                        DropdownMenuItem(
                          value: n.id,
                          child: Text(
                            '${n.isChained ? '🔗 ' : ''}[${n.protocol.displayName}] ${n.name}',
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
                    child: const Text('应用分流策略'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editTextSetting(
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
          title: const Text('新增自定义分流规则'),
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
                      decoration: const InputDecoration(labelText: '指定出站节点'),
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
      ('Telegram.exe', 'Telegram 桌面版'),
      ('Discord.exe', 'Discord 语音/社区'),
      ('chrome.exe', 'Google Chrome'),
      ('msedge.exe', 'Microsoft Edge'),
      ('Code.exe', 'VS Code'),
      ('Cursor.exe', 'Cursor IDE'),
      ('steam.exe', 'Steam 客户端'),
      ('git.exe', 'Git CLI'),
    ];
    final customCtrl = TextEditingController();
    RuleActionType action = RuleActionType.proxy;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('按 Windows 进程名分流'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '点击下方常用进程或输入自定义 .exe 名称即可快速添加高优先级规则（配合 TUN 模式或本地入站生效）：',
                  style: TextStyle(fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                SegmentedButton<RuleActionType>(
                  segments: const [
                    ButtonSegment(
                      value: RuleActionType.proxy,
                      label: Text('走主代理'),
                    ),
                    ButtonSegment(
                      value: RuleActionType.direct,
                      label: Text('强制直连'),
                    ),
                    ButtonSegment(
                      value: RuleActionType.reject,
                      label: Text('阻断联网'),
                    ),
                  ],
                  selected: {action},
                  onSelectionChanged: (s) => setLocal(() => action = s.first),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in presets)
                      ActionChip(
                        label: Text('${item.$2} (${item.$1})'),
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
                const SizedBox(height: 14),
                TextField(
                  controller: customCtrl,
                  decoration: const InputDecoration(
                    labelText: '或输入其他进程名（如 qbittorrent.exe）',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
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
              child: const Text('添加进程规则'),
            ),
          ],
        ),
      ),
    );
  }
}

class _BuiltInCategoryCard extends StatelessWidget {
  const _BuiltInCategoryCard({
    required this.policy,
    required this.liquidGlass,
    required this.targetNodeName,
    required this.onToggle,
    required this.onConfigureAction,
  });

  final BuiltInRulePolicy policy;
  final bool liquidGlass;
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

    return LiquidGlassCard(
      liquidGlass: liquidGlass,
      borderRadius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      onTap: onConfigureAction,
      child: Row(
        children: [
          Text(policy.category.emoji, style: const TextStyle(fontSize: 22)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  policy.category.title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  policy.category.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onConfigureAction,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 96),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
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
          ),
          const SizedBox(width: 4),
          Transform.scale(
            scale: 0.85,
            child: Switch(value: policy.enabled, onChanged: onToggle),
          ),
        ],
      ),
    );
  }
}
