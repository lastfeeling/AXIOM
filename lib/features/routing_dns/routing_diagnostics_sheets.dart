import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/clash_api/dual_dns_prober.dart';
import '../../core/clash_api/stun_nat_prober.dart';
import '../../core/compiler/rule_match_simulator.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/utils/formatters.dart';
import '../../models/routing_config.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/icons/service_brand_icons.dart';
import '../settings/settings_subscreens.dart';

Future<void> showDnsCompareModal(BuildContext context) {
  return showAdaptiveModal<void>(
    context: context,
    desktopMaxWidth: 520,
    builder: (_) => const DnsCompareSheet(),
  );
}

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

class DnsCompareSheet extends StatelessWidget {
  const DnsCompareSheet({super.key});

  @override
  Widget build(BuildContext context) {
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
                    tr('DNS Compare'),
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
            const DnsComparePanel(embeddedInModal: true),
          ],
        ),
      ),
    );
  }
}

/// Reusable Dual-Path DNS Comparison panel (embedded in `NetworkDiagnosticsScreen`
/// or shown inside `DnsCompareSheet`).
class DnsComparePanel extends ConsumerStatefulWidget {
  const DnsComparePanel({
    super.key,
    this.embeddedInModal = false,
  });

  final bool embeddedInModal;

  @override
  ConsumerState<DnsComparePanel> createState() => _DnsComparePanelState();
}

class _DnsComparePanelState extends ConsumerState<DnsComparePanel> {
  final TextEditingController _domainCtrl = TextEditingController();
  bool _isProbing = false;
  DualDnsComparisonReport? _report;

  @override
  void dispose() {
    _domainCtrl.dispose();
    super.dispose();
  }

  Future<void> _runQuery() async {
    final normalized = DualDnsProber.normalizeDomain(_domainCtrl.text);
    if (_isProbing || normalized.isEmpty) return;

    FocusScope.of(context).unfocus();
    final ui = ref.read(appStateProvider);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final mixedPort = ui.data.settings.mixedPort;

    setState(() => _isProbing = true);
    try {
      final res = await DualDnsProber.probe(
        normalized,
        isConnected: isConnected,
        mixedPort: mixedPort,
      );
      if (mounted) {
        setState(() => _report = res);
      }
    } finally {
      if (mounted) {
        setState(() => _isProbing = false);
      }
    }
  }

  void _copyValue(String text) {
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.selectionClick();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1200),
        content: Text(tr('Copied')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final isConnected = ui.connectionState == VpnConnectionState.connected;
    final scheme = Theme.of(context).colorScheme;
    final surfaceLevel =
        widget.embeddedInModal ? MifanSurfaceLevel.block : MifanSurfaceLevel.card;
    final cardColor = surfaceLevel.colorOf(scheme);
    final rawText = _domainCtrl.text;
    final canQuery =
        !_isProbing && DualDnsProber.normalizeDomain(rawText).isNotEmpty;
    final report = _report;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Material(
                color: cardColor,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: TextField(
                  controller: _domainCtrl,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _runQuery(),
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    prefixIcon: Icon(
                      Icons.dns_outlined,
                      size: 19,
                      color: scheme.onSurfaceVariant,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 42,
                      minHeight: 40,
                    ),
                    hintText: tr('Domain'),
                    hintStyle: TextStyle(
                      fontSize: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                    suffixIcon: rawText.isNotEmpty
                        ? IconButton(
                            tooltip: tr('Clear'),
                            icon: const Icon(Icons.close_rounded, size: 17),
                            onPressed: () {
                              _domainCtrl.clear();
                              setState(() {});
                            },
                          )
                        : null,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 40,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: canQuery ? _runQuery : null,
                child: _isProbing
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: scheme.onPrimary,
                        ),
                      )
                    : Text(tr('Query')),
              ),
            ),
          ],
        ),
        if (report != null) ...[
          const SizedBox(height: 16),
          _DnsVerdictCard(
            report: report,
            cardColor: cardColor,
            scheme: scheme,
          ),
          const SizedBox(height: 16),
          _DnsPathResultCard(
            title: tr('Direct DNS'),
            result: report.direct,
            cardColor: cardColor,
            scheme: scheme,
            flagSuspectedPoison: true,
            onCopy: _copyValue,
          ),
          const SizedBox(height: 16),
          _DnsPathResultCard(
            title: tr('Proxy DNS'),
            result: report.proxy,
            cardColor: cardColor,
            scheme: scheme,
            flagSuspectedPoison: false,
            onCopy: _copyValue,
          ),
        ] else ...[
          const SizedBox(height: 16),
          _DnsIdleOverviewCard(
            title: tr('Direct DNS'),
            resolver: '223.5.5.5 (DoH)',
            statusLabel: tr('Untested'),
            cardColor: cardColor,
            scheme: scheme,
          ),
          const SizedBox(height: 16),
          _DnsIdleOverviewCard(
            title: tr('Proxy DNS'),
            resolver: 'Cloudflare DoH (Proxy)',
            statusLabel: isConnected ? tr('Untested') : tr('Disconnected'),
            cardColor: cardColor,
            scheme: scheme,
          ),
        ],
      ],
    );
  }
}

class _DnsVerdictCard extends StatelessWidget {
  const _DnsVerdictCard({
    required this.report,
    required this.cardColor,
    required this.scheme,
  });

  final DualDnsComparisonReport report;
  final Color cardColor;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final Color verdictColor = switch (report.verdict) {
      DnsCompareVerdict.consistent => const Color(0xFF10B981),
      DnsCompareVerdict.geoSplit => scheme.primary,
      DnsCompareVerdict.poisonedOrFakeIp => scheme.error,
      DnsCompareVerdict.directOnly => scheme.tertiary,
      DnsCompareVerdict.failed => scheme.error,
    };

    return Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 54),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              ServiceBrandIcon.fromRule(
                type: 'DOMAIN',
                payload: report.domain,
                target: '',
                size: 28,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  report.domain,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: verdictColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  report.verdict.displayName,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: verdictColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DnsIdleOverviewCard extends StatelessWidget {
  const _DnsIdleOverviewCard({
    required this.title,
    required this.resolver,
    required this.statusLabel,
    required this.cardColor,
    required this.scheme,
  });

  final String title;
  final String resolver;
  final String statusLabel;
  final Color cardColor;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 14, bottom: 7),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        Material(
          color: cardColor,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: Icon(
                      Icons.dns_outlined,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      resolver,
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
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      statusLabel,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DnsPathResultCard extends StatelessWidget {
  const _DnsPathResultCard({
    required this.title,
    required this.result,
    required this.cardColor,
    required this.scheme,
    required this.flagSuspectedPoison,
    required this.onCopy,
  });

  final String title;
  final DnsPathProbeResult result;
  final Color cardColor;
  final ColorScheme scheme;
  final bool flagSuspectedPoison;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];

    if (result.skippedNotConnected) {
      rows.add(
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: Icon(
                    Icons.link_off_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    result.serverLabel,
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
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    tr('Disconnected'),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      final hasErr = result.hasError && result.ips.isEmpty;
      final badgeColor = hasErr ? scheme.error : const Color(0xFF10B981);
      final badgeLabel = result.elapsedMs != null
          ? '${result.elapsedMs} ms'
          : (hasErr ? tr('Lookup Failed') : '--');

      rows.add(
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Text(
                  tr('Resolver'),
                  style: TextStyle(
                    fontSize: 13.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    result.serverLabel,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    badgeLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: badgeColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      if (result.cnames.isNotEmpty) {
        final cnameText = result.cnameChain;
        rows.add(
          InkWell(
            onTap: () => onCopy(result.cnames.last),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 46),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: [
                    Text(
                      'CNAME',
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        cnameText,
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      if (result.ips.isNotEmpty) {
        for (final ip in result.ips) {
          final poisoned =
              flagSuspectedPoison && DualDnsProber.isSuspectedPoisonOrFakeIp(ip);
          rows.add(
            InkWell(
              onTap: () => onCopy(ip),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 46),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          ip,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: poisoned ? scheme.error : scheme.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (poisoned) ...[
                        const SizedBox(width: 8),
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
                            tr('Suspected Pollution'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: scheme.error,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Icon(
                        Icons.copy_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
      } else {
        final msg = result.hasError ? result.error! : tr('No Records');
        rows.add(
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      msg,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: result.hasError
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 14, bottom: 7),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        Material(
          color: cardColor,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < rows.length; i++) ...[
                rows[i],
                if (i < rows.length - 1)
                  Divider(
                    height: 0.6,
                    thickness: 0.6,
                    indent: 16,
                    endIndent: 16,
                    color: scheme.onSurface.withValues(alpha: 0.08),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class RuleTesterSheet extends StatelessWidget {
  const RuleTesterSheet({super.key});

  @override
  Widget build(BuildContext context) {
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
            const RuleTesterPanel(embeddedInModal: true),
          ],
        ),
      ),
    );
  }
}

/// Reusable Rule Match Simulator panel (embedded in `NetworkDiagnosticsScreen`
/// or shown inside `RuleTesterSheet`).
class RuleTesterPanel extends ConsumerStatefulWidget {
  const RuleTesterPanel({
    super.key,
    this.embeddedInModal = false,
  });

  final bool embeddedInModal;

  @override
  ConsumerState<RuleTesterPanel> createState() => _RuleTesterPanelState();
}

class _RuleTesterPanelState extends ConsumerState<RuleTesterPanel> {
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
    final surfaceLevel =
        widget.embeddedInModal ? MifanSurfaceLevel.block : MifanSurfaceLevel.card;
    final cardColor = surfaceLevel.colorOf(scheme);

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

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.embeddedInModal)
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
          )
        else
          Material(
            color: cardColor,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: TextField(
              controller: _targetCtrl,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                prefixIcon: Icon(
                  Icons.travel_explore_rounded,
                  size: 19,
                  color: scheme.onSurfaceVariant,
                ),
                prefixIconConstraints:
                    const BoxConstraints(minWidth: 42, minHeight: 40),
                hintText: tr('Domain, IP, URL, or Process'),
                hintStyle:
                    TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                suffixIcon: query.isNotEmpty
                    ? IconButton(
                        tooltip: tr('Clear'),
                        onPressed: () {
                          _targetCtrl.clear();
                          setState(() {});
                        },
                        icon: const Icon(Icons.close_rounded, size: 17),
                      )
                    : null,
              ),
            ),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            SizedBox(
              width: 112,
              child: widget.embeddedInModal
                  ? TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: tr('Port'),
                        isDense: true,
                      ),
                    )
                  : Material(
                      color: cardColor,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: TextField(
                        controller: _portCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        style: const TextStyle(fontSize: 14),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          prefixText: '${tr('Port')} ',
                          prefixStyle: TextStyle(
                            fontSize: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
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
                onSelectionChanged: (s) => setState(() => _network = s.first),
              ),
            ),
          ],
        ),
        if (sim != null) ...[
          const SizedBox(height: 14),
          _SimulationResultCard(
            result: sim,
            scheme: scheme,
            backgroundColor: cardColor,
          ),
        ],
      ],
    );
  }
}

class _SimulationResultCard extends StatelessWidget {
  const _SimulationResultCard({
    required this.result,
    required this.scheme,
    required this.backgroundColor,
  });

  final RuleSimulationResult result;
  final ColorScheme scheme;
  final Color backgroundColor;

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
        color: backgroundColor,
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

class StunNatCheckSheet extends StatelessWidget {
  const StunNatCheckSheet({super.key});

  @override
  Widget build(BuildContext context) {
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
          const StunNatCheckPanel(embeddedInModal: true),
        ],
      ),
    );
  }
}

/// Reusable STUN UDP NAT check panel (embedded in `NetworkDiagnosticsScreen`
/// or shown inside `StunNatCheckSheet`).
class StunNatCheckPanel extends ConsumerStatefulWidget {
  const StunNatCheckPanel({
    super.key,
    this.embeddedInModal = false,
  });

  final bool embeddedInModal;

  @override
  ConsumerState<StunNatCheckPanel> createState() => _StunNatCheckPanelState();
}

class _StunNatCheckPanelState extends ConsumerState<StunNatCheckPanel> {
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
    final surfaceLevel =
        widget.embeddedInModal ? MifanSurfaceLevel.block : MifanSurfaceLevel.card;
    final cardColor = surfaceLevel.colorOf(scheme);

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

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
            color: cardColor,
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
