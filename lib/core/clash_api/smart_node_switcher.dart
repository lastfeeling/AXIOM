import '../../models/proxy_node.dart';
import '../l10n/app_i18n.dart';

/// Result of a single smart-failover patrol tick.
class SmartSwitchDecision {
  const SmartSwitchDecision({
    required this.switched,
    required this.reason,
    this.targetNode,
    this.targetLatencyMs,
    this.currentLatencyMs,
  });

  const SmartSwitchDecision.noop(this.reason, {this.currentLatencyMs})
      : switched = false,
        targetNode = null,
        targetLatencyMs = null;

  final bool switched;
  final String reason;
  final ProxyNode? targetNode;
  final int? targetLatencyMs;
  final int? currentLatencyMs;
}

/// Application-side smart node failover & auto-avoidance controller.
///
/// Design:
/// - Patrols ONLY the currently active node every 20 seconds (near-zero overhead).
/// - On confirmed dead exit (delay <= 0), bypasses dwell/cooldown immediately,
///   marks the failed node with escalating ejection cooldown (60s -> 180s -> 600s),
///   TCP-pings up to 8 healthy peer candidates, URL-verifies the fastest 3, and
///   picks the lowest-latency verified node for seamless hot-switching.
/// - While healthy, performs a low-frequency optimization check every 10 minutes
///   with a 120s minimum dwell and 50ms hysteresis tolerance to prevent IP flapping.
class SmartFailoverTracker {
  SmartFailoverTracker({
    DateTime Function()? clock,
    this.minDwell = const Duration(seconds: 120),
    this.healthyReprobeInterval = const Duration(minutes: 10),
    this.toleranceMs = 50,
    this.candidateBatchSize = 8,
    this.urlVerifyTopK = 3,
  }) : _clock = clock ?? DateTime.now;

  static const Duration patrolInterval = Duration(seconds: 20);
  static const List<Duration> ejectionSchedule = <Duration>[
    Duration(seconds: 60),
    Duration(seconds: 180),
    Duration(seconds: 600),
  ];

  final DateTime Function() _clock;
  final Duration minDwell;
  final Duration healthyReprobeInterval;
  final int toleranceMs;
  final int candidateBatchSize;
  final int urlVerifyTopK;

  DateTime? _lastSwitchAt;
  DateTime? _lastHealthyReprobeAt;
  final Map<String, ({DateTime until, int strikes})> _ejections = {};

  void reset() {
    _lastSwitchAt = null;
    _lastHealthyReprobeAt = null;
    _ejections.clear();
  }

  void markSwitched() {
    final now = _clock();
    _lastSwitchAt = now;
    _lastHealthyReprobeAt = now;
  }

  void markHealthyReprobeCompleted() {
    _lastHealthyReprobeAt = _clock();
  }

  void recordSuccess(String nodeId) {
    _ejections.remove(nodeId);
  }

  Duration recordFailure(String nodeId) {
    final now = _clock();
    final prev = _ejections[nodeId];
    final nextStrikes = (prev?.strikes ?? 0) + 1;
    final idx = (nextStrikes - 1).clamp(0, ejectionSchedule.length - 1);
    final cooldown = ejectionSchedule[idx];
    _ejections[nodeId] = (until: now.add(cooldown), strikes: nextStrikes);
    return cooldown;
  }

  bool isEjected(String nodeId) {
    final rec = _ejections[nodeId];
    if (rec == null) return false;
    if (_clock().isBefore(rec.until)) return true;
    return false;
  }

  int strikesFor(String nodeId) => _ejections[nodeId]?.strikes ?? 0;

  bool isWithinDwell() {
    final last = _lastSwitchAt;
    if (last == null) return false;
    return _clock().difference(last) < minDwell;
  }

  bool shouldRunHealthyReprobe() {
    if (isWithinDwell()) return false;
    final last = _lastHealthyReprobeAt;
    if (last == null) {
      _lastHealthyReprobeAt = _clock();
      return false;
    }
    return _clock().difference(last) >= healthyReprobeInterval;
  }

  bool shouldSwitchForBetterLatency({
    required int currentMs,
    required int candidateMs,
  }) {
    if (candidateMs <= 0) return false;
    if (currentMs <= 0) return true;
    if (isWithinDwell()) return false;
    return candidateMs + toleranceMs < currentMs;
  }

  /// Selects up to [candidateBatchSize] peer nodes, skipping the current node
  /// and active ejected nodes (falling back to all peers if every peer is ejected).
  List<ProxyNode> selectCandidates({
    required List<ProxyNode> groupNodes,
    required String currentNodeId,
  }) {
    final peers = groupNodes.where((n) => n.id != currentNodeId).toList();
    if (peers.isEmpty) return const [];

    final nonEjected = peers.where((n) => !isEjected(n.id)).toList();
    final pool = nonEjected.isNotEmpty ? nonEjected : peers;

    int score(ProxyNode n) {
      final real = n.latencyMs;
      if (real != null && real > 0) return real;
      final tcp = n.tcpPingMs;
      if (tcp != null && tcp > 0) return 10000 + tcp;
      if (real != null && real < 0) return 90000;
      return 50000;
    }

    pool.sort((a, b) => score(a).compareTo(score(b)));
    return pool.take(candidateBatchSize).toList();
  }

  /// Runs a full failover / healthy-optimization decision tick with injected probe functions.
  Future<SmartSwitchDecision> evaluateTick({
    required ProxyNode currentNode,
    required List<ProxyNode> groupNodes,
    required Future<int> Function(ProxyNode node) urlTestNode,
    required Future<int> Function(ProxyNode node) tcpPingNode,
  }) async {
    if (groupNodes.length < 2) {
      return SmartSwitchDecision.noop(
        tr('Single-node group requires no switching'),
      );
    }

    final currentMs = await urlTestNode(currentNode);
    if (currentMs > 0) {
      recordSuccess(currentNode.id);
      if (!shouldRunHealthyReprobe()) {
        return SmartSwitchDecision.noop(
          tr('Active node is healthy'),
          currentLatencyMs: currentMs,
        );
      }
      markHealthyReprobeCompleted();
      final best = await _findBestCandidate(
        currentNodeId: currentNode.id,
        groupNodes: groupNodes,
        urlTestNode: urlTestNode,
        tcpPingNode: tcpPingNode,
      );
      if (best != null &&
          shouldSwitchForBetterLatency(
            currentMs: currentMs,
            candidateMs: best.latencyMs,
          )) {
        markSwitched();
        return SmartSwitchDecision(
          switched: true,
          reason: tr('Found lower-latency node'),
          targetNode: best.node,
          targetLatencyMs: best.latencyMs,
          currentLatencyMs: currentMs,
        );
      }
      return SmartSwitchDecision.noop(
        tr('Keeping current optimal node'),
        currentLatencyMs: currentMs,
      );
    }

    // Confirmed dead exit -> bypass dwell & cooldown immediately!
    recordFailure(currentNode.id);
    final best = await _findBestCandidate(
      currentNodeId: currentNode.id,
      groupNodes: groupNodes,
      urlTestNode: urlTestNode,
      tcpPingNode: tcpPingNode,
    );
    if (best == null) {
      return SmartSwitchDecision.noop(
        tr('No healthy fallback node available in group'),
        currentLatencyMs: -1,
      );
    }
    markSwitched();
    return SmartSwitchDecision(
      switched: true,
      reason: tr('Auto failover on dead active node'),
      targetNode: best.node,
      targetLatencyMs: best.latencyMs,
      currentLatencyMs: -1,
    );
  }

  Future<({ProxyNode node, int latencyMs})?> _findBestCandidate({
    required String currentNodeId,
    required List<ProxyNode> groupNodes,
    required Future<int> Function(ProxyNode node) urlTestNode,
    required Future<int> Function(ProxyNode node) tcpPingNode,
  }) async {
    final candidates = selectCandidates(
      groupNodes: groupNodes,
      currentNodeId: currentNodeId,
    );
    if (candidates.isEmpty) return null;

    // Stage 1: fast concurrent TCP pre-screening across up to 8 candidates
    final tcpScored = await Future.wait(
      candidates.map((n) async {
        final ms = await tcpPingNode(n);
        return (node: n, tcpMs: ms);
      }),
    );

    final reachable = tcpScored.where((e) => e.tcpMs > 0).toList()
      ..sort((a, b) => a.tcpMs.compareTo(b.tcpMs));

    // If TCP pings all fail (e.g. UDP-only QUIC / Hysteria2 / TUIC nodes), still URL-verify top K!
    final toVerify = reachable.isNotEmpty
        ? reachable.take(urlVerifyTopK).map((e) => e.node).toList()
        : candidates.take(urlVerifyTopK).toList();

    // Stage 2: real end-to-end HTTP 204 URL verification via Clash API
    final verified = await Future.wait(
      toVerify.map((n) async {
        final ms = await urlTestNode(n);
        return (node: n, latencyMs: ms);
      }),
    );

    final healthy = verified.where((e) => e.latencyMs > 0).toList()
      ..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));

    for (final item in verified) {
      if (item.latencyMs <= 0) {
        recordFailure(item.node.id);
      } else {
        recordSuccess(item.node.id);
      }
    }

    if (healthy.isEmpty) return null;
    return healthy.first;
  }
}
