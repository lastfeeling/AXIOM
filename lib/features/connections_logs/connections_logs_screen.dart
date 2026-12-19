import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/parser/node_display_cleaner.dart';
import '../../core/storage/traffic_stats_tracker.dart';
import '../../core/utils/formatters.dart';
import '../../models/routing_config.dart';
import '../../models/telemetry.dart';
import '../../ui/adaptive_modal.dart';
import '../../ui/compact_search_field.dart';
import '../../ui/desktop_chrome.dart';
import '../../ui/icons/country_flag_icon.dart';
import '../../ui/icons/process_app_icon.dart';
import '../../ui/icons/service_brand_icons.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';
import '../settings/settings_subscreens.dart';

enum _ConnectionViewFilter {
  active,
  failed,
}

class ConnectionsLogsScreen extends ConsumerStatefulWidget {
  const ConnectionsLogsScreen({
    super.key,
    this.embedded = false,
    this.isActive = true,
  });

  final bool embedded;
  final bool isActive;

  @override
  ConsumerState<ConnectionsLogsScreen> createState() =>
      _ConnectionsLogsScreenState();
}

class _ConnectionsLogsScreenState extends ConsumerState<ConnectionsLogsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final AppStateNotifier _notifier;
  bool _watchingMonitor = false;
  String _connQuery = '';
  String _logQuery = '';
  String _logLevelFilter = 'all';
  _ConnectionViewFilter _connFilter = _ConnectionViewFilter.active;

  // Desktop hover freeze: holds active connection row positions steady under mouse pointer
  bool _desktopHoverFrozen = false;
  List<ActiveConnection>? _frozenConnections;

  // Usage statistics filter state
  TrafficStatsPeriod _usagePeriod = TrafficStatsPeriod.today;
  TrafficRankDimension _usageDimension = TrafficRankDimension.apps;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _notifier = ref.read(appStateProvider.notifier);
    if (widget.isActive) {
      _watchingMonitor = true;
      Future.microtask(_notifier.enterMonitorScreen);
    }
  }

  @override
  void didUpdateWidget(covariant ConnectionsLogsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      if (widget.isActive && !_watchingMonitor) {
        _watchingMonitor = true;
        Future.microtask(_notifier.enterMonitorScreen);
      } else if (!widget.isActive && _watchingMonitor) {
        _watchingMonitor = false;
        _notifier.exitMonitorScreen();
      }
    }
  }

  @override
  void dispose() {
    if (_watchingMonitor) {
      _watchingMonitor = false;
      _notifier.exitMonitorScreen();
    }
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final connCount =
        ref.watch(appStateProvider.select((s) => s.connections.length));
    final logCount = ref.watch(appStateProvider.select((s) => s.logs.length));
    final liquidGlass = ui.data.settings.liquidGlassEnabled;
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    final tabBody = TabBarView(
      controller: _tabController,
      children: [
        Consumer(
          builder: (context, ref, _) {
            final connections = ref.watch(
              appStateProvider.select((s) => s.connections),
            );
            final failedConnections = ref.watch(
              appStateProvider.select((s) => s.failedConnections),
            );
            return _buildConnectionsTab(
              context,
              ui,
              connections,
              failedConnections,
              _notifier,
              liquidGlass,
              isWide: isWide,
            );
          },
        ),
        Consumer(
          builder: (context, ref, _) {
            ref.watch(
              appStateProvider.select((s) => s.trafficStatsRevision),
            );
            return _buildUsageTab(
              context,
              _notifier,
              liquidGlass,
              isWide: isWide,
            );
          },
        ),
        Consumer(
          builder: (context, ref, _) {
            final logs = ref.watch(appStateProvider.select((s) => s.logs));
            return _buildLogsTab(context, logs, _notifier, isWide: isWide);
          },
        ),
      ],
    );

    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: isWide
          ? null
          : AppBar(
              title: Text(tr('Monitor')),
              actions: [
                if (ui.lastCompiledConfigJson != null)
                  IconButton(
                    tooltip: tr('Config Preview'),
                    icon: const Icon(Icons.code_rounded),
                    onPressed: () => _showCompiledConfigModal(
                      context,
                      ui.lastCompiledConfigJson!,
                    ),
                  ),
              ],
              bottom: TabBar(
                controller: _tabController,
                labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                labelStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
                unselectedLabelStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
                tabs: [
                  Tab(
                    text:
                        trArgs('Connections ({count})', {'count': connCount}),
                  ),
                  Tab(text: tr('Usage')),
                  Tab(text: trArgs('Logs ({count})', {'count': logCount})),
                ],
              ),
            ),
      body: isWide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AnimatedBuilder(
                  animation: _tabController,
                  builder: (context, _) => DesktopSheetTopBar(
                    title: tr('Monitor'),
                    leadingExtras: [
                      DesktopSegmentBar<int>(
                        selected: _tabController.index,
                        onChanged: (idx) => _tabController.animateTo(idx),
                        items: [
                          (
                            value: 0,
                            label: trArgs('Connections ({count})', {
                              'count': connCount,
                            }),
                            icon: null,
                          ),
                          (
                            value: 1,
                            label: tr('Usage'),
                            icon: null,
                          ),
                          (
                            value: 2,
                            label: trArgs('Logs ({count})', {
                              'count': logCount,
                            }),
                            icon: null,
                          ),
                        ],
                      ),
                    ],
                    trailing: [
                      if (ui.lastCompiledConfigJson != null)
                        DesktopActionButton(
                          label: tr('Config Preview'),
                          icon: Icons.code_rounded,
                          onTap: () => _showCompiledConfigModal(
                            context,
                            ui.lastCompiledConfigJson!,
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(child: tabBody),
              ],
            )
          : tabBody,
    );

    if (widget.embedded) return scaffold;
    return LiquidGlassBackdrop(
      enabled: liquidGlass,
      child: scaffold,
    );
  }

  Widget _buildConnectionsTab(
    BuildContext context,
    AppUiState ui,
    List<ActiveConnection> liveConnections,
    List<FailedConnectionRecord> failedConnections,
    AppStateNotifier notifier,
    bool liquidGlass, {
    required bool isWide,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final q = _connQuery.trim().toLowerCase();
    final connections = (isWide &&
            _desktopHoverFrozen &&
            _frozenConnections != null &&
            liveConnections.isNotEmpty)
        ? _frozenConnections!
        : liveConnections;

    final filteredActive = (q.isEmpty
            ? [...connections]
            : connections
                .where(
                  (c) =>
                      c.displayTarget.toLowerCase().contains(q) ||
                      c.processOrApp.toLowerCase().contains(q) ||
                      c.rule.toLowerCase().contains(q),
                )
                .toList())
      ..sort(
        (a, b) => (b.uploadBytes + b.downloadBytes)
            .compareTo(a.uploadBytes + a.downloadBytes),
      );

    final filteredFailed = q.isEmpty
        ? failedConnections
        : failedConnections
            .where(
              (f) =>
                  f.displayTarget.toLowerCase().contains(q) ||
                  f.outbound.toLowerCase().contains(q) ||
                  f.reasonCode.shortLabel.toLowerCase().contains(q) ||
                  f.rawDetail.toLowerCase().contains(q),
            )
            .toList();

    final hPad = isWide ? 24.0 : 16.0;
    final bPad = isWide ? 28.0 : 112.0;
    final showingFailed = _connFilter == _ConnectionViewFilter.failed;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 6),
          child: LiquidGlassCard(
            liquidGlass: liquidGlass,
            borderRadius: 20,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: RepaintBoundary(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final traffic = ref.watch(liveTrafficProvider);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '↑ ${formatSpeed(traffic.upBytesPerSec)}   ↓ ${formatSpeed(traffic.downBytesPerSec)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              trArgs('Total ↑ {up} · ↓ {down}', {
                                'up': formatBytes(traffic.totalUpBytes),
                                'down': formatBytes(traffic.totalDownBytes),
                              }),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                if (!showingFailed)
                  FilledButton.tonalIcon(
                    onPressed: liveConnections.isEmpty
                        ? null
                        : notifier.closeAllConnections,
                    icon: const Icon(Icons.close_fullscreen_rounded, size: 16),
                    label: Text(tr('Close All')),
                  )
                else
                  FilledButton.tonalIcon(
                    onPressed: failedConnections.isEmpty
                        ? null
                        : notifier.clearFailedConnections,
                    icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                    label: Text(tr('Clear')),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 2, hPad, 4),
          child: Row(
            children: [
              CompactFilterPill(
                label: trArgs('Active ({count})', {
                  'count': liveConnections.length,
                }),
                selected: !showingFailed,
                onTap: () => setState(
                  () => _connFilter = _ConnectionViewFilter.active,
                ),
              ),
              const SizedBox(width: 6),
              CompactFilterPill(
                label: trArgs('Failed ({count})', {
                  'count': failedConnections.length,
                }),
                selected: showingFailed,
                onTap: () => setState(
                  () => _connFilter = _ConnectionViewFilter.failed,
                ),
              ),
              if (isWide && _desktopHoverFrozen && !showingFailed) ...[
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.11),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    tr('Hold'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 4),
          child: CompactSearchField(
            hintText: tr('Search connections'),
            value: _connQuery,
            onChanged: (v) => setState(() => _connQuery = v),
            onClear: () => setState(() => _connQuery = ''),
          ),
        ),
        Expanded(
          child: showingFailed
              ? _buildFailedConnectionsList(
                  context: context,
                  items: filteredFailed,
                  notifier: notifier,
                  liquidGlass: liquidGlass,
                  hPad: hPad,
                  bPad: bPad,
                  isWide: isWide,
                )
              : MouseRegion(
                  onEnter: isWide
                      ? (_) {
                          setState(() {
                            _desktopHoverFrozen = true;
                            _frozenConnections = List<ActiveConnection>.of(
                              liveConnections,
                            );
                          });
                        }
                      : null,
                  onExit: isWide
                      ? (_) {
                          setState(() {
                            _desktopHoverFrozen = false;
                            _frozenConnections = null;
                          });
                        }
                      : null,
                  child: filteredActive.isEmpty
                      ? Center(
                          child: Padding(
                            padding:
                                EdgeInsets.only(bottom: isWide ? 36 : 100),
                            child: Text(
                              tr('No active connections'),
                              style: TextStyle(
                                fontSize: 13.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: EdgeInsets.fromLTRB(hPad, 8, hPad, bPad),
                          itemCount: filteredActive.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, idx) {
                            final conn = filteredActive[idx];
                            return LiquidGlassCard(
                              liquidGlass: liquidGlass,
                              borderRadius: 20,
                              onTap: () => _showConnectionRuleSheet(
                                context,
                                host: conn.host,
                                destinationIp: conn.destinationIp,
                                processOrApp: conn.processOrApp,
                                routeLabel: conn.chains.isNotEmpty
                                    ? conn.chains.reversed.join(' → ')
                                    : conn.rule,
                                activeConnectionId: conn.id,
                                notifier: notifier,
                              ),
                              child: ListTile(
                                contentPadding: const EdgeInsets.fromLTRB(
                                  14,
                                  4,
                                  8,
                                  4,
                                ),
                                leading: ProcessAppIcon(
                                  processOrApp: conn.processOrApp,
                                  fallbackHost: conn.host,
                                  size: 32,
                                ),
                                title: Text(
                                  conn.displayTarget,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ),
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 3),
                                    Text(
                                      '${conn.network} · ${conn.rule}'
                                      '${conn.chains.isNotEmpty ? ' · ${conn.chains.reversed.join(' → ')}' : ''}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    const SizedBox(height: 2),
                                    ValueListenableBuilder<int>(
                                      valueListenable:
                                          ProcessIconCache.labelRevisionListenable,
                                      builder: (context, _, _) {
                                        final procLabel =
                                            ProcessIconCache.displayName(
                                          conn.processOrApp,
                                        );
                                        return Text(
                                          '${procLabel.isNotEmpty ? '$procLabel · ' : ''}'
                                          '↑${formatBytes(conn.uploadBytes)}  ↓${formatBytes(conn.downloadBytes)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        );
                                      },
                                    ),
                                  ],
                                ),
                                trailing: IconButton(
                                  tooltip: tr('Close Connection'),
                                  icon: Icon(
                                    Icons.cancel_outlined,
                                    color: scheme.error,
                                  ),
                                  onPressed: () =>
                                      notifier.closeConnection(conn.id),
                                ),
                              ),
                            );
                          },
                        ),
                ),
        ),
      ],
    );
  }

  Widget _buildFailedConnectionsList({
    required BuildContext context,
    required List<FailedConnectionRecord> items,
    required AppStateNotifier notifier,
    required bool liquidGlass,
    required double hPad,
    required double bPad,
    required bool isWide,
  }) {
    final scheme = Theme.of(context).colorScheme;
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.only(bottom: isWide ? 36 : 100),
          child: Text(
            tr('No failed connections'),
            style: TextStyle(
              fontSize: 13.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return ListView.separated(
      padding: EdgeInsets.fromLTRB(hPad, 8, hPad, bPad),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final item = items[items.length - 1 - idx];
        final isReject = item.reasonCode == FailedReasonCode.rejected;
        final badgeColor =
            isReject ? const Color(0xFFF59E0B) : scheme.error;
        final ts = '${item.timestamp.hour.toString().padLeft(2, '0')}:'
            '${item.timestamp.minute.toString().padLeft(2, '0')}:'
            '${item.timestamp.second.toString().padLeft(2, '0')}';

        return LiquidGlassCard(
          liquidGlass: liquidGlass,
          borderRadius: 20,
          onTap: () => _showConnectionRuleSheet(
            context,
            host: item.host,
            destinationIp: item.destinationIp,
            processOrApp: '',
            routeLabel: item.outbound.isNotEmpty
                ? '${item.outbound} · ${item.reasonCode.shortLabel}'
                : item.reasonCode.shortLabel,
            activeConnectionId: null,
            notifier: notifier,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: ServiceBrandIcon.fromRule(
                    type: 'DOMAIN-SUFFIX',
                    payload: item.host.isNotEmpty
                        ? item.host
                        : item.destinationIp,
                    target: '',
                    size: 30,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.displayTarget,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: badgeColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              item.repeatCount > 1
                                  ? '${item.reasonCode.shortLabel} ×${item.repeatCount}'
                                  : item.reasonCode.shortLabel,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: badgeColor,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$ts · ${item.network}'
                        '${item.outbound.isNotEmpty ? ' · ${item.outbound}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.rawDetail,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildUsageTab(
    BuildContext context,
    AppStateNotifier notifier,
    bool liquidGlass, {
    required bool isWide,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final report = notifier.getTrafficUsageReport(_usagePeriod);
    final entries = report.entriesFor(_usageDimension);
    final hPad = isWide ? 24.0 : 16.0;
    final bPad = isWide ? 28.0 : 112.0;
    final proxyPct = report.totalBytes > 0
        ? (report.proxyRatio * 100).round()
        : 0;
    final directPct = report.totalBytes > 0 ? (100 - proxyPct) : 0;

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(hPad, 10, hPad, bPad),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // 1. Period Switcher + Proxy Share Ring Summary Card
              Container(
                decoration: BoxDecoration(
                  color: MifanSurfaceLevel.card.colorOf(scheme),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: scheme.onSurface.withValues(alpha: 0.06),
                    width: 0.7,
                  ),
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<TrafficStatsPeriod>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: TrafficStatsPeriod.today,
                          label: Text(tr('Today')),
                        ),
                        ButtonSegment(
                          value: TrafficStatsPeriod.week,
                          label: Text(tr('7 Days')),
                        ),
                        ButtonSegment(
                          value: TrafficStatsPeriod.month,
                          label: Text(tr('30 Days')),
                        ),
                      ],
                      selected: {_usagePeriod},
                      onSelectionChanged: (s) =>
                          setState(() => _usagePeriod = s.first),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        SizedBox(
                          width: 58,
                          height: 58,
                          child: CustomPaint(
                            painter: _ProxyShareRingPainter(
                              proxyRatio: report.proxyRatio,
                              hasTraffic: report.totalBytes > 0,
                              proxyColor: scheme.primary,
                              directColor: const Color(0xFF10B981),
                              trackColor:
                                  MifanSurfaceLevel.inset.colorOf(scheme),
                            ),
                            child: Center(
                              child: Text(
                                '$proxyPct%',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: report.totalBytes > 0
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                formatBytes(report.totalBytes),
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                  fontFeatures: [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '↑ ${formatBytes(report.totalUpBytes)}  ·  ↓ ${formatBytes(report.totalDownBytes)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 10,
                                runSpacing: 4,
                                children: [
                                  _ShareLegendItem(
                                    color: scheme.primary,
                                    label:
                                        '${tr('Proxy')} $proxyPct% (${formatBytes(report.proxyTotalBytes)})',
                                  ),
                                  _ShareLegendItem(
                                    color: const Color(0xFF10B981),
                                    label:
                                        '${tr('Direct')} $directPct% (${formatBytes(report.directTotalBytes)})',
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // 2. Dimension Filter Pills + Clear Button
              Row(
                children: [
                  CompactFilterPill(
                    label: tr('Apps'),
                    selected: _usageDimension == TrafficRankDimension.apps,
                    onTap: () => setState(
                      () => _usageDimension = TrafficRankDimension.apps,
                    ),
                  ),
                  const SizedBox(width: 6),
                  CompactFilterPill(
                    label: tr('Domains'),
                    selected: _usageDimension == TrafficRankDimension.domains,
                    onTap: () => setState(
                      () => _usageDimension = TrafficRankDimension.domains,
                    ),
                  ),
                  const SizedBox(width: 6),
                  CompactFilterPill(
                    label: tr('Nodes'),
                    selected: _usageDimension == TrafficRankDimension.nodes,
                    onTap: () => setState(
                      () => _usageDimension = TrafficRankDimension.nodes,
                    ),
                  ),
                  const Spacer(),
                  if (report.totalBytes > 0)
                    IconButton(
                      tooltip: tr('Clear'),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 19,
                        color: scheme.onSurfaceVariant,
                      ),
                      onPressed: () => _confirmClearUsage(context, notifier),
                    ),
                ],
              ),

              const SizedBox(height: 8),

              // 3. Ranked Entries List Card
              Container(
                decoration: BoxDecoration(
                  color: MifanSurfaceLevel.card.colorOf(scheme),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: scheme.onSurface.withValues(alpha: 0.06),
                    width: 0.7,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: entries.isEmpty
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 52),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              Icon(
                                Icons.bar_chart_rounded,
                                size: 20,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 14),
                              Text(
                                tr('No traffic data'),
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (int i = 0; i < entries.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: 0.6,
                                thickness: 0.6,
                                indent: 56,
                                endIndent: 16,
                                color:
                                    scheme.onSurface.withValues(alpha: 0.08),
                              ),
                            _UsageRankRow(
                              entry: entries[i],
                              dimension: _usageDimension,
                              maxEntryBytes: entries.first.totalBytes,
                            ),
                          ],
                        ],
                      ),
              ),
            ]),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmClearUsage(
    BuildContext context,
    AppStateNotifier notifier,
  ) async {
    await showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 360,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('Clear Usage Data'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(tr('Cancel')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () async {
                      await notifier.clearTrafficUsageStats();
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                    child: Text(tr('Clear')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _extractRootDomain(String host) {
    return TrafficStatsTracker.normalizeRootDomain(host, '');
  }

  static String _extractProcessBasename(String rawProcess) {
    return ProcessIconCache.displayBasename(rawProcess);
  }

  Future<void> _showConnectionRuleSheet(
    BuildContext context, {
    required String host,
    required String destinationIp,
    required String processOrApp,
    required String routeLabel,
    required String? activeConnectionId,
    required AppStateNotifier notifier,
  }) async {
    final candidates = <({String label, RuleMatchType type, String value})>[];
    final cleanHost = host.trim().toLowerCase();
    if (cleanHost.isNotEmpty) {
      final root = _extractRootDomain(cleanHost);
      candidates.add((
        label: tr('Domain Suffix'),
        type: RuleMatchType.domainSuffix,
        value: root,
      ));
      if (root != cleanHost) {
        candidates.add((
          label: tr('Full Domain'),
          type: RuleMatchType.domainFull,
          value: cleanHost,
        ));
      }
    } else if (destinationIp.trim().isNotEmpty) {
      final ip = destinationIp.trim();
      final cidr = ip.contains(':') ? '$ip/128' : '$ip/32';
      candidates.add((
        label: tr('Destination IP'),
        type: RuleMatchType.ipCidr,
        value: cidr,
      ));
    }

    final procRaw = processOrApp.trim();
    if (procRaw.isNotEmpty) {
      final base = _extractProcessBasename(procRaw);
      if (base.isNotEmpty) {
        final isAndroidPkg = Platform.isAndroid ||
            (base.contains('.') && !base.toLowerCase().endsWith('.exe'));
        candidates.add((
          label: isAndroidPkg ? tr('Package Name') : tr('Process Name'),
          type: isAndroidPkg
              ? RuleMatchType.packageName
              : RuleMatchType.processName,
          value: base,
        ));
      }
    }

    if (candidates.isEmpty) return;

    int selectedIdx = 0;
    await showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 420,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final scheme = Theme.of(ctx).colorScheme;
          final current = candidates[selectedIdx];

          Future<void> applyAction(RuleActionType action) async {
            await notifier.upsertQuickCustomRule(
              matchType: current.type,
              value: current.value,
              action: action,
            );
            if (activeConnectionId != null) {
              await notifier.closeConnection(activeConnectionId);
            }
            if (ctx.mounted) Navigator.pop(ctx);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    trArgs('Rule added: {value} → {action}', {
                      'value': current.value,
                      'action': action.displayName,
                    }),
                  ),
                ),
              );
            }
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 6, bottom: 4),
                    child: Text(
                      current.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (routeLabel.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 6, bottom: 10),
                      child: Text(
                        routeLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (candidates.length > 1) ...[
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<int>(
                        showSelectedIcon: false,
                        segments: [
                          for (int i = 0; i < candidates.length; i++)
                            ButtonSegment(
                              value: i,
                              label: Text(candidates[i].label),
                            ),
                        ],
                        selected: {selectedIdx},
                        onSelectionChanged: (s) =>
                            setLocal(() => selectedIdx = s.first),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  SettingsSection(
                    children: [
                      SettingsNavRow(
                        icon: Icons.public_rounded,
                        title: tr('Route via Proxy'),
                        showChevron: false,
                        onTap: () => applyAction(RuleActionType.proxy),
                      ),
                      SettingsNavRow(
                        icon: Icons.bolt_rounded,
                        title: tr('Route Direct'),
                        showChevron: false,
                        onTap: () => applyAction(RuleActionType.direct),
                      ),
                      SettingsNavRow(
                        icon: Icons.block_rounded,
                        title: tr('Block Traffic'),
                        destructive: true,
                        showChevron: false,
                        onTap: () => applyAction(RuleActionType.reject),
                      ),
                      if (activeConnectionId != null)
                        SettingsNavRow(
                          icon: Icons.cancel_outlined,
                          title: tr('Close Connection'),
                          showChevron: false,
                          onTap: () {
                            notifier.closeConnection(activeConnectionId);
                            Navigator.pop(ctx);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLogsTab(
    BuildContext context,
    List<CoreLogEntry> logs,
    AppStateNotifier notifier, {
    required bool isWide,
  }) {
    final lq = _logQuery.trim().toLowerCase();
    final filtered = logs.where((l) {
      if (_logLevelFilter != 'all' &&
          !l.level.toLowerCase().contains(_logLevelFilter)) {
        return false;
      }
      if (lq.isEmpty) return true;
      return l.message.toLowerCase().contains(lq) ||
          l.level.toLowerCase().contains(lq);
    }).toList();
    final hPad = isWide ? 24.0 : 16.0;
    final bPad = isWide ? 28.0 : 112.0;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 4),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final item in [
                        ('all', tr('All')),
                        ('info', tr('Info')),
                        ('warn', tr('Warn')),
                        ('error', tr('Error')),
                      ]) ...[
                        CompactFilterPill(
                          label: item.$2,
                          selected: _logLevelFilter == item.$1,
                          onTap: () =>
                              setState(() => _logLevelFilter = item.$1),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: tr('Copy'),
                icon: const Icon(Icons.copy_all_rounded),
                onPressed: filtered.isEmpty
                    ? null
                    : () {
                        final txt = filtered
                            .map((e) =>
                                '[${e.timestamp.toIso8601String()}] [${e.level}] ${e.message}')
                            .join('\n');
                        Clipboard.setData(ClipboardData(text: txt));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(tr('Logs copied to clipboard')),
                          ),
                        );
                      },
              ),
              IconButton(
                tooltip: tr('Clear'),
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: notifier.clearLogs,
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 4),
          child: CompactSearchField(
            hintText: tr('Search logs'),
            value: _logQuery,
            onChanged: (v) => setState(() => _logQuery = v),
            onClear: () => setState(() => _logQuery = ''),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: isWide ? 36 : 100),
                    child: Text(
                      tr('No logs yet'),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : SelectionArea(
                  child: ListView.builder(
                    padding: EdgeInsets.fromLTRB(hPad, 4, hPad, bPad),
                    itemCount: filtered.length,
                    itemBuilder: (context, idx) {
                      final entry = filtered[filtered.length - 1 - idx];
                      final lv = entry.level.toLowerCase();
                      final lvColor = lv.contains('err')
                          ? Theme.of(context).colorScheme.error
                          : (lv.contains('warn')
                              ? const Color(0xFFF59E0B)
                              : Theme.of(context).colorScheme.primary);
                      final ts =
                          '${entry.timestamp.hour.toString().padLeft(2, '0')}:'
                          '${entry.timestamp.minute.toString().padLeft(2, '0')}:'
                          '${entry.timestamp.second.toString().padLeft(2, '0')}';

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text.rich(
                          TextSpan(
                            style: TextStyle(
                              fontFamily: Platform.isWindows
                                  ? 'Cascadia Mono'
                                  : 'monospace',
                              fontFamilyFallback: Platform.isWindows
                                  ? const ['Consolas', 'Microsoft YaHei UI']
                                  : null,
                              fontSize: 12,
                            ),
                            children: [
                              TextSpan(
                                text: '[$ts] ',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.outline,
                                ),
                              ),
                              TextSpan(
                                text: '[${entry.level.toUpperCase()}] ',
                                style: TextStyle(
                                  color: lvColor,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              TextSpan(text: entry.message),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  void _showCompiledConfigModal(BuildContext context, String rawJsonText) {
    String displayJson = rawJsonText;
    try {
      final decoded = jsonDecode(rawJsonText);
      displayJson = const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {}

    final isWide = MediaQuery.sizeOf(context).width >= 720;
    showAdaptiveModal<void>(
      context: context,
      desktopMaxWidth: 720,
      desktopMaxHeightFactor: 0.86,
      builder: (ctx) {
        Widget buildContent(ScrollController? scrollController) => Column(
              children: [
                ListTile(
                  title: Text(
                    tr('Config Preview'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: tr('Copy'),
                        icon: const Icon(Icons.copy_rounded),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: displayJson));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr('Config copied to clipboard')),
                            ),
                          );
                        },
                      ),
                      if (isWide)
                        IconButton(
                          tooltip: tr('Close'),
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scrollController,
                    padding: const EdgeInsets.all(14),
                    child: SelectableText(
                      displayJson,
                      style: TextStyle(
                        fontFamily: Platform.isWindows
                            ? 'Cascadia Mono'
                            : 'monospace',
                        fontFamilyFallback: Platform.isWindows
                            ? const ['Consolas', 'Microsoft YaHei UI']
                            : null,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ),
              ],
            );

        if (isWide) return SizedBox(height: 580, child: buildContent(null));
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.8,
          builder: (_, scrollController) => buildContent(scrollController),
        );
      },
    );
  }
}

class _ShareLegendItem extends StatelessWidget {
  const _ShareLegendItem({
    required this.color,
    required this.label,
  });

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _ProxyShareRingPainter extends CustomPainter {
  const _ProxyShareRingPainter({
    required this.proxyRatio,
    required this.hasTraffic,
    required this.proxyColor,
    required this.directColor,
    required this.trackColor,
  });

  final double proxyRatio;
  final bool hasTraffic;
  final Color proxyColor;
  final Color directColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 6.0;
    final rect = Offset.zero & size;
    final insetRect = rect.deflate(stroke / 2);

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = trackColor;
    canvas.drawOval(insetRect, trackPaint);

    if (!hasTraffic) return;

    final clamped = proxyRatio.clamp(0.0, 1.0);
    const startAngle = -math.pi / 2;

    if (clamped < 1.0) {
      final directPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = directColor;
      canvas.drawArc(
        insetRect,
        startAngle + (2 * math.pi * clamped),
        2 * math.pi * (1.0 - clamped),
        false,
        directPaint,
      );
    }

    if (clamped > 0.0) {
      final proxyPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = proxyColor;
      canvas.drawArc(
        insetRect,
        startAngle,
        2 * math.pi * clamped,
        false,
        proxyPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ProxyShareRingPainter oldDelegate) {
    return oldDelegate.proxyRatio != proxyRatio ||
        oldDelegate.hasTraffic != hasTraffic ||
        oldDelegate.proxyColor != proxyColor;
  }
}

class _UsageRankRow extends StatelessWidget {
  const _UsageRankRow({
    required this.entry,
    required this.dimension,
    required this.maxEntryBytes,
  });

  final RankedTrafficEntry entry;
  final TrafficRankDimension dimension;
  final int maxEntryBytes;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDirectNode =
        dimension == TrafficRankDimension.nodes && entry.key == 'DIRECT';
    final barColor = isDirectNode ? const Color(0xFF10B981) : scheme.primary;
    final barRatio = maxEntryBytes > 0
        ? (entry.totalBytes / maxEntryBytes).clamp(0.03, 1.0)
        : 0.0;
    final pct = (entry.shareRatio * 100).round();

    final String displayTitle = switch (dimension) {
      TrafficRankDimension.apps => ProcessIconCache.displayBasename(entry.key),
      TrafficRankDimension.domains => entry.key,
      TrafficRankDimension.nodes =>
        isDirectNode ? tr('Direct') : entry.key,
    };

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 54),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            _buildLeading(scheme, isDirectNode),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: dimension == TrafficRankDimension.apps
                            ? ValueListenableBuilder<int>(
                                valueListenable:
                                    ProcessIconCache.labelRevisionListenable,
                                builder: (context, _, _) => Text(
                                  ProcessIconCache.displayName(entry.key),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              )
                            : Text(
                                displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatBytes(entry.totalBytes),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: SizedBox(
                            height: 4,
                            child: Stack(
                              children: [
                                Container(
                                  color: MifanSurfaceLevel.inset
                                      .colorOf(scheme),
                                ),
                                FractionallySizedBox(
                                  widthFactor: barRatio,
                                  child: Container(color: barColor),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '$pct%',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLeading(ColorScheme scheme, bool isDirectNode) {
    switch (dimension) {
      case TrafficRankDimension.apps:
        return ProcessAppIcon(
          processOrApp: entry.key,
          size: 28,
        );
      case TrafficRankDimension.domains:
        return ServiceBrandIcon.fromRule(
          type: 'DOMAIN-SUFFIX',
          payload: entry.key,
          target: '',
          size: 28,
        );
      case TrafficRankDimension.nodes:
        if (isDirectNode) {
          return Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.near_me_rounded,
              size: 16,
              color: Color(0xFF10B981),
            ),
          );
        }
        final cc = NodeDisplayCleaner.inferCountryCode(entry.key);
        if (cc.isNotEmpty) {
          return Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: MifanSurfaceLevel.block.colorOf(scheme),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: CountryFlagIcon(
              countryCode: cc,
              width: 18,
              height: 13.5,
              borderRadius: 2.5,
            ),
          );
        }
        return Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: MifanSurfaceLevel.block.colorOf(scheme),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.dns_rounded,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
        );
    }
  }
}
