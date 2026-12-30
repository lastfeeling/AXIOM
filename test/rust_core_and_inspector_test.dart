import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/theme.dart';
import 'package:mifan/core/compiler/rule_match_simulator.dart';
import 'package:mifan/core/ffi/axiom_core_ffi.dart';
import 'package:mifan/core/parser/subscription_parser.dart';
import 'package:mifan/core/storage/traffic_stats_tracker.dart';
import 'package:mifan/features/settings/ruleset_inspector_screen.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';

void main() {
  group('Rust axiom_core FFI & authentic binary .srs engine', () {
    test('loads native axiom_core library and reports version', () {
      expect(AxiomCoreFfi.instance.isAvailable, isTrue);
      expect(AxiomCoreFfi.instance.version, startsWith('axiom_core/'));
    });

    test('evaluates and inspects real MetaCubeX binary .srs rule-sets', () {
      final openaiPath = AxiomCoreFfi.resolveSrsFilePath('geosite-openai');
      final geoipCnPath = AxiomCoreFfi.resolveSrsFilePath('geoip-cn');
      expect(openaiPath, isNotNull);
      expect(geoipCnPath, isNotNull);

      expect(
        AxiomCoreFfi.instance.matchSrsFile(
          srsPath: openaiPath!,
          kind: 'domain',
          target: 'chatgpt.com',
        ),
        isTrue,
      );
      expect(
        AxiomCoreFfi.instance.matchSrsFile(
          srsPath: openaiPath,
          kind: 'domain',
          target: 'bilibili.com',
        ),
        isFalse,
      );

      expect(
        AxiomCoreFfi.instance.matchSrsFile(
          srsPath: geoipCnPath!,
          kind: 'ip',
          target: '223.5.5.5',
        ),
        isTrue,
      );
      expect(
        AxiomCoreFfi.instance.matchSrsFile(
          srsPath: geoipCnPath,
          kind: 'ip',
          target: '1.1.1.1',
        ),
        isFalse,
      );

      final inspectOpenai = AxiomCoreFfi.instance.inspectSrsFile(
        srsPath: openaiPath,
        searchQuery: 'chatgpt',
      );
      expect(inspectOpenai.ok, isTrue);
      expect(inspectOpenai.counts.total, greaterThan(5));
      expect(inspectOpenai.totalFiltered, greaterThanOrEqualTo(1));
      expect(
        inspectOpenai.entries.any((e) => e.value.contains('chatgpt')),
        isTrue,
      );

      // Searching an IP inside geoip-cn finds the exact containing CIDR block
      final inspectCnIp = AxiomCoreFfi.instance.inspectSrsFile(
        srsPath: geoipCnPath,
        searchQuery: '223.5.5.5',
        typeFilter: 'IP-CIDR',
      );
      expect(inspectCnIp.ok, isTrue);
      expect(inspectCnIp.totalFiltered, 1);
      expect(inspectCnIp.entries.single.type, 'IP-CIDR');
    });

    test('RuleMatchSimulator reports exact matched binary .srs tags via Rust FFI', () {
      const group = SubscriptionGroup(id: 'default', name: 'Default');
      const node = ProxyNode(
        id: 'n1',
        groupId: 'default',
        name: 'JP-Tsubasa',
        protocol: ProxyProtocol.tsubasa,
        server: '203.0.113.10',
        port: 15300,
      );

      final simOpenai = RuleMatchSimulator.simulate(
        rawInput: 'https://sora.chatgpt.com/explore',
        routing: const RoutingAndDnsConfig(),
        activeGroup: group,
        allNodes: const [node],
        activeNodeDisplayName: 'JP-Tsubasa',
      );
      expect(simOpenai.action, RuleActionType.proxy);
      expect(simOpenai.matchedRuleTitle, 'OpenAI');
      expect(simOpenai.matchedDetail, 'geosite-openai');

      final simCnIp = RuleMatchSimulator.simulate(
        rawInput: '223.5.5.5',
        routing: const RoutingAndDnsConfig(),
        activeGroup: group,
        allNodes: const [node],
        activeNodeDisplayName: 'JP-Tsubasa',
      );
      expect(simCnIp.action, RuleActionType.direct);
      expect(simCnIp.matchedDetail, 'geoip-cn');
    });

    test('SubscriptionParser & TrafficStatsTracker execute through Rust FFI cleanly', () {
      const rawUris =
          'tsubasa://psk123@jp.example.com:15300?fec=1&look=quic&look-name=www.cloudflare.com&paths=6#JP-Wire310\n'
          'vless://11111111-2222-3333-4444-555555555555@sg.example.com:443?security=reality&pbk=TESTPBK&sid=12ab#SG-Reality';
      final parsed = SubscriptionParser.parseContent(rawUris, groupId: 'g_rust');
      expect(parsed.nodes.length, 2);
      expect(parsed.nodes.first.protocol, ProxyProtocol.tsubasa);
      expect(parsed.nodes.first.tsubasaPaths, 6);
      expect(parsed.nodes.last.protocol, ProxyProtocol.vless);
      expect(parsed.nodes.last.tls, TlsSecurityType.reality);

      expect(
        TrafficStatsTracker.normalizeRootDomain(
          'cdn.bilivideo.com.cn',
          '1.2.3.4',
        ),
        'bilivideo.com.cn',
      );

      // Multi-byte UTF-8 character straddling byte 4096 must never abort Rust FFI
      for (int padLen = 4090; padLen <= 4098; padLen++) {
        final buf = StringBuffer('proxies:\n  - name: "');
        while (buf.length < padLen) {
          buf.write('a');
        }
        buf.write('\u5BBD');
        buf.write(
          '"\n    type: trojan\n    server: hk.example.com\n    port: 443\n    password: pw\n',
        );
        final utf8Parsed = SubscriptionParser.parseContent(
          buf.toString(),
          groupId: 'g_utf8',
        );
        expect(utf8Parsed.nodes.length, 1);
      }
    });
  });

  group('RuleSetInspectorScreen UI & accessibility', () {
    testWidgets(
      'renders real .srs entries, filters by keyword, and scales cleanly at 1.5x on mobile & desktop',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: MifanTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.5),
              ),
              child: child!,
            ),
            home: const RuleSetInspectorScreen(initialTag: 'geosite-openai'),
          ),
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pumpAndSettle();

        expect(find.text('Inspect Rules'), findsOneWidget);
        expect(find.text('geosite-openai'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Filter inside geosite-openai
        await tester.enterText(find.byType(TextField), 'chatgpt');
        await tester.pumpAndSettle();
        expect(find.textContaining('chatgpt'), findsWidgets);
        expect(tester.takeException(), isNull);

        // Switch to wide desktop layout
        await tester.binding.setSurfaceSize(const Size(1180, 760));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Ensure live Rust FFI library loaded cleanly across host / target triples
        expect(AxiomCoreFfi.instance.isAvailable, isTrue);
      },
    );
  });
}
