import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/app/theme.dart';
import 'package:mifan/core/clash_api/service_unlock_prober.dart';
import 'package:mifan/core/clash_api/stun_nat_prober.dart';
import 'package:mifan/core/compiler/full_clash_compiler.dart';
import 'package:mifan/core/compiler/rule_match_simulator.dart';
import 'package:mifan/core/compiler/singbox_config_compiler.dart';
import 'package:mifan/core/constants/app_version.dart';
import 'package:mifan/core/l10n/app_i18n.dart';
import 'package:mifan/core/parser/clash_provider_resolver.dart';
import 'package:mifan/core/parser/clash_yaml_parser.dart';
import 'package:mifan/core/parser/profile_structure_parser.dart';
import 'package:mifan/core/parser/singbox_json_parser.dart';
import 'package:mifan/core/parser/uri_parser.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/core/storage/webdav_sync_service.dart';
import 'package:mifan/core/update/app_update_service.dart';
import 'package:mifan/features/node_editor/node_editor_screen.dart';
import 'package:mifan/features/routing_dns/routing_diagnostics_sheets.dart';
import 'package:mifan/features/routing_dns/routing_dns_screen.dart';
import 'package:mifan/features/settings/settings_subscreens.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';
import 'package:mifan/models/telemetry.dart';
import 'package:mifan/ui/service_unlock_sheet.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _TestAppStateNotifier extends AppStateNotifier {
  @override
  AppUiState build() {
    const sampleNode = ProxyNode(
      id: 'demo1',
      groupId: 'default',
      name: 'JP-Tokyo-REALITY',
      protocol: ProxyProtocol.vless,
      server: 'jp.example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
      tls: TlsSecurityType.reality,
      latencyMs: 68,
    );
    final init = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(id: 'default', name: 'Default Group'),
      ],
      nodes: const [sampleNode],
      routing: const RoutingAndDnsConfig(
        customHosts: [
          CustomHostEntry(
            id: 'h1',
            domain: 'git.homelab',
            ip: '192.168.1.88',
          ),
        ],
      ),
      settings: const AppSettings(
        selectedGroupId: 'default',
        selectedNodeId: 'demo1',
      ),
    );
    return AppUiState(
      data: init,
      initialized: true,
    );
  }

  @override
  Future<void> initialize() async {}
}

class _ConnectedUnlockSplitNotifier extends AppStateNotifier {
  @override
  AppUiState build() {
    const nodeHk = ProxyNode(
      id: 'hk05',
      groupId: 'default',
      name: 'pro-\u9999\u6e2f-05',
      protocol: ProxyProtocol.vless,
      server: 'hk5.example.com',
      port: 443,
      latencyMs: 42,
    );
    const nodeUsAi = ProxyNode(
      id: 'us_ai',
      groupId: 'default',
      name: 'US-AI-Dedicated-01',
      protocol: ProxyProtocol.vless,
      server: 'us1.example.com',
      port: 443,
      latencyMs: 138,
    );
    const nodeSgMedia = ProxyNode(
      id: 'sg_nf',
      groupId: 'default',
      name: '\u65b0\u52a0\u5761-\u6d41\u5a92\u4f53-02',
      protocol: ProxyProtocol.hysteria2,
      server: 'sg2.example.com',
      port: 443,
      latencyMs: 65,
    );
    final init = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(id: 'default', name: 'Default Group'),
      ],
      nodes: const [nodeHk, nodeUsAi, nodeSgMedia],
      routing: const RoutingAndDnsConfig(
        customRules: [
          CustomRouteRule(
            id: 'r_ai',
            matchType: RuleMatchType.domainSuffix,
            value: 'chatgpt.com',
            action: RuleActionType.specificNode,
            targetNodeId: 'us_ai',
          ),
          CustomRouteRule(
            id: 'r_sp',
            matchType: RuleMatchType.domainSuffix,
            value: 'spotify.com',
            action: RuleActionType.direct,
          ),
        ],
      ),
      settings: const AppSettings(
        selectedGroupId: 'default',
        selectedNodeId: kAutoFastestNodeId,
        nodeSelectionMode: NodeSelectionMode.auto,
        unlockCheckServices: ['chatgpt', 'gemini', 'netflix', 'youtube', 'spotify'],
      ),
    );
    final ts = DateTime(2026, 12, 20);
    return AppUiState(
      data: init,
      initialized: true,
      connectionState: VpnConnectionState.connected,
      proxyGroups: [
        ProxyGroupStatus(
          name: kAutoFastestOutboundTag,
          type: 'URLTest',
          now: nodeHk.tag,
          all: [nodeHk.tag, nodeUsAi.tag, nodeSgMedia.tag],
        ),
      ],
      unlockResults: {
        UnlockServiceId.chatgpt: ServiceUnlockResult(
          service: UnlockServiceId.chatgpt,
          status: UnlockStatus.unlocked,
          regionCode: 'US',
          nodeName: 'US-AI-Dedicated-01',
          probedAt: ts,
        ),
        UnlockServiceId.gemini: ServiceUnlockResult(
          service: UnlockServiceId.gemini,
          status: UnlockStatus.unlocked,
          regionCode: 'HK',
          probedAt: ts,
        ),
        UnlockServiceId.netflix: ServiceUnlockResult(
          service: UnlockServiceId.netflix,
          status: UnlockStatus.unlocked,
          regionCode: 'SG',
          nodeName: '\u65b0\u52a0\u5761-\u6d41\u5a92\u4f53-02',
          probedAt: ts,
        ),
        UnlockServiceId.youtube: ServiceUnlockResult(
          service: UnlockServiceId.youtube,
          status: UnlockStatus.unlocked,
          regionCode: 'HK',
          probedAt: ts,
        ),
        UnlockServiceId.spotify: ServiceUnlockResult(
          service: UnlockServiceId.spotify,
          status: UnlockStatus.unlocked,
          regionCode: 'CN',
          probedAt: ts,
        ),
      },
    );
  }

  @override
  Future<void> initialize() async {}
}

void main() {
  tearDown(() {
    AppI18n.setLanguage(AppLanguage.en);
  });

  group('1. WireGuard, Hysteria2 Hopping, TLS Fragment & ECH', () {
    test('parses and exports wireguard:// URI + Hysteria2 hop_interval + ECH/Fragment', () {
      const wgUri =
          'wireguard://eG94b3hveG94b3hveG94b3hveG94b3hveG94b3hveG8%3D@engage.cloudflareclient.com:2408'
          '?publickey=bmXOC%2BF1FxEMF9dyiK2H5%2F1SUtzH0JuVo51h2wPfgyo%3D'
          '&address=172.16.0.2%2F32%2C2606%3A4700%3A110%3A%3A2%2F128'
          '&reserved=12%2C34%2C56&mtu=1280#CF-WARP';

      final wg = ShareUriParser.parseLine(wgUri);
      expect(wg, isNotNull);
      expect(wg!.protocol, ProxyProtocol.wireguard);
      expect(wg.name, 'CF-WARP');
      expect(wg.server, 'engage.cloudflareclient.com');
      expect(wg.port, 2408);
      expect(wg.wgPrivateKey, 'eG94b3hveG94b3hveG94b3hveG94b3hveG94b3hveG8=');
      expect(wg.wgPublicKey, 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=');
      expect(wg.wgLocalAddresses, ['172.16.0.2/32', '2606:4700:110::2/128']);
      expect(wg.wgReserved, [12, 34, 56]);
      expect(wg.wgMtu, 1280);

      final reExported = ShareUriParser.toShareUri(wg);
      final roundTrip = ShareUriParser.parseLine(reExported);
      expect(roundTrip, isNotNull);
      expect(roundTrip!.protocol, ProxyProtocol.wireguard);
      expect(roundTrip.wgReserved, [12, 34, 56]);
      expect(roundTrip.wgMtu, 1280);

      // Base64 3-byte WireGuard reserved parsing
      final b64Res = ProxyNode.parseWireGuardReserved(
        base64.encode([9, 18, 27]),
      );
      expect(b64Res, [9, 18, 27]);

      // VLESS with TLS fragment + record_fragment + ECH domain
      const vlessUri =
          'vless://225852a7-f4c4-4c56-9a35-0861a14a4484@edge.example.com:443'
          '?security=tls&type=ws&path=%2Fws&fragment=1&record_fragment=1'
          '&ech=cloudflare-ech.com#Edge-ECH';
      final vless = ShareUriParser.parseLine(vlessUri)!;
      expect(vless.tlsFragment, isTrue);
      expect(vless.tlsRecordFragment, isTrue);
      expect(vless.echEnabled, isTrue);
      expect(vless.echConfig, 'cloudflare-ech.com');

      // Hysteria2 with mixed single port + port range & hop_interval
      const hy2Uri =
          'hy2://secret@hy2.example.com:443?mport=443,20000-50000&hop_interval=25s&ech=1#Hy2-Hop';
      final hy2 = ShareUriParser.parseLine(hy2Uri)!;
      expect(hy2.serverPorts, '443,20000-50000');
      expect(hy2.hopIntervalSec, 25);
      expect(hy2.echEnabled, isTrue);
    });

    test('parses Clash Meta WireGuard, ECH, Fragment & compiles valid sing-box v1.14 config', () async {
      const yaml = '''
proxies:
  - name: WARP-Exit
    type: wireguard
    private-key: eG94b3hveG94b3hveG94b3hveG94b3hveG94b3hveG8=
    ip: 172.16.0.2
    ipv6: 2606:4700:110:8a36::2
    mtu: 1280
    peers:
      - server: 162.159.192.1
        port: 2408
        public-key: bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=
        reserved: [11, 22, 33]
  - name: Hy2-Hopper
    type: hysteria2
    server: hy2.example.com
    port: 443
    ports: 443, 20000-40000
    hop-interval: 30
    password: pass
    sni: hy2.example.com
  - name: VLESS-AntiDPI
    type: vless
    server: vless.example.com
    port: 443
    uuid: 225852a7-f4c4-4c56-9a35-0861a14a4484
    tls: true
    tls-fragment: true
    tls-record-fragment: true
    ech-opts:
      enable: true
      query-server-name: cloudflare-ech.com
''';
      final parsed = ClashYamlParser.parse(yaml)!;
      expect(parsed.nodes.length, 3);
      final wg = parsed.nodes[0];
      final hy2 = parsed.nodes[1];
      final vless = parsed.nodes[2];

      expect(wg.protocol, ProxyProtocol.wireguard);
      expect(wg.wgReserved, [11, 22, 33]);
      expect(hy2.hopIntervalSec, 30);
      expect(vless.tlsFragment, isTrue);
      expect(vless.echEnabled, isTrue);
      expect(vless.echConfig, 'cloudflare-ech.com');

      // Chain WireGuard over Hy2-Hopper + add custom static hosts
      final chainedWg = wg.copyWith(detourNodeId: hy2.id);
      final allNodes = [chainedWg, hy2, vless];
      final routing = const RoutingAndDnsConfig(
        customHosts: [
          CustomHostEntry(
            id: 'h1',
            domain: 'nas.internal',
            ip: '192.168.50.10, ::1',
          ),
        ],
      );

      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: chainedWg,
        allNodes: allNodes,
        groupNodes: allNodes,
        routing: routing,
        settings: const AppSettings(),
        rulesetPaths: const RulesetPaths(),
        clashSecret: 'sec_test',
        includeTun: false,
        isAndroid: false,
      );

      final endpoints = compiled.configMap['endpoints'] as List;
      expect(endpoints.length, 1);
      final ep0 = endpoints.first as Map<String, dynamic>;
      expect(ep0['type'], 'wireguard');
      expect(ep0['detour'], hy2.tag);

      final outbounds = compiled.configMap['outbounds'] as List;
      final hy2Out = outbounds.firstWhere(
        (o) => o is Map && o['tag'] == hy2.tag,
      ) as Map<String, dynamic>;
      expect(hy2Out.containsKey('server_port'), isFalse);
      expect(hy2Out['server_ports'], ['443:443', '20000:40000']);
      expect(hy2Out['hop_interval'], '30s');

      // Round-trip SingBoxJsonParser on endpoints + outbounds
      final sbParsed = SingBoxJsonParser.parse(compiled.toPrettyJson())!;
      expect(
        sbParsed.nodes.any((n) => n.protocol == ProxyProtocol.wireguard),
        isTrue,
      );

      // Validate against real sing-box v1.14.13 binary if present locally
      final sbExe = File(
        r'd:\Desktop\mifan\dist\AXIOM-v1.0.17-windows-x64-portable\sing-box.exe',
      );
      if (sbExe.existsSync()) {
        final tmp = await Directory.systemTemp.createTemp('axiom_sb_check_');
        addTearDown(() => tmp.delete(recursive: true));
        final cfgFile = File('${tmp.path}${Platform.pathSeparator}cfg.json');
        await cfgFile.writeAsString(compiled.toPrettyJson(), flush: true);
        final checkRes = await Process.run(sbExe.path, [
          'check',
          '-c',
          cfgFile.path,
        ]);
        expect(
          checkRes.exitCode,
          0,
          reason: 'sing-box check failed: ${checkRes.stderr}',
        );
      }
    });
  });

  group('2. Clash proxy-providers & external rule-providers resolution', () {
    test('fetches proxy-providers & rule-providers, filters groups, and compiles Full Profile', () async {
      const providerYamlA = '''
proxies:
  - name: HK-01
    type: ss
    server: hk1.example.com
    port: 8388
    cipher: aes-256-gcm
    password: pw1
  - name: Expire-Notice
    type: ss
    server: 127.0.0.1
    port: 8388
    cipher: aes-256-gcm
    password: pw2
''';
      final providerBase64B = base64.encode(
        utf8.encode(
          'vless://225852a7-f4c4-4c56-9a35-0861a14a4484@jp1.example.com:443?security=tls&sni=jp1.example.com#JP-01\n',
        ),
      );
      const customRuleProvider = '''
payload:
  - DOMAIN-SUFFIX,corp-internal.example
  - IP-CIDR,10.99.0.0/16
''';

      const mainClashYaml = '''
proxy-providers:
  SubA:
    type: http
    url: https://mock.example/provider_a.yaml
    exclude-filter: "(?i)expire"
    override:
      additional-prefix: "[A] "
  SubB:
    type: http
    url: https://mock.example/provider_b.txt

proxy-groups:
  - name: Proxy
    type: select
    use:
      - SubA
      - SubB
    proxies:
      - Auto
  - name: Auto
    type: url-test
    include-all: true
    filter: "HK|JP"

rule-providers:
  CorpRules:
    type: http
    behavior: classical
    format: yaml
    url: https://mock.example/corp_rules.yaml

rules:
  - RULE-SET,CorpRules,DIRECT
  - MATCH,Proxy
''';

      final resolvedYaml = await ClashProviderResolver.resolveYamlProviders(
        mainClashYaml,
        customFetcher: (url) async {
          if (url.endsWith('provider_a.yaml')) return providerYamlA;
          if (url.endsWith('provider_b.txt')) return providerBase64B;
          if (url.endsWith('corp_rules.yaml')) return customRuleProvider;
          return null;
        },
      );

      final nodesParsed = ClashYamlParser.parse(resolvedYaml)!;
      expect(nodesParsed.nodes.map((n) => n.name).toList(), ['[A] HK-01', 'JP-01']);

      final group = SubscriptionGroup(
        id: 'g_full',
        name: 'Enterprise Sub',
        profileMode: ProfileMode.fullProfile,
        rawFormat: RawProfileFormat.clashYaml,
        rawContent: resolvedYaml,
      );
      final structure = ProfileStructureParser.parse(group);
      expect(structure.policyGroups.length, 2);
      expect(
        structure.policyGroups.first.members,
        containsAll(['Auto', '[A] HK-01', 'JP-01']),
      );

      final compiled = FullClashProfileCompiler.compile(
        yamlText: resolvedYaml,
        routing: const RoutingAndDnsConfig(),
        settings: const AppSettings(),
        rulesetPaths: const RulesetPaths(),
        clashSecret: 'sec',
        includeTun: false,
        isAndroid: false,
      );
      final routeRules =
          (compiled.configMap['route'] as Map)['rules'] as List<dynamic>;
      expect(
        routeRules.any(
          (r) =>
              r is Map &&
              r['domain_suffix'] is List &&
              (r['domain_suffix'] as List).contains('corp-internal.example') &&
              r['outbound'] == 'direct',
        ),
        isTrue,
      );
    });
  });

  group('3. RuleMatchSimulator, Custom Static Hosts & StunNatProber', () {
    test('evaluates Custom Hosts, Custom Rules, Block QUIC, Built-in categories, and Full Profile', () {
      const routing = RoutingAndDnsConfig(
        blockQuic: true,
        dnsMode: DnsMode.fakeIp,
        customHosts: [
          CustomHostEntry(id: 'h1', domain: 'git.homelab', ip: '192.168.1.88'),
          CustomHostEntry(id: 'h2', domain: 'api.custom.dev', ip: '8.8.4.4'),
        ],
        customRules: [
          CustomRouteRule(
            id: 'r1',
            matchType: RuleMatchType.domainSuffix,
            value: 'custom.dev',
            action: RuleActionType.specificNode,
            targetNodeId: 'n_us',
          ),
        ],
      );
      const nodes = [
        ProxyNode(
          id: 'n_hk',
          groupId: 'default',
          name: 'HK-Primary',
          protocol: ProxyProtocol.vless,
          server: '1.1.1.1',
          port: 443,
        ),
        ProxyNode(
          id: 'n_us',
          groupId: 'default',
          name: 'US-Dedicated',
          protocol: ProxyProtocol.vless,
          server: '2.2.2.2',
          port: 443,
        ),
      ];
      const defGroup = SubscriptionGroup(id: 'default', name: 'Default Group');

      // 1. Static Host pointing to RFC1918 LAN IP -> Private LAN Direct + Static Hosts DNS
      final lanHostSim = RuleMatchSimulator.simulate(
        rawInput: 'git.homelab',
        routing: routing,
        activeGroup: defGroup,
        allNodes: nodes,
        activeNodeDisplayName: 'HK-Primary',
      );
      expect(lanHostSim.action, RuleActionType.direct);
      expect(lanHostSim.dnsLabel, contains('192.168.1.88'));

      // 2. Custom rule targeting specific node + Static Host public IP
      final customSim = RuleMatchSimulator.simulate(
        rawInput: 'https://api.custom.dev/v1/models',
        routing: routing,
        activeGroup: defGroup,
        allNodes: nodes,
        activeNodeDisplayName: 'HK-Primary',
      );
      expect(customSim.action, RuleActionType.specificNode);
      expect(customSim.outboundLabel, 'US-Dedicated');
      expect(customSim.dnsLabel, contains('8.8.4.4'));

      // 3. Block QUIC rejects overseas UDP:443 while allowing domestic Douyin UDP:443
      final quicForeign = RuleMatchSimulator.simulate(
        rawInput: 'youtube.com',
        portOverride: 443,
        network: 'udp',
        routing: routing,
        activeGroup: defGroup,
        allNodes: nodes,
        activeNodeDisplayName: 'HK-Primary',
      );
      expect(quicForeign.action, RuleActionType.reject);
      expect(quicForeign.matchedRuleTitle, 'Block QUIC');

      final quicDomestic = RuleMatchSimulator.simulate(
        rawInput: 'douyin.com',
        portOverride: 443,
        network: 'udp',
        routing: routing,
        activeGroup: defGroup,
        allNodes: nodes,
        activeNodeDisplayName: 'HK-Primary',
      );
      expect(quicDomestic.action, RuleActionType.direct);

      // 4. Telegram raw DC IPv6 CIDR matches built-in Telegram category
      final tgIpv6 = RuleMatchSimulator.simulate(
        rawInput: '[2001:b28:f23f::10]:443',
        routing: routing,
        activeGroup: defGroup,
        allNodes: nodes,
        activeNodeDisplayName: 'HK-Primary',
      );
      expect(tgIpv6.action, RuleActionType.proxy);
      expect(tgIpv6.matchedRuleTitle, 'Telegram');
    });

    test('encodes and decodes RFC 5389 STUN XOR-MAPPED-ADDRESS and SOCKS5 UDP frames', () {
      final txId = Uint8List.fromList(List<int>.generate(12, (i) => i + 1));
      final req = StunNatProber.buildBindingRequest(
        txId,
        changeIp: true,
        changePort: true,
      );
      expect(req.length, 28);

      final wrapped = StunNatProber.wrapSocks5UdpDatagram(
        targetHost: 'stun.cloudflare.com',
        targetPort: 3478,
        payload: req,
      );
      final unwrapped = StunNatProber.unwrapSocks5UdpDatagram(wrapped);
      expect(unwrapped, isNotNull);
      expect(unwrapped!.length, 28);

      // Craft a valid STUN Binding Success Response (0x0101) with XOR-MAPPED-ADDRESS for 203.0.113.42:54321
      final resp = ByteData(32);
      resp.setUint16(0, 0x0101, Endian.big);
      resp.setUint16(2, 12, Endian.big); // attribute block length
      resp.setUint32(4, 0x2112A442, Endian.big);
      final respBytes = resp.buffer.asUint8List();
      respBytes.setRange(8, 20, txId);
      resp.setUint16(20, 0x0020, Endian.big); // XOR-MAPPED-ADDRESS
      resp.setUint16(22, 8, Endian.big);
      respBytes[24] = 0x00;
      respBytes[25] = 0x01; // IPv4
      resp.setUint16(26, 54321 ^ 0x2112, Endian.big);
      respBytes[28] = 203 ^ 0x21;
      respBytes[29] = 0 ^ 0x12;
      respBytes[30] = 113 ^ 0xA4;
      respBytes[31] = 42 ^ 0x42;

      final parsed = StunNatProber.parseBindingResponse(respBytes, txId);
      expect(parsed, isNotNull);
      expect(parsed!.ip, '203.0.113.42');
      expect(parsed.port, 54321);
    });
  });

  group('4. WebDavSyncService & Windows AppUpdateService', () {
    test('executes WebDAV PROPFIND, MKCOL, PUT, and GET against local server', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        final createdDirs = <String>{};
        final files = <String, List<int>>{};
        const expectedAuth = 'Basic dXNlcjpzZWNyZXQ='; // user:secret

        server.listen((HttpRequest req) async {
          if (req.headers.value(HttpHeaders.authorizationHeader) !=
              expectedAuth) {
            req.response.statusCode = HttpStatus.unauthorized;
            await req.response.close();
            return;
          }
          final path = req.uri.path;
          switch (req.method) {
            case 'PROPFIND':
              req.response.statusCode = 207;
            case 'MKCOL':
              createdDirs.add(path);
              req.response.statusCode = HttpStatus.created;
            case 'PUT':
              final body = await req.fold<List<int>>(
                <int>[],
                (acc, chunk) => acc..addAll(chunk),
              );
              files[path] = body;
              req.response.statusCode = HttpStatus.created;
            case 'GET':
              final stored = files[path];
              if (stored == null) {
                req.response.statusCode = HttpStatus.notFound;
              } else {
                req.response.statusCode = HttpStatus.ok;
                req.response.add(stored);
              }
            default:
              req.response.statusCode = HttpStatus.methodNotAllowed;
          }
          await req.response.close();
        });

        final cfg = WebDavConfig(
          url: 'http://127.0.0.1:${server.port}/dav/',
          username: 'user',
          password: 'secret',
          remotePath: 'AXIOM/axiom_sync.json',
        );

        await WebDavSyncService.testConnection(config: cfg);
        await WebDavSyncService.uploadBackupJson(
          config: cfg,
          jsonContent: '{"schemaVersion":1,"groups":[],"nodes":[]}',
        );
        expect(createdDirs, contains('/dav/AXIOM/'));

        final downloaded =
            await WebDavSyncService.downloadBackupJson(config: cfg);
        expect(downloaded, '{"schemaVersion":1,"groups":[],"nodes":[]}');
      }, _RealHttpOverrides());
    });

    test('parses Windows Portable zip and Setup exe assets from GitHub release JSON', () {
      const releaseJson = '''
{
  "tag_name": "v1.0.18",
  "draft": false,
  "prerelease": false,
  "html_url": "https://github.com/lastfeeling/AXIOM/releases/tag/v1.0.18",
  "body": "### Highlights\\n- WireGuard & WebDAV",
  "assets": [
    {
      "name": "AXIOM-v1.0.18-windows-x64-portable.zip",
      "browser_download_url": "https://example.com/AXIOM-v1.0.18-windows-x64-portable.zip",
      "size": 31457280
    },
    {
      "name": "AXIOM-v1.0.18-windows-x64-setup.exe",
      "browser_download_url": "https://example.com/AXIOM-v1.0.18-windows-x64-setup.exe",
      "size": 27262976
    },
    {
      "name": "AXIOM-v1.0.18-android-arm64.apk",
      "browser_download_url": "https://example.com/AXIOM-v1.0.18-android-arm64.apk",
      "size": 44040192
    },
    {
      "name": "SHA256SUMS.txt",
      "browser_download_url": "https://example.com/SHA256SUMS.txt",
      "size": 512
    }
  ]
}
''';
      final info = AppUpdateService.parseLatestReleaseJson(releaseJson)!;
      expect(info.version, '1.0.18');
      expect(info.windowsPortableFileName, 'AXIOM-v1.0.18-windows-x64-portable.zip');
      expect(info.windowsSetupFileName, 'AXIOM-v1.0.18-windows-x64-setup.exe');

      final portable = info.resolvePlatformAsset(
        isWindows: true,
        preferSetup: false,
      );
      expect(portable.fileName, 'AXIOM-v1.0.18-windows-x64-portable.zip');
      expect(portable.isSetupExe, isFalse);

      final setup = info.resolvePlatformAsset(
        isWindows: true,
        preferSetup: true,
      );
      expect(setup.fileName, 'AXIOM-v1.0.18-windows-x64-setup.exe');
      expect(setup.isSetupExe, isTrue);
    });
  });

  group('5. UI Widget Verification across Mobile & Desktop Viewports', () {
    Future<void> maybeLoadRealFontsForScreenshots(WidgetTester tester) async {
      final outDir = Platform.environment['AXIOM_SCREENSHOT_DIR'];
      if (outDir == null || outDir.isEmpty) return;
      await tester.runAsync(() async {
        final yahei = File(r'C:\Windows\Fonts\msyh.ttc');
        if (yahei.existsSync()) {
          final bytes = await yahei.readAsBytes();
          final bd = ByteData.sublistView(bytes);
          for (final family in ['Microsoft YaHei UI', 'Roboto']) {
            final loader = FontLoader(family)
              ..addFont(Future<ByteData>.value(bd));
            await loader.load();
          }
        }
        final matFont = File(
          r'D:\SDK\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf',
        );
        if (matFont.existsSync()) {
          final bytes = await matFont.readAsBytes();
          final bd = ByteData.sublistView(bytes);
          final loader = FontLoader('MaterialIcons')
            ..addFont(Future<ByteData>.value(bd));
          await loader.load();
        }
      });
    }

    Future<void> maybeCapturePng(
      WidgetTester tester,
      GlobalKey key,
      String fileName,
    ) async {
      final outDir = Platform.environment['AXIOM_SCREENSHOT_DIR'];
      if (outDir == null || outDir.isEmpty) return;
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1.5);
        final byteData =
            await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$outDir${Platform.pathSeparator}$fileName');
          await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
        }
        image.dispose();
      });
    }

    testWidgets('renders Rule Tester, NAT Check, WebDAV Backup, Desktop Service Mode & WireGuard Editor cleanly in zh_CN', (
      tester,
    ) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      AppI18n.ensureLoadedSyncForTests();
      AppI18n.setLanguage(AppLanguage.zh);
      await maybeLoadRealFontsForScreenshots(tester);

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 900);

      // A. Routing screen + Rule Tester sheet
      final keyRouting = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith(_TestAppStateNotifier.new)],
          child: RepaintBoundary(
            key: keyRouting,
            child: MaterialApp(
              theme: MifanTheme.light(),
              home: const RoutingDnsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(tr('Rule Tester')), findsOneWidget);
      expect(find.text(tr('NAT Check')), findsOneWidget);
      await maybeCapturePng(tester, keyRouting, 'v1018_routing_zh.png');

      // Open Rule Tester modal (must open blank with zero pre-filled domains or sample chips)
      await tester.tap(find.text(tr('Rule Tester')));
      await tester.pumpAndSettle();
      expect(find.text('chatgpt.com'), findsNothing);
      expect(find.text('youtube.com'), findsNothing);
      expect(find.text(tr('Matched Rule')), findsNothing);
      await maybeCapturePng(tester, keyRouting, 'v1018_rule_tester_empty_zh.png');

      // Enter a domain manually inside RuleTesterSheet to verify live simulation works
      await tester.enterText(
        find.descendant(
          of: find.byType(RuleTesterSheet),
          matching: find.byType(TextField),
        ).first,
        'openai.com',
      );
      await tester.pumpAndSettle();
      expect(find.text(tr('Matched Rule')), findsOneWidget);
      await maybeCapturePng(tester, keyRouting, 'v1018_rule_tester_zh.png');
      Navigator.of(tester.element(find.byType(RuleTesterSheet))).pop();
      await tester.pumpAndSettle();

      // Open NAT Check modal
      await tester.tap(find.text(tr('NAT Check')));
      await tester.pumpAndSettle();
      expect(find.text(tr('NAT Type')), findsOneWidget);
      await maybeCapturePng(tester, keyRouting, 'v1018_nat_check_zh.png');
      Navigator.of(tester.element(find.byType(StunNatCheckSheet))).pop();
      await tester.pumpAndSettle();

      // Open DNS & Sniffing -> Static Hosts
      await tester.tap(find.text(tr('DNS & Sniffing')));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(find.text(tr('Static Hosts')), findsOneWidget);
      expect(find.text('git.homelab'), findsOneWidget);
      await maybeCapturePng(tester, keyRouting, 'v1018_static_hosts_zh.png');

      // B. Backup & Restore with WebDAV Cloud Sync
      final keyBackup = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith(_TestAppStateNotifier.new)],
          child: RepaintBoundary(
            key: keyBackup,
            child: MaterialApp(
              theme: MifanTheme.light(),
              home: const BackupRestoreScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(tr('Cloud Sync')), findsOneWidget);
      expect(find.text(tr('WebDAV Server')), findsOneWidget);
      expect(find.text(tr('Auto Sync')), findsOneWidget);
      await maybeCapturePng(tester, keyBackup, 'v1018_webdav_backup_zh.png');

      // C. Desktop Settings with Service Mode & UWP Loopback (Desktop width 960x700)
      tester.view.physicalSize = const Size(960, 700);
      final keyDesktop = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith(_TestAppStateNotifier.new)],
          child: RepaintBoundary(
            key: keyDesktop,
            child: MaterialApp(
              theme: MifanTheme.dark(),
              home: const DesktopSettingsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(tr('Service Mode')), findsOneWidget);
      expect(find.text(tr('UWP Loopback')), findsOneWidget);
      await maybeCapturePng(tester, keyDesktop, 'v1018_desktop_service_zh.png');

      // D. WireGuard Node Editor
      tester.view.physicalSize = const Size(460, 920);
      final keyWg = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith(_TestAppStateNotifier.new)],
          child: RepaintBoundary(
            key: keyWg,
            child: MaterialApp(
              theme: MifanTheme.light(),
              home: const NodeEditorScreen(
                initialNode: ProxyNode(
                  id: 'wg1',
                  groupId: 'default',
                  name: 'Cloudflare WARP+',
                  protocol: ProxyProtocol.wireguard,
                  server: 'engage.cloudflareclient.com',
                  port: 2408,
                  wgPrivateKey: 'eG94b3hveG94b3hveG94b3hveG94b3hveG94b3hveG8=',
                  wgPublicKey: 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=',
                  wgLocalAddresses: ['172.16.0.2/32', '2606:4700:110::2/128'],
                  wgReserved: [12, 34, 56],
                  wgMtu: 1280,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('WireGuard'), findsWidgets);
      expect(find.text(tr('Private Key')), findsOneWidget);
      expect(find.text(tr('Peer Public Key')), findsOneWidget);
      await maybeCapturePng(tester, keyWg, 'v1018_wireguard_editor_zh.png');

      // E. FlClash-style Service Unlock Sheet with per-service concrete outbound node attribution
      tester.view.physicalSize = const Size(430, 860);
      final keyUnlock = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appStateProvider.overrideWith(_ConnectedUnlockSplitNotifier.new),
          ],
          child: RepaintBoundary(
            key: keyUnlock,
            child: MaterialApp(
              theme: MifanTheme.light(),
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => showServiceUnlockSheet(context: ctx),
                      child: const Text('OpenUnlock'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenUnlock'));
      await tester.pumpAndSettle();
      // Specific-node custom rule -> US-AI-Dedicated-01
      expect(find.text('US-AI-Dedicated-01'), findsOneWidget);
      // Live socket observed nodeName -> SG-Streaming-02 (Unicode escaped)
      expect(find.text('\u65b0\u52a0\u5761-\u6d41\u5a92\u4f53-02'), findsOneWidget);
      // Auto Fastest urltest winner unwound via proxyGroups.now -> pro-HK-05 (Gemini & YouTube)
      expect(find.text('pro-\u9999\u6e2f-05'), findsNWidgets(2));
      // Direct custom rule -> localized Direct badge
      expect(find.text(tr('Direct')), findsOneWidget);
      await maybeCapturePng(
        tester,
        keyUnlock,
        'v1018_service_unlock_nodes_zh.png',
      );
    });
  });
}
