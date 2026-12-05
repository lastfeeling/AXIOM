import 'dart:io';

import '../../models/proxy_node.dart';
import '../l10n/app_i18n.dart';
import 'clash_api_client.dart';
import 'exit_ip_prober.dart';

enum ChainHopDiagStatus {
  pending,
  testing,
  passed,
  failed,
}

/// Per-hop diagnostic snapshot for a multi-hop chained proxy.
class ChainHopDiagResult {
  const ChainHopDiagResult({
    required this.hopIndex,
    required this.totalHops,
    required this.nodeId,
    required this.nodeName,
    required this.protocolLabel,
    required this.endpoint,
    required this.roleLabel,
    required this.status,
    this.delayMs,
    this.exitIp,
    this.errorMessage,
  });

  final int hopIndex;
  final int totalHops;
  final String nodeId;
  final String nodeName;
  final String protocolLabel;
  final String endpoint;
  final String roleLabel;
  final ChainHopDiagStatus status;
  final int? delayMs;
  final ExitIpInfo? exitIp;
  final String? errorMessage;

  ChainHopDiagResult copyWith({
    ChainHopDiagStatus? status,
    int? delayMs,
    ExitIpInfo? exitIp,
    String? errorMessage,
  }) {
    return ChainHopDiagResult(
      hopIndex: hopIndex,
      totalHops: totalHops,
      nodeId: nodeId,
      nodeName: nodeName,
      protocolLabel: protocolLabel,
      endpoint: endpoint,
      roleLabel: roleLabel,
      status: status ?? this.status,
      delayMs: delayMs ?? this.delayMs,
      exitIp: exitIp ?? this.exitIp,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// Full result returned after diagnosing every hop of a chained proxy.
class ChainDiagnosisReport {
  const ChainDiagnosisReport({
    required this.hops,
    this.fatalError,
  });

  final List<ChainHopDiagResult> hops;
  final String? fatalError;

  bool get allPassed =>
      fatalError == null &&
      hops.isNotEmpty &&
      hops.every((h) => h.status == ChainHopDiagStatus.passed);

  /// First hop that failed, or `null` if all hops passed.
  ChainHopDiagResult? get firstFailedHop {
    for (final h in hops) {
      if (h.status == ChainHopDiagStatus.failed) return h;
    }
    return null;
  }

  /// True when both the penultimate hop and final landing hop resolved exit IPs
  /// and the landing IP actually differs from the relay IP.
  bool? get exitIpChanged {
    if (hops.length < 2) return null;
    final prevIp = hops[hops.length - 2].exitIp?.ip;
    final lastIp = hops.last.exitIp?.ip;
    if (prevIp == null || lastIp == null || prevIp.isEmpty || lastIp.isEmpty) {
      return null;
    }
    return prevIp != lastIp;
  }
}

/// Allocates loopback ports and runs hop-by-hop connectivity + exit IP checks
/// against an already-started ephemeral sing-box diagnostic core.
class ChainDiagnosticsRunner {
  static String hopRoleLabel(int index, int total) {
    if (total <= 1) return tr('Single Node');
    if (index == total - 1) return tr('Landing Node');
    if (total == 2) return tr('Relay Node');
    return trArgs('Relay {index}', {'index': index + 1});
  }

  static List<ChainHopDiagResult> initialResults(List<ProxyNode> chain) {
    final total = chain.length;
    return [
      for (int i = 0; i < total; i++)
        ChainHopDiagResult(
          hopIndex: i,
          totalHops: total,
          nodeId: chain[i].id,
          nodeName: chain[i].name,
          protocolLabel: chain[i].protocol.displayName,
          endpoint: '${chain[i].server}:${chain[i].port}',
          roleLabel: hopRoleLabel(i, total),
          status: ChainHopDiagStatus.pending,
        ),
    ];
  }

  /// Reserves [count] currently-free loopback TCP ports so the ephemeral diagnostic
  /// core never collides with the user's running proxy (`10808`) or Clash API (`9090`).
  static Future<List<int>> allocateLoopbackPorts(int count) async {
    final sockets = <ServerSocket>[];
    final ports = <int>[];
    try {
      for (int i = 0; i < count; i++) {
        final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        sockets.add(s);
        ports.add(s.port);
      }
    } finally {
      for (final s in sockets) {
        await s.close();
      }
    }
    return ports;
  }

  /// Sequentially probes each hop from relay (`0`) to landing (`N-1`):
  /// 1) Real HTTP 204 URLTest delay via Clash API on `hop.tag`
  /// 2) Real Exit IP & country code via the hop's dedicated local mixed inbound port
  static Future<ChainDiagnosisReport> runHops({
    required List<ProxyNode> chain,
    required List<int> hopMixedPorts,
    required ClashApiClient clashApi,
    required String testUrl,
    required int timeoutMs,
    void Function(List<ChainHopDiagResult> progress)? onProgress,
  }) async {
    final results = initialResults(chain);
    onProgress?.call(List.unmodifiable(results));

    for (int i = 0; i < chain.length; i++) {
      final hop = chain[i];
      results[i] = results[i].copyWith(status: ChainHopDiagStatus.testing);
      onProgress?.call(List.unmodifiable(results));

      final delay = await clashApi.testOutboundDelay(
        outboundTag: hop.tag,
        testUrl: testUrl,
        timeoutMs: timeoutMs,
      );

      if (delay <= 0) {
        results[i] = results[i].copyWith(
          status: ChainHopDiagStatus.failed,
          delayMs: -1,
          errorMessage: i == 0
              ? tr('Relay handshake timed out or unreachable')
              : tr('Failed to reach landing node via upstream relay'),
        );
        onProgress?.call(List.unmodifiable(results));
        continue;
      }

      ExitIpInfo? exitIp;
      if (i < hopMixedPorts.length && hopMixedPorts[i] > 0) {
        exitIp = await ExitIpProber.probeViaProxy(
          proxyPort: hopMixedPorts[i],
          timeout: const Duration(seconds: 5),
        );
      }

      results[i] = results[i].copyWith(
        status: ChainHopDiagStatus.passed,
        delayMs: delay,
        exitIp: exitIp,
      );
      onProgress?.call(List.unmodifiable(results));
    }

    return ChainDiagnosisReport(hops: List.unmodifiable(results));
  }
}
