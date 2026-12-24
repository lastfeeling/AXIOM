import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../models/telemetry.dart';

/// Unified REST + WebSocket client for Clash-compatible control planes
/// (supported natively by sing-box `experimental.clash_api` and Mihomo).
class ClashApiClient {
  ClashApiClient({
    required this.port,
    required this.secret,
    this.host = '127.0.0.1',
  });

  final String host;
  final int port;
  final String secret;

  HttpClient? _sharedHttpClient;

  String get _baseHttp => 'http://$host:$port';
  String get _baseWs => 'ws://$host:$port';

  Map<String, String> get _headers => {
        if (secret.isNotEmpty) 'Authorization': 'Bearer $secret',
        'Content-Type': 'application/json',
      };

  /// Reused keep-alive loopback client for REST calls (`127.0.0.1`), avoiding 1,000+ client creations during batch URLTests.
  HttpClient get _httpClient {
    return _sharedHttpClient ??= (HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..idleTimeout = const Duration(seconds: 15)
      ..maxConnectionsPerHost = 32
      ..connectionTimeout = const Duration(seconds: 5));
  }

  /// Dedicated client for long-lived WebSocket streams so closing a stream never kills REST requests.
  HttpClient _newWsClient() {
    return HttpClient()..findProxy = (_) => 'DIRECT';
  }

  void close() {
    _sharedHttpClient?.close(force: true);
    _sharedHttpClient = null;
  }

  /// Checks if the Clash API controller is alive within [timeout].
  Future<bool> ping({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    try {
      final req = await _httpClient
          .getUrl(Uri.parse('$_baseHttp/version'))
          .timeout(timeout);
      _headers.forEach(req.headers.set);
      final res = await req.close().timeout(timeout);
      await res.drain<void>();
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Returns all loaded proxy/outbound names in the active Clash API controller.
  Future<Set<String>> getProxyNames() async {
    try {
      final req = await _httpClient
          .getUrl(Uri.parse('$_baseHttp/proxies'))
          .timeout(const Duration(seconds: 3));
      _headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return const {};
      final body =
          await utf8.decodeStream(res).timeout(const Duration(seconds: 3));
      final decoded = jsonDecode(body);
      if (decoded is! Map || decoded['proxies'] is! Map) return const {};
      return (decoded['proxies'] as Map).keys.map((k) => k.toString()).toSet();
    } catch (_) {
      return const {};
    }
  }

  /// Streams real-time upload/download bytes per second from `WS /traffic`.
  Stream<(int up, int down)> watchTraffic() async* {
    final client = _newWsClient();
    WebSocket? ws;
    try {
      ws = await WebSocket.connect(
        '$_baseWs/traffic?token=${Uri.encodeQueryComponent(secret)}',
        headers: _headers,
        customClient: client,
      );
      await for (final msg in ws) {
        if (msg is! String) continue;
        final map = jsonDecode(msg);
        if (map is Map) {
          final up = (map['up'] as num?)?.toInt() ?? 0;
          final down = (map['down'] as num?)?.toInt() ?? 0;
          yield (up, down);
        }
      }
    } finally {
      await ws?.close();
      client.close(force: true);
    }
  }

  /// Streams live core logs from `WS /logs?level=<level>`.
  Stream<CoreLogEntry> watchLogs({String level = 'info'}) async* {
    final client = _newWsClient();
    WebSocket? ws;
    try {
      ws = await WebSocket.connect(
        '$_baseWs/logs?level=$level&token=${Uri.encodeQueryComponent(secret)}',
        headers: _headers,
        customClient: client,
      );
      await for (final msg in ws) {
        if (msg is! String) continue;
        final map = jsonDecode(msg);
        if (map is Map) {
          yield CoreLogEntry(
            timestamp: DateTime.now(),
            level: map['type']?.toString() ?? level,
            message: map['payload']?.toString() ?? msg,
          );
        }
      }
    } finally {
      await ws?.close();
      client.close(force: true);
    }
  }

  /// Streams live active connections + total transfer counters from `WS /connections`.
  Stream<({List<ActiveConnection> connections, int totalUp, int totalDown})>
      watchConnections({int intervalMs = 2000}) async* {
    final client = _newWsClient();
    WebSocket? ws;
    try {
      ws = await WebSocket.connect(
        '$_baseWs/connections?interval=$intervalMs&token=${Uri.encodeQueryComponent(secret)}',
        headers: _headers,
        customClient: client,
      );
      await for (final msg in ws) {
        if (msg is! String) continue;
        final map = jsonDecode(msg);
        if (map is! Map) continue;
        final rawList = map['connections'];
        final list = <ActiveConnection>[];
        if (rawList is List) {
          for (final item in rawList) {
            if (item is Map) {
              list.add(
                ActiveConnection.fromClashJson(Map<String, dynamic>.from(item)),
              );
            }
          }
        }
        yield (
          connections: list,
          totalUp: (map['uploadTotal'] as num?)?.toInt() ?? 0,
          totalDown: (map['downloadTotal'] as num?)?.toInt() ?? 0,
        );
      }
    } finally {
      await ws?.close();
      client.close(force: true);
    }
  }

  /// Fetches a single snapshot of active connections from `GET /connections`.
  Future<List<ActiveConnection>> fetchConnectionsSnapshot() async {
    final res = await fetchConnectionsSnapshotWithTotals();
    return res.connections;
  }

  /// Fetches active connections along with authoritative kernel session totals
  /// (`uploadTotal` / `downloadTotal`). Returns `null` totals on request failure
  /// so callers can distinguish network/API errors from genuine zero traffic.
  Future<({List<ActiveConnection> connections, int? totalUp, int? totalDown})>
      fetchConnectionsSnapshotWithTotals() async {
    try {
      final req = await _httpClient
          .getUrl(Uri.parse('$_baseHttp/connections'))
          .timeout(const Duration(seconds: 3));
      _headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return (connections: const <ActiveConnection>[], totalUp: null, totalDown: null);
      }
      final body =
          await utf8.decodeStream(res).timeout(const Duration(seconds: 3));
      final map = jsonDecode(body);
      if (map is! Map) {
        return (connections: const <ActiveConnection>[], totalUp: null, totalDown: null);
      }
      final rawList = map['connections'];
      final connections = rawList is List
          ? <ActiveConnection>[
              for (final item in rawList)
                if (item is Map)
                  ActiveConnection.fromClashJson(
                    Map<String, dynamic>.from(item),
                  ),
            ]
          : const <ActiveConnection>[];
      final upRaw = map['uploadTotal'];
      final downRaw = map['downloadTotal'];
      return (
        connections: connections,
        totalUp: upRaw is num ? upRaw.toInt() : null,
        totalDown: downRaw is num ? downRaw.toInt() : null,
      );
    } catch (_) {
      return (connections: const <ActiveConnection>[], totalUp: null, totalDown: null);
    }
  }

  /// Closes a single active connection by ID.
  Future<void> closeConnection(String id) async {
    final req = await _httpClient.deleteUrl(
      Uri.parse('$_baseHttp/connections/${Uri.encodeComponent(id)}'),
    );
    _headers.forEach(req.headers.set);
    final res = await req.close().timeout(const Duration(seconds: 3));
    await res.drain<void>();
  }

  /// Closes all active connections.
  Future<void> closeAllConnections() async {
    final req = await _httpClient.deleteUrl(Uri.parse('$_baseHttp/connections'));
    _headers.forEach(req.headers.set);
    final res = await req.close().timeout(const Duration(seconds: 3));
    await res.drain<void>();
  }

  /// Fetches selector/urltest proxy groups (used in Full Profile Mode and instant node switch).
  Future<List<ProxyGroupStatus>> getProxyGroups() async {
    final req = await _httpClient.getUrl(Uri.parse('$_baseHttp/proxies'));
    _headers.forEach(req.headers.set);
    final res = await req.close().timeout(const Duration(seconds: 4));
    final body =
        await utf8.decodeStream(res).timeout(const Duration(seconds: 4));
    final decoded = jsonDecode(body);
    if (decoded is! Map || decoded['proxies'] is! Map) return const [];
    final proxiesMap = Map<String, dynamic>.from(decoded['proxies'] as Map);

    final groups = <ProxyGroupStatus>[];
    for (final entry in proxiesMap.entries) {
      final item = entry.value;
      if (item is! Map) continue;
      final type = item['type']?.toString() ?? '';
      final allRaw = item['all'];
      if (allRaw is List && allRaw.isNotEmpty) {
        groups.add(
          ProxyGroupStatus(
            name: entry.key,
            type: type,
            now: item['now']?.toString() ?? '',
            all: allRaw.map((e) => e.toString()).toList(),
          ),
        );
      }
    }
    return groups;
  }

  /// Hot-switches a selector group to [targetOutboundName] without restarting the tunnel!
  /// Throws [HttpException] if the active Clash controller rejects the switch (e.g. target tag not loaded).
  Future<void> selectProxy(String groupName, String targetOutboundName) async {
    final req = await _httpClient.putUrl(
      Uri.parse('$_baseHttp/proxies/${Uri.encodeComponent(groupName)}'),
    );
    _headers.forEach(req.headers.set);
    req.write(jsonEncode({'name': targetOutboundName}));
    final res = await req.close().timeout(const Duration(seconds: 4));
    await res.drain<void>();
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'Clash selectProxy($groupName -> $targetOutboundName) failed: HTTP ${res.statusCode}',
      );
    }
  }

  /// Measures real end-to-end HTTP 204 URLTest latency through the proxy outbound.
  /// Returns milliseconds, or `-1` on failure/timeout.
  Future<int> testOutboundDelay({
    required String outboundTag,
    String testUrl = 'https://www.gstatic.com/generate_204',
    int timeoutMs = 5000,
  }) async {
    try {
      final encodedTag = Uri.encodeComponent(outboundTag);
      final encodedUrl = Uri.encodeQueryComponent(testUrl);
      final uri = Uri.parse(
        '$_baseHttp/proxies/$encodedTag/delay?timeout=$timeoutMs&url=$encodedUrl',
      );
      final req = await _httpClient
          .getUrl(uri)
          .timeout(Duration(milliseconds: timeoutMs + 1000));
      _headers.forEach(req.headers.set);
      final res = await req
          .close()
          .timeout(Duration(milliseconds: timeoutMs + 1500));
      final body = await utf8
          .decodeStream(res)
          .timeout(Duration(milliseconds: timeoutMs + 1500));
      if (res.statusCode != 200) return -1;
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['delay'] is num) {
        final d = (decoded['delay'] as num).toInt();
        return d > 0 ? d : -1;
      }
      return -1;
    } catch (_) {
      return -1;
    }
  }
}
