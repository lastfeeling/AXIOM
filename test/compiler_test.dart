import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/core/compiler/full_clash_compiler.dart';
import 'package:mifan/core/compiler/singbox_config_compiler.dart';
import 'package:mifan/core/parser/profile_structure_parser.dart';
import 'package:mifan/core/storage/ruleset_manager.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';

void main() {
  final singBoxExe = File('tools/sing-box/sing-box.exe').existsSync()
      ? File('tools/sing-box/sing-box.exe')
      : File('dist/AXIOM-Windows-x64/sing-box.exe');
  final pathsByTag = <String, String>{};
  for (final tag in RulesetManager.allRuleSetTags) {
    final f = File('assets/rulesets/$tag.srs');
    if (f.existsSync()) {
      pathsByTag[tag] = f.absolute.path;
    }
  }
  final rulesets = RulesetPaths(
    pathsByTag: pathsByTag,
    cacheDbPath: '${Directory.systemTemp.path}/mifan_test_cache.db',
  );

  Future<void> verifyWithRealSingBox(String configJson) async {
    if (!singBoxExe.existsSync()) return;
    final tmpDir = Directory.systemTemp.createTempSync('mifan_sb_check_');
    try {
      final cfgFile = File('${tmpDir.path}/config.json');
      await cfgFile.writeAsString(configJson);
      final res = await Process.run(
        singBoxExe.absolute.path,
        ['check', '-c', cfgFile.path],
      );
      expect(
        res.exitCode,
        0,
        reason:
            'sing-box check failed:\nSTDOUT: ${res.stdout}\nSTDERR: ${res.stderr}\nCONFIG:\n$configJson',
      );
    } finally {
      tmpDir.deleteSync(recursive: true);
    }
  }

  group('ChainProxyValidator DAG checks', () {
    const a = ProxyNode(
      id: 'a',
      groupId: 'default',
      name: 'RelayA',
      protocol: ProxyProtocol.vless,
      server: 'a.example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
    );
    const b = ProxyNode(
      id: 'b',
      groupId: 'default',
      name: 'LandingB',
      protocol: ProxyProtocol.socks,
      server: '1.2.3.4',
      port: 1080,
      detourNodeId: 'a',
    );

    test('rejects self-loop and indirect cycle', () {
      expect(
        ChainProxyValidator.validateDetour(
          nodeId: 'a',
          newDetourId: 'a',
          allNodes: const [a, b],
        ),
        isNotNull,
      );
      expect(
        ChainProxyValidator.validateDetour(
          nodeId: 'a',
          newDetourId: 'b',
          allNodes: const [a, b],
        ),
        isNotNull,
      );
    });
  });

  group('SingBoxConfigCompiler schema validation against sing-box v1.14.13', () {
    const relay = ProxyNode(
      id: 'relay1',
      groupId: 'default',
      name: 'JP-REALITY-Relay',
      protocol: ProxyProtocol.vless,
      server: 'jp.example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
      flow: 'xtls-rprx-vision',
      tls: TlsSecurityType.reality,
      sni: 'www.microsoft.com',
      fingerprint: 'chrome',
      realityPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      realityShortId: 'abcd1234',
    );

    const landing = ProxyNode(
      id: 'land1',
      groupId: 'default',
      name: 'US-Residential-SOCKS',
      protocol: ProxyProtocol.socks,
      server: '198.51.100.10',
      port: 1080,
      username: 'u1',
      password: 'p1',
      detourNodeId: 'relay1',
    );

    const hy2 = ProxyNode(
      id: 'hy2_1',
      groupId: 'default',
      name: 'SG-HY2',
      protocol: ProxyProtocol.hysteria2,
      server: 'sg.example.com',
      port: 443,
      password: 'hy2password',
      tls: TlsSecurityType.tls,
      sni: 'sg.example.com',
      obfsType: 'salamander',
      obfsPassword: 'obfsp',
      upMbps: 50,
      downMbps: 200,
    );

    test('compiles Node Mode + all 9 Built-In Curated Categories (20 .srs) + Chain Detour', () async {
      final policies = BuiltInRulePolicy.defaults().map((p) {
        if (p.category == BuiltInRuleCategory.aiServices) {
          return p.copyWith(
            action: RuleActionType.specificNode,
            targetNodeId: 'land1',
          );
        }
        return p;
      }).toList();

      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: hy2,
        allNodes: const [relay, landing, hy2],
        groupNodes: const [relay, landing, hy2],
        routing: RoutingAndDnsConfig(
          preset: RoutingPreset.bypassLanAndCn,
          dnsMode: DnsMode.realIpSplit,
          builtInPolicies: policies,
          customRules: const [
            CustomRouteRule(
              id: 'r1',
              matchType: RuleMatchType.domainSuffix,
              value: 'openai.com',
              action: RuleActionType.specificNode,
              targetNodeId: 'land1',
            ),
            CustomRouteRule(
              id: 'r2',
              matchType: RuleMatchType.packageName,
              value: 'com.tencent.mm',
              action: RuleActionType.direct,
            ),
          ],
        ),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'test_secret_123',
        includeTun: true,
        isAndroid: true,
      );

      final outbounds = compiled.configMap['outbounds'] as List<dynamic>;
      final landOut = outbounds
          .cast<Map<String, dynamic>>()
          .firstWhere((o) => o['tag'] == landing.tag);
      expect(landOut['detour'], relay.tag);

      final route = compiled.configMap['route'] as Map<String, dynamic>;
      final ruleSets = route['rule_set'] as List<dynamic>;
      expect(ruleSets.length, greaterThanOrEqualTo(15));

      await verifyWithRealSingBox(compiled.toPrettyJson());
    });

    test('compiles FakeIP mode & GFW-only preset with built-in categories', () async {
      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: hy2,
        allNodes: const [relay, landing, hy2],
        groupNodes: const [hy2],
        routing: const RoutingAndDnsConfig(
          preset: RoutingPreset.gfwOnly,
          dnsMode: DnsMode.fakeIp,
        ),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'fakeip_secret',
        includeTun: true,
        isAndroid: false,
      );

      await verifyWithRealSingBox(compiled.toPrettyJson());
    });

    test('parses Full Clash YAML offline & compiles with pre-selected overrides', () async {
      const clashYaml = '''
proxies:
  - name: "Node-Trojan"
    type: trojan
    server: tr.example.com
    port: 443
    password: secret
    sni: tr.example.com
  - name: "Node-SS"
    type: ss
    server: ss.example.com
    port: 8388
    cipher: aes-256-gcm
    password: sspassword
proxy-groups:
  - name: "ProxySelect"
    type: select
    proxies:
      - AutoBest
      - Node-Trojan
      - Node-SS
      - DIRECT
  - name: "AI-Group"
    type: select
    proxies:
      - Node-Trojan
      - Node-SS
  - name: "AutoBest"
    type: url-test
    proxies:
      - Node-Trojan
      - Node-SS
rules:
  - DOMAIN-SUFFIX,openai.com,AI-Group
  - DOMAIN-SUFFIX,github.com,ProxySelect
  - GEOIP,LAN,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,ProxySelect
''';

      // Verify offline static inspection BEFORE connecting
      const group = SubscriptionGroup(
        id: 'g_clash',
        name: 'MyClashSub',
        profileMode: ProfileMode.fullProfile,
        rawFormat: RawProfileFormat.clashYaml,
        rawContent: clashYaml,
      );
      final parsed = ProfileStructureParser.parse(group);
      expect(parsed.policyGroups.length, 3);
      expect(parsed.rules.length, 5);
      expect(parsed.ruleCountByTarget['AI-Group'], 1);

      // Verify offline pre-selection is applied into sing-box selector default
      final compiled = FullClashProfileCompiler.compile(
        yamlText: clashYaml,
        routing: const RoutingAndDnsConfig(dnsMode: DnsMode.realIpSplit),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'clash_secret',
        includeTun: true,
        isAndroid: true,
        selectedGroupOverrides: const {'AI-Group': 'Node-SS'},
      );

      final outbounds =
          (compiled.configMap['outbounds'] as List<dynamic>).cast<Map<String, dynamic>>();
      final aiSelector = outbounds.firstWhere((o) => o['tag'] == 'AI-Group');
      expect(aiSelector['default'], 'Node-SS');

      await verifyWithRealSingBox(compiled.toPrettyJson());
    });

    test('compiles AnyTLS for Node Mode, Ephemeral URLTest, and Full Clash YAML (sanitizing invalid uTLS fp)', () async {
      const anytlsNode = ProxyNode(
        id: 'anytls_1',
        groupId: 'default',
        name: 'JP-AnyTLS-01',
        protocol: ProxyProtocol.anytls,
        server: 'anytls.example.com',
        port: 443,
        password: 'super-secret-password',
        tls: TlsSecurityType.tls,
        sni: 'anytls.example.com',
        alpn: ['h2', 'http/1.1'],
        fingerprint: 'none', // invalid uTLS fingerprint must be stripped cleanly
        allowInsecure: true,
        idleSessionCheckInterval: 30,
        idleSessionTimeout: 45,
        minIdleSession: 2,
      );

      final ephemeral = SingBoxConfigCompiler.compileEphemeralTestConfig(
        targetNodes: const [anytlsNode],
        allNodes: const [anytlsNode],
        clashApiPort: 19090,
        clashSecret: 'test_anytls_secret',
        isAndroid: true,
      );
      final ephOuts = (ephemeral.configMap['outbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final ephAnytls = ephOuts.firstWhere((o) => o['tag'] == anytlsNode.tag);
      expect(ephAnytls['type'], 'anytls');
      expect(ephAnytls['password'], 'super-secret-password');
      expect(ephAnytls['min_idle_session'], 0);
      expect((ephAnytls['tls'] as Map)['utls'], isNull);
      await verifyWithRealSingBox(ephemeral.toPrettyJson());

      final nodeMode = SingBoxConfigCompiler.compileNodeMode(
        activeNode: anytlsNode,
        allNodes: const [anytlsNode],
        groupNodes: const [anytlsNode],
        routing: const RoutingAndDnsConfig(),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'node_anytls_secret',
        includeTun: true,
        isAndroid: true,
      );
      final nmOuts = (nodeMode.configMap['outbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final nmAnytls = nmOuts.firstWhere((o) => o['tag'] == anytlsNode.tag);
      expect(nmAnytls['idle_session_check_interval'], '30s');
      expect(nmAnytls['idle_session_timeout'], '45s');
      expect(nmAnytls['min_idle_session'], 2);
      await verifyWithRealSingBox(nodeMode.toPrettyJson());

      const anytlsClashYaml = '''
proxies:
  - name: "HK-AnyTLS"
    type: anytls
    server: hk.anytls.example.com
    port: 443
    password: pw1
    sni: hk.anytls.example.com
    client-fingerprint: chrome
    skip-cert-verify: true
    idle-session-check-interval: 30
    idle-session-timeout: 30
    min-idle-session: 1
proxy-groups:
  - name: "ProxySelect"
    type: select
    proxies:
      - HK-AnyTLS
      - DIRECT
rules:
  - MATCH,ProxySelect
''';
      final fullClash = FullClashProfileCompiler.compile(
        yamlText: anytlsClashYaml,
        routing: const RoutingAndDnsConfig(dnsMode: DnsMode.realIpSplit),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'clash_anytls_secret',
        includeTun: true,
        isAndroid: true,
      );
      await verifyWithRealSingBox(fullClash.toPrettyJson());
    });

    test('FullClashProfileCompiler injects standalone chained nodes and external relays into selectors', () async {
      const clashYaml = '''
proxies:
  - name: "HK-Relay"
    type: trojan
    server: hk.example.com
    port: 443
    password: pw1
    sni: hk.example.com
proxy-groups:
  - name: "ProxySelect"
    type: select
    proxies:
      - HK-Relay
      - DIRECT
rules:
  - MATCH,ProxySelect
''';

      const extRelay = ProxyNode(
        id: 'ext_relay',
        groupId: 'other_group',
        name: 'JP-IPLC',
        protocol: ProxyProtocol.shadowsocks,
        server: 'jp.iplc.example.com',
        port: 8388,
        method: 'aes-256-gcm',
        password: 'pw2',
      );
      const chainedNode = ProxyNode(
        id: 'chain_1',
        groupId: 'clash_full',
        name: 'JP-Relay -> US-Residential',
        protocol: ProxyProtocol.socks,
        server: 'us.home.example.com',
        port: 1080,
        username: 'u',
        password: 'p',
        detourNodeId: 'ext_relay',
      );

      final compiled = FullClashProfileCompiler.compile(
        yamlText: clashYaml,
        routing: const RoutingAndDnsConfig(dnsMode: DnsMode.realIpSplit),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'chain_clash_secret',
        includeTun: true,
        isAndroid: true,
        selectedGroupOverrides: const {'ProxySelect': 'JP-Relay -> US-Residential'},
        extraChainedNodes: const [chainedNode],
        allNodesById: const {
          'ext_relay': extRelay,
          'chain_1': chainedNode,
        },
      );

      final outs = (compiled.configMap['outbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final sel = outs.firstWhere((o) => o['tag'] == 'ProxySelect');
      expect(sel['outbounds'], contains('JP-Relay -> US-Residential'));
      expect(sel['default'], 'JP-Relay -> US-Residential');

      final chainedOut = outs.firstWhere((o) => o['tag'] == 'JP-Relay -> US-Residential');
      expect(chainedOut['detour'], 'JP-IPLC');
      expect(outs.any((o) => o['tag'] == 'JP-IPLC'), isTrue);

      await verifyWithRealSingBox(compiled.toPrettyJson());
    });

    test('SingBoxConfigCompiler emits urltest auto_fastest outbound for Node Mode when group has >=2 nodes', () async {
      const n1 = ProxyNode(
        id: 'auto_n1',
        groupId: 'g_nodes',
        name: 'HK-01',
        protocol: ProxyProtocol.vless,
        server: 'hk.example.com',
        port: 443,
        uuid: '11111111-2222-3333-4444-555555555555',
      );
      const n2 = ProxyNode(
        id: 'auto_n2',
        groupId: 'g_nodes',
        name: 'JP-01',
        protocol: ProxyProtocol.trojan,
        server: 'jp.example.com',
        port: 443,
        password: 'pw',
      );
      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: n1,
        allNodes: const [n1, n2],
        groupNodes: const [n1, n2],
        routing: const RoutingAndDnsConfig(),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'auto_sec',
        includeTun: true,
        isAndroid: true,
        useAutoFastest: true,
      );
      final outs = (compiled.configMap['outbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final proxySel = outs.firstWhere((o) => o['tag'] == 'proxy');
      expect(proxySel['default'], 'auto_fastest');
      expect(proxySel['outbounds'], contains('auto_fastest'));
      final urlTest = outs.firstWhere((o) => o['tag'] == 'auto_fastest');
      expect(urlTest['type'], 'urltest');
      expect(urlTest['outbounds'], containsAll([n1.tag, n2.tag]));

      await verifyWithRealSingBox(compiled.toPrettyJson());

      // In manual mode (`useAutoFastest: false`), urltest outbound must NOT be emitted
      // so sing-box does not blast concurrent probes to all group nodes on startup.
      final manualCompiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: n1,
        allNodes: const [n1, n2],
        groupNodes: const [n1, n2],
        routing: const RoutingAndDnsConfig(),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'manual_sec',
        includeTun: false,
        isAndroid: false,
        useAutoFastest: false,
      );
      final manualOuts = (manualCompiled.configMap['outbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final manualSel = manualOuts.firstWhere((o) => o['tag'] == 'proxy');
      expect(manualSel['default'], n1.tag);
      expect(manualSel['outbounds'], isNot(contains('auto_fastest')));
      expect(manualOuts.any((o) => o['tag'] == 'auto_fastest'), isFalse);
      await verifyWithRealSingBox(manualCompiled.toPrettyJson());
    });

    test('Compiles 32 ultra-granular categories, QUIC block, BT guard, port/regex rules, remote .srs, and Full Profile custom overlay', () async {
      // 1. Batch parser test
      final batch = CustomRouteRule.parseBatchLines(
        '''
        # comment
        DOMAIN-SUFFIX,emby.example.com,PROXY
        PROCESS-NAME,qbittorrent.exe,DIRECT
        DOMAIN-REGEX,^ad\\..*,REJECT
        DST-PORT,8000:8080,PROXY
        1.1.1.1
        ''',
        idGenerator: (i) => 'b_$i',
      );
      expect(batch.length, 5);
      expect(batch[0].matchType, RuleMatchType.domainSuffix);
      expect(batch[1].matchType, RuleMatchType.processName);
      expect(batch[1].action, RuleActionType.direct);
      expect(batch[2].matchType, RuleMatchType.domainRegex);
      expect(batch[2].action, RuleActionType.reject);
      expect(batch[3].matchType, RuleMatchType.port);
      expect(batch[4].matchType, RuleMatchType.ipCidr);
      expect(batch[4].value, '1.1.1.1/32');

      // 2. Node Mode with all 32 categories + QUIC block + BT guard + remote .srs
      final compiledNode = SingBoxConfigCompiler.compileNodeMode(
        activeNode: hy2,
        allNodes: const [relay, landing, hy2],
        groupNodes: const [hy2],
        routing: RoutingAndDnsConfig(
          blockQuic: true,
          builtInPolicies: BuiltInRulePolicy.defaults(),
          customRules: batch,
          customRemoteRuleSets: const [
            CustomRemoteRuleSet(
              id: 'emby_rs',
              tag: 'Emby',
              url: 'https://example.com/emby.srs',
              action: RuleActionType.specificNode,
              targetNodeId: 'land1',
            ),
          ],
        ),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'granular_sec',
        includeTun: true,
        isAndroid: false,
      );

      final nodeRoute = compiledNode.configMap['route'] as Map<String, dynamic>;
      final nodeRules = (nodeRoute['rules'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final nodeRuleSets = (nodeRoute['rule_set'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(
        nodeRules.any((r) {
          if (r['type'] != 'logical' || r['action'] != 'reject') return false;
          final sub = (r['rules'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
          final hasQuicOr = sub.any((s) {
            final nested = (s['rules'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
            return nested.any((n) => n['protocol'] == 'quic');
          });
          final hasCnInvert = sub.any((s) => s['invert'] == true);
          return hasQuicOr && hasCnInvert;
        }),
        isTrue,
      );
      expect(nodeRules.any((r) => r['protocol'] == 'bittorrent' && r['outbound'] == 'direct'), isTrue);
      expect(nodeRuleSets.any((rs) => rs['tag'] == 'remote_emby_rs' && rs['type'] == 'remote'), isTrue);
      // Verify gameDownloads (steam@cn) comes BEFORE steamAndGames (steam)!
      final steamCnIdx = nodeRules.indexWhere(
        (r) => (r['rule_set'] as List?)?.contains('geosite-steam@cn') == true,
      );
      final steamGlobalIdx = nodeRules.indexWhere(
        (r) => (r['rule_set'] as List?)?.contains('geosite-steam') == true,
      );
      if (steamCnIdx >= 0 && steamGlobalIdx >= 0) {
        expect(steamCnIdx, lessThan(steamGlobalIdx));
      }
      await verifyWithRealSingBox(compiledNode.toPrettyJson());

      // 3. Full Clash Profile overlay (custom process rule + QUIC block + Clash .srs rule-provider)
      const clashYamlWithProviders = '''
proxies:
  - name: "Node-A"
    type: trojan
    server: a.example.com
    port: 443
    password: secret
    sni: a.example.com
proxy-groups:
  - name: "Proxy"
    type: select
    proxies: [Node-A, DIRECT]
rule-providers:
  MyCustomSrs:
    type: http
    behavior: domain
    url: "https://example.com/custom.srs"
rules:
  - RULE-SET,MyCustomSrs,Proxy
  - RULE-SET,SteamCN,DIRECT
  - RULE-SET,Claude,Proxy
  - MATCH,Proxy
''';
      final compiledFull = FullClashProfileCompiler.compile(
        yamlText: clashYamlWithProviders,
        routing: RoutingAndDnsConfig(
          blockQuic: true,
          applyCustomRulesToFullProfile: true,
          customRules: const [
            CustomRouteRule(
              id: 'proc_qb',
              matchType: RuleMatchType.processName,
              value: 'qbittorrent.exe',
              action: RuleActionType.direct,
            ),
          ],
        ),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'full_overlay_sec',
        includeTun: true,
        isAndroid: false,
      );
      final fullRoute = compiledFull.configMap['route'] as Map<String, dynamic>;
      final fullRules = (fullRoute['rules'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final fullRuleSets = (fullRoute['rule_set'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(
        fullRules.any((r) =>
            (r['process_name'] as List?)?.contains('qbittorrent.exe') == true &&
            r['outbound'] == 'direct'),
        isTrue,
      );
      expect(
        fullRuleSets.any(
          (rs) => rs['tag'] == 'clash_rs_mycustomsrs' && rs['type'] == 'remote',
        ),
        isTrue,
      );
      await verifyWithRealSingBox(compiledFull.toPrettyJson());
    });

    test(
        'probePort emits axiom-probe-in routed to proxy even when finalActionOverride is direct',
        () async {
      const jpNode = ProxyNode(
        id: 'probe_jp',
        groupId: 'g1',
        name: 'JP-01',
        protocol: ProxyProtocol.vless,
        server: 'jp.example.com',
        port: 443,
        uuid: '11111111-2222-3333-4444-555555555555',
        tls: TlsSecurityType.tls,
        sni: 'jp.example.com',
      );
      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: jpNode,
        allNodes: const [jpNode],
        groupNodes: const [jpNode],
        routing: const RoutingAndDnsConfig(
          preset: RoutingPreset.bypassLanAndCn,
          finalActionOverride: RuleActionType.direct,
          customRules: [
            CustomRouteRule(
              id: 'r_ipinfo',
              matchType: RuleMatchType.domainSuffix,
              value: 'ipinfo.io',
              action: RuleActionType.direct,
            ),
          ],
        ),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'probe_sec',
        includeTun: true,
        isAndroid: false,
        probePort: 19091,
      );
      expect(compiled.probePort, 19091);

      final inbounds = (compiled.configMap['inbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(
        inbounds.any((i) =>
            i['tag'] == SingBoxConfigCompiler.kProbeInboundTag &&
            i['listen'] == '127.0.0.1' &&
            i['listen_port'] == 19091),
        isTrue,
      );

      final route = compiled.configMap['route'] as Map<String, dynamic>;
      expect(route['final'], 'direct');
      final routeRules =
          (route['rules'] as List<dynamic>).cast<Map<String, dynamic>>();
      final probeIdx = routeRules.indexWhere(
        (r) =>
            (r['inbound'] as List?)
                ?.contains(SingBoxConfigCompiler.kProbeInboundTag) ==
            true,
      );
      final customIdx = routeRules.indexWhere(
        (r) => (r['domain_suffix'] as List?)?.contains('ipinfo.io') == true,
      );
      expect(probeIdx, greaterThanOrEqualTo(0));
      expect(probeIdx, lessThan(customIdx));
      expect(routeRules[probeIdx]['outbound'], 'proxy');

      final dns = compiled.configMap['dns'] as Map<String, dynamic>;
      final dnsRules =
          (dns['rules'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(
        dnsRules.first['inbound'],
        equals([SingBoxConfigCompiler.kProbeInboundTag]),
      );
      expect(dnsRules.first['server'], 'dns_remote');

      await verifyWithRealSingBox(compiled.toPrettyJson());

      const clashYaml = '''
proxies:
  - name: "JP-Trojan"
    type: trojan
    server: jp.example.com
    port: 443
    password: pw1
    sni: jp.example.com
proxy-groups:
  - name: "ProxySelect"
    type: select
    proxies:
      - JP-Trojan
      - DIRECT
rules:
  - MATCH,DIRECT
''';
      final fullCompiled = FullClashProfileCompiler.compile(
        yamlText: clashYaml,
        routing: const RoutingAndDnsConfig(),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'probe_full_sec',
        includeTun: false,
        isAndroid: false,
        probePort: 19092,
      );
      expect(fullCompiled.probePort, 19092);
      await verifyWithRealSingBox(fullCompiled.toPrettyJson());
    });
  });
}
