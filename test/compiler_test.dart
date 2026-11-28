import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/core/compiler/full_clash_compiler.dart';
import 'package:mifan/core/compiler/singbox_config_compiler.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';

void main() {
  final singBoxExe = File('tools/sing-box/sing-box.exe');
  final rulesets = RulesetPaths(
    geositeCn: File('assets/rulesets/geosite-cn.srs').existsSync()
        ? File('assets/rulesets/geosite-cn.srs').absolute.path
        : '',
    geositeNotCn:
        File('assets/rulesets/geosite-geolocation-!cn.srs').existsSync()
            ? File('assets/rulesets/geosite-geolocation-!cn.srs').absolute.path
            : '',
    geositeAds:
        File('assets/rulesets/geosite-category-ads-all.srs').existsSync()
            ? File('assets/rulesets/geosite-category-ads-all.srs').absolute.path
            : '',
    geoipCn: File('assets/rulesets/geoip-cn.srs').existsSync()
        ? File('assets/rulesets/geoip-cn.srs').absolute.path
        : '',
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
        reason: 'sing-box check failed:\nSTDOUT: ${res.stdout}\nSTDERR: ${res.stderr}\nCONFIG:\n$configJson',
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

  group('SingBoxConfigCompiler schema validation against sing-box v1.14.6', () {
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

    test('compiles Node Mode + Chain Detour + Real-IP Split DNS + Custom Rules', () async {
      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: landing,
        allNodes: const [relay, landing, hy2],
        groupNodes: const [relay, landing, hy2],
        routing: const RoutingAndDnsConfig(
          preset: RoutingPreset.bypassLanAndCn,
          dnsMode: DnsMode.realIpSplit,
          adBlockEnabled: true,
          customRules: [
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

      await verifyWithRealSingBox(compiled.toPrettyJson());
    });

    test('compiles FakeIP mode & GFW-only preset', () async {
      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: hy2,
        allNodes: const [relay, landing, hy2],
        groupNodes: const [hy2],
        routing: const RoutingAndDnsConfig(
          preset: RoutingPreset.gfwOnly,
          dnsMode: DnsMode.fakeIp,
          adBlockEnabled: true,
        ),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'fakeip_secret',
        includeTun: true,
        isAndroid: false,
      );

      await verifyWithRealSingBox(compiled.toPrettyJson());
    });

    test('compiles Full Clash YAML Profile retaining proxy-groups & rules', () async {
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
  - name: "AutoBest"
    type: url-test
    proxies:
      - Node-Trojan
      - Node-SS
rules:
  - DOMAIN-SUFFIX,github.com,ProxySelect
  - GEOIP,LAN,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,ProxySelect
''';

      final compiled = FullClashProfileCompiler.compile(
        yamlText: clashYaml,
        routing: const RoutingAndDnsConfig(dnsMode: DnsMode.realIpSplit),
        settings: const AppSettings(),
        rulesetPaths: rulesets,
        clashSecret: 'clash_secret',
        includeTun: true,
        isAndroid: true,
      );

      await verifyWithRealSingBox(compiled.toPrettyJson());
    });
  });
}
