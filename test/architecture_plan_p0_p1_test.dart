import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/app/theme.dart';
import 'package:mifan/core/adapter/proxy_core_adapter.dart';
import 'package:mifan/core/adapter/singbox_adapter.dart';
import 'package:mifan/core/compiler/singbox_config_compiler.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/features/dashboard/dashboard_screen.dart';
import 'package:mifan/features/dashboard/dashboard_widgets.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';
import 'package:mifan/models/telemetry.dart';

class _ControllableCoreAdapter implements ProxyCoreAdapter {
  final _stateCtrl = StreamController<VpnConnectionState>.broadcast();
  final _logCtrl = StreamController<CoreLogEntry>.broadcast();

  Completer<void>? startGate;
  int startCount = 0;
  int stopCount = 0;
  final List<String> startedNodeNames = <String>[];

  @override
  CoreEngineType get engineType => CoreEngineType.singBox;

  @override
  String get displayName => 'sing-box';

  @override
  bool get isAvailableOnCurrentPlatform => true;

  @override
  Stream<VpnConnectionState> get stateStream => _stateCtrl.stream;

  @override
  Stream<CoreLogEntry> get bootstrapLogStream => _logCtrl.stream;

  @override
  Future<void> start(CoreStartRequest request) async {
    startCount++;
    startedNodeNames.add(request.nodeDisplayName);
    _stateCtrl.add(VpnConnectionState.connecting);
    if (startGate != null) {
      await startGate!.future;
    }
    _stateCtrl.add(VpnConnectionState.connected);
  }

  @override
  Future<void> stop() async {
    stopCount++;
    _stateCtrl.add(VpnConnectionState.disconnected);
  }

  @override
  Future<VpnConnectionState> queryStatus() async =>
      VpnConnectionState.disconnected;

  @override
  Future<void> dispose() async {
    await _stateCtrl.close();
    await _logCtrl.close();
  }
}

class _TestHarnessNotifier extends AppStateNotifier {
  _TestHarnessNotifier(
    this._initialData,
    this._fakeAdapter, {
    this.onUrlTestGroup,
  });

  final AppDataSnapshot _initialData;
  final ProxyCoreAdapter _fakeAdapter;
  final Future<String?> Function()? onUrlTestGroup;

  @override
  AppUiState build() {
    attachTestAdapter(_fakeAdapter);
    return AppUiState(
      data: _initialData,
      initialized: true,
    );
  }

  @override
  Future<String?> runUrlTestForActiveGroup() async {
    if (onUrlTestGroup != null) {
      return onUrlTestGroup!();
    }
    return 'Tested active group via URLTest';
  }
}

void main() {
  group('P0 Connection State Machine & Proxy Takeover Verification', () {
    test(
        'Fails without touching system proxy when child stays alive but local proxy port never binds',
        () async {
      bool enableProxyCalled = false;
      int stopProcessCalls = 0;
      final states = <VpnConnectionState>[];

      final adapter = SingBoxCoreAdapter(
        startupTimeout: const Duration(milliseconds: 320),
        probeTcpPortOverride: (_, _) async => false,
        probeClashApiOverride: (_, _, _) async => false,
        enableSystemProxyOverride: (_) async {
          enableProxyCalled = true;
          return true;
        },
        stopNativeProcessOverride: (_) async {
          stopProcessCalls++;
        },
      );
      final sub = adapter.stateStream.listen(states.add);
      addTearDown(() async {
        await sub.cancel();
        await adapter.dispose();
      });

      await expectLater(
        adapter.completeWindowsNativePostSpawn(
          request: const CoreStartRequest(
            configJson: '{}',
            clashApiPort: 19090,
            clashSecret: 'sec',
            mixedPort: 10808,
            takeoverMode: InboundTakeoverMode.systemProxy,
            perAppConfig: PerAppConfig(),
            nodeDisplayName: 'TestNode',
          ),
        ),
        throwsA(isA<StateError>()),
      );

      expect(enableProxyCalled, isFalse);
      expect(stopProcessCalls, 1);
      await Future<void>.delayed(Duration.zero);
      expect(states.contains(VpnConnectionState.connected), isFalse);
      expect(states.last, VpnConnectionState.error);
    });

    test(
        'Succeeds with degraded telemetry flag when local proxy port is ready but Clash API is slow',
        () async {
      int enabledPort = 0;
      final states = <VpnConnectionState>[];

      final adapter = SingBoxCoreAdapter(
        startupTimeout: const Duration(milliseconds: 350),
        probeTcpPortOverride: (_, _) async => true,
        probeClashApiOverride: (_, _, _) async => false,
        enableSystemProxyOverride: (port) async {
          enabledPort = port;
          return true;
        },
        stopNativeProcessOverride: (_) async {},
      );
      final sub = adapter.stateStream.listen(states.add);
      addTearDown(() async {
        await sub.cancel();
        await adapter.dispose();
      });

      await adapter.completeWindowsNativePostSpawn(
        request: const CoreStartRequest(
          configJson: '{}',
          clashApiPort: 19090,
          clashSecret: 'sec',
          mixedPort: 10808,
          takeoverMode: InboundTakeoverMode.systemProxy,
          perAppConfig: PerAppConfig(),
          nodeDisplayName: 'TestNode',
        ),
      );

      expect(enabledPort, 10808);
      expect(adapter.lastStartControlApiReady, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(states.last, VpnConnectionState.connected);
    });

    test(
        'Rolls back core process and reports error when Windows system proxy write fails',
        () async {
      int stopCalls = 0;
      final states = <VpnConnectionState>[];

      final adapter = SingBoxCoreAdapter(
        startupTimeout: const Duration(milliseconds: 400),
        probeTcpPortOverride: (_, _) async => true,
        probeClashApiOverride: (_, _, _) async => true,
        enableSystemProxyOverride: (_) async => false,
        stopNativeProcessOverride: (_) async {
          stopCalls++;
        },
      );
      final sub = adapter.stateStream.listen(states.add);
      addTearDown(() async {
        await sub.cancel();
        await adapter.dispose();
      });

      await expectLater(
        adapter.completeWindowsNativePostSpawn(
          request: const CoreStartRequest(
            configJson: '{}',
            clashApiPort: 19090,
            clashSecret: 'sec',
            mixedPort: 10808,
            takeoverMode: InboundTakeoverMode.systemProxy,
            perAppConfig: PerAppConfig(),
            nodeDisplayName: 'TestNode',
          ),
        ),
        throwsA(isA<StateError>()),
      );

      expect(stopCalls, 1);
      await Future<void>.delayed(Duration.zero);
      expect(states.contains(VpnConnectionState.connected), isFalse);
      expect(states.last, VpnConnectionState.error);
    });

    test(
        'Mid-connect disconnect cancels in-flight session so late startup success does not stay connected',
        () async {
      final gate = Completer<void>();
      final fakeAdapter = _ControllableCoreAdapter()..startGate = gate;
      addTearDown(fakeAdapter.dispose);

      const node = ProxyNode(
        id: 'n1',
        groupId: 'g1',
        name: 'JP-Osaka-Tsubasa',
        protocol: ProxyProtocol.tsubasa,
        server: '198.51.100.21',
        port: 15300,
        password: 'secret-password-123456',
      );
      const snap = AppDataSnapshot(
        groups: [SubscriptionGroup(id: 'g1', name: 'Self-Hosted')],
        nodes: [node],
        routing: RoutingAndDnsConfig(),
        settings: AppSettings(
          selectedGroupId: 'g1',
          selectedNodeId: 'n1',
        ),
      );

      final container = ProviderContainer(
        overrides: [
          appStateProvider.overrideWith(
            () => _TestHarnessNotifier(snap, fakeAdapter),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(appStateProvider.notifier);
      final connectFuture = notifier.connect();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // User clicks Disconnect while connect() is still waiting on adapter.start()
      await notifier.disconnect();
      expect(
        container.read(appStateProvider).connectionState,
        VpnConnectionState.disconnected,
      );

      // Now the delayed startup probe finishes! Session epoch guard must roll it back.
      gate.complete();
      await connectFuture;

      expect(
        container.read(appStateProvider).connectionState,
        VpnConnectionState.disconnected,
      );
      expect(fakeAdapter.stopCount, greaterThanOrEqualTo(2));
    });
  });

  group('P1 Background Isolate Compilation Equivalence', () {
    test(
        'compileConfigInBackgroundIsolate produces identical JSON config across Node Mode and Clash Full Profile',
        () async {
      const n1 = ProxyNode(
        id: 'n1',
        groupId: 'g1',
        name: 'KR-Tsubasa',
        protocol: ProxyProtocol.tsubasa,
        server: '198.51.100.10',
        port: 15300,
        password: 'test-tsubasa-password',
        tsubasaFec: true,
        tsubasaLook: 'quic',
        tsubasaLookName: 'www.cloudflare.com',
        tsubasaPaths: 4,
      );
      const jobNode = BackgroundCompileJob(
        group: SubscriptionGroup(id: 'g1', name: 'Nodes'),
        isFullProfileJob: false,
        activeNode: n1,
        allNodes: [n1],
        groupNodes: [n1],
        routing: RoutingAndDnsConfig(),
        settings: AppSettings(selectedGroupId: 'g1', selectedNodeId: 'n1'),
        rulesetPaths: RulesetPaths(),
        clashSecret: 'fixed-sec',
        includeTun: false,
        isAndroid: false,
        useAutoFastest: false,
        probePort: 28888,
      );

      final inlinePayload = executeBackgroundCompileJob(jobNode);
      final isolatePayload =
          await AppStateNotifier.compileConfigInBackgroundIsolate(jobNode);
      expect(
        jsonDecode(isolatePayload.configJson),
        equals(jsonDecode(inlinePayload.configJson)),
      );

      const yaml = '''
proxies:
  - { name: "JP-01", type: vless, server: jp.example.com, port: 443, uuid: "11111111-2222-3333-4444-555555555555", tls: true }
proxy-groups:
  - { name: "PROXY", type: select, proxies: ["JP-01", "DIRECT"] }
rules:
  - DOMAIN-SUFFIX,openai.com,PROXY
  - MATCH,DIRECT
''';
      const jobFull = BackgroundCompileJob(
        group: SubscriptionGroup(
          id: 'fp',
          name: 'Full',
          profileMode: ProfileMode.fullProfile,
          rawFormat: RawProfileFormat.clashYaml,
          rawContent: yaml,
        ),
        isFullProfileJob: true,
        activeNode: null,
        allNodes: [],
        groupNodes: [],
        routing: RoutingAndDnsConfig(),
        settings: AppSettings(selectedGroupId: 'fp'),
        rulesetPaths: RulesetPaths(),
        clashSecret: 'fixed-sec-2',
        includeTun: false,
        isAndroid: true,
        useAutoFastest: false,
        probePort: 28889,
      );

      final inlineFull = executeBackgroundCompileJob(jobFull);
      final isolateFull =
          await AppStateNotifier.compileConfigInBackgroundIsolate(jobFull);
      expect(
        jsonDecode(isolateFull.configJson),
        equals(jsonDecode(inlineFull.configJson)),
      );
    });
  });

  group('Preview-Only Group Switching, One-Tap URL Test & 2500-Node Lazy Slivers',
      () {
    testWidgets(
        'Previewing Group B keeps Group A node selected in Hero, shows zero checked tiles in Group B, and one-tap speed button triggers URLTest directly',
        (tester) async {
      int urlTestCalls = 0;
      final fakeAdapter = _ControllableCoreAdapter();
      addTearDown(fakeAdapter.dispose);

      const snap = AppDataSnapshot(
        groups: [
          SubscriptionGroup(id: 'gA', name: 'Group Alpha'),
          SubscriptionGroup(id: 'gB', name: 'Group Beta'),
        ],
        nodes: [
          ProxyNode(
            id: 'nodeA1',
            groupId: 'gA',
            name: 'HK-Alpha-01',
            protocol: ProxyProtocol.vless,
            server: 'hk.example.com',
            port: 443,
            uuid: '11111111-2222-3333-4444-555555555555',
            latencyMs: 88,
          ),
          ProxyNode(
            id: 'nodeB1',
            groupId: 'gB',
            name: 'US-Beta-01',
            protocol: ProxyProtocol.tsubasa,
            server: '203.0.113.42',
            port: 15300,
            password: 'secret',
          ),
        ],
        routing: RoutingAndDnsConfig(),
        settings: AppSettings(
          selectedGroupId: 'gA',
          connectionGroupId: 'gA',
          selectedNodeId: 'nodeA1',
        ),
      );

      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(
              () => _TestHarnessNotifier(
                snap,
                fakeAdapter,
                onUrlTestGroup: () async {
                  urlTestCalls++;
                  return 'URLTest Done';
                },
              ),
            ),
          ],
          child: MaterialApp(
            theme: MifanTheme.light(),
            home: const DashboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. One-tap speed button runs URLTest immediately (no TCP Ping popup!)
      expect(find.text('TCP Ping'), findsNothing);
      await tester.tap(find.byIcon(Icons.speed_rounded));
      await tester.pumpAndSettle();
      expect(urlTestCalls, 1);
      expect(find.text('URLTest Done'), findsOneWidget);

      // 2. Switch viewed group to Group Beta -> pure preview!
      final element = tester.element(find.byType(DashboardScreen));
      final container = ProviderScope.containerOf(element);
      await container.read(appStateProvider.notifier).selectGroup('gB');
      await tester.pumpAndSettle();

      final uiAfterSwitch = container.read(appStateProvider);
      expect(uiAfterSwitch.activeGroup.id, 'gB');
      expect(uiAfterSwitch.connectionGroup.id, 'gA');
      expect(uiAfterSwitch.activeNode?.id, 'nodeA1');
      expect(uiAfterSwitch.isPreviewingOtherGroup, isTrue);

      // Hero Card still displays Group Alpha's node (`Alpha 01`), while Group Beta's tile has selected == false!
      final betaTiles = tester
          .widgetList<UnifiedNodeGridTile>(find.byType(UnifiedNodeGridTile))
          .toList();
      expect(betaTiles, isNotEmpty);
      expect(betaTiles.every((t) => !t.selected), isTrue);

      // 3. Tapping Group Beta's tile commits Group Beta as the active node!
      await tester.tap(find.byType(UnifiedNodeGridTile).first);
      await tester.pumpAndSettle();
      final uiAfterCommit = container.read(appStateProvider);
      expect(uiAfterCommit.connectionGroup.id, 'gB');
      expect(uiAfterCommit.activeNode?.id, 'nodeB1');
      expect(uiAfterCommit.isPreviewingOtherGroup, isFalse);
    });

    testWidgets(
        '2,500-node single regional bucket virtualizes via SliverGrid.builder (< 36 mounted tiles, zero IntrinsicHeight, 1.5x text scale safe)',
        (tester) async {
      final fakeAdapter = _ControllableCoreAdapter();
      addTearDown(fakeAdapter.dispose);

      final bigNodes = List<ProxyNode>.generate(
        2500,
        (i) => ProxyNode(
          id: 'big_$i',
          groupId: 'mega',
          name: 'HongKong-BGP-Node-${i + 1}',
          protocol: ProxyProtocol.vless,
          server: 'hk$i.example.com',
          port: 443,
          uuid: '11111111-2222-3333-4444-555555555555',
          latencyMs: 40 + (i % 90),
        ),
      );

      final snap = AppDataSnapshot(
        groups: const [SubscriptionGroup(id: 'mega', name: 'Mega 2500')],
        nodes: bigNodes,
        routing: const RoutingAndDnsConfig(),
        settings: const AppSettings(
          selectedGroupId: 'mega',
          connectionGroupId: 'mega',
          selectedNodeId: 'big_0',
        ),
      );

      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(
              () => _TestHarnessNotifier(snap, fakeAdapter),
            ),
          ],
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(430, 932),
              textScaler: TextScaler.linear(1.5),
            ),
            child: MaterialApp(
              theme: MifanTheme.light(),
              home: const DashboardScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Zero IntrinsicHeight widgets anywhere on Dashboard!
      expect(find.byType(IntrinsicHeight), findsNothing);

      // Even with 2,500 nodes in a single expanded Hong Kong bucket, lazy SliverGrid.builder
      // builds ONLY the visible viewport + cacheExtent tiles (< 36 instead of 2,500)!
      final mountedCount =
          tester.widgetList(find.byType(UnifiedNodeGridTile)).length;
      expect(mountedCount, greaterThan(4));
      expect(mountedCount, lessThan(36));
      expect(tester.takeException(), isNull);
    });
  });
}
