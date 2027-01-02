import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/app/theme.dart';
import 'package:mifan/core/clash_api/dual_dns_prober.dart';
import 'package:mifan/core/l10n/app_i18n.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/features/connections_logs/connections_logs_screen.dart';
import 'package:mifan/features/routing_dns/routing_diagnostics_sheets.dart';
import 'package:mifan/features/settings/network_diagnostics_screen.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';
import 'package:mifan/models/telemetry.dart';

final RegExp _emojiRegex = RegExp(
  r'[\u{1F1E6}-\u{1F1FF}]{2}|[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}\u{200D}]',
  unicode: true,
);

class _MockDiagnosticsNotifier extends AppStateNotifier {
  final List<CustomRouteRule> recordedQuickRules = <CustomRouteRule>[];
  final List<String> closedConnectionIds = <String>[];

  @override
  AppUiState build() {
    const nodeUs = ProxyNode(
      id: 'us_ai',
      groupId: 'default',
      name: 'US-AI-01',
      protocol: ProxyProtocol.vless,
      server: 'us1.example.com',
      port: 443,
      latencyMs: 112,
    );
    const nodeSg = ProxyNode(
      id: 'sg_media',
      groupId: 'default',
      name: 'SG-Media-02',
      protocol: ProxyProtocol.hysteria2,
      server: 'sg2.example.com',
      port: 443,
      latencyMs: 48,
    );
    final snap = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(id: 'default', name: 'Core Group'),
      ],
      nodes: const [nodeUs, nodeSg],
      settings: const AppSettings(
        selectedGroupId: 'default',
        selectedNodeId: 'us_ai',
      ),
    );
    return AppUiState(
      data: snap,
      initialized: true,
      connectionState: VpnConnectionState.connected,
    );
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<void> upsertQuickCustomRule({
    required RuleMatchType matchType,
    required String value,
    required RuleActionType action,
    String? targetNodeId,
  }) async {
    final created = CustomRouteRule(
      id: 'rule_${recordedQuickRules.length + 1}',
      matchType: matchType,
      value: value,
      action: action,
      targetNodeId:
          action == RuleActionType.specificNode ? targetNodeId : null,
    );
    recordedQuickRules.add(created);
    state = state.copyWith(
      data: state.data.copyWith(
        routing: state.data.routing.copyWith(
          customRules: [created, ...state.data.routing.customRules],
        ),
      ),
    );
  }

  @override
  Future<void> closeConnection(String id) async {
    closedConnectionIds.add(id);
  }
}

void _expectZeroEmojisInTree(WidgetTester tester) {
  for (final widget in tester.allWidgets) {
    if (widget is Text && widget.data != null) {
      expect(
        _emojiRegex.hasMatch(widget.data!),
        isFalse,
        reason: 'Unexpected emoji found in Text: "${widget.data}"',
      );
    } else if (widget is RichText) {
      final plain = widget.text.toPlainText();
      expect(
        _emojiRegex.hasMatch(plain),
        isFalse,
        reason: 'Unexpected emoji found in RichText: "$plain"',
      );
    }
  }
}

/// Builds a synthetic RFC 1035 DNS response containing:
/// - Question: `api.chatgpt.com` (offset 12; `chatgpt.com` suffix starts at offset 16)
/// - Answer 1: CNAME (`0xC0, 0x0C`) -> `edge` + pointer `0xC0, 0x10` (`edge.chatgpt.com`), TTL 300
/// - Answer 2: A (`0xC0` pointer to Answer 1 RDATA) -> `104.18.32.47`, TTL 180
/// - Answer 3: A (`0xC0, 0x0C`) -> `172.64.155.209`, TTL 90
Uint8List _buildCompressedDnsResponsePacket({int id = 0x4A2B}) {
  final b = BytesBuilder(copy: false);
  final header = ByteData(12)
    ..setUint16(0, id, Endian.big)
    ..setUint16(2, 0x8180, Endian.big) // QR=1, RD=1, RA=1, RCODE=0
    ..setUint16(4, 1, Endian.big) // QDCOUNT = 1
    ..setUint16(6, 3, Endian.big) // ANCOUNT = 3
    ..setUint16(8, 0, Endian.big)
    ..setUint16(10, 0, Endian.big);
  b.add(header.buffer.asUint8List());

  // Offset 12: \x03api\x07chatgpt\x03com\x00 (17 bytes -> ends at 29)
  // Note: \x07chatgpt\x03com\x00 starts at offset 16 (0x10)
  b.add(const [
    3, 0x61, 0x70, 0x69, // "api"
    7, 0x63, 0x68, 0x61, 0x74, 0x67, 0x70, 0x74, // "chatgpt"
    3, 0x63, 0x6F, 0x6D, // "com"
    0,
  ]);
  // QTYPE=A (1), QCLASS=IN (1) -> 4 bytes (offset 29..33)
  b.add(const [0x00, 0x01, 0x00, 0x01]);

  // Answer 1 at offset 33: NAME = 0xC0 0x0C (api.chatgpt.com)
  // TYPE = CNAME (5), CLASS = IN (1), TTL = 300, RDLENGTH = 7
  // RDATA (at offset 45 = 0x2D): \x04edge\xC0\x10 -> "edge.chatgpt.com"
  final ans1Meta = ByteData(10)
    ..setUint16(0, DualDnsProber.qtypeCname, Endian.big)
    ..setUint16(2, DualDnsProber.qclassIn, Endian.big)
    ..setUint32(4, 300, Endian.big)
    ..setUint16(8, 7, Endian.big);
  b
    ..add(const [0xC0, 0x0C])
    ..add(ans1Meta.buffer.asUint8List())
    ..add(const [4, 0x65, 0x64, 0x67, 0x65, 0xC0, 0x10]);

  // Answer 2: NAME = 0xC0 0x2D (points to "edge.chatgpt.com")
  // TYPE = A (1), CLASS = IN (1), TTL = 180, RDLENGTH = 4 -> 104.18.32.47
  final ans2Meta = ByteData(10)
    ..setUint16(0, DualDnsProber.qtypeA, Endian.big)
    ..setUint16(2, DualDnsProber.qclassIn, Endian.big)
    ..setUint32(4, 180, Endian.big)
    ..setUint16(8, 4, Endian.big);
  b
    ..add(const [0xC0, 0x2D])
    ..add(ans2Meta.buffer.asUint8List())
    ..add(const [104, 18, 32, 47]);

  // Answer 3: NAME = 0xC0 0x2D
  // TYPE = A (1), CLASS = IN (1), TTL = 90, RDLENGTH = 4 -> 172.64.155.209
  final ans3Meta = ByteData(10)
    ..setUint16(0, DualDnsProber.qtypeA, Endian.big)
    ..setUint16(2, DualDnsProber.qclassIn, Endian.big)
    ..setUint32(4, 90, Endian.big)
    ..setUint16(8, 4, Endian.big);
  b
    ..add(const [0xC0, 0x2D])
    ..add(ans3Meta.buffer.asUint8List())
    ..add(const [172, 64, 155, 209]);

  return b.takeBytes();
}

void main() {
  setUp(() {
    AppI18n.setLanguage(AppLanguage.en);
  });

  group('DualDnsProber RFC 1035 wire codec & verdict logic', () {
    test('normalizes URLs, ports, paths, and trailing dots into clean domains', () {
      expect(
        DualDnsProber.normalizeDomain('https://ChatGPT.com/foo/bar?q=1#top'),
        'chatgpt.com',
      );
      expect(
        DualDnsProber.normalizeDomain('  http://api.openai.com:8443/v1/chat  '),
        'api.openai.com',
      );
      expect(
        DualDnsProber.normalizeDomain('cloudflare-dns.com.'),
        'cloudflare-dns.com',
      );
    });

    test('encodes minimal RFC 1035 A and AAAA query wire packets accurately', () {
      final pktA = DualDnsProber.encodeDnsQuery(
        'https://chatgpt.com/foo',
        qtype: DualDnsProber.qtypeA,
        id: 0x1234,
      );
      final bd = ByteData.sublistView(pktA);
      expect(bd.getUint16(0, Endian.big), 0x1234);
      expect(bd.getUint16(2, Endian.big), 0x0100); // RD=1
      expect(bd.getUint16(4, Endian.big), 1); // QDCOUNT=1
      expect(bd.getUint16(6, Endian.big), 0);
      // QNAME: \x07chatgpt\x03com\x00 = 13 bytes -> tail at offset 25
      expect(pktA.length, 12 + 13 + 4);
      expect(pktA[12], 7);
      expect(pktA[20], 3);
      expect(pktA[24], 0);
      expect(bd.getUint16(25, Endian.big), DualDnsProber.qtypeA);
      expect(bd.getUint16(27, Endian.big), DualDnsProber.qclassIn);

      final pktAaaa = DualDnsProber.encodeDnsQuery(
        'chatgpt.com',
        qtype: DualDnsProber.qtypeAaaa,
      );
      final bd6 = ByteData.sublistView(pktAaaa);
      expect(bd6.getUint16(0, Endian.big), 0);
      expect(bd6.getUint16(25, Endian.big), DualDnsProber.qtypeAaaa);
    });

    test('parses compressed RFC 1035 response with CNAME + 0xC0 pointers + A/AAAA records', () {
      final wire = _buildCompressedDnsResponsePacket(id: 0x4A2B);
      final parsed = DualDnsProber.parseDnsResponse(wire, expectedId: 0x4A2B);

      expect(parsed, isNotNull);
      expect(parsed!.id, 0x4A2B);
      expect(parsed.rcode, 0);
      expect(parsed.cnames, ['edge.chatgpt.com']);
      expect(parsed.ipv4Addresses, ['104.18.32.47', '172.64.155.209']);
      expect(parsed.minTtl, 90);
      expect(
        DualDnsProber.parseDnsResponse(wire, expectedId: 0x9999),
        isNull,
      );
    });

    test('rejects cyclic 0xC0 name-compression pointers safely without hanging', () {
      // Header with QDCOUNT=1, question name at offset 12 is 0xC0 0x0C (points to itself)
      final cyclic = Uint8List.fromList([
        0x00, 0x01, 0x81, 0x80,
        0x00, 0x01, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00,
        0xC0, 0x0C, 0x00, 0x01, 0x00, 0x01,
      ]);
      expect(DualDnsProber.parseDnsResponse(cyclic), isNull);
    });

    test('detects poisonedOrFakeIp, geoSplit, consistent, and directOnly verdicts', () {
      // 1. Fake-IP 198.18.0.15 vs public IP 104.18.32.47
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('198.18.0.15'), isTrue);
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('198.19.255.1'), isTrue);
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('0.0.0.0'), isTrue);
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('127.0.0.1'), isTrue);
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('240.0.0.1'), isTrue);
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('::'), isTrue);
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('::1'), isTrue);
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('fc00::1234'), isTrue);
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('243.185.187.39'), isTrue);
      expect(DualDnsProber.isSuspectedPoisonOrFakeIp('104.18.32.47'), isFalse);

      const proxyClean = DnsPathProbeResult(
        serverLabel: 'Cloudflare DoH (Proxy)',
        ips: ['104.18.32.47'],
        elapsedMs: 85,
      );

      expect(
        DualDnsProber.classifyVerdict(
          direct: const DnsPathProbeResult(
            serverLabel: '223.5.5.5 (DoH)',
            ips: ['198.18.0.15'],
            elapsedMs: 12,
          ),
          proxy: proxyClean,
        ),
        DnsCompareVerdict.poisonedOrFakeIp,
      );

      expect(
        DualDnsProber.classifyVerdict(
          direct: const DnsPathProbeResult(
            serverLabel: '223.5.5.5 (DoH)',
            ips: ['0.0.0.0'],
            elapsedMs: 10,
          ),
          proxy: proxyClean,
        ),
        DnsCompareVerdict.poisonedOrFakeIp,
      );

      // Direct timeout/reset while Proxy resolved public IP -> poisonedOrFakeIp
      expect(
        DualDnsProber.classifyVerdict(
          direct: const DnsPathProbeResult(
            serverLabel: '223.5.5.5 (DoH)',
            error: 'Timeout',
          ),
          proxy: proxyClean,
        ),
        DnsCompareVerdict.poisonedOrFakeIp,
      );

      // 2. Geo Split: distinct valid public CDN IPs
      expect(
        DualDnsProber.classifyVerdict(
          direct: const DnsPathProbeResult(
            serverLabel: '223.5.5.5 (DoH)',
            ips: ['151.101.1.69'],
            elapsedMs: 28,
          ),
          proxy: proxyClean,
        ),
        DnsCompareVerdict.geoSplit,
      );

      // 3. Consistent: overlapping valid public IPs
      expect(
        DualDnsProber.classifyVerdict(
          direct: const DnsPathProbeResult(
            serverLabel: '223.5.5.5 (DoH)',
            ips: ['172.64.155.209', '104.18.32.47'],
            elapsedMs: 24,
          ),
          proxy: proxyClean,
        ),
        DnsCompareVerdict.consistent,
      );

      // 4. Direct Only when tunnel is disconnected
      expect(
        DualDnsProber.classifyVerdict(
          direct: const DnsPathProbeResult(
            serverLabel: '223.5.5.5 (DoH)',
            ips: ['140.205.94.189'],
            elapsedMs: 19,
          ),
          proxy: const DnsPathProbeResult(
            serverLabel: 'Cloudflare DoH (Proxy)',
            skippedNotConnected: true,
          ),
        ),
        DnsCompareVerdict.directOnly,
      );
    });
  });

  group('NetworkDiagnosticsScreen & ConnectionDetailSheet widget tests', () {
    testWidgets(
      'NetworkDiagnosticsScreen switches across DNS Compare, NAT Check, and Rule Tester with zero overflow or emojis',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final theme = MifanTheme.fromSettings(
          const AppSettings(),
          brightness: Brightness.dark,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appStateProvider.overrideWith(_MockDiagnosticsNotifier.new),
            ],
            child: MaterialApp(
              theme: theme,
              home: const NetworkDiagnosticsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Diagnostics'), findsOneWidget);
        expect(find.text('DNS Compare'), findsOneWidget);
        expect(find.text('NAT Check'), findsOneWidget);
        expect(find.text('Rule Tester'), findsOneWidget);

        // DNS Compare default view: clean empty input (no marketing domain pre-filled), no close 'X' button
        expect(find.text('Query'), findsOneWidget);
        expect(find.text('Direct DNS'), findsOneWidget);
        expect(find.text('Proxy DNS'), findsOneWidget);
        expect(find.byIcon(Icons.close_rounded), findsNothing);
        _expectZeroEmojisInTree(tester);

        // Switch to NAT Check segment
        await tester.tap(find.text('NAT Check'));
        await tester.pumpAndSettle();
        expect(find.text('NAT Type'), findsOneWidget);
        expect(find.text('Start Test'), findsOneWidget);
        expect(find.byIcon(Icons.close_rounded), findsNothing);
        _expectZeroEmojisInTree(tester);

        // Switch to Rule Tester segment and simulate domain match
        await tester.tap(find.text('Rule Tester'));
        await tester.pumpAndSettle();
        final ruleFields = find.byType(TextField);
        expect(ruleFields, findsWidgets);
        await tester.enterText(ruleFields.first, 'https://chatgpt.com/gpts');
        await tester.pumpAndSettle();
        expect(find.text('Matched Rule'), findsOneWidget);
        expect(find.text('Outbound'), findsOneWidget);
        _expectZeroEmojisInTree(tester);
      },
    );

    testWidgets(
      'ConnectionDetailSheet renders telemetry card and pins Target Node custom rule via secondary picker',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late _MockDiagnosticsNotifier notifierRef;
        final activeConn = ActiveConnection(
          id: 'conn_42',
          host: 'api.openai.com',
          destinationIp: '104.18.32.47',
          destinationPort: '443',
          network: 'TCP',
          processOrApp: r'C:\Program Files\Cursor\Cursor.exe',
          rule: 'RuleSet(openai)',
          chains: const ['US-AI-01', 'Proxy'],
          uploadBytes: 128 * 1024,
          downloadBytes: 2 * 1024 * 1024,
          startTime: DateTime.now().subtract(const Duration(minutes: 3, seconds: 12)),
        );

        final theme = MifanTheme.fromSettings(
          const AppSettings(),
          brightness: Brightness.light,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appStateProvider.overrideWith(() {
                notifierRef = _MockDiagnosticsNotifier();
                return notifierRef;
              }),
            ],
            child: MaterialApp(
              theme: theme,
              home: Consumer(
                builder: (context, ref, _) {
                  final ui = ref.watch(uiCoreStateProvider);
                  final notifier = ref.read(appStateProvider.notifier);
                  return Scaffold(
                    body: Center(
                      child: FilledButton(
                        onPressed: () => showConnectionDetailModal(
                          context,
                          activeConn: activeConn,
                          ui: ui,
                          notifier: notifier,
                        ),
                        child: const Text('Open Connection Sheet'),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Connection Sheet'));
        await tester.pumpAndSettle();

        // Telemetry card assertions
        expect(find.text('api.openai.com:443'), findsOneWidget);
        expect(find.text('104.18.32.47:443'), findsOneWidget);
        expect(find.text('RuleSet(openai)'), findsOneWidget);
        expect(find.text('Proxy → US-AI-01'), findsOneWidget);
        expect(find.text('Quick Rule'), findsOneWidget);

        // Target selector segments
        expect(find.text('Domain Suffix'), findsOneWidget);
        expect(find.text('Full Domain'), findsOneWidget);
        expect(find.text('Destination IP'), findsWidgets);

        // Select Full Domain, then tap Target Node -> pick SG-Media-02
        await tester.tap(find.text('Full Domain'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Target Node'));
        await tester.pumpAndSettle();
        expect(find.text('SG-Media-02'), findsOneWidget);
        _expectZeroEmojisInTree(tester);

        await tester.tap(find.text('SG-Media-02'));
        await tester.pumpAndSettle();

        expect(notifierRef.recordedQuickRules.length, 1);
        final rule = notifierRef.recordedQuickRules.single;
        expect(rule.matchType, RuleMatchType.domainFull);
        expect(rule.value, 'api.openai.com');
        expect(rule.action, RuleActionType.specificNode);
        expect(rule.targetNodeId, 'sg_media');
        expect(notifierRef.closedConnectionIds, ['conn_42']);
      },
    );

    testWidgets(
      'FailedConnectionRecord detail sheet and showDnsCompareModal render cleanly without overflow or emojis',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late _MockDiagnosticsNotifier notifierRef;
        final failedConn = FailedConnectionRecord(
          id: 'fail_1',
          host: 'claude.ai',
          destinationIp: '160.79.104.10',
          destinationPort: '443',
          network: 'TCP',
          outbound: 'DIRECT',
          reasonCode: FailedReasonCode.reset,
          rawDetail: 'dial tcp 160.79.104.10:443: connection reset by peer',
          timestamp: DateTime(2026, 12, 30, 14, 5, 9),
          repeatCount: 3,
        );

        final theme = MifanTheme.fromSettings(
          const AppSettings(),
          brightness: Brightness.dark,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appStateProvider.overrideWith(() {
                notifierRef = _MockDiagnosticsNotifier();
                return notifierRef;
              }),
            ],
            child: MaterialApp(
              theme: theme,
              home: Consumer(
                builder: (context, ref, _) {
                  final ui = ref.watch(uiCoreStateProvider);
                  final notifier = ref.read(appStateProvider.notifier);
                  return Scaffold(
                    body: Column(
                      children: [
                        FilledButton(
                          onPressed: () => showConnectionDetailModal(
                            context,
                            failedConn: failedConn,
                            ui: ui,
                            notifier: notifier,
                          ),
                          child: const Text('Open Failed Sheet'),
                        ),
                        FilledButton(
                          onPressed: () => showDnsCompareModal(context),
                          child: const Text('Open DNS Modal'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Failed Sheet'));
        await tester.pumpAndSettle();

        expect(find.text('claude.ai:443'), findsOneWidget);
        expect(find.text('Failed Dial'), findsOneWidget);
        expect(find.text('14:05:09 ×3'), findsOneWidget);
        expect(
          find.text('dial tcp 160.79.104.10:443: connection reset by peer'),
          findsOneWidget,
        );
        _expectZeroEmojisInTree(tester);

        await tester.tap(find.text('Route via Proxy'));
        await tester.pumpAndSettle();
        expect(notifierRef.recordedQuickRules.single.action, RuleActionType.proxy);
        expect(notifierRef.recordedQuickRules.single.value, 'claude.ai');

        await tester.tap(find.text('Open DNS Modal'));
        await tester.pumpAndSettle();
        expect(find.text('DNS Compare'), findsOneWidget);
        _expectZeroEmojisInTree(tester);
      },
    );

    test('zero Unicode emojis exist in all owned source files', () {
      const files = <String>[
        'lib/core/clash_api/dual_dns_prober.dart',
        'lib/features/connections_logs/connections_logs_screen.dart',
        'lib/features/routing_dns/routing_diagnostics_sheets.dart',
        'lib/features/settings/network_diagnostics_screen.dart',
        'test/diagnostics_and_connection_sheet_test.dart',
      ];
      for (final path in files) {
        final content = File(path).readAsStringSync();
        expect(
          _emojiRegex.hasMatch(content),
          isFalse,
          reason: 'Emoji detected in $path',
        );
      }
    });
  });
}
