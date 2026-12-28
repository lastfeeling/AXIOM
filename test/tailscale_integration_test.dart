import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/app/theme.dart';
import 'package:mifan/core/adapter/proxy_core_adapter.dart';
import 'package:mifan/core/compiler/full_clash_compiler.dart';
import 'package:mifan/core/compiler/rule_match_simulator.dart';
import 'package:mifan/core/compiler/singbox_config_compiler.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/features/settings/settings_screen.dart';
import 'package:mifan/features/settings/tailscale_settings_screen.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';
import 'package:mifan/models/telemetry.dart';

class _FakeTailscaleAdapter implements ProxyCoreAdapter {
  final _stateCtrl = StreamController<VpnConnectionState>.broadcast();
  final _logCtrl = StreamController<CoreLogEntry>.broadcast();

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

  void emitCoreLog(String level, String message) {
    _logCtrl.add(
      CoreLogEntry(
        timestamp: DateTime.now(),
        level: level,
        message: message,
      ),
    );
  }

  void emitState(VpnConnectionState s) {
    _stateCtrl.add(s);
  }

  @override
  Future<void> start(CoreStartRequest request) async {
    _stateCtrl.add(VpnConnectionState.connected);
  }

  @override
  Future<void> stop() async {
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

class _TailscaleHarnessNotifier extends AppStateNotifier {
  _TailscaleHarnessNotifier(this._initialData, this._adapter);

  final AppDataSnapshot _initialData;
  final ProxyCoreAdapter _adapter;

  @override
  AppUiState build() {
    attachTestAdapter(_adapter);
    return AppUiState(
      data: _initialData,
      initialized: true,
      connectionState: VpnConnectionState.connected,
    );
  }
}

ProxyNode _sampleNode() => const ProxyNode(
      id: 'node_tsubasa_jp',
      groupId: 'default',
      name: 'JP Tokyo Tsubasa',
      protocol: ProxyProtocol.tsubasa,
      server: '198.51.100.10',
      port: 15300,
      password: 'demo-wire310-secret-key',
    );

void main() {
  group('TailscaleConfig normalization & persistence', () {
    test('normalizes Headscale URL, CIDRs, ACL tags, MagicDNS suffixes, and exit mutual exclusion', () {
      const cfg = TailscaleConfig(
        enabled: true,
        controlUrl: ' https://hs.example.com/// ',
        authKey: 'tskey-client-demo',
        hostname: 'My Desktop PC!',
        magicDnsSuffix: '*.tailnet.example.com., .corp.internal',
        ephemeral: true,
        advertiseTagsRaw: 'axiom, tag:work_node; invalid tag!',
        detourViaProxy: true,
        acceptRoutes: true,
        extraSubnetCidrsRaw: '192.168.50.0/24, 10.20.0.5, 0.0.0.0/0, bad_ip',
        advertiseRoutesRaw: '192.168.1.0/24\n::/0\nfd00:1234::/64',
        exitNode: '100.90.1.1',
        advertiseExitNode: true,
      );

      expect(cfg.isSelfHostedControl, isTrue);
      expect(cfg.normalizedControlUrl, 'https://hs.example.com');
      expect(cfg.effectiveHostname(isAndroid: false), 'my-desktop-pc');
      expect(
        cfg.normalizedMagicDnsSuffixes,
        equals(['ts.net', 'tailnet.example.com', 'corp.internal']),
      );
      expect(
        cfg.normalizedAdvertiseTags,
        equals(['tag:axiom', 'tag:work_node']),
      );
      expect(
        cfg.normalizedExtraSubnetCidrs,
        equals(['192.168.50.0/24', '10.20.0.5/32']),
      );
      expect(
        cfg.normalizedAdvertiseRoutes,
        equals(['192.168.1.0/24', 'fd00:1234::/64']),
      );
      // sing-box forbids exit_node and advertise_exit_node simultaneously
      expect(cfg.effectiveAdvertiseExitNode, isFalse);

      final settings = const AppSettings().copyWith(tailscale: cfg);
      final roundTrip = AppSettings.fromJson(
        jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
      );
      expect(roundTrip.tailscale.toJson(), equals(cfg.toJson()));
      expect(
        roundTrip.tailscale.normalizedControlUrl,
        equals(cfg.normalizedControlUrl),
      );
    });

    test('extracts interactive login URL and detects authenticated completion logs', () {
      const logLine =
          '+0800 2026-12-28 12:00:00 INFO endpoint/tailscale[ts-ep]: Waiting for authentication: https://hs.example.com/register/mkey:abcdef123456';
      expect(
        TailscaleConfig.extractAuthUrlFromLog(logLine),
        'https://hs.example.com/register/mkey:abcdef123456',
      );

      const runningLine =
          '+0800 2026-12-28 12:00:10 INFO dns/tailscale[dns_tailscale]: updated 2 routes, 5 hosts, 1 search domains';
      expect(TailscaleConfig.isTailscaleAuthenticatedLog(runningLine), isTrue);
    });
  });

  group('sing-box Tailscale compilation & conflict-free routing', () {
    test('Node Mode places Tailscale mesh & remote subnets ahead of ip_is_private and avoids FakeIP on MagicDNS', () {
      final node = _sampleNode();
      const ts = TailscaleConfig(
        enabled: true,
        controlUrl: 'https://hs.example.com',
        hostname: 'axiom-office',
        magicDnsSuffix: 'mesh.example.com',
        detourViaProxy: true,
        extraSubnetCidrsRaw: '192.168.50.0/24',
        advertiseRoutesRaw: '192.168.1.0/24',
        advertiseExitNode: true,
      );
      final settings = const AppSettings(
        logLevel: 'warn',
      ).copyWith(tailscale: ts);
      const routing = RoutingAndDnsConfig(
        preset: RoutingPreset.bypassLanAndCn,
        dnsMode: DnsMode.fakeIp,
      );

      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: node,
        allNodes: [node],
        groupNodes: [node],
        routing: routing,
        settings: settings,
        rulesetPaths: const RulesetPaths(),
        clashSecret: 'sec',
        includeTun: true,
        isAndroid: false,
        probePort: 19091,
      );

      final map = compiled.configMap;
      // Interactive auth upgrades strict warn log level to info so AuthURL is emitted
      expect((map['log'] as Map)['level'], 'info');

      final endpoints = (map['endpoints'] as List).cast<Map<String, dynamic>>();
      final tsEp = endpoints.singleWhere((e) => e['tag'] == 'ts-ep');
      expect(tsEp['type'], 'tailscale');
      expect(tsEp['state_directory'], 'tailscale');
      expect(tsEp['control_url'], 'https://hs.example.com');
      expect(tsEp['hostname'], 'axiom-office');
      expect(tsEp['detour'], 'proxy');
      expect(tsEp['advertise_routes'], equals(['192.168.1.0/24']));
      expect(tsEp['advertise_exit_node'], isTrue);
      expect(tsEp.containsKey('auth_key'), isFalse);

      // Verify MagicDNS server & rule precede FakeIP
      final dns = map['dns'] as Map<String, dynamic>;
      final dnsServers = (dns['servers'] as List).cast<Map<String, dynamic>>();
      expect(
        dnsServers.any(
          (s) =>
              s['tag'] == 'dns_tailscale' &&
              s['type'] == 'tailscale' &&
              s['endpoint'] == 'ts-ep',
        ),
        isTrue,
      );
      final dnsRules = (dns['rules'] as List).cast<Map<String, dynamic>>();
      final tsDnsRuleIdx =
          dnsRules.indexWhere((r) => r['server'] == 'dns_tailscale');
      final fakeIpRuleIdx =
          dnsRules.indexWhere((r) => r['server'] == 'dns_fakeip');
      expect(tsDnsRuleIdx, greaterThanOrEqualTo(0));
      expect(fakeIpRuleIdx, greaterThan(tsDnsRuleIdx));
      expect(
        dnsRules[tsDnsRuleIdx]['domain_suffix'],
        equals(['ts.net', 'mesh.example.com']),
      );

      // Verify Tailscale route rules sit strictly ahead of ip_is_private -> direct
      final route = map['route'] as Map<String, dynamic>;
      final routeRules = (route['rules'] as List).cast<Map<String, dynamic>>();
      final tsCidrIdx = routeRules.indexWhere(
        (r) =>
            r['outbound'] == 'ts-ep' &&
            r['ip_cidr'] is List &&
            (r['ip_cidr'] as List).contains('fd7a:115c:a1e0::/48') &&
            (r['ip_cidr'] as List).contains('192.168.50.0/24'),
      );
      final privateIdx =
          routeRules.indexWhere((r) => r['ip_is_private'] == true);
      expect(tsCidrIdx, greaterThan(0));
      expect(privateIdx, greaterThan(tsCidrIdx));
      // Normal internet traffic still routes through Tsubasa proxy selector
      expect(route['final'], 'proxy');
    });

    test('Exit Node mode routes internet & probe inbound to ts-ep while honoring LAN access setting', () {
      final node = _sampleNode();
      const ts = TailscaleConfig(
        enabled: true,
        authKey: 'tskey-auth-preauth',
        exitNode: '100.100.20.1',
        exitNodeAllowLanAccess: false,
      );
      final settings = const AppSettings(logLevel: 'warn').copyWith(
        tailscale: ts,
      );

      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: node,
        allNodes: [node],
        groupNodes: [node],
        routing: const RoutingAndDnsConfig(),
        settings: settings,
        rulesetPaths: const RulesetPaths(),
        clashSecret: 'sec',
        includeTun: false,
        isAndroid: true,
        probePort: 19092,
      );

      // Auth key present -> keeps user's warn log level
      expect((compiled.configMap['log'] as Map)['level'], 'warn');

      final route = compiled.configMap['route'] as Map<String, dynamic>;
      final rules = (route['rules'] as List).cast<Map<String, dynamic>>();
      final probeRule = rules.firstWhere(
        (r) =>
            r['inbound'] is List &&
            (r['inbound'] as List)
                .contains(SingBoxConfigCompiler.kProbeInboundTag),
      );
      expect(probeRule['outbound'], 'ts-ep');
      expect(rules.any((r) => r['ip_is_private'] == true), isFalse);
      expect(route['final'], 'ts-ep');
    });

    test('Full Clash YAML & Raw sing-box JSON profiles also inject Tailscale overlay cleanly', () {
      const yaml = '''
proxies:
  - name: HK-Node
    type: socks5
    server: 198.51.100.20
    port: 1080
proxy-groups:
  - name: PROXY
    type: select
    proxies:
      - HK-Node
rules:
  - MATCH,PROXY
''';
      final settings = const AppSettings().copyWith(
        tailscale: const TailscaleConfig(
          enabled: true,
          detourViaProxy: true,
        ),
      );
      final fullCompiled = FullClashProfileCompiler.compile(
        yamlText: yaml,
        routing: const RoutingAndDnsConfig(),
        settings: settings,
        rulesetPaths: const RulesetPaths(),
        clashSecret: 'sec',
        includeTun: false,
        isAndroid: false,
      );
      final fullEps =
          (fullCompiled.configMap['endpoints'] as List).cast<Map<String, dynamic>>();
      expect(
        fullEps.any((e) => e['tag'] == 'ts-ep' && e['detour'] == 'PROXY'),
        isTrue,
      );

      final rawJson = jsonEncode({
        'dns': {'servers': <dynamic>[], 'rules': <dynamic>[]},
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'MainProxy',
            'outbounds': ['direct'],
          },
          {'type': 'direct', 'tag': 'direct'},
        ],
        'route': {
          'rules': [
            {'ip_is_private': true, 'outbound': 'direct'},
          ],
          'final': 'MainProxy',
        },
      });
      final rawCompiled = SingBoxConfigCompiler.compileRawSingBoxProfile(
        rawJson: rawJson,
        routing: const RoutingAndDnsConfig(),
        settings: settings,
        clashSecret: 'sec',
        includeTun: false,
        isAndroid: true,
      );
      final rawEps =
          (rawCompiled.configMap['endpoints'] as List).cast<Map<String, dynamic>>();
      expect(
        rawEps.any((e) => e['tag'] == 'ts-ep' && e['detour'] == 'MainProxy'),
        isTrue,
      );
    });

    test('RuleMatchSimulator matches Tailscale CGNAT, ULA IPv6, remote subnets, and MagicDNS before Private LAN', () {
      const group = SubscriptionGroup(id: 'default', name: 'Default');
      const ts = TailscaleConfig(
        enabled: true,
        magicDnsSuffix: 'tailnet.example.com',
        extraSubnetCidrsRaw: '192.168.50.0/24',
      );

      final ipv6Sim = RuleMatchSimulator.simulate(
        rawInput: 'fd7a:115c:a1e0::42',
        routing: const RoutingAndDnsConfig(),
        activeGroup: group,
        allNodes: [_sampleNode()],
        activeNodeDisplayName: 'JP Tokyo Tsubasa',
        tailscale: ts,
      );
      expect(ipv6Sim.outboundLabel, 'Tailscale (ts-ep)');

      final remoteLanSim = RuleMatchSimulator.simulate(
        rawInput: '192.168.50.12',
        routing: const RoutingAndDnsConfig(),
        activeGroup: group,
        allNodes: [_sampleNode()],
        activeNodeDisplayName: 'JP Tokyo Tsubasa',
        tailscale: ts,
      );
      expect(remoteLanSim.outboundLabel, 'Tailscale (ts-ep)');

      final localLanSim = RuleMatchSimulator.simulate(
        rawInput: '192.168.1.1',
        routing: const RoutingAndDnsConfig(),
        activeGroup: group,
        allNodes: [_sampleNode()],
        activeNodeDisplayName: 'JP Tokyo Tsubasa',
        tailscale: ts,
      );
      expect(localLanSim.action, RuleActionType.direct);

      final magicDnsSim = RuleMatchSimulator.simulate(
        rawInput: 'nas.tailnet.example.com',
        routing: const RoutingAndDnsConfig(),
        activeGroup: group,
        allNodes: [_sampleNode()],
        activeNodeDisplayName: 'JP Tokyo Tsubasa',
        tailscale: ts,
      );
      expect(magicDnsSim.outboundLabel, 'Tailscale (ts-ep)');
      expect(magicDnsSim.dnsLabel, 'MagicDNS (dns_tailscale)');
    });
  });

  group('Tailscale UI & live interactive auth URL capture', () {
    testWidgets(
      'captures auth URL from core logs, clears after login, and renders cleanly at 1.5x text scale on mobile & desktop',
      (tester) async {
        final adapter = _FakeTailscaleAdapter();
        addTearDown(adapter.dispose);

        final initial = AppDataSnapshot.initial().copyWith(
          nodes: [_sampleNode()],
          settings: const AppSettings().copyWith(
            selectedNodeId: 'node_tsubasa_jp',
            tailscale: const TailscaleConfig(
              enabled: true,
              controlUrl: 'https://hs.example.com',
            ),
          ),
        );

        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appStateProvider.overrideWith(
                () => _TailscaleHarnessNotifier(initial, adapter),
              ),
            ],
            child: MaterialApp(
              theme: MifanTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.5),
                ),
                child: child!,
              ),
              home: const TailscaleSettingsScreen(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Enable Mesh'), findsOneWidget);
        expect(find.text('Fetching Auth Link'), findsOneWidget);
        expect(find.text('hs.example.com'), findsOneWidget);
        expect(find.text('Copy Link'), findsNothing);
        expect(tester.takeException(), isNull);

        // Emit interactive auth URL log from sing-box core
        adapter.emitCoreLog(
          'info',
          'endpoint/tailscale[ts-ep]: Waiting for authentication: https://hs.example.com/register/mkey:123456',
        );
        await tester.pumpAndSettle();

        expect(find.text('Auth Pending'), findsOneWidget);
        expect(find.text('Copy Link'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Emit tailnet reconfig completion log -> auth banner automatically clears
        adapter.emitCoreLog(
          'info',
          'dns/tailscale[dns_tailscale]: updated 1 routes, 4 hosts, 1 search domains',
        );
        await tester.pumpAndSettle();

        expect(find.text('Auth Pending'), findsNothing);
        expect(find.text('On'), findsOneWidget);
        expect(find.text('Copy Link'), findsNothing);
        expect(tester.takeException(), isNull);

        // Verify Desktop Master-Detail Settings integration (width >= 720)
        await tester.binding.setSurfaceSize(const Size(1080, 760));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appStateProvider.overrideWith(
                () => _TailscaleHarnessNotifier(initial, adapter),
              ),
            ],
            child: MaterialApp(
              theme: MifanTheme.dark(),
              home: const SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tsNavFinder = find.text('Tailscale');
        expect(tsNavFinder, findsOneWidget);
        await tester.tap(tsNavFinder);
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Enable Mesh'), findsOneWidget);
        expect(find.text('Control Server'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
