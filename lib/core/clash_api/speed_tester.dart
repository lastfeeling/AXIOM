import 'dart:async';
import 'dart:io';

import '../../models/proxy_node.dart';
import 'clash_api_client.dart';

/// Concurrent TCP handshake ping and real HTTP 204 URLTest scheduler.
class SpeedTester {
  /// Fast direct TCP connect latency test (works even when VPN core is stopped).
  static Future<int> tcpPing(
    ProxyNode node, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final sw = Stopwatch()..start();
    Socket? socket;
    try {
      socket = await Socket.connect(
        node.server,
        node.port,
        timeout: timeout,
      );
      sw.stop();
      return sw.elapsedMilliseconds.clamp(1, 9999);
    } catch (_) {
      return -1;
    } finally {
      socket?.destroy();
    }
  }

  /// Runs concurrent TCP pings with bounded parallelism and emits per-node callbacks.
  static Future<Map<String, int>> batchTcpPing(
    List<ProxyNode> nodes, {
    int concurrency = 16,
    Duration timeout = const Duration(seconds: 4),
    void Function(String nodeId, int ms)? onResult,
  }) async {
    final results = <String, int>{};
    int nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (nextIndex >= nodes.length) return;
        final node = nodes[nextIndex++];
        final ms = await tcpPing(node, timeout: timeout);
        results[node.id] = ms;
        onResult?.call(node.id, ms);
      }
    }

    final workerCount = nodes.length < concurrency ? nodes.length : concurrency;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    return results;
  }

  /// Runs real end-to-end HTTP 204 URLTests through an active Clash API endpoint.
  static Future<Map<String, int>> batchUrlTest({
    required ClashApiClient clashApi,
    required List<ProxyNode> nodes,
    String testUrl = 'https://www.gstatic.com/generate_204',
    int timeoutMs = 5000,
    int concurrency = 10,
    String Function(ProxyNode node)? outboundTagResolver,
    void Function(String nodeId, int ms)? onResult,
  }) async {
    final results = <String, int>{};
    int nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (nextIndex >= nodes.length) return;
        final node = nodes[nextIndex++];
        final outboundTag = outboundTagResolver != null
            ? outboundTagResolver(node)
            : node.tag;
        final ms = await clashApi.testOutboundDelay(
          outboundTag: outboundTag,
          testUrl: testUrl,
          timeoutMs: timeoutMs,
        );
        results[node.id] = ms;
        onResult?.call(node.id, ms);
      }
    }

    final workerCount = nodes.length < concurrency ? nodes.length : concurrency;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    return results;
  }
}
