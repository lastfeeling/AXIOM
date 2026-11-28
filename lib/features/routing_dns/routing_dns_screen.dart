import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/utils/formatters.dart';
import '../../models/routing_config.dart';
import '../chain_proxy/chain_proxy_screen.dart';
import '../per_app_proxy/per_app_proxy_screen.dart';

class RoutingDnsScreen extends ConsumerWidget {
  const RoutingDnsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final routing = ui.data.routing;
    final nodesById = {for (final n in ui.data.nodes) n.id: n};

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '分流与 DNS',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              // Routing Presets
              _SectionCard(
                title: '路由分流模式',
                child: RadioGroup<RoutingPreset>(
                  groupValue: routing.preset,
                  onChanged: (v) {
                    if (v != null) {
                      notifier.updateRouting(routing.copyWith(preset: v));
                    }
                  },
                  child: Column(
                    children: [
                      for (final preset in RoutingPreset.values)
                        RadioListTile<RoutingPreset>(
                          contentPadding: EdgeInsets.zero,
                          title: Text(preset.displayName),
                          value: preset,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // DNS Strategy & AdBlock
              _SectionCard(
                title: 'DNS 防泄露与去广告',
                child: Column(
                  children: [
                    SegmentedButton<DnsMode>(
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
                    const SizedBox(height: 10),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('远程加密 DNS (海外域名走隧道解析)'),
                      subtitle: Text(routing.remoteDnsServer),
                      trailing: const Icon(Icons.edit_outlined, size: 20),
                      onTap: () => _editTextSetting(
                        context,
                        title: '远程 DoH / DNS 地址',
                        initial: routing.remoteDnsServer,
                        hint: '如 1.1.1.1 或 https://dns.google/dns-query',
                        onSave: (v) => notifier.updateRouting(
                          routing.copyWith(remoteDnsServer: v),
                        ),
                      ),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('直连 DNS (国内域名与节点域名解析)'),
                      subtitle: Text(routing.directDnsServer),
                      trailing: const Icon(Icons.edit_outlined, size: 20),
                      onTap: () => _editTextSetting(
                        context,
                        title: '国内直连 DNS 地址',
                        initial: routing.directDnsServer,
                        hint: '如 223.5.5.5 或 119.29.29.29',
                        onSave: (v) => notifier.updateRouting(
                          routing.copyWith(directDnsServer: v),
                        ),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('内置去广告拦截'),
                      subtitle: const Text('基于 geosite-category-ads-all.srs'),
                      value: routing.adBlockEnabled,
                      onChanged: (v) => notifier.updateRouting(
                        routing.copyWith(adBlockEnabled: v),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('启用流量协议嗅探 (Sniff)'),
                      subtitle: const Text('自动还原真实域名提升分流准确度'),
                      value: routing.sniffEnabled,
                      onChanged: (v) => notifier.updateRouting(
                        routing.copyWith(sniffEnabled: v),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('启用 IPv6 路由与双栈 DNS'),
                      value: routing.ipv6Enabled,
                      onChanged: (v) => notifier.updateRouting(
                        routing.copyWith(ipv6Enabled: v),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Per-App Proxy & Chain Proxy Shortcuts
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.apps_rounded),
                      title: const Text('分应用代理 (Android)'),
                      subtitle: Text(
                        '${routing.perAppConfig.mode.displayName} · 已选 ${routing.perAppConfig.packages.length} 个应用',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const PerAppProxyScreen(),
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.link_rounded),
                      title: const Text('链式代理（前置中转 → 落地节点）'),
                      subtitle: Text(
                        '已配置 ${ui.data.nodes.where((n) => n.isChained).length} 条中转链路',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ChainProxyScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Custom Routing Rules Editor
              _SectionCard(
                title: '自定义分流规则 (${routing.customRules.length})',
                trailing: FilledButton.tonalIcon(
                  onPressed: () => _showAddRuleDialog(context, ref),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('新增规则'),
                ),
                child: routing.customRules.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Center(
                          child: Text(
                            '可添加域名后缀、IP CIDR、Android 包名或桌面进程名分流规则',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : Column(
                        children: [
                          for (int i = 0; i < routing.customRules.length; i++)
                            _CustomRuleTile(
                              rule: routing.customRules[i],
                              targetNodeName:
                                  routing.customRules[i].targetNodeId != null
                                      ? nodesById[routing
                                              .customRules[i].targetNodeId]
                                          ?.name
                                      : null,
                              onToggle: (enabled) {
                                final next = [...routing.customRules];
                                next[i] = next[i].copyWith(enabled: enabled);
                                notifier.updateRouting(
                                  routing.copyWith(customRules: next),
                                );
                              },
                              onDelete: () {
                                final next = [...routing.customRules]
                                  ..removeAt(i);
                                notifier.updateRouting(
                                  routing.copyWith(customRules: next),
                                );
                              },
                            ),
                        ],
                      ),
              ),
            ],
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
                        RuleMatchType.domainSuffix => '如 openai.com 或 google.com',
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
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

class _CustomRuleTile extends StatelessWidget {
  const _CustomRuleTile({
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
    final actionText = rule.action == RuleActionType.specificNode &&
            targetNodeName != null
        ? '指定: $targetNodeName'
        : rule.action.displayName;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Switch(value: rule.enabled, onChanged: onToggle),
      title: Text(
        rule.value,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${rule.matchType.displayName} → $actionText'
        '${rule.remark.isNotEmpty ? ' · ${rule.remark}' : ''}',
      ),
      trailing: IconButton(
        icon: Icon(
          Icons.delete_outline,
          color: Theme.of(context).colorScheme.error,
        ),
        onPressed: onDelete,
      ),
    );
  }
}
