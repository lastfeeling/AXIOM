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
import '../core/clash_api/clash_api_client.dart';
import '../core/clash_api/speed_tester.dart';
import '../core/compiler/full_clash_compiler.dart';
import '../core/compiler/singbox_config_compiler.dart';
import '../core/constants/app_version.dart';
import '../core/parser/profile_structure_parser.dart';
import '../core/parser/subscription_parser.dart';
import '../core/storage/app_repository.dart';
import '../core/storage/ruleset_manager.dart';
import '../core/utils/formatters.dart';
import '../models/app_settings.dart';
import '../models/proxy_node.dart';
import '../models/proxy_protocol.dart';
import '../models/routing_config.dart';
import '../models/subscription_group.dart';
import '../models/telemetry.dart';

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
    this.proxyGroups = const [],
    this.isTestingLatency = false,
    this.testingNodeIds = const {},
    this.isUpdatingSubscription = false,
    this.batchUpdateProgress,
    this.refreshErrorsByGroupId = const {},
    this.rulesetStatus,
    this.rulesetUpdateProgress,
    this.lastError,
    this.lastCompiledConfigJson,
    this.androidLibboxAvailable = false,
    this.windowsIsAdmin = false,
    this.windowsAutoStart = false,
  });

  final AppDataSnapshot data;
  final bool initialized;
  final VpnConnectionState connectionState;
  final TrafficSnapshot traffic;
  final List<CoreLogEntry> logs;
  final List<ActiveConnection> connections;
  final List<ProxyGroupStatus> proxyGroups;
  final bool isTestingLatency;
  final Set<String> testingNodeIds;
  final bool isUpdatingSubscription;
  final BatchUpdateProgress? batchUpdateProgress;
  final Map<String, String> refreshErrorsByGroupId;
  final RulesetStatusInfo? rulesetStatus;
  final RulesetUpdateProgress? rulesetUpdateProgress;
  final String? lastError;
  final String? lastCompiledConfigJson;
  final bool androidLibboxAvailable;
  final bool windowsIsAdmin;
  final bool windowsAutoStart;

  static final Expando<Map<String, List<ProxyNode>>> _groupNodesMemo =
      Expando<Map<String, List<ProxyNode>>>('groupNodesMemo');
  static final Expando<String> _displayNameMemo =
      Expando<String>('displayNameMemo');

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
      if (data.nodes.any((n) => n.groupId == g.id) || g.isFullProfile) {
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

  List<ProxyNode> nodesForGroup(String groupId) {
    final perSnapshotCache =
        _groupNodesMemo[data] ??= <String, List<ProxyNode>>{};
    final cached = perSnapshotCache[groupId];
    if (cached != null) return cached;

    final rawList = data.nodes.where((n) => n.groupId == groupId).toList();
    if (rawList.length <= 1) {
      final immutable = List<ProxyNode>.unmodifiable(rawList);
      perSnapshotCache[groupId] = immutable;
      return immutable;
    }

    final group = data.groups.where((g) => g.id == groupId).firstOrNull;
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

  bool get isAutoFastestSelected =>
      !activeGroup.isFullProfile &&
      data.settings.selectedNodeId == kAutoFastestNodeId &&
      activeGroupNodes.length >= 2;

  ProxyNode? get activeNode {
    final id = data.settings.selectedNodeId;
    if (id != null && id != kAutoFastestNodeId) {
      for (final n in data.nodes) {
        if (n.id == id && n.groupId == activeGroup.id) return n;
      }
      for (final n in data.nodes) {
        if (n.id == id) return n;
      }
    }
    final groupNodes = activeGroupNodes;
    return groupNodes.isNotEmpty ? groupNodes.first : null;
  }

  /// Resolves the human-readable leaf node name currently in effect for both
  /// Node Mode and Full Profile Mode (memoized per immutable state + cached YAML structure).
  String get activeDisplayNodeName {
    final memoized = _displayNameMemo[this];
    if (memoized != null) return memoized;
    final computed = _computeActiveDisplayNodeName();
    _displayNameMemo[this] = computed;
    return computed;
  }

  String _computeActiveDisplayNodeName() {
    final group = activeGroup;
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
              return '自动 · ${resolved.name}';
            }
          }
        }
        return '自动选择（最低延迟）';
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
    String? lastCompiledConfigJson,
    bool? androidLibboxAvailable,
    bool? windowsIsAdmin,
    bool? windowsAutoStart,
  }) {
    final nextState = AppUiState(
      data: data ?? this.data,
      initialized: initialized ?? this.initialized,
      connectionState: connectionState ?? this.connectionState,
      traffic: traffic ?? this.traffic,
      logs: logs ?? this.logs,
      connections: connections ?? this.connections,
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
      lastCompiledConfigJson:
          lastCompiledConfigJson ?? this.lastCompiledConfigJson,
      androidLibboxAvailable:
          androidLibboxAvailable ?? this.androidLibboxAvailable,
      windowsIsAdmin: windowsIsAdmin ?? this.windowsIsAdmin,
      windowsAutoStart: windowsAutoStart ?? this.windowsAutoStart,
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
        s.lastCompiledConfigJson,
        s.androidLibboxAvailable,
        s.windowsIsAdmin,
        s.windowsAutoStart,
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
    lastCompiledConfigJson: core.$13,
    androidLibboxAvailable: core.$14,
    windowsIsAdmin: core.$15,
    windowsAutoStart: core.$16,
  );
});

final liveTrafficProvider = Provider<TrafficSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.traffic)),
);

class AppStateNotifier extends Notifier<AppUiState> {
  AppRepository? _repository;
  RulesetPaths? _rulesetPaths;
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
  Timer? _autoUpdateTimer;
  Timer? _startupAutoUpdateTimer;
  Timer? _connectedAutoUpdateTimer;
  Timer? _logFlushTimer;

  final ListQueue<CoreLogEntry> _logRingBuffer = ListQueue<CoreLogEntry>();
  final Map<String, ({int failures, DateTime lastFailAt})> _autoUpdateBackoff =
      {};

  int _telemetryGen = 0;
  int _monitorScreenWatchers = 0;
  bool _isAppForeground = true;
  DateTime _lastTraySyncAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastTrayTooltip = '';

  @override
  AppUiState build() {
    ref.onDispose(_cleanup);
    _lifecycleListener = AppLifecycleListener(
      onShow: _handleForegroundResumed,
      onResume: _handleForegroundResumed,
      onHide: _handleBackgroundPaused,
      onPause: _handleBackgroundPaused,
      onDetach: () {
        unawaited(_repository?.flush());
      },
    );
    Future.microtask(initialize);
    return AppUiState(data: AppDataSnapshot.initial());
  }

  void _handleForegroundResumed() {
    if (_isAppForeground) return;
    _isAppForeground = true;
    if (state.connectionState == VpnConnectionState.connected) {
      unawaited(_attachTelemetryStreams());
    }
  }

  void _handleBackgroundPaused() {
    if (!_isAppForeground) return;
    _isAppForeground = false;
    // Pause all Dart telemetry WebSockets when backgrounded / screen-off / hidden to tray!
    // Android notifications run natively via libbox CommandClient (gated by SCREEN_OFF).
    _detachTelemetryStreams();
    unawaited(_repository?.flush());
  }

  /// Called when `ConnectionsLogsScreen` mounts so `/connections` & `/logs` streams run strictly on-demand.
  void enterMonitorScreen() {
    _monitorScreenWatchers++;
    _flushLogsNow();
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
      _coreLogSub?.cancel();
      _coreLogSub = null;
      _connSub?.cancel();
      _connSub = null;
    }
  }

  Future<void> initialize() async {
    if (state.initialized) return;
    final supportDir = await getApplicationSupportDirectory();
    _repository = AppRepository(storageDir: supportDir);
    final loaded = await _repository!.load();
    _rulesetPaths = await RulesetManager.ensureExtracted();
    final rsStatus = await RulesetManager.loadStatus();

    _coreAdapter = _createCoreAdapter(loaded.settings.activeCore);
    _attachCoreStreams();

    final libboxOk = await SingBoxCoreAdapter.isAndroidLibboxAvailable();
    final initialVpnState = await _coreAdapter!.queryStatus();

    var effectiveLoaded = loaded;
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
    var shouldAutoConnect = false;
    if (Platform.isWindows) {
      final desktopInit = await WindowsDesktopBridge.getInitialDesktopState();
      winAdmin = desktopInit.isAdmin;
      winAutoStart = desktopInit.autoStart;
      shouldAutoConnect = desktopInit.autoConnect;
      if (desktopInit.nativeAvailable &&
          !winAdmin &&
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
      _attachWindowsDesktopEvents();
    }

    state = state.copyWith(
      data: effectiveLoaded,
      initialized: true,
      connectionState: initialVpnState,
      rulesetStatus: rsStatus,
      androidLibboxAvailable: libboxOk,
      windowsIsAdmin: winAdmin,
      windowsAutoStart: winAutoStart,
    );
    _syncWindowsTray();
    _startAutoUpdateScheduler();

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
      () => unawaited(_checkAutoUpdateSubscriptions()),
    );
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
            message: '自动更新订阅「${group.name}」成功（每 ${hours}h），共 $count 个节点',
          ),
        );
      } catch (e) {
        final prevFails = _autoUpdateBackoff[group.id]?.failures ?? 0;
        _autoUpdateBackoff[group.id] =
            (failures: prevFails + 1, lastFailAt: DateTime.now());
        _appendLog(
          CoreLogEntry(
            timestamp: DateTime.now(),
            level: 'warn',
            message: '自动更新订阅「${group.name}」失败: $e',
          ),
        );
      }
    }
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
        case 'requestExit':
          await exitWindowsAppCleanly();
      }
    });
  }

  void _syncWindowsTray({String? speedLine}) {
    if (!Platform.isWindows) return;
    final now = DateTime.now();
    if (speedLine != null &&
        now.difference(_lastTraySyncAt) < const Duration(seconds: 3)) {
      return;
    }
    final connected = state.connectionState == VpnConnectionState.connected;
    final settings = state.data.settings;
    final mode = settings.takeoverMode;
    final port = settings.mixedPort;
    final allowLan = settings.allowLan;
    final node = state.activeDisplayNodeName;
    final tip = connected
        ? 'AXIOM · ${mode.shortLabel} [mixed:$port]\n$node${speedLine != null ? '\n$speedLine' : ''}'
        : 'AXIOM · 未连接 (${mode.shortLabel} · mixed:$port)';
    if (tip == _lastTrayTooltip && speedLine != null) return;
    _lastTrayTooltip = tip;
    _lastTraySyncAt = now;
    unawaited(
      WindowsDesktopBridge.updateTrayStatus(
        connected: connected,
        mode: mode.name,
        tooltip: tip,
        mixedPort: port,
        allowLan: allowLan,
      ),
    );
  }

  ProxyCoreAdapter _createCoreAdapter(CoreEngineType engine) => switch (engine) {
        CoreEngineType.singBox => SingBoxCoreAdapter(),
        CoreEngineType.xray => DesktopExternalCoreAdapter(CoreEngineType.xray),
        CoreEngineType.mihomo => DesktopExternalCoreAdapter(CoreEngineType.mihomo),
      };

  void _attachCoreStreams() {
    _stateSub?.cancel();
    _bootstrapLogSub?.cancel();
    final adapter = _coreAdapter;
    if (adapter == null) return;

    _stateSub = adapter.stateStream.listen((vpnState) {
      state = state.copyWith(connectionState: vpnState);
      if (vpnState == VpnConnectionState.disconnected) {
        _detachTelemetryStreams();
        state = state.copyWith(
          traffic: const TrafficSnapshot(),
          connections: const [],
          proxyGroups: const [],
        );
      }
    });

    _bootstrapLogSub = adapter.bootstrapLogStream.listen(_appendLog);
  }

  void _appendLog(CoreLogEntry entry) {
    _logRingBuffer.addLast(entry);
    while (_logRingBuffer.length > 500) {
      _logRingBuffer.removeFirst();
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

  void _flushLogsNow() {
    _logFlushTimer?.cancel();
    _logFlushTimer = null;
    state = state.copyWith(
      logs: List<CoreLogEntry>.unmodifiable(_logRingBuffer),
    );
  }

  Future<void> _persist(AppDataSnapshot nextData) async {
    state = state.copyWith(data: nextData);
    unawaited(_repository?.saveDebounced(nextData));
  }

  // ==================== Connection Control ====================

  Future<void> toggleConnect() async {
    if (state.connectionState.isActive) {
      await disconnect();
    } else {
      await connect();
    }
  }

  Future<void> connect() async {
    state = state.copyWith(clearError: true);
    final adapter = _coreAdapter;
    if (adapter == null) return;

    try {
      final group = state.activeGroup;
      final settings = state.data.settings;
      final routing = state.data.routing;
      final rulesetPaths = _rulesetPaths ?? const RulesetPaths();

      final clashSecret = generateId('sec');
      final includeTun = settings.takeoverMode == InboundTakeoverMode.tun;
      final isAndroid = Platform.isAndroid;

      late final CompiledSingBoxConfig compiled;
      late final String displayName;

      if (group.isFullProfile &&
          group.rawContent != null &&
          group.rawContent!.trim().isNotEmpty) {
        displayName = state.activeDisplayNodeName;
        final extraChainedNodes = state.data.nodes
            .where((n) => n.groupId == group.id && n.isChained)
            .toList();
        final allNodesById = {for (final n in state.data.nodes) n.id: n};
        if (group.rawFormat == RawProfileFormat.clashYaml) {
          compiled = FullClashProfileCompiler.compile(
            yamlText: group.rawContent!,
            routing: routing,
            settings: settings,
            rulesetPaths: rulesetPaths,
            clashSecret: clashSecret,
            includeTun: includeTun,
            isAndroid: isAndroid,
            selectedGroupOverrides: group.selectedGroupOverrides,
            extraChainedNodes: extraChainedNodes,
            allNodesById: allNodesById,
          );
        } else {
          compiled = SingBoxConfigCompiler.compileRawSingBoxProfile(
            rawJson: group.rawContent!,
            routing: routing,
            settings: settings,
            clashSecret: clashSecret,
            includeTun: includeTun,
            isAndroid: isAndroid,
            selectedGroupOverrides: group.selectedGroupOverrides,
            extraChainedNodes: extraChainedNodes,
            allNodesById: allNodesById,
          );
        }
      } else {
        final node = state.activeNode;
        if (node == null) {
          state = state.copyWith(lastError: '当前分组没有可用节点，请先导入订阅或添加节点');
          return;
        }
        final useAutoFastest = state.isAutoFastestSelected;
        displayName = useAutoFastest ? '自动选择（最低延迟）' : node.name;
        compiled = SingBoxConfigCompiler.compileNodeMode(
          activeNode: node,
          allNodes: state.data.nodes,
          groupNodes: state.activeGroupNodes,
          routing: routing,
          settings: settings,
          rulesetPaths: rulesetPaths,
          clashSecret: clashSecret,
          includeTun: includeTun,
          isAndroid: isAndroid,
          useAutoFastest: useAutoFastest,
        );
      }

      final configJson = jsonEncode(compiled.configMap);
      state = state.copyWith(lastCompiledConfigJson: configJson);

      _appendLog(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'info',
          message:
              '准备启动 ${adapter.displayName} (${group.profileMode.displayName}) -> $displayName',
        ),
      );

      await adapter.start(
        CoreStartRequest(
          configJson: configJson,
          clashApiPort: compiled.clashApiPort,
          clashSecret: compiled.clashSecret,
          mixedPort: compiled.mixedPort,
          takeoverMode: settings.takeoverMode,
          perAppConfig: routing.perAppConfig,
          nodeDisplayName: displayName,
        ),
      );

      _clashApi?.close();
      _clashApi = ClashApiClient(
        port: compiled.clashApiPort,
        secret: compiled.clashSecret,
      );
      _syncWindowsTray();
      unawaited(_attachTelemetryStreams());
      _scheduleAutoUpdateOnConnected();
    } on WindowsUacRequiredException {
      _appendLog(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'warn',
          message: 'TUN 虚拟网卡需要管理员权限，正在请求 Windows UAC 提权重启...',
        ),
      );
      final relaunched = await WindowsDesktopBridge.relaunchAsAdmin();
      if (!relaunched) {
        state = state.copyWith(
          connectionState: VpnConnectionState.disconnected,
          lastError: '已取消 UAC 管理员授权；您也可以切换为免管理员的「系统代理」模式直接连接',
        );
      }
    } catch (e) {
      state = state.copyWith(
        connectionState: VpnConnectionState.error,
        lastError: e.toString(),
      );
      _appendLog(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'error',
          message: '启动失败: $e',
        ),
      );
    }
  }

  Future<void> disconnect() async {
    _detachTelemetryStreams();
    _clashApi?.close();
    _clashApi = null;
    await _coreAdapter?.stop();
    state = state.copyWith(
      connectionState: VpnConnectionState.disconnected,
      traffic: const TrafficSnapshot(),
      connections: const [],
      proxyGroups: const [],
    );
    _lastTrayTooltip = '';
    _syncWindowsTray();
  }

  Future<void> _attachTelemetryStreams() async {
    _detachTelemetryStreams();
    final gen = ++_telemetryGen;
    final api = _clashApi;
    if (api == null || !_isAppForeground) return;

    // Wait up to 3s for Clash API controller to become responsive
    bool ready = false;
    for (int i = 0; i < 10; i++) {
      if (await api.ping()) {
        ready = true;
        break;
      }
      if (gen != _telemetryGen || !_isAppForeground) return;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    if (gen != _telemetryGen || !_isAppForeground) return;
    if (!ready) {
      _appendLog(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'warn',
          message: 'Clash 控制面暂未响应（若为模拟模式或无 libbox.aar 则属正常）',
        ),
      );
      return;
    }

    // Load proxy groups immediately and sync leaf node name to Android notification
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

    if (gen != _telemetryGen || !_isAppForeground) return;

    _trafficSub = api.watchTraffic().listen(
      (pair) {
        if (!_isAppForeground) return;
        final prev = state.traffic;
        final nextTotalUp = prev.totalUpBytes + pair.$1;
        final nextTotalDown = prev.totalDownBytes + pair.$2;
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
        state = state.copyWith(
          connections: snap.connections,
          traffic: state.traffic.copyWith(
            totalUpBytes: snap.totalUp,
            totalDownBytes: snap.totalDown,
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
  }

  // ==================== Group & Node Management ====================

  Future<void> selectGroup(String groupId) async {
    final groupNodes = state.nodesForGroup(groupId);
    final nextSettings = state.data.settings.copyWith(
      selectedGroupId: groupId,
      selectedNodeId: groupNodes.isNotEmpty ? groupNodes.first.id : null,
      clearSelectedNode: groupNodes.isEmpty,
    );
    await _persist(state.data.copyWith(settings: nextSettings));
  }

  /// Enables sing-box `urltest` automatic lowest-latency selection for the active Node List group.
  Future<void> selectAutoFastest() async {
    final group = state.activeGroup;
    if (group.isFullProfile || state.activeGroupNodes.length < 2) return;
    final nextSettings = state.data.settings.copyWith(
      selectedGroupId: group.id,
      selectedNodeId: kAutoFastestNodeId,
    );
    await _persist(state.data.copyWith(settings: nextSettings));

    if (state.connectionState == VpnConnectionState.connected &&
        _clashApi != null) {
      try {
        await _clashApi!.selectProxy('proxy', kAutoFastestOutboundTag);
        unawaited(
          SingBoxCoreAdapter.updateAndroidActiveNodeName('自动选择（最低延迟）'),
        );
      } catch (_) {
        await connect();
      }
    }
  }

  Future<void> selectNode(String nodeId) async {
    final target = state.data.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (target == null) return;
    final nextSettings = state.data.settings.copyWith(
      selectedGroupId: target.groupId,
      selectedNodeId: target.id,
    );
    await _persist(state.data.copyWith(settings: nextSettings));

    // Hot-switch node via Clash API if connected in Node Mode!
    if (state.connectionState == VpnConnectionState.connected &&
        !state.activeGroup.isFullProfile &&
        _clashApi != null) {
      try {
        await _clashApi!.selectProxy('proxy', target.tag);
        unawaited(SingBoxCoreAdapter.updateAndroidActiveNodeName(target.name));
        _appendLog(
          CoreLogEntry(
            timestamp: DateTime.now(),
            level: 'info',
            message: '已无感热切换节点至: ${target.name}',
          ),
        );
      } catch (_) {
        // Node might belong to another group not loaded in selector; restart smoothly
        await connect();
      }
    }
  }

  /// Selects a member inside a Full Profile policy group.
  /// Works OFFLINE (persisting selection to apply on next connect) AND hot-switches live when connected!
  Future<void> selectClashGroupProxy(String groupName, String targetName) async {
    final activeGrp = state.activeGroup;
    final nextOverrides = <String, String>{
      ...activeGrp.selectedGroupOverrides,
      groupName: targetName,
    };
    final updatedGroup =
        activeGrp.copyWith(selectedGroupOverrides: nextOverrides);
    final nextGroups = state.data.groups
        .map((g) => g.id == updatedGroup.id ? updatedGroup : g)
        .toList();
    await _persist(state.data.copyWith(groups: nextGroups));

    final api = _clashApi;
    if (state.connectionState == VpnConnectionState.connected && api != null) {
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
      } catch (_) {}
    }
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
      ),
    );
  }

  Future<({int succeeded, int failed})> updateRulesetsOnline() async {
    if (state.rulesetUpdateProgress != null) {
      return (succeeded: 0, failed: 0);
    }
    final total = RulesetManager.allRuleSetTags.length;
    state = state.copyWith(
      rulesetUpdateProgress: RulesetUpdateProgress(
        total: total,
        completed: 0,
        succeeded: 0,
        failed: 0,
      ),
    );
    try {
      final isConnected = state.connectionState == VpnConnectionState.connected;
      final res = await RulesetManager.updateAllOnline(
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
      return (node: null, error: '所选前置节点或落地节点不存在');
    }
    if (relayNodeId == landingNodeId) {
      return (node: null, error: '前置中转节点不能与落地节点相同');
    }

    // Check existing relay chain depth (new node adds +1 hop, max 8 hops)
    final visited = <String>{};
    String? cursor = relay.id;
    int depth = 1;
    while (cursor != null && cursor.isNotEmpty) {
      if (visited.contains(cursor)) {
        return (node: null, error: '前置节点链路存在循环依赖');
      }
      visited.add(cursor);
      depth++;
      if (depth > 8) {
        return (node: null, error: '代理链层级过深（最多支持 8 级）');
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
      return (importedCount: 0, importedFullProfile: false, error: '内容为空');
    }

    // If user pasted an http(s) subscription URL directly, auto-create & fetch subscription!
    if ((trimmed.startsWith('http://') || trimmed.startsWith('https://')) &&
        !trimmed.contains('\n')) {
      try {
        final count = await addAndFetchSubscription(
          name: customGroupName ?? '导入订阅',
          url: trimmed,
          userAgent: 'clash.meta/v1.18.0',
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
    final parsed = trimmed.length > 16384
        ? await Isolate.run(
            () => SubscriptionParser.parseContent(
              trimmed,
              groupId: targetGroupId,
            ),
          )
        : SubscriptionParser.parseContent(trimmed, groupId: targetGroupId);

    if (parsed.nodes.isEmpty && !parsed.isFullProfileCapable) {
      return (
        importedCount: 0,
        importedFullProfile: false,
        error: '未能识别有效代理链接、Clash YAML 或 sing-box JSON',
      );
    }

    if (asFullProfileIfPossible && parsed.isFullProfileCapable) {
      final newGroupId = generateId('grp');
      final newGroup = SubscriptionGroup(
        id: newGroupId,
        name: customGroupName ??
            '完整配置 (${parsed.rawFormat.displayName})',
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
        '已开启「仅在连接时更新（防 IP 地址泄露）」，请先连接代理后再拉取订阅',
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

      final effectiveName =
          (name.trim().isEmpty || name == '导入订阅') &&
                  fetched.suggestedName != null
              ? fetched.suggestedName!
              : name.trim();

      final useFull = profileMode == ProfileMode.fullProfile &&
          fetched.parsed.isFullProfileCapable;

      final group = SubscriptionGroup(
        id: groupId,
        name: effectiveName.isEmpty ? '远程订阅' : effectiveName,
        url: url.trim(),
        userAgent: userAgent,
        profileMode: useFull ? ProfileMode.fullProfile : ProfileMode.nodeList,
        rawFormat: fetched.parsed.rawFormat,
        rawContent: useFull ? fetched.parsed.rawContent : null,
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
        '分组「${group.name}」已开启「仅在连接时更新（防 IP 地址泄露）」，请先连接代理后再更新',
      );
    }

    state = state.copyWith(isUpdatingSubscription: true, clearError: true);
    try {
      final fetched = await SubscriptionParser.fetchRemote(
        url: group.url!,
        groupId: groupId,
        userAgent: group.userAgent,
        localProxyPort: isConnected ? settings.mixedPort : null,
      );

      final useFull = group.profileMode == ProfileMode.fullProfile &&
          fetched.parsed.isFullProfileCapable;

      final updatedGroup = group.copyWith(
        rawFormat: fetched.parsed.rawFormat,
        rawContent: useFull ? fetched.parsed.rawContent : null,
        clearRawContent: !useFull,
        lastUpdatedAt: DateTime.now(),
        trafficInfo: fetched.trafficInfo ?? group.trafficInfo,
      );

      final nextGroups = state.data.groups
          .map((g) => g.id == groupId ? updatedGroup : g)
          .toList();
      final oldGroupNodesById = {
        for (final n in state.data.nodes)
          if (n.groupId == groupId) n.id: n,
      };
      final newGroupNodesByName = {
        for (final n in fetched.parsed.nodes) n.name: n,
      };
      // Preserve user-created chained nodes in this group across remote refreshes,
      // and re-link any relay node IDs that were regenerated by name match!
      final preservedChains = state.data.nodes
          .where((n) => n.groupId == groupId && n.isChained)
          .map((chained) {
        final oldRelay = oldGroupNodesById[chained.detourNodeId];
        if (oldRelay != null) {
          final remapped = newGroupNodesByName[oldRelay.name];
          if (remapped != null) {
            return chained.copyWith(detourNodeId: remapped.id);
          }
        }
        return chained;
      }).toList();

      // Also re-link chained nodes in OTHER groups whose relay was in this refreshed group!
      final otherNodes = state.data.nodes
          .where((n) => n.groupId != groupId)
          .map((n) {
        if (!n.isChained) return n;
        final oldRelay = oldGroupNodesById[n.detourNodeId];
        if (oldRelay != null) {
          final remapped = newGroupNodesByName[oldRelay.name];
          if (remapped != null) {
            return n.copyWith(detourNodeId: remapped.id);
          }
        }
        return n;
      }).toList();
      final nextNodes = [
        ...otherNodes,
        ...fetched.parsed.nodes,
        ...preservedChains,
      ];

      var nextSettings = state.data.settings;
      if (nextSettings.selectedGroupId == groupId &&
          nextSettings.selectedNodeId != kAutoFastestNodeId &&
          fetched.parsed.nodes.isNotEmpty) {
        nextSettings = nextSettings.copyWith(
          selectedNodeId: fetched.parsed.nodes.first.id,
        );
      }

      if (state.refreshErrorsByGroupId.containsKey(groupId)) {
        final nextErrs = Map<String, String>.from(state.refreshErrorsByGroupId)
          ..remove(groupId);
        state = state.copyWith(refreshErrorsByGroupId: nextErrs);
      }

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

  /// Concurrent fault-tolerant batch refresh for all remote subscriptions (4 workers).
  /// Single subscription failures (timeout / anti-IP-leak guard / bad payload) never cancel peers.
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

    final settings = state.data.settings;
    final isConnected = state.connectionState == VpnConnectionState.connected;
    final queue = Queue<SubscriptionGroup>.from(remotes);
    final workerCount = remotes.length < 4 ? remotes.length : 4;

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final group = queue.removeFirst();
        try {
          final requireConnected = group.effectiveUpdateOnlyWhenConnected(
            globalDefault: settings.updateSubOnlyWhenConnected,
          );
          if (requireConnected && !isConnected) {
            throw StateError('已开启仅连接更新');
          }

          final fetched = await SubscriptionParser.fetchRemote(
            url: group.url!,
            groupId: group.id,
            userAgent: group.userAgent,
            localProxyPort: isConnected ? settings.mixedPort : null,
          );

          final latestGroup = state.data.groups
                  .where((g) => g.id == group.id)
                  .firstOrNull ??
              group;
          final useFull = latestGroup.profileMode == ProfileMode.fullProfile &&
              fetched.parsed.isFullProfileCapable;
          final updatedGroup = latestGroup.copyWith(
            rawFormat: fetched.parsed.rawFormat,
            rawContent: useFull ? fetched.parsed.rawContent : null,
            clearRawContent: !useFull,
            lastUpdatedAt: DateTime.now(),
            trafficInfo: fetched.trafficInfo ?? latestGroup.trafficInfo,
          );

          final oldById = {
            for (final n in state.data.nodes)
              if (n.groupId == group.id) n.id: n,
          };
          final newByName = {
            for (final n in fetched.parsed.nodes) n.name: n,
          };
          ProxyNode relink(ProxyNode n) {
            if (!n.isChained) return n;
            final oldRelay = oldById[n.detourNodeId];
            final remapped =
                oldRelay != null ? newByName[oldRelay.name] : null;
            return remapped != null ? n.copyWith(detourNodeId: remapped.id) : n;
          }

          final preservedChains = state.data.nodes
              .where((n) => n.groupId == group.id && n.isChained)
              .map(relink)
              .toList();
          final otherNodes = state.data.nodes
              .where((n) => n.groupId != group.id)
              .map(relink)
              .toList();

          final nextGroups = state.data.groups
              .map((g) => g.id == group.id ? updatedGroup : g)
              .toList();
          final nextNodes = [
            ...otherNodes,
            ...fetched.parsed.nodes,
            ...preservedChains,
          ];

          var nextSettings = state.data.settings;
          if (nextSettings.selectedGroupId == group.id &&
              nextSettings.selectedNodeId != kAutoFastestNodeId &&
              fetched.parsed.nodes.isNotEmpty) {
            nextSettings = nextSettings.copyWith(
              selectedNodeId: fetched.parsed.nodes.first.id,
            );
          }

          await _persist(
            state.data.copyWith(
              groups: nextGroups,
              nodes: nextNodes,
              settings: nextSettings,
            ),
          );
          succeeded++;
        } catch (e) {
          failed++;
          errors[group.id] = e.toString().replaceFirst('Bad state: ', '');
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
    await _persist(state.data.copyWith(groups: nextGroups));
  }

  Future<void> addLocalGroup(String name) async {
    final newGroup = SubscriptionGroup(
      id: generateId('grp'),
      name: name.trim().isEmpty ? '自定义分组' : name.trim(),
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
            : (candidate.protocol == ProxyProtocol.anytls &&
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
      final updated = state.data.nodes.map((n) {
        final ms = batch[n.id];
        if (ms == null) return n;
        return isUrlTest
            ? n.copyWith(latencyMs: ms, lastTestedAt: now)
            : n.copyWith(tcpPingMs: ms, lastTestedAt: now);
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
      name: '${orig.name} (副本)',
      clearLatency: true,
      clearTcpPing: true,
    );
    final nextNodes = [...state.data.nodes];
    nextNodes.insert(origIdx + 1, copy);
    await _persist(state.data.copyWith(nodes: nextNodes));
    return copy;
  }

  Future<String> runTcpPingForSingleNode(String nodeId) async {
    if (state.testingNodeIds.contains(nodeId)) return '该节点正在测速中';
    final node = state.data.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (node == null) return '未找到该节点';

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
          ? '「${node.name}」TCP 握手延迟: $ms ms'
          : '「${node.name}」TCP 握手超时或被拒绝';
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
        final err = startRes.error ?? '未知错误';
        _appendLog(
          CoreLogEntry(
            timestamp: DateTime.now(),
            level: 'warn',
            message: '真延迟临时内核启动失败: $err',
          ),
        );
        return (
          okCount: totalOkCount,
          errorNote: '真延迟测速内核启动失败：$err',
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
            errorNote: '临时测速内核 Clash API 启动超时（端口 $testPort 未就绪）',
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
            errorNote: '临时测速内核 Clash API 启动超时（端口 $testPort 未就绪），请检查防火墙或端口占用',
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
    if (state.testingNodeIds.contains(nodeId)) return '该节点正在测速中';
    if (state.isTestingLatency) return '正在执行分组批量测速，请稍候';
    await _ensureActiveGroupNodesHydrated();
    final node = state.data.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (node == null) return '未找到该节点';
    final group = state.data.groups
            .where((g) => g.id == node.groupId)
            .firstOrNull ??
        state.activeGroup;

    // Prevent concurrent disconnected ephemeral core clashes
    if (state.connectionState != VpnConnectionState.connected &&
        state.testingNodeIds.isNotEmpty) {
      return '请等待当前单节点测速完成后再试';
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
        return '「${node.name}」${res.usedTcpFallback ? 'TCP' : '真连接'}延迟: $d ms（已按延迟自动排序）';
      }
      return '「${node.name}」真连接测速超时或不可用';
    } finally {
      final remaining = {...state.testingNodeIds}..remove(nodeId);
      state = state.copyWith(testingNodeIds: remaining);
    }
  }

  Future<String?> runUrlTestForActiveGroup() async {
    if (state.isTestingLatency) return null;
    final targets = await _ensureActiveGroupNodesHydrated();
    if (targets.isEmpty) return '当前分组没有可测速节点';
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
        return '已完成 TCP 握手测速并自动排序';
      }

      // Automatically sort group by latency right after real URLTest completes!
      await _autoSortGroupByLatency(group.id);
      if (res.okCount == 0) {
        return '已完成 ${targets.length} 个节点真延迟测速：0 个可用（全部超时或被服务端拒绝）';
      }
      return '已完成 ${targets.length} 个节点真延迟测速：${res.okCount} 个可用（已自动按延迟排序）';
    } finally {
      state = state.copyWith(isTestingLatency: false);
    }
  }

  Future<void> sortActiveGroupByLatency() async {
    await setGroupSortMode(state.activeGroup.id, NodeSortMode.latency);
  }

  // ==================== Routing, DNS & Settings ====================

  Future<void> updateRouting(RoutingAndDnsConfig routing) async {
    await _persist(state.data.copyWith(routing: routing));
  }

  Future<void> updateSettings(AppSettings settings) async {
    final prevSettings = state.data.settings;
    final engineChanged = settings.activeCore != prevSettings.activeCore;
    final closeTrayChanged = settings.closeToTray != prevSettings.closeToTray;
    final acrylicChanged =
        settings.liquidGlassEnabled != prevSettings.liquidGlassEnabled ||
            settings.themePreference != prevSettings.themePreference;
    final bindingChanged = settings.mixedPort != prevSettings.mixedPort ||
        settings.allowLan != prevSettings.allowLan;
    final wasConnected = state.connectionState == VpnConnectionState.connected;

    await _persist(state.data.copyWith(settings: settings));
    if (Platform.isWindows) {
      if (closeTrayChanged) {
        await WindowsDesktopBridge.setCloseToTray(settings.closeToTray);
      }
      if (acrylicChanged) {
        await _syncWindowsAcrylic(settings);
      }
    }
    _syncWindowsTray();
    if (engineChanged) {
      await disconnect();
      await _coreAdapter?.dispose();
      _coreAdapter = _createCoreAdapter(settings.activeCore);
      _attachCoreStreams();
    } else if (bindingChanged && wasConnected) {
      await disconnect();
      await connect();
    }
  }

  Future<void> setTakeoverModeAndReconnectIfNeeded(
    InboundTakeoverMode mode,
  ) async {
    final previousMode = state.data.settings.takeoverMode;
    final wasConnected = state.connectionState.isActive;

    // On Windows, TUN virtual NIC (Wintun) requires Administrator privileges.
    // Prompt Windows UAC elevation relaunch immediately upon selecting TUN!
    if (Platform.isWindows &&
        mode == InboundTakeoverMode.tun &&
        WindowsDesktopBridge.isNativeAvailable) {
      final isAdmin =
          state.windowsIsAdmin || await WindowsDesktopBridge.isRunningAsAdmin();
      if (!isAdmin) {
        // Persist TUN mode first so the elevated process boots directly into TUN mode.
        await updateSettings(state.data.settings.copyWith(takeoverMode: mode));
        _appendLog(
          CoreLogEntry(
            timestamp: DateTime.now(),
            level: 'warn',
            message: 'TUN 虚拟网卡模式需要管理员权限，正在请求 Windows UAC 提权重启...',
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
            lastError:
                'TUN 虚拟网卡需要管理员权限，已取消 UAC 授权并恢复为「${fallback.shortLabel}」',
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

  Future<bool> relaunchWindowsAsAdmin() async {
    return WindowsDesktopBridge.relaunchAsAdmin(
      args: state.connectionState.isActive
          ? '--elevated-relaunch --auto-connect'
          : '--elevated-relaunch',
    );
  }

  Future<void> exitWindowsAppCleanly() async {
    await disconnect();
    await WindowsDesktopBridge.disableSystemProxy();
    await WindowsDesktopBridge.exitApp();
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

  Future<void> importBackupJson(String raw) async {
    final repo = _repository;
    if (repo == null) return;
    final parsed = repo.parseBackupJson(raw);
    await _persist(parsed);
  }

  void _cleanup() {
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    _autoUpdateTimer?.cancel();
    _startupAutoUpdateTimer?.cancel();
    _connectedAutoUpdateTimer?.cancel();
    _logFlushTimer?.cancel();
    _detachTelemetryStreams();
    _clashApi?.close();
    _stateSub?.cancel();
    _bootstrapLogSub?.cancel();
    _desktopEventSub?.cancel();
    unawaited(_repository?.flush());
    _coreAdapter?.dispose();
  }
}
