import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/theme.dart';
import 'package:mifan/core/compiler/singbox_config_compiler.dart';
import 'package:mifan/core/parser/clash_provider_resolver.dart';
import 'package:mifan/core/parser/clash_yaml_parser.dart';
import 'package:mifan/core/parser/singbox_json_parser.dart';
import 'package:mifan/core/parser/uri_parser.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/ui/axiom_launch_actuator.dart';
import 'package:mifan/ui/motion_primitives.dart';

void main() {
  group('Tsubasa Wire-310 protocol support', () {
    test('parses and round-trips tsubasa:// share URIs', () {
      const uri =
          'tsubasa://unit-test-secret@edge.example.com:15300?fec=1&look=quic&sni=www.cloudflare.com&paths=4&hop=600s#Tokyo%20Tsubasa';
      final parsed = ShareUriParser.parseLine(uri);
      expect(parsed, isNotNull);
      expect(parsed!.protocol, ProxyProtocol.tsubasa);
      expect(parsed.name, 'Tokyo Tsubasa');
      expect(parsed.server, 'edge.example.com');
      expect(parsed.port, 15300);
      expect(parsed.password, 'unit-test-secret');
      expect(parsed.tsubasaFec, isTrue);
      expect(parsed.tsubasaLook, 'quic');
      expect(parsed.tsubasaLookName, 'www.cloudflare.com');
      expect(parsed.tsubasaPaths, 4);
      expect(parsed.hopIntervalSec, 600);

      final exported = ShareUriParser.toShareUri(parsed);
      final reparsed = ShareUriParser.parseLine(exported);
      expect(reparsed, isNotNull);
      expect(reparsed!.protocol, ProxyProtocol.tsubasa);
      expect(reparsed.password, 'unit-test-secret');
      expect(reparsed.tsubasaLook, 'quic');
      expect(reparsed.tsubasaLookName, 'www.cloudflare.com');
      expect(reparsed.tsubasaPaths, 4);
      expect(reparsed.hopIntervalSec, 600);
    });

    test('parses Clash YAML tsubasa proxy and compiles sing-box outbound', () {
      const yaml = '''
proxies:
  - name: "Oracle-Tsubasa"
    type: tsubasa
    server: 203.0.113.10
    port: 15300
    password: "demo-password"
    fec: true
    look: quic
    look-name: www.cloudflare.com
    paths: 4
    hop: 10m
''';
      final res = ClashYamlParser.parse(yaml);
      expect(res, isNotNull);
      expect(res!.nodes, hasLength(1));
      final node = res.nodes.first;
      expect(node.protocol, ProxyProtocol.tsubasa);
      expect(node.port, 15300);
      expect(node.tsubasaFec, isTrue);
      expect(node.tsubasaLook, 'quic');
      expect(node.tsubasaLookName, 'www.cloudflare.com');
      expect(node.tsubasaPaths, 4);
      expect(node.hopIntervalSec, 600);

      final clashMap = ClashProviderResolver.proxyNodeToClashMap(node);
      expect(clashMap['type'], 'tsubasa');
      expect(clashMap['look'], 'quic');
      expect(clashMap['paths'], 4);

      final outbound = SingBoxConfigCompiler.compileNodeOutbound(
        node,
        {node.id: node},
      );
      expect(outbound['type'], 'tsubasa');
      expect(outbound['server'], '203.0.113.10');
      expect(outbound['server_port'], 15300);
      expect(outbound['password'], 'demo-password');
      expect(outbound['fec'], isTrue);
      expect(outbound['look'], 'quic');
      expect(outbound['look_name'], 'www.cloudflare.com');
      expect(outbound['paths'], 4);
      expect(outbound['hop'], '600s');
      expect(outbound.containsKey('tls'), isFalse);

      final sbParsed = SingBoxJsonParser.parse(
        jsonEncode({
          'outbounds': [outbound],
        }),
      );
      expect(sbParsed, isNotNull);
      expect(sbParsed!.nodes, hasLength(1));
      final imported = sbParsed.nodes.first;
      expect(imported.protocol, ProxyProtocol.tsubasa);
      expect(imported.tsubasaLook, 'quic');
      expect(imported.tsubasaLookName, 'www.cloudflare.com');
      expect(imported.tsubasaPaths, 4);

      final roundTripJson = ProxyNode.fromJson(node.toJson());
      expect(roundTripJson.protocol, ProxyProtocol.tsubasa);
      expect(roundTripJson.tsubasaLook, 'quic');
      expect(roundTripJson.tsubasaLookName, 'www.cloudflare.com');
      expect(roundTripJson.tsubasaPaths, 4);
    });
  });

  group('UI Motion Primitives & Staged Actuator Convergence', () {
    testWidgets(
        'AxiomCollapsibleSection, AxiomSlidingSegmentedTrack, and staged AxiomLaunchActuator settle cleanly with zero lingering tickers',
        (tester) async {
      var expanded = true;
      var segIdx = 0;
      var busy = false;
      var connected = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: MifanTheme.light(),
          home: StatefulBuilder(
            builder: (ctx, setLocal) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => setLocal(() => expanded = !expanded),
                    child: const Text('ToggleSection'),
                  ),
                  AxiomCollapsibleSection(
                    expanded: expanded,
                    itemCount: 4,
                    child: const SizedBox(
                      height: 80,
                      child: Text('ExpandedBody'),
                    ),
                  ),
                  AxiomSlidingSegmentedTrack(
                    count: 3,
                    selectedIndex: segIdx,
                    height: 36,
                    trackRadius: 14,
                    thumbRadius: 11,
                    trackColor: Colors.grey.shade200,
                    thumbColor: Colors.blue,
                    onSelect: (i) => setLocal(() => segIdx = i),
                    itemBuilder: (_, i, sel) => Text('Tab$i'),
                  ),
                  AxiomLaunchActuator(
                    isConnected: connected,
                    isBusy: busy,
                    onToggle: () => setLocal(() {
                      if (!busy && !connected) {
                        busy = true;
                      } else if (busy) {
                        busy = false;
                        connected = true;
                      } else {
                        connected = false;
                      }
                    }),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('ExpandedBody'), findsOneWidget);

      // Collapse smoothly and verify child unmounts after animation settles
      await tester.tap(find.text('ToggleSection'));
      await tester.pump(const Duration(milliseconds: 90));
      expect(find.text('ExpandedBody'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('ExpandedBody'), findsNothing);

      // Slide segmented pill
      await tester.tap(find.text('Tab2'));
      await tester.pumpAndSettle();
      expect(segIdx, 2);

      // Stage 1: Connecting (busy) -> Stage 2: Connected -> converges to 0% idle tickers after 8.4s
      await tester.tap(find.byType(AxiomLaunchActuator));
      await tester.pump(const Duration(milliseconds: 200));
      expect(busy, isTrue);

      // Simulate handshake completing into Connected state
      final btnState = tester.state<State<StatefulWidget>>(
        find.byType(StatefulBuilder),
      ) as dynamic;
      btnState.setState(() {
        busy = false;
        connected = true;
      });
      await tester.pump(const Duration(milliseconds: 500));
      // Verify post-ignition ambient cycle naturally settles with pumpAndSettle (no infinite ticker!)
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(connected, isTrue);
    });
  });
}
