import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../core/adapter/proxy_core_adapter.dart';
import '../core/adapter/singbox_adapter.dart';
import '../core/adapter/windows_desktop_bridge.dart';
import '../core/clash_api/chain_diagnostics.dart';
import '../core/clash_api/clash_api_client.dart';
import '../core/clash_api/exit_ip_prober.dart';
import '../core/clash_api/failed_connection_parser.dart';
import '../core/clash_api/service_unlock_prober.dart';
import '../core/clash_api/smart_auto_stop.dart';
import '../core/clash_api/smart_node_switcher.dart';
import '../core/clash_api/speed_tester.dart';
import '../core/compiler/full_clash_compiler.dart';
import '../core/compiler/rule_match_simulator.dart';
import '../core/compiler/singbox_config_compiler.dart';
import '../core/constants/app_version.dart';
import '../core/ffi/axiom_core_ffi.dart';
import '../core/l10n/app_i18n.dart';
import '../core/mcp/axiom_mcp_server.dart';
import '../core/parser/deep_link_parser.dart';
import '../core/parser/node_display_cleaner.dart';
import '../core/parser/node_rename_engine.dart';
import '../core/parser/profile_structure_parser.dart';
import '../core/parser/subscription_parser.dart';
import '../core/storage/app_repository.dart';
import '../core/storage/ruleset_manager.dart';
import '../core/storage/traffic_stats_tracker.dart';
import '../core/storage/webdav_sync_service.dart';
import '../core/update/app_update_service.dart';
import '../core/utils/formatters.dart';
import '../models/app_settings.dart';
import '../models/proxy_node.dart';
import '../models/proxy_protocol.dart';
import '../models/routing_config.dart';
import '../models/subscription_group.dart';
import '../models/telemetry.dart';

/// Immutable, isolate-sendable input snapshot for background `sing-box` compilation
/// and JSON serialization (runs off the UI isolate via `Isolate.run`).
class BackgroundCompileJob {
  const BackgroundCompileJob({
    required this.group,
    required this.isFullProfileJob,
    required this.activeNode,
    required this.allNodes,
    required this.groupNodes,
    required this.routing,
    required this.settings,
    required this.rulesetPaths,
    required this.clashSecret,
    required this.includeTun,
    required this.isAndroid,
    required this.useAutoFastest,
    required this.probePort,
  });

  final SubscriptionGroup group;
  final bool isFullProfileJob;
  final ProxyNode? activeNode;
  final List<ProxyNode> allNodes;
  final List<ProxyNode> groupNodes;
  final RoutingAndDnsConfig routing;
  final AppSettings settings;
  final RulesetPaths rulesetPaths;
  final String clashSecret;
  final bool includeTun;
  final bool isAndroid;
  final bool useAutoFastest;
  final int probePort;
}

/// Pure serialized output returned from [executeBackgroundCompileJob].
class CompiledConfigPayload {
  const CompiledConfigPayload({
    required this.configJson,
    required this.clashApiPort,
    required this.clashSecret,
    required this.mixedPort,
    required this.probePort,
  });

  final String configJson;
  final int clashApiPort;
  final String clashSecret;
  final int mixedPort;
  final int probePort;
}

/// Pure top-level compiler + JSON encoder suitable for `Isolate.run(...)`.
CompiledConfigPayload executeBackgroundCompileJob(BackgroundCompileJob job) {
  late final CompiledSingBoxConfig compiled;
  if (job.isFullProfileJob) {
    final extraChainedNodes = job.allNodes
        .where((n) => n.groupId == job.group.id && n.isChained)
        .toList();
    final allNodesById = {for (final n in job.allNodes) n.id: n};
    if (job.group.rawFormat == RawProfileFormat.clashYaml) {
      compiled = FullClashProfileCompiler.compile(
        yamlText: job.group.rawContent!,
        routing: job.routing,
        settings: job.settings,
        rulesetPaths: job.rulesetPaths,
        clashSecret: job.clashSecret,
        includeTun: job.includeTun,
        isAndroid: job.isAndroid,
        selectedGroupOverrides: job.group.selectedGroupOverrides,
        extraChainedNodes: extraChainedNodes,
        allNodesById: allNodesById,
        probePort: job.probePort,
      );
    } else {
      compiled = SingBoxConfigCompiler.compileRawSingBoxProfile(
        rawJson: job.group.rawContent!,
        routing: job.routing,
        settings: job.settings,
        clashSecret: job.clashSecret,
        includeTun: job.includeTun,
        isAndroid: job.isAndroid,
        selectedGroupOverrides: job.group.selectedGroupOverrides,
        extraChainedNodes: extraChainedNodes,
        allNodesById: allNodesById,
        probePort: job.probePort,
      );
    }
  } else {
    compiled = SingBoxConfigCompiler.compileNodeMode(
      activeNode: job.activeNode!,
      allNodes: job.allNodes,
      groupNodes: job.groupNodes,
      routing: job.routing,
      settings: job.settings,
      rulesetPaths: job.rulesetPaths,
      clashSecret: job.clashSecret,
      includeTun: job.includeTun,
      isAndroid: job.isAndroid,
      useAutoFastest: job.useAutoFastest,
      probePort: job.probePort,
    );
  }

  return CompiledConfigPayload(
    configJson: jsonEncode(compiled.configMap),
    clashApiPort: compiled.clashApiPort,
    clashSecret: compiled.clashSecret,
    mixedPort: compiled.mixedPort,
    probePort: compiled.probePort,
  );
}

class BatchUpdateProgress {
  const BatchUpdateProgress({
    required this.total,
    required this.completed,
    required this.succeeded,
    required this.failed,
  });

  final int total;
  final int completed;
  final int succeeded;
  final int failed;

  @override
  bool operator ==(Object other) =>
      other is BatchUpdateProgress &&
      other.total == total &&
      other.completed == completed &&
      other.succeeded == succeeded &&
      other.failed == failed;

  @override
  int get hashCode => Object.hash(total, completed, succeeded, failed);
}

class AppUiState {
  const AppUiState({
    required this.data,
    this.initialized = false,
    this.connectionState = VpnConnectionState.disconnected,
    this.traffic = const TrafficSnapshot(),
    this.logs = const [],
    this.connections = const [],
    this.failedConnections = const [],
    this.trafficStatsRevision = 0,
    this.proxyGroups = const [],
    this.isTestingLatency = false,
    this.testingNodeIds = const {},
    this.isUpdatingSubscription = false,
    this.batchUpdateProgress,
    this.refreshErrorsByGroupId = const {},
    this.rulesetStatus,
    this.rulesetUpdateProgress,
    this.lastError,
    this.lastNotice,
    this.lastCompiledConfigJson,
    this.androidLibboxAvailable = false,
    this.windowsIsAdmin = false,
    this.windowsAutoStart = false,
    this.windowsHotkeyConflict = false,
    this.exitIp,
    this.isProbingExitIp = false,
    this.exitIpError,
    this.unlockResults = const {},
    this.isProbingUnlocks = false,
    this.availableUpdate,
    this.isCheckingUpdate = false,
    this.updatePromptSeq = 0,
    this.isSyncingWebDav = false,
    this.windowsTunServiceInstalled = false,
    this.windowsTunServiceRunning = false,
    this.tailscaleAuthUrl,
    this.tailscaleConnected = false,
  });

  final AppDataSnapshot data;
  final bool initialized;
  final VpnConnectionState connectionState;
  final TrafficSnapshot traffic;
  final List<CoreLogEntry> logs;
  final List<ActiveConnection> connections;
  final List<FailedConnectionRecord> failedConnections;
  final int trafficStatsRevision;
  final List<ProxyGroupStatus> proxyGroups;
  final bool isTestingLatency;
  final Set<String> testingNodeIds;
  final bool isUpdatingSubscription;
  final BatchUpdateProgress? batchUpdateProgress;
  final Map<String, String> refreshErrorsByGroupId;
  final RulesetStatusInfo? rulesetStatus;
  final RulesetUpdateProgress? rulesetUpdateProgress;
  final String? lastError;
  final String? lastNotice;
  final String? lastCompiledConfigJson;
  final bool androidLibboxAvailable;
  final bool windowsIsAdmin;
  final bool windowsAutoStart;
  final bool windowsHotkeyConflict;
  final ExitIpInfo? exitIp;
  final bool isProbingExitIp;
  final String? exitIpError;
  final Map<UnlockServiceId, ServiceUnlockResult> unlockResults;
  final bool isProbingUnlocks;
  final AppUpdateInfo? availableUpdate;
  final bool isCheckingUpdate;
  final int updatePromptSeq;
  final bool isSyncingWebDav;
  final bool windowsTunServiceInstalled;
  final bool windowsTunServiceRunning;
  final String? tailscaleAuthUrl;
  final bool tailscaleConnected;

  static final Expando<Map<String, List<ProxyNode>>> _groupNodesMemo =
      Expando<Map<String, List<ProxyNode>>>('groupNodesMemo');
  static final Expando<(AppLanguage, String)> _displayNameMemo =
      Expando<(AppLanguage, String)>('displayNameMemo');

  /// All groups ordered with pinned subscriptions first, preserving user order inside each tier.
  List<SubscriptionGroup> get sortedGroups {
    final pinned = <SubscriptionGroup>[];
    final rest = <SubscriptionGroup>[];
    for (final g in data.groups) {
      if (g.isPinned) {
        pinned.add(g);
      } else {
        rest.add(g);
      }
    }
    return [...pinned, ...rest];
  }

  /// Hides the empty placeholder `'default'` group whenever any other subscription/group exists.
  List<SubscriptionGroup> get visibleGroups {
    final all = sortedGroups;
    if (all.length <= 1) return all;
    final defaultHasNodes = data.nodes.any((n) => n.groupId == 'default');
    if (defaultHasNodes) return all;
    final filtered = all.where((g) => g.id != 'default').toList();
    return filtered.isNotEmpty ? filtered : all;
  }

  SubscriptionGroup get activeGroup {
    final groups = visibleGroups;
    final selectedId = data.settings.selectedGroupId;
    for (final g in groups) {
      if (g.id == selectedId) return g;
    }
    // Prefer the first visible group that actually has nodes (avoids landing on empty default).
    for (final g in groups) {
      if (nodesForGroup(g.id).isNotEmpty || g.isFullProfile) {
        return g;
      }
    }
    return groups.first;
  }

  static int _latencySortScore(ProxyNode n) {
    final real = n.latencyMs;
    if (real != null) {
      if (real > 0) return real;
      return 900000; // real URLTest timeout/failure goes to bottom
    }
    final tcp = n.tcpPingMs;
    if (tcp != null) {
      if (tcp > 0) return 200000 + tcp;
      return 850000;
    }
    return 500000; // untested sits between valid & failed
  }

  /// Counts active (non-filtered) nodes belonging to a specific [sourceId] inside [groupId].
  int activeNodeCountForSource(String groupId, String sourceId) {
    var count = 0;
    for (final n in data.nodes) {
      if (n.groupId == groupId && n.sourceId == sourceId && !n.hiddenByFilter) {
        count++;
      }
    }
    return count;
  }

  /// Returns all candidate nodes in [groupId] belonging to enabled sources (including
  /// `hiddenByFilter == true` items) so `NodeNamingScreen` can render accurate live previews.
  List<ProxyNode> allPreviewNodesForGroup(String groupId) {
    final group = data.groups.where((g) => g.id == groupId).firstOrNull;
    final disabledSourceIds = group != null && group.isAggregated
        ? {
            for (final s in group.sources)
              if (!s.enabled) s.id,
          }
        : const <String>{};
    return data.nodes
        .where(
          (n) =>
              n.groupId == groupId &&
              (n.sourceId == null || !disabledSourceIds.contains(n.sourceId)),
        )
        .toList();
  }

  List<ProxyNode> nodesForGroup(String groupId) {
    final perSnapshotCache =
        _groupNodesMemo[data] ??= <String, List<ProxyNode>>{};
    final cached = perSnapshotCache[groupId];
    if (cached != null) return cached;

    final group = data.groups.where((g) => g.id == groupId).firstOrNull;
    final disabledSourceIds = group != null && group.isAggregated
        ? {
            for (final s in group.sources)
              if (!s.enabled) s.id,
          }
        : const <String>{};

    final candidates = data.nodes
        .where(
          (n) =>
              n.groupId == groupId &&
              !n.hiddenByFilter &&
              (n.sourceId == null || !disabledSourceIds.contains(n.sourceId)),
        )
        .toList();
    final nonNotice = candidates
        .where((n) => !NodeDisplayCleaner.isInfoNoticeNode(n))
        .toList();
    final rawList = nonNotice.isNotEmpty ? nonNotice : candidates;
    if (rawList.length <= 1) {
      final immutable = List<ProxyNode>.unmodifiable(rawList);
      perSnapshotCache[groupId] = immutable;
      return immutable;
    }

    final sortMode = group?.sortMode ?? NodeSortMode.defaultOrder;
    if (sortMode == NodeSortMode.defaultOrder) {
      final immutable = List<ProxyNode>.unmodifiable(rawList);
      perSnapshotCache[groupId] = immutable;
      return immutable;
    }

    final indexed = <(int, ProxyNode)>[
      for (int i = 0; i < rawList.length; i++) (i, rawList[i]),
    ];

    if (sortMode == NodeSortMode.latency) {
      indexed.sort((a, b) {
        final cmp = _latencySortScore(a.$2).compareTo(_latencySortScore(b.$2));
        return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
      });
    } else if (sortMode == NodeSortMode.name) {
      indexed.sort((a, b) {
        final cmp =
            a.$2.name.toLowerCase().compareTo(b.$2.name.toLowerCase());
        return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
      });
    }

    final sorted = List<ProxyNode>.unmodifiable([
      for (final item in indexed) item.$2,
    ]);
    perSnapshotCache[groupId] = sorted;
    return sorted;
  }

  List<ProxyNode> get activeGroupNodes => nodesForGroup(activeGroup.id);

  /// The group that owns the currently selected connection target (may differ
  /// from [activeGroup] while the user is merely previewing another group).
  SubscriptionGroup get connectionGroup {
    final visible = visibleGroups;
    final id = data.settings.selectedNodeId;
    if (id != null && id != kAutoFastestNodeId) {
      for (final n in data.nodes) {
        if (n.id == id && !n.hiddenByFilter) {
          for (final g in visible) {
            if (g.id == n.groupId) return g;
          }
        }
      }
    }
    final connGrpId = data.settings.connectionGroupId;
    if (connGrpId != null) {
      for (final g in visible) {
        if (g.id == connGrpId &&
            (g.isFullProfile || nodesForGroup(g.id).isNotEmpty)) {
          return g;
        }
      }
    }
    return activeGroup;
  }

  List<ProxyNode> get connectionGroupNodes => nodesForGroup(connectionGroup.id);

  /// True when the Dashboard node list is currently previewing a group other than
  /// the one owning the active/selected connection target.
  bool get isPreviewingOtherGroup => activeGroup.id != connectionGroup.id;

  NodeSelectionMode get effectiveNodeSelectionMode {
    if (data.settings.selectedNodeId == kAutoFastestNodeId &&
        data.settings.nodeSelectionMode == NodeSelectionMode.manual) {
      return NodeSelectionMode.auto;
    }
    return data.settings.nodeSelectionMode;
  }

  bool get isAutoFastestSelected =>
      !connectionGroup.isFullProfile &&
      effectiveNodeSelectionMode == NodeSelectionMode.auto &&
      connectionGroupNodes.length >= 2;

  ProxyNode? get activeNode {
    final id = data.settings.selectedNodeId;
    if (id != null && id != kAutoFastestNodeId) {
      for (final n in data.nodes) {
        if (n.id == id && !n.hiddenByFilter) return n;
      }
    }
    if (connectionGroup.isFullProfile) return null;
    final groupNodes = connectionGroupNodes;
    return groupNodes.isNotEmpty ? groupNodes.first : null;
  }

  /// Resolves the human-readable leaf node name currently in effect for both
  /// Node Mode and Full Profile Mode (memoized per immutable state + cached YAML structure).
  String get activeDisplayNodeName {
    final lang = AppI18n.language;
    final memoized = _displayNameMemo[this];
    if (memoized != null && memoized.$1 == lang) return memoized.$2;
    final computed = _computeActiveDisplayNodeName();
    _displayNameMemo[this] = (lang, computed);
    return computed;
  }

  String _computeActiveDisplayNodeName() {
    final group = connectionGroup;
    if (!group.isFullProfile) {
      if (isAutoFastestSelected) {
        if (connectionState == VpnConnectionState.connected) {
          final autoGroup = proxyGroups
              .where((g) => g.name == kAutoFastestOutboundTag)
              .firstOrNull;
          if (autoGroup != null && autoGroup.now.isNotEmpty) {
            final resolved = data.nodes
                .where((n) => n.tag == autoGroup.now)
                .firstOrNull;
            if (resolved != null) {
              return trArgs('Auto · {name}', {'name': resolved.name});
            }
          }
        }
        return tr('Auto (Lowest Latency)');
      }
      return activeNode?.name ?? group.name;
    }

    final liveMap = {for (final pg in proxyGroups) pg.name: pg};
    final structure = ProfileStructureParser.parse(group);
    final staticMap = {for (final pg in structure.policyGroups) pg.name: pg};

    String? cursor;
    if (connectionState == VpnConnectionState.connected &&
        proxyGroups.isNotEmpty) {
      cursor = proxyGroups.first.name;
    } else if (structure.policyGroups.isNotEmpty) {
      cursor = structure.policyGroups.first.name;
    }

    final visited = <String>{};
    while (cursor != null && cursor.isNotEmpty && !visited.contains(cursor)) {
      visited.add(cursor);
      if (connectionState == VpnConnectionState.connected &&
          liveMap.containsKey(cursor)) {
        final next = liveMap[cursor]!.now;
        if (next.isEmpty) break;
        if (!liveMap.containsKey(next) && !staticMap.containsKey(next)) {
          return next == 'direct' ? 'DIRECT' : next;
        }
        cursor = next;
      } else if (staticMap.containsKey(cursor)) {
        final sg = staticMap[cursor]!;
        final next = group.selectedGroupOverrides[cursor] ?? sg.defaultMember;
        if (!staticMap.containsKey(next)) {
          return next;
        }
        cursor = next;
      } else {
        return cursor;
      }
    }
    return cursor ?? group.name;
  }

  AppUiState copyWith({
    AppDataSnapshot? data,
    bool? initialized,
    VpnConnectionState? connectionState,
    TrafficSnapshot? traffic,
    List<CoreLogEntry>? logs,
    List<ActiveConnection>? connections,
    List<FailedConnectionRecord>? failedConnections,
    int? trafficStatsRevision,
    List<ProxyGroupStatus>? proxyGroups,
    bool? isTestingLatency,
    Set<String>? testingNodeIds,
    bool? isUpdatingSubscription,
    BatchUpdateProgress? batchUpdateProgress,
    bool clearBatchUpdateProgress = false,
    Map<String, String>? refreshErrorsByGroupId,
    RulesetStatusInfo? rulesetStatus,
    RulesetUpdateProgress? rulesetUpdateProgress,
    bool clearRulesetUpdateProgress = false,
    String? lastError,
    bool clearError = false,
    String? lastNotice,
    bool clearNotice = false,
    String? lastCompiledConfigJson,
    bool? androidLibboxAvailable,
    bool? windowsIsAdmin,
    bool? windowsAutoStart,
    bool? windowsHotkeyConflict,
    ExitIpInfo? exitIp,
    bool clearExitIp = false,
    bool? isProbingExitIp,
    String? exitIpError,
    bool clearExitIpError = false,
    Map<UnlockServiceId, ServiceUnlockResult>? unlockResults,
    bool clearUnlockResults = false,
    bool? isProbingUnlocks,
    AppUpdateInfo? availableUpdate,
    bool clearAvailableUpdate = false,
    bool? isCheckingUpdate,
    int? updatePromptSeq,
    bool? isSyncingWebDav,
    bool? windowsTunServiceInstalled,
    bool? windowsTunServiceRunning,
    String? tailscaleAuthUrl,
    bool clearTailscaleAuthUrl = false,
    bool? tailscaleConnected,
  }) {
    final nextState = AppUiState(
      data: data ?? this.data,
      initialized: initialized ?? this.initialized,
      connectionState: connectionState ?? this.connectionState,
      traffic: traffic ?? this.traffic,
      logs: logs ?? this.logs,
      connections: connections ?? this.connections,
      failedConnections: failedConnections ?? this.failedConnections,
      trafficStatsRevision: trafficStatsRevision ?? this.trafficStatsRevision,
      proxyGroups: proxyGroups ?? this.proxyGroups,
      isTestingLatency: isTestingLatency ?? this.isTestingLatency,
      testingNodeIds: testingNodeIds ?? this.testingNodeIds,
      isUpdatingSubscription:
          isUpdatingSubscription ?? this.isUpdatingSubscription,
      batchUpdateProgress: clearBatchUpdateProgress
          ? null
          : (batchUpdateProgress ?? this.batchUpdateProgress),
      refreshErrorsByGroupId:
          refreshErrorsByGroupId ?? this.refreshErrorsByGroupId,
      rulesetStatus: rulesetStatus ?? this.rulesetStatus,
      rulesetUpdateProgress: clearRulesetUpdateProgress
          ? null
          : (rulesetUpdateProgress ?? this.rulesetUpdateProgress),
      lastError: clearError ? null : (lastError ?? this.lastError),
      lastNotice: clearNotice ? null : (lastNotice ?? this.lastNotice),
      lastCompiledConfigJson:
          lastCompiledConfigJson ?? this.lastCompiledConfigJson,
      androidLibboxAvailable:
          androidLibboxAvailable ?? this.androidLibboxAvailable,
      windowsIsAdmin: windowsIsAdmin ?? this.windowsIsAdmin,
      windowsAutoStart: windowsAutoStart ?? this.windowsAutoStart,
      windowsHotkeyConflict:
          windowsHotkeyConflict ?? this.windowsHotkeyConflict,
      exitIp: clearExitIp ? null : (exitIp ?? this.exitIp),
      isProbingExitIp: isProbingExitIp ?? this.isProbingExitIp,
      exitIpError:
          clearExitIpError ? null : (exitIpError ?? this.exitIpError),
      unlockResults: clearUnlockResults
          ? const {}
          : (unlockResults ?? this.unlockResults),
      isProbingUnlocks: isProbingUnlocks ?? this.isProbingUnlocks,
      availableUpdate: clearAvailableUpdate
          ? null
          : (availableUpdate ?? this.availableUpdate),
      isCheckingUpdate: isCheckingUpdate ?? this.isCheckingUpdate,
      updatePromptSeq: updatePromptSeq ?? this.updatePromptSeq,
      isSyncingWebDav: isSyncingWebDav ?? this.isSyncingWebDav,
      windowsTunServiceInstalled:
          windowsTunServiceInstalled ?? this.windowsTunServiceInstalled,
      windowsTunServiceRunning:
          windowsTunServiceRunning ?? this.windowsTunServiceRunning,
      tailscaleAuthUrl: clearTailscaleAuthUrl
          ? null
          : (tailscaleAuthUrl ?? this.tailscaleAuthUrl),
      tailscaleConnected: tailscaleConnected ?? this.tailscaleConnected,
    );
    // Carry cached display name across telemetry-only state updates (0 recomputation on traffic ticks)
    if (data == null && connectionState == null && proxyGroups == null) {
      final cachedName = _displayNameMemo[this];
      if (cachedName != null) {
        _displayNameMemo[nextState] = cachedName;
      }
    }
    return nextState;
  }
}

/// Preloaded snapshot & repository constructed in `main()` before `runApp()` so
/// Flutter's very first frame renders with the user's persisted theme color,
/// dark/pure-black mode, text scale, and subscriptions instead of flashing defaults.
class PreloadedAppBootstrap {
  const PreloadedAppBootstrap({
    required this.repository,
    required this.snapshot,
  });

  final AppRepository repository;
  final AppDataSnapshot snapshot;
}

final preloadedBootstrapProvider = Provider<PreloadedAppBootstrap?>(
  (ref) => null,
);

final appStateProvider =
    NotifierProvider<AppStateNotifier, AppUiState>(AppStateNotifier.new);

/// Derived UI state excluding high-frequency `traffic`, `connections`, and `logs` updates.
/// Watching this instead of `appStateProvider` prevents full-screen rebuilds across IndexedStack tabs!
final uiCoreStateProvider = Provider<AppUiState>((ref) {
  final core = ref.watch(
    appStateProvider.select(
      (s) => (
        s.data,
        s.initialized,
        s.connectionState,
        s.proxyGroups,
        s.isTestingLatency,
        s.testingNodeIds,
        s.isUpdatingSubscription,
        s.batchUpdateProgress,
        s.refreshErrorsByGroupId,
        s.rulesetStatus,
        s.rulesetUpdateProgress,
        s.lastError,
        s.lastNotice,
        s.lastCompiledConfigJson,
        s.androidLibboxAvailable,
        s.windowsIsAdmin,
        s.windowsAutoStart,
        s.windowsHotkeyConflict,
        s.exitIp,
        s.isProbingExitIp,
        s.exitIpError,
        s.unlockResults,
        s.isProbingUnlocks,
        s.availableUpdate,
        s.isCheckingUpdate,
        s.updatePromptSeq,
        s.isSyncingWebDav,
        s.windowsTunServiceInstalled,
        s.windowsTunServiceRunning,
        s.tailscaleAuthUrl,
        s.tailscaleConnected,
      ),
    ),
  );
  return AppUiState(
    data: core.$1,
    initialized: core.$2,
    connectionState: core.$3,
    proxyGroups: core.$4,
    isTestingLatency: core.$5,
    testingNodeIds: core.$6,
    isUpdatingSubscription: core.$7,
    batchUpdateProgress: core.$8,
    refreshErrorsByGroupId: core.$9,
    rulesetStatus: core.$10,
    rulesetUpdateProgress: core.$11,
    lastError: core.$12,
    lastNotice: core.$13,
    lastCompiledConfigJson: core.$14,
    androidLibboxAvailable: core.$15,
    windowsIsAdmin: core.$16,
    windowsAutoStart: core.$17,
    windowsHotkeyConflict: core.$18,
    exitIp: core.$19,
    isProbingExitIp: core.$20,
    exitIpError: core.$21,
    unlockResults: core.$22,
    isProbingUnlocks: core.$23,
    availableUpdate: core.$24,
    isCheckingUpdate: core.$25,
    updatePromptSeq: core.$26,
    isSyncingWebDav: core.$27,
    windowsTunServiceInstalled: core.$28,
    windowsTunServiceRunning: core.$29,
    tailscaleAuthUrl: core.$30,
    tailscaleConnected: core.$31,
  );
});

final liveTrafficProvider = Provider<TrafficSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.traffic)),
);

class AppStateNotifier extends Notifier<AppUiState> {
  AppRepository? _repository;
  RulesetPaths? _rulesetPaths;
  Map<String, String> get rulesetPathsByTag =>
      _rulesetPaths?.pathsByTag ?? const {};
  ProxyCoreAdapter? _coreAdapter;
  ClashApiClient? _clashApi;
  AppLifecycleListener? _lifecycleListener;

  StreamSubscription<VpnConnectionState>? _stateSub;
  StreamSubscription<CoreLogEntry>? _bootstrapLogSub;
  StreamSubscription<(int, int)>? _trafficSub;
  StreamSubscription<CoreLogEntry>? _coreLogSub;
  StreamSubscription<({List<ActiveConnection> connections, int totalUp, int totalDown})>?
      _connSub;
  StreamSubscription<DesktopNativeEvent>? _desktopEventSub;
  StreamSubscription<String>? _androidDeepLinkSub;
  StreamSubscription<String?>? _androidTailscaleAuthSub;
  StreamSubscription<Map<dynamic, dynamic>>? _androidPhysicalNetSub;
  Timer? _autoUpdateTimer;
  Timer? _startupAutoUpdateTimer;
  Timer? _connectedAutoUpdateTimer;
  Timer? _startupAppUpdateTimer;
  Timer? _logFlushTimer;
  Timer? _failedFlushTimer;
  Timer? _liveReloadTimer;
  Timer? _exitIpDelayTimer;
  Timer? _unlockDelayTimer;
  Timer? _usageSampleTimer;
  Timer? _smartPatrolTimer;
  Timer? _smartAutoStopTimer;
  Timer? _healthPersistTimer;
  Timer? _webdavAutoSyncTimer;
  Future<void>? _connectInFlight;
  bool _appUpdateAutoCheckCompleted = false;
  bool _smartAutoStopEvaluating = false;
  bool _nodeHealthDirty = false;

  TrafficStatsTracker? _trafficStats;
  final SmartFailoverTracker _smartFailover = SmartFailoverTracker();
  final SmartAutoStopDecisionEngine _smartAutoStop =
      SmartAutoStopDecisionEngine();
  PhysicalNetworkSnapshot _lastPhysicalNetwork =
      const PhysicalNetworkSnapshot.offline();
  final ListQueue<CoreLogEntry> _logRingBuffer = ListQueue<CoreLogEntry>();
  final List<FailedConnectionRecord> _failedRingBuffer =
      <FailedConnectionRecord>[];
  final Set<String> _ingestedNativeLogKeys = <String>{};
  final Map<String, ({int failures, DateTime lastFailAt})> _autoUpdateBackoff =
      {};

  int _telemetryGen = 0;
  int _exitIpProbeGen = 0;
  int _unlockProbeGen = 0;
  int _monitorScreenWatchers = 0;
  bool _isWindowForeground = true;
  bool _isOsSessionAwake = true;
  bool _effectiveForeground = true;
  bool _pendingUsageDeltaSample = false;
  bool _usageSampleInFlight = false;
  bool _smartPatrolInFlight = false;
  DateTime _lastTraySyncAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastTrayTooltip = '';
  String _lastTrayStatus = '';
  String? _runningGroupId;
  int? _activeProbePort;
  int _connectSessionEpoch = 0;
  bool _connectCancelled = false;

  // Authoritative kernel session traffic baseline & smooth inter-poll integrator
  int? _kernelBaselineUp;
  int? _kernelBaselineDown;
  int _lastRawKernelUp = 0;
  int _lastRawKernelDown = 0;
  int _authoritativeSessionUp = 0;
  int _authoritativeSessionDown = 0;
  int _interpolatedDeltaUp = 0;
  int _interpolatedDeltaDown = 0;
  DateTime? _lastTrafficRateTickAt;

  bool _isSessionEpochCurrent(int epoch) =>
      !_connectCancelled && epoch == _connectSessionEpoch;

  void _resetSessionTrafficCounters({bool preserveBaseline = false}) {
    if (!preserveBaseline) {
      _kernelBaselineUp = null;
      _kernelBaselineDown = null;
      _lastRawKernelUp = 0;
      _lastRawKernelDown = 0;
      _authoritativeSessionUp = 0;
      _authoritativeSessionDown = 0;
    }
    _interpolatedDeltaUp = 0;
    _interpolatedDeltaDown = 0;
    _lastTrafficRateTickAt = null;
  }

  /// Calibrates session totals against authoritative kernel counters (`GET/WS /connections`).
  /// Handles fresh sessions (`baseline = 0`) as well as core restarts (`raw < _lastRawKernel`).
  void _applyAuthoritativeKernelTotals(
    int rawUp,
    int rawDown, {
    bool captureInitialBaseline = false,
  }) {
    if (rawUp < 0 || rawDown < 0) return;
    if (_kernelBaselineUp == null || _kernelBaselineDown == null) {
      _kernelBaselineUp = captureInitialBaseline ? rawUp : 0;
      _kernelBaselineDown = captureInitialBaseline ? rawDown : 0;
    } else if (rawUp < _lastRawKernelUp || rawDown < _lastRawKernelDown) {
      // Kernel process restarted mid-session; rebase so cumulative total stays monotonic.
      _kernelBaselineUp = rawUp - _authoritativeSessionUp;
      _kernelBaselineDown = rawDown - _authoritativeSessionDown;
    }
    _lastRawKernelUp = rawUp;
    _lastRawKernelDown = rawDown;
    final nextUp = rawUp - (_kernelBaselineUp ?? 0);
    final nextDown = rawDown - (_kernelBaselineDown ?? 0);
    _authoritativeSessionUp = nextUp > 0 ? nextUp : 0;
    _authoritativeSessionDown = nextDown > 0 ? nextDown : 0;
    _interpolatedDeltaUp = 0;
    _interpolatedDeltaDown = 0;
    _lastTrafficRateTickAt = DateTime.now();

    final prev = state.traffic;
    if (prev.totalUpBytes != _authoritativeSessionUp ||
        prev.totalDownBytes != _authoritativeSessionDown) {
      state = state.copyWith(
        traffic: prev.copyWith(
          totalUpBytes: _authoritativeSessionUp,
          totalDownBytes: _authoritativeSessionDown,
        ),
      );
    }
  }

  bool get _isAppForeground => _effectiveForeground;

  static Future<int> _allocateFreeLoopbackPort({
    Set<int> avoidPorts = const {},
  }) async {
    for (int i = 0; i < 4; i++) {
      try {
        final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final p = s.port;
        await s.close();
        if (p > 0 && !avoidPorts.contains(p)) {
          return p;
        }
      } catch (_) {
        break;
      }
    }
    return 0;
  }

  @override
  AppUiState build() {
    ref.onDispose(_cleanup);
    _lifecycleListener = AppLifecycleListener(
      onShow: _handleForegroundResumed,
      onResume: _handleForegroundResumed,
      onRestart: _handleForegroundResumed,
      onHide: _handleBackgroundPaused,
      onPause: _handleBackgroundPaused,
      onDetach: () {
        unawaited(_repository?.flush());
        unawaited(_trafficStats?.flush());
      },
    );
    final preloaded = ref.read(preloadedBootstrapProvider);
    if (preloaded != null) {
      _repository = preloaded.repository;
      AppI18n.setLanguage(preloaded.snapshot.settings.language);
    }
    Future.microtask(initialize);
    return AppUiState(
      data: preloaded?.snapshot ?? AppDataSnapshot.initial(),
    );
  }

  void _handleForegroundResumed() {
    _isWindowForeground = true;
    _syncEffectiveForegroundState();
  }

  void _handleBackgroundPaused() {
    _isWindowForeground = false;
    _syncEffectiveForegroundState();
  }

  @visibleForTesting
  void debugSimulateWindowForeground(bool foreground) {
    if (foreground) {
      _handleForegroundResumed();
    } else {
      _handleBackgroundPaused();
    }
  }

  @visibleForTesting
  bool get debugIsEffectiveForeground => _isAppForeground;

  @visibleForTesting
  void debugSeedStateForTest(AppUiState seeded) {
    state = seeded;
  }

  void _handleOsSessionPowerState({required bool awake}) {
    if (_isOsSessionAwake == awake) return;
    _isOsSessionAwake = awake;
    _syncEffectiveForegroundState();
  }

  void _syncEffectiveForegroundState() {
    final nextForeground = _isWindowForeground && _isOsSessionAwake;
    if (_effectiveForeground == nextForeground) return;
    _effectiveForeground = nextForeground;

    if (nextForeground) {
      if (state.connectionState == VpnConnectionState.connected) {
        if (Platform.isAndroid) {
          unawaited(_pullAndroidRecentVpnLogs());
          unawaited(_syncAndroidTailscaleAuthUrl());
        }
        unawaited(_attachTelemetryStreams());
        _syncSmartPatrolTimer();
      }
      return;
    }

    // Pause all Dart telemetry WebSockets, usage samplers & patrol timers when
    // backgrounded, minimized, screen-locked, or system-suspended!
    _detachTelemetryStreams();
    _stopSmartPatrolTimer();
    _cancelExitIpProbe();
    _cancelUnlockProbe();
    if (Platform.isWindows &&
        state.connectionState == VpnConnectionState.connected) {
      // Clear stale speed line from tray tooltip while telemetry stream is paused.
      _lastTrayTooltip = '';
      _syncWindowsTray();
    }
    unawaited(_repository?.flush());
    unawaited(_trafficStats?.flush());
  }

  /// Called when `ConnectionsLogsScreen` mounts so `/connections` & `/logs` streams run strictly on-demand.
  void enterMonitorScreen() {
    _monitorScreenWatchers++;
    _flushLogsNow();
    _flushFailedConnectionsNow();
    if (Platform.isAndroid &&
        state.connectionState == VpnConnectionState.connected) {
      unawaited(_pullAndroidRecentVpnLogs());
    }
    if (_monitorScreenWatchers == 1 &&
        _isAppForeground &&
        state.connectionState == VpnConnectionState.connected) {
      _syncMonitorStreamsOnly();
    }
  }

  /// Called when `ConnectionsLogsScreen` disposes so `/connections` & `/logs` stop immediately.
  void exitMonitorScreen() {
    if (_monitorScreenWatchers > 0) {
      _monitorScreenWatchers--;
    }
    if (_monitorScreenWatchers == 0) {
      if (!_needsAndroidInteractiveTailscaleLogStream) {
        _coreLogSub?.cancel();
        _coreLogSub = null;
      }
      _connSub?.cancel();
      _connSub = null;
    }
  }

  bool get _needsAndroidInteractiveTailscaleLogStream =>
      !Platform.isWindows &&
      state.data.settings.tailscale.enabled &&
      state.data.settings.tailscale.usesInteractiveLogin;

  Future<void> _syncAndroidTailscaleAuthUrl() async {
    if (!Platform.isAndroid) return;
    if (!state.data.settings.tailscale.enabled) {
      if (state.tailscaleAuthUrl != null) {
        state = state.copyWith(clearTailscaleAuthUrl: true);
      }
      return;
    }
    final pending = await SingBoxCoreAdapter.getAndroidTailscaleAuthUrl();
    if (pending == '__READY__') {
      if (state.tailscaleAuthUrl != null || !state.tailscaleConnected) {
        state = state.copyWith(
          clearTailscaleAuthUrl: true,
          tailscaleConnected: true,
        );
      }
      return;
    }
    if (pending != state.tailscaleAuthUrl) {
      state = state.copyWith(
        tailscaleAuthUrl: pending,
        clearTailscaleAuthUrl: pending == null,
      );
    }
  }

  Future<void> initialize() async {
    if (state.initialized) return;
    final preloaded = ref.read(preloadedBootstrapProvider);
    late final AppDataSnapshot loaded;
    if (preloaded != null) {
      _repository = preloaded.repository;
      loaded = preloaded.snapshot;
      AppI18n.setLanguage(loaded.settings.language);
    } else {
      final supportDir = await getApplicationSupportDirectory();
      _repository = AppRepository(storageDir: supportDir);
      loaded = await _repository!.load();
      AppI18n.setLanguage(loaded.settings.language);
      // Hydrate persisted theme/data immediately before awaiting ruleset & native checks.
      state = state.copyWith(data: loaded);
    }
    _rulesetPaths = await RulesetManager.ensureExtracted();
    final rsStatus = await RulesetManager.loadStatus();

    _trafficStats = TrafficStatsTracker(storageDir: _repository?.storageDir);
    await _trafficStats!.load();
    await _loadNodeHealthHistory();

    _coreAdapter = _createCoreAdapter(loaded.settings.activeCore);
    _attachCoreStreams();

    final libboxOk = await SingBoxCoreAdapter.isAndroidLibboxAvailable();
    final initialVpnState = await _coreAdapter!.queryStatus();

    var effectiveLoaded = loaded;
    if (effectiveLoaded.settings.activeCore != CoreEngineType.singBox) {
      effectiveLoaded = effectiveLoaded.copyWith(
        settings: effectiveLoaded.settings.copyWith(
          activeCore: CoreEngineType.singBox,
        ),
      );
      await _repository!.save(effectiveLoaded);
    }
    if (!effectiveLoaded.settings.portMigrated10808) {
      final migratedPort = effectiveLoaded.settings.mixedPort == 7890
          ? kDefaultMixedPort
          : effectiveLoaded.settings.mixedPort;
      effectiveLoaded = effectiveLoaded.copyWith(
        settings: effectiveLoaded.settings.copyWith(
          mixedPort: migratedPort,
          portMigrated10808: true,
        ),
      );
      await _repository!.save(effectiveLoaded);
    }
    final hydratedInit = _hydrateMissingNodesFromRawContent(effectiveLoaded);
    if (hydratedInit.addedCount > 0) {
      effectiveLoaded = hydratedInit.data;
      await _repository!.save(effectiveLoaded);
    }

    var winAdmin = false;
    var winAutoStart = false;
    var winHotkeyConflict = false;
    var winTunSvcInstalled = false;
    var winTunSvcRunning = false;
    var shouldAutoConnect = false;
    String? initialDeepLink;

    if (Platform.isAndroid) {
      _androidDeepLinkSub?.cancel();
      _androidDeepLinkSub = SingBoxCoreAdapter.androidDeepLinkStream.listen(
        (link) => unawaited(handleIncomingDeepLink(link)),
      );
      _androidTailscaleAuthSub?.cancel();
      _androidTailscaleAuthSub =
          SingBoxCoreAdapter.androidTailscaleAuthUrlStream.listen((url) {
        if (!state.data.settings.tailscale.enabled) return;
        if (url == '__READY__') {
          state = state.copyWith(
            clearTailscaleAuthUrl: true,
            tailscaleConnected: true,
          );
          return;
        }
        if (url != state.tailscaleAuthUrl) {
          state = state.copyWith(
            tailscaleAuthUrl: url,
            clearTailscaleAuthUrl: url == null,
            tailscaleConnected: url == null ? state.tailscaleConnected : false,
          );
        }
      });
      _androidPhysicalNetSub?.cancel();
      _androidPhysicalNetSub =
          SingBoxCoreAdapter.androidPhysicalNetworkStream.listen((rawMap) {
        final snap = PhysicalNetworkSnapshot.fromMap(rawMap);
        unawaited(_handlePhysicalNetworkUpdate(snap));
      });
      initialDeepLink = await SingBoxCoreAdapter.consumeAndroidInitialDeepLink();
    }

    if (Platform.isWindows) {
      final desktopInit = await WindowsDesktopBridge.getInitialDesktopState();
      winAdmin = desktopInit.isAdmin;
      winAutoStart = desktopInit.autoStart;
      winTunSvcInstalled = desktopInit.tunServiceInstalled;
      winTunSvcRunning = desktopInit.tunServiceRunning;
      shouldAutoConnect = desktopInit.autoConnect;
      initialDeepLink = desktopInit.initialDeepLink;
      if (desktopInit.nativeAvailable &&
          !winAdmin &&
          !winTunSvcRunning &&
          effectiveLoaded.settings.takeoverMode == InboundTakeoverMode.tun) {
        effectiveLoaded = effectiveLoaded.copyWith(
          settings: effectiveLoaded.settings.copyWith(
            takeoverMode: InboundTakeoverMode.systemProxy,
          ),
        );
        await _repository!.save(effectiveLoaded);
      }
      await WindowsDesktopBridge.setCloseToTray(
        effectiveLoaded.settings.closeToTray,
      );
      await _syncWindowsAcrylic(effectiveLoaded.settings);
      final hkRes = await _syncWindowsHotkey(effectiveLoaded.settings);
      winHotkeyConflict = hkRes.conflict;
      _attachWindowsDesktopEvents();
    }

    // Preserve any user mutation made during startup if state.data already moved past `loaded`.
    final finalData =
        identical(state.data, loaded) ? effectiveLoaded : state.data;
    AppI18n.setLanguage(finalData.settings.language);

    state = state.copyWith(
      data: finalData,
      initialized: true,
      connectionState: initialVpnState,
      trafficStatsRevision: _trafficStats?.revision ?? 0,
      rulesetStatus: rsStatus,
      androidLibboxAvailable: libboxOk,
      windowsIsAdmin: winAdmin,
      windowsAutoStart: winAutoStart,
      windowsHotkeyConflict: winHotkeyConflict,
      windowsTunServiceInstalled: winTunSvcInstalled,
      windowsTunServiceRunning: winTunSvcRunning,
    );
    _syncWindowsTray();
    if (Platform.isAndroid) {
      unawaited(SingBoxCoreAdapter.syncAndroidNativeLabels());
      if (initialVpnState == VpnConnectionState.connected) {
        unawaited(_reattachRunningAndroidVpnSession());
      }
    }
    _startAutoUpdateScheduler();
    _scheduleStartupAppUpdateCheck();
    _syncSmartAutoStopWatcher(finalData.settings, runImmediateCheck: true);
    unawaited(_syncMcpServer(finalData.settings));

    if (initialDeepLink != null && initialDeepLink.isNotEmpty) {
      unawaited(handleIncomingDeepLink(initialDeepLink));
    }

    if (shouldAutoConnect) {
      unawaited(connect());
    }
  }

  void _startAutoUpdateScheduler() {
    _autoUpdateTimer?.cancel();
    _startupAutoUpdateTimer?.cancel();
    _autoUpdateTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => unawaited(_checkAutoUpdateSubscriptions()),
    );
    _startupAutoUpdateTimer = Timer(
      const Duration(seconds: 8),
      () => unawaited(_checkAutoUpdateSubscriptions()),
    );
  }

  void _scheduleAutoUpdateOnConnected() {
    _connectedAutoUpdateTimer?.cancel();
    _connectedAutoUpdateTimer = Timer(
      const Duration(seconds: 4),
      () {
        unawaited(_checkAutoUpdateSubscriptions());
        unawaited(_checkAutoUpdateRulesets());
        if ((Platform.isAndroid || Platform.isWindows) &&
            state.data.settings.autoCheckUpdates &&
            !_appUpdateAutoCheckCompleted) {
          unawaited(checkForAppUpdate(manual: false));
        }
      },
    );
  }

  void _scheduleStartupAppUpdateCheck() {
    _startupAppUpdateTimer?.cancel();
    if ((!Platform.isAndroid && !Platform.isWindows) ||
        !state.data.settings.autoCheckUpdates) {
      return;
    }
    _startupAppUpdateTimer = Timer(
      const Duration(seconds: 5),
      () => unawaited(checkForAppUpdate(manual: false)),
    );
  }

  Future<void> setAutoCheckUpdates(bool enabled) async {
    await updateSettings(
      state.data.settings.copyWith(autoCheckUpdates: enabled),
    );
    if (enabled && (Platform.isAndroid || Platform.isWindows)) {
      _appUpdateAutoCheckCompleted = false;
      unawaited(checkForAppUpdate(manual: false));
    }
  }

  /// Checks GitHub Releases for a newer AXIOM version.
  /// When [manual] is false, skips prompting if already checked or version was ignored.
  Future<({AppUpdateInfo? update, String? statusMessage, bool isError})>
      checkForAppUpdate({bool manual = false}) async {
    if (state.isCheckingUpdate) {
      return (update: null, statusMessage: null, isError: false);
    }
    state = state.copyWith(isCheckingUpdate: true);
    try {
      final isConnected = state.connectionState == VpnConnectionState.connected;
      final proxyPort = isConnected ? state.data.settings.mixedPort : null;
      final abi = Platform.isAndroid
          ? await SingBoxCoreAdapter.getAndroidPrimaryAbi()
          : 'arm64-v8a';
      final info = await AppUpdateService.checkForUpdate(
        localProxyPort: proxyPort,
        deviceAbi: abi,
      );
      _appUpdateAutoCheckCompleted = true;
      if (info == null) {
        state = state.copyWith(
          isCheckingUpdate: false,
          clearAvailableUpdate: true,
        );
        return (
          update: null,
          statusMessage: manual
              ? trArgs('Already on latest version (v{ver})', {
                  'ver': kAxiomVersion,
                })
              : null,
          isError: false,
        );
      }

      final ignored = state.data.settings.ignoredUpdateVersion?.trim();
      final isIgnored = ignored != null &&
          ignored.isNotEmpty &&
          AppUpdateService.normalizeVersion(ignored) == info.version;
      if (!manual && isIgnored) {
        state = state.copyWith(
          isCheckingUpdate: false,
          availableUpdate: info,
        );
        return (update: info, statusMessage: null, isError: false);
      }

      state = state.copyWith(
        isCheckingUpdate: false,
        availableUpdate: info,
        updatePromptSeq: state.updatePromptSeq + 1,
      );
      return (update: info, statusMessage: null, isError: false);
    } catch (e) {
      state = state.copyWith(isCheckingUpdate: false);
      return (
        update: null,
        statusMessage: manual ? tr('Failed to check updates') : null,
        isError: true,
      );
    }
  }

  Future<void> ignoreUpdateVersion(String version) async {
    final normalized = AppUpdateService.normalizeVersion(version);
    await _persist(
      state.data.copyWith(
        settings: state.data.settings.copyWith(
          ignoredUpdateVersion: normalized,
        ),
      ),
      immediate: true,
    );
    state = state.copyWith(clearAvailableUpdate: true);
  }

  void dismissUpdatePrompt() {
    // Keeps availableUpdate visible in Settings while closing the modal without ignoring.
  }

  Future<void> _checkAutoUpdateRulesets() async {
    if (!state.initialized ||
        !state.data.settings.autoUpdateRulesets ||
        state.rulesetUpdateProgress != null ||
        state.connectionState != VpnConnectionState.connected) {
      return;
    }
    final last = state.rulesetStatus?.lastUpdatedAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(days: 7)) {
      return;
    }
    await updateRulesetsOnline();
  }

  Future<void> _checkAutoUpdateSubscriptions() async {
    if (!state.initialized || state.isUpdatingSubscription) return;
    final settings = state.data.settings;
    final now = DateTime.now();
    final remoteGroups =
        state.data.groups.where((g) => g.isRemote).toList(growable: false);

    for (final group in remoteGroups) {
      final autoOn = group.effectiveAutoUpdateEnabled(
        globalDefault: settings.autoUpdateSubscriptions,
      );
      if (!autoOn) continue;

      final hours = group.effectiveAutoUpdateHours(
        globalDefaultHours: settings.autoUpdateIntervalHours,
      );
      final due = group.lastUpdatedAt == null ||
          now.difference(group.lastUpdatedAt!) >= Duration(hours: hours);
      if (!due) continue;

      // Exponential backoff on repeated failures (15m -> 60m -> 240m) to prevent radio wake storms
      final failInfo = _autoUpdateBackoff[group.id];
      if (failInfo != null) {
        final backoffMinutes = switch (failInfo.failures) {
          <= 1 => 15,
          2 => 60,
          _ => 240,
        };
        if (now.difference(failInfo.lastFailAt) <
            Duration(minutes: backoffMinutes)) {
          continue;
        }
      }

      final onlyConnected = group.effectiveUpdateOnlyWhenConnected(
        globalDefault: settings.updateSubOnlyWhenConnected,
      );
      if (onlyConnected &&
          state.connectionState != VpnConnectionState.connected) {
        continue;
      }

      try {
        final count = await refreshSubscription(group.id, isAuto: true);
        _autoUpdateBackoff.remove(group.id);
        _appendLog(
          CoreLogEntry(
            timestamp: DateTime.now(),
            level: 'info',
            message: trArgs(
              'Auto-updated subscription "{name}" (every {hours}h): {count} nodes',
              {'name': group.name, 'hours': hours, 'count': count},
            ),
          ),
        );
      } catch (e) {
        final prevFails = _autoUpdateBackoff[group.id]?.failures ?? 0;
        _autoUpdateBackoff[group.id] =
            (failures: prevFails + 1, lastFailAt: DateTime.now());
        final safeErr = SubscriptionDeepLinkParser.sanitizeErrorText(e);
        _appendLog(
          CoreLogEntry(
            timestamp: DateTime.now(),
            level: 'warn',
            message: trArgs(
              'Auto-update failed for "{name}": {err}',
              {'name': group.name, 'err': safeErr},
            ),
          ),
        );
      }
    }
  }

  Future<({bool ok, bool conflict})> _syncWindowsHotkey(
    AppSettings settings,
  ) async {
    if (!Platform.isWindows) return (ok: true, conflict: false);
    return WindowsDesktopBridge.setGlobalHotkey(
      enabled: settings.hotkeyEnabled,
      modifiers: settings.hotkeyModifiers,
      vkCode: settings.hotkeyVk,
      label: settings.hotkeyLabel,
    );
  }

  Future<void> _syncWindowsAcrylic(AppSettings settings) async {
    if (!Platform.isWindows) return;
    final darkMode = switch (settings.themePreference) {
      ThemePreference.system => -1,
      ThemePreference.light => 0,
      ThemePreference.dark => 1,
    };
    await WindowsDesktopBridge.setWindowAcrylic(
      enabled: settings.liquidGlassEnabled,
      darkMode: darkMode,
    );
  }

  void _attachWindowsDesktopEvents() {
    _desktopEventSub?.cancel();
    _desktopEventSub = WindowsDesktopBridge.events.listen((ev) async {
      switch (ev.action) {
        case 'toggleConnect':
          await toggleConnect();
        case 'setMode':
          final mode = InboundTakeoverMode.fromString(ev.payload);
          await setTakeoverModeAndReconnectIfNeeded(mode);
        case 'setRoutingPreset':
          await setRoutingPreset(RoutingPreset.fromString(ev.payload));
        case 'selectTrayItem':
          await _handleWindowsTraySelection(ev.payload);
        case 'deepLink':
          await handleIncomingDeepLink(ev.payload);
        case 'openLocalFile':
          await importLocalProfileFromPath(ev.payload);
        case 'requestExit':
          await exitWindowsAppCleanly();
        case 'powerPause':
          _handleOsSessionPowerState(awake: false);
        case 'powerResume':
          _handleOsSessionPowerState(awake: true);
        case 'windowMinimized':
          _handleBackgroundPaused();
        case 'windowRestored':
          _handleForegroundResumed();
      }
    });
  }

  void _syncWindowsTray({String? speedLine}) {
    if (!Platform.isWindows) return;
    final now = DateTime.now();
    final vpnState = state.connectionState;
    final connected = vpnState == VpnConnectionState.connected;
    final statusName = switch (vpnState) {
      VpnConnectionState.connected => 'connected',
      VpnConnectionState.connecting => 'connecting',
      _ => 'disconnected',
    };
    if (speedLine != null &&
        statusName == _lastTrayStatus &&
        now.difference(_lastTraySyncAt) < const Duration(seconds: 3)) {
      return;
    }
    final settings = state.data.settings;
    final mode = settings.takeoverMode;
    final port = settings.mixedPort;
    final allowLan = settings.allowLan;
    final node = state.activeDisplayNodeName;
    final tip = switch (vpnState) {
      VpnConnectionState.connected =>
        '${trArgs('AXIOM · Connected ({mode} · mixed:{port})', {'mode': mode.shortLabel, 'port': port})}\n$node${speedLine != null ? '\n$speedLine' : ''}',
      VpnConnectionState.connecting => trArgs(
          'AXIOM · Connecting ({mode} · mixed:{port})',
          {'mode': mode.shortLabel, 'port': port},
        ),
      _ => trArgs(
          'AXIOM · Disconnected ({mode} · mixed:{port})',
          {'mode': mode.shortLabel, 'port': port},
        ),
    };
    if (tip == _lastTrayTooltip &&
        statusName == _lastTrayStatus &&
        speedLine != null) {
      return;
    }
    _lastTrayTooltip = tip;
    _lastTrayStatus = statusName;
    _lastTraySyncAt = now;
    final trayGroups = speedLine == null ? _buildWindowsTrayGroups() : null;
    unawaited(
      WindowsDesktopBridge.updateTrayStatus(
        connected: connected,
        status: statusName,
        mode: mode.name,
        tooltip: tip,
        mixedPort: port,
        allowLan: allowLan,
        routingPreset: state.data.routing.preset.name,
        isFullProfile: state.connectionGroup.isFullProfile,
        tunServiceRunning: state.windowsTunServiceRunning,
        trayGroups: trayGroups,
      ),
    );
  }

  List<Map<String, dynamic>> _buildWindowsTrayGroups() {
    final group = state.connectionGroup;
    if (group.isFullProfile) {
      final structure = ProfileStructureParser.parse(group);
      final selectable = structure.policyGroups
          .where((pg) => pg.isSelectable && pg.members.isNotEmpty)
          .take(10)
          .toList();
      if (selectable.isEmpty) return const [];
      final liveByGroup = {
        for (final g in state.proxyGroups) g.name: g.now,
      };
      return [
        for (final pg in selectable)
          {
            'title': pg.name,
            'items': [
              for (final m in pg.members.take(35))
                {
                  'label': m,
                  'payload': 'group:${pg.name}\t$m',
                  'checked': (liveByGroup[pg.name] ??
                          group.selectedGroupOverrides[pg.name] ??
                          pg.defaultMember) ==
                      m,
                },
            ],
          },
      ];
    }

    final nodes = state.connectionGroupNodes;
    if (nodes.isEmpty) return const [];
    final selMode = state.effectiveNodeSelectionMode;
    final activeId = state.activeNode?.id;
    final items = <Map<String, dynamic>>[
      {
        'label': tr('Auto'),
        'payload': '__mode_auto__',
        'checked': selMode == NodeSelectionMode.auto,
      },
      {
        'label': tr('Smart'),
        'payload': '__mode_smart__',
        'checked': selMode == NodeSelectionMode.smart,
      },
      {'separator': true},
      for (final n in nodes.take(35))
        {
          'label': (n.latencyMs != null && n.latencyMs! > 0)
              ? '${n.name}  (${n.latencyMs}ms)'
              : ((n.tcpPingMs != null && n.tcpPingMs! > 0)
                  ? '${n.name}  (${n.tcpPingMs}ms)'
                  : n.name),
          'payload': 'node:${n.id}',
          'checked': selMode != NodeSelectionMode.auto && activeId == n.id,
        },
    ];
    return [
      {'title': '', 'items': items},
    ];
  }

  Future<void> _handleWindowsTraySelection(String payload) async {
    if (payload == '__mode_auto__') {
      await setNodeSelectionMode(NodeSelectionMode.auto);
      _syncWindowsTray();
      return;
    }
    if (payload == '__mode_smart__') {
      await setNodeSelectionMode(NodeSelectionMode.smart);
      _syncWindowsTray();
      return;
    }
    if (payload.startsWith('node:')) {
      await selectNode(payload.substring(5));
      _syncWindowsTray();
      return;
    }
    if (payload.startsWith('group:')) {
      final rest = payload.substring(6);
      final tab = rest.indexOf('\t');
      if (tab > 0) {
        await selectClashGroupProxy(
          rest.substring(0, tab),
          rest.substring(tab + 1),
        );
        _syncWindowsTray();
      }
    }
  }

  ProxyCoreAdapter _createCoreAdapter(CoreEngineType _) {
    return SingBoxCoreAdapter()..ensureAndroidEventStreamAttached();
  }

  @visibleForTesting
  void attachTestAdapter(ProxyCoreAdapter adapter) {
    _coreAdapter = adapter;
    _attachCoreStreams();
  }

  void _attachCoreStreams() {
    _stateSub?.cancel();
    _bootstrapLogSub?.cancel();
    final adapter = _coreAdapter;
    if (adapter == null) return;

    _stateSub = adapter.stateStream.listen((vpnState) {
      if (_connectCancelled &&
          (vpnState == VpnConnectionState.connected ||
              vpnState == VpnConnectionState.connecting)) {
        return;
      }
      state = state.copyWith(connectionState: vpnState);
      if (vpnState == VpnConnectionState.disconnected) {
        _runningGroupId = null;
        _activeProbePort = null;
        _resetSessionTrafficCounters();
        _detachTelemetryStreams();
        _stopSmartPatrolTimer();
        _cancelExitIpProbe();
        _cancelUnlockProbe();
        _trafficStats?.resetSessionTracking();
        unawaited(_trafficStats?.flush());
        state = state.copyWith(
          traffic: const TrafficSnapshot(),
          connections: const [],
          proxyGroups: const [],
          clearExitIp: true,
          isProbingExitIp: false,
          clearExitIpError: true,
          clearUnlockResults: true,
          isProbingUnlocks: false,
        );
      }
      _syncWindowsTray();
    });

    _bootstrapLogSub = adapter.bootstrapLogStream.listen(_appendLog);
  }

  Future<void> _reattachRunningAndroidVpnSession() async {
    final session = await SingBoxCoreAdapter.getAndroidActiveVpnSession();
    if (session == null ||
        session.state != 'connected' ||
        session.clashApiPort <= 0) {
      return;
    }
    _clashApi?.close();
    _clashApi = ClashApiClient(
      port: session.clashApiPort,
      secret: session.clashSecret,
    );
    _runningGroupId = session.groupId.isNotEmpty
        ? session.groupId
        : state.activeGroup.id;
    _activeProbePort = session.probePort > 0 ? session.probePort : null;
    await _pullAndroidRecentVpnLogs();
    await _syncAndroidTailscaleAuthUrl();
    if (_isAppForeground &&
        state.connectionState == VpnConnectionState.connected) {
      unawaited(_attachTelemetryStreams());
      _syncSmartPatrolTimer();
    }
  }

  Future<void> _pullAndroidRecentVpnLogs() async {
    if (!Platform.isAndroid) return;
    final entries = await SingBoxCoreAdapter.getAndroidRecentVpnLogs();
    if (entries.isEmpty) return;
    for (final e in entries) {
      final key = '${e.timestamp.millisecondsSinceEpoch}|${e.message}';
      if (_ingestedNativeLogKeys.add(key)) {
        if (_ingestedNativeLogKeys.length > 600) {
          _ingestedNativeLogKeys.remove(_ingestedNativeLogKeys.first);
        }
        _appendLog(e);
      }
    }
  }

  void _appendLog(CoreLogEntry entry) {
    _logRingBuffer.addLast(entry);
    while (_logRingBuffer.length > 500) {
      _logRingBuffer.removeFirst();
    }

    // Extract failed/rejected connection events regardless of whether Monitor tab is currently open
    final failed = FailedConnectionParser.tryParse(entry);
    if (failed != null) {
      _recordFailedConnection(failed);
    }

    // Track interactive Tailscale / Headscale authentication URL & completion
    if (state.data.settings.tailscale.enabled) {
      final tsAuthUrl = TailscaleConfig.extractAuthUrlFromLog(entry.message);
      if (tsAuthUrl != null && tsAuthUrl != state.tailscaleAuthUrl) {
        state = state.copyWith(
          tailscaleAuthUrl: tsAuthUrl,
          tailscaleConnected: false,
        );
      } else if (TailscaleConfig.isTailscaleAuthenticatedLog(entry.message)) {
        if (state.tailscaleAuthUrl != null || !state.tailscaleConnected) {
          state = state.copyWith(
            clearTailscaleAuthUrl: true,
            tailscaleConnected: true,
          );
        }
      }
    }

    // Only publish log list to UI state when the monitor screen is actually open (throttled to 4 Hz)
    if (_monitorScreenWatchers <= 0) return;
    _logFlushTimer ??= Timer(const Duration(milliseconds: 250), () {
      _logFlushTimer = null;
      if (_monitorScreenWatchers > 0) {
        _flushLogsNow();
      }
    });
  }

  void _recordFailedConnection(FailedConnectionRecord record) {
    if (_failedRingBuffer.isNotEmpty) {
      final last = _failedRingBuffer.last;
      if (last.dedupeKey == record.dedupeKey &&
          record.timestamp.difference(last.timestamp).inSeconds.abs() <= 15) {
        _failedRingBuffer[_failedRingBuffer.length - 1] = last.copyWith(
          timestamp: record.timestamp,
          repeatCount: last.repeatCount + 1,
          rawDetail: record.rawDetail,
        );
        _scheduleFailedConnectionsFlush();
        return;
      }
    }
    _failedRingBuffer.add(record);
    while (_failedRingBuffer.length > 150) {
      _failedRingBuffer.removeAt(0);
    }
    _scheduleFailedConnectionsFlush();
  }

  void _scheduleFailedConnectionsFlush() {
    if (_monitorScreenWatchers <= 0) return;
    _failedFlushTimer ??= Timer(const Duration(milliseconds: 250), () {
      _failedFlushTimer = null;
      if (_monitorScreenWatchers > 0) {
        _flushFailedConnectionsNow();
      }
    });
  }

  void _flushFailedConnectionsNow() {
    _failedFlushTimer?.cancel();
    _failedFlushTimer = null;
    state = state.copyWith(
      failedConnections: List<FailedConnectionRecord>.unmodifiable(
        _failedRingBuffer,
      ),
    );
  }

  void clearFailedConnections() {
    _failedRingBuffer.clear();
    _failedFlushTimer?.cancel();
    _failedFlushTimer = null;
    state = state.copyWith(failedConnections: const []);
  }

  void _flushLogsNow() {
    _logFlushTimer?.cancel();
    _logFlushTimer = null;
    state = state.copyWith(
      logs: List<CoreLogEntry>.unmodifiable(_logRingBuffer),
    );
  }

  Future<void> _persist(
    AppDataSnapshot nextData, {
    bool immediate = false,
    bool skipWebDavAutoSync = false,
  }) async {
    final prevData = state.data;
    state = state.copyWith(data: nextData);
    final repo = _repository;
    if (repo == null) return;
    if (immediate) {
      try {
        await repo.save(nextData);
      } catch (_) {
        state = state.copyWith(data: prevData);
        rethrow;
      }
    } else {
      unawaited(repo.saveDebounced(nextData));
    }
    if (!skipWebDavAutoSync &&
        nextData.settings.webdavAutoSync &&
        nextData.settings.hasWebDavConfigured) {
      _scheduleWebDavAutoSync();
    }
  }

  void _scheduleWebDavAutoSync() {
    _webdavAutoSyncTimer?.cancel();
    _webdavAutoSyncTimer = Timer(const Duration(seconds: 8), () async {
      _webdavAutoSyncTimer = null;
      final s = state.data.settings;
      if (!s.webdavAutoSync || !s.hasWebDavConfigured || state.isSyncingWebDav) {
        return;
      }
      try {
        await uploadBackupToWebDav(silent: true);
      } catch (_) {}
    });
  }

  // ==================== Connection Control ====================

  Future<void> toggleConnect() async {
    if (state.connectionState.isActive) {
      await disconnect();
    } else {
      await connect();
    }
  }

  Future<void> connect({bool isAutoResume = false}) async {
    if (!isAutoResume) {
      _smartAutoStop.recordManualConnect(_lastPhysicalNetwork.networkKey);
    }
    if (_connectInFlight != null) {
      return _connectInFlight!;
    }
    _connectCancelled = false;
    final epoch = ++_connectSessionEpoch;
    final fut = _connectSerialized(epoch);
    _connectInFlight = fut;
    try {
      await fut;
    } finally {
      if (identical(_connectInFlight, fut)) {
        _connectInFlight = null;
      }
    }
  }

  static bool _shouldUseBackgroundCompileIsolate() {
    // Under Flutter's FakeAsync widget-test binding, real OS Isolates execute outside
    // the fake clock zone. Run inline during widget tests, and in a real background
    // Isolate in production and standalone Dart VM tests.
    final bindingName = WidgetsBinding.instance.runtimeType.toString();
    if (bindingName.contains('TestWidgetsFlutterBinding') ||
        bindingName.contains('AutomatedTestWidgetsFlutterBinding') ||
        bindingName.contains('LiveTestWidgetsFlutterBinding')) {
      return false;
    }
    return true;
  }

  @visibleForTesting
  static Future<CompiledConfigPayload> compileConfigInBackgroundIsolate(
    BackgroundCompileJob job,
  ) {
    return Isolate.run(() => executeBackgroundCompileJob(job));
  }

  Future<void> _connectSerialized(int sessionEpoch) async {
    state = state.copyWith(
      clearError: true,
      clearTailscaleAuthUrl: true,
      tailscaleConnected: false,
    );
    final adapter = _coreAdapter;
    if (adapter == null || !_isSessionEpochCurrent(sessionEpoch)) return;

    try {
      final group = state.connectionGroup;
      final settings = state.data.settings;
      final routing = state.data.routing;
      final rulesetPaths = _rulesetPaths ?? const RulesetPaths();

      final clashSecret = generateId('sec');
      final includeTun = settings.takeoverMode == InboundTakeoverMode.tun;
      final isAndroid = Platform.isAndroid;
      final probePort = await _allocateFreeLoopbackPort(
        avoidPorts: {settings.mixedPort, settings.clashApiPort},
      );
      if (!_isSessionEpochCurrent(sessionEpoch)) return;

      final bool isFullProfileJob = group.isFullProfile &&
          group.rawContent != null &&
          group.rawContent!.trim().isNotEmpty;
      ProxyNode? activeNode;
      if (!isFullProfileJob) {
        activeNode = state.activeNode;
        if (activeNode == null) {
          state = state.copyWith(
            lastError: tr(
              'No nodes in current group; please import a subscription or add a node',
            ),
          );
          return;
        }
      }

      final useAutoFastest = state.isAutoFastestSelected;
      final displayName = isFullProfileJob
          ? state.activeDisplayNodeName
          : (useAutoFastest ? tr('Auto (Lowest Latency)') : activeNode!.name);

      final compileJob = BackgroundCompileJob(
        group: group,
        isFullProfileJob: isFullProfileJob,
        activeNode: activeNode,
        allNodes: state.data.nodes,
        groupNodes: state.connectionGroupNodes,
        routing: routing,
        settings: settings,
        rulesetPaths: rulesetPaths,
        clashSecret: clashSecret,
        includeTun: includeTun,
        isAndroid: isAndroid,
        useAutoFastest: useAutoFastest,
        probePort: probePort,
      );

      final payload = _shouldUseBackgroundCompileIsolate()
          ? await Isolate.run(() => executeBackgroundCompileJob(compileJob))
          : executeBackgroundCompileJob(compileJob);

      if (!_isSessionEpochCurrent(sessionEpoch)) return;
      state = state.copyWith(lastCompiledConfigJson: payload.configJson);

      _appendLog(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'info',
          message: trArgs(
            'Starting {core} ({mode}) -> {node}',
            {
              'core': adapter.displayName,
              'mode': group.profileMode.displayName,
              'node': displayName,
            },
          ),
        ),
      );

      await adapter.start(
        CoreStartRequest(
          configJson: payload.configJson,
          clashApiPort: payload.clashApiPort,
          clashSecret: payload.clashSecret,
          mixedPort: payload.mixedPort,
          probePort: payload.probePort,
          groupId: group.id,
          takeoverMode: settings.takeoverMode,
          perAppConfig: routing.perAppConfig,
          nodeDisplayName: displayName,
        ),
      );

      // If user clicked Disconnect while adapter.start() was probing, immediately roll back!
      if (!_isSessionEpochCurrent(sessionEpoch)) {
        await adapter.stop();
        state = state.copyWith(connectionState: VpnConnectionState.disconnected);
        _syncWindowsTray();
        return;
      }

      _clashApi?.close();
      _clashApi = ClashApiClient(
        port: payload.clashApiPort,
        secret: payload.clashSecret,
      );
      _runningGroupId = group.id;
      _activeProbePort = payload.probePort > 0 ? payload.probePort : null;
      _resetSessionTrafficCounters();
      _trafficStats?.resetSessionTracking();
      _smartFailover.reset();
      _smartFailover.markSwitched();
      state = state.copyWith(
        traffic: const TrafficSnapshot(),
        clearExitIp: true,
        isProbingExitIp: false,
        clearExitIpError: true,
        clearUnlockResults: true,
        isProbingUnlocks: false,
      );
      _syncWindowsTray();
      final apiAlreadyVerified =
          adapter is SingBoxCoreAdapter && adapter.lastStartControlApiReady;
      unawaited(
        _attachTelemetryStreams(alreadyVerifiedReady: apiAlreadyVerified),
      );
      _syncSmartPatrolTimer();
      _scheduleAutoUpdateOnConnected();
    } on WindowsUacRequiredException {
      if (!_isSessionEpochCurrent(sessionEpoch)) return;
      _appendLog(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'warn',
          message: tr(
            'TUN adapter requires Administrator privileges; requesting Windows UAC elevation...',
          ),
        ),
      );
      final relaunched = await WindowsDesktopBridge.relaunchAsAdmin();
      if (!relaunched && _isSessionEpochCurrent(sessionEpoch)) {
        state = state.copyWith(
          connectionState: VpnConnectionState.disconnected,
          lastError: tr(
            'UAC elevation cancelled; you can switch to System Proxy mode to connect without Administrator privileges',
          ),
        );
        _syncWindowsTray();
      }
    } catch (e) {
      if (!_isSessionEpochCurrent(sessionEpoch)) return;
      state = state.copyWith(
        connectionState: VpnConnectionState.error,
        lastError: e.toString(),
      );
      _syncWindowsTray();
      _appendLog(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'error',
          message: trArgs('Startup failed: {err}', {'err': e}),
        ),
      );
    }
  }

  Future<void> disconnect({bool isAutoPause = false}) async {
    if (!isAutoPause) {
      _smartAutoStop.recordManualDisconnect();
    }
    _connectCancelled = true;
    ++_connectSessionEpoch;
    _connectInFlight = null;

    final prevApi = _clashApi;
    if (prevApi != null && _trafficStats != null) {
      try {
        final finalConns = await prevApi
            .fetchConnectionsSnapshot()
            .timeout(const Duration(milliseconds: 500));
        _ingestUsageConnections(finalConns);
      } catch (_) {}
    }
    _runningGroupId = null;
    _activeProbePort = null;
    _resetSessionTrafficCounters();
    _detachTelemetryStreams();
    _stopSmartPatrolTimer();
    _cancelExitIpProbe();
    _cancelUnlockProbe();
    _trafficStats?.resetSessionTracking();
    unawaited(_trafficStats?.flush());
    _clashApi?.close();
    _clashApi = null;
    await _coreAdapter?.stop();
    state = state.copyWith(
      connectionState: VpnConnectionState.disconnected,
      traffic: const TrafficSnapshot(),
      connections: const [],
      proxyGroups: const [],
      clearExitIp: true,
      isProbingExitIp: false,
      clearExitIpError: true,
      clearUnlockResults: true,
      isProbingUnlocks: false,
      clearTailscaleAuthUrl: true,
      tailscaleConnected: false,
    );
    _lastTrayTooltip = '';
    _lastTrayStatus = '';
    _syncWindowsTray();
  }

  Future<void> _attachTelemetryStreams({
    bool alreadyVerifiedReady = false,
  }) async {
    _detachTelemetryStreams();
    final gen = ++_telemetryGen;
    final api = _clashApi;
    if (api == null || !_isAppForeground) return;

    bool ready = alreadyVerifiedReady;
    if (!ready) {
      // Wait up to 3s for Clash API controller to become responsive
      for (int i = 0; i < 10; i++) {
        if (await api.ping()) {
          ready = true;
          break;
        }
        if (gen != _telemetryGen || !_isAppForeground) return;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    if (gen != _telemetryGen || !_isAppForeground) return;
    if (!ready) {
      _appendLog(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'warn',
          message: tr(
            'Clash API controller did not respond yet (expected in mock mode or without libbox.aar)',
          ),
        ),
      );
      // Bounded background retry when local tunnel started with degraded telemetry API
      Future<void>.delayed(const Duration(seconds: 4), () {
        if (gen == _telemetryGen &&
            _isAppForeground &&
            state.connectionState == VpnConnectionState.connected &&
            _trafficSub == null) {
          unawaited(_attachTelemetryStreams());
        }
      });
      return;
    }

    // Load proxy groups & calibrate authoritative session traffic counters immediately
    try {
      final groups = await api.getProxyGroups();
      if (gen != _telemetryGen || !_isAppForeground) return;
      state = state.copyWith(proxyGroups: groups);
      unawaited(
        SingBoxCoreAdapter.updateAndroidActiveNodeName(
          state.activeDisplayNodeName,
        ),
      );
    } catch (_) {}

    try {
      final snap = await api.fetchConnectionsSnapshotWithTotals();
      if (gen != _telemetryGen || !_isAppForeground) return;
      if (snap.connections.isNotEmpty) {
        _ingestUsageConnections(snap.connections);
      }
      if (snap.totalUp != null && snap.totalDown != null) {
        _applyAuthoritativeKernelTotals(snap.totalUp!, snap.totalDown!);
      }
    } catch (_) {}

    if (gen != _telemetryGen || !_isAppForeground) return;

    // Trigger racing Exit IP & Service Unlock probes ~0.9s after tunnel is up or foreground resumes
    final selectedUnlockSvcs = UnlockServiceId.resolveSelected(
      state.data.settings.unlockCheckServices,
    );
    final needsExitIp = state.exitIp == null && !state.isProbingExitIp;
    final hasIncompleteUnlocks = selectedUnlockSvcs.any((svc) {
      final r = state.unlockResults[svc];
      return r == null || r.status == UnlockStatus.probing;
    });
    if (needsExitIp) {
      scheduleExitIpRefresh(
        delay: const Duration(milliseconds: 900),
        includeUnlocks: hasIncompleteUnlocks && !state.isProbingUnlocks,
      );
    } else if (hasIncompleteUnlocks && !state.isProbingUnlocks) {
      scheduleUnlockCheckRefresh(delay: const Duration(milliseconds: 900));
    }
    _syncSmartPatrolTimer();
    _startUsageSampleTimer();

    _trafficSub = api.watchTraffic().listen(
      (pair) {
        if (!_isAppForeground) return;
        if (pair.$1 > 0 || pair.$2 > 0) {
          _pendingUsageDeltaSample = true;
        }
        final now = DateTime.now();
        final prevTick = _lastTrafficRateTickAt;
        _lastTrafficRateTickAt = now;
        final dtSec = prevTick == null
            ? 1.0
            : (now.difference(prevTick).inMilliseconds / 1000.0)
                .clamp(0.15, 2.5);
        _interpolatedDeltaUp += (pair.$1 * dtSec).round();
        _interpolatedDeltaDown += (pair.$2 * dtSec).round();

        final prev = state.traffic;
        final nextTotalUp = _authoritativeSessionUp + _interpolatedDeltaUp;
        final nextTotalDown =
            _authoritativeSessionDown + _interpolatedDeltaDown;
        final rateChanged =
            pair.$1 != prev.upBytesPerSec || pair.$2 != prev.downBytesPerSec;

        // Skip state emit completely when idle (0 B/s -> 0 B/s) so UI & GPU stay 100% still!
        if (rateChanged || pair.$1 > 0 || pair.$2 > 0) {
          state = state.copyWith(
            traffic: prev.copyWith(
              upBytesPerSec: pair.$1,
              downBytesPerSec: pair.$2,
              totalUpBytes: nextTotalUp,
              totalDownBytes: nextTotalDown,
            ),
          );
        }

        // Note: Android notification is driven natively by libbox CommandClient (gated by SCREEN_OFF),
        // so Dart makes ZERO per-second MethodChannel/startService calls on Android!
        if (Platform.isWindows) {
          final speedStr =
              '↑ ${formatSpeed(pair.$1)}  ↓ ${formatSpeed(pair.$2)}';
          _syncWindowsTray(speedLine: speedStr);
        }
      },
      onError: (_) {},
    );

    if (_monitorScreenWatchers > 0) {
      _syncMonitorStreamsOnly();
    } else if (_needsAndroidInteractiveTailscaleLogStream) {
      _coreLogSub ??= api
          .watchLogs(level: 'info')
          .listen(_appendLog, onError: (_) {});
    }
  }

  void _syncMonitorStreamsOnly() {
    final api = _clashApi;
    if (api == null ||
        !_isAppForeground ||
        _monitorScreenWatchers <= 0 ||
        state.connectionState != VpnConnectionState.connected) {
      return;
    }

    // On Windows, SingBoxCoreAdapter already forwards child process stdout logs,
    // so only subscribe to WS /logs on Android (or external cores) to avoid 2x duplicate logs!
    if (!Platform.isWindows) {
      _coreLogSub ??= api
          .watchLogs(level: state.data.settings.logLevel)
          .listen(_appendLog, onError: (_) {});
    }

    _connSub ??= api.watchConnections(intervalMs: 2000).listen(
      (snap) {
        if (!_isAppForeground || _monitorScreenWatchers <= 0) return;
        _pendingUsageDeltaSample = false;
        _ingestUsageConnections(snap.connections);
        _applyAuthoritativeKernelTotals(snap.totalUp, snap.totalDown);
        state = state.copyWith(
          connections: snap.connections,
          traffic: state.traffic.copyWith(
            totalUpBytes: _authoritativeSessionUp,
            totalDownBytes: _authoritativeSessionDown,
          ),
        );
      },
      onError: (_) {},
    );
  }

  void _detachTelemetryStreams() {
    _telemetryGen++;
    _trafficSub?.cancel();
    _trafficSub = null;
    _coreLogSub?.cancel();
    _coreLogSub = null;
    _connSub?.cancel();
    _connSub = null;
    _usageSampleTimer?.cancel();
    _usageSampleTimer = null;
    _pendingUsageDeltaSample = false;
  }

  void _startUsageSampleTimer() {
    _usageSampleTimer?.cancel();
    _pendingUsageDeltaSample = true;
    _usageSampleTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_pollUsageConnectionsIfActive()),
    );
  }

  Future<void> _pollUsageConnectionsIfActive() async {
    if (_usageSampleInFlight ||
        !_pendingUsageDeltaSample ||
        !_isAppForeground ||
        _monitorScreenWatchers > 0 ||
        state.connectionState != VpnConnectionState.connected) {
      return;
    }
    final api = _clashApi;
    if (api == null) return;
    _usageSampleInFlight = true;
    _pendingUsageDeltaSample = false;
    try {
      final snap = await api.fetchConnectionsSnapshotWithTotals();
      if (_isAppForeground &&
          state.connectionState == VpnConnectionState.connected) {
        _ingestUsageConnections(snap.connections);
        if (snap.totalUp != null && snap.totalDown != null) {
          _applyAuthoritativeKernelTotals(snap.totalUp!, snap.totalDown!);
        }
      }
    } finally {
      _usageSampleInFlight = false;
    }
  }

  void _ingestUsageConnections(List<ActiveConnection> connections) {
    final tracker = _trafficStats;
    if (tracker == null || connections.isEmpty) return;
    final nodesByTag = <String, String>{
      for (final n in state.data.nodes)
        n.tag: NodeDisplayCleaner.clean(n).fullCleanTitle,
    };
    final changed = tracker.ingestConnectionsSnapshot(
      connections,
      resolveNodeLabel: (conn) {
        if (conn.chains.isNotEmpty) {
          final leaf = conn.chains.first.trim();
          if (leaf.isNotEmpty) {
            return nodesByTag[leaf] ?? leaf;
          }
        }
        return state.activeDisplayNodeName;
      },
    );
    if (changed) {
      state = state.copyWith(trafficStatsRevision: tracker.revision);
    }
  }

  TrafficPeriodReport getTrafficUsageReport(TrafficStatsPeriod period) {
    return _trafficStats?.buildReport(period) ??
        TrafficPeriodReport(period: period);
  }

  Future<void> clearTrafficUsageStats() async {
    final tracker = _trafficStats;
    if (tracker == null) return;
    await tracker.clearAll();
    state = state.copyWith(trafficStatsRevision: tracker.revision);
  }

  // ==================== Exit IP, Smart Failover & Chain Diagnostics ====================

  void _cancelExitIpProbe({bool resetState = true}) {
    _exitIpDelayTimer?.cancel();
    _exitIpDelayTimer = null;
    _exitIpProbeGen++;
    if (resetState && state.isProbingExitIp) {
      state = state.copyWith(isProbingExitIp: false);
    }
  }

  void _cancelUnlockProbe({bool resetState = true}) {
    _unlockDelayTimer?.cancel();
    _unlockDelayTimer = null;
    _unlockProbeGen++;
    if (resetState) {
      final hadProbingEntries = state.unlockResults.values.any(
        (r) => r.status == UnlockStatus.probing,
      );
      if (state.isProbingUnlocks || hadProbingEntries) {
        final cleaned = <UnlockServiceId, ServiceUnlockResult>{
          for (final e in state.unlockResults.entries)
            if (e.value.status != UnlockStatus.probing) e.key: e.value,
        };
        state = state.copyWith(
          unlockResults: cleaned,
          isProbingUnlocks: false,
        );
      }
    }
  }

  /// Schedules a multi-source racing Exit IP probe through the active local mixed proxy.
  /// Passing [delay] = ~900ms lets the new route/node settle before probing.
  void scheduleExitIpRefresh({
    Duration delay = const Duration(milliseconds: 900),
    bool includeUnlocks = true,
    bool clearPrevious = false,
    bool userInitiated = false,
  }) {
    if (userInitiated && (!_isWindowForeground || !_isOsSessionAwake)) {
      _isWindowForeground = true;
      _isOsSessionAwake = true;
      _syncEffectiveForegroundState();
    }
    _cancelExitIpProbe(resetState: false);
    if (clearPrevious) {
      state = state.copyWith(
        clearExitIp: true,
        clearExitIpError: true,
        isProbingExitIp: false,
        clearUnlockResults: includeUnlocks,
        isProbingUnlocks: includeUnlocks ? false : state.isProbingUnlocks,
      );
    }
    if (includeUnlocks) {
      scheduleUnlockCheckRefresh(
        delay: delay <= Duration.zero
            ? Duration.zero
            : delay + const Duration(milliseconds: 150),
        userInitiated: userInitiated,
      );
    }
    if (state.connectionState != VpnConnectionState.connected ||
        !_isAppForeground) {
      if (state.isProbingExitIp) {
        state = state.copyWith(isProbingExitIp: false);
      }
      return;
    }
    final gen = ++_exitIpProbeGen;
    state = state.copyWith(isProbingExitIp: true, clearExitIpError: true);

    Future<void> runProbe() async {
      try {
        if (gen != _exitIpProbeGen ||
            state.connectionState != VpnConnectionState.connected ||
            !_isAppForeground) {
          return;
        }
        final port = (_activeProbePort != null && _activeProbePort! > 0)
            ? _activeProbePort!
            : state.data.settings.mixedPort;
        final info = await ExitIpProber.probeViaProxy(
          proxyPort: port,
          timeout: const Duration(seconds: 6),
        );
        if (gen != _exitIpProbeGen ||
            state.connectionState != VpnConnectionState.connected) {
          return;
        }
        if (info != null) {
          state = state.copyWith(
            exitIp: info,
            isProbingExitIp: false,
            clearExitIpError: true,
          );
        } else {
          state = state.copyWith(
            isProbingExitIp: false,
            exitIpError: tr('Probe failed'),
          );
        }
      } finally {
        if (gen == _exitIpProbeGen && state.isProbingExitIp) {
          state = state.copyWith(isProbingExitIp: false);
        }
      }
    }

    if (delay <= Duration.zero) {
      unawaited(runProbe());
    } else {
      _exitIpDelayTimer = Timer(delay, () {
        _exitIpDelayTimer = null;
        unawaited(runProbe());
      });
    }
  }

  /// User-triggered immediate Exit IP refresh on Dashboard tap.
  Future<void> refreshExitIp() async {
    final selectedSvcs = UnlockServiceId.resolveSelected(
      state.data.settings.unlockCheckServices,
    );
    final hasIncompleteUnlocks = selectedSvcs.any((svc) {
      final r = state.unlockResults[svc];
      return r == null || r.status == UnlockStatus.probing;
    });
    scheduleExitIpRefresh(
      delay: Duration.zero,
      includeUnlocks: hasIncompleteUnlocks && !state.isProbingUnlocks,
      userInitiated: true,
    );
  }

  /// User-triggered immediate Exit IP + Service Unlock refresh.
  Future<void> refreshExitAndUnlocks() async {
    scheduleExitIpRefresh(
      delay: Duration.zero,
      includeUnlocks: true,
      userInitiated: true,
    );
  }

  /// Resolves the concrete leaf outbound node name handling [service] by combining
  /// live Clash API `/connections` socket chain attribution with split-route simulation
  /// and `/proxies` recursive group unwinding (`auto_fastest`, `urltest`, `select`).
  static String resolveConcreteNodeForUnlockService({
    required UnlockServiceId service,
    required AppUiState uiState,
    String? observedLeafTag,
    List<ProxyGroupStatus>? liveProxyGroups,
  }) {
    final group = uiState.activeGroup;
    final allNodes = uiState.data.nodes;
    final nodesByTag = <String, ProxyNode>{
      for (final n in allNodes) n.tag: n,
    };
    final nodesByName = <String, ProxyNode>{
      for (final n in allNodes) n.name: n,
    };
    final groups = liveProxyGroups ?? uiState.proxyGroups;
    final liveGroupMap = <String, ProxyGroupStatus>{
      for (final pg in groups) pg.name: pg,
    };
    final staticGroupMap = group.isFullProfile
        ? <String, StaticPolicyGroup>{
            for (final pg in ProfileStructureParser.parse(group).policyGroups)
              pg.name: pg,
          }
        : const <String, StaticPolicyGroup>{};

    String formatLeafOrUnwind(String raw) {
      String cursor = raw.trim();
      if (cursor.isEmpty) return '';
      final visited = <String>{};
      while (cursor.isNotEmpty && !visited.contains(cursor)) {
        visited.add(cursor);
        final low = cursor.toLowerCase();
        if (low == 'direct') return tr('Direct');
        if (low == 'block' || low == 'reject') return tr('Block');

        if (liveGroupMap.containsKey(cursor)) {
          final next = liveGroupMap[cursor]!.now.trim();
          if (next.isNotEmpty) {
            cursor = next;
            continue;
          }
          break;
        }
        if (staticGroupMap.containsKey(cursor)) {
          final sg = staticGroupMap[cursor]!;
          final next =
              (group.selectedGroupOverrides[cursor] ?? sg.defaultMember).trim();
          if (next.isNotEmpty) {
            cursor = next;
            continue;
          }
          break;
        }
        break;
      }

      final low = cursor.toLowerCase();
      if (low == 'direct') return tr('Direct');
      if (low == 'block' || low == 'reject') return tr('Block');
      if (low == 'proxy' || cursor == kAutoFastestOutboundTag) {
        final autoNow = liveGroupMap[kAutoFastestOutboundTag]?.now.trim() ?? '';
        if (autoNow.isNotEmpty && nodesByTag.containsKey(autoNow)) {
          return NodeDisplayCleaner.clean(nodesByTag[autoNow]!).fullCleanTitle;
        }
        if (uiState.activeNode != null) {
          return NodeDisplayCleaner.clean(uiState.activeNode!).fullCleanTitle;
        }
        return uiState.isAutoFastestSelected
            ? tr('Auto')
            : NodeDisplayCleaner.cleanRawLabel(uiState.activeDisplayNodeName);
      }

      final byTag = nodesByTag[cursor];
      if (byTag != null) {
        return NodeDisplayCleaner.clean(byTag).fullCleanTitle;
      }
      final byName = nodesByName[cursor];
      if (byName != null) {
        return NodeDisplayCleaner.clean(byName).fullCleanTitle;
      }
      return NodeDisplayCleaner.cleanRawLabel(cursor);
    }

    if (observedLeafTag != null && observedLeafTag.trim().isNotEmpty) {
      final lowObs = observedLeafTag.trim().toLowerCase();
      if (lowObs != 'dns-out') {
        final resolved = formatLeafOrUnwind(observedLeafTag);
        if (resolved.isNotEmpty) return resolved;
      }
    }

    final sim = RuleMatchSimulator.simulate(
      rawInput: service.canonicalProbeHost,
      routing: uiState.data.routing,
      activeGroup: group,
      allNodes: allNodes,
      activeNodeDisplayName: uiState.activeDisplayNodeName,
      tailscale: uiState.data.settings.tailscale,
      portOverride: 443,
      network: 'tcp',
      isAndroid: Platform.isAndroid,
    );

    return switch (sim.action) {
      RuleActionType.direct => tr('Direct'),
      RuleActionType.reject => tr('Block'),
      RuleActionType.specificNode => formatLeafOrUnwind(sim.outboundLabel),
      RuleActionType.proxy => group.isFullProfile
          ? formatLeafOrUnwind(sim.outboundLabel)
          : (uiState.isAutoFastestSelected
              ? formatLeafOrUnwind(kAutoFastestOutboundTag)
              : (uiState.activeNode != null
                  ? NodeDisplayCleaner.clean(uiState.activeNode!).fullCleanTitle
                  : formatLeafOrUnwind(sim.outboundLabel))),
    };
  }

  /// Schedules split-route-aware AI & streaming unlock checks via `mixedPort`.
  void scheduleUnlockCheckRefresh({
    Duration delay = const Duration(milliseconds: 1050),
    bool userInitiated = false,
  }) {
    if (userInitiated && (!_isWindowForeground || !_isOsSessionAwake)) {
      _isWindowForeground = true;
      _isOsSessionAwake = true;
      _syncEffectiveForegroundState();
    }
    _cancelUnlockProbe(resetState: false);
    final services = UnlockServiceId.resolveSelected(
      state.data.settings.unlockCheckServices,
    );
    if (services.isEmpty) {
      state = state.copyWith(
        clearUnlockResults: true,
        isProbingUnlocks: false,
      );
      return;
    }
    if (state.connectionState != VpnConnectionState.connected ||
        !_isAppForeground) {
      _cancelUnlockProbe(resetState: true);
      return;
    }

    final gen = ++_unlockProbeGen;
    final nowTs = DateTime.now();
    state = state.copyWith(
      unlockResults: {
        for (final svc in services)
          svc: ServiceUnlockResult(
            service: svc,
            status: UnlockStatus.probing,
            nodeName: resolveConcreteNodeForUnlockService(
              service: svc,
              uiState: state,
            ),
            probedAt: nowTs,
          ),
      },
      isProbingUnlocks: true,
    );

    Future<void> runUnlocks() async {
      try {
        if (gen != _unlockProbeGen ||
            state.connectionState != VpnConnectionState.connected ||
            !_isAppForeground) {
          return;
        }

        List<ProxyGroupStatus> freshGroups = state.proxyGroups;
        final api = _clashApi;
        if (api != null) {
          try {
            final fetched = await api
                .getProxyGroups()
                .timeout(const Duration(milliseconds: 1200));
            if (fetched.isNotEmpty) {
              freshGroups = fetched;
              if (gen == _unlockProbeGen &&
                  state.connectionState == VpnConnectionState.connected) {
                state = state.copyWith(proxyGroups: fetched);
              }
            }
          } catch (_) {}
        }

        final observedLeafByService = <UnlockServiceId, String>{};
        Future<void>? inflightConnSnap;

        Future<void> sampleLiveSockets() {
          final currentApi = _clashApi;
          if (currentApi == null) return Future<void>.value();
          if (inflightConnSnap != null) return inflightConnSnap!;
          final fut = Future<void>(() async {
            try {
              await Future<void>.delayed(const Duration(milliseconds: 18));
              final conns = await currentApi
                  .fetchConnectionsSnapshot()
                  .timeout(const Duration(milliseconds: 800));
              for (final conn in conns) {
                if (conn.chains.isEmpty) continue;
                final leaf = conn.chains.first.trim();
                if (leaf.isEmpty || leaf.toLowerCase() == 'dns-out') continue;
                for (final svc in services) {
                  if (svc.matchesProbedHost(conn.host)) {
                    observedLeafByService[svc] = leaf;
                  }
                }
              }
            } catch (_) {}
          }).whenComplete(() {
            inflightConnSnap = null;
          });
          inflightConnSnap = fut;
          return fut;
        }

        final mixedPort = state.data.settings.mixedPort;
        await ServiceUnlockProber.probeServices(
          services: services,
          proxyPort: mixedPort,
          onSocketConnected: (_, _) => sampleLiveSockets(),
          resolveNodeName: (svc) async {
            if (!observedLeafByService.containsKey(svc)) {
              await sampleLiveSockets();
            }
            return resolveConcreteNodeForUnlockService(
              service: svc,
              uiState: state,
              observedLeafTag: observedLeafByService[svc],
              liveProxyGroups: freshGroups,
            );
          },
          onEachResult: (res) {
            if (gen != _unlockProbeGen ||
                state.connectionState != VpnConnectionState.connected) {
              return;
            }
            final selectedSet =
                state.data.settings.unlockCheckServices.toSet();
            if (!selectedSet.contains(res.service.name)) return;
            state = state.copyWith(
              unlockResults: {
                ...state.unlockResults,
                res.service: res,
              },
            );
          },
        );
      } finally {
        if (gen == _unlockProbeGen) {
          final cleaned = <UnlockServiceId, ServiceUnlockResult>{
            for (final e in state.unlockResults.entries)
              if (e.value.status != UnlockStatus.probing) e.key: e.value,
          };
          state = state.copyWith(
            unlockResults: cleaned,
            isProbingUnlocks: false,
          );
        }
      }
    }

    if (delay <= Duration.zero) {
      unawaited(runUnlocks());
    } else {
      _unlockDelayTimer = Timer(delay, () {
        _unlockDelayTimer = null;
        unawaited(runUnlocks());
      });
    }
  }

  Future<void> setUnlockCheckServices(List<String> serviceKeys) async {
    final normalized = [
      for (final s in UnlockServiceId.resolveSelected(serviceKeys)) s.name,
    ];
    final prevSet = state.data.settings.unlockCheckServices.toSet();
    final nextSet = normalized.toSet();
    await _persist(
      state.data.copyWith(
        settings: state.data.settings.copyWith(
          unlockCheckServices: normalized,
        ),
      ),
      immediate: true,
    );

    final filteredResults = <UnlockServiceId, ServiceUnlockResult>{
      for (final e in state.unlockResults.entries)
        if (nextSet.contains(e.key.name)) e.key: e.value,
    };
    state = state.copyWith(
      unlockResults: filteredResults,
      isProbingUnlocks: normalized.isEmpty ? false : state.isProbingUnlocks,
    );

    // Incrementally probe only newly added services when already connected
    if (state.connectionState == VpnConnectionState.connected &&
        _isAppForeground) {
      final added = [
        for (final s in UnlockServiceId.resolveSelected(normalized))
          if (!prevSet.contains(s.name)) s,
      ];
      if (added.isNotEmpty) {
        final gen = _unlockProbeGen;
        final mixedPort = state.data.settings.mixedPort;
        final nowTs = DateTime.now();
        state = state.copyWith(
          unlockResults: {
            ...state.unlockResults,
            for (final svc in added)
              svc: ServiceUnlockResult(
                service: svc,
                status: UnlockStatus.probing,
                nodeName: resolveConcreteNodeForUnlockService(
                  service: svc,
                  uiState: state,
                ),
                probedAt: nowTs,
              ),
          },
        );
        for (final svc in added) {
          String? observedLeaf;
          Future<void> captureSingle() async {
            final api = _clashApi;
            if (api == null) return;
            try {
              final conns = await api
                  .fetchConnectionsSnapshot()
                  .timeout(const Duration(milliseconds: 800));
              for (final conn in conns) {
                if (conn.chains.isNotEmpty && svc.matchesProbedHost(conn.host)) {
                  observedLeaf = conn.chains.first.trim();
                  break;
                }
              }
            } catch (_) {}
          }

          unawaited(
            ServiceUnlockProber.probeSingle(
              service: svc,
              proxyPort: mixedPort,
              onSocketConnected: (_, _) => captureSingle(),
              resolveNodeName: (_) async {
                if (observedLeaf == null || observedLeaf!.isEmpty) {
                  await captureSingle();
                }
                return resolveConcreteNodeForUnlockService(
                  service: svc,
                  uiState: state,
                  observedLeafTag: observedLeaf,
                );
              },
            ).then((res) {
              if (gen != _unlockProbeGen ||
                  state.connectionState != VpnConnectionState.connected ||
                  !state.data.settings.unlockCheckServices.contains(svc.name)) {
                return;
              }
              state = state.copyWith(
                unlockResults: {
                  ...state.unlockResults,
                  svc: res,
                },
              );
            }).catchError((_) {
              if (gen != _unlockProbeGen ||
                  state.connectionState != VpnConnectionState.connected ||
                  !state.data.settings.unlockCheckServices.contains(svc.name)) {
                return;
              }
              state = state.copyWith(
                unlockResults: {
                  ...state.unlockResults,
                  svc: ServiceUnlockResult(
                    service: svc,
                    status: UnlockStatus.failed,
                    nodeName: resolveConcreteNodeForUnlockService(
                      service: svc,
                      uiState: state,
                    ),
                    probedAt: DateTime.now(),
                  ),
                },
              );
            }),
          );
        }
      }
    }
  }

  Future<void> toggleUnlockCheckService(UnlockServiceId service) async {
    final current = [...state.data.settings.unlockCheckServices];
    if (current.contains(service.name)) {
      current.remove(service.name);
    } else {
      current.add(service.name);
    }
    await setUnlockCheckServices(current);
  }

  Future<void> toggleDashboardNodesCollapsed() async {
    final next = !state.data.settings.dashboardNodesCollapsed;
    await updateSettings(
      state.data.settings.copyWith(dashboardNodesCollapsed: next),
    );
  }

  void _stopSmartPatrolTimer() {
    _smartPatrolTimer?.cancel();
    _smartPatrolTimer = null;
  }

  void _syncSmartPatrolTimer() {
    final shouldRun = state.connectionState == VpnConnectionState.connected &&
        _isAppForeground &&
        !state.connectionGroup.isFullProfile &&
        state.effectiveNodeSelectionMode == NodeSelectionMode.smart &&
        state.connectionGroupNodes.length >= 2 &&
        _clashApi != null;
    if (!shouldRun) {
      _stopSmartPatrolTimer();
      return;
    }
    _smartPatrolTimer ??= Timer.periodic(
      SmartFailoverTracker.patrolInterval,
      (_) => unawaited(_runSmartPatrolTick()),
    );
  }

  Future<void> _runSmartPatrolTick() async {
    if (_smartPatrolInFlight ||
        state.isTestingLatency ||
        !_isAppForeground ||
        state.connectionState != VpnConnectionState.connected ||
        state.connectionGroup.isFullProfile ||
        state.effectiveNodeSelectionMode != NodeSelectionMode.smart) {
      return;
    }
    final api = _clashApi;
    final current = state.activeNode;
    final groupNodes = state.connectionGroupNodes;
    if (api == null || current == null || groupNodes.length < 2) return;

    _smartPatrolInFlight = true;
    try {
      final groupId = state.connectionGroup.id;
      final testUrl = state.data.settings.urlTestUrl;
      final timeoutMs = state.data.settings.urlTestTimeoutMs.clamp(2500, 6000);

      final decision = await _smartFailover.evaluateTick(
        currentNode: current,
        groupNodes: groupNodes,
        urlTestNode: (node) => api.testOutboundDelay(
          outboundTag: node.tag,
          testUrl: testUrl,
          timeoutMs: timeoutMs,
        ),
        tcpPingNode: (node) => SpeedTester.tcpPing(
          node,
          timeout: const Duration(seconds: 2),
        ),
      );

      if (!decision.switched || decision.targetNode == null) return;
      _scheduleNodeHealthPersist();
      if (state.connectionState != VpnConnectionState.connected ||
          state.connectionGroup.id != groupId ||
          state.effectiveNodeSelectionMode != NodeSelectionMode.smart) {
        return;
      }

      final best = decision.targetNode!;
      try {
        await api.selectProxy('proxy', best.tag);
      } catch (_) {
        return;
      }

      final now = DateTime.now();
      final nextNodes = state.data.nodes.map((n) {
        if (n.id == best.id && decision.targetLatencyMs != null) {
          return n.copyWith(
            latencyMs: decision.targetLatencyMs,
            lastTestedAt: now,
          );
        }
        if (n.id == current.id && (decision.currentLatencyMs ?? 0) <= 0) {
          return n.copyWith(latencyMs: -1, lastTestedAt: now);
        }
        return n;
      }).toList();

      final nextSettings = state.data.settings.copyWith(
        connectionGroupId: best.groupId,
        selectedNodeId: best.id,
        nodeSelectionMode: NodeSelectionMode.smart,
      );

      final notice = (decision.currentLatencyMs ?? 0) <= 0
          ? trArgs(
              'Active node unreachable; switched to "{name}"',
              {'name': best.name},
            )
          : trArgs(
              'Switched to lower-latency node "{name}" ({ms}ms)',
              {'name': best.name, 'ms': decision.targetLatencyMs},
            );

      state = state.copyWith(
        data: state.data.copyWith(nodes: nextNodes, settings: nextSettings),
        lastNotice: notice,
      );
      unawaited(_repository?.saveDebounced(state.data));
      unawaited(SingBoxCoreAdapter.updateAndroidActiveNodeName(best.name));
      _syncWindowsTray();
      _appendLog(
        CoreLogEntry(
          timestamp: now,
          level: 'info',
          message: trArgs(
            'Smart failover: {reason} ({from} -> {to})',
            {
              'reason': decision.reason,
              'from': current.name,
              'to': best.name,
            },
          ),
        ),
      );
      scheduleExitIpRefresh(
        delay: const Duration(milliseconds: 900),
        clearPrevious: true,
      );
    } finally {
      _smartPatrolInFlight = false;
    }
  }

  /// Runs hop-by-hop connectivity & exit IP diagnostics for a chained proxy node.
  /// Works whether VPN is currently connected OR disconnected, on Android & Windows.
  Future<ChainDiagnosisReport> diagnoseChainNode(
    String chainedNodeId, {
    void Function(List<ChainHopDiagResult> progress)? onProgress,
  }) async {
    final byId = {for (final n in state.data.nodes) n.id: n};
    final target = byId[chainedNodeId];
    if (target == null) {
      return ChainDiagnosisReport(
        hops: const [],
        fatalError: tr('Chained node not found'),
      );
    }
    final chain = ChainProxyValidator.resolveChain(target, byId);
    if (chain.isEmpty) {
      return ChainDiagnosisReport(
        hops: const [],
        fatalError: tr('Failed to resolve proxy chain path'),
      );
    }

    final initial = ChainDiagnosticsRunner.initialResults(chain);
    onProgress?.call(initial);

    List<int> ports;
    try {
      ports = await ChainDiagnosticsRunner.allocateLoopbackPorts(
        chain.length + 1,
      );
    } catch (e) {
      return ChainDiagnosisReport(
        hops: initial,
        fatalError: trArgs(
          'Failed to allocate diagnostic ports: {err}',
          {'err': e},
        ),
      );
    }

    final diagApiPort = ports.first;
    final hopPorts = ports.sublist(1);
    final secret = generateId('diag');
    final compiled = SingBoxConfigCompiler.compileChainDiagnosticsConfig(
      chain: chain,
      allNodes: state.data.nodes,
      clashApiPort: diagApiPort,
      clashSecret: secret,
      hopMixedPorts: hopPorts,
      isAndroid: Platform.isAndroid,
    );
    final compactJson = jsonEncode(compiled.configMap);
    final testUrl = state.data.settings.urlTestUrl;
    final timeoutMs = state.data.settings.urlTestTimeoutMs.clamp(3000, 8000);

    if (Platform.isAndroid) {
      if (!state.androidLibboxAvailable) {
        return ChainDiagnosisReport(
          hops: initial,
          fatalError: tr(
            'Core engine unavailable on this device for hop-by-hop diagnostics',
          ),
        );
      }
      final startRes = await SingBoxCoreAdapter.startAndroidEphemeralCore(
        compactJson,
      );
      if (!startRes.ok) {
        return ChainDiagnosisReport(
          hops: initial,
          fatalError: trArgs(
            'Failed to start diagnostic core: {err}',
            {'err': startRes.error ?? tr('Unknown error')},
          ),
        );
      }
      final testApi = ClashApiClient(port: diagApiPort, secret: secret);
      try {
        bool ready = false;
        for (int i = 0; i < 25; i++) {
          if (await testApi.ping()) {
            ready = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        if (!ready) {
          return ChainDiagnosisReport(
            hops: initial,
            fatalError: tr('Diagnostic core startup timed out'),
          );
        }
        return await ChainDiagnosticsRunner.runHops(
          chain: chain,
          hopMixedPorts: hopPorts,
          clashApi: testApi,
          testUrl: testUrl,
          timeoutMs: timeoutMs,
          onProgress: onProgress,
        );
      } finally {
        testApi.close();
        await SingBoxCoreAdapter.stopAndroidEphemeralCore();
      }
    }

    final ephemeral = SingBoxCoreAdapter(ephemeralInstance: true);
    final testApi = ClashApiClient(port: diagApiPort, secret: secret);
    try {
      await ephemeral.start(
        CoreStartRequest(
          configJson: compactJson,
          clashApiPort: diagApiPort,
          clashSecret: secret,
          mixedPort: 0,
          takeoverMode: InboundTakeoverMode.proxyOnly,
          perAppConfig: const PerAppConfig(),
          nodeDisplayName: 'ChainDiag',
        ),
      );
      bool ready = false;
      for (int i = 0; i < 35; i++) {
        if (await testApi.ping()) {
          ready = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (!ready) {
        return ChainDiagnosisReport(
          hops: initial,
          fatalError: tr('Diagnostic core startup timed out'),
        );
      }
      return await ChainDiagnosticsRunner.runHops(
        chain: chain,
        hopMixedPorts: hopPorts,
        clashApi: testApi,
        testUrl: testUrl,
        timeoutMs: timeoutMs,
        onProgress: onProgress,
      );
    } catch (e) {
      return ChainDiagnosisReport(
        hops: initial,
        fatalError: trArgs('Chain diagnostics failed: {err}', {'err': e}),
      );
    } finally {
      testApi.close();
      await ephemeral.stop();
      await ephemeral.dispose();
    }
  }

  // ==================== Group & Node Management ====================

  /// Switches the currently viewed/previewed group in Dashboard & Routing without
  /// overwriting an existing node selection in another group or interrupting an
  /// active connection. Selecting a node (or strategy/policy) inside the previewed
  /// group commits that group as the new connection target.
  Future<void> selectGroup(String groupId) async {
    final targetGroup =
        state.data.groups.where((g) => g.id == groupId).firstOrNull;
    if (targetGroup == null) return;

    final prevConnGroup = state.connectionGroup;
    final prevSelectedNodeId = state.data.settings.selectedNodeId;
    final hasValidSelectedNode = prevSelectedNodeId != null &&
        prevSelectedNodeId != kAutoFastestNodeId &&
        state.data.nodes.any(
          (n) => n.id == prevSelectedNodeId && !n.hiddenByFilter,
        );
    final hasValidAutoGroup = prevSelectedNodeId == kAutoFastestNodeId &&
        !prevConnGroup.isFullProfile &&
        state.nodesForGroup(prevConnGroup.id).isNotEmpty;
    final hasValidFullProfile = prevConnGroup.isFullProfile &&
        (prevConnGroup.rawContent?.trim().isNotEmpty ?? false);
    final hasExistingTarget =
        hasValidSelectedNode || hasValidAutoGroup || hasValidFullProfile;

    late final AppSettings nextSettings;
    if (hasExistingTarget) {
      // Preview-only group switch: preserve current connection target & active node!
      nextSettings = state.data.settings.copyWith(
        selectedGroupId: groupId,
        connectionGroupId: prevConnGroup.id,
      );
    } else {
      // Initial bootstrap when nothing valid was selected yet
      final groupNodes = state.nodesForGroup(groupId);
      final currentMode = state.effectiveNodeSelectionMode;
      final nextSelectedId = targetGroup.isFullProfile
          ? null
          : ((currentMode == NodeSelectionMode.auto && groupNodes.length >= 2)
              ? kAutoFastestNodeId
              : (groupNodes.isNotEmpty ? groupNodes.first.id : null));
      nextSettings = state.data.settings.copyWith(
        selectedGroupId: groupId,
        connectionGroupId: groupId,
        selectedNodeId: nextSelectedId,
        clearSelectedNode: nextSelectedId == null,
      );
    }

    await _persist(state.data.copyWith(settings: nextSettings));
    _syncSmartPatrolTimer();
  }

  /// Explicitly commits a Full Profile group as the active connection target
  /// (and reloads the tunnel if already connected to another group).
  Future<void> activateFullProfileGroup(String groupId) async {
    final targetGroup =
        state.data.groups.where((g) => g.id == groupId).firstOrNull;
    if (targetGroup == null || !targetGroup.isFullProfile) return;
    final prevConnId = state.connectionGroup.id;
    final nextSettings = state.data.settings.copyWith(
      selectedGroupId: groupId,
      connectionGroupId: groupId,
      clearSelectedNode: true,
    );
    await _persist(state.data.copyWith(settings: nextSettings));
    _stopSmartPatrolTimer();
    if (state.connectionState == VpnConnectionState.connected &&
        prevConnId != groupId) {
      await connect();
    }
    _syncWindowsTray();
  }

  /// Switches Dashboard node selection strategy (`manual` / `auto` / `smart`)
  /// for the currently viewed [activeGroup], committing it as the connection group.
  Future<void> setNodeSelectionMode(NodeSelectionMode mode) async {
    final group = state.activeGroup;
    final groupNodes = state.activeGroupNodes;
    if (group.isFullProfile) return;

    if (mode == NodeSelectionMode.auto) {
      await selectAutoFastest();
      return;
    }

    final wasAutoMode =
        state.effectiveNodeSelectionMode == NodeSelectionMode.auto;

    // Resolve concrete node inside the viewed group
    ProxyNode? concrete = state.activeNode?.groupId == group.id
        ? state.activeNode
        : null;
    if (concrete == null && groupNodes.isNotEmpty) {
      if (state.data.settings.selectedNodeId == kAutoFastestNodeId &&
          state.connectionGroup.id == group.id) {
        final autoGroup = state.proxyGroups
            .where((g) => g.name == kAutoFastestOutboundTag)
            .firstOrNull;
        if (autoGroup != null && autoGroup.now.isNotEmpty) {
          concrete =
              groupNodes.where((n) => n.tag == autoGroup.now).firstOrNull;
        }
      }
      if (concrete == null && mode == NodeSelectionMode.smart) {
        final scores = AxiomCoreFfi.instance.scoreNodesHealthMap(
          _smartFailover.currentNetworkKey,
          [for (final n in groupNodes) n.id],
        );
        ProxyNode? bestScored;
        int bestEffMs = 999999;
        for (final n in groupNodes) {
          final m = scores[n.id];
          if (m != null && m.samples > 0 && m.score > 0 && m.effectiveMs < bestEffMs) {
            bestEffMs = m.effectiveMs;
            bestScored = n;
          }
        }
        concrete = bestScored;
      }
      concrete ??= groupNodes.first;
    }

    final nextSettings = state.data.settings.copyWith(
      selectedGroupId: group.id,
      connectionGroupId: group.id,
      selectedNodeId: concrete?.id,
      clearSelectedNode: concrete == null,
      nodeSelectionMode: mode,
    );
    await _persist(state.data.copyWith(settings: nextSettings));

    if (mode == NodeSelectionMode.smart) {
      _smartFailover.reset();
      _smartFailover.markSwitched();
    } else {
      _stopSmartPatrolTimer();
    }

    if (state.connectionState == VpnConnectionState.connected &&
        concrete != null) {
      if (wasAutoMode || _runningGroupId != group.id || _clashApi == null) {
        // Leaving `auto` or switching group reloads core cleanly.
        await connect();
      } else {
        try {
          await _clashApi!.selectProxy('proxy', concrete.tag);
          unawaited(
            SingBoxCoreAdapter.updateAndroidActiveNodeName(concrete.name),
          );
          _syncWindowsTray();
          scheduleExitIpRefresh(
            delay: const Duration(milliseconds: 900),
            clearPrevious: true,
          );
        } catch (_) {
          await connect();
        }
      }
    }
    _syncSmartPatrolTimer();
  }

  /// Enables sing-box `urltest` automatic lowest-latency selection for the active Node List group.
  Future<void> selectAutoFastest() async {
    final group = state.activeGroup;
    if (group.isFullProfile) return;
    _stopSmartPatrolTimer();
    final hasMultiple = state.activeGroupNodes.length >= 2;
    final nextSettings = state.data.settings.copyWith(
      selectedGroupId: group.id,
      connectionGroupId: group.id,
      selectedNodeId: hasMultiple
          ? kAutoFastestNodeId
          : (state.activeGroupNodes.isNotEmpty
              ? state.activeGroupNodes.first.id
              : state.data.settings.selectedNodeId),
      nodeSelectionMode: NodeSelectionMode.auto,
    );
    await _persist(state.data.copyWith(settings: nextSettings));

    if (state.connectionState == VpnConnectionState.connected && hasMultiple) {
      if (_runningGroupId != group.id || _clashApi == null) {
        await connect();
      } else {
        try {
          await _clashApi!.selectProxy('proxy', kAutoFastestOutboundTag);
          unawaited(
            SingBoxCoreAdapter.updateAndroidActiveNodeName(
              tr('Auto (Lowest Latency)'),
            ),
          );
          _syncWindowsTray();
          scheduleExitIpRefresh(
            delay: const Duration(milliseconds: 900),
            clearPrevious: true,
          );
        } catch (_) {
          await connect();
        }
      }
    }
  }

  Future<void> selectNode(String nodeId) async {
    final target = state.data.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (target == null) return;
    final wasAutoMode =
        state.effectiveNodeSelectionMode == NodeSelectionMode.auto;
    // Clicking a concrete node while in `auto` switches to `manual`; in `smart`, keeps `smart` protecting the chosen node.
    final nextMode =
        state.effectiveNodeSelectionMode == NodeSelectionMode.smart
            ? NodeSelectionMode.smart
            : NodeSelectionMode.manual;
    final nextSettings = state.data.settings.copyWith(
      selectedGroupId: target.groupId,
      connectionGroupId: target.groupId,
      selectedNodeId: target.id,
      nodeSelectionMode: nextMode,
    );
    await _persist(state.data.copyWith(settings: nextSettings));
    if (nextMode == NodeSelectionMode.smart) {
      _smartFailover.markSwitched();
    } else {
      _stopSmartPatrolTimer();
    }

    // Hot-switch node via Clash API if same group in Node Mode; otherwise reload core smoothly!
    if (state.connectionState == VpnConnectionState.connected) {
      if (wasAutoMode ||
          state.connectionGroup.isFullProfile ||
          _runningGroupId != target.groupId ||
          _clashApi == null) {
        await connect();
      } else {
        try {
          await _clashApi!.selectProxy('proxy', target.tag);
          unawaited(
            SingBoxCoreAdapter.updateAndroidActiveNodeName(target.name),
          );
          _syncWindowsTray();
          _appendLog(
            CoreLogEntry(
              timestamp: DateTime.now(),
              level: 'info',
              message: trArgs(
                'Hot-switched active node to: {name}',
                {'name': target.name},
              ),
            ),
          );
          scheduleExitIpRefresh(
            delay: const Duration(milliseconds: 900),
            clearPrevious: true,
          );
        } catch (_) {
          // Node belongs to another group or outbound not loaded in selector; reload smoothly
          await connect();
        }
      }
    }
    _syncSmartPatrolTimer();
  }

  /// Selects a member inside a Full Profile policy group.
  /// Commits the viewed Full Profile as the active connection target, works OFFLINE,
  /// and hot-switches or reloads live when connected!
  Future<void> selectClashGroupProxy(String groupName, String targetName) async {
    final activeGrp = state.activeGroup;
    final prevConnId = state.connectionGroup.id;
    final nextOverrides = <String, String>{
      ...activeGrp.selectedGroupOverrides,
      groupName: targetName,
    };
    final updatedGroup =
        activeGrp.copyWith(selectedGroupOverrides: nextOverrides);
    final nextGroups = state.data.groups
        .map((g) => g.id == updatedGroup.id ? updatedGroup : g)
        .toList();
    final nextSettings = state.data.settings.copyWith(
      selectedGroupId: activeGrp.id,
      connectionGroupId: activeGrp.id,
      clearSelectedNode: true,
    );
    await _persist(
      state.data.copyWith(groups: nextGroups, settings: nextSettings),
    );

    if (state.connectionState == VpnConnectionState.connected) {
      if (_runningGroupId != activeGrp.id || prevConnId != activeGrp.id) {
        await connect();
        return;
      }
      final api = _clashApi;
      if (api != null) {
        try {
          final effectiveTarget =
              targetName == 'DIRECT' ? 'direct' : targetName;
          await api.selectProxy(groupName, effectiveTarget);
          final groups = await api.getProxyGroups();
          state = state.copyWith(proxyGroups: groups);
          unawaited(
            SingBoxCoreAdapter.updateAndroidActiveNodeName(
              state.activeDisplayNodeName,
            ),
          );
          scheduleExitIpRefresh(
            delay: const Duration(milliseconds: 900),
            clearPrevious: true,
          );
        } catch (_) {}
      }
    }
    _syncWindowsTray();
  }

  Future<void> updateBuiltInRulePolicy(
    BuiltInRuleCategory category, {
    bool? enabled,
    RuleActionType? action,
    String? targetNodeId,
    bool clearTargetNode = false,
  }) async {
    final currentList = state.data.routing.effectiveBuiltInPolicies;
    final updatedList = currentList.map((p) {
      if (p.category != category) return p;
      return p.copyWith(
        enabled: enabled,
        action: action,
        targetNodeId: targetNodeId,
        clearTargetNode: clearTargetNode,
      );
    }).toList();
    final adEnabled = updatedList
        .firstWhere((p) => p.category == BuiltInRuleCategory.adBlock)
        .enabled;
    await updateRouting(
      state.data.routing.copyWith(
        builtInPolicies: updatedList,
        adBlockEnabled: adEnabled,
      ),
    );
  }

  Future<void> resetBuiltInRulePolicies() async {
    await updateRouting(
      state.data.routing.copyWith(
        builtInPolicies: BuiltInRulePolicy.defaults(),
        adBlockEnabled: true,
        clearFinalActionOverride: true,
        clearFinalTargetNode: true,
      ),
    );
  }

  Future<({int succeeded, int failed})> updateRulesetsOnline({
    String? tagPrefix,
  }) async {
    if (state.rulesetUpdateProgress != null) {
      return (succeeded: 0, failed: 0);
    }
    final targetCount = (tagPrefix == null || tagPrefix.isEmpty)
        ? RulesetManager.allRuleSetTags.length
        : RulesetManager.allRuleSetTags
            .where((t) => t.startsWith(tagPrefix))
            .length;
    state = state.copyWith(
      rulesetUpdateProgress: RulesetUpdateProgress(
        total: targetCount,
        completed: 0,
        succeeded: 0,
        failed: 0,
      ),
    );
    try {
      final isConnected = state.connectionState == VpnConnectionState.connected;
      final res = await RulesetManager.updateAllOnline(
        tagPrefix: tagPrefix,
        localProxyPort: isConnected ? state.data.settings.mixedPort : null,
        onProgress: (p) {
          state = state.copyWith(rulesetUpdateProgress: p);
        },
      );
      _rulesetPaths = res.paths;
      final status = await RulesetManager.loadStatus();
      state = state.copyWith(rulesetStatus: status);
      return (succeeded: res.succeeded, failed: res.failed);
    } finally {
      state = state.copyWith(clearRulesetUpdateProgress: true);
    }
  }

  Future<bool> clearRulesetCacheDb() async {
    if (state.connectionState == VpnConnectionState.connected) {
      return false;
    }
    final ok = await RulesetManager.clearCacheDb();
    final status = await RulesetManager.loadStatus();
    state = state.copyWith(rulesetStatus: status);
    return ok;
  }

  Future<void> reloadRulesetStatus() async {
    final status = await RulesetManager.loadStatus();
    state = state.copyWith(rulesetStatus: status);
  }

  Future<void> setLiquidGlassEnabled(bool enabled) async {
    await updateSettings(
      state.data.settings.copyWith(liquidGlassEnabled: enabled),
    );
  }

  Future<void> saveNode(ProxyNode node) async {
    final existingIdx = state.data.nodes.indexWhere((n) => n.id == node.id);
    final nextNodes = [...state.data.nodes];
    if (existingIdx >= 0) {
      nextNodes[existingIdx] = node;
    } else {
      nextNodes.add(node);
    }
    var nextSettings = state.data.settings;
    if (nextSettings.selectedNodeId == null) {
      nextSettings = nextSettings.copyWith(
        selectedGroupId: node.groupId,
        selectedNodeId: node.id,
      );
    }
    await _persist(
      state.data.copyWith(nodes: nextNodes, settings: nextSettings),
    );
  }

  Future<void> deleteNode(String nodeId) async {
    // Also clear any detour references pointing to deleted node
    final nextNodes = state.data.nodes
        .where((n) => n.id != nodeId)
        .map((n) => n.detourNodeId == nodeId ? n.copyWith(clearDetour: true) : n)
        .toList();
    var nextSettings = state.data.settings;
    if (nextSettings.selectedNodeId == nodeId) {
      final remaining = nextNodes
          .where((n) => n.groupId == nextSettings.selectedGroupId)
          .toList();
      nextSettings = nextSettings.copyWith(
        selectedNodeId: remaining.isNotEmpty ? remaining.first.id : null,
        clearSelectedNode: remaining.isEmpty,
      );
    }
    await _persist(
      state.data.copyWith(nodes: nextNodes, settings: nextSettings),
    );
  }

  /// Sets NekoBox-style chain proxy detour (`relay -> landing`) with cycle detection.
  Future<String?> setChainDetour({
    required String landingNodeId,
    required String? relayNodeId,
  }) async {
    final err = ChainProxyValidator.validateDetour(
      nodeId: landingNodeId,
      newDetourId: relayNodeId,
      allNodes: state.data.nodes,
    );
    if (err != null) return err;

    final nextNodes = state.data.nodes.map((n) {
      if (n.id != landingNodeId) return n;
      return relayNodeId == null || relayNodeId.isEmpty
          ? n.copyWith(clearDetour: true)
          : n.copyWith(detourNodeId: relayNodeId);
    }).toList();
    await _persist(state.data.copyWith(nodes: nextNodes));
    return null;
  }

  /// Creates a brand-new standalone chained node inside [targetGroupId] by cloning
  /// [landingNodeId] and attaching [relayNodeId] as its upstream `detour`, leaving
  /// both original nodes intact.
  Future<({ProxyNode? node, String? error})> createChainedNode({
    required String targetGroupId,
    required String relayNodeId,
    required String landingNodeId,
    String? customName,
  }) async {
    final byId = {for (final n in state.data.nodes) n.id: n};
    final relay = byId[relayNodeId];
    final landing = byId[landingNodeId];
    if (relay == null || landing == null) {
      return (
        node: null,
        error: tr('Selected relay or landing node does not exist'),
      );
    }
    if (relayNodeId == landingNodeId) {
      return (
        node: null,
        error: tr('Upstream relay node cannot be the same as landing node'),
      );
    }

    // Check existing relay chain depth (new node adds +1 hop, max 8 hops)
    final visited = <String>{};
    String? cursor = relay.id;
    int depth = 1;
    while (cursor != null && cursor.isNotEmpty) {
      if (visited.contains(cursor)) {
        return (
          node: null,
          error: tr('Upstream relay chain contains a cycle'),
        );
      }
      visited.add(cursor);
      depth++;
      if (depth > 8) {
        return (
          node: null,
          error: tr('Proxy chain exceeds maximum depth (up to 8 hops)'),
        );
      }
      cursor = byId[cursor]?.detourNodeId;
    }

    final targetGroup = state.data.groups
            .where((g) => g.id == targetGroupId)
            .firstOrNull ??
        state.activeGroup;

    final rawName = (customName ?? '').trim();
    final baseName =
        rawName.isNotEmpty ? rawName : '${relay.name} ➔ ${landing.name}';
    final existingNames = state.data.nodes
        .where((n) => n.groupId == targetGroup.id)
        .map((n) => n.name)
        .toSet();
    var finalName = baseName;
    var suffix = 2;
    while (existingNames.contains(finalName)) {
      finalName = '$baseName ($suffix)';
      suffix++;
    }

    final chained = landing.copyWith(
      id: generateId('chain'),
      groupId: targetGroup.id,
      name: finalName,
      detourNodeId: relay.id,
      clearLatency: true,
      clearTcpPing: true,
    );

    await _persist(
      state.data.copyWith(nodes: [...state.data.nodes, chained]),
    );
    return (node: chained, error: null);
  }

  /// Selects a chained node in either Node Mode or Full Profile mode.
  Future<void> selectChainedNode(String nodeId) async {
    final target = state.data.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (target == null) return;
    final group =
        state.data.groups.where((g) => g.id == target.groupId).firstOrNull;
    if (group == null) return;

    if (group.isFullProfile) {
      final structure = ProfileStructureParser.parse(group);
      final primarySelect = structure.policyGroups
          .where((pg) => pg.isSelectable)
          .firstOrNull;
      final nextGroups = state.data.groups.map((g) {
        if (g.id != group.id || primarySelect == null) return g;
        final nextOverrides =
            Map<String, String>.from(g.selectedGroupOverrides)
              ..[primarySelect.name] = target.name;
        return g.copyWith(selectedGroupOverrides: nextOverrides);
      }).toList();
      final nextSettings = state.data.settings.copyWith(
        selectedGroupId: group.id,
        selectedNodeId: target.id,
      );
      await _persist(
        state.data.copyWith(groups: nextGroups, settings: nextSettings),
      );
      if (state.connectionState == VpnConnectionState.connected &&
          primarySelect != null &&
          _clashApi != null) {
        try {
          await _clashApi!.selectProxy(primarySelect.name, target.name);
        } catch (_) {
          // Newly created chained node wasn't compiled in the running core yet; reconnect seamlessly
          await connect();
        }
      }
      return;
    }

    await selectNode(target.id);
  }

  // ==================== Import & Subscriptions ====================

  Future<({int importedCount, bool importedFullProfile, String? error})>
      importRawText(
    String rawText, {
    String? groupId,
    bool asFullProfileIfPossible = false,
    String? customGroupName,
  }) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      return (
        importedCount: 0,
        importedFullProfile: false,
        error: tr('Content is empty'),
      );
    }

    // If user pasted an http(s) subscription URL directly, auto-create & fetch subscription!
    if ((trimmed.startsWith('http://') || trimmed.startsWith('https://')) &&
        !trimmed.contains('\n')) {
      try {
        final count = await addAndFetchSubscription(
          name: customGroupName ?? tr('Imported Subscription'),
          url: trimmed,
          userAgent: kDefaultSubscriptionUserAgent,
          profileMode: asFullProfileIfPossible
              ? ProfileMode.fullProfile
              : ProfileMode.nodeList,
        );
        return (
          importedCount: count,
          importedFullProfile: asFullProfileIfPossible,
          error: null,
        );
      } catch (e) {
        return (
          importedCount: 0,
          importedFullProfile: false,
          error: e.toString(),
        );
      }
    }

    final targetGroupId = groupId ?? state.activeGroup.id;
    final isConnected = state.connectionState == VpnConnectionState.connected;
    final parsed = await SubscriptionParser.resolveAndParseContent(
      trimmed,
      groupId: targetGroupId,
      localProxyPort: isConnected ? state.data.settings.mixedPort : null,
      requireProxy: state.data.settings.updateSubOnlyWhenConnected,
    );

    if (parsed.nodes.isEmpty && !parsed.isFullProfileCapable) {
      return (
        importedCount: 0,
        importedFullProfile: false,
        error: tr('No valid proxy URI, Clash YAML, or sing-box JSON found'),
      );
    }

    if (asFullProfileIfPossible && parsed.isFullProfileCapable) {
      final newGroupId = generateId('grp');
      final newGroup = SubscriptionGroup(
        id: newGroupId,
        name: customGroupName ??
            trArgs(
              'Full Profile ({format})',
              {'format': parsed.rawFormat.displayName},
            ),
        profileMode: ProfileMode.fullProfile,
        rawFormat: parsed.rawFormat,
        rawContent: parsed.rawContent,
        lastUpdatedAt: DateTime.now(),
        orderIndex: state.data.groups.length,
      );
      final reboundNodes =
          parsed.nodes.map((n) => n.copyWith(groupId: newGroupId)).toList();
      await _persist(
        state.data.copyWith(
          groups: [...state.data.groups, newGroup],
          nodes: [...state.data.nodes, ...reboundNodes],
          settings: state.data.settings.copyWith(selectedGroupId: newGroupId),
        ),
      );
      return (
        importedCount: reboundNodes.length,
        importedFullProfile: true,
        error: null,
      );
    }

    final nextNodes = [...state.data.nodes, ...parsed.nodes];
    var nextSettings = state.data.settings;
    if (nextSettings.selectedNodeId == null && parsed.nodes.isNotEmpty) {
      nextSettings = nextSettings.copyWith(
        selectedGroupId: targetGroupId,
        selectedNodeId: parsed.nodes.first.id,
      );
    }
    await _persist(
      state.data.copyWith(nodes: nextNodes, settings: nextSettings),
    );
    return (
      importedCount: parsed.nodes.length,
      importedFullProfile: false,
      error: null,
    );
  }

  /// Derives a clean default subscription group name from a local file name or path.
  static String suggestGroupNameFromFileName(String? rawNameOrPath) {
    final raw = (rawNameOrPath ?? '').trim();
    if (raw.isEmpty) return tr('Local Profile');
    final base = raw.split(RegExp(r'[/\\]')).last.trim();
    final stripped = base.replaceFirst(
      RegExp(r'\.(?:yaml|yml|json|txt|conf)$', caseSensitive: false),
      '',
    );
    final cleaned = stripped.trim();
    return cleaned.isEmpty ? tr('Local Profile') : cleaned;
  }

  /// Opens the native OS document picker on Android or Windows for local `.yaml`/`.yml`/`.json`/`.txt` files.
  Future<({String name, String content})?> pickLocalProfileFile() async {
    if (Platform.isWindows) {
      return WindowsDesktopBridge.pickProfileFile();
    }
    if (Platform.isAndroid) {
      return SingBoxCoreAdapter.pickAndroidProfileFile();
    }
    return null;
  }

  /// Parses raw local profile content off the UI thread so dialogs can preview format & node count before saving.
  Future<ParsedImportResult> previewLocalProfileContent(String rawText) async {
    final trimmed = rawText.replaceFirst('\uFEFF', '').trim();
    if (trimmed.isEmpty) {
      return const ParsedImportResult(
        nodes: [],
        rawFormat: RawProfileFormat.none,
        isFullProfileCapable: false,
      );
    }
    return trimmed.length > 16384
        ? Isolate.run(
            () => SubscriptionParser.parseContent(trimmed, groupId: '_preview'),
          )
        : SubscriptionParser.parseContent(trimmed, groupId: '_preview');
  }

  /// Imports a local Clash YAML / sing-box JSON / share-URI / Base64 file into a dedicated local [SubscriptionGroup].
  /// Always preserves `rawFormat` and `rawContent` when full-profile capable so the user can switch
  /// between Node List and Full Profile later without re-importing.
  Future<
      ({
        int importedCount,
        bool importedFullProfile,
        String groupName,
        String? error,
      })> importLocalProfileContent({
    required String content,
    String? fileName,
    String? customGroupName,
    ProfileMode profileMode = ProfileMode.nodeList,
  }) async {
    final trimmed = content.replaceFirst('\uFEFF', '').trim();
    final suggested = suggestGroupNameFromFileName(fileName);
    final effectiveName =
        (customGroupName != null && customGroupName.trim().isNotEmpty)
            ? customGroupName.trim()
            : suggested;
    if (trimmed.isEmpty) {
      return (
        importedCount: 0,
        importedFullProfile: false,
        groupName: effectiveName,
        error: tr('File content is empty'),
      );
    }

    final newGroupId = generateId('local');
    final isConnected = state.connectionState == VpnConnectionState.connected;
    final parsed = await SubscriptionParser.resolveAndParseContent(
      trimmed,
      groupId: newGroupId,
      localProxyPort: isConnected ? state.data.settings.mixedPort : null,
      requireProxy: state.data.settings.updateSubOnlyWhenConnected,
    );

    if (parsed.nodes.isEmpty && !parsed.isFullProfileCapable) {
      return (
        importedCount: 0,
        importedFullProfile: false,
        groupName: effectiveName,
        error: tr('No valid proxy nodes, Clash YAML, or sing-box JSON found'),
      );
    }

    final useFull = parsed.isFullProfileCapable &&
        (profileMode == ProfileMode.fullProfile || parsed.nodes.isEmpty);
    final newGroup = SubscriptionGroup(
      id: newGroupId,
      name: effectiveName,
      profileMode: useFull ? ProfileMode.fullProfile : ProfileMode.nodeList,
      rawFormat: parsed.rawFormat,
      rawContent: parsed.isFullProfileCapable ? parsed.rawContent : null,
      lastUpdatedAt: DateTime.now(),
      orderIndex: state.data.groups.length,
    );
    final groupNodes =
        parsed.nodes.map((n) => n.copyWith(groupId: newGroupId)).toList();

    final isRunning = state.connectionState == VpnConnectionState.connected;
    var nextSettings = state.data.settings;
    if (!isRunning) {
      nextSettings = nextSettings.copyWith(
        selectedGroupId: newGroupId,
        selectedNodeId: groupNodes.isNotEmpty ? groupNodes.first.id : null,
        clearSelectedNode: groupNodes.isEmpty,
      );
    }

    await _persist(
      state.data.copyWith(
        groups: [...state.data.groups, newGroup],
        nodes: [...state.data.nodes, ...groupNodes],
        settings: nextSettings,
      ),
      immediate: true,
    );

    return (
      importedCount: groupNodes.length,
      importedFullProfile: useFull,
      groupName: effectiveName,
      error: null,
    );
  }

  /// Imports a local file by filesystem path (used by Windows window drag-and-drop).
  Future<
      ({
        int importedCount,
        bool importedFullProfile,
        String groupName,
        String? error,
      })> importLocalProfileFromPath(
    String filePath, {
    ProfileMode profileMode = ProfileMode.nodeList,
  }) async {
    final path = filePath.trim();
    final suggested = suggestGroupNameFromFileName(path);
    if (path.isEmpty) {
      return (
        importedCount: 0,
        importedFullProfile: false,
        groupName: suggested,
        error: tr('Invalid file path'),
      );
    }
    try {
      final file = File(path);
      if (!await file.exists()) {
        final msg = tr('File does not exist');
        state = state.copyWith(lastError: msg);
        return (
          importedCount: 0,
          importedFullProfile: false,
          groupName: suggested,
          error: msg,
        );
      }
      final len = await file.length();
      if (len > 25 * 1024 * 1024) {
        final msg = tr('Profile exceeds 25 MB limit');
        state = state.copyWith(lastError: msg);
        return (
          importedCount: 0,
          importedFullProfile: false,
          groupName: suggested,
          error: msg,
        );
      }
      final raw = await file.readAsString();
      final res = await importLocalProfileContent(
        content: raw,
        fileName: path,
        profileMode: profileMode,
      );
      if (res.error != null) {
        state = state.copyWith(
          lastError: trArgs('Import failed: {err}', {'err': res.error}),
        );
      } else {
        final modeTag = res.importedFullProfile
            ? tr('Full Profile')
            : trArgs('{count} nodes', {'count': res.importedCount});
        state = state.copyWith(
          lastNotice: trArgs(
            'Imported "{name}" ({detail})',
            {'name': res.groupName, 'detail': modeTag},
          ),
        );
      }
      return res;
    } catch (e) {
      final msg = trArgs('Failed to read file: {err}', {'err': e});
      state = state.copyWith(lastError: msg);
      return (
        importedCount: 0,
        importedFullProfile: false,
        groupName: suggested,
        error: msg,
      );
    }
  }

  Future<int> addAndFetchSubscription({
    required String name,
    required String url,
    required String userAgent,
    required ProfileMode profileMode,
    bool? autoUpdateEnabled,
    int? customAutoUpdateHours,
    bool? updateOnlyWhenConnected,
  }) async {
    final settings = state.data.settings;
    final requireConnected =
        updateOnlyWhenConnected ?? settings.updateSubOnlyWhenConnected;
    final isConnected = state.connectionState == VpnConnectionState.connected;

    // Prevent IP leak if anti-leak mode is active, disconnected, and user already has nodes to connect with.
    if (requireConnected && !isConnected && state.data.nodes.isNotEmpty) {
      throw StateError(
        tr(
          '"Update Only When Connected" is enabled; connect to proxy before fetching subscription',
        ),
      );
    }

    state = state.copyWith(isUpdatingSubscription: true, clearError: true);
    try {
      final groupId = generateId('sub');
      final fetched = await SubscriptionParser.fetchRemote(
        url: url,
        groupId: groupId,
        userAgent: userAgent,
        localProxyPort: isConnected ? settings.mixedPort : null,
      );

      final isDefaultImportName = name.trim().isEmpty ||
          name == 'Imported Subscription' ||
          name == tr('Imported Subscription');
      final effectiveName =
          isDefaultImportName && fetched.suggestedName != null
              ? fetched.suggestedName!
              : name.trim();

      final useFull = profileMode == ProfileMode.fullProfile &&
          fetched.parsed.isFullProfileCapable;

      final group = SubscriptionGroup(
        id: groupId,
        name: effectiveName.isEmpty ? tr('Remote Subscription') : effectiveName,
        url: url.trim(),
        userAgent: fetched.effectiveUserAgent ?? userAgent,
        profileMode: useFull ? ProfileMode.fullProfile : ProfileMode.nodeList,
        rawFormat: fetched.parsed.rawFormat,
        rawContent: fetched.parsed.isFullProfileCapable
            ? fetched.parsed.rawContent
            : null,
        autoUpdateEnabled: autoUpdateEnabled,
        autoUpdateHours: customAutoUpdateHours ?? settings.autoUpdateIntervalHours,
        customAutoUpdateHours: customAutoUpdateHours,
        updateOnlyWhenConnected: updateOnlyWhenConnected,
        lastUpdatedAt: DateTime.now(),
        trafficInfo: fetched.trafficInfo,
        orderIndex: state.data.groups.length,
      );

      final nextGroups = [...state.data.groups, group];
      final nextNodes = [...state.data.nodes, ...fetched.parsed.nodes];
      final nextSettings = state.data.settings.copyWith(
        selectedGroupId: groupId,
        selectedNodeId: fetched.parsed.nodes.isNotEmpty
            ? fetched.parsed.nodes.first.id
            : null,
        clearSelectedNode: fetched.parsed.nodes.isEmpty,
      );

      await _persist(
        state.data.copyWith(
          groups: nextGroups,
          nodes: nextNodes,
          settings: nextSettings,
        ),
      );
      return fetched.parsed.nodes.length;
    } finally {
      state = state.copyWith(isUpdatingSubscription: false);
    }
  }

  /// Applies [group.namingConfig] + per-source prefixes/ordering offline across [allNodes]
  /// in <1ms without any network fetch.
  List<ProxyNode> _reapplyGroupNamingToNodes(
    SubscriptionGroup group,
    List<ProxyNode> allNodes,
  ) {
    final otherNodes = <ProxyNode>[];
    final disabledGroupNodes = <ProxyNode>[];
    final enabledGroupNodes = <ProxyNode>[];

    final sourcesById = {for (final s in group.sources) s.id: s};
    final disabledIds = group.isAggregated
        ? {
            for (final s in group.sources)
              if (!s.enabled) s.id,
          }
        : const <String>{};

    for (final n in allNodes) {
      if (n.groupId != group.id) {
        otherNodes.add(n);
      } else if (n.sourceId != null && disabledIds.contains(n.sourceId)) {
        disabledGroupNodes.add(n);
      } else {
        enabledGroupNodes.add(n);
      }
    }

    // Order enabled source nodes by their source's order in `group.sources`
    if (group.isAggregated && group.sources.length > 1) {
      final orderMap = {
        for (int i = 0; i < group.sources.length; i++) group.sources[i].id: i,
      };
      final indexed = [
        for (int i = 0; i < enabledGroupNodes.length; i++)
          (i, enabledGroupNodes[i]),
      ];
      indexed.sort((a, b) {
        final oa = a.$2.sourceId != null ? (orderMap[a.$2.sourceId] ?? 999) : 1000;
        final ob = b.$2.sourceId != null ? (orderMap[b.$2.sourceId] ?? 999) : 1000;
        return oa != ob ? oa.compareTo(ob) : a.$1.compareTo(b.$1);
      });
      enabledGroupNodes
        ..clear()
        ..addAll(indexed.map((e) => e.$2));
    }

    final shouldTransform = group.isAggregated ||
        group.namingConfig.isActive ||
        enabledGroupNodes.any((n) => n.rawName != null || n.hiddenByFilter);

    final transformed = shouldTransform
        ? NodeRenameEngine.applyToNodes(
            nodes: enabledGroupNodes,
            config: group.namingConfig,
            sourcesById: sourcesById,
          )
        : enabledGroupNodes;

    return [...otherNodes, ...transformed, ...disabledGroupNodes];
  }

  /// Preserves existing node `id` (plus `latencyMs` & `tcpPingMs` when endpoint matches)
  /// across subscription refreshes so `selectedNodeId`, specific-node routing rules,
  /// and chain `detourNodeId` references remain stable instead of resetting on every update.
  List<ProxyNode> _reconcileRefreshedNodes(
    List<ProxyNode> previousNodes,
    List<ProxyNode> freshNodes,
  ) {
    if (previousNodes.isEmpty || freshNodes.isEmpty) return freshNodes;

    String primaryKey(ProxyNode n) =>
        '${n.sourceId ?? ''}|${n.originalName}|${n.protocol.name}|${n.server.toLowerCase()}|${n.port}';
    String nameKey(ProxyNode n) =>
        '${n.sourceId ?? ''}|${n.originalName}|${n.protocol.name}';
    String endpointKey(ProxyNode n) =>
        '${n.sourceId ?? ''}|${n.protocol.name}|${n.server.toLowerCase()}|${n.port}';

    final byPrimary = <String, Queue<ProxyNode>>{};
    final byName = <String, Queue<ProxyNode>>{};
    final byEndpoint = <String, Queue<ProxyNode>>{};

    for (final old in previousNodes) {
      if (old.isChained) continue;
      byPrimary.putIfAbsent(primaryKey(old), Queue<ProxyNode>.new).add(old);
      byName.putIfAbsent(nameKey(old), Queue<ProxyNode>.new).add(old);
      byEndpoint.putIfAbsent(endpointKey(old), Queue<ProxyNode>.new).add(old);
    }

    final usedOldIds = <String>{};
    ProxyNode? takeUnused(Queue<ProxyNode>? q) {
      if (q == null) return null;
      while (q.isNotEmpty) {
        final cand = q.removeFirst();
        if (usedOldIds.add(cand.id)) return cand;
      }
      return null;
    }

    final out = List<ProxyNode>.of(freshNodes);
    final matchedIndices = <int>{};

    // Pass 1: Exact `(source, rawName, protocol, server, port)` match
    for (int i = 0; i < out.length; i++) {
      final n = out[i];
      final old = takeUnused(byPrimary[primaryKey(n)]);
      if (old != null) {
        matchedIndices.add(i);
        out[i] = n.copyWith(
          id: old.id,
          latencyMs: old.latencyMs,
          tcpPingMs: old.tcpPingMs,
        );
      }
    }

    // Pass 2: Same `(source, rawName, protocol)` (endpoint IP rotated) or same `(source, protocol, server, port)` (renamed)
    for (int i = 0; i < out.length; i++) {
      if (matchedIndices.contains(i)) continue;
      final n = out[i];
      final bySameName = takeUnused(byName[nameKey(n)]);
      if (bySameName != null) {
        final sameEndpoint =
            bySameName.server.toLowerCase() == n.server.toLowerCase() &&
                bySameName.port == n.port;
        out[i] = n.copyWith(
          id: bySameName.id,
          latencyMs: sameEndpoint ? bySameName.latencyMs : null,
          tcpPingMs: sameEndpoint ? bySameName.tcpPingMs : null,
          clearLatency: !sameEndpoint,
          clearTcpPing: !sameEndpoint,
        );
        continue;
      }
      final bySameEndpoint = takeUnused(byEndpoint[endpointKey(n)]);
      if (bySameEndpoint != null) {
        out[i] = n.copyWith(
          id: bySameEndpoint.id,
          latencyMs: bySameEndpoint.latencyMs,
          tcpPingMs: bySameEndpoint.tcpPingMs,
        );
      }
    }

    return out;
  }

  int? _resolveSubscriptionProxyPort(SubscriptionGroup group) {
    final settings = state.data.settings;
    final isConnected = state.connectionState == VpnConnectionState.connected;
    final requireConnected = group.effectiveUpdateOnlyWhenConnected(
      globalDefault: settings.updateSubOnlyWhenConnected,
    );
    if (requireConnected) {
      if (!isConnected || settings.mixedPort <= 0) {
        throw StateError(tr('Update only when connected is enabled'));
      }
      return settings.mixedPort;
    }
    return (isConnected && settings.mixedPort > 0) ? settings.mixedPort : null;
  }

  Future<int> _refreshGroupCore(SubscriptionGroup group) async {
    final requireConnected = group.effectiveUpdateOnlyWhenConnected(
      globalDefault: state.data.settings.updateSubOnlyWhenConnected,
    );
    // Validate live connection state right before initiating any network I/O
    _resolveSubscriptionProxyPort(group);

    if (group.isAggregated) {
      final activeSources = group.sources
          .where((s) => s.enabled && s.url.trim().isNotEmpty)
          .toList();
      if (activeSources.isEmpty) return state.nodesForGroup(group.id).length;

      final fetchedBySource = <String, FetchedSubscription>{};
      final errBySource = <String, String>{};
      final queue = Queue<SubscriptionSource>.from(activeSources);
      final workers = activeSources.length < 4 ? activeSources.length : 4;

      Future<void> runWorker() async {
        while (queue.isNotEmpty) {
          final src = queue.removeFirst();
          try {
            final liveProxy = _resolveSubscriptionProxyPort(group);
            final res = await SubscriptionParser.fetchRemote(
              url: src.url,
              groupId: group.id,
              userAgent: src.userAgent,
              localProxyPort: liveProxy,
              requireProxy: requireConnected,
            );
            fetchedBySource[src.id] = res;
          } catch (e) {
            errBySource[src.id] = SubscriptionDeepLinkParser.sanitizeErrorText(e)
                .replaceFirst('Bad state: ', '');
          }
        }
      }

      await Future.wait([for (int i = 0; i < workers; i++) runWorker()]);
      if (fetchedBySource.isEmpty && errBySource.isNotEmpty) {
        // Still record per-source error states without wiping existing nodes!
        final latest = state.data.groups
                .where((g) => g.id == group.id)
                .firstOrNull ??
            group;
        final updatedSources = [
          for (final s in latest.sources)
            if (errBySource.containsKey(s.id))
              s.copyWith(lastError: errBySource[s.id])
            else
              s,
        ];
        final nextGroups = state.data.groups
            .map(
              (g) => g.id == group.id
                  ? latest.copyWith(sources: updatedSources)
                  : g,
            )
            .toList();
        await _persist(state.data.copyWith(groups: nextGroups));
        throw StateError(errBySource.values.first);
      }

      final now = DateTime.now();
      final latestGroup =
          state.data.groups.where((g) => g.id == group.id).firstOrNull ?? group;
      final updatedSources = <SubscriptionSource>[];
      for (final s in latestGroup.sources) {
        if (fetchedBySource.containsKey(s.id)) {
          final f = fetchedBySource[s.id]!;
          updatedSources.add(
            s.copyWith(
              lastUpdatedAt: now,
              trafficInfo: f.trafficInfo ?? s.trafficInfo,
              clearLastError: true,
            ),
          );
        } else if (errBySource.containsKey(s.id)) {
          updatedSources.add(s.copyWith(lastError: errBySource[s.id]));
        } else {
          updatedSources.add(s);
        }
      }

      final updatedGroup = latestGroup.copyWith(
        sources: updatedSources,
        lastUpdatedAt: now,
      );

      // Replace ONLY nodes belonging to sources that succeeded; reconcile IDs & latencies!
      final oldReplacedNodes = [
        for (final n in state.data.nodes)
          if (n.groupId == group.id &&
              !n.isChained &&
              n.sourceId != null &&
              fetchedBySource.containsKey(n.sourceId))
            n,
      ];
      final oldById = {
        for (final n in state.data.nodes)
          if (n.groupId == group.id) n.id: n,
      };
      final rawFreshSourceNodes = <ProxyNode>[];
      for (final entry in fetchedBySource.entries) {
        for (final n in entry.value.parsed.nodes) {
          rawFreshSourceNodes.add(
            n.copyWith(
              groupId: group.id,
              sourceId: entry.key,
              rawName: n.name,
            ),
          );
        }
      }
      final freshSourceNodes = _reconcileRefreshedNodes(
        oldReplacedNodes,
        rawFreshSourceNodes,
      );
      final newBySourceAndRaw = {
        for (final n in freshSourceNodes)
          '${n.sourceId}|${n.originalName}': n,
      };
      final newIds = {for (final n in freshSourceNodes) n.id};

      ProxyNode relinkChain(ProxyNode n) {
        if (!n.isChained || newIds.contains(n.detourNodeId)) return n;
        final oldRelay = oldById[n.detourNodeId];
        if (oldRelay == null) return n;
        final remapped =
            newBySourceAndRaw['${oldRelay.sourceId}|${oldRelay.originalName}'];
        return remapped != null ? n.copyWith(detourNodeId: remapped.id) : n;
      }

      final keptNodes = <ProxyNode>[];
      for (final n in state.data.nodes) {
        if (n.groupId != group.id) {
          keptNodes.add(relinkChain(n));
        } else if (n.isChained) {
          keptNodes.add(relinkChain(n));
        } else if (n.sourceId == null ||
            !fetchedBySource.containsKey(n.sourceId)) {
          keptNodes.add(n);
        }
      }

      final combinedNodes = _reapplyGroupNamingToNodes(
        updatedGroup,
        [...keptNodes, ...freshSourceNodes],
      );
      final nextGroups = state.data.groups
          .map((g) => g.id == group.id ? updatedGroup : g)
          .toList();

      final activeVisible = combinedNodes
          .where((n) => n.groupId == group.id && !n.hiddenByFilter)
          .toList();
      var nextSettings = state.data.settings;
      if (nextSettings.selectedGroupId == group.id &&
          nextSettings.selectedNodeId != kAutoFastestNodeId &&
          activeVisible.isNotEmpty &&
          !activeVisible.any((n) => n.id == nextSettings.selectedNodeId)) {
        nextSettings = nextSettings.copyWith(
          selectedNodeId: activeVisible.first.id,
        );
      }

      await _persist(
        state.data.copyWith(
          groups: nextGroups,
          nodes: combinedNodes,
          settings: nextSettings,
        ),
      );
      return state.nodesForGroup(group.id).length;
    }

    // Standard single remote subscription refresh (re-check live connection state right before request)
    final liveProxy = _resolveSubscriptionProxyPort(group);
    final fetched = await SubscriptionParser.fetchRemote(
      url: group.url!,
      groupId: group.id,
      userAgent: group.userAgent,
      localProxyPort: liveProxy,
      requireProxy: requireConnected,
    );

    final latestGroup =
        state.data.groups.where((g) => g.id == group.id).firstOrNull ?? group;
    final hasFullCap = fetched.parsed.isFullProfileCapable;
    final updatedGroup = latestGroup.copyWith(
      userAgent: fetched.effectiveUserAgent ?? latestGroup.userAgent,
      rawFormat: fetched.parsed.rawFormat,
      rawContent: hasFullCap ? fetched.parsed.rawContent : null,
      clearRawContent: !hasFullCap,
      lastUpdatedAt: DateTime.now(),
      trafficInfo: fetched.trafficInfo ?? latestGroup.trafficInfo,
    );

    final oldGroupNonChained = [
      for (final n in state.data.nodes)
        if (n.groupId == group.id && !n.isChained) n,
    ];
    final oldGroupNodesById = {
      for (final n in state.data.nodes)
        if (n.groupId == group.id) n.id: n,
    };
    final rawFreshNodes = _reconcileRefreshedNodes(
      oldGroupNonChained,
      [for (final n in fetched.parsed.nodes) n.copyWith(rawName: n.name)],
    );
    final newGroupNodesByRaw = {
      for (final n in rawFreshNodes) n.originalName: n,
    };
    final newGroupIds = {for (final n in rawFreshNodes) n.id};

    ProxyNode relinkSingle(ProxyNode n) {
      if (!n.isChained || newGroupIds.contains(n.detourNodeId)) return n;
      final oldRelay = oldGroupNodesById[n.detourNodeId];
      if (oldRelay != null) {
        final remapped = newGroupNodesByRaw[oldRelay.originalName];
        if (remapped != null) {
          return n.copyWith(detourNodeId: remapped.id);
        }
      }
      return n;
    }

    final preservedChains = state.data.nodes
        .where((n) => n.groupId == group.id && n.isChained)
        .map(relinkSingle)
        .toList();
    final otherNodes = state.data.nodes
        .where((n) => n.groupId != group.id)
        .map(relinkSingle)
        .toList();

    final mergedNodes = _reapplyGroupNamingToNodes(
      updatedGroup,
      [...otherNodes, ...rawFreshNodes, ...preservedChains],
    );

    final nextGroups = state.data.groups
        .map((g) => g.id == group.id ? updatedGroup : g)
        .toList();

    final visibleNodes = mergedNodes
        .where((n) => n.groupId == group.id && !n.hiddenByFilter)
        .toList();
    var nextSettings = state.data.settings;
    if (nextSettings.selectedGroupId == group.id &&
        nextSettings.selectedNodeId != kAutoFastestNodeId &&
        visibleNodes.isNotEmpty &&
        !visibleNodes.any((n) => n.id == nextSettings.selectedNodeId)) {
      nextSettings = nextSettings.copyWith(
        selectedNodeId: visibleNodes.first.id,
      );
    }

    await _persist(
      state.data.copyWith(
        groups: nextGroups,
        nodes: mergedNodes,
        settings: nextSettings,
      ),
    );
    return state.nodesForGroup(group.id).length;
  }

  Future<int> refreshSubscription(
    String groupId, {
    bool isAuto = false,
  }) async {
    final group = state.data.groups.where((g) => g.id == groupId).firstOrNull;
    if (group == null || !group.isRemote) return 0;

    final settings = state.data.settings;
    final isConnected = state.connectionState == VpnConnectionState.connected;
    final requireConnected = group.effectiveUpdateOnlyWhenConnected(
      globalDefault: settings.updateSubOnlyWhenConnected,
    );
    if (requireConnected && !isConnected) {
      if (isAuto) return 0;
      throw StateError(
        trArgs(
          'Group "{name}" has "Update Only When Connected" enabled; connect to proxy first',
          {'name': group.name},
        ),
      );
    }

    state = state.copyWith(isUpdatingSubscription: true, clearError: true);
    try {
      final count = await _refreshGroupCore(group);
      if (state.refreshErrorsByGroupId.containsKey(groupId)) {
        final nextErrs = Map<String, String>.from(state.refreshErrorsByGroupId)
          ..remove(groupId);
        state = state.copyWith(refreshErrorsByGroupId: nextErrs);
      }
      return count;
    } finally {
      state = state.copyWith(isUpdatingSubscription: false);
    }
  }

  /// Refreshes a single [SubscriptionSource] inside an aggregated [SubscriptionGroup].
  Future<int> refreshAggregatedSource(
    String aggGroupId,
    String sourceId,
  ) async {
    final group =
        state.data.groups.where((g) => g.id == aggGroupId).firstOrNull;
    if (group == null || !group.isAggregated) return 0;
    final src = group.sources.where((s) => s.id == sourceId).firstOrNull;
    if (src == null || src.url.trim().isEmpty) return 0;

    final requireConnected = group.effectiveUpdateOnlyWhenConnected(
      globalDefault: state.data.settings.updateSubOnlyWhenConnected,
    );
    final liveProxy = _resolveSubscriptionProxyPort(group);

    state = state.copyWith(isUpdatingSubscription: true, clearError: true);
    try {
      final fetched = await SubscriptionParser.fetchRemote(
        url: src.url,
        groupId: aggGroupId,
        userAgent: src.userAgent,
        localProxyPort: liveProxy,
        requireProxy: requireConnected,
      );
      final now = DateTime.now();
      final latestGroup =
          state.data.groups.where((g) => g.id == aggGroupId).firstOrNull ??
              group;
      final updatedSources = [
        for (final s in latestGroup.sources)
          if (s.id == sourceId)
            s.copyWith(
              lastUpdatedAt: now,
              trafficInfo: fetched.trafficInfo ?? s.trafficInfo,
              clearLastError: true,
            )
          else
            s,
      ];
      final updatedGroup = latestGroup.copyWith(
        sources: updatedSources,
        lastUpdatedAt: now,
      );

      final oldSourceNodes = [
        for (final n in state.data.nodes)
          if (n.groupId == aggGroupId && n.sourceId == sourceId && !n.isChained)
            n,
      ];
      final freshNodes = _reconcileRefreshedNodes(
        oldSourceNodes,
        [
          for (final n in fetched.parsed.nodes)
            n.copyWith(
              groupId: aggGroupId,
              sourceId: sourceId,
              rawName: n.name,
            ),
        ],
      );
      final oldById = {
        for (final n in state.data.nodes)
          if (n.groupId == aggGroupId && n.sourceId == sourceId) n.id: n,
      };
      final newByRaw = {for (final n in freshNodes) n.originalName: n};
      final newIds = {for (final n in freshNodes) n.id};

      final kept = <ProxyNode>[];
      for (final n in state.data.nodes) {
        if (n.groupId == aggGroupId &&
            n.sourceId == sourceId &&
            !n.isChained) {
          continue;
        }
        if (n.isChained &&
            !newIds.contains(n.detourNodeId) &&
            oldById.containsKey(n.detourNodeId)) {
          final remapped = newByRaw[oldById[n.detourNodeId]!.originalName];
          kept.add(remapped != null ? n.copyWith(detourNodeId: remapped.id) : n);
        } else {
          kept.add(n);
        }
      }

      final combinedNodes = _reapplyGroupNamingToNodes(
        updatedGroup,
        [...kept, ...freshNodes],
      );
      final nextGroups = state.data.groups
          .map((g) => g.id == aggGroupId ? updatedGroup : g)
          .toList();
      await _persist(
        state.data.copyWith(groups: nextGroups, nodes: combinedNodes),
      );
      return state.activeNodeCountForSource(aggGroupId, sourceId);
    } catch (e) {
      final errMsg = SubscriptionDeepLinkParser.sanitizeErrorText(e)
          .replaceFirst('Bad state: ', '');
      final latestGroup =
          state.data.groups.where((g) => g.id == aggGroupId).firstOrNull ??
              group;
      final updatedSources = [
        for (final s in latestGroup.sources)
          if (s.id == sourceId) s.copyWith(lastError: errMsg) else s,
      ];
      final nextGroups = state.data.groups
          .map(
            (g) => g.id == aggGroupId
                ? latestGroup.copyWith(sources: updatedSources)
                : g,
          )
          .toList();
      await _persist(state.data.copyWith(groups: nextGroups));
      rethrow;
    } finally {
      state = state.copyWith(isUpdatingSubscription: false);
    }
  }

  /// Concurrent fault-tolerant batch refresh for all remote & aggregated subscriptions (4 workers).
  Future<({int succeeded, int failed, int skipped})>
      refreshAllSubscriptions() async {
    final remotes = state.visibleGroups.where((g) => g.isRemote).toList();
    if (remotes.isEmpty) return (succeeded: 0, failed: 0, skipped: 0);

    var completed = 0;
    var succeeded = 0;
    var failed = 0;
    final errors = <String, String>{};

    state = state.copyWith(
      isUpdatingSubscription: true,
      batchUpdateProgress: BatchUpdateProgress(
        total: remotes.length,
        completed: 0,
        succeeded: 0,
        failed: 0,
      ),
      refreshErrorsByGroupId: const {},
    );

    final queue = Queue<SubscriptionGroup>.from(remotes);
    final workerCount = remotes.length < 4 ? remotes.length : 4;

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final group = queue.removeFirst();
        try {
          final liveSettings = state.data.settings;
          final liveConnected =
              state.connectionState == VpnConnectionState.connected;
          final requireConnected = group.effectiveUpdateOnlyWhenConnected(
            globalDefault: liveSettings.updateSubOnlyWhenConnected,
          );
          if (requireConnected &&
              (!liveConnected || liveSettings.mixedPort <= 0)) {
            throw StateError(tr('Update only when connected is enabled'));
          }
          await _refreshGroupCore(group);
          succeeded++;
        } catch (e) {
          failed++;
          errors[group.id] = SubscriptionDeepLinkParser.sanitizeErrorText(e)
              .replaceFirst('Bad state: ', '');
        } finally {
          completed++;
          state = state.copyWith(
            batchUpdateProgress: BatchUpdateProgress(
              total: remotes.length,
              completed: completed,
              succeeded: succeeded,
              failed: failed,
            ),
            refreshErrorsByGroupId: Map<String, String>.from(errors),
          );
        }
      }
    }

    try {
      await Future.wait([
        for (int i = 0; i < workerCount; i++) worker(),
      ]);
      return (succeeded: succeeded, failed: failed, skipped: 0);
    } finally {
      state = state.copyWith(
        isUpdatingSubscription: false,
        clearBatchUpdateProgress: true,
      );
    }
  }

  Future<void> toggleGroupPinned(String groupId) async {
    final nextGroups = state.data.groups
        .map((g) => g.id == groupId ? g.copyWith(isPinned: !g.isPinned) : g)
        .toList();
    await _persist(state.data.copyWith(groups: nextGroups));
  }

  Future<void> updateGroupMetadata(SubscriptionGroup updated) async {
    final nextGroups = state.data.groups
        .map((g) => g.id == updated.id ? updated : g)
        .toList();
    final nextNodes = _reapplyGroupNamingToNodes(updated, state.data.nodes);
    await _persist(state.data.copyWith(groups: nextGroups, nodes: nextNodes));
  }

  /// Updates [GroupNamingConfig] and recomputes all node names & filter visibility offline immediately.
  Future<void> updateGroupNamingConfig(
    String groupId,
    GroupNamingConfig namingConfig,
  ) async {
    final group = state.data.groups.where((g) => g.id == groupId).firstOrNull;
    if (group == null) return;
    final updated = group.copyWith(namingConfig: namingConfig);
    await updateGroupMetadata(updated);
  }

  /// Creates a new aggregated subscription group, optionally absorbing existing single groups
  /// immediately offline and/or fetching newly added remote URLs.
  Future<SubscriptionGroup> createAggregatedGroup({
    required String name,
    List<String> mergeGroupIds = const [],
    List<({String name, String url, String userAgent, String prefix})>
        newSources = const [],
    GroupNamingConfig? namingConfig,
  }) async {
    final aggId = generateId('agg');
    final mergeSet = mergeGroupIds.where((id) => id != 'default').toSet();
    final absorbedSources = <SubscriptionSource>[];
    var workingNodes = <ProxyNode>[];
    final absorbedGroupsById = {
      for (final g in state.data.groups)
        if (mergeSet.contains(g.id) && !g.isAggregated && g.isRemote) g.id: g,
    };

    final sourceIdByOldGroupId = <String, String>{};
    for (final g in absorbedGroupsById.values) {
      final srcId = generateId('src');
      sourceIdByOldGroupId[g.id] = srcId;
      absorbedSources.add(
        SubscriptionSource(
          id: srcId,
          name: g.name,
          url: g.url ?? '',
          userAgent: g.userAgent,
          lastUpdatedAt: g.lastUpdatedAt,
          trafficInfo: g.trafficInfo,
        ),
      );
    }

    for (final n in state.data.nodes) {
      final mappedSrcId = sourceIdByOldGroupId[n.groupId];
      if (mappedSrcId != null) {
        workingNodes.add(
          n.copyWith(
            groupId: aggId,
            sourceId: n.isChained ? null : mappedSrcId,
            rawName: n.originalName,
          ),
        );
      } else {
        workingNodes.add(n);
      }
    }

    final pendingRemoteSources = <SubscriptionSource>[];
    for (final item in newSources) {
      if (item.url.trim().isEmpty) continue;
      final src = SubscriptionSource(
        id: generateId('src'),
        name: item.name.trim().isEmpty
            ? tr('Subscription Source')
            : item.name.trim(),
        url: item.url.trim(),
        userAgent: item.userAgent,
        prefix: item.prefix,
      );
      pendingRemoteSources.add(src);
    }

    final aggGroup = SubscriptionGroup(
      id: aggId,
      name: name.trim().isEmpty ? tr('Merged Subscription') : name.trim(),
      isAggregated: true,
      sources: [...absorbedSources, ...pendingRemoteSources],
      namingConfig: namingConfig ?? const GroupNamingConfig.aggregatedDefaults(),
      lastUpdatedAt: absorbedSources.isNotEmpty ? DateTime.now() : null,
      orderIndex: state.data.groups.length,
    );

    final remainingGroups = state.data.groups
        .where((g) => !absorbedGroupsById.containsKey(g.id))
        .toList();
    final transformedNodes = _reapplyGroupNamingToNodes(aggGroup, workingNodes);
    final visibleInAgg = transformedNodes
        .where((n) => n.groupId == aggId && !n.hiddenByFilter)
        .toList();

    final nextSettings = state.data.settings.copyWith(
      selectedGroupId: aggId,
      selectedNodeId: visibleInAgg.length >= 2
          ? kAutoFastestNodeId
          : (visibleInAgg.isNotEmpty ? visibleInAgg.first.id : null),
      clearSelectedNode: visibleInAgg.isEmpty,
    );

    await _persist(
      state.data.copyWith(
        groups: [...remainingGroups, aggGroup],
        nodes: transformedNodes,
        settings: nextSettings,
      ),
    );

    if (pendingRemoteSources.isNotEmpty) {
      for (final s in pendingRemoteSources) {
        try {
          await refreshAggregatedSource(aggId, s.id);
        } catch (_) {}
      }
    }
    return state.data.groups.where((g) => g.id == aggId).first;
  }

  /// Moves an existing standalone remote subscription into [targetAggGroupId] instantaneously.
  Future<void> mergeSingleGroupIntoAggregated({
    required String singleGroupId,
    required String targetAggGroupId,
  }) async {
    if (singleGroupId == 'default' || singleGroupId == targetAggGroupId) return;
    final single =
        state.data.groups.where((g) => g.id == singleGroupId).firstOrNull;
    final target =
        state.data.groups.where((g) => g.id == targetAggGroupId).firstOrNull;
    if (single == null ||
        target == null ||
        single.isAggregated ||
        !single.isRemote ||
        !target.isAggregated) {
      return;
    }

    // Hydrate Full Profile YAML nodes first if needed so none are missed!
    final hydrated = _hydrateMissingNodesFromRawContent(
      state.data,
      onlyGroupId: singleGroupId,
    ).data;

    final newSrc = SubscriptionSource(
      id: generateId('src'),
      name: single.name,
      url: single.url ?? '',
      userAgent: single.userAgent,
      lastUpdatedAt: single.lastUpdatedAt,
      trafficInfo: single.trafficInfo,
    );
    final updatedAgg = target.copyWith(
      sources: [...target.sources, newSrc],
      lastUpdatedAt: DateTime.now(),
    );

    final movedNodes = hydrated.nodes.map((n) {
      if (n.groupId != singleGroupId) return n;
      return n.copyWith(
        groupId: targetAggGroupId,
        sourceId: n.isChained ? null : newSrc.id,
        rawName: n.originalName,
      );
    }).toList();

    final finalNodes = _reapplyGroupNamingToNodes(updatedAgg, movedNodes);
    final nextGroups = hydrated.groups
        .where((g) => g.id != singleGroupId)
        .map((g) => g.id == targetAggGroupId ? updatedAgg : g)
        .toList();

    var nextSettings = hydrated.settings;
    if (nextSettings.selectedGroupId == singleGroupId) {
      final aggVisible = finalNodes
          .where((n) => n.groupId == targetAggGroupId && !n.hiddenByFilter)
          .toList();
      nextSettings = nextSettings.copyWith(
        selectedGroupId: targetAggGroupId,
        selectedNodeId: aggVisible.length >= 2
            ? kAutoFastestNodeId
            : (aggVisible.isNotEmpty ? aggVisible.first.id : null),
      );
    }

    await _persist(
      hydrated.copyWith(
        groups: nextGroups,
        nodes: finalNodes,
        settings: nextSettings,
      ),
    );
  }

  /// Splits a [SubscriptionSource] out of an aggregated group back into a standalone subscription.
  Future<void> splitSourceOutOfAggregated({
    required String aggGroupId,
    required String sourceId,
  }) async {
    final agg = state.data.groups.where((g) => g.id == aggGroupId).firstOrNull;
    if (agg == null || !agg.isAggregated) return;
    final src = agg.sources.where((s) => s.id == sourceId).firstOrNull;
    if (src == null) return;

    final newStandaloneId = generateId('sub');
    final standalone = SubscriptionGroup(
      id: newStandaloneId,
      name: src.name,
      url: src.url,
      userAgent: src.userAgent,
      lastUpdatedAt: src.lastUpdatedAt,
      trafficInfo: src.trafficInfo,
      orderIndex: state.data.groups.length,
    );

    final updatedAgg = agg.copyWith(
      sources: agg.sources.where((s) => s.id != sourceId).toList(),
    );

    final movedNodes = state.data.nodes.map((n) {
      if (n.groupId == aggGroupId && n.sourceId == sourceId) {
        return n.copyWith(
          groupId: newStandaloneId,
          clearSourceId: true,
          name: n.originalName,
          hiddenByFilter: false,
        );
      }
      return n;
    }).toList();

    final finalNodes = _reapplyGroupNamingToNodes(updatedAgg, movedNodes);
    final nextGroups = [
      for (final g in state.data.groups)
        if (g.id == aggGroupId) updatedAgg else g,
      standalone,
    ];
    await _persist(
      state.data.copyWith(groups: nextGroups, nodes: finalNodes),
    );
  }

  /// Dissolves an entire aggregated group: every [SubscriptionSource] becomes
  /// an independent [SubscriptionGroup] with original node names restored, and the empty
  /// aggregated container is removed without losing any node or traffic info.
  Future<int> ungroupAggregatedGroup(String aggGroupId) async {
    final agg = state.data.groups.where((g) => g.id == aggGroupId).firstOrNull;
    if (agg == null || !agg.isAggregated) return 0;

    if (agg.sources.isEmpty) {
      await deleteGroup(aggGroupId);
      return 0;
    }

    final baseOrder = state.data.groups.length;
    final newGroupBySourceId = <String, SubscriptionGroup>{};
    final createdGroups = <SubscriptionGroup>[];
    for (int i = 0; i < agg.sources.length; i++) {
      final src = agg.sources[i];
      final newId = generateId('sub');
      final standalone = SubscriptionGroup(
        id: newId,
        name: src.name,
        url: src.url,
        userAgent: src.userAgent,
        lastUpdatedAt: src.lastUpdatedAt,
        trafficInfo: src.trafficInfo,
        autoUpdateEnabled: agg.autoUpdateEnabled,
        autoUpdateHours: agg.autoUpdateHours,
        customAutoUpdateHours: agg.customAutoUpdateHours,
        updateOnlyWhenConnected: agg.updateOnlyWhenConnected,
        sortMode: agg.sortMode,
        isPinned: agg.isPinned,
        orderIndex: baseOrder + i,
      );
      newGroupBySourceId[src.id] = standalone;
      createdGroups.add(standalone);
    }

    final firstRestoredId = createdGroups.first.id;
    final restoredNodes = state.data.nodes.map((n) {
      if (n.groupId != aggGroupId) return n;
      final targetGrp =
          n.sourceId != null ? newGroupBySourceId[n.sourceId] : null;
      return n.copyWith(
        groupId: targetGrp?.id ?? firstRestoredId,
        clearSourceId: true,
        name: n.originalName,
        hiddenByFilter: false,
      );
    }).toList();

    final nextGroups = <SubscriptionGroup>[];
    for (final g in state.data.groups) {
      if (g.id == aggGroupId) {
        nextGroups.addAll(createdGroups);
      } else {
        nextGroups.add(g);
      }
    }

    var nextSettings = state.data.settings;
    if (nextSettings.selectedGroupId == aggGroupId) {
      final prevNodeId = nextSettings.selectedNodeId;
      final preservedNode = prevNodeId != null
          ? restoredNodes.where((n) => n.id == prevNodeId).firstOrNull
          : null;
      if (preservedNode != null) {
        nextSettings = nextSettings.copyWith(
          selectedGroupId: preservedNode.groupId,
          selectedNodeId: preservedNode.id,
        );
      } else {
        final firstNodes =
            restoredNodes.where((n) => n.groupId == firstRestoredId).toList();
        nextSettings = nextSettings.copyWith(
          selectedGroupId: firstRestoredId,
          selectedNodeId: firstNodes.isNotEmpty ? firstNodes.first.id : null,
          clearSelectedNode: firstNodes.isEmpty,
        );
      }
    }

    await _persist(
      state.data.copyWith(
        groups: nextGroups,
        nodes: restoredNodes,
        settings: nextSettings,
      ),
    );
    return createdGroups.length;
  }

  /// Reorders a [SubscriptionSource] inside [aggGroupId] and immediately recomputes
  /// default node ordering & `01 / 02` duplicate numbering offline.
  Future<void> reorderAggregatedSource(
    String aggGroupId,
    int oldIndex,
    int newIndex,
  ) async {
    final agg = state.data.groups.where((g) => g.id == aggGroupId).firstOrNull;
    if (agg == null ||
        !agg.isAggregated ||
        oldIndex < 0 ||
        oldIndex >= agg.sources.length ||
        newIndex < 0 ||
        newIndex >= agg.sources.length ||
        oldIndex == newIndex) {
      return;
    }
    final nextSources = [...agg.sources];
    final item = nextSources.removeAt(oldIndex);
    nextSources.insert(newIndex, item);
    await updateGroupMetadata(agg.copyWith(sources: nextSources));
  }

  /// Inserts or updates a top-priority custom routing rule (used by 1-tap rule creation
  /// from active connections in `ConnectionsLogsScreen`).
  Future<void> upsertQuickCustomRule({
    required RuleMatchType matchType,
    required String value,
    required RuleActionType action,
    String? targetNodeId,
  }) async {
    final v = value.trim();
    if (v.isEmpty) return;
    final routing = state.data.routing;
    final filtered = routing.customRules
        .where(
          (r) =>
              !(r.matchType == matchType &&
                  r.value.trim().toLowerCase() == v.toLowerCase()),
        )
        .toList();
    final created = CustomRouteRule(
      id: generateId('rule'),
      matchType: matchType,
      value: v,
      action: action,
      targetNodeId:
          action == RuleActionType.specificNode ? targetNodeId : null,
    );
    await updateRouting(
      routing.copyWith(customRules: [created, ...filtered]),
    );
  }

  /// Adds a new remote subscription source into [aggGroupId] and fetches it immediately.
  Future<int> addSourceToAggregatedGroup({
    required String aggGroupId,
    required String name,
    required String url,
    String userAgent = kDefaultSubscriptionUserAgent,
    String prefix = '',
  }) async {
    final agg = state.data.groups.where((g) => g.id == aggGroupId).firstOrNull;
    if (agg == null || !agg.isAggregated) return 0;

    final src = SubscriptionSource(
      id: generateId('src'),
      name: name.trim().isEmpty ? tr('Subscription Source') : name.trim(),
      url: url.trim(),
      userAgent: userAgent,
      prefix: prefix,
    );
    final updatedAgg = agg.copyWith(sources: [...agg.sources, src]);
    final nextGroups = state.data.groups
        .map((g) => g.id == aggGroupId ? updatedAgg : g)
        .toList();
    await _persist(state.data.copyWith(groups: nextGroups));
    return refreshAggregatedSource(aggGroupId, src.id);
  }

  Future<void> updateAggregatedSource(
    String aggGroupId,
    SubscriptionSource updatedSource,
  ) async {
    final agg = state.data.groups.where((g) => g.id == aggGroupId).firstOrNull;
    if (agg == null || !agg.isAggregated) return;
    final updatedAgg = agg.copyWith(
      sources: [
        for (final s in agg.sources)
          if (s.id == updatedSource.id) updatedSource else s,
      ],
    );
    await updateGroupMetadata(updatedAgg);
  }

  Future<void> deleteAggregatedSource(
    String aggGroupId,
    String sourceId,
  ) async {
    final agg = state.data.groups.where((g) => g.id == aggGroupId).firstOrNull;
    if (agg == null || !agg.isAggregated) return;
    final updatedAgg = agg.copyWith(
      sources: agg.sources.where((s) => s.id != sourceId).toList(),
    );
    final remainingNodes = state.data.nodes
        .where((n) => !(n.groupId == aggGroupId && n.sourceId == sourceId))
        .toList();
    final finalNodes = _reapplyGroupNamingToNodes(updatedAgg, remainingNodes);
    final nextGroups = state.data.groups
        .map((g) => g.id == aggGroupId ? updatedAgg : g)
        .toList();
    await _persist(
      state.data.copyWith(groups: nextGroups, nodes: finalNodes),
    );
  }

  Future<void> addLocalGroup(String name) async {
    final newGroup = SubscriptionGroup(
      id: generateId('grp'),
      name: name.trim().isEmpty ? tr('Custom Group') : name.trim(),
      orderIndex: state.data.groups.length,
    );
    await _persist(
      state.data.copyWith(
        groups: [...state.data.groups, newGroup],
        settings: state.data.settings.copyWith(selectedGroupId: newGroup.id),
      ),
    );
  }

  Future<void> deleteGroup(String groupId) async {
    if (groupId == 'default' || state.data.groups.length <= 1) return;
    final nextGroups =
        state.data.groups.where((g) => g.id != groupId).toList();
    final nextNodes =
        state.data.nodes.where((n) => n.groupId != groupId).toList();
    var nextSettings = state.data.settings;
    if (nextSettings.selectedGroupId == groupId) {
      final fallbackGroup = nextGroups.first;
      final fallbackNodes =
          nextNodes.where((n) => n.groupId == fallbackGroup.id).toList();
      nextSettings = nextSettings.copyWith(
        selectedGroupId: fallbackGroup.id,
        selectedNodeId:
            fallbackNodes.isNotEmpty ? fallbackNodes.first.id : null,
        clearSelectedNode: fallbackNodes.isEmpty,
      );
    }
    await _persist(
      state.data.copyWith(
        groups: nextGroups,
        nodes: nextNodes,
        settings: nextSettings,
      ),
    );
  }

  // ==================== Latency Testing ====================

  /// Hydrates newly-supported protocol nodes (such as AnyTLS) or missing Full-Profile nodes
  /// from saved `group.rawContent` without losing existing node IDs, latencies, or detour chains.
  ({AppDataSnapshot data, int addedCount}) _hydrateMissingNodesFromRawContent(
    AppDataSnapshot data, {
    String? onlyGroupId,
  }) {
    final addedNodes = <ProxyNode>[];
    for (final group in data.groups) {
      if (onlyGroupId != null && group.id != onlyGroupId) continue;
      final raw = group.rawContent?.trim() ?? '';
      if (raw.isEmpty) continue;

      final existingGroupNodes =
          data.nodes.where((n) => n.groupId == group.id).toList();
      final parsed = SubscriptionParser.parseContent(raw, groupId: group.id);
      if (parsed.nodes.isEmpty) continue;

      if (existingGroupNodes.isEmpty) {
        addedNodes.addAll(parsed.nodes);
        continue;
      }

      final existingNames = {for (final n in existingGroupNodes) n.name};
      final existingKeys = {
        for (final n in existingGroupNodes)
          '${n.protocol.name}|${n.server}:${n.port}|${n.name}',
      };
      for (final candidate in parsed.nodes) {
        final key =
            '${candidate.protocol.name}|${candidate.server}:${candidate.port}|${candidate.name}';
        final shouldAdd = group.isFullProfile
            ? !existingNames.contains(candidate.name)
            : ((candidate.protocol == ProxyProtocol.anytls ||
                    candidate.protocol == ProxyProtocol.wireguard ||
                    candidate.protocol == ProxyProtocol.tsubasa) &&
                !existingKeys.contains(key));
        if (shouldAdd) {
          addedNodes.add(candidate);
          existingNames.add(candidate.name);
          existingKeys.add(key);
        }
      }
    }

    if (addedNodes.isEmpty) {
      return (data: data, addedCount: 0);
    }
    return (
      data: data.copyWith(nodes: [...data.nodes, ...addedNodes]),
      addedCount: addedNodes.length,
    );
  }

  /// Ensures active group always has hydrated ProxyNode items (including newly-supported AnyTLS
  /// nodes from saved raw Clash YAML / sing-box JSON) for disconnected & connected testing.
  Future<List<ProxyNode>> _ensureActiveGroupNodesHydrated() async {
    final group = state.activeGroup;
    final hydrated = _hydrateMissingNodesFromRawContent(
      state.data,
      onlyGroupId: group.id,
    );
    if (hydrated.addedCount > 0) {
      await _persist(hydrated.data);
    }
    return state.activeGroupNodes;
  }

  /// Coalesces per-node latency results into 200ms batches so testing 500+ nodes causes ~5-10 smooth UI updates instead of 500 O(N) rebuilds.
  ({void Function(String nodeId, int ms) onResult, void Function() flush})
      _createBatchedLatencyCollector({required bool isUrlTest}) {
    final pending = <String, int>{};
    Timer? flushTimer;

    void flushNow() {
      flushTimer?.cancel();
      flushTimer = null;
      if (pending.isEmpty) return;
      final batch = Map<String, int>.from(pending);
      pending.clear();
      final now = DateTime.now();
      if (isUrlTest) {
        AxiomCoreFfi.instance.recordNodeHealthBatch(
          _smartFailover.currentNetworkKey,
          batch,
        );
        _scheduleNodeHealthPersist();
      }
      final updated = state.data.nodes.map((n) {
        final ms = batch[n.id];
        if (ms == null) return n;
        return isUrlTest
            ? n.copyWith(latencyMs: ms, clearTcpPing: true, lastTestedAt: now)
            : n.copyWith(tcpPingMs: ms, clearLatency: true, lastTestedAt: now);
      }).toList();
      state = state.copyWith(data: state.data.copyWith(nodes: updated));
    }

    void onResult(String nodeId, int ms) {
      pending[nodeId] = ms;
      flushTimer ??= Timer(const Duration(milliseconds: 200), flushNow);
    }

    return (onResult: onResult, flush: flushNow);
  }

  Future<void> runTcpPingForActiveGroup() async {
    if (state.isTestingLatency) return;
    final targets = await _ensureActiveGroupNodesHydrated();
    if (targets.isEmpty) return;
    state = state.copyWith(isTestingLatency: true);
    final batcher = _createBatchedLatencyCollector(isUrlTest: false);
    try {
      await SpeedTester.batchTcpPing(
        targets,
        concurrency: state.data.settings.urlTestConcurrency,
        onResult: batcher.onResult,
      );
      batcher.flush();
      await _repository?.saveDebounced(state.data);
    } finally {
      batcher.flush();
      state = state.copyWith(isTestingLatency: false);
    }
  }

  Future<void> setGroupSortMode(String groupId, NodeSortMode sortMode) async {
    final nextGroups = state.data.groups
        .map((g) => g.id == groupId ? g.copyWith(sortMode: sortMode) : g)
        .toList();
    await _persist(state.data.copyWith(groups: nextGroups));
  }

  Future<void> _autoSortGroupByLatency(String groupId) async {
    final grp = state.data.groups.where((g) => g.id == groupId).firstOrNull;
    if (grp != null && grp.sortMode != NodeSortMode.latency) {
      final nextGroups = state.data.groups
          .map(
            (g) => g.id == groupId
                ? g.copyWith(sortMode: NodeSortMode.latency)
                : g,
          )
          .toList();
      state = state.copyWith(data: state.data.copyWith(groups: nextGroups));
    }
    await _repository?.save(state.data);
  }

  Future<void> selectAndConnectNode(String nodeId) async {
    final wasConnected = state.connectionState == VpnConnectionState.connected;
    await selectNode(nodeId);
    if (!wasConnected) {
      await connect();
    }
  }

  Future<ProxyNode?> duplicateNode(String nodeId) async {
    final origIdx = state.data.nodes.indexWhere((n) => n.id == nodeId);
    if (origIdx < 0) return null;
    final orig = state.data.nodes[origIdx];
    final copy = orig.copyWith(
      id: generateId('node'),
      name: '${orig.name} (${tr('Copy')})',
      clearLatency: true,
      clearTcpPing: true,
    );
    final nextNodes = [...state.data.nodes];
    nextNodes.insert(origIdx + 1, copy);
    await _persist(state.data.copyWith(nodes: nextNodes));
    return copy;
  }

  Future<String> runTcpPingForSingleNode(String nodeId) async {
    if (state.testingNodeIds.contains(nodeId)) {
      return tr('Latency test already in progress for this node');
    }
    final node = state.data.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (node == null) return tr('Node not found');

    state = state.copyWith(
      testingNodeIds: {...state.testingNodeIds, nodeId},
    );
    try {
      final ms = await SpeedTester.tcpPing(node);
      final updated = state.data.nodes.map((n) {
        if (n.id != nodeId) return n;
        return n.copyWith(tcpPingMs: ms, lastTestedAt: DateTime.now());
      }).toList();
      state = state.copyWith(data: state.data.copyWith(nodes: updated));
      await _repository?.save(state.data);
      return ms > 0
          ? trArgs('"{name}" TCP latency: {ms} ms', {'name': node.name, 'ms': ms})
          : trArgs(
              '"{name}" TCP handshake timed out or refused',
              {'name': node.name},
            );
    } finally {
      final remaining = {...state.testingNodeIds}..remove(nodeId);
      state = state.copyWith(testingNodeIds: remaining);
    }
  }

  /// Shared core executor for both batch group URLTests and single-node URLTests.
  Future<({int okCount, String? errorNote, bool usedTcpFallback})>
      _executeUrlTestTargets({
    required List<ProxyNode> targets,
    required SubscriptionGroup group,
    required int testPortOffset,
  }) async {
    final api = _clashApi;
    int totalOkCount = 0;
    List<ProxyNode> remainingTargets = targets;

    // Case 1: VPN is already connected -> test any already-loaded targets via active Clash API
    if (state.connectionState == VpnConnectionState.connected &&
        api != null &&
        await api.ping()) {
      final loadedNames = await api.getProxyNames();
      String tagOf(ProxyNode n) => group.isFullProfile ? n.name : n.tag;
      final loadedTargets =
          targets.where((n) => loadedNames.contains(tagOf(n))).toList();
      final unloadedTargets =
          targets.where((n) => !loadedNames.contains(tagOf(n))).toList();

      if (loadedTargets.isNotEmpty) {
        final batcher = _createBatchedLatencyCollector(isUrlTest: true);
        try {
          await SpeedTester.batchUrlTest(
            clashApi: api,
            nodes: loadedTargets,
            outboundTagResolver: tagOf,
            testUrl: state.data.settings.urlTestUrl,
            timeoutMs: state.data.settings.urlTestTimeoutMs,
            concurrency: state.data.settings.urlTestConcurrency,
            onResult: (nodeId, ms) {
              if (ms > 0) totalOkCount++;
              batcher.onResult(nodeId, ms);
            },
          );
        } finally {
          batcher.flush();
        }
      }

      if (unloadedTargets.isEmpty) {
        return (okCount: totalOkCount, errorNote: null, usedTcpFallback: false);
      }
      remainingTargets = unloadedTargets;
    }

    final testPort = state.data.settings.clashApiPort + testPortOffset;
    final secret = generateId('t');
    final cfg = SingBoxConfigCompiler.compileEphemeralTestConfig(
      targetNodes: remainingTargets,
      allNodes: state.data.nodes,
      clashApiPort: testPort,
      clashSecret: secret,
      isAndroid: Platform.isAndroid,
    );
    final compactTestJson = jsonEncode(cfg.configMap);

    // Case 2: Android -> spin up TUN-free user-space libbox test core (does not touch active VPN socket!)
    if (Platform.isAndroid && state.androidLibboxAvailable) {
      final startRes = await SingBoxCoreAdapter.startAndroidEphemeralCore(
        compactTestJson,
      );
      if (!startRes.ok) {
        final err = startRes.error ?? tr('Unknown error');
        _appendLog(
          CoreLogEntry(
            timestamp: DateTime.now(),
            level: 'warn',
            message: trArgs(
              'Failed to start ephemeral URLTest core: {err}',
              {'err': err},
            ),
          ),
        );
        return (
          okCount: totalOkCount,
          errorNote: trArgs(
            'Failed to start URLTest core: {err}',
            {'err': err},
          ),
          usedTcpFallback: false,
        );
      }

      final testApi = ClashApiClient(port: testPort, secret: secret);
      try {
        bool ready = false;
        for (int i = 0; i < 20; i++) {
          if (await testApi.ping()) {
            ready = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        if (!ready) {
          return (
            okCount: totalOkCount,
            errorNote: trArgs(
              'Ephemeral URLTest Clash API timed out (port {port} not ready)',
              {'port': testPort},
            ),
            usedTcpFallback: false,
          );
        }
        final batcher = _createBatchedLatencyCollector(isUrlTest: true);
        try {
          await SpeedTester.batchUrlTest(
            clashApi: testApi,
            nodes: remainingTargets,
            testUrl: state.data.settings.urlTestUrl,
            timeoutMs: state.data.settings.urlTestTimeoutMs,
            concurrency: state.data.settings.urlTestConcurrency,
            onResult: (nodeId, ms) {
              if (ms > 0) totalOkCount++;
              batcher.onResult(nodeId, ms);
            },
          );
        } finally {
          batcher.flush();
        }
        return (okCount: totalOkCount, errorNote: null, usedTcpFallback: false);
      } finally {
        testApi.close();
        await SingBoxCoreAdapter.stopAndroidEphemeralCore();
      }
    }

    // Case 3: Disconnected (or testing another group) on Desktop -> spawn ephemeral hidden sing-box
    if (!Platform.isAndroid) {
      final ephemeral = SingBoxCoreAdapter(ephemeralInstance: true);
      final testApi = ClashApiClient(port: testPort, secret: secret);
      try {
        await ephemeral.start(
          CoreStartRequest(
            configJson: compactTestJson,
            clashApiPort: testPort,
            clashSecret: secret,
            mixedPort: 0,
            takeoverMode: InboundTakeoverMode.proxyOnly,
            perAppConfig: const PerAppConfig(),
            nodeDisplayName: 'URLTest',
          ),
        );
        bool ready = false;
        for (int i = 0; i < 35; i++) {
          if (await testApi.ping()) {
            ready = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        if (!ready) {
          return (
            okCount: totalOkCount,
            errorNote: trArgs(
              'Ephemeral URLTest Clash API timed out (port {port} not ready); check firewall or port conflict',
              {'port': testPort},
            ),
            usedTcpFallback: false,
          );
        }
        final batcher = _createBatchedLatencyCollector(isUrlTest: true);
        try {
          await SpeedTester.batchUrlTest(
            clashApi: testApi,
            nodes: remainingTargets,
            testUrl: state.data.settings.urlTestUrl,
            timeoutMs: state.data.settings.urlTestTimeoutMs,
            concurrency: state.data.settings.urlTestConcurrency,
            onResult: (nodeId, ms) {
              if (ms > 0) totalOkCount++;
              batcher.onResult(nodeId, ms);
            },
          );
        } finally {
          batcher.flush();
        }
        return (okCount: totalOkCount, errorNote: null, usedTcpFallback: false);
      } finally {
        testApi.close();
        await ephemeral.stop();
        await ephemeral.dispose();
      }
    }

    // Fallback only when libbox.aar is unavailable
    final tcpBatcher = _createBatchedLatencyCollector(isUrlTest: false);
    try {
      await SpeedTester.batchTcpPing(
        remainingTargets,
        concurrency: state.data.settings.urlTestConcurrency,
        onResult: tcpBatcher.onResult,
      );
    } finally {
      tcpBatcher.flush();
    }
    return (okCount: totalOkCount, errorNote: null, usedTcpFallback: true);
  }

  /// Tests real HTTP 204 latency for a SINGLE node (triggered via right-click / context menu)
  /// and automatically sorts its group by latency upon completion!
  Future<String> runUrlTestForSingleNode(String nodeId) async {
    if (state.testingNodeIds.contains(nodeId)) {
      return tr('Latency test already in progress for this node');
    }
    if (state.isTestingLatency) {
      return tr('Batch group latency test in progress; please wait');
    }
    await _ensureActiveGroupNodesHydrated();
    final node = state.data.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (node == null) return tr('Node not found');
    final group = state.data.groups
            .where((g) => g.id == node.groupId)
            .firstOrNull ??
        state.activeGroup;

    // Prevent concurrent disconnected ephemeral core clashes
    if (state.connectionState != VpnConnectionState.connected &&
        state.testingNodeIds.isNotEmpty) {
      return tr('Please wait for the current single-node test to finish');
    }

    state = state.copyWith(
      testingNodeIds: {...state.testingNodeIds, nodeId},
    );
    try {
      final res = await _executeUrlTestTargets(
        targets: [node],
        group: group,
        testPortOffset: 23,
      );
      if (res.errorNote != null) return res.errorNote!;
      await _autoSortGroupByLatency(group.id);

      final refreshed =
          state.data.nodes.where((n) => n.id == nodeId).firstOrNull;
      final d = res.usedTcpFallback
          ? refreshed?.tcpPingMs
          : refreshed?.latencyMs;
      if (d != null && d > 0) {
        return res.usedTcpFallback
            ? trArgs(
                '"{name}" TCP latency: {ms} ms (sorted by latency)',
                {'name': node.name, 'ms': d},
              )
            : trArgs(
                '"{name}" URL latency: {ms} ms (sorted by latency)',
                {'name': node.name, 'ms': d},
              );
      }
      return trArgs(
        '"{name}" URL latency test timed out or unavailable',
        {'name': node.name},
      );
    } finally {
      final remaining = {...state.testingNodeIds}..remove(nodeId);
      state = state.copyWith(testingNodeIds: remaining);
    }
  }

  Future<String?> runUrlTestForActiveGroup() async {
    if (state.isTestingLatency) return null;
    final targets = await _ensureActiveGroupNodesHydrated();
    if (targets.isEmpty) return tr('No testable nodes in current group');
    state = state.copyWith(isTestingLatency: true);
    try {
      final group = state.activeGroup;
      final res = await _executeUrlTestTargets(
        targets: targets,
        group: group,
        testPortOffset: 17,
      );
      if (res.errorNote != null) return res.errorNote;
      if (res.usedTcpFallback) {
        await _autoSortGroupByLatency(group.id);
        return tr('TCP handshake test completed and sorted by latency');
      }

      // Automatically sort group by latency right after real URLTest completes!
      await _autoSortGroupByLatency(group.id);
      if (res.okCount == 0) {
        return trArgs(
          'Tested {total} nodes: 0 reachable (all timed out or refused)',
          {'total': targets.length},
        );
      }
      return trArgs(
        'Tested {total} nodes: {ok} reachable (sorted by latency)',
        {'total': targets.length, 'ok': res.okCount},
      );
    } finally {
      state = state.copyWith(isTestingLatency: false);
    }
  }

  Future<void> sortActiveGroupByLatency() async {
    await setGroupSortMode(state.activeGroup.id, NodeSortMode.latency);
  }

  // ==================== Routing, DNS & Settings ====================

  void _scheduleLiveCoreReload() {
    _liveReloadTimer?.cancel();
    if (!state.initialized ||
        state.connectionState != VpnConnectionState.connected) {
      return;
    }
    _liveReloadTimer = Timer(const Duration(milliseconds: 350), () async {
      _liveReloadTimer = null;
      if (state.connectionState == VpnConnectionState.connected) {
        await connect();
      }
    });
  }

  Future<void> setRoutingPreset(RoutingPreset preset) async {
    final routing = state.data.routing;
    if (routing.preset == preset &&
        routing.finalActionOverride == null &&
        routing.finalTargetNodeId == null) {
      return;
    }
    await updateRouting(
      routing.copyWith(
        preset: preset,
        clearFinalActionOverride: true,
        clearFinalTargetNode: true,
      ),
    );
  }

  Future<void> updateRouting(RoutingAndDnsConfig routing) async {
    await _persist(state.data.copyWith(routing: routing));
    _syncWindowsTray();
    _scheduleLiveCoreReload();
  }

  /// Updates [TailscaleConfig], persists immediately, and debounces live core reload
  /// when the tunnel is active so multiple quick edits reload cleanly once.
  Future<void> updateTailscaleConfig(TailscaleConfig nextTailscale) async {
    final prev = state.data.settings.tailscale;
    if (nextTailscale == prev) return;
    final nextSettings = state.data.settings.copyWith(tailscale: nextTailscale);
    await _persist(
      state.data.copyWith(settings: nextSettings),
      immediate: true,
    );
    if (!nextTailscale.enabled &&
        (state.tailscaleAuthUrl != null || state.tailscaleConnected)) {
      state = state.copyWith(
        clearTailscaleAuthUrl: true,
        tailscaleConnected: false,
      );
    }
    _scheduleLiveCoreReload();
  }

  /// Stops any running Tailscale endpoint if active, wipes persisted `tsnet` node keys,
  /// and reconnects if the tunnel was active.
  Future<bool> resetTailscaleIdentity() async {
    _liveReloadTimer?.cancel();
    _liveReloadTimer = null;
    final wasConnected = state.connectionState.isActive;
    if (wasConnected) {
      await disconnect();
    }
    state = state.copyWith(
      clearTailscaleAuthUrl: true,
      tailscaleConnected: false,
    );
    final ok = await SingBoxCoreAdapter.clearTailscaleStateDirectory();
    if (wasConnected) {
      await connect();
    }
    return ok;
  }

  Future<void> updateSettings(AppSettings settings) async {
    final prevSettings = state.data.settings;
    final languageChanged = settings.language != prevSettings.language;
    final engineChanged = settings.activeCore != prevSettings.activeCore;
    final closeTrayChanged = settings.closeToTray != prevSettings.closeToTray;
    final acrylicChanged =
        settings.liquidGlassEnabled != prevSettings.liquidGlassEnabled ||
            settings.themePreference != prevSettings.themePreference;
    final hotkeyChanged = settings.hotkeyEnabled != prevSettings.hotkeyEnabled ||
        settings.hotkeyModifiers != prevSettings.hotkeyModifiers ||
        settings.hotkeyVk != prevSettings.hotkeyVk ||
        settings.hotkeyLabel != prevSettings.hotkeyLabel;
    final coreConfigChanged = settings.mixedPort != prevSettings.mixedPort ||
        settings.clashApiPort != prevSettings.clashApiPort ||
        settings.allowLan != prevSettings.allowLan ||
        settings.tunStack != prevSettings.tunStack ||
        settings.tunMtu != prevSettings.tunMtu ||
        settings.strictRoute != prevSettings.strictRoute ||
        settings.logLevel != prevSettings.logLevel ||
        settings.tailscale != prevSettings.tailscale;
    final takeoverChanged = settings.takeoverMode != prevSettings.takeoverMode;
    final themeChanged = languageChanged ||
        settings.primaryColorValue != prevSettings.primaryColorValue ||
        settings.colorStyle != prevSettings.colorStyle ||
        settings.themePreference != prevSettings.themePreference ||
        settings.pureBlack != prevSettings.pureBlack ||
        settings.effectiveLiquidGlassMode !=
            prevSettings.effectiveLiquidGlassMode ||
        settings.floatingNavBar != prevSettings.floatingNavBar ||
        hotkeyChanged;
    final immediatePersist = themeChanged ||
        coreConfigChanged ||
        takeoverChanged ||
        closeTrayChanged ||
        settings.autoCheckUpdates != prevSettings.autoCheckUpdates ||
        settings.ignoredUpdateVersion != prevSettings.ignoredUpdateVersion;
    final wasConnected = state.connectionState == VpnConnectionState.connected;

    AppI18n.setLanguage(settings.language);
    await _persist(
      state.data.copyWith(settings: settings),
      immediate: immediatePersist,
    );
    if (!settings.tailscale.enabled && state.tailscaleAuthUrl != null) {
      state = state.copyWith(clearTailscaleAuthUrl: true);
    }
    if (languageChanged) {
      _lastTrayTooltip = '';
      _lastTrayStatus = '';
      if (Platform.isAndroid) {
        unawaited(SingBoxCoreAdapter.syncAndroidNativeLabels());
        if (wasConnected) {
          unawaited(
            SingBoxCoreAdapter.updateAndroidActiveNodeName(
              state.activeDisplayNodeName,
            ),
          );
        }
      }
    }
    if (Platform.isWindows) {
      if (closeTrayChanged) {
        await WindowsDesktopBridge.setCloseToTray(settings.closeToTray);
      }
      if (acrylicChanged) {
        await _syncWindowsAcrylic(settings);
      }
      if (hotkeyChanged) {
        final hk = await _syncWindowsHotkey(settings);
        state = state.copyWith(windowsHotkeyConflict: hk.conflict);
      }
    }
    _syncWindowsTray();
    _syncSmartAutoStopWatcher(
      settings,
      runImmediateCheck:
          settings.smartAutoStopEnabled != prevSettings.smartAutoStopEnabled ||
              settings.smartAutoStopRules != prevSettings.smartAutoStopRules ||
              settings.smartAutoStopOnCellular !=
                  prevSettings.smartAutoStopOnCellular,
    );
    unawaited(_syncMcpServer(settings));
    if (engineChanged) {
      await disconnect();
      await _coreAdapter?.dispose();
      _coreAdapter = _createCoreAdapter(settings.activeCore);
      _attachCoreStreams();
    } else if (coreConfigChanged && wasConnected) {
      await disconnect();
      await connect();
    }
  }

  Future<void> setTakeoverModeAndReconnectIfNeeded(
    InboundTakeoverMode mode,
  ) async {
    final previousMode = state.data.settings.takeoverMode;
    final wasConnected = state.connectionState.isActive;

    // On Windows, TUN virtual NIC (Wintun) requires either AXIOMTunService or Administrator privileges.
    if (Platform.isWindows &&
        mode == InboundTakeoverMode.tun &&
        WindowsDesktopBridge.isNativeAvailable) {
      final svc = state.windowsTunServiceRunning
          ? (installed: true, running: true)
          : await WindowsDesktopBridge.queryTunServiceStatus();
      if (svc.running != state.windowsTunServiceRunning ||
          svc.installed != state.windowsTunServiceInstalled) {
        state = state.copyWith(
          windowsTunServiceInstalled: svc.installed,
          windowsTunServiceRunning: svc.running,
        );
      }
      final isAdmin = svc.running ||
          state.windowsIsAdmin ||
          await WindowsDesktopBridge.isRunningAsAdmin();
      if (!isAdmin) {
        // Persist TUN mode immediately & flush before UAC elevation so the elevated
        // process always boots directly into TUN mode instead of stale systemProxy.
        await updateSettings(state.data.settings.copyWith(takeoverMode: mode));
        await _repository?.flush();
        _appendLog(
          CoreLogEntry(
            timestamp: DateTime.now(),
            level: 'warn',
            message: tr(
              'TUN adapter mode requires Administrator privileges; requesting Windows UAC elevation...',
            ),
          ),
        );
        final relaunched = await WindowsDesktopBridge.relaunchAsAdmin(
          args: wasConnected
              ? '--elevated-relaunch --auto-connect'
              : '--elevated-relaunch',
        );
        if (!relaunched) {
          final fallback = previousMode == InboundTakeoverMode.tun
              ? InboundTakeoverMode.systemProxy
              : previousMode;
          await updateSettings(
            state.data.settings.copyWith(takeoverMode: fallback),
          );
          state = state.copyWith(
            lastError: trArgs(
              'TUN adapter requires Administrator privileges; UAC cancelled, reverted to "{mode}"',
              {'mode': fallback.shortLabel},
            ),
          );
        }
        return;
      }
    }

    if (previousMode == mode) return;
    await updateSettings(state.data.settings.copyWith(takeoverMode: mode));
    if (wasConnected) {
      await disconnect();
      await connect();
    }
  }

  Future<void> setWindowsAutoStart(bool enabled) async {
    final ok = await WindowsDesktopBridge.setAutoStart(enabled);
    if (ok) {
      state = state.copyWith(windowsAutoStart: enabled);
    }
  }

  Future<bool> setWindowsTunServiceEnabled(bool enabled) async {
    if (!Platform.isWindows) return false;
    final wasTunActive = state.connectionState.isActive &&
        state.data.settings.takeoverMode == InboundTakeoverMode.tun;
    if (!enabled && wasTunActive && !state.windowsIsAdmin) {
      await disconnect();
    }
    final res = await WindowsDesktopBridge.setTunServiceEnabled(enabled);
    state = state.copyWith(
      windowsTunServiceInstalled: res.installed,
      windowsTunServiceRunning: res.running,
    );
    _lastTrayTooltip = '';
    _syncWindowsTray();
    return res.ok;
  }

  Future<bool> relaunchWindowsAsAdmin() async {
    await _repository?.flush();
    return WindowsDesktopBridge.relaunchAsAdmin(
      args: state.connectionState.isActive
          ? '--elevated-relaunch --auto-connect'
          : '--elevated-relaunch',
    );
  }

  Future<void> exitWindowsAppCleanly() async {
    await _repository?.flush();
    await disconnect();
    await WindowsDesktopBridge.disableSystemProxy();
    await WindowsDesktopBridge.exitApp();
  }

  /// Handles `clash://`, `clashmeta://`, `sing-box://`, and `axiom://` one-click imports
  /// on both cold start and warm wakeup across Android & Windows.
  Future<void> handleIncomingDeepLink(String rawLink) async {
    final parsed = SubscriptionDeepLinkParser.parse(rawLink);
    if (parsed == null) {
      state = state.copyWith(
        lastError: tr('Unrecognized quick-import deep link'),
      );
      return;
    }
    state = state.copyWith(clearError: true, clearNotice: true);
    final normalizedUrl = parsed.subscriptionUrl.trim();
    final existing = state.data.groups
        .where((g) => !g.isAggregated && (g.url?.trim() ?? '') == normalizedUrl)
        .firstOrNull;

    try {
      if (existing != null) {
        await updateSettings(
          state.data.settings.copyWith(selectedGroupId: existing.id),
        );
        final count = await refreshSubscription(existing.id);
        state = state.copyWith(
          lastNotice: trArgs(
            'Updated subscription "{name}" ({count} nodes)',
            {'name': existing.name, 'count': count},
          ),
        );
      } else {
        final fallbackHost =
            Uri.tryParse(normalizedUrl)?.host ?? tr('Imported Subscription');
        final count = await addAndFetchSubscription(
          name: parsed.name ?? fallbackHost,
          url: normalizedUrl,
          userAgent: kDefaultSubscriptionUserAgent,
          profileMode: ProfileMode.nodeList,
        );
        final activeName = state.activeGroup.name;
        state = state.copyWith(
          lastNotice: trArgs(
            'Imported subscription "{name}" ({count} nodes)',
            {'name': activeName, 'count': count},
          ),
        );
      }
    } catch (e) {
      final safeMsg = SubscriptionDeepLinkParser.sanitizeErrorText(e)
          .replaceFirst('Bad state: ', '');
      state = state.copyWith(
        lastError: trArgs('Quick import failed: {err}', {'err': safeMsg}),
      );
    }
  }

  // ==================== Connections, Logs & Backup ====================

  Future<void> closeConnection(String id) async {
    await _clashApi?.closeConnection(id);
  }

  Future<void> closeAllConnections() async {
    await _clashApi?.closeAllConnections();
  }

  void clearLogs() {
    _logRingBuffer.clear();
    _logFlushTimer?.cancel();
    _logFlushTimer = null;
    state = state.copyWith(logs: const []);
  }

  String exportBackupJson() {
    return _repository?.exportBackupJson(state.data) ?? '{}';
  }

  Future<bool> exportBackupToFile() async {
    final content = exportBackupJson();
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final suggested =
        'axiom_backup_${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}.json';
    if (Platform.isWindows) {
      return WindowsDesktopBridge.exportBackupFile(
        suggestedName: suggested,
        content: content,
      );
    }
    if (Platform.isAndroid) {
      return SingBoxCoreAdapter.exportAndroidBackupFile(
        suggestedName: suggested,
        content: content,
      );
    }
    return false;
  }

  /// Opens native file dialog to restore `.json` backup. Returns `null` if user cancelled.
  Future<bool?> importBackupFromFile() async {
    String? raw;
    if (Platform.isWindows) {
      raw = await WindowsDesktopBridge.importBackupFile();
    } else if (Platform.isAndroid) {
      raw = await SingBoxCoreAdapter.importAndroidBackupFile();
    }
    if (raw == null) return null;
    await importBackupJson(raw);
    return true;
  }

  Future<void> importBackupJson(String raw) async {
    final repo = _repository;
    if (repo == null) return;
    final parsed = repo.parseBackupJson(raw);
    AppI18n.setLanguage(parsed.settings.language);
    _lastTrayTooltip = '';
    _lastTrayStatus = '';
    await _persist(parsed, immediate: true);
    if (Platform.isWindows) {
      await WindowsDesktopBridge.setCloseToTray(parsed.settings.closeToTray);
      await _syncWindowsAcrylic(parsed.settings);
      final hk = await _syncWindowsHotkey(parsed.settings);
      state = state.copyWith(windowsHotkeyConflict: hk.conflict);
    }
    _syncWindowsTray();
    if (Platform.isAndroid) {
      unawaited(SingBoxCoreAdapter.syncAndroidNativeLabels());
    }
    _scheduleLiveCoreReload();
  }

  WebDavConfig _currentWebDavConfig([AppSettings? overrideSettings]) {
    final s = overrideSettings ?? state.data.settings;
    return WebDavConfig(
      url: s.webdavUrl,
      username: s.webdavUsername,
      password: s.webdavPassword,
      remotePath: s.webdavRemotePath,
    );
  }

  int? get _activeLocalProxyPort =>
      state.connectionState == VpnConnectionState.connected
          ? state.data.settings.mixedPort
          : null;

  Future<void> testWebDavConnection(WebDavConfig config) async {
    await WebDavSyncService.testConnection(
      config: config,
      localProxyPort: _activeLocalProxyPort,
    );
  }

  Future<void> uploadBackupToWebDav({bool silent = false}) async {
    final cfg = _currentWebDavConfig();
    if (!cfg.isConfigured) {
      throw StateError(tr('Configure WebDAV server first'));
    }
    if (!silent) {
      state = state.copyWith(isSyncingWebDav: true);
    }
    try {
      final content = exportBackupJson();
      await WebDavSyncService.uploadBackupJson(
        config: cfg,
        jsonContent: content,
        localProxyPort: _activeLocalProxyPort,
      );
      final now = DateTime.now();
      await _persist(
        state.data.copyWith(
          settings: state.data.settings.copyWith(webdavLastSyncAt: now),
        ),
        immediate: !silent,
        skipWebDavAutoSync: true,
      );
    } finally {
      if (!silent) {
        state = state.copyWith(isSyncingWebDav: false);
      }
    }
  }

  Future<void> restoreBackupFromWebDav() async {
    final repo = _repository;
    if (repo == null) return;
    final cfg = _currentWebDavConfig();
    if (!cfg.isConfigured) {
      throw StateError(tr('Configure WebDAV server first'));
    }
    state = state.copyWith(isSyncingWebDav: true);
    try {
      final rawJson = await WebDavSyncService.downloadBackupJson(
        config: cfg,
        localProxyPort: _activeLocalProxyPort,
      );
      final parsed = repo.parseBackupJson(rawJson);
      final local = state.data.settings;
      // Preserve machine-local ports/takeover/hotkeys & local WebDAV credentials across devices
      final mergedSettings = parsed.settings.copyWith(
        takeoverMode: local.takeoverMode,
        mixedPort: local.mixedPort,
        clashApiPort: local.clashApiPort,
        floatingNavBar: local.floatingNavBar,
        closeToTray: local.closeToTray,
        hotkeyEnabled: local.hotkeyEnabled,
        hotkeyModifiers: local.hotkeyModifiers,
        hotkeyVk: local.hotkeyVk,
        hotkeyLabel: local.hotkeyLabel,
        webdavUrl: local.webdavUrl,
        webdavUsername: local.webdavUsername,
        webdavPassword: local.webdavPassword,
        webdavRemotePath: local.webdavRemotePath,
        webdavAutoSync: local.webdavAutoSync,
        webdavLastSyncAt: DateTime.now(),
        tailscale: local.tailscale.hostname.trim().isNotEmpty
            ? parsed.settings.tailscale.copyWith(
                hostname: local.tailscale.hostname,
              )
            : parsed.settings.tailscale,
      );
      final merged = parsed.copyWith(settings: mergedSettings);
      AppI18n.setLanguage(mergedSettings.language);
      _lastTrayTooltip = '';
      _lastTrayStatus = '';
      await _persist(merged, immediate: true, skipWebDavAutoSync: true);
      if (Platform.isWindows) {
        await _syncWindowsAcrylic(mergedSettings);
      }
      _syncWindowsTray();
      if (Platform.isAndroid) {
        unawaited(SingBoxCoreAdapter.syncAndroidNativeLabels());
      }
      _scheduleLiveCoreReload();
    } finally {
      state = state.copyWith(isSyncingWebDav: false);
    }
  }

  File? get _nodeHealthFile {
    final dir = _repository?.storageDir;
    if (dir == null) return null;
    return File('${dir.path}${Platform.pathSeparator}node_health.json');
  }

  Future<void> _loadNodeHealthHistory() async {
    final f = _nodeHealthFile;
    if (f == null) return;
    try {
      if (await f.exists()) {
        final raw = await f.readAsString();
        if (raw.trim().isNotEmpty) {
          AxiomCoreFfi.instance.importNodeHealthJson(raw);
        }
      }
    } catch (_) {}
  }

  void _scheduleNodeHealthPersist() {
    if (_nodeHealthFile == null) return;
    _nodeHealthDirty = true;
    _healthPersistTimer?.cancel();
    _healthPersistTimer = Timer(const Duration(seconds: 3), () async {
      _healthPersistTimer = null;
      await _flushNodeHealthNow();
    });
  }

  Future<void> _flushNodeHealthNow() async {
    if (!_nodeHealthDirty) return;
    final f = _nodeHealthFile;
    if (f == null) return;
    _nodeHealthDirty = false;
    try {
      final raw = AxiomCoreFfi.instance.exportNodeHealthJson();
      if (raw.isNotEmpty && f.parent.existsSync()) {
        await f.writeAsString(raw, flush: true);
      }
    } catch (_) {}
  }

  void _flushNodeHealthSyncOnCleanup() {
    if (!_nodeHealthDirty) return;
    final f = _nodeHealthFile;
    if (f == null) return;
    _nodeHealthDirty = false;
    try {
      final raw = AxiomCoreFfi.instance.exportNodeHealthJson();
      if (raw.isNotEmpty && f.parent.existsSync()) {
        f.writeAsStringSync(raw, flush: true);
      }
    } catch (_) {}
  }

  void _syncSmartAutoStopWatcher(
    AppSettings settings, {
    bool runImmediateCheck = false,
  }) {
    _smartAutoStopTimer?.cancel();
    _smartAutoStopTimer = null;
    if (!settings.smartAutoStopEnabled) {
      _smartAutoStop.reset();
      if (runImmediateCheck) {
        unawaited(_probeAndUpdatePhysicalNetworkKeyOnly());
      }
      return;
    }
    _smartAutoStopTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_refreshAndEvaluateSmartAutoStop()),
    );
    if (runImmediateCheck) {
      unawaited(_refreshAndEvaluateSmartAutoStop());
    }
  }

  Future<void> _probeAndUpdatePhysicalNetworkKeyOnly() async {
    try {
      final snap = await PhysicalNetworkProber.probe();
      _lastPhysicalNetwork = snap;
      if (snap.hasPhysicalNetwork && snap.networkKey.isNotEmpty) {
        _smartFailover.currentNetworkKey = snap.networkKey;
      }
    } catch (_) {}
  }

  Future<void> _refreshAndEvaluateSmartAutoStop() async {
    try {
      final snap = await PhysicalNetworkProber.probe();
      await _handlePhysicalNetworkUpdate(snap);
    } catch (_) {}
  }

  Future<void> _handlePhysicalNetworkUpdate(
    PhysicalNetworkSnapshot snap,
  ) async {
    _lastPhysicalNetwork = snap;
    if (snap.hasPhysicalNetwork && snap.networkKey.isNotEmpty) {
      _smartFailover.currentNetworkKey = snap.networkKey;
    }
    if (_smartAutoStopEvaluating || !state.initialized) return;
    final settings = state.data.settings;
    if (!settings.smartAutoStopEnabled) return;

    _smartAutoStopEvaluating = true;
    try {
      final decision = _smartAutoStop.evaluateTransition(
        enabled: settings.smartAutoStopEnabled,
        rulesText: settings.smartAutoStopRules,
        stopOnCellular: settings.smartAutoStopOnCellular,
        isTunnelActive: state.connectionState.isActive,
        snapshot: snap,
      );
      if (decision.action == SmartAutoStopAction.pauseTunnel) {
        await disconnect(isAutoPause: true);
        final ruleLabel = decision.matchedRule ?? snap.displaySummary;
        state = state.copyWith(
          lastNotice: trArgs(
            'Smart Auto-Stop paused proxy ({rule})',
            {'rule': ruleLabel},
          ),
        );
      } else if (decision.action == SmartAutoStopAction.resumeTunnel) {
        await connect(isAutoResume: true);
        state = state.copyWith(
          lastNotice: tr('Smart Auto-Stop resumed proxy'),
        );
      }
    } finally {
      _smartAutoStopEvaluating = false;
    }
  }

  AxiomMcpBackend _buildMcpBackend() {
    return AxiomMcpBackend(
      getStatus: () {
        final s = state.data.settings;
        return <String, dynamic>{
          'version': kAxiomVersion,
          'connectionState': state.connectionState.name,
          'activeGroup': state.activeGroup.name,
          'activeGroupId': state.activeGroup.id,
          'activeNode': state.activeDisplayNodeName,
          'selectedNodeId': s.selectedNodeId,
          'nodeSelectionMode': state.effectiveNodeSelectionMode.name,
          'takeoverMode': s.takeoverMode.name,
          'mixedPort': s.mixedPort,
          'routingPreset': state.data.routing.preset.name,
          'exitIp': state.exitIp?.ip,
          'exitCountry': state.exitIp?.countryCode,
          'physicalNetwork': _lastPhysicalNetwork.displaySummary,
          'smartAutoStopPaused': _smartAutoStop.isSmartPaused,
        };
      },
      getNodes: (groupId) {
        final gid = (groupId != null && groupId.trim().isNotEmpty)
            ? groupId.trim()
            : state.activeGroup.id;
        return state.nodesForGroup(gid);
      },
      getGroups: () => state.data.groups,
      getConnections: () => state.connections,
      getFailedConnections: () => state.failedConnections,
      getLogs: () => state.logs,
      getRouting: () => state.data.routing,
      getSelectedNodeId: () => state.data.settings.selectedNodeId,
      simulateRule: (target, port, network) {
        final sim = RuleMatchSimulator.simulate(
          rawInput: target,
          routing: state.data.routing,
          activeGroup: state.activeGroup,
          allNodes: state.data.nodes,
          activeNodeDisplayName: state.activeDisplayNodeName,
          tailscale: state.data.settings.tailscale,
          portOverride: port,
          network: network,
          isAndroid: Platform.isAndroid,
          rulesetPathsByTag: rulesetPathsByTag,
        );
        return <String, dynamic>{
          'target': sim.normalizedTarget,
          'port': sim.port,
          'network': sim.network,
          'action': sim.action.name,
          'matchedRule': sim.matchedRuleTitle,
          'matchDetail': sim.matchedDetail,
          'outbound': sim.outboundLabel,
          'dns': sim.dnsLabel,
        };
      },
      selectNode: (nodeId) => selectNode(nodeId),
      setRoutingPreset: (preset) =>
          updateRouting(state.data.routing.copyWith(preset: preset)),
      updateRouting: (nextRouting) => updateRouting(nextRouting),
    );
  }

  Future<void> _syncMcpServer(AppSettings settings) async {
    if (Platform.isAndroid) return;
    try {
      await AxiomMcpController.instance.applyConfig(
        enabled: settings.mcpEnabled,
        port: settings.mcpPort,
        allowWrite: settings.mcpAllowWrite,
        bearerToken: settings.mcpBearerToken,
        backend: _buildMcpBackend(),
      );
    } catch (e) {
      _appendLog(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'warn',
          message: 'Local MCP server bind failed: $e',
        ),
      );
    }
  }

  void _cleanup() {
    _webdavAutoSyncTimer?.cancel();
    _smartAutoStopTimer?.cancel();
    _healthPersistTimer?.cancel();
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    _autoUpdateTimer?.cancel();
    _startupAutoUpdateTimer?.cancel();
    _connectedAutoUpdateTimer?.cancel();
    _startupAppUpdateTimer?.cancel();
    _logFlushTimer?.cancel();
    _failedFlushTimer?.cancel();
    _liveReloadTimer?.cancel();
    _stopSmartPatrolTimer();
    _cancelExitIpProbe();
    _cancelUnlockProbe();
    _detachTelemetryStreams();
    _clashApi?.close();
    _stateSub?.cancel();
    _bootstrapLogSub?.cancel();
    _desktopEventSub?.cancel();
    _androidDeepLinkSub?.cancel();
    _androidTailscaleAuthSub?.cancel();
    _androidPhysicalNetSub?.cancel();
    unawaited(AxiomMcpController.instance.stop());
    _flushNodeHealthSyncOnCleanup();
    unawaited(_repository?.flush());
    unawaited(_trafficStats?.flush());
    _coreAdapter?.dispose();
  }
}
