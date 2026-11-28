import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/compiler/singbox_config_compiler.dart';
import '../../models/proxy_node.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

/// NekoBox-style visual Chain Proxy Builder: Relay Node (前置中转) -> Landing Node (落地节点).
class ChainProxyScreen extends ConsumerStatefulWidget {
  const ChainProxyScreen({super.key});

  @override
  ConsumerState<ChainProxyScreen> createState() => _ChainProxyScreenState();
}

class _ChainProxyScreenState extends ConsumerState<ChainProxyScreen> {
  String? _relayId;
  String? _landingId;

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final nodes = ui.data.nodes;
    final byId = {for (final n in nodes) n.id: n};
    final chainedNodes = nodes.where((n) => n.isChained).toList();
    final scheme = Theme.of(context).colorScheme;
    final liquidGlass = ui.data.settings.liquidGlassEnabled;

    return LiquidGlassBackdrop(
      enabled: liquidGlass,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('链式代理（前置中转 → 落地）'),
        ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: scheme.primaryContainer.withValues(alpha: 0.35),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '快速串联代理链',
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '典型用法：高速机场/自建中转节点作为「前置节点」，原生住宅 SOCKS5 / SS / VLESS 节点作为「落地节点」，隐藏真实出口 IP 且保持高速稳定。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<String>(
                        initialValue: byId.containsKey(_relayId) ? _relayId : null,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '① 前置中转节点 (Relay)',
                        ),
                        items: [
                          for (final n in nodes)
                            DropdownMenuItem(
                              value: n.id,
                              child: Text(
                                '[${n.protocol.displayName}] ${n.name}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() => _relayId = v),
                      ),
                      const SizedBox(height: 10),
                      const Center(child: Icon(Icons.arrow_downward_rounded)),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue:
                            byId.containsKey(_landingId) ? _landingId : null,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '② 最终落地节点 (Landing)',
                        ),
                        items: [
                          for (final n in nodes)
                            DropdownMenuItem(
                              value: n.id,
                              child: Text(
                                '[${n.protocol.displayName}] ${n.name}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() => _landingId = v),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: (_relayId != null && _landingId != null)
                              ? () async {
                                  final err = await notifier.setChainDetour(
                                    landingNodeId: _landingId!,
                                    relayNodeId: _relayId!,
                                  );
                                  if (!context.mounted) return;
                                  if (err != null) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(err)),
                                    );
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('已绑定链式代理，选中落地节点即可生效'),
                                      ),
                                    );
                                  }
                                }
                              : null,
                          icon: const Icon(Icons.link_rounded),
                          label: const Text('绑定中转链路'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                '已配置的代理链 (${chainedNodes.length})',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              if (chainedNodes.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: Text('暂未配置链式代理')),
                  ),
                )
              else
                for (final landing in chainedNodes)
                  _ChainItemCard(
                    landing: landing,
                    chain: ChainProxyValidator.resolveChain(landing, byId),
                    onUse: () {
                      notifier.selectNode(landing.id);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('已选中落地节点: ${landing.name}')),
                      );
                    },
                    onUnbind: () => notifier.setChainDetour(
                      landingNodeId: landing.id,
                      relayNodeId: null,
                    ),
                  ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _ChainItemCard extends StatelessWidget {
  const _ChainItemCard({
    required this.landing,
    required this.chain,
    required this.onUse,
    required this.onUnbind,
  });

  final ProxyNode landing;
  final List<ProxyNode> chain;
  final VoidCallback onUse;
  final VoidCallback onUnbind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                const Chip(label: Text('本机')),
                for (final hop in chain) ...[
                  const Icon(Icons.arrow_forward_rounded, size: 16),
                  Chip(
                    backgroundColor: hop.id == landing.id
                        ? scheme.primaryContainer
                        : scheme.surfaceContainerHighest,
                    label: Text('[${hop.protocol.displayName}] ${hop.name}'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: onUnbind,
                  child: const Text('解除链式绑定'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: onUse,
                  child: const Text('选用该链路'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
