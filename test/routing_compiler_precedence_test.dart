import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/core/compiler/full_clash_compiler.dart';
import 'package:mifan/core/compiler/singbox_config_compiler.dart';
import 'package:mifan/core/l10n/app_i18n.dart';
import 'package:mifan/core/parser/node_display_cleaner.dart';
import 'package:mifan/core/parser/node_rename_engine.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/features/per_app_proxy/per_app_proxy_screen.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';
import 'package:mifan/models/telemetry.dart';

class _PerAppTestAppStateNotifier extends AppStateNotifier {
  @override
  AppUiState build() => AppUiState(
        data: AppDataSnapshot.initial(),
        initialized: true,
      );

  @override
  Future<void> initialize() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const sampleNode = ProxyNode(
    id: 'n1',
    groupId: 'g1',
    name: 'HK-Edge-01',
    protocol: ProxyProtocol.vless,
    server: 'edge.example.com',
    port: 443,
    uuid: '11111111-2222-3333-4444-555555555555',
    tls: TlsSecurityType.tls,
    sni: 'edge.example.com',
  );

  const sampleRulesets = RulesetPaths(
    pathsByTag: {
      'geosite-category-ads-all': 'assets/rulesets/geosite-category-ads-all.srs',
      'geosite-cn': 'assets/rulesets/geosite-cn.srs',
      'geoip-cn': 'assets/rulesets/geoip-cn.srs',
      'geosite-youtube': 'assets/rulesets/geosite-youtube.srs',
      'geosite-douyin': 'assets/rulesets/geosite-douyin.srs',
      'geosite-bytedance': 'assets/rulesets/geosite-bytedance.srs',
      'geosite-geolocation-!cn': 'assets/rulesets/geosite-geolocation-!cn.srs',
      'geosite-private': 'assets/rulesets/geosite-private.srs',
      'geoip-private': 'assets/rulesets/geoip-private.srs',
    },
    cacheDbPath: 'cache.db',
  );

  group('SingBoxConfigCompiler routing & DNS precedence invariants', () {
    test('Android TUN omits IPv6 address when ipv6Enabled is false and adds it when true', () {
      final v4Only = SingBoxConfigCompiler.compileNodeMode(
        activeNode: sampleNode,
        allNodes: const [sampleNode],
        groupNodes: const [sampleNode],
        routing: const RoutingAndDnsConfig(ipv6Enabled: false),
        settings: const AppSettings(),
        rulesetPaths: sampleRulesets,
        clashSecret: 'sec',
        includeTun: true,
        isAndroid: true,
      );
      final tunV4 = (v4Only.configMap['inbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .firstWhere((e) => e['type'] == 'tun');
      expect(tunV4['address'], equals(['172.19.0.1/30']));

      final dualStack = SingBoxConfigCompiler.compileNodeMode(
        activeNode: sampleNode,
        allNodes: const [sampleNode],
        groupNodes: const [sampleNode],
        routing: const RoutingAndDnsConfig(ipv6Enabled: true),
        settings: const AppSettings(),
        rulesetPaths: sampleRulesets,
        clashSecret: 'sec',
        includeTun: true,
        isAndroid: true,
      );
      final tunV6 = (dualStack.configMap['inbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .firstWhere((e) => e['type'] == 'tun');
      expect(
        tunV6['address'],
        equals(['172.19.0.1/30', 'fdfe:dcba:9876::1/126']),
      );
    });

    test('Domestic HTTPDNS bypass precedes geosite-category-ads-all in both DNS and route rules', () {
      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: sampleNode,
        allNodes: const [sampleNode],
        groupNodes: const [sampleNode],
        routing: const RoutingAndDnsConfig(
          adBlockEnabled: true,
          dnsMode: DnsMode.fakeIp,
        ),
        settings: const AppSettings(),
        rulesetPaths: sampleRulesets,
        clashSecret: 'sec',
        includeTun: true,
        isAndroid: true,
      );

      final dnsRules = (compiled.configMap['dns']['rules'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final dnsHttpDnsIdx = dnsRules.indexWhere(
        (r) =>
            r['server'] == 'dns_direct' &&
            r['domain'] is List &&
            (r['domain'] as List).contains('dig.bdurl.net') &&
            (r['domain'] as List).contains('httpdns.alicdn.com') &&
            (r['domain'] as List).contains('dns.weixin.qq.com'),
      );
      final dnsAdsRejectIdx = dnsRules.indexWhere(
        (r) =>
            r['action'] == 'reject' &&
            r['rule_set'] is List &&
            (r['rule_set'] as List).contains('geosite-category-ads-all'),
      );
      final dnsFakeIpIdx = dnsRules.indexWhere(
        (r) => r['server'] == 'dns_fakeip',
      );
      final dnsNcsiBypassIdx = dnsRules.indexWhere(
        (r) =>
            r['server'] == 'dns_direct' &&
            r['domain_suffix'] is List &&
            (r['domain_suffix'] as List).contains('msftconnecttest.com'),
      );

      expect(dnsHttpDnsIdx, greaterThanOrEqualTo(0));
      expect(dnsAdsRejectIdx, greaterThan(dnsHttpDnsIdx));
      expect(dnsNcsiBypassIdx, greaterThanOrEqualTo(0));
      expect(dnsFakeIpIdx, greaterThan(dnsHttpDnsIdx));
      expect(dnsFakeIpIdx, greaterThan(dnsNcsiBypassIdx));

      final routeRules = (compiled.configMap['route']['rules'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final routeHttpDnsIdx = routeRules.indexWhere(
        (r) =>
            r['outbound'] == 'direct' &&
            r['domain'] is List &&
            (r['domain'] as List).contains('dig.bdurl.net') &&
            (r['domain'] as List).contains('httpdns.alicdn.com'),
      );
      final routeAdsRejectIdx = routeRules.indexWhere(
        (r) =>
            r['action'] == 'reject' &&
            r['rule_set'] is List &&
            (r['rule_set'] as List).contains('geosite-category-ads-all'),
      );
      expect(routeHttpDnsIdx, greaterThanOrEqualTo(0));
      expect(routeAdsRejectIdx, greaterThan(routeHttpDnsIdx));
    });

    test('blockQuic rejects overseas/proxy QUIC while exempting CN geosite/geoip and domestic CDN', () {
      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: sampleNode,
        allNodes: const [sampleNode],
        groupNodes: const [sampleNode],
        routing: const RoutingAndDnsConfig(
          preset: RoutingPreset.bypassLanAndCn,
          blockQuic: true,
        ),
        settings: const AppSettings(),
        rulesetPaths: sampleRulesets,
        clashSecret: 'sec',
        includeTun: true,
        isAndroid: true,
      );

      final routeRules = (compiled.configMap['route']['rules'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final quicIdx = routeRules.indexWhere(
        (r) => r['type'] == 'logical' && r['action'] == 'reject',
      );
      final youtubeIdx = routeRules.indexWhere(
        (r) =>
            r['rule_set'] is List &&
            (r['rule_set'] as List).contains('geosite-youtube'),
      );
      expect(quicIdx, greaterThanOrEqualTo(0));
      // Must evaluate BEFORE proxy category rules like YouTube so YouTube QUIC is still blocked
      expect(youtubeIdx, greaterThan(quicIdx));

      final quicRule = routeRules[quicIdx];
      expect(quicRule['mode'], equals('and'));
      final subRules =
          (quicRule['rules'] as List<dynamic>).cast<Map<String, dynamic>>();
      // Must invert geosite-cn & geoip-cn so domestic direct QUIC is NEVER blocked
      final cnInvert = subRules.firstWhere(
        (r) => r['invert'] == true && r['rule_set'] is List,
      );
      expect(
        cnInvert['rule_set'],
        containsAll(<String>['geosite-cn', 'geoip-cn']),
      );

      // In directAll preset, blockQuic must NOT emit any QUIC reject rule at all
      final directAll = SingBoxConfigCompiler.compileNodeMode(
        activeNode: sampleNode,
        allNodes: const [sampleNode],
        groupNodes: const [sampleNode],
        routing: const RoutingAndDnsConfig(
          preset: RoutingPreset.directAll,
          blockQuic: true,
        ),
        settings: const AppSettings(),
        rulesetPaths: sampleRulesets,
        clashSecret: 'sec',
        includeTun: true,
        isAndroid: true,
      );
      final directAllRules =
          (directAll.configMap['route']['rules'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
      expect(
        directAllRules.where((r) => r['action'] == 'reject' && r['type'] == 'logical'),
        isEmpty,
      );
    });

    test('FullClashProfileCompiler exempts CN QUIC and domestic FakeIP DNS bypasses', () {
      const yaml = '''
proxies:
  - name: "Edge-HK"
    type: ss
    server: hk.example.com
    port: 8388
    cipher: aes-128-gcm
    password: "secret"
proxy-groups:
  - name: "PROXY"
    type: select
    proxies:
      - "Edge-HK"
rules:
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
''';
      final compiled = FullClashProfileCompiler.compile(
        yamlText: yaml,
        routing: const RoutingAndDnsConfig(
          blockQuic: true,
          dnsMode: DnsMode.fakeIp,
          ipv6Enabled: false,
        ),
        settings: const AppSettings(),
        rulesetPaths: sampleRulesets,
        clashSecret: 'sec',
        includeTun: true,
        isAndroid: true,
      );

      final routeRules = (compiled.configMap['route']['rules'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final quicRule = routeRules.firstWhere(
        (r) => r['type'] == 'logical' && r['action'] == 'reject',
      );
      final subRules =
          (quicRule['rules'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(
        subRules.any(
          (r) =>
              r['invert'] == true &&
              r['rule_set'] is List &&
              (r['rule_set'] as List).contains('geosite-cn'),
        ),
        isTrue,
      );

      final dnsRules = (compiled.configMap['dns']['rules'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final httpDnsIdx = dnsRules.indexWhere(
        (r) =>
            r['server'] == 'dns_direct' &&
            r['domain'] is List &&
            (r['domain'] as List).contains('dig.bdurl.net'),
      );
      final fakeIpIdx = dnsRules.indexWhere(
        (r) => r['server'] == 'dns_fakeip',
      );
      expect(httpDnsIdx, greaterThanOrEqualTo(0));
      expect(fakeIpIdx, greaterThan(httpDnsIdx));
    });

    test('Compiled blockQuic + FakeIP config passes sing-box binary check when available', () async {
      final sbExe = File('tools/sing-box/sing-box.exe');
      final cnSrs = File('assets/rulesets/geosite-cn.srs');
      final ipCnSrs = File('assets/rulesets/geoip-cn.srs');
      if (!Platform.isWindows ||
          !sbExe.existsSync() ||
          !cnSrs.existsSync() ||
          !ipCnSrs.existsSync()) {
        return;
      }

      final compiled = SingBoxConfigCompiler.compileNodeMode(
        activeNode: sampleNode,
        allNodes: const [sampleNode],
        groupNodes: const [sampleNode],
        routing: const RoutingAndDnsConfig(
          preset: RoutingPreset.bypassLanAndCn,
          blockQuic: true,
          dnsMode: DnsMode.fakeIp,
          adBlockEnabled: true,
          ipv6Enabled: false,
        ),
        settings: const AppSettings(),
        rulesetPaths: RulesetPaths(
          pathsByTag: {
            'geosite-cn': cnSrs.absolute.path,
            'geoip-cn': ipCnSrs.absolute.path,
          },
          cacheDbPath: '${Directory.systemTemp.path}/axiom_test_cache.db',
        ),
        clashSecret: 'sec',
        includeTun: false,
        isAndroid: false,
      );

      final tmpFile = File(
        '${Directory.systemTemp.path}/axiom_compiler_check_${DateTime.now().millisecondsSinceEpoch}.json',
      );
      try {
        await tmpFile.writeAsString(jsonEncode(compiled.configMap));
        final res = await Process.run(sbExe.path, ['check', '-c', tmpFile.path]);
        expect(
          res.exitCode,
          0,
          reason: 'sing-box check failed: ${res.stderr}\n${res.stdout}',
        );
      } finally {
        if (tmpFile.existsSync()) {
          tmpFile.deleteSync();
        }
      }
    });

    test('PerAppProxyScreen.matchDomesticBypassPackages selects only known domestic apps', () {
      const apps = [
        InstalledAppInfo(packageName: 'com.tencent.mm', label: 'WeChat', isSystemApp: false),
        InstalledAppInfo(packageName: 'com.ss.android.ugc.aweme.lite', label: 'Douyin Lite', isSystemApp: false),
        InstalledAppInfo(packageName: 'com.eg.android.AlipayGphone', label: 'Alipay', isSystemApp: false),
        InstalledAppInfo(packageName: 'org.telegram.messenger', label: 'Telegram', isSystemApp: false),
        InstalledAppInfo(packageName: 'com.google.android.youtube', label: 'YouTube', isSystemApp: false),
      ];
      final matched = PerAppProxyScreen.matchDomesticBypassPackages(apps);
      expect(
        matched,
        equals([
          'com.tencent.mm',
          'com.ss.android.ugc.aweme.lite',
          'com.eg.android.AlipayGphone',
        ]),
      );
    });

    testWidgets('PerAppProxyScreen renders domestic bypass preset cleanly in EN & ZH without overflow', (tester) async {
      await AppI18n.ensureLoaded();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        AppI18n.setLanguage(AppLanguage.en);
      });

      AppI18n.setLanguage(AppLanguage.en);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(_PerAppTestAppStateNotifier.new),
          ],
          child: const MaterialApp(
            home: PerAppProxyScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bypass Domestic Apps'), findsOneWidget);
      expect(tester.takeException(), isNull);

      AppI18n.setLanguage(AppLanguage.zh);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(_PerAppTestAppStateNotifier.new),
          ],
          child: const MaterialApp(
            home: PerAppProxyScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(tr('Bypass Domestic Apps')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('NodeDisplayCleaner groups flagless CJK node names into exact regions and filters CJK info nodes', () async {
      await AppI18n.ensureLoaded();
      AppI18n.setLanguage(AppLanguage.zh);
      addTearDown(() => AppI18n.setLanguage(AppLanguage.en));

      ProxyNode mk(String id, String name) => ProxyNode(
            id: id,
            groupId: 'g1',
            name: name,
            protocol: ProxyProtocol.vless,
            server: '$id.example.com',
            port: 443,
            uuid: '11111111-2222-3333-4444-555555555555',
          );

      // Flagless CJK names matching real subscriptions (HK, US, ID vs IN, LA, AE, MA, RS, HR, AL, CR)
      final nodes = <ProxyNode>[
        mk('hk1', 'lite-\u9999\u6e2f-01'),
        mk('us1', 'pro-\u7f8e\u56fd01'),
        mk('id1', 'pro-\u5370\u5ea6\u5c3c\u897f\u4e9a-2x'),
        mk('in1', 'pro-\u5370\u5ea6-2x'),
        mk('la1', 'pro-\u8001\u631d-2x'),
        mk('ae1', 'pro-\u8fea\u62dc-2x'),
        mk('ma1', 'pro-\u6469\u6d1b\u54e5-5x'),
        mk('rs1', 'pro-\u585e\u5c14\u7ef4\u4e9a-2x'),
        mk('hr1', 'pro-\u514b\u7f57\u5730\u4e9a-2x'),
        mk('al1', 'pro-\u963f\u5c14\u5df4\u5c3c\u4e9a-2x'),
        mk('cr1', 'pro-\u54e5\u65af\u8fbe\u9ece\u52a0-2x'),
      ];

      final buckets = NodeDisplayCleaner.groupByRegion(nodes);
      final byCode = {for (final b in buckets) b.countryCode: b};
      expect(byCode.keys, containsAll(['HK', 'US', 'ID', 'IN', 'LA', 'AE', 'MA', 'RS', 'HR', 'AL', 'CR']));
      expect(byCode['ID']!.items.single.node.id, equals('id1'));
      expect(byCode['IN']!.items.single.node.id, equals('in1'));
      expect(byCode['HK']!.regionName, equals(tr('Hong Kong')));

      // Works identically even when UI language is English
      AppI18n.setLanguage(AppLanguage.en);
      final enBuckets = NodeDisplayCleaner.groupByRegion(nodes);
      expect(enBuckets.map((b) => b.countryCode), containsAll(['HK', 'US', 'ID', 'IN', 'LA']));
      expect(
        enBuckets.firstWhere((b) => b.countryCode == 'LA').regionName,
        equals('Laos'),
      );

      // CJK info notice node detection & summary extraction
      final infoNode = mk('info1', '\u5269\u4f59\u6d41\u91cf\uff1a128.5 GB');
      expect(NodeDisplayCleaner.isInfoNoticeNode(infoNode), isTrue);
      final renamed = NodeRenameEngine.applyToNodes(
        nodes: [infoNode, nodes.first],
        config: const GroupNamingConfig(filterInfoNodes: true),
        sourcesById: const {},
      );
      expect(renamed.first.hiddenByFilter, isTrue);
      expect(renamed.last.hiddenByFilter, isFalse);
    });
  });
}
