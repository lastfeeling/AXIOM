import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/core/clash_api/smart_auto_stop.dart';
import 'package:mifan/core/clash_api/smart_node_switcher.dart';
import 'package:mifan/core/ffi/axiom_core_ffi.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';

void main() {
  group('SmartNetworkMatcher & PhysicalNetworkSnapshot (zero-permission)', () {
    test('normalizes rule lists and validates IPv4, CIDR, gateway, and cellular tokens', () {
      final normalized = SmartNetworkMatcher.normalizeRuleList(
        '  Gateway: 192.168.5.1 , 10.10.0.0/16;\nCELLULAR , gateway:192.168.5.1 , 192.168.1.50 ',
      );
      expect(
        normalized,
        <String>[
          'gateway:192.168.5.1',
          '10.10.0.0/16',
          'cellular',
          '192.168.1.50',
        ],
      );

      expect(SmartNetworkMatcher.isValidRuleToken('192.168.1.100'), isTrue);
      expect(SmartNetworkMatcher.isValidRuleToken('192.168.1.0/24'), isTrue);
      expect(SmartNetworkMatcher.isValidRuleToken('10.10.0.0/16'), isTrue);
      expect(SmartNetworkMatcher.isValidRuleToken('gateway:192.168.5.1'), isTrue);
      expect(SmartNetworkMatcher.isValidRuleToken('gateway:192.168.0.0/16'), isTrue);
      expect(SmartNetworkMatcher.isValidRuleToken('CELLULAR'), isTrue);

      // Reject malformed / unsupported tokens
      expect(SmartNetworkMatcher.isValidRuleToken(''), isFalse);
      expect(SmartNetworkMatcher.isValidRuleToken('192.168.1.999'), isFalse);
      expect(SmartNetworkMatcher.isValidRuleToken('192.168.1'), isFalse);
      expect(SmartNetworkMatcher.isValidRuleToken('192.168.1.0/33'), isFalse);
      expect(SmartNetworkMatcher.isValidRuleToken('192.168.1.0/-1'), isFalse);
      expect(SmartNetworkMatcher.isValidRuleToken('gateway:bad_ip'), isFalse);
      expect(SmartNetworkMatcher.isValidRuleToken('ssid:MyHomeWifi'), isFalse);
    });

    test('matches exact IP, /24 & /16 CIDR, gateway exact & CIDR, and cellular', () {
      const homeWifi = PhysicalNetworkSnapshot(
        ips: <String>['192.168.5.102'],
        cidrs: <String>['192.168.5.102/24'],
        gateways: <String>['192.168.5.1'],
        isWifi: true,
        hasPhysicalNetwork: true,
        interfaceName: 'Wi-Fi',
        networkKey: 'gw:192.168.5.1',
      );

      expect(homeWifi.displaySummary, '192.168.5.102 \u00B7 GW 192.168.5.1');
      expect(homeWifi.suggestedGatewayRule, 'gateway:192.168.5.1');
      expect(homeWifi.suggestedSubnetRule, '192.168.5.0/24');

      // Exact IP match
      expect(
        SmartNetworkMatcher.evaluate(
          snapshot: homeWifi,
          rulesText: '192.168.5.102',
          stopOnCellular: false,
        ),
        (matched: true, matchedRule: '192.168.5.102'),
      );

      // /24 subnet CIDR match & non-match
      expect(
        SmartNetworkMatcher.evaluate(
          snapshot: homeWifi,
          rulesText: '192.168.5.0/24',
          stopOnCellular: false,
        ),
        (matched: true, matchedRule: '192.168.5.0/24'),
      );
      expect(
        SmartNetworkMatcher.evaluate(
          snapshot: homeWifi,
          rulesText: '192.168.6.0/24',
          stopOnCellular: false,
        ).matched,
        isFalse,
      );

      // /16 corporate CIDR match
      const corpLan = PhysicalNetworkSnapshot(
        ips: <String>['10.10.42.19'],
        cidrs: <String>['10.10.42.19/16'],
        gateways: <String>['10.10.0.1'],
        hasPhysicalNetwork: true,
        interfaceName: 'Ethernet',
        networkKey: 'gw:10.10.0.1',
      );
      expect(
        SmartNetworkMatcher.evaluate(
          snapshot: corpLan,
          rulesText: '10.10.0.0/16',
          stopOnCellular: false,
        ),
        (matched: true, matchedRule: '10.10.0.0/16'),
      );

      // Gateway exact & Gateway CIDR match
      expect(
        SmartNetworkMatcher.evaluate(
          snapshot: homeWifi,
          rulesText: 'gateway:192.168.5.1',
          stopOnCellular: false,
        ),
        (matched: true, matchedRule: 'gateway:192.168.5.1'),
      );
      expect(
        SmartNetworkMatcher.evaluate(
          snapshot: homeWifi,
          rulesText: 'gateway:192.168.0.0/16',
          stopOnCellular: false,
        ),
        (matched: true, matchedRule: 'gateway:192.168.0.0/16'),
      );

      // Cellular rule & stopOnCellular toggle
      const cell5g = PhysicalNetworkSnapshot(
        ips: <String>['10.145.22.9'],
        isCellular: true,
        hasPhysicalNetwork: true,
        interfaceName: 'rmnet_data0',
        networkKey: 'cellular',
      );
      expect(cell5g.displaySummary, 'Cellular');
      expect(
        SmartNetworkMatcher.evaluate(
          snapshot: cell5g,
          rulesText: 'gateway:192.168.5.1',
          stopOnCellular: false,
        ).matched,
        isFalse,
      );
      expect(
        SmartNetworkMatcher.evaluate(
          snapshot: cell5g,
          rulesText: 'gateway:192.168.5.1, cellular',
          stopOnCellular: false,
        ),
        (matched: true, matchedRule: 'cellular'),
      );
      expect(
        SmartNetworkMatcher.evaluate(
          snapshot: cell5g,
          rulesText: '',
          stopOnCellular: true,
        ),
        (matched: true, matchedRule: 'cellular'),
      );
    });

    test('PhysicalNetworkProber filters virtual TUN adapters and parses Windows route table', () {
      expect(PhysicalNetworkProber.isVirtualInterfaceName('SingBox TUN'), isTrue);
      expect(PhysicalNetworkProber.isVirtualInterfaceName('wintun0'), isTrue);
      expect(PhysicalNetworkProber.isVirtualInterfaceName('Tailscale'), isTrue);
      expect(PhysicalNetworkProber.isVirtualInterfaceName('vEthernet (WSL)'), isTrue);
      expect(PhysicalNetworkProber.isVirtualInterfaceName('Wi-Fi'), isFalse);
      expect(PhysicalNetworkProber.isVirtualInterfaceName('Ethernet'), isFalse);

      expect(PhysicalNetworkProber.isVirtualIpv4('172.19.0.1'), isTrue);
      expect(PhysicalNetworkProber.isVirtualIpv4('198.18.0.2'), isTrue);
      expect(PhysicalNetworkProber.isVirtualIpv4('100.100.100.100'), isTrue);
      expect(PhysicalNetworkProber.isVirtualIpv4('169.254.12.34'), isTrue);
      expect(PhysicalNetworkProber.isVirtualIpv4('192.168.5.102'), isFalse);

      const sampleRouteOutput = '''
IPv4 Route Table
===========================================================================
Active Routes:
Network Destination        Netmask          Gateway       Interface  Metric
          0.0.0.0          0.0.0.0         On-link        172.19.0.1      1
          0.0.0.0          0.0.0.0       172.19.0.2       172.19.0.1      2
          0.0.0.0          0.0.0.0      192.168.5.1    192.168.5.102     25
          0.0.0.0          0.0.0.0       10.20.30.1      10.20.30.88     50
===========================================================================
''';
      final routes =
          PhysicalNetworkProber.parseWindowsRoutePrint(sampleRouteOutput);
      expect(routes.length, 2);
      expect(routes.first.gateway, '192.168.5.1');
      expect(routes.first.interfaceIp, '192.168.5.102');
      expect(routes.first.metric, 25);
    });
  });

  group('SmartAutoStopDecisionEngine full lifecycle', () {
    test(
      'home gateway auto-pause -> leave home to 5G auto-resume -> come back home auto-pause -> manual override stays connected -> leave home resets override',
      () {
        final engine = SmartAutoStopDecisionEngine();
        const rules = 'gateway:192.168.5.1';

        const homeWifi = PhysicalNetworkSnapshot(
          ips: <String>['192.168.5.102'],
          cidrs: <String>['192.168.5.102/24'],
          gateways: <String>['192.168.5.1'],
          isWifi: true,
          hasPhysicalNetwork: true,
          interfaceName: 'Wi-Fi',
          networkKey: 'gw:192.168.5.1',
        );
        const mobile5g = PhysicalNetworkSnapshot(
          ips: <String>['10.88.1.9'],
          isCellular: true,
          hasPhysicalNetwork: true,
          interfaceName: 'rmnet0',
          networkKey: 'cellular',
        );
        const transientOffline = PhysicalNetworkSnapshot.offline();

        // 1. Arrive home while tunnel is active -> auto-pause!
        final step1 = engine.evaluateTransition(
          enabled: true,
          rulesText: rules,
          stopOnCellular: false,
          isTunnelActive: true,
          snapshot: homeWifi,
        );
        expect(step1.action, SmartAutoStopAction.pauseTunnel);
        expect(step1.matchedRule, 'gateway:192.168.5.1');
        expect(engine.isSmartPaused, isTrue);

        // Repeated check while still paused at home -> noop
        final step1Repeat = engine.evaluateTransition(
          enabled: true,
          rulesText: rules,
          stopOnCellular: false,
          isTunnelActive: false,
          snapshot: homeWifi,
        );
        expect(step1Repeat.action, SmartAutoStopAction.none);
        expect(engine.isSmartPaused, isTrue);

        // 2. Leave home: brief Wi-Fi drop (offline) preserves smart-paused state, then 5G triggers auto-resume!
        final handoverGap = engine.evaluateTransition(
          enabled: true,
          rulesText: rules,
          stopOnCellular: false,
          isTunnelActive: false,
          snapshot: transientOffline,
        );
        expect(handoverGap.action, SmartAutoStopAction.none);
        expect(engine.isSmartPaused, isTrue);

        final step2 = engine.evaluateTransition(
          enabled: true,
          rulesText: rules,
          stopOnCellular: false,
          isTunnelActive: false,
          snapshot: mobile5g,
        );
        expect(step2.action, SmartAutoStopAction.resumeTunnel);
        expect(engine.isSmartPaused, isFalse);

        // 3. Come back home while tunnel is active -> auto-pause again!
        final step3 = engine.evaluateTransition(
          enabled: true,
          rulesText: rules,
          stopOnCellular: false,
          isTunnelActive: true,
          snapshot: homeWifi,
        );
        expect(step3.action, SmartAutoStopAction.pauseTunnel);
        expect(engine.isSmartPaused, isTrue);

        // 4. User manually connects while at home -> override keeps tunnel connected!
        engine.recordManualConnect(homeWifi.networkKey);
        expect(engine.isSmartPaused, isFalse);
        expect(engine.manualOverrideNetworkKey, 'gw:192.168.5.1');

        final step4 = engine.evaluateTransition(
          enabled: true,
          rulesText: rules,
          stopOnCellular: false,
          isTunnelActive: true,
          snapshot: homeWifi,
        );
        expect(step4.action, SmartAutoStopAction.none);
        expect(engine.manualOverrideNetworkKey, 'gw:192.168.5.1');

        // 5. Leave home to 5G -> resets manualOverrideNetworkKey automatically!
        final step5Leave = engine.evaluateTransition(
          enabled: true,
          rulesText: rules,
          stopOnCellular: false,
          isTunnelActive: true,
          snapshot: mobile5g,
        );
        expect(step5Leave.action, SmartAutoStopAction.none);
        expect(engine.manualOverrideNetworkKey, isNull);

        // Returning home now auto-pauses again because override was cleared
        final step5Return = engine.evaluateTransition(
          enabled: true,
          rulesText: rules,
          stopOnCellular: false,
          isTunnelActive: true,
          snapshot: homeWifi,
        );
        expect(step5Return.action, SmartAutoStopAction.pauseTunnel);
      },
    );
  });

  group('AxiomCoreFfi Node Health Engine & SmartFailoverTracker', () {
    setUp(() {
      AxiomCoreFfi.instance.clearNodeHealth();
    });

    tearDown(() {
      AxiomCoreFfi.instance.clearNodeHealth();
    });

    test(
      'scores stable node higher than flapping node, isolates network keys, and round-trips JSON',
      () {
        expect(AxiomCoreFfi.instance.isAvailable, isTrue);
        expect(AxiomCoreFfi.instance.isHealthNativeAvailable, isTrue);

        const now = 1735800000;
        for (var i = 0; i < 14; i++) {
          final ts = now - (14 - i) * 60;
          AxiomCoreFfi.instance.recordNodeHealthSample(
            'gw:192.168.1.1',
            'hk_stable',
            60,
            nowSec: ts,
          );
          AxiomCoreFfi.instance.recordNodeHealthSample(
            'gw:192.168.1.1',
            'hk_flapping',
            i.isEven ? 35 : -1,
            nowSec: ts,
          );
          AxiomCoreFfi.instance.recordNodeHealthSample(
            'gw:192.168.1.1',
            'hk_spiky',
            i % 3 == 0 ? 620 : 35,
            nowSec: ts,
          );
        }

        // Network isolation: record timeouts for hk_stable on cellular only
        AxiomCoreFfi.instance.recordNodeHealthBatch(
          'cellular',
          <String, int>{'hk_stable': -1},
          nowSec: now,
        );

        final homeScores = AxiomCoreFfi.instance.scoreNodesHealthMap(
          'gw:192.168.1.1',
          const <String>['hk_stable', 'hk_flapping', 'hk_spiky', 'untested_id'],
          nowSec: now,
        );

        final stable = homeScores['hk_stable']!;
        final flapping = homeScores['hk_flapping']!;
        final spiky = homeScores['hk_spiky']!;
        final untested = homeScores['untested_id']!;

        expect(untested.isUntested, isTrue);
        expect(untested.score, -1);

        expect(stable.score, greaterThan(flapping.score));
        expect(stable.effectiveMs, lessThan(flapping.effectiveMs));
        expect(stable.score, greaterThan(spiky.score));
        expect(stable.effectiveMs, lessThan(spiky.effectiveMs));

        final cellStable = AxiomCoreFfi.instance
            .scoreNodesHealth('cellular', const <String>['hk_stable'], nowSec: now)
            .single;
        expect(cellStable.score, 0);
        expect(cellStable.effectiveMs, 99999);

        // Export -> clear -> import round-trip
        final exported = AxiomCoreFfi.instance.exportNodeHealthJson();
        expect(exported, contains('"version":1'));

        AxiomCoreFfi.instance.clearNodeHealth();
        expect(
          AxiomCoreFfi.instance
              .scoreNodesHealth('gw:192.168.1.1', const <String>['hk_stable'], nowSec: now)
              .single
              .isUntested,
          isTrue,
        );

        expect(AxiomCoreFfi.instance.importNodeHealthJson('{invalid'), isFalse);
        expect(AxiomCoreFfi.instance.importNodeHealthJson(exported), isTrue);

        final restoredStable = AxiomCoreFfi.instance
            .scoreNodesHealth('gw:192.168.1.1', const <String>['hk_stable'], nowSec: now)
            .single;
        expect(restoredStable.score, stable.score);
        expect(restoredStable.effectiveMs, stable.effectiveMs);

        // Verify PureDartNodeHealthStore fallback mirror produces matching results
        final dartMirror = PureDartNodeHealthStore();
        expect(dartMirror.importJson(exported), isTrue);
        final mirrorStable =
            dartMirror.scoreNode('gw:192.168.1.1', 'hk_stable', now);
        expect(mirrorStable.score, stable.score);
        expect(mirrorStable.effectiveMs, stable.effectiveMs);
      },
    );

    test(
      'SmartFailoverTracker prefers stable node over flapping node and avoids <0.65 availability peers when healthy',
      () async {
        var clockNow = DateTime.fromMillisecondsSinceEpoch(1735800000 * 1000);
        final tracker = SmartFailoverTracker(
          clock: () => clockNow,
          currentNetworkKey: 'gw:192.168.1.1',
        );

        const activeSlow = ProxyNode(
          id: 'active_slow',
          groupId: 'g1',
          name: 'Active-Slow',
          protocol: ProxyProtocol.vless,
          server: 's1.example.com',
          port: 443,
          latencyMs: 190,
        );
        const peerFlapping = ProxyNode(
          id: 'peer_flap',
          groupId: 'g1',
          name: 'Peer-Flapping',
          protocol: ProxyProtocol.vless,
          server: 's2.example.com',
          port: 443,
          latencyMs: 32,
        );
        const peerStable = ProxyNode(
          id: 'peer_stable',
          groupId: 'g1',
          name: 'Peer-Stable',
          protocol: ProxyProtocol.vless,
          server: 's3.example.com',
          port: 443,
          latencyMs: 65,
        );

        final baseSec = clockNow.millisecondsSinceEpoch ~/ 1000;
        for (var i = 0; i < 12; i++) {
          final ts = baseSec - (12 - i) * 60;
          // peer_flap has 50% availability (< 0.65): alternates 30ms and timeout
          AxiomCoreFfi.instance.recordNodeHealthSample(
            'gw:192.168.1.1',
            peerFlapping.id,
            i.isEven ? 30 : -1,
            nowSec: ts,
          );
          // peer_stable has 100% availability at 65ms
          AxiomCoreFfi.instance.recordNodeHealthSample(
            'gw:192.168.1.1',
            peerStable.id,
            65,
            nowSec: ts,
          );
          AxiomCoreFfi.instance.recordNodeHealthSample(
            'gw:192.168.1.1',
            activeSlow.id,
            190,
            nowSec: ts,
          );
        }

        // First healthy tick arms _lastHealthyReprobeAt
        final tick1 = await tracker.evaluateTick(
          currentNode: activeSlow,
          groupNodes: const <ProxyNode>[activeSlow, peerFlapping, peerStable],
          tcpPingNode: (_) async => 30,
          urlTestNode: (n) async => n.id == activeSlow.id ? 190 : 30,
        );
        expect(tick1.switched, isFalse);

        // Advance past healthyReprobeInterval (10 min): even if peerFlapping returns 30ms
        // right now, its historical availability (< 0.65) disqualifies it and peerStable wins!
        clockNow = clockNow.add(const Duration(minutes: 11));
        final tick2 = await tracker.evaluateTick(
          currentNode: activeSlow,
          groupNodes: const <ProxyNode>[activeSlow, peerFlapping, peerStable],
          tcpPingNode: (_) async => 25,
          urlTestNode: (n) async => switch (n.id) {
            'active_slow' => 190,
            'peer_flap' => 30,
            'peer_stable' => 65,
            _ => -1,
          },
        );
        expect(tick2.switched, isTrue);
        expect(tick2.targetNode?.id, peerStable.id);

        // If ONLY peerFlapping exists alongside activeSlow while activeSlow is healthy,
        // SmartFailoverTracker refuses to switch to the < 0.65 availability node!
        final trackerOnlyFlap = SmartFailoverTracker(
          clock: () => clockNow,
          currentNetworkKey: 'gw:192.168.1.1',
        );
        await trackerOnlyFlap.evaluateTick(
          currentNode: activeSlow,
          groupNodes: const <ProxyNode>[activeSlow, peerFlapping],
          tcpPingNode: (_) async => 25,
          urlTestNode: (_) async => 190,
        );
        clockNow = clockNow.add(const Duration(minutes: 11));
        final noSwitchToFlap = await trackerOnlyFlap.evaluateTick(
          currentNode: activeSlow,
          groupNodes: const <ProxyNode>[activeSlow, peerFlapping],
          tcpPingNode: (_) async => 25,
          urlTestNode: (n) async => n.id == activeSlow.id ? 190 : 30,
        );
        expect(noSwitchToFlap.switched, isFalse);
      },
    );
  });
}
