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

  String get _baseHttp => 'http://$host:$port';
  String get _baseWs => 'ws://$host:$port';

  Map<String, String> get _headers => {
        if (secret.isNotEmpty) 'Authorization': 'Bearer $secret',
        'Content-Type': 'application/json',
      };

  /// Always bypass OS/environment HTTP proxies when talking to local Clash API (`127.0.0.1`).
  HttpClient _newLocalClient({Duration? connectionTimeout}) {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    if (connectionTimeout != null) {
      client.connectionTimeout = connectionTimeout;
    }
    return client;
  }

  /// Checks if the Clash API controller is alive.
  Future<bool> ping() async {
    final client = _newLocalClient(connectionTimeout: const Duration(seconds: 2));
    try {
      final req = await client.getUrl(Uri.parse('$_baseHttp/version'));
      _headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 2));
      await res.drain<void>();
      return res.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Returns all loaded proxy/outbound names in the active Clash API controller.
  Future<Set<String>> getProxyNames() async {
    final client = _newLocalClient(connectionTimeout: const Duration(seconds: 3));
    try {
      final req = await client.getUrl(Uri.parse('$_baseHttp/proxies'));
      _headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return const {};
      final body = await utf8.decodeStream(res);
      final decoded = jsonDecode(body);
      if (decoded is! Map || decoded['proxies'] is! Map) return const {};
      return (decoded['proxies'] as Map).keys.map((k) => k.toString()).toSet();
    } catch (_) {
      return const {};
    } finally {
      client.close(force: true);
    }
  }

  /// Streams real-time upload/download bytes per second from `WS /traffic`.
  Stream<(int up, int down)> watchTraffic() async* {
    final client = _newLocalClient();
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
    final client = _newLocalClient();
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
      watchConnections() async* {
    final client = _newLocalClient();
    WebSocket? ws;
    try {
      ws = await WebSocket.connect(
        '$_baseWs/connections?token=${Uri.encodeQueryComponent(secret)}',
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

  /// Closes a single active connection by ID.
  Future<void> closeConnection(String id) async {
    final client = _newLocalClient();
    try {
      final req = await client.deleteUrl(
        Uri.parse('$_baseHttp/connections/${Uri.encodeComponent(id)}'),
      );
      _headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 3));
      await res.drain<void>();
    } finally {
      client.close(force: true);
    }
  }

  /// Closes all active connections.
  Future<void> closeAllConnections() async {
    final client = _newLocalClient();
    try {
      final req = await client.deleteUrl(Uri.parse('$_baseHttp/connections'));
      _headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 3));
      await res.drain<void>();
    } finally {
      client.close(force: true);
    }
  }

  /// Fetches selector/urltest proxy groups (used in Full Profile Mode and instant node switch).
  Future<List<ProxyGroupStatus>> getProxyGroups() async {
    final client = _newLocalClient();
    try {
      final req = await client.getUrl(Uri.parse('$_baseHttp/proxies'));
      _headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 4));
      final body = await utf8.decodeStream(res);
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
    } finally {
      client.close(force: true);
    }
  }

  /// Hot-switches a selector group to [targetOutboundName] without restarting the tunnel!
  Future<void> selectProxy(String groupName, String targetOutboundName) async {
    final client = _newLocalClient();
    try {
      final req = await client.putUrl(
        Uri.parse('$_baseHttp/proxies/${Uri.encodeComponent(groupName)}'),
      );
      _headers.forEach(req.headers.set);
      req.write(jsonEncode({'name': targetOutboundName}));
      final res = await req.close().timeout(const Duration(seconds: 4));
      await res.drain<void>();
    } finally {
      client.close(force: true);
    }
  }

  /// Measures real end-to-end HTTP 204 URLTest latency through the proxy outbound.
  /// Returns milliseconds, or `-1` on failure/timeout.
  Future<int> testOutboundDelay({
    required String outboundTag,
    String testUrl = 'https://www.gstatic.com/generate_204',
    int timeoutMs = 5000,
  }) async {
    final client = _newLocalClient(
      connectionTimeout: Duration(milliseconds: timeoutMs + 1000),
    );
    try {
      final encodedTag = Uri.encodeComponent(outboundTag);
      final encodedUrl = Uri.encodeQueryComponent(testUrl);
      final uri = Uri.parse(
        '$_baseHttp/proxies/$encodedTag/delay?timeout=$timeoutMs&url=$encodedUrl',
      );
      final req = await client.getUrl(uri);
      _headers.forEach(req.headers.set);
      final res = await req
          .close()
          .timeout(Duration(milliseconds: timeoutMs + 1500));
      final body = await utf8.decodeStream(res);
      if (res.statusCode != 200) return -1;
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['delay'] is num) {
        final d = (decoded['delay'] as num).toInt();
        return d > 0 ? d : -1;
      }
      return -1;
    } catch (_) {
      return -1;
    } finally {
      client.close(force: true);
    }
  }
}
