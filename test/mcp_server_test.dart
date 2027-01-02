import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/app/theme.dart';
import 'package:mifan/core/mcp/axiom_mcp_server.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/features/settings/mcp_settings_screen.dart';
import 'package:mifan/features/settings/smart_auto_stop_screen.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';
import 'package:mifan/models/telemetry.dart';

class _HttpJsonResult {
  const _HttpJsonResult({
    required this.statusCode,
    required this.rawBody,
    required this.headers,
    this.jsonBody,
  });

  final int statusCode;
  final String rawBody;
  final Map<String, String> headers;
  final Object? jsonBody;
}

class _RealHttpOverrides extends HttpOverrides {}

Future<_HttpJsonResult> _requestMcp({
  required int port,
  required String method,
  String path = '/mcp',
  Object? payload,
  String? bearerToken,
  String? origin,
  String? accept,
}) {
  return HttpOverrides.runWithHttpOverrides<Future<_HttpJsonResult>>(() async {
    final client = HttpClient();
    try {
      final req = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:$port$path'),
      );
      if (bearerToken != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearerToken');
      }
      if (origin != null) {
        req.headers.set('Origin', origin);
      }
      if (accept != null) {
        req.headers.set(HttpHeaders.acceptHeader, accept);
      }
      if (payload != null) {
        req.headers.contentType = ContentType.json;
        final bytes = utf8.encode(jsonEncode(payload));
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close();
      final raw = await utf8.decoder.bind(res).join();
      final headerMap = <String, String>{};
      res.headers.forEach((String name, List<String> values) {
        headerMap[name.toLowerCase()] = values.join(', ');
      });
      final Object? decoded = raw.isNotEmpty ? jsonDecode(raw) : null;
      return _HttpJsonResult(
        statusCode: res.statusCode,
        rawBody: raw,
        headers: headerMap,
        jsonBody: decoded,
      );
    } finally {
      client.close(force: true);
    }
  }, _RealHttpOverrides());
}

Future<_HttpJsonResult> _postMcp({
  required int port,
  required Object payload,
  String? bearerToken,
  String? origin,
}) {
  return _requestMcp(
    port: port,
    method: 'POST',
    payload: payload,
    bearerToken: bearerToken,
    origin: origin,
  );
}

class _TestSettingsNotifier extends AppStateNotifier {
  _TestSettingsNotifier(this._initialSettings);

  final AppSettings _initialSettings;

  @override
  AppUiState build() {
    final base = AppDataSnapshot.initial();
    return AppUiState(
      data: base.copyWith(settings: _initialSettings),
      initialized: true,
    );
  }

  @override
  Future<void> updateSettings(AppSettings settings) async {
    state = state.copyWith(
      data: state.data.copyWith(settings: settings),
    );
  }
}

void main() {
  group('AxiomMcpServer loopback HTTP, security, redaction & undo ring', () {
    const secretUuid = 'a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d';
    const secretPassword = 'super_secret_trojan_pw_9981';
    const secretRealityKey = 'REALITY_PUB_KEY_XYZ_SECRET_88271';
    const secretSubToken = 'sub_secret_token_7718293';
    const secretSubUrl =
        'https://sub.airport-example.com/api/v1/client/subscribe?token=$secretSubToken';

    late String selectedNodeId;
    late RoutingAndDnsConfig routingConfig;
    late AxiomMcpServer server;
    late int boundPort;
    late String validToken;

    setUp(() async {
      selectedNodeId = 'node_hk_01';
      routingConfig = const RoutingAndDnsConfig(
        preset: RoutingPreset.bypassLanAndCn,
        customRules: <CustomRouteRule>[],
      );
      validToken = AxiomMcpServer.generateSecureToken();

      final nodes = <ProxyNode>[
        const ProxyNode(
          id: 'node_hk_01',
          groupId: 'grp_main',
          name: 'Hong Kong 01',
          protocol: ProxyProtocol.vless,
          server: 'hk01.edge.example.com',
          port: 443,
          tls: TlsSecurityType.reality,
          transport: TransportType.tcp,
          uuid: secretUuid,
          password: secretPassword,
          realityPublicKey: secretRealityKey,
          realityShortId: 'abcd1234',
          obfsPassword: 'obfs_secret_value',
          wgPrivateKey: 'wg_priv_secret_value',
          wgPreSharedKey: 'wg_psk_secret_value',
          latencyMs: 38,
        ),
        const ProxyNode(
          id: 'node_jp_01',
          groupId: 'grp_main',
          name: 'Japan 01',
          protocol: ProxyProtocol.trojan,
          server: 'jp01.edge.example.com',
          port: 443,
          tls: TlsSecurityType.tls,
          password: secretPassword,
          latencyMs: 52,
        ),
      ];

      final groups = <SubscriptionGroup>[
        const SubscriptionGroup(
          id: 'grp_main',
          name: 'Core Cluster',
          url: secretSubUrl,
        ),
      ];

      final logs = <CoreLogEntry>[
        CoreLogEntry(
          timestamp: DateTime.utc(2027, 1, 2, 9, 0),
          level: 'info',
          message:
              'Refreshing subscription from $secretSubUrl with uuid=$secretUuid and password=$secretPassword',
        ),
      ];

      final backend = AxiomMcpBackend(
        getStatus: () => <String, dynamic>{
          'connectionState': VpnConnectionState.connected.name,
          'selectedNodeId': selectedNodeId,
          'mixedPort': 10808,
          'clashSecret': 'internal_clash_secret_token',
        },
        getSelectedNodeId: () => selectedNodeId,
        getNodes: (String? groupId) => groupId == null
            ? nodes
            : nodes.where((n) => n.groupId == groupId).toList(),
        getGroups: () => groups,
        getConnections: () => <ActiveConnection>[
          ActiveConnection(
            id: 'conn_1',
            host: 'api.openai.com',
            destinationIp: '104.18.32.47',
            destinationPort: '443',
            network: 'TCP',
            processOrApp: 'Code.exe',
            rule: 'RuleSet(geosite-openai)',
            chains: const <String>['Hong Kong 01'],
            uploadBytes: 2048,
            downloadBytes: 8192,
            startTime: DateTime.utc(2027, 1, 2, 9, 1),
          ),
        ],
        getFailedConnections: () => <FailedConnectionRecord>[
          FailedConnectionRecord(
            id: 'fail_1',
            host: 'blocked.example.org',
            destinationIp: '203.0.113.10',
            destinationPort: '443',
            network: 'TCP',
            outbound: 'Hong Kong 01',
            reasonCode: FailedReasonCode.timeout,
            rawDetail: 'i/o timeout with secret=$secretPassword',
            timestamp: DateTime.utc(2027, 1, 2, 9, 2),
          ),
        ],
        getLogs: () => logs,
        getRouting: () => routingConfig,
        simulateRule: (String target, int port, String network) =>
            <String, dynamic>{
          'ok': true,
          'target': target,
          'port': port,
          'network': network,
          'action': 'proxy',
          'matchedRule': 'geosite-openai',
        },
        selectNode: (String nodeId) async {
          selectedNodeId = nodeId;
        },
        setRoutingPreset: (RoutingPreset preset) async {
          routingConfig = routingConfig.copyWith(preset: preset);
        },
        updateRouting: (RoutingAndDnsConfig nextRouting) async {
          routingConfig = nextRouting;
        },
      );

      server = AxiomMcpServer(
        backend: backend,
        port: 0,
        allowWrite: false,
        bearerToken: validToken,
      );
      boundPort = await server.start();
    });

    tearDown(() async {
      await server.stop();
    });

    test('generateSecureToken produces 32 lowercase hex chars', () {
      expect(validToken.length, 32);
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(validToken), isTrue);
    });

    test('enforces Bearer token auth (401 on missing/wrong token, 200 on valid token)', () async {
      final pingPayload = <String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'ping',
      };

      final missingRes = await _postMcp(port: boundPort, payload: pingPayload);
      expect(missingRes.statusCode, HttpStatus.unauthorized);

      final wrongRes = await _postMcp(
        port: boundPort,
        payload: pingPayload,
        bearerToken: '00000000000000000000000000000000',
      );
      expect(wrongRes.statusCode, HttpStatus.unauthorized);

      final okRes = await _postMcp(
        port: boundPort,
        payload: pingPayload,
        bearerToken: validToken,
      );
      expect(okRes.statusCode, HttpStatus.ok);
      final body = okRes.jsonBody! as Map<String, dynamic>;
      expect(body['jsonrpc'], '2.0');
      expect(body['id'], 1);
      expect(body['result'], isA<Map<String, dynamic>>());
    });

    test('handles loopback CORS OPTIONS, browser GET health, SSE GET 405, and cross-origin 403', () async {
      final preflight = await _requestMcp(
        port: boundPort,
        method: 'OPTIONS',
        origin: 'http://localhost:6274',
      );
      expect(preflight.statusCode, HttpStatus.noContent);
      expect(
        preflight.headers['access-control-allow-origin'],
        'http://localhost:6274',
      );

      final evilOrigin = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        origin: 'https://evil.example.com',
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 99,
          'method': 'ping',
        },
      );
      expect(evilOrigin.statusCode, HttpStatus.forbidden);

      final browserGet = await _requestMcp(
        port: boundPort,
        method: 'GET',
        bearerToken: validToken,
        accept: 'application/json',
      );
      expect(browserGet.statusCode, HttpStatus.ok);
      final health = browserGet.jsonBody! as Map<String, dynamic>;
      expect(health['status'], 'ok');
      expect(health['protocolVersion'], '2025-03-26');

      final sseGet = await _requestMcp(
        port: boundPort,
        method: 'GET',
        bearerToken: validToken,
        accept: 'text/event-stream',
      );
      expect(sseGet.statusCode, HttpStatus.methodNotAllowed);
    });

    test('initialize, notifications/initialized, batch requests, and tools/list expose all 12 tools', () async {
      final initRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 'init-1',
          'method': 'initialize',
          'params': <String, Object?>{
            'protocolVersion': '2025-03-26',
            'capabilities': <String, Object?>{},
            'clientInfo': <String, Object?>{
              'name': 'test-client',
              'version': '1.0',
            },
          },
        },
      );
      expect(initRes.statusCode, HttpStatus.ok);
      final initMap = initRes.jsonBody! as Map<String, dynamic>;
      final initResult = initMap['result'] as Map<String, dynamic>;
      expect(initResult['protocolVersion'], '2025-03-26');

      // Backward compatibility negotiation with 2024-11-05
      final legacyInit = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 'init-legacy',
          'method': 'initialize',
          'params': <String, Object?>{'protocolVersion': '2024-11-05'},
        },
      );
      final legacyResult = (legacyInit.jsonBody! as Map<String, dynamic>)['result']
          as Map<String, dynamic>;
      expect(legacyResult['protocolVersion'], '2024-11-05');

      // Notifications return 202 Accepted
      final notifyRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'method': 'notifications/initialized',
        },
      );
      expect(notifyRes.statusCode, HttpStatus.accepted);

      final listRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 'tools-1',
          'method': 'tools/list',
        },
      );
      expect(listRes.statusCode, HttpStatus.ok);
      final listMap = listRes.jsonBody! as Map<String, dynamic>;
      final tools =
          (listMap['result'] as Map<String, dynamic>)['tools'] as List<dynamic>;
      expect(tools.length, 12);
      final names = tools
          .map((t) => (t as Map<String, dynamic>)['name'].toString())
          .toSet();
      expect(
        names,
        containsAll(<String>[
          'axiom_status',
          'axiom_list_groups',
          'axiom_list_nodes',
          'axiom_list_connections',
          'axiom_list_failed_connections',
          'axiom_get_logs',
          'axiom_explain_rule',
          'axiom_select_node',
          'axiom_set_routing_preset',
          'axiom_add_custom_rule',
          'axiom_remove_custom_rule',
          'axiom_revert_last_change',
        ]),
      );

      // Batch JSON-RPC array request
      final batchRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <Object?>[
          <String, Object?>{'jsonrpc': '2.0', 'id': 'b1', 'method': 'ping'},
          <String, Object?>{
            'jsonrpc': '2.0',
            'method': 'notifications/initialized',
          },
          <String, Object?>{
            'jsonrpc': '2.0',
            'id': 'b2',
            'method': 'tools/call',
            'params': <String, Object?>{
              'name': 'axiom_explain_rule',
              'arguments': <String, Object?>{'target': 'api.openai.com'},
            },
          },
        ],
      );
      expect(batchRes.statusCode, HttpStatus.ok);
      final batchList = batchRes.jsonBody! as List<dynamic>;
      expect(batchList.length, 2);
    });

    test('redacts node credentials, log secrets, status secrets, and subscription URLs completely', () async {
      final nodesRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 10,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_list_nodes',
            'arguments': <String, Object?>{},
          },
        },
      );
      expect(nodesRes.statusCode, HttpStatus.ok);
      expect(nodesRes.rawBody, isNot(contains(secretUuid)));
      expect(nodesRes.rawBody, isNot(contains(secretPassword)));
      expect(nodesRes.rawBody, isNot(contains(secretRealityKey)));
      expect(nodesRes.rawBody, isNot(contains('abcd1234')));
      expect(nodesRes.rawBody, isNot(contains('obfs_secret_value')));
      expect(nodesRes.rawBody, isNot(contains('wg_priv_secret_value')));
      expect(nodesRes.rawBody, isNot(contains('wg_psk_secret_value')));

      final nodesStructured =
          ((nodesRes.jsonBody! as Map<String, dynamic>)['result']
                  as Map<String, dynamic>)['structuredContent']
              as Map<String, dynamic>;
      final firstNode = (nodesStructured['nodes'] as List<dynamic>).first
          as Map<String, dynamic>;
      expect(firstNode['id'], 'node_hk_01');
      expect(firstNode['server'], 'hk01.edge.example.com');
      expect(firstNode['latencyMs'], 38);
      expect(firstNode['uuid'], '[REDACTED]');
      expect(firstNode['password'], '[REDACTED]');
      expect(firstNode['realityPublicKey'], '[REDACTED]');

      final logsRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 11,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_get_logs',
            'arguments': <String, Object?>{'limit': 20},
          },
        },
      );
      expect(logsRes.statusCode, HttpStatus.ok);
      expect(logsRes.rawBody, isNot(contains(secretUuid)));
      expect(logsRes.rawBody, isNot(contains(secretPassword)));
      expect(logsRes.rawBody, isNot(contains(secretSubToken)));
      expect(logsRes.rawBody, isNot(contains('/api/v1/client/subscribe')));
      expect(logsRes.rawBody, contains('https://sub.airport-example.com/***'));
      expect(logsRes.rawBody, contains('[REDACTED]'));

      final groupsRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 12,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_list_groups',
            'arguments': <String, Object?>{},
          },
        },
      );
      expect(groupsRes.rawBody, isNot(contains(secretSubToken)));
      expect(groupsRes.rawBody, contains('https://sub.airport-example.com/***'));

      final statusRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 13,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_status',
            'arguments': <String, Object?>{},
          },
        },
      );
      expect(
        statusRes.rawBody,
        isNot(contains('internal_clash_secret_token')),
      );
    });

    test('blocks write tools when allowWrite is false, executes when true, and reverts cleanly via 5-step McpUndoRing', () async {
      // 1. Rejected while allowWrite == false
      final deniedRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 20,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_add_custom_rule',
            'arguments': <String, Object?>{
              'matchType': 'domainSuffix',
              'value': 'anthropic.com',
              'action': 'proxy',
            },
          },
        },
      );
      expect(deniedRes.statusCode, HttpStatus.ok);
      final deniedResult =
          (deniedRes.jsonBody! as Map<String, dynamic>)['result']
              as Map<String, dynamic>;
      expect(deniedResult['isError'], isTrue);
      expect(
        deniedRes.rawBody,
        contains('Write mode is disabled in AXIOM Local MCP settings'),
      );
      expect(routingConfig.customRules, isEmpty);

      // 2. Enable write mode, add custom rule, and revert
      server.allowWrite = true;
      final addRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 21,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_add_custom_rule',
            'arguments': <String, Object?>{
              'matchType': 'domainSuffix',
              'value': 'anthropic.com',
              'action': 'proxy',
            },
          },
        },
      );
      expect(addRes.statusCode, HttpStatus.ok);
      final addResult = (addRes.jsonBody! as Map<String, dynamic>)['result']
          as Map<String, dynamic>;
      expect(addResult['isError'], isFalse);
      expect(routingConfig.customRules.length, 1);
      expect(routingConfig.customRules.first.value, 'anthropic.com');
      expect(server.undoRing.length, 1);

      final revertRes = await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 22,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_revert_last_change',
            'arguments': <String, Object?>{},
          },
        },
      );
      expect(revertRes.statusCode, HttpStatus.ok);
      final revertResult =
          (revertRes.jsonBody! as Map<String, dynamic>)['result']
              as Map<String, dynamic>;
      expect(revertResult['isError'], isFalse);
      expect(routingConfig.customRules, isEmpty);
      expect(server.undoRing.isEmpty, isTrue);

      // 3. Select node + preset change + multi-step undo & 5-snapshot capacity cap
      await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 23,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_select_node',
            'arguments': <String, Object?>{'nodeName': 'Japan 01'},
          },
        },
      );
      expect(selectedNodeId, 'node_jp_01');

      await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 24,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_set_routing_preset',
            'arguments': <String, Object?>{'preset': 'globalProxy'},
          },
        },
      );
      expect(routingConfig.preset, RoutingPreset.globalProxy);
      expect(server.undoRing.length, 2);

      // Undo preset -> back to bypassLanAndCn
      await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 25,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_revert_last_change',
            'arguments': <String, Object?>{},
          },
        },
      );
      expect(routingConfig.preset, RoutingPreset.bypassLanAndCn);

      // Undo node selection -> back to node_hk_01
      await _postMcp(
        port: boundPort,
        bearerToken: validToken,
        payload: <String, Object?>{
          'jsonrpc': '2.0',
          'id': 26,
          'method': 'tools/call',
          'params': <String, Object?>{
            'name': 'axiom_revert_last_change',
            'arguments': <String, Object?>{},
          },
        },
      );
      expect(selectedNodeId, 'node_hk_01');

      // Push 7 mutations to confirm ring never exceeds 5 entries
      for (int i = 0; i < 7; i++) {
        await _postMcp(
          port: boundPort,
          bearerToken: validToken,
          payload: <String, Object?>{
            'jsonrpc': '2.0',
            'id': 100 + i,
            'method': 'tools/call',
            'params': <String, Object?>{
              'name': 'axiom_add_custom_rule',
              'arguments': <String, Object?>{
                'matchType': 'domainSuffix',
                'value': 'site$i.example.com',
                'action': 'direct',
              },
            },
          },
        );
      }
      expect(server.undoRing.length, McpUndoRing.maxCapacity);
      expect(server.auditRecords.isNotEmpty, isTrue);
    });

    test('buildClientConfigSnippet produces valid JSON and Codex TOML', () {
      for (final client in <String>['antigravity', 'claude', 'cursor']) {
        final snippet = AxiomMcpServer.buildClientConfigSnippet(
          client: client,
          port: 31415,
          bearerToken: validToken,
        );
        final parsed = jsonDecode(snippet) as Map<String, dynamic>;
        expect(parsed['mcpServers'], isA<Map<String, dynamic>>());
      }

      final codexToml = AxiomMcpServer.buildClientConfigSnippet(
        client: 'codex',
        port: 31415,
        bearerToken: validToken,
      );
      expect(codexToml, contains('[mcp_servers.axiom]'));
      expect(codexToml, contains('url = "http://127.0.0.1:31415/mcp"'));
      expect(codexToml, contains('Bearer $validToken'));
    });
  });

  group('SmartAutoStopScreen & McpSettingsScreen widget verification', () {
    testWidgets('SmartAutoStopScreen renders detected LAN quick-add and mutates rules cleanly', (WidgetTester tester) async {
      const initial = AppSettings(
        smartAutoStopEnabled: true,
        smartAutoStopRules: '',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appStateProvider.overrideWith(() => _TestSettingsNotifier(initial)),
          ],
          child: MaterialApp(
            theme: MifanTheme.light(),
            home: SmartAutoStopScreen(
              onQuickDetectNetwork: () async =>
                  const <String>['192.168.50.0/24'],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Smart Auto-Stop'), findsWidgets);
      expect(find.text('192.168.50.0/24'), findsOneWidget);
      expect(find.text('gateway:192.168.50.1'), findsOneWidget);
      expect(find.text('Add Rule'), findsOneWidget);

      await tester.tap(find.text('Add Current Subnet'));
      await tester.pumpAndSettle();

      // Empty action row replaced by the newly added rule row with delete button
      expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    });

    testWidgets('McpSettingsScreen auto-generates token on enable, switches client snippets, and lists audit calls', (WidgetTester tester) async {
      const initial = AppSettings(
        mcpEnabled: false,
        mcpPort: 31415,
        mcpAllowWrite: false,
        mcpBearerToken: '',
      );
      final audit = <McpAuditRecord>[
        McpAuditRecord(
          timestamp: DateTime(2027, 1, 2, 14, 5, 9),
          toolName: 'axiom_status',
          isWrite: false,
          ok: true,
          summary: 'ok',
        ),
      ];

      tester.view.physicalSize = const Size(1024, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appStateProvider.overrideWith(() => _TestSettingsNotifier(initial)),
          ],
          child: MaterialApp(
            theme: MifanTheme.dark(),
            home: McpSettingsScreen(auditRecords: audit),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Local MCP'), findsOneWidget);
      expect(find.text('Enable MCP'), findsOneWidget);
      expect(find.text('127.0.0.1:31415'), findsOneWidget);
      expect(find.text('14:05:09 · axiom_status'), findsOneWidget);

      // Enable MCP -> auto-generates 32-char secure Bearer token
      await tester.tap(find.text('Enable MCP'));
      await tester.pumpAndSettle();

      final element = tester.element(find.byType(McpSettingsScreen));
      final container = ProviderScope.containerOf(element);
      final updatedSettings = container.read(appStateProvider).data.settings;
      expect(updatedSettings.mcpEnabled, isTrue);
      expect(updatedSettings.mcpBearerToken.length, 32);

      // Switch segmented button to Codex TOML snippet
      await tester.tap(find.text('Codex'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('[mcp_servers.axiom]'),
        findsOneWidget,
      );
    });
  });
}
