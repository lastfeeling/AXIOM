import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/clash_api/stun_nat_prober.dart';
import '../../core/compiler/rule_match_simulator.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/utils/formatters.dart';
import '../../models/routing_config.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/icons/service_brand_icons.dart';
import '../settings/settings_subscreens.dart';

Future<void> showRuleTesterModal(BuildContext context) {
  return showAdaptiveModal<void>(
    context: context,
    desktopMaxWidth: 520,
    builder: (_) => const RuleTesterSheet(),
  );
}

Future<void> showStunNatCheckModal(BuildContext context) {
  return showAdaptiveModal<void>(
    context: context,
    desktopMaxWidth: 480,
    builder: (_) => const StunNatCheckSheet(),
  );
}

class RuleTesterSheet extends ConsumerStatefulWidget {
  const RuleTesterSheet({super.key});

  @override
  ConsumerState<RuleTesterSheet> createState() => _RuleTesterSheetState();
}

class _RuleTesterSheetState extends ConsumerState<RuleTesterSheet> {
  final TextEditingController _targetCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController(text: '443');
  String _network = 'tcp';

  @override
  void dispose() {
    _targetCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final query = _targetCtrl.text.trim();
    final portOverride = int.tryParse(_portCtrl.text.trim());

    final sim = query.isEmpty
        ? null
        : RuleMatchSimulator.simulate(
            rawInput: query,
            routing: ui.data.routing,
            activeGroup: ui.activeGroup,
            allNodes: ui.data.nodes,
            activeNodeDisplayName: ui.activeDisplayNodeName,
            tailscale: ui.data.settings.tailscale,
            portOverride: portOverride,
            network: _network,
            isAndroid: Platform.isAndroid,
            rulesetPathsByTag:
                ref.read(appStateProvider.notifier).rulesetPathsByTag,
          );

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 18,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Rule Tester'),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _targetCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: tr('Domain, IP, URL, or Process'),
                prefixIcon: const Icon(Icons.travel_explore_rounded, size: 20),
                suffixIcon: query.isNotEmpty
                    ? IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          _targetCtrl.clear();
                          setState(() {});
                        },
                        icon: const Icon(Icons.clear_rounded, size: 18),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                SizedBox(
                  width: 108,
                  child: TextField(
                    controller: _portCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: tr('Port'),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'tcp', label: Text('TCP')),
                      ButtonSegment(value: 'udp', label: Text('UDP')),
                    ],
                    selected: {_network},
                    onSelectionChanged: (s) =>
                        setState(() => _network = s.first),
                  ),
                ),
              ],
            ),
            if (sim != null) ...[
              const SizedBox(height: 14),
              _SimulationResultCard(result: sim, scheme: scheme),
            ],
          ],
        ),
      ),
    );
  }
}

class _SimulationResultCard extends StatelessWidget {
  const _SimulationResultCard({
    required this.result,
    required this.scheme,
  });

  final RuleSimulationResult result;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final Color actionColor = switch (result.action) {
      RuleActionType.reject => scheme.error,
      RuleActionType.direct => const Color(0xFF10B981),
      RuleActionType.proxy => scheme.primary,
      RuleActionType.specificNode => scheme.tertiary,
    };

    Widget infoRow(String label, String value) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MifanSurfaceLevel.block.colorOf(scheme),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ServiceBrandIcon.fromRule(
                type: 'DOMAIN',
                payload: result.normalizedTarget,
                target: result.outboundLabel,
                size: 28,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${result.normalizedTarget}:${result.port} (${result.network})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: actionColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  result.action.displayName,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: actionColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Divider(
            height: 0.6,
            thickness: 0.6,
            color: scheme.onSurface.withValues(alpha: 0.08),
          ),
          const SizedBox(height: 4),
          infoRow(tr('Matched Rule'), result.matchedRuleTitle),
          infoRow(tr('Match Detail'), result.matchedDetail),
          infoRow(tr('Outbound'), result.outboundLabel),
          infoRow('DNS', result.dnsLabel),
        ],
      ),
    );
  }
}

class StunNatCheckSheet extends ConsumerStatefulWidget {
  const StunNatCheckSheet({super.key});

  @override
  ConsumerState<StunNatCheckSheet> createState() => _StunNatCheckSheetState();
}

class _StunNatCheckSheetState extends ConsumerState<StunNatCheckSheet> {
  bool _viaProxy = true;
  bool _isProbing = false;
  StunNatProbeReport? _report;
  bool _initializedMode = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initializedMode) {
      _initializedMode = true;
      final isConnected = ref.read(appStateProvider).connectionState ==
          VpnConnectionState.connected;
      _viaProxy = isConnected;
    }
  }

  Future<void> _runProbe() async {
    if (_isProbing) return;
    final ui = ref.read(appStateProvider);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    if (_viaProxy && !isConnected) {
      setState(() {
        _report = StunNatProbeReport(
          behavior: NatBehaviorType.udpBlocked,
          viaProxy: true,
          errorDetail: tr('Connect proxy first to test node UDP NAT'),
        );
      });
      return;
    }

    setState(() => _isProbing = true);
    try {
      final rep = await StunNatProber.probe(
        viaProxy: _viaProxy,
        mixedPort: ui.data.settings.mixedPort,
      );
      if (mounted) {
        setState(() => _report = rep);
      }
    } finally {
      if (mounted) {
        setState(() => _isProbing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rep = _report;

    final Color badgeColor = switch (rep?.behavior) {
      NatBehaviorType.openInternet ||
      NatBehaviorType.fullCone ||
      NatBehaviorType.endpointIndependent =>
        const Color(0xFF10B981),
      NatBehaviorType.symmetric => const Color(0xFFF59E0B),
      NatBehaviorType.udpBlocked => scheme.error,
      null => scheme.onSurfaceVariant,
    };

    Widget rowItem(String label, String val) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                val,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('NAT Check'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: true, label: Text(tr('Proxy'))),
              ButtonSegment(value: false, label: Text(tr('Direct'))),
            ],
            selected: {_viaProxy},
            onSelectionChanged: (s) {
              setState(() {
                _viaProxy = s.first;
                _report = null;
              });
            },
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: MifanSurfaceLevel.block.colorOf(scheme),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      tr('NAT Type'),
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        rep?.behavior.displayName ?? tr('Untested'),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: badgeColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  color: scheme.onSurface.withValues(alpha: 0.08),
                ),
                const SizedBox(height: 4),
                rowItem(
                  tr('UDP Status'),
                  rep == null ? '--' : rep.behavior.gamingReadiness,
                ),
                rowItem(
                  tr('Mapped Endpoint'),
                  rep?.primaryMapped?.formatted ?? '--',
                ),
                rowItem(
                  tr('Latency'),
                  rep?.rttMs != null ? '${rep!.rttMs} ms' : '--',
                ),
                if (rep?.errorDetail != null && rep!.errorDetail!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      rep.errorDetail!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: scheme.error),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _isProbing ? null : _runProbe,
            icon: _isProbing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.radar_rounded, size: 18),
            label: Text(_isProbing ? tr('Testing...') : tr('Start Test')),
          ),
        ],
      ),
    );
  }
}

/// Static Hosts management card inside `DnsAdvancedScreen`.
class StaticHostsSection extends ConsumerWidget {
  const StaticHostsSection({super.key});

  Future<void> _showAddHostDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final domainCtrl = TextEditingController();
    final ipCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Add Host')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: domainCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: tr('Domain'),
                hintText: 'nas.internal',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ipCtrl,
              decoration: const InputDecoration(
                labelText: 'IP',
                hintText: '192.168.1.10',
              ),
            ),
          ],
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
    );

    if (ok == true) {
      final dom = domainCtrl.text.trim().toLowerCase();
      final ipVal = ipCtrl.text.trim();
      if (dom.isEmpty || ipVal.isEmpty) return;
      final routing = ref.read(appStateProvider).data.routing;
      final entry = CustomHostEntry(
        id: generateId('host'),
        domain: dom,
        ip: ipVal,
      );
      await ref.read(appStateProvider.notifier).updateRouting(
            routing.copyWith(
              customHosts: [...routing.customHosts, entry],
            ),
          );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final routing = ui.data.routing;
    final hosts = routing.customHosts;
    final scheme = Theme.of(context).colorScheme;

    return SettingsSection(
      title: tr('Static Hosts'),
      children: [
        for (final h in hosts)
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
              child: Row(
                children: [
                  Transform.scale(
                    scale: 0.82,
                    child: Switch(
                      value: h.enabled,
                      onChanged: (v) {
                        final next = routing.customHosts
                            .map((e) => e.id == h.id ? e.copyWith(enabled: v) : e)
                            .toList();
                        notifier.updateRouting(
                          routing.copyWith(customHosts: next),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      h.domain,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    constraints: const BoxConstraints(maxWidth: 130),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      h.ip,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    tooltip: tr('Delete'),
                    icon: Icon(Icons.delete_outline, color: scheme.error),
                    onPressed: () {
                      final next = routing.customHosts
                          .where((e) => e.id != h.id)
                          .toList();
                      notifier.updateRouting(
                        routing.copyWith(customHosts: next),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        SettingsNavRow(
          icon: Icons.add_rounded,
          title: tr('Add Host'),
          showChevron: false,
          onTap: () => _showAddHostDialog(context, ref),
        ),
      ],
    );
  }
}
