import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../../models/telemetry.dart';
import '../constants/app_version.dart';

/// Decoupled backend delegate interface for [AxiomMcpServer].
///
/// Keeps the loopback Streamable HTTP MCP server 100% unit-testable in isolation
/// and trivial to wire into `AppStateNotifier`.
class AxiomMcpBackend {
  const AxiomMcpBackend({
    required this.getStatus,
    required this.getNodes,
    required this.getGroups,
    required this.getConnections,
    required this.getFailedConnections,
    required this.getLogs,
    required this.getRouting,
    required this.simulateRule,
    required this.selectNode,
    required this.setRoutingPreset,
    required this.updateRouting,
    this.getSelectedNodeId,
  });

  // Read callbacks
  final Map<String, dynamic> Function() getStatus;
  final List<ProxyNode> Function(String? groupId) getNodes;
  final List<SubscriptionGroup> Function() getGroups;
  final List<ActiveConnection> Function() getConnections;
  final List<FailedConnectionRecord> Function() getFailedConnections;
  final List<CoreLogEntry> Function() getLogs;
  final RoutingAndDnsConfig Function() getRouting;
  final Map<String, dynamic> Function(String target, int port, String network)
      simulateRule;

  /// Optional shortcut to read current `selectedNodeId` before `axiom_select_node`.
  /// Falls back to `getStatus()['selectedNodeId']` when omitted.
  final String? Function()? getSelectedNodeId;

  // Controlled write callbacks (guarded by `AxiomMcpServer.allowWrite == true`)
  final Future<void> Function(String nodeId) selectNode;
  final Future<void> Function(RoutingPreset preset) setRoutingPreset;
  final Future<void> Function(RoutingAndDnsConfig nextRouting) updateRouting;
}

/// Automatic credential, token, and subscription URL redactor for MCP outputs.
class AxiomMcpRedactor {
  AxiomMcpRedactor._();

  static const String redactedMarker = '[REDACTED]';

  static final Set<String> _sensitiveMapKeys = <String>{
    'uuid',
    'password',
    'passwd',
    'pwd',
    'secret',
    'clashsecret',
    'token',
    'bearertoken',
    'mcpbearertoken',
    'accesstoken',
    'authkey',
    'privatekey',
    'presharedkey',
    'realitypublickey',
    'realityshortid',
    'obfspassword',
    'wgprivatekey',
    'wgpresharedkey',
    'webdavpassword',
    'rawcontent',
    'echconfig',
  };

  static final Set<String> _urlMapKeys = <String>{
    'url',
    'subscriptionurl',
    'suburl',
    'webdavurl',
  };

  static final RegExp _proxyShareUriRegex = RegExp(
    r'''\b(vless|vmess|trojan|ss|ssr|hysteria2|hysteria|hy2|tuic|wireguard|wg|anytls|socks5|socks)://[^\s"'<>]+''',
    caseSensitive: false,
  );

  static final RegExp _httpUrlRegex = RegExp(
    r'''https?://[^\s"'<>)\]]+''',
    caseSensitive: false,
  );

  static final RegExp _bearerRegex = RegExp(
    r'\bBearer\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );

  static final RegExp _tsKeyRegex = RegExp(
    r'\btskey-[A-Za-z0-9-]+',
    caseSensitive: false,
  );

  static final RegExp _uuidRegex = RegExp(
    r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b',
  );

  static final RegExp _kvSecretRegex = RegExp(
    r'''\b(password|passwd|pwd|secret|token|access_token|auth_key|authkey|api_key|apikey|private_key|preshared_key|reality_public_key|realitypublickey|short_id|realityshortid|obfs_password|obfspassword|wg_private_key|wgprivatekey|wg_preshared_key|wgpresharedkey|uuid)\s*([=:])\s*("[^"]*"|'[^']*'|[^\s,&;"'\])}]+)''',
    caseSensitive: false,
  );

  /// Redacts a subscription or remote endpoint URL down to `scheme://host/***`.
  static String redactUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return redactedMarker;
    }
    final hostText = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    final hasNonDefaultPort = uri.hasPort &&
        !((uri.scheme == 'http' && uri.port == 80) ||
            (uri.scheme == 'https' && uri.port == 443));
    final portSuffix = hasNonDefaultPort ? ':${uri.port}' : '';
    return '${uri.scheme}://$hostText$portSuffix/***';
  }

  /// Redacts URLs, proxy URIs, Bearer tokens, UUIDs, and `secret=` / `password=`
  /// assignments inside free-form log lines and error messages.
  static String redactText(String input) {
    if (input.isEmpty) return input;
    var out = input;
    out = out.replaceAllMapped(
      _proxyShareUriRegex,
      (Match m) => '${m.group(1)}://$redactedMarker',
    );
    out = out.replaceAllMapped(
      _httpUrlRegex,
      (Match m) => redactUrl(m.group(0)!),
    );
    out = out.replaceAll(_bearerRegex, 'Bearer $redactedMarker');
    out = out.replaceAll(_tsKeyRegex, redactedMarker);
    out = out.replaceAllMapped(
      _kvSecretRegex,
      (Match m) => '${m.group(1)}${m.group(2)}$redactedMarker',
    );
    out = out.replaceAll(_uuidRegex, redactedMarker);
    return out;
  }

  /// Serializes [ProxyNode] into safe diagnostic metadata while replacing any
  /// populated credential field with `"[REDACTED]"`.
  static Map<String, dynamic> redactNode(ProxyNode node) {
    return <String, dynamic>{
      'id': node.id,
      'groupId': node.groupId,
      'name': redactText(node.name),
      'protocol': node.protocol.name,
      'server': node.server,
      'port': node.port,
      'tls': node.tls.name,
      'transport': node.transport.name,
      'latencyMs': node.latencyMs,
      if (node.tcpPingMs != null) 'tcpPingMs': node.tcpPingMs,
      if (node.isChained) 'detourNodeId': node.detourNodeId,
      if (node.uuid.isNotEmpty) 'uuid': redactedMarker,
      if (node.password.isNotEmpty) 'password': redactedMarker,
      if (node.realityPublicKey.isNotEmpty)
        'realityPublicKey': redactedMarker,
      if (node.realityShortId.isNotEmpty) 'realityShortId': redactedMarker,
      if (node.obfsPassword.isNotEmpty) 'obfsPassword': redactedMarker,
      if (node.wgPrivateKey.isNotEmpty) 'wgPrivateKey': redactedMarker,
      if (node.wgPreSharedKey.isNotEmpty) 'wgPreSharedKey': redactedMarker,
    };
  }

  /// Serializes [SubscriptionGroup] without exposing `rawContent` or secret URL tokens.
  static Map<String, dynamic> redactGroup(SubscriptionGroup group) {
    final traffic = group.aggregatedTrafficInfo;
    return <String, dynamic>{
      'id': group.id,
      'name': redactText(group.name),
      'profileMode': group.profileMode.name,
      'isRemote': group.isRemote,
      'isAggregated': group.isAggregated,
      'isFullProfile': group.isFullProfile,
      if (group.url != null && group.url!.trim().isNotEmpty)
        'url': redactUrl(group.url!),
      if (group.sources.isNotEmpty)
        'sources': <Map<String, dynamic>>[
          for (final s in group.sources)
            <String, dynamic>{
              'id': s.id,
              'name': redactText(s.name),
              'enabled': s.enabled,
              if (s.url.trim().isNotEmpty) 'url': redactUrl(s.url),
            },
        ],
      if (group.lastUpdatedAt != null)
        'lastUpdatedAt': group.lastUpdatedAt!.toIso8601String(),
      if (traffic != null) 'trafficInfo': traffic.toJson(),
    };
  }

  /// Recursively sanitizes an arbitrary JSON-encodable structure.
  static Object? redactJsonValue(Object? value) {
    if (value == null || value is num || value is bool) {
      return value;
    }
    if (value is String) {
      return redactText(value);
    }
    if (value is List) {
      return <Object?>[
        for (final item in value) redactJsonValue(item),
      ];
    }
    if (value is Map) {
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        final key = entry.key.toString();
        final normKey =
            key.toLowerCase().replaceAll('_', '').replaceAll('-', '');
        final val = entry.value;
        if (_sensitiveMapKeys.contains(normKey)) {
          if (val == null || (val is String && val.isEmpty)) {
            result[key] = val;
          } else {
            result[key] = redactedMarker;
          }
        } else if (_urlMapKeys.contains(normKey) && val is String) {
          result[key] = val.trim().isEmpty ? '' : redactUrl(val);
        } else {
          result[key] = redactJsonValue(val);
        }
      }
      return result;
    }
    return redactText(value.toString());
  }
}

/// One reversible mutation snapshot stored inside [McpUndoRing].
@immutable
class McpUndoSnapshot {
  const McpUndoSnapshot({
    required this.snapshotId,
    required this.timestamp,
    required this.toolName,
    required this.description,
    this.previousSelectedNodeId,
    this.previousRouting,
    this.isRoutingPresetOnly = false,
  });

  final String snapshotId;
  final DateTime timestamp;
  final String toolName;
  final String description;
  final String? previousSelectedNodeId;
  final RoutingAndDnsConfig? previousRouting;
  final bool isRoutingPresetOnly;
}

/// Bounded 5-step in-memory undo ring (zero `.bak` disk files).
class McpUndoRing {
  McpUndoRing({this.capacity = maxCapacity});

  static const int maxCapacity = 5;

  final int capacity;
  final ListQueue<McpUndoSnapshot> _ring = ListQueue<McpUndoSnapshot>();
  int _seq = 0;

  int get length => _ring.length;
  bool get isEmpty => _ring.isEmpty;
  bool get isNotEmpty => _ring.isNotEmpty;

  /// Snapshots ordered from newest to oldest.
  List<McpUndoSnapshot> get snapshots =>
      List<McpUndoSnapshot>.unmodifiable(_ring.toList().reversed);

  McpUndoSnapshot pushNodeSelection({
    required String toolName,
    required String? previousSelectedNodeId,
    required String description,
  }) {
    final snap = McpUndoSnapshot(
      snapshotId: 'snap_${++_seq}',
      timestamp: DateTime.now(),
      toolName: toolName,
      description: description,
      previousSelectedNodeId: previousSelectedNodeId,
    );
    _push(snap);
    return snap;
  }

  McpUndoSnapshot pushRouting({
    required String toolName,
    required RoutingAndDnsConfig previousRouting,
    required String description,
    bool isRoutingPresetOnly = false,
  }) {
    final snap = McpUndoSnapshot(
      snapshotId: 'snap_${++_seq}',
      timestamp: DateTime.now(),
      toolName: toolName,
      description: description,
      previousRouting: previousRouting,
      isRoutingPresetOnly: isRoutingPresetOnly,
    );
    _push(snap);
    return snap;
  }

  void _push(McpUndoSnapshot snapshot) {
    while (_ring.length >= capacity) {
      _ring.removeFirst();
    }
    _ring.addLast(snapshot);
  }

  McpUndoSnapshot? popLatest() {
    if (_ring.isEmpty) return null;
    return _ring.removeLast();
  }

  McpUndoSnapshot? takeById(String snapshotId) {
    if (_ring.isEmpty) return null;
    final items = _ring.toList();
    final idx = items.lastIndexWhere((s) => s.snapshotId == snapshotId);
    if (idx < 0) return null;
    final matched = items.removeAt(idx);
    _ring
      ..clear()
      ..addAll(items);
    return matched;
  }

  void clear() => _ring.clear();
}

/// Audit log record of an AI tool call processed by [AxiomMcpServer].
@immutable
class McpAuditRecord {
  const McpAuditRecord({
    required this.timestamp,
    required this.toolName,
    required this.isWrite,
    required this.ok,
    required this.summary,
  });

  final DateTime timestamp;
  final String toolName;
  final bool isWrite;
  final bool ok;
  final String summary;
}

/// Singleton lifecycle & UI bridge for AXIOM's Local Loopback MCP server.
class AxiomMcpController {
  AxiomMcpController._();

  static final AxiomMcpController instance = AxiomMcpController._();

  AxiomMcpServer? _server;
  VoidCallback? _serverAuditListener;

  final ValueNotifier<bool> _runningNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<List<McpAuditRecord>> _auditNotifier =
      ValueNotifier<List<McpAuditRecord>>(const <McpAuditRecord>[]);

  AxiomMcpServer? get server => _server;
  bool get isRunning => _runningNotifier.value;
  int? get boundPort => _server?.boundPort;

  ValueListenable<bool> get isRunningListenable => _runningNotifier;
  ValueListenable<List<McpAuditRecord>> get auditRecordsListenable =>
      _auditNotifier;
  List<McpAuditRecord> get auditRecords => _auditNotifier.value;

  /// Applies updated MCP settings idempotently, hot-updating `allowWrite` and
  /// `bearerToken` in-place when `port` has not changed.
  Future<void> applyConfig({
    required bool enabled,
    required int port,
    required bool allowWrite,
    required String bearerToken,
    required AxiomMcpBackend backend,
  }) async {
    if (!enabled) {
      await stop();
      return;
    }

    final current = _server;
    if (current != null && current.isRunning && current.port == port) {
      current
        ..backend = backend
        ..allowWrite = allowWrite
        ..bearerToken = bearerToken;
      return;
    }

    await stop();
    final next = AxiomMcpServer(
      backend: backend,
      port: port,
      allowWrite: allowWrite,
      bearerToken: bearerToken,
      initialAuditRecords: _auditNotifier.value,
    );
    void syncAudit() {
      _auditNotifier.value = next.auditRecords;
    }

    next.auditRecordsListenable.addListener(syncAudit);
    _serverAuditListener = () =>
        next.auditRecordsListenable.removeListener(syncAudit);

    try {
      await next.start();
      _server = next;
      _runningNotifier.value = true;
    } catch (_) {
      _serverAuditListener?.call();
      _serverAuditListener = null;
      _runningNotifier.value = false;
      rethrow;
    }
  }

  Future<void> stop() async {
    _serverAuditListener?.call();
    _serverAuditListener = null;
    final active = _server;
    _server = null;
    _runningNotifier.value = false;
    if (active != null) {
      await active.stop();
    }
  }

  void clearAuditRecords() {
    _server?.clearAuditRecords();
    _auditNotifier.value = const <McpAuditRecord>[];
  }
}

/// Zero-dependency Local Loopback Streamable HTTP MCP Server (`127.0.0.1:/mcp`).
///
/// Implements MCP `2025-03-26` with backward compatibility for `2024-11-05`.
class AxiomMcpServer {
  AxiomMcpServer({
    required this.backend,
    this.port = defaultPort,
    this.allowWrite = false,
    this.bearerToken = '',
    List<McpAuditRecord> initialAuditRecords = const <McpAuditRecord>[],
  }) : _auditNotifier = ValueNotifier<List<McpAuditRecord>>(
          List<McpAuditRecord>.unmodifiable(
            initialAuditRecords.take(maxAuditRecords),
          ),
        );

  static const int defaultPort = 31415;
  static const int maxAuditRecords = 30;
  static const int _maxRequestBytes = 1024 * 1024;
  static const String protocolVersion = '2025-03-26';
  static const String legacyProtocolVersion = '2024-11-05';
  static const String writeDisabledMessage =
      'Write mode is disabled in AXIOM Local MCP settings';

  static final RegExp _loopbackOriginRegex = RegExp(
    r'^https?://(127\.0\.0\.1|localhost|\[::1\])(:\d+)?$',
    caseSensitive: false,
  );

  static final RegExp _loopbackHostRegex = RegExp(
    r'^(127\.0\.0\.1|localhost|\[::1\])(:\d+)?$',
    caseSensitive: false,
  );

  AxiomMcpBackend backend;
  final int port;
  bool allowWrite;
  String bearerToken;

  HttpServer? _httpServer;
  final McpUndoRing _undoRing = McpUndoRing();
  final ValueNotifier<List<McpAuditRecord>> _auditNotifier;
  int _ruleSeq = 0;

  bool get isRunning => _httpServer != null;
  int? get boundPort => _httpServer?.port;
  McpUndoRing get undoRing => _undoRing;

  ValueListenable<List<McpAuditRecord>> get auditRecordsListenable =>
      _auditNotifier;
  List<McpAuditRecord> get auditRecords => _auditNotifier.value;

  String get endpointUrl => 'http://127.0.0.1:${boundPort ?? port}/mcp';

  /// Generates 32 lowercase hexadecimal characters (128 bits) via [Random.secure].
  static String generateSecureToken() {
    final rng = Random.secure();
    final sb = StringBuffer();
    for (int i = 0; i < 16; i++) {
      sb.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// Constant-time byte comparison to prevent timing side-channel leaks on Bearer tokens.
  static bool constantTimeEquals(String expected, String provided) {
    final a = utf8.encode(expected);
    final b = utf8.encode(provided);
    int diff = a.length ^ b.length;
    for (int i = 0; i < a.length; i++) {
      final other = i < b.length ? b[i] : 0;
      diff |= a[i] ^ other;
    }
    return diff == 0;
  }

  /// Builds ready-to-copy MCP configuration snippets for major AI desktop clients.
  static String buildClientConfigSnippet({
    required String client,
    required int port,
    required String bearerToken,
  }) {
    final url = 'http://127.0.0.1:$port/mcp';
    final token = bearerToken.trim();
    final normClient = client.trim().toLowerCase();

    if (normClient == 'codex') {
      final escapedUrl = url.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
      final lines = <String>[
        '[mcp_servers.axiom]',
        'url = "$escapedUrl"',
      ];
      if (token.isNotEmpty) {
        final escapedAuth =
            'Bearer $token'.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
        lines.add('http_headers = { Authorization = "$escapedAuth" }');
      }
      return lines.join('\n');
    }

    final headers = token.isNotEmpty
        ? <String, String>{'Authorization': 'Bearer $token'}
        : null;

    final Map<String, Object?> serverConfig = switch (normClient) {
      'antigravity' => <String, Object?>{
          'serverUrl': url,
          'headers': ?headers,
        },
      'claude' => <String, Object?>{
          'type': 'http',
          'url': url,
          'headers': ?headers,
        },
      _ => <String, Object?>{
          'url': url,
          'headers': ?headers,
        },
    };

    final root = <String, Object?>{
      'mcpServers': <String, Object?>{
        'axiom': serverConfig,
      },
    };
    return const JsonEncoder.withIndent('  ').convert(root);
  }

  /// Starts listening strictly on `127.0.0.1` (`InternetAddress.loopbackIPv4`).
  Future<int> start() async {
    if (_httpServer != null) {
      return _httpServer!.port;
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _httpServer = server;
    server.listen(
      (HttpRequest req) {
        unawaited(_handleRequestSafe(req));
      },
      onError: (_) {},
      cancelOnError: false,
    );
    return server.port;
  }

  /// Stops the loopback HTTP server immediately.
  Future<void> stop() async {
    final active = _httpServer;
    _httpServer = null;
    if (active != null) {
      await active.close(force: true);
    }
  }

  void clearAuditRecords() {
    _auditNotifier.value = const <McpAuditRecord>[];
  }

  void _recordAudit({
    required String toolName,
    required bool isWrite,
    required bool ok,
    required String summary,
  }) {
    final entry = McpAuditRecord(
      timestamp: DateTime.now(),
      toolName: toolName,
      isWrite: isWrite,
      ok: ok,
      summary: AxiomMcpRedactor.redactText(summary),
    );
    final updated = <McpAuditRecord>[
      entry,
      ..._auditNotifier.value.take(maxAuditRecords - 1),
    ];
    _auditNotifier.value = List<McpAuditRecord>.unmodifiable(updated);
  }

  Future<void> _handleRequestSafe(HttpRequest request) async {
    try {
      await _handleRequest(request);
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.headers.set('Cache-Control', 'no-store');

    // Defense-in-depth: reject non-loopback peer sockets and DNS-rebinding Host headers.
    final remoteAddr = request.connectionInfo?.remoteAddress;
    if (remoteAddr != null && !remoteAddr.isLoopback) {
      await _writeJsonResponse(
        response,
        statusCode: HttpStatus.forbidden,
        body: <String, Object?>{'error': 'Loopback access only'},
      );
      return;
    }

    final hostHeader = request.headers.value(HttpHeaders.hostHeader)?.trim();
    if (hostHeader != null &&
        hostHeader.isNotEmpty &&
        !_loopbackHostRegex.hasMatch(hostHeader)) {
      await _writeJsonResponse(
        response,
        statusCode: HttpStatus.forbidden,
        body: <String, Object?>{'error': 'Invalid loopback Host header'},
      );
      return;
    }

    // Strict loopback CORS validation (allows local MCP Inspector while blocking web CSRF).
    final origin = request.headers.value('origin')?.trim();
    if (origin != null && origin.isNotEmpty) {
      if (!_loopbackOriginRegex.hasMatch(origin)) {
        await _writeJsonResponse(
          response,
          statusCode: HttpStatus.forbidden,
          body: <String, Object?>{'error': 'Cross-origin request rejected'},
        );
        return;
      }
      response.headers
        ..set('Access-Control-Allow-Origin', origin)
        ..set('Vary', 'Origin')
        ..set('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS')
        ..set(
          'Access-Control-Allow-Headers',
          'Content-Type, Authorization, Accept, Mcp-Session-Id, MCP-Protocol-Version',
        )
        ..set(
          'Access-Control-Expose-Headers',
          'Mcp-Session-Id, MCP-Protocol-Version',
        );
    }

    final path = request.uri.path;
    if (path != '/mcp' && path != '/mcp/') {
      await _writeJsonResponse(
        response,
        statusCode: HttpStatus.notFound,
        body: <String, Object?>{'error': 'Not Found', 'endpoint': '/mcp'},
      );
      return;
    }

    final method = request.method.toUpperCase();
    if (method == 'OPTIONS') {
      response.statusCode = HttpStatus.noContent;
      await response.close();
      return;
    }

    // Enforce Bearer token authentication when configured.
    if (!_isAuthorized(request)) {
      response.headers.set(
        HttpHeaders.wwwAuthenticateHeader,
        'Bearer realm="AXIOM Local MCP"',
      );
      await _writeJsonResponse(
        response,
        statusCode: HttpStatus.unauthorized,
        body: <String, Object?>{
          'jsonrpc': '2.0',
          'error': <String, Object?>{
            'code': -32001,
            'message': 'Unauthorized: valid Bearer token required',
          },
          'id': null,
        },
      );
      return;
    }

    if (method == 'GET') {
      final accept =
          (request.headers.value(HttpHeaders.acceptHeader) ?? '').toLowerCase();
      final sseOnly = accept.contains('text/event-stream') &&
          !accept.contains('application/json') &&
          !accept.contains('text/html') &&
          !accept.contains('*/*');
      if (sseOnly) {
        response.headers.set(HttpHeaders.allowHeader, 'POST, OPTIONS');
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }
      await _writeJsonResponse(
        response,
        statusCode: HttpStatus.ok,
        body: <String, Object?>{
          'server': 'axiom-local-mcp',
          'version': kAxiomVersion,
          'protocolVersion': protocolVersion,
          'status': 'ok',
          'endpoint': '/mcp',
          'allowWrite': allowWrite,
        },
      );
      return;
    }

    if (method == 'DELETE') {
      response.statusCode = HttpStatus.noContent;
      await response.close();
      return;
    }

    if (method != 'POST') {
      response.headers.set(HttpHeaders.allowHeader, 'GET, POST, OPTIONS');
      response.statusCode = HttpStatus.methodNotAllowed;
      await response.close();
      return;
    }

    final rawBytes = await _readBodyBounded(request, _maxRequestBytes);
    if (rawBytes == null) {
      await _writeJsonResponse(
        response,
        statusCode: HttpStatus.requestEntityTooLarge,
        body: _jsonRpcError(null, -32600, 'Request payload exceeds 1 MiB'),
      );
      return;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(rawBytes));
    } catch (_) {
      await _writeJsonResponse(
        response,
        statusCode: HttpStatus.ok,
        body: _jsonRpcError(null, -32700, 'Parse error: invalid JSON'),
      );
      return;
    }

    if (decoded is Map) {
      final msg = Map<String, dynamic>.from(decoded);
      if (_isJsonRpcNotification(msg)) {
        await _dispatchJsonRpcMessage(msg);
        response.statusCode = HttpStatus.accepted;
        await response.close();
        return;
      }
      final rpcResponse = await _dispatchJsonRpcMessage(msg);
      await _writeJsonResponse(
        response,
        statusCode: HttpStatus.ok,
        body: rpcResponse ?? _jsonRpcError(msg['id'], -32603, 'Internal error'),
      );
      return;
    }

    if (decoded is List) {
      if (decoded.isEmpty) {
        await _writeJsonResponse(
          response,
          statusCode: HttpStatus.ok,
          body: _jsonRpcError(null, -32600, 'Invalid Request: empty batch'),
        );
        return;
      }
      final batchResponses = <Map<String, Object?>>[];
      for (final item in decoded) {
        if (item is! Map) {
          batchResponses.add(
            _jsonRpcError(null, -32600, 'Invalid batch item'),
          );
          continue;
        }
        final msg = Map<String, dynamic>.from(item);
        if (_isJsonRpcNotification(msg)) {
          await _dispatchJsonRpcMessage(msg);
        } else {
          final res = await _dispatchJsonRpcMessage(msg);
          if (res != null) batchResponses.add(res);
        }
      }
      if (batchResponses.isEmpty) {
        response.statusCode = HttpStatus.accepted;
        await response.close();
        return;
      }
      await _writeJsonResponse(
        response,
        statusCode: HttpStatus.ok,
        body: batchResponses,
      );
      return;
    }

    await _writeJsonResponse(
      response,
      statusCode: HttpStatus.ok,
      body: _jsonRpcError(null, -32600, 'Invalid JSON-RPC payload'),
    );
  }

  bool _isAuthorized(HttpRequest request) {
    final expected = bearerToken;
    if (expected.isEmpty) return true;
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header == null) return false;
    final trimmed = header.trim();
    if (trimmed.length < 8 ||
        trimmed.substring(0, 7).toLowerCase() != 'bearer ') {
      return false;
    }
    final provided = trimmed.substring(7).trim();
    return constantTimeEquals(expected, provided);
  }

  static Future<List<int>?> _readBodyBounded(
    HttpRequest request,
    int maxBytes,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      if (builder.length + chunk.length > maxBytes) {
        return null;
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static Future<void> _writeJsonResponse(
    HttpResponse response, {
    required int statusCode,
    required Object body,
  }) async {
    final encoded = utf8.encode(jsonEncode(body));
    response
      ..statusCode = statusCode
      ..headers.contentType = ContentType.json
      ..headers.contentLength = encoded.length
      ..add(encoded);
    await response.close();
  }

  static bool _isJsonRpcNotification(Map<String, dynamic> msg) {
    return msg['jsonrpc'] == '2.0' &&
        msg['method'] is String &&
        !msg.containsKey('id');
  }

  static Map<String, Object?> _jsonRpcResult(Object? id, Object? result) =>
      <String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'result': result,
      };

  static Map<String, Object?> _jsonRpcError(
    Object? id,
    int code,
    String message,
  ) =>
      <String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'error': <String, Object?>{
          'code': code,
          'message': message,
        },
      };

  Future<Map<String, Object?>?> _dispatchJsonRpcMessage(
    Map<String, dynamic> msg,
  ) async {
    final id = msg['id'];
    final isNotification = !msg.containsKey('id');
    if (msg['jsonrpc'] != '2.0' || msg['method'] is! String) {
      return isNotification
          ? null
          : _jsonRpcError(id, -32600, 'Invalid JSON-RPC 2.0 request');
    }

    final method = msg['method'] as String;
    final rawParams = msg['params'];
    final params = rawParams is Map
        ? Map<String, dynamic>.from(rawParams)
        : const <String, dynamic>{};

    if (isNotification) {
      return null;
    }

    switch (method) {
      case 'initialize':
        final requestedVersion = params['protocolVersion']?.toString() ?? '';
        final negotiatedVersion = requestedVersion == legacyProtocolVersion
            ? legacyProtocolVersion
            : protocolVersion;
        return _jsonRpcResult(id, <String, Object?>{
          'protocolVersion': negotiatedVersion,
          'capabilities': <String, Object?>{
            'tools': <String, Object?>{
              'listChanged': false,
            },
          },
          'serverInfo': <String, Object?>{
            'name': 'axiom-local-mcp',
            'version': kAxiomVersion,
          },
          'instructions':
              'AXIOM local loopback proxy diagnostics and routing server. Sensitive credentials and subscription URLs are automatically redacted.',
        });

      case 'ping':
        return _jsonRpcResult(id, const <String, Object?>{});

      case 'resources/list':
        return _jsonRpcResult(
          id,
          const <String, Object?>{'resources': <Object?>[]},
        );

      case 'prompts/list':
        return _jsonRpcResult(
          id,
          const <String, Object?>{'prompts': <Object?>[]},
        );

      case 'tools/list':
        return _jsonRpcResult(id, <String, Object?>{
          'tools': _toolDefinitions(),
        });

      case 'tools/call':
        final toolName = params['name']?.toString().trim() ?? '';
        if (toolName.isEmpty) {
          return _jsonRpcError(id, -32602, 'Missing tool name');
        }
        final rawArgs = params['arguments'];
        final args = rawArgs is Map
            ? Map<String, dynamic>.from(rawArgs)
            : const <String, dynamic>{};
        return _executeToolCall(id: id, toolName: toolName, args: args);

      default:
        return _jsonRpcError(id, -32601, 'Method not found: $method');
    }
  }

  static const Set<String> _readToolNames = <String>{
    'axiom_status',
    'axiom_list_groups',
    'axiom_list_nodes',
    'axiom_list_connections',
    'axiom_list_failed_connections',
    'axiom_get_logs',
    'axiom_explain_rule',
  };

  static const Set<String> _writeToolNames = <String>{
    'axiom_select_node',
    'axiom_set_routing_preset',
    'axiom_add_custom_rule',
    'axiom_remove_custom_rule',
    'axiom_revert_last_change',
  };

  Future<Map<String, Object?>> _executeToolCall({
    required Object? id,
    required String toolName,
    required Map<String, dynamic> args,
  }) async {
    final isRead = _readToolNames.contains(toolName);
    final isWrite = _writeToolNames.contains(toolName);
    if (!isRead && !isWrite) {
      return _jsonRpcError(id, -32602, 'Unknown tool: $toolName');
    }

    if (isWrite && !allowWrite) {
      _recordAudit(
        toolName: toolName,
        isWrite: true,
        ok: false,
        summary: writeDisabledMessage,
      );
      return _jsonRpcResult(
        id,
        _buildToolErrorPayload(writeDisabledMessage),
      );
    }

    try {
      final payload = await _runToolImpl(toolName, args);
      final sanitized =
          AxiomMcpRedactor.redactJsonValue(payload) as Map<String, Object?>;
      final isErr = sanitized['ok'] == false;
      _recordAudit(
        toolName: toolName,
        isWrite: isWrite,
        ok: !isErr,
        summary: isErr
            ? (sanitized['error']?.toString() ?? 'Tool error')
            : 'ok',
      );
      return _jsonRpcResult(
        id,
        <String, Object?>{
          'isError': isErr,
          'content': <Map<String, Object?>>[
            <String, Object?>{
              'type': 'text',
              'text': jsonEncode(sanitized),
            },
          ],
          'structuredContent': sanitized,
        },
      );
    } catch (e) {
      final errMsg = AxiomMcpRedactor.redactText(e.toString());
      _recordAudit(
        toolName: toolName,
        isWrite: isWrite,
        ok: false,
        summary: errMsg,
      );
      return _jsonRpcResult(id, _buildToolErrorPayload(errMsg));
    }
  }

  static Map<String, Object?> _buildToolErrorPayload(String errorMessage) {
    final structured = <String, Object?>{
      'ok': false,
      'error': errorMessage,
    };
    return <String, Object?>{
      'isError': true,
      'content': <Map<String, Object?>>[
        <String, Object?>{
          'type': 'text',
          'text': jsonEncode(structured),
        },
      ],
      'structuredContent': structured,
    };
  }

  Future<Map<String, Object?>> _runToolImpl(
    String toolName,
    Map<String, dynamic> args,
  ) async {
    switch (toolName) {
      case 'axiom_status':
        final rawStatus = backend.getStatus();
        final safeStatus =
            AxiomMcpRedactor.redactJsonValue(rawStatus) as Map<String, Object?>;
        return <String, Object?>{
          ...safeStatus,
          'mcp': <String, Object?>{
            'allowWrite': allowWrite,
            'undoDepth': _undoRing.length,
            'protocolVersion': protocolVersion,
          },
        };

      case 'axiom_list_groups':
        final groups = backend.getGroups();
        return <String, Object?>{
          'count': groups.length,
          'groups': <Map<String, dynamic>>[
            for (final g in groups) AxiomMcpRedactor.redactGroup(g),
          ],
        };

      case 'axiom_list_nodes':
        final groupIdRaw = args['groupId']?.toString().trim();
        final groupId =
            (groupIdRaw != null && groupIdRaw.isNotEmpty) ? groupIdRaw : null;
        final query = (args['query']?.toString() ?? '').trim().toLowerCase();
        var nodes = backend.getNodes(groupId);
        if (query.isNotEmpty) {
          nodes = nodes
              .where(
                (n) =>
                    n.name.toLowerCase().contains(query) ||
                    n.protocol.name.toLowerCase().contains(query) ||
                    n.server.toLowerCase().contains(query),
              )
              .toList(growable: false);
        }
        return <String, Object?>{
          'count': nodes.length,
          'nodes': <Map<String, dynamic>>[
            for (final n in nodes) AxiomMcpRedactor.redactNode(n),
          ],
        };

      case 'axiom_list_connections':
        final query = (args['query']?.toString() ?? '').trim().toLowerCase();
        final limit = _parseClampedInt(args['limit'], fallback: 50, max: 200);
        var conns = backend.getConnections();
        if (query.isNotEmpty) {
          conns = conns
              .where(
                (c) =>
                    c.host.toLowerCase().contains(query) ||
                    c.destinationIp.toLowerCase().contains(query) ||
                    c.processOrApp.toLowerCase().contains(query) ||
                    c.rule.toLowerCase().contains(query) ||
                    c.chains.any((ch) => ch.toLowerCase().contains(query)),
              )
              .toList(growable: false);
        }
        final sliced = conns.take(limit).toList(growable: false);
        return <String, Object?>{
          'total': conns.length,
          'count': sliced.length,
          'connections': <Map<String, Object?>>[
            for (final c in sliced)
              <String, Object?>{
                'id': c.id,
                'host': c.host,
                'destinationIp': c.destinationIp,
                'destinationPort': c.destinationPort,
                'network': c.network,
                'processOrApp': c.processOrApp,
                'rule': c.rule,
                'chains': c.chains,
                'uploadBytes': c.uploadBytes,
                'downloadBytes': c.downloadBytes,
                'startTime': c.startTime.toIso8601String(),
              },
          ],
        };

      case 'axiom_list_failed_connections':
        final query = (args['query']?.toString() ?? '').trim().toLowerCase();
        final limit = _parseClampedInt(args['limit'], fallback: 50, max: 200);
        var failed = backend.getFailedConnections();
        if (query.isNotEmpty) {
          failed = failed
              .where(
                (f) =>
                    f.host.toLowerCase().contains(query) ||
                    f.destinationIp.toLowerCase().contains(query) ||
                    f.outbound.toLowerCase().contains(query) ||
                    f.reasonCode.name.toLowerCase().contains(query) ||
                    f.rawDetail.toLowerCase().contains(query),
              )
              .toList(growable: false);
        }
        final sliced = failed.take(limit).toList(growable: false);
        return <String, Object?>{
          'total': failed.length,
          'count': sliced.length,
          'failedConnections': <Map<String, Object?>>[
            for (final f in sliced)
              <String, Object?>{
                'id': f.id,
                'host': f.host,
                'destinationIp': f.destinationIp,
                'destinationPort': f.destinationPort,
                'network': f.network,
                'outbound': f.outbound,
                'reasonCode': f.reasonCode.name,
                'rawDetail': AxiomMcpRedactor.redactText(f.rawDetail),
                'repeatCount': f.repeatCount,
                'timestamp': f.timestamp.toIso8601String(),
              },
          ],
        };

      case 'axiom_get_logs':
        final levelFilter =
            (args['level']?.toString() ?? '').trim().toLowerCase();
        final limit = _parseClampedInt(args['limit'], fallback: 80, max: 300);
        var logs = backend.getLogs();
        if (levelFilter.isNotEmpty) {
          logs = logs.where((entry) {
            final lv = entry.level.toLowerCase();
            if (levelFilter == 'warn' || levelFilter == 'warning') {
              return lv == 'warn' || lv == 'warning';
            }
            return lv == levelFilter;
          }).toList(growable: false);
        }
        final startIdx = logs.length > limit ? logs.length - limit : 0;
        final recent = logs.sublist(startIdx);
        return <String, Object?>{
          'count': recent.length,
          'logs': <Map<String, Object?>>[
            for (final l in recent)
              <String, Object?>{
                'timestamp': l.timestamp.toIso8601String(),
                'level': l.level,
                'message': AxiomMcpRedactor.redactText(l.message),
              },
          ],
        };

      case 'axiom_explain_rule':
        final target = (args['target']?.toString() ?? '').trim();
        if (target.isEmpty) {
          return <String, Object?>{
            'ok': false,
            'error': 'Argument "target" is required',
          };
        }
        final portVal = _parseClampedInt(
          args['port'],
          fallback: 443,
          min: 1,
          max: 65535,
        );
        final netRaw = (args['network']?.toString() ?? 'tcp').trim().toLowerCase();
        final network = netRaw == 'udp' ? 'udp' : 'tcp';
        return backend.simulateRule(target, portVal, network);

      case 'axiom_select_node':
        final nodeIdArg = (args['nodeId']?.toString() ?? '').trim();
        final nodeNameArg = (args['nodeName']?.toString() ?? '').trim();
        if (nodeIdArg.isEmpty && nodeNameArg.isEmpty) {
          return <String, Object?>{
            'ok': false,
            'error': 'Provide either "nodeId" or "nodeName"',
          };
        }
        final allNodes = backend.getNodes(null);
        String? resolvedId;
        String? resolvedName;
        if (nodeIdArg.isNotEmpty) {
          if (nodeIdArg == kAutoFastestNodeId) {
            resolvedId = kAutoFastestNodeId;
            resolvedName = 'auto_fastest';
          } else {
            final exact =
                allNodes.where((n) => n.id == nodeIdArg).firstOrNull;
            if (exact == null) {
              return <String, Object?>{
                'ok': false,
                'error': 'Node ID "$nodeIdArg" not found',
              };
            }
            resolvedId = exact.id;
            resolvedName = exact.name;
          }
        } else {
          final lowName = nodeNameArg.toLowerCase();
          final exact = allNodes
              .where((n) => n.name.toLowerCase() == lowName)
              .firstOrNull;
          if (exact != null) {
            resolvedId = exact.id;
            resolvedName = exact.name;
          } else {
            final partial = allNodes
                .where((n) => n.name.toLowerCase().contains(lowName))
                .toList(growable: false);
            if (partial.isEmpty) {
              return <String, Object?>{
                'ok': false,
                'error': 'No node matching "$nodeNameArg"',
              };
            }
            if (partial.length > 1) {
              return <String, Object?>{
                'ok': false,
                'error':
                    'Ambiguous nodeName "$nodeNameArg" matched ${partial.length} nodes; use nodeId',
              };
            }
            resolvedId = partial.first.id;
            resolvedName = partial.first.name;
          }
        }

        final previousId = backend.getSelectedNodeId?.call() ??
            backend.getStatus()['selectedNodeId']?.toString();
        final snap = _undoRing.pushNodeSelection(
          toolName: 'axiom_select_node',
          previousSelectedNodeId: previousId,
          description: 'Select node $resolvedId',
        );
        await backend.selectNode(resolvedId);
        return <String, Object?>{
          'ok': true,
          'selectedNodeId': resolvedId,
          'selectedNodeName': resolvedName,
          'previousNodeId': previousId,
          'snapshotId': snap.snapshotId,
        };

      case 'axiom_set_routing_preset':
        final rawPreset = (args['preset']?.toString() ?? '').trim();
        final parsedPreset = RoutingPreset.values
            .where((p) => p.name == rawPreset)
            .firstOrNull;
        if (parsedPreset == null) {
          return <String, Object?>{
            'ok': false,
            'error':
                'Invalid preset "$rawPreset". Expected one of: bypassLanAndCn, gfwOnly, globalProxy, directAll',
          };
        }
        final prevRouting = backend.getRouting();
        final snap = _undoRing.pushRouting(
          toolName: 'axiom_set_routing_preset',
          previousRouting: prevRouting,
          description: 'Set preset ${parsedPreset.name}',
          isRoutingPresetOnly: true,
        );
        await backend.setRoutingPreset(parsedPreset);
        return <String, Object?>{
          'ok': true,
          'previousPreset': prevRouting.preset.name,
          'preset': parsedPreset.name,
          'snapshotId': snap.snapshotId,
        };

      case 'axiom_add_custom_rule':
        final rawMatchType = (args['matchType']?.toString() ?? '').trim();
        final parsedMatch = _parseMatchType(rawMatchType);
        if (parsedMatch == null) {
          return <String, Object?>{
            'ok': false,
            'error': 'Invalid matchType "$rawMatchType"',
          };
        }
        final ruleValue = (args['value']?.toString() ?? '').trim();
        if (ruleValue.isEmpty) {
          return <String, Object?>{
            'ok': false,
            'error': 'Rule "value" cannot be empty',
          };
        }
        final rawAction =
            (args['action']?.toString() ?? '').trim().toLowerCase();
        final RuleActionType? parsedAction = switch (rawAction) {
          'proxy' => RuleActionType.proxy,
          'direct' => RuleActionType.direct,
          'reject' || 'block' => RuleActionType.reject,
          _ => null,
        };
        if (parsedAction == null) {
          return <String, Object?>{
            'ok': false,
            'error':
                'Invalid action "$rawAction". Expected proxy, direct, or reject',
          };
        }

        final prevRouting = backend.getRouting();
        final newRule = CustomRouteRule(
          id: 'mcp_rule_${DateTime.now().microsecondsSinceEpoch}_${++_ruleSeq}',
          matchType: parsedMatch,
          value: ruleValue,
          action: parsedAction,
          enabled: true,
        );
        final dedupedExisting = prevRouting.customRules
            .where(
              (r) =>
                  !(r.matchType == parsedMatch &&
                      r.value.toLowerCase() == ruleValue.toLowerCase()),
            )
            .toList(growable: false);
        final nextRouting = prevRouting.copyWith(
          customRules: <CustomRouteRule>[newRule, ...dedupedExisting],
        );
        final snap = _undoRing.pushRouting(
          toolName: 'axiom_add_custom_rule',
          previousRouting: prevRouting,
          description:
              'Add custom rule ${parsedMatch.name}:$ruleValue -> ${parsedAction.name}',
        );
        await backend.updateRouting(nextRouting);
        return <String, Object?>{
          'ok': true,
          'rule': newRule.toJson(),
          'totalCustomRules': nextRouting.customRules.length,
          'snapshotId': snap.snapshotId,
        };

      case 'axiom_remove_custom_rule':
        final ruleIdArg = (args['ruleId']?.toString() ?? '').trim();
        final valueArg = (args['value']?.toString() ?? '').trim();
        if (ruleIdArg.isEmpty && valueArg.isEmpty) {
          return <String, Object?>{
            'ok': false,
            'error': 'Provide either "ruleId" or "value"',
          };
        }
        final prevRouting = backend.getRouting();
        final remaining = <CustomRouteRule>[];
        final removed = <CustomRouteRule>[];
        for (final r in prevRouting.customRules) {
          final hitById = ruleIdArg.isNotEmpty && r.id == ruleIdArg;
          final hitByVal = valueArg.isNotEmpty &&
              r.value.toLowerCase() == valueArg.toLowerCase();
          if (hitById || hitByVal) {
            removed.add(r);
          } else {
            remaining.add(r);
          }
        }
        if (removed.isEmpty) {
          return <String, Object?>{
            'ok': false,
            'error': 'No matching custom rule found',
          };
        }
        final nextRouting = prevRouting.copyWith(customRules: remaining);
        final snap = _undoRing.pushRouting(
          toolName: 'axiom_remove_custom_rule',
          previousRouting: prevRouting,
          description: 'Remove ${removed.length} custom rule(s)',
        );
        await backend.updateRouting(nextRouting);
        return <String, Object?>{
          'ok': true,
          'removedCount': removed.length,
          'totalCustomRules': remaining.length,
          'snapshotId': snap.snapshotId,
        };

      case 'axiom_revert_last_change':
        final snapIdArg = (args['snapshotId']?.toString() ?? '').trim();
        final McpUndoSnapshot? snap = snapIdArg.isNotEmpty
            ? _undoRing.takeById(snapIdArg)
            : _undoRing.popLatest();
        if (snap == null) {
          return <String, Object?>{
            'ok': false,
            'error': snapIdArg.isNotEmpty
                ? 'Snapshot "$snapIdArg" not found in undo ring'
                : 'No recent MCP change to revert',
          };
        }

        if (snap.previousRouting != null) {
          if (snap.isRoutingPresetOnly) {
            await backend.setRoutingPreset(snap.previousRouting!.preset);
          } else {
            await backend.updateRouting(snap.previousRouting!);
          }
        } else if (snap.previousSelectedNodeId != null &&
            snap.previousSelectedNodeId!.isNotEmpty) {
          await backend.selectNode(snap.previousSelectedNodeId!);
        } else {
          return <String, Object?>{
            'ok': false,
            'error': 'Snapshot had no restorable target state',
          };
        }

        return <String, Object?>{
          'ok': true,
          'revertedSnapshotId': snap.snapshotId,
          'revertedTool': snap.toolName,
          'description': snap.description,
          'remainingUndoDepth': _undoRing.length,
        };

      default:
        return <String, Object?>{
          'ok': false,
          'error': 'Unsupported tool "$toolName"',
        };
    }
  }

  static int _parseClampedInt(
    Object? raw, {
    required int fallback,
    int min = 1,
    required int max,
  }) {
    final parsed = switch (raw) {
      int v => v,
      num v => v.toInt(),
      String s => int.tryParse(s.trim()),
      _ => null,
    };
    return (parsed ?? fallback).clamp(min, max);
  }

  static RuleMatchType? _parseMatchType(String raw) {
    for (final m in RuleMatchType.values) {
      if (m.name.toLowerCase() == raw.toLowerCase()) return m;
    }
    return switch (raw.toUpperCase()) {
      'DOMAIN-SUFFIX' || 'HOST-SUFFIX' => RuleMatchType.domainSuffix,
      'DOMAIN-KEYWORD' || 'HOST-KEYWORD' => RuleMatchType.domainKeyword,
      'DOMAIN' || 'DOMAIN-FULL' || 'HOST' => RuleMatchType.domainFull,
      'DOMAIN-REGEX' => RuleMatchType.domainRegex,
      'IP-CIDR' || 'IP-CIDR6' => RuleMatchType.ipCidr,
      'DST-PORT' || 'PORT' => RuleMatchType.port,
      'PACKAGE-NAME' => RuleMatchType.packageName,
      'PROCESS-NAME' => RuleMatchType.processName,
      'GEOSITE' => RuleMatchType.geoSite,
      'GEOIP' => RuleMatchType.geoIp,
      _ => null,
    };
  }

  static List<Map<String, Object?>> _toolDefinitions() {
    const readAnnotations = <String, Object?>{
      'readOnlyHint': true,
      'destructiveHint': false,
      'idempotentHint': true,
      'openWorldHint': false,
    };
    const writeAnnotations = <String, Object?>{
      'readOnlyHint': false,
      'destructiveHint': false,
      'idempotentHint': false,
      'openWorldHint': false,
    };

    return <Map<String, Object?>>[
      <String, Object?>{
        'name': 'axiom_status',
        'description':
            'Returns AXIOM proxy connection state, active node, takeover mode, ports, and live traffic counters.',
        'annotations': readAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{},
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_list_groups',
        'description':
            'Lists subscription and profile groups with redacted remote URLs and traffic summaries.',
        'annotations': readAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{},
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_list_nodes',
        'description':
            'Lists proxy nodes with safe diagnostic metadata and latencies (all credentials redacted).',
        'annotations': readAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'groupId': <String, Object?>{
              'type': 'string',
              'description': 'Optional subscription group ID filter.',
            },
            'query': <String, Object?>{
              'type': 'string',
              'description':
                  'Optional case-insensitive filter on node name, protocol, or server host.',
            },
          },
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_list_connections',
        'description':
            'Lists currently active proxied/direct connections with matched routing rule and outbound chain.',
        'annotations': readAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'query': <String, Object?>{
              'type': 'string',
              'description':
                  'Optional substring filter on host, IP, process, rule, or chain.',
            },
            'limit': <String, Object?>{
              'type': 'integer',
              'minimum': 1,
              'maximum': 200,
              'default': 50,
            },
          },
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_list_failed_connections',
        'description':
            'Lists recent failed or timed-out connection attempts for network troubleshooting.',
        'annotations': readAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'query': <String, Object?>{
              'type': 'string',
              'description':
                  'Optional substring filter on host, IP, outbound, or failure reason.',
            },
            'limit': <String, Object?>{
              'type': 'integer',
              'minimum': 1,
              'maximum': 200,
              'default': 50,
            },
          },
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_get_logs',
        'description':
            'Returns recent proxy core logs with credentials, tokens, UUIDs, and subscription URLs redacted.',
        'annotations': readAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'level': <String, Object?>{
              'type': 'string',
              'enum': <String>['debug', 'info', 'warn', 'error'],
            },
            'limit': <String, Object?>{
              'type': 'integer',
              'minimum': 1,
              'maximum': 300,
              'default': 80,
            },
          },
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_explain_rule',
        'description':
            'Simulates AXIOM DNS and routing evaluation for a domain, IP, URL, package, or process name.',
        'annotations': readAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'target': <String, Object?>{
              'type': 'string',
              'description':
                  'Domain, IP address, URL, Android package, or desktop process name.',
            },
            'port': <String, Object?>{
              'type': 'integer',
              'minimum': 1,
              'maximum': 65535,
              'default': 443,
            },
            'network': <String, Object?>{
              'type': 'string',
              'enum': <String>['tcp', 'udp'],
              'default': 'tcp',
            },
          },
          'required': <String>['target'],
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_select_node',
        'description':
            'Selects an active proxy node by nodeId or nodeName (requires Allow Write enabled; reversible via axiom_revert_last_change).',
        'annotations': writeAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'nodeId': <String, Object?>{
              'type': 'string',
              'description': 'Exact node ID (or "__auto_fastest__").',
            },
            'nodeName': <String, Object?>{
              'type': 'string',
              'description': 'Node display name when nodeId is omitted.',
            },
          },
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_set_routing_preset',
        'description':
            'Switches AXIOM routing preset mode (requires Allow Write enabled; reversible via axiom_revert_last_change).',
        'annotations': writeAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'preset': <String, Object?>{
              'type': 'string',
              'enum': <String>[
                'bypassLanAndCn',
                'gfwOnly',
                'globalProxy',
                'directAll',
              ],
            },
          },
          'required': <String>['preset'],
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_add_custom_rule',
        'description':
            'Adds a high-priority custom routing rule (requires Allow Write enabled; reversible via axiom_revert_last_change).',
        'annotations': writeAnnotations,
        'inputSchema': <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'matchType': <String, Object?>{
              'type': 'string',
              'enum': <String>[
                for (final m in RuleMatchType.values) m.name,
              ],
            },
            'value': <String, Object?>{
              'type': 'string',
              'description':
                  'Domain, keyword, CIDR, port, process name, or package name to match.',
            },
            'action': <String, Object?>{
              'type': 'string',
              'enum': <String>['proxy', 'direct', 'reject'],
            },
          },
          'required': <String>['matchType', 'value', 'action'],
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_remove_custom_rule',
        'description':
            'Removes custom routing rule(s) by ruleId or matched value (requires Allow Write enabled; reversible via axiom_revert_last_change).',
        'annotations': writeAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'ruleId': <String, Object?>{
              'type': 'string',
            },
            'value': <String, Object?>{
              'type': 'string',
            },
          },
          'additionalProperties': false,
        },
      },
      <String, Object?>{
        'name': 'axiom_revert_last_change',
        'description':
            'Reverts the latest MCP write mutation (or a specific snapshotId) from the 5-step in-memory undo ring.',
        'annotations': writeAnnotations,
        'inputSchema': const <String, Object?>{
          'type': 'object',
          'properties': <String, Object?>{
            'snapshotId': <String, Object?>{
              'type': 'string',
              'description':
                  'Optional snapshotId returned by a write tool; defaults to the latest snapshot.',
            },
          },
          'additionalProperties': false,
        },
      },
    ];
  }
}
