import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/parser/profile_structure_parser.dart';
import '../../core/storage/ruleset_manager.dart';
import '../../core/utils/formatters.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/compact_search_field.dart';
import '../../ui/desktop_chrome.dart';
import '../../ui/icons/service_brand_icons.dart';
import '../chain_proxy/chain_proxy_screen.dart';
import '../per_app_proxy/per_app_proxy_screen.dart';
import '../settings/settings_subscreens.dart';
import 'routing_diagnostics_sheets.dart';

/// Minimalist, FlClash-unified mode-aware Routing screen.
///
/// - Top grouped card: Per-App/Process, Chain Proxy, Custom Rules (dedicated sub-screen),
///   DNS & Sniff (including Block QUIC), and 1-tap Online Ruleset Updater.
/// - Full Profile Mode: native profile rules with real brand vector icons, search & target filter.
/// - Node Mode: 4-segment routing preset + 32 built-in MetaCubeX `.srs` categories in 8 clean
///   collapsible cards with genuine official brand SVG icons.
class RoutingDnsScreen extends ConsumerStatefulWidget {
  const RoutingDnsScreen({super.key});

  @override
  ConsumerState<RoutingDnsScreen> createState() => _RoutingDnsScreenState();
}

class _RoutingDnsScreenState extends ConsumerState<RoutingDnsScreen> {
  String _ruleTargetFilter = 'ALL';
  String _ruleSearchQuery = '';
  String _builtInSearchQuery = '';
  RuleActionType? _builtInActionFilter;
  String? _lastFullProfileGroupId;

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final routing = ui.data.routing;
    final group = ui.activeGroup;
    final chainCount = ui.data.nodes.where((n) => n.isChained).length;
    final customTotal =
        routing.customRules.length + routing.customRemoteRuleSets.length;
    final rulesetStatus = ui.rulesetStatus;
    final rsProgress = ui.rulesetUpdateProgress;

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

    final installedCount =
        rulesetStatus?.installedCount ?? RulesetManager.allRuleSetTags.length;
    final rulesetTrailing = rsProgress != null
        ? '${rsProgress.completed}/${rsProgress.total}'
        : trArgs('{count} sets', {'count': installedCount});
    final processRuleCount = routing.customRules
        .where((r) => r.matchType == RuleMatchType.processName)
        .length;

    final bodyList = Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: isWide ? 960 : 760),
        child: ListView(
          padding: EdgeInsets.fromLTRB(hPad, isWide ? 16 : 8, hPad, isWide ? 28 : 112),
          children: [
            // Unified FlClash top navigation card (5 crisp single-line rows)
            SettingsSection(
              children: [
                SettingsNavRow(
                  icon: Platform.isAndroid
                      ? Icons.apps_rounded
                      : Icons.terminal_rounded,
                  title: Platform.isAndroid
                      ? tr('Per-App Proxy')
                      : tr('Process Routing'),
                  trailingValue: Platform.isAndroid
                      ? (routing.perAppConfig.mode == PerAppProxyMode.off
                          ? tr('All Apps')
                          : trArgs('{count} selected', {
                              'count': routing.perAppConfig.packages.length,
                            }))
                      : trArgs('{count} rules', {'count': processRuleCount}),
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
                  title: tr('Chain Proxy'),
                  trailingValue: chainCount > 0
                      ? trArgs('{count} chains', {'count': chainCount})
                      : null,
                  onTap: () => pushPage(
                    ChainProxyScreen(
                      initialGroupId: group.id,
                      allowGroupSelection: true,
                    ),
                  ),
                ),
                SettingsNavRow(
                  icon: Icons.tune_rounded,
                  title: tr('Custom Rules'),
                  trailingValue: customTotal > 0
                      ? trArgs('{count} rules', {'count': customTotal})
                      : null,
                  onTap: () => pushPage(const CustomRulesScreen()),
                ),
                SettingsNavRow(
                  icon: Icons.dns_outlined,
                  title: tr('DNS & Sniffing'),
                  trailingValue: routing.dnsMode == DnsMode.fakeIp
                      ? 'FakeIP'
                      : 'Real-IP',
                  onTap: () => pushPage(const DnsAdvancedScreen()),
                ),
                SettingsNavRow(
                  icon: Icons.folder_zip_outlined,
                  title: tr('Rule Sets'),
                  trailingValue: rulesetTrailing,
                  trailingWidget: rsProgress != null
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  onTap: () => pushPage(const ResourcesSettingsScreen()),
                ),
                SettingsNavRow(
                  icon: Icons.fact_check_outlined,
                  title: tr('Rule Tester'),
                  onTap: () => showRuleTesterModal(context),
                ),
                SettingsNavRow(
                  icon: Icons.radar_rounded,
                  title: tr('NAT Check'),
                  onTap: () => showStunNatCheckModal(context),
                ),
                SettingsNavRow(
                  icon: Icons.compare_arrows_rounded,
                  title: tr('DNS Compare'),
                  onTap: () => showDnsCompareModal(context),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Mode-aware rules section immediately below
            if (group.isFullProfile)
              ..._buildFullProfileRulesSection(context, group)
            else
              ..._buildNodeModeRulesSection(context, ui, notifier),
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: isWide ? null : AppBar(title: Text(tr('Routing'))),
      body: isWide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DesktopSheetTopBar(title: tr('Routing')),
                Expanded(child: bodyList),
              ],
            )
          : bodyList,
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
        padding: const EdgeInsets.only(left: 14, bottom: 7),
        child: Text(
          trArgs('Profile Rules ({count})', {'count': structure.rules.length}),
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
      CompactSearchField(
        hintText: tr('Search rules'),
        value: _ruleSearchQuery,
        onChanged: (v) => setState(() => _ruleSearchQuery = v),
        onClear: () => setState(() => _ruleSearchQuery = ''),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            CompactFilterPill(
              label: '${tr('All')} (${structure.rules.length})',
              selected: _ruleTargetFilter == 'ALL',
              onTap: () => setState(() => _ruleTargetFilter = 'ALL'),
            ),
            const SizedBox(width: 6),
            for (final entry in topTargets.take(10)) ...[
              CompactFilterPill(
                label: '${entry.key} (${entry.value})',
                selected: _ruleTargetFilter == entry.key,
                onTap: () => setState(() => _ruleTargetFilter = entry.key),
              ),
              const SizedBox(width: 6),
            ],
          ],
        ),
      ),
      const SizedBox(height: 10),
      if (shownRules.isEmpty)
        Material(
          color: MifanSurfaceLevel.card.colorOf(scheme),
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text(
                tr('No matching rules'),
                style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant),
              ),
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
                    indent: 54,
                    endIndent: 16,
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
    final byCat = {for (final p in builtIns) p.category: p};
    final nodesById = {for (final n in ui.data.nodes) n.id: n};

    final q = _builtInSearchQuery.trim().toLowerCase();
    final isFiltering = q.isNotEmpty || _builtInActionFilter != null;

    bool matches(BuiltInRulePolicy p) {
      if (_builtInActionFilter != null && p.action != _builtInActionFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      return p.category.title.toLowerCase().contains(q) ||
          p.category.subtitle.toLowerCase().contains(q) ||
          p.category.ruleSetTags.any((t) => t.toLowerCase().contains(q));
    }

    final filteredPolicies = builtIns.where(matches).toList();
    final showFinalFallback = routing.preset == RoutingPreset.bypassLanAndCn ||
        routing.preset == RoutingPreset.gfwOnly;
    final finalTitleLower = tr('Final Fallback').toLowerCase();
    final unmatchedLower = tr('Unmatched Traffic').toLowerCase();
    final finalMatchesFilter = showFinalFallback &&
        (_builtInActionFilter == null ||
            routing.effectiveFinalAction == _builtInActionFilter) &&
        (q.isEmpty ||
            finalTitleLower.contains(q) ||
            unmatchedLower.contains(q) ||
            'final'.contains(q) ||
            'fallback'.contains(q) ||
            'match'.contains(q));

    return [
      // Built-in rules header + compact reset
      Padding(
        padding: const EdgeInsets.only(left: 14, right: 6, bottom: 7),
        child: Row(
          children: [
            Expanded(
              child: Text(
                tr('Built-in Rules'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _confirmResetBuiltIns(context, notifier),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Text(
                  tr('Reset'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: scheme.primary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      CompactSearchField(
        hintText: tr('Search rules'),
        value: _builtInSearchQuery,
        onChanged: (v) => setState(() => _builtInSearchQuery = v),
        onClear: () => setState(() => _builtInSearchQuery = ''),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            CompactFilterPill(
              label: tr('All'),
              selected: _builtInActionFilter == null,
              onTap: () => setState(() => _builtInActionFilter = null),
            ),
            const SizedBox(width: 6),
            for (final action in RuleActionType.values) ...[
              CompactFilterPill(
                label: action.displayName,
                selected: _builtInActionFilter == action,
                onTap: () => setState(() {
                  _builtInActionFilter =
                      _builtInActionFilter == action ? null : action;
                }),
              ),
              const SizedBox(width: 6),
            ],
          ],
        ),
      ),
      const SizedBox(height: 10),

      if (isFiltering) ...[
        if (filteredPolicies.isEmpty && !finalMatchesFilter)
          Material(
            color: MifanSurfaceLevel.card.colorOf(scheme),
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  tr('No matching rules'),
                  style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
          )
        else ...[
          if (filteredPolicies.isNotEmpty)
            SettingsSection(
              children: [
                for (final policy in filteredPolicies)
                  _BuiltInPolicyRow(
                    policy: policy,
                    targetNodeName: policy.targetNodeId != null
                        ? nodesById[policy.targetNodeId]?.name
                        : null,
                    onToggle: (v) => notifier.updateBuiltInRulePolicy(
                      policy.category,
                      enabled: v,
                    ),
                    onConfigureAction: () =>
                        _showPolicyActionSheet(context, ref, policy),
                  ),
              ],
            ),
          if (finalMatchesFilter) ...[
            if (filteredPolicies.isNotEmpty) const SizedBox(height: 10),
            _buildFinalFallbackCard(context, routing, nodesById),
          ],
        ],
      ] else ...[
        for (int gIdx = 0; gIdx < RuleCategoryGroup.values.length; gIdx++) ...[
          _RuleCategoryGroupCard(
            group: RuleCategoryGroup.values[gIdx],
            policies: [
              for (final cat in RuleCategoryGroup.values[gIdx].categories)
                byCat[cat]!,
            ],
            nodesById: nodesById,
            initiallyExpanded: gIdx < 2,
            onTogglePolicy: (cat, v) =>
                notifier.updateBuiltInRulePolicy(cat, enabled: v),
            onConfigurePolicy: (policy) =>
                _showPolicyActionSheet(context, ref, policy),
          ),
          if (gIdx < RuleCategoryGroup.values.length - 1)
            const SizedBox(height: 10),
        ],
        if (showFinalFallback) ...[
          const SizedBox(height: 10),
          _buildFinalFallbackCard(context, routing, nodesById),
        ],
      ],
    ];
  }

  Widget _buildFinalFallbackCard(
    BuildContext context,
    RoutingAndDnsConfig routing,
    Map<String, dynamic> nodesById,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final action = routing.effectiveFinalAction;
    final Color badgeColor = switch (action) {
      RuleActionType.reject => scheme.error,
      RuleActionType.direct => const Color(0xFF10B981),
      RuleActionType.proxy => scheme.primary,
      RuleActionType.specificNode => scheme.tertiary,
    };
    final targetName = routing.finalTargetNodeId != null
        ? (nodesById[routing.finalTargetNodeId]?.name as String?)
        : null;
    final badgeLabel =
        action == RuleActionType.specificNode && targetName != null
            ? targetName
            : action.displayName;

    return SettingsSection(
      children: [
        InkWell(
          onTap: () => _showFinalActionSheet(context, ref),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: Icon(
                      Icons.alt_route_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      tr('Final Fallback'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    constraints: const BoxConstraints(maxWidth: 112),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      badgeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: badgeColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showFinalActionSheet(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final ui = ref.read(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final routing = ui.data.routing;
    RuleActionType selectedAction = routing.effectiveFinalAction;
    String? targetNodeId = routing.finalTargetNodeId;
    String? filterGroupId = ui.activeGroup.id;
    final groups = ui.visibleGroups;
    const allowedActions = [
      RuleActionType.proxy,
      RuleActionType.direct,
      RuleActionType.specificNode,
    ];

    await showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 440,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final groupNodes = filterGroupId == null
              ? ui.data.nodes
              : ui.data.nodes.where((n) => n.groupId == filterGroupId).toList();
          final validValue =
              groupNodes.any((n) => n.id == targetNodeId) ? targetNodeId : null;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Unmatched Traffic'),
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final a in allowedActions)
                        ChoiceChip(
                          showCheckmark: false,
                          label: Text(a.displayName),
                          selected: selectedAction == a,
                          onSelected: (_) => setLocal(() => selectedAction = a),
                        ),
                    ],
                  ),
                  if (selectedAction == RuleActionType.specificNode) ...[
                    const SizedBox(height: 14),
                    if (groups.length > 1) ...[
                      DropdownButtonFormField<String?>(
                        initialValue: groups.any((g) => g.id == filterGroupId)
                            ? filterGroupId
                            : null,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: tr('Group')),
                        items: [
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text(tr('All Groups')),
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
                      decoration: InputDecoration(labelText: tr('Target Node')),
                      items: [
                        for (final n in groupNodes)
                          DropdownMenuItem(
                            value: n.id,
                            child: Text(
                              '${n.isChained ? '[${tr('Chain')}] ' : ''}${n.name}',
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
                      onPressed: selectedAction == RuleActionType.specificNode &&
                              targetNodeId == null
                          ? null
                          : () {
                              notifier.updateRouting(
                                routing.copyWith(
                                  finalActionOverride: selectedAction,
                                  finalTargetNodeId: selectedAction ==
                                          RuleActionType.specificNode
                                      ? targetNodeId
                                      : null,
                                  clearFinalTargetNode: selectedAction !=
                                      RuleActionType.specificNode,
                                ),
                              );
                              Navigator.pop(ctx);
                            },
                      child: Text(tr('Apply')),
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

  Future<void> _confirmResetBuiltIns(
    BuildContext context,
    AppStateNotifier notifier,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Reset Built-in Rules')),
        content: Text(
          tr('Restore all built-in routing rules to their default settings.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Reset')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await notifier.resetBuiltInRulePolicies();
    }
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
      desktopMaxWidth: 440,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final scheme = Theme.of(ctx).colorScheme;
          final groupNodes = filterGroupId == null
              ? ui.data.nodes
              : ui.data.nodes.where((n) => n.groupId == filterGroupId).toList();
          final validValue =
              groupNodes.any((n) => n.id == targetNodeId) ? targetNodeId : null;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ServiceBrandIcon(category: policy.category, size: 30),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          policy.category.title,
                          style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      for (final tag in policy.category.ruleSetTags)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: MifanSurfaceLevel.block.colorOf(scheme),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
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
                          onSelected: (_) => setLocal(() => selectedAction = a),
                        ),
                    ],
                  ),
                  if (selectedAction == RuleActionType.specificNode) ...[
                    const SizedBox(height: 14),
                    if (groups.length > 1) ...[
                      DropdownButtonFormField<String?>(
                        initialValue: groups.any((g) => g.id == filterGroupId)
                            ? filterGroupId
                            : null,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: tr('Group')),
                        items: [
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text(tr('All Groups')),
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
                      decoration: InputDecoration(labelText: tr('Target Node')),
                      items: [
                        for (final n in groupNodes)
                          DropdownMenuItem(
                            value: n.id,
                            child: Text(
                              '${n.isChained ? '[${tr('Chain')}] ' : ''}${n.name}',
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
                      onPressed: selectedAction == RuleActionType.specificNode &&
                              targetNodeId == null
                          ? null
                          : () {
                              notifier.updateBuiltInRulePolicy(
                                policy.category,
                                action: selectedAction,
                                targetNodeId: selectedAction ==
                                        RuleActionType.specificNode
                                    ? targetNodeId
                                    : null,
                                clearTargetNode: selectedAction !=
                                    RuleActionType.specificNode,
                              );
                              Navigator.pop(ctx);
                            },
                      child: Text(tr('Apply')),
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

  Future<void> _showDesktopProcessRuleSheet(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final presets = <(String, String)>[
      ('Telegram.exe', 'Telegram'),
      ('Discord.exe', 'Discord'),
      ('chrome.exe', 'Chrome'),
      ('msedge.exe', 'Edge'),
      ('Code.exe', 'VS Code'),
      ('Cursor.exe', 'Cursor'),
      ('steam.exe', 'Steam'),
      ('git.exe', 'Git'),
      ('qbittorrent.exe', 'qBittorrent'),
      ('Thunder.exe', tr('Thunder')),
      ('python.exe', 'Python'),
    ];
    final customCtrl = TextEditingController();
    RuleActionType action = RuleActionType.proxy;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('Process Routing')),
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
                    segments: [
                      ButtonSegment(
                        value: RuleActionType.proxy,
                        label: Text(tr('Proxy')),
                      ),
                      ButtonSegment(
                        value: RuleActionType.direct,
                        label: Text(tr('Direct')),
                      ),
                      ButtonSegment(
                        value: RuleActionType.reject,
                        label: Text(tr('Block')),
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
                  decoration: InputDecoration(
                    labelText: tr('Process Name'),
                    hintText: 'qbittorrent.exe',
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
              child: Text(tr('Add')),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Dedicated FlClash-style Sub-Screen: Custom Rules & Remote .srs Rule-Sets
// =============================================================================

class CustomRulesScreen extends ConsumerWidget {
  const CustomRulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(uiCoreStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final routing = ui.data.routing;
    final group = ui.activeGroup;
    final nodesById = {for (final n in ui.data.nodes) n.id: n};

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Custom Rules')),
        actions: [
          IconButton(
            tooltip: tr('Batch Paste'),
            icon: const Icon(Icons.playlist_add_rounded),
            onPressed: () => _showBatchImportRulesDialog(context, ref),
          ),
          IconButton(
            tooltip: tr('Add Rule'),
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _showAddRuleDialog(context, ref),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              if (group.isFullProfile) ...[
                SettingsSection(
                  children: [
                    SettingsSwitchRow(
                      icon: Icons.layers_outlined,
                      title: tr('Apply to Full Profile'),
                      value: routing.applyCustomRulesToFullProfile,
                      onChanged: (v) => notifier.updateRouting(
                        routing.copyWith(applyCustomRulesToFullProfile: v),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
              ],
              SettingsSection(
                title: tr('Rules'),
                children: [
                  for (int i = 0; i < routing.customRules.length; i++)
                    _CustomRuleRow(
                      rule: routing.customRules[i],
                      targetNodeName: routing.customRules[i].targetNodeId != null
                          ? nodesById[routing.customRules[i].targetNodeId]?.name
                          : null,
                      canMoveUp: i > 0,
                      canMoveDown: i < routing.customRules.length - 1,
                      onMoveUp: () {
                        final next = [...routing.customRules];
                        final item = next.removeAt(i);
                        next.insert(i - 1, item);
                        notifier.updateRouting(
                          routing.copyWith(customRules: next),
                        );
                      },
                      onMoveDown: () {
                        final next = [...routing.customRules];
                        final item = next.removeAt(i);
                        next.insert(i + 1, item);
                        notifier.updateRouting(
                          routing.copyWith(customRules: next),
                        );
                      },
                      onToggle: (enabled) {
                        final next = [...routing.customRules];
                        next[i] = next[i].copyWith(enabled: enabled);
                        notifier.updateRouting(
                          routing.copyWith(customRules: next),
                        );
                      },
                      onDelete: () {
                        final next = [...routing.customRules]..removeAt(i);
                        notifier.updateRouting(
                          routing.copyWith(customRules: next),
                        );
                      },
                    ),
                  SettingsNavRow(
                    icon: Icons.add_rounded,
                    title: tr('Add Rule'),
                    showChevron: false,
                    onTap: () => _showAddRuleDialog(context, ref),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SettingsSection(
                title: tr('Remote Rule Sets'),
                children: [
                  for (int i = 0; i < routing.customRemoteRuleSets.length; i++)
                    _RemoteRuleSetRow(
                      ruleSet: routing.customRemoteRuleSets[i],
                      targetNodeName:
                          routing.customRemoteRuleSets[i].targetNodeId != null
                              ? nodesById[routing
                                      .customRemoteRuleSets[i].targetNodeId]
                                  ?.name
                              : null,
                      onToggle: (enabled) {
                        final next = [...routing.customRemoteRuleSets];
                        next[i] = next[i].copyWith(enabled: enabled);
                        notifier.updateRouting(
                          routing.copyWith(customRemoteRuleSets: next),
                        );
                      },
                      onDelete: () {
                        final next = [...routing.customRemoteRuleSets]
                          ..removeAt(i);
                        notifier.updateRouting(
                          routing.copyWith(customRemoteRuleSets: next),
                        );
                      },
                    ),
                  SettingsNavRow(
                    icon: Icons.add_link_rounded,
                    title: tr('Add Remote Rule Set'),
                    showChevron: false,
                    onTap: () => _showAddRemoteRuleSetDialog(context, ref),
                  ),
                ],
              ),
            ],
          ),
        ),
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
          title: Text(tr('Add Rule')),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<RuleMatchType>(
                    initialValue: matchType,
                    decoration: InputDecoration(labelText: tr('Type')),
                    items: [
                      for (final t in RuleMatchType.values)
                        if (Platform.isAndroid
                            ? t != RuleMatchType.processName
                            : t != RuleMatchType.packageName)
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
                      labelText: tr('Match Value'),
                      hintText: switch (matchType) {
                        RuleMatchType.domainSuffix => 'openai.com',
                        RuleMatchType.domainKeyword => 'github',
                        RuleMatchType.domainFull => 'api.example.com',
                        RuleMatchType.domainRegex => r'^ad\..*\.com$',
                        RuleMatchType.ipCidr => '1.1.1.0/24',
                        RuleMatchType.port => tr('443 or 8000:8080'),
                        RuleMatchType.packageName => 'org.telegram.messenger',
                        RuleMatchType.processName => 'chrome.exe',
                        RuleMatchType.geoSite => 'geosite-openai',
                        RuleMatchType.geoIp => 'geoip-cn',
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<RuleActionType>(
                    initialValue: action,
                    decoration: InputDecoration(labelText: tr('Action')),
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
                      decoration: InputDecoration(labelText: tr('Target Node')),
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
                    decoration: InputDecoration(labelText: tr('Remark')),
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
              onPressed: action == RuleActionType.specificNode &&
                      targetNodeId == null
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(tr('Add')),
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

  Future<void> _showBatchImportRulesDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final textCtrl = TextEditingController();
    RuleActionType defaultAction = RuleActionType.proxy;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('Batch Paste')),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<RuleActionType>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: RuleActionType.proxy,
                        label: Text(tr('Proxy')),
                      ),
                      ButtonSegment(
                        value: RuleActionType.direct,
                        label: Text(tr('Direct')),
                      ),
                      ButtonSegment(
                        value: RuleActionType.reject,
                        label: Text(tr('Block')),
                      ),
                    ],
                    selected: {defaultAction},
                    onSelectionChanged: (s) =>
                        setLocal(() => defaultAction = s.first),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: textCtrl,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText:
                        'DOMAIN-SUFFIX,emby.example.com,PROXY\nPROCESS-NAME,qbittorrent.exe,DIRECT\n1.1.1.1/32',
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
              child: Text(tr('Import')),
            ),
          ],
        ),
      ),
    );

    if (ok == true && textCtrl.text.trim().isNotEmpty) {
      final parsed = CustomRouteRule.parseBatchLines(
        textCtrl.text,
        defaultAction: defaultAction,
        idGenerator: (i) => generateId('batch_$i'),
      );
      if (parsed.isEmpty) return;
      final routing = ref.read(appStateProvider).data.routing;
      await ref.read(appStateProvider.notifier).updateRouting(
            routing.copyWith(customRules: [...routing.customRules, ...parsed]),
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              trArgs('Imported {count} rules', {'count': parsed.length}),
            ),
          ),
        );
      }
    }
  }

  Future<void> _showAddRemoteRuleSetDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final ui = ref.read(appStateProvider);
    final tagCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    RuleActionType action = RuleActionType.proxy;
    String format = 'binary';
    bool viaProxy = true;
    String? targetNodeId;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('Add Remote Rule Set')),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: tagCtrl,
                    decoration: InputDecoration(labelText: tr('Name')),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    decoration: InputDecoration(
                      labelText: tr('URL (.srs / .json)'),
                      hintText: 'https://.../rule.srs',
                    ),
                    onChanged: (v) {
                      if (v.trim().toLowerCase().endsWith('.json') &&
                          format != 'source') {
                        setLocal(() => format = 'source');
                      } else if (v.trim().toLowerCase().endsWith('.srs') &&
                          format != 'binary') {
                        setLocal(() => format = 'binary');
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<RuleActionType>(
                    initialValue: action,
                    decoration: InputDecoration(labelText: tr('Action')),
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
                      decoration: InputDecoration(labelText: tr('Target Node')),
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
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      tr('Download via Proxy'),
                      style: const TextStyle(fontSize: 14),
                    ),
                    value: viaProxy,
                    onChanged: (v) => setLocal(() => viaProxy = v),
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
              onPressed: action == RuleActionType.specificNode &&
                      targetNodeId == null
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(tr('Add')),
            ),
          ],
        ),
      ),
    );

    final url = urlCtrl.text.trim();
    if (ok == true &&
        (url.startsWith('http://') || url.startsWith('https://'))) {
      final rs = CustomRemoteRuleSet(
        id: generateId('rs'),
        tag: tagCtrl.text.trim().isNotEmpty
            ? tagCtrl.text.trim()
            : tr('Remote Rule'),
        url: url,
        action: action,
        format: format,
        downloadViaProxy: viaProxy,
        targetNodeId:
            action == RuleActionType.specificNode ? targetNodeId : null,
      );
      final routing = ref.read(appStateProvider).data.routing;
      await ref.read(appStateProvider.notifier).updateRouting(
            routing.copyWith(
              customRemoteRuleSets: [...routing.customRemoteRuleSets, rs],
            ),
          );
    }
  }
}

// =============================================================================
// Dedicated FlClash-style Sub-Screen: DNS, Sniff, QUIC & IPv6
// =============================================================================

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
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Save')),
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
      appBar: AppBar(title: Text(tr('DNS & Sniffing'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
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
                      label: Text('Real-IP'),
                    ),
                    ButtonSegment(
                      value: DnsMode.fakeIp,
                      label: Text('FakeIP'),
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
                title: tr('DNS Servers'),
                children: [
                  SettingsNavRow(
                    icon: Icons.public_rounded,
                    title: tr('Remote DNS'),
                    trailingValue: routing.remoteDnsServer,
                    onTap: () => _editString(
                      context,
                      title: tr('Remote DNS'),
                      initial: routing.remoteDnsServer,
                      hint: tr('1.1.1.1 or https://dns.google/dns-query'),
                      onSave: (v) => notifier.updateRouting(
                        routing.copyWith(remoteDnsServer: v),
                      ),
                    ),
                  ),
                  SettingsNavRow(
                    icon: Icons.home_outlined,
                    title: tr('Direct DNS'),
                    trailingValue: routing.directDnsServer,
                    onTap: () => _editString(
                      context,
                      title: tr('Direct DNS'),
                      initial: routing.directDnsServer,
                      hint: tr('223.5.5.5 or 119.29.29.29'),
                      onSave: (v) => notifier.updateRouting(
                        routing.copyWith(directDnsServer: v),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const StaticHostsSection(),
              const SizedBox(height: 18),
              SettingsSection(
                title: tr('Advanced'),
                children: [
                  SettingsSwitchRow(
                    icon: Icons.troubleshoot_rounded,
                    title: tr('Protocol Sniffing'),
                    value: routing.sniffEnabled,
                    onChanged: (v) => notifier.updateRouting(
                      routing.copyWith(sniffEnabled: v),
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.bolt_outlined,
                    title: tr('Block QUIC'),
                    value: routing.blockQuic,
                    onChanged: (v) => notifier.updateRouting(
                      routing.copyWith(blockQuic: v),
                    ),
                  ),
                  SettingsSwitchRow(
                    icon: Icons.looks_6_outlined,
                    title: tr('IPv6 Routing'),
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

// =============================================================================
// FlClash-unified collapsible group card matching [SettingsSection] exact metrics.
// =============================================================================

class _RuleCategoryGroupCard extends StatefulWidget {
  const _RuleCategoryGroupCard({
    required this.group,
    required this.policies,
    required this.nodesById,
    required this.initiallyExpanded,
    required this.onTogglePolicy,
    required this.onConfigurePolicy,
  });

  final RuleCategoryGroup group;
  final List<BuiltInRulePolicy> policies;
  final Map<String, dynamic> nodesById;
  final bool initiallyExpanded;
  final void Function(BuiltInRuleCategory cat, bool enabled) onTogglePolicy;
  final ValueChanged<BuiltInRulePolicy> onConfigurePolicy;

  @override
  State<_RuleCategoryGroupCard> createState() => _RuleCategoryGroupCardState();
}

class _RuleCategoryGroupCardState extends State<_RuleCategoryGroupCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final enabledCount = widget.policies.where((p) => p.enabled).length;

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: Icon(
                        ruleCategoryGroupIcon(widget.group),
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        widget.group.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    Text(
                      '$enabledCount/${widget.policies.length}',
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      duration: const Duration(milliseconds: 180),
                      turns: _expanded ? 0.5 : 0.0,
                      child: Icon(
                        Icons.expand_more_rounded,
                        size: 20,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(
              height: 0.6,
              thickness: 0.6,
              indent: 16,
              endIndent: 16,
              color: scheme.onSurface.withValues(alpha: 0.08),
            ),
            for (int i = 0; i < widget.policies.length; i++) ...[
              _BuiltInPolicyRow(
                policy: widget.policies[i],
                targetNodeName: widget.policies[i].targetNodeId != null
                    ? (widget.nodesById[widget.policies[i].targetNodeId]?.name
                        as String?)
                    : null,
                onToggle: (v) =>
                    widget.onTogglePolicy(widget.policies[i].category, v),
                onConfigureAction: () =>
                    widget.onConfigurePolicy(widget.policies[i]),
              ),
              if (i < widget.policies.length - 1)
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  indent: 56,
                  endIndent: 16,
                  color: scheme.onSurface.withValues(alpha: 0.08),
                ),
            ],
          ],
        ],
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

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(
          children: [
            ServiceBrandIcon.fromRule(
              type: rule.type,
              payload: rule.payload,
              target: rule.target,
              size: 26,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                rule.payload,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              constraints: const BoxConstraints(maxWidth: 112),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: targetColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                rule.target,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: targetColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomRuleRow extends StatelessWidget {
  const _CustomRuleRow({
    required this.rule,
    required this.targetNodeName,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onToggle,
    required this.onDelete,
  });

  final CustomRouteRule rule;
  final String? targetNodeName;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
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
              children: [
                Text(
                  rule.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  '${rule.matchType.displayName} · $actionText'
                  '${rule.remark.isNotEmpty ? ' · ${rule.remark}' : ''}',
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
    );
  }
}

class _RemoteRuleSetRow extends StatelessWidget {
  const _RemoteRuleSetRow({
    required this.ruleSet,
    required this.targetNodeName,
    required this.onToggle,
    required this.onDelete,
  });

  final CustomRemoteRuleSet ruleSet;
  final String? targetNodeName;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final actionText = ruleSet.action == RuleActionType.specificNode &&
            targetNodeName != null
        ? targetNodeName!
        : ruleSet.action.displayName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      child: Row(
        children: [
          Transform.scale(
            scale: 0.82,
            child: Switch(value: ruleSet.enabled, onChanged: onToggle),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${ruleSet.tag} · $actionText',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  ruleSet.url,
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
            tooltip: tr('Delete'),
            visualDensity: VisualDensity.compact,
            iconSize: 18,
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
              ServiceBrandIcon(category: policy.category, size: 28),
              const SizedBox(width: 12),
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
              const SizedBox(width: 8),
              Container(
                constraints: const BoxConstraints(maxWidth: 92),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badgeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: badgeColor,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Transform.scale(
                scale: 0.82,
                child: Switch(value: policy.enabled, onChanged: onToggle),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
