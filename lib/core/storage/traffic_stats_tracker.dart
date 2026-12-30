import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../../models/telemetry.dart';
import '../ffi/axiom_core_ffi.dart';

enum TrafficStatsPeriod {
  today(days: 1),
  week(days: 7),
  month(days: 30);

  const TrafficStatsPeriod({required this.days});
  final int days;
}

enum TrafficRankDimension {
  apps,
  domains,
  nodes,
}

class TrafficCounter {
  const TrafficCounter({
    this.upBytes = 0,
    this.downBytes = 0,
  });

  final int upBytes;
  final int downBytes;

  int get totalBytes => upBytes + downBytes;

  TrafficCounter add(int deltaUp, int deltaDown) => TrafficCounter(
        upBytes: upBytes + deltaUp,
        downBytes: downBytes + deltaDown,
      );

  Map<String, dynamic> toJson() => {
        'u': upBytes,
        'd': downBytes,
      };

  factory TrafficCounter.fromJson(Map<String, dynamic> json) {
    return TrafficCounter(
      upBytes: (json['u'] as num?)?.toInt() ?? 0,
      downBytes: (json['d'] as num?)?.toInt() ?? 0,
    );
  }
}

class RankedTrafficEntry {
  const RankedTrafficEntry({
    required this.key,
    required this.upBytes,
    required this.downBytes,
    required this.shareRatio,
  });

  final String key;
  final int upBytes;
  final int downBytes;
  final double shareRatio;

  int get totalBytes => upBytes + downBytes;
}

class TrafficPeriodReport {
  const TrafficPeriodReport({
    required this.period,
    this.proxyUpBytes = 0,
    this.proxyDownBytes = 0,
    this.directUpBytes = 0,
    this.directDownBytes = 0,
    this.topApps = const [],
    this.topDomains = const [],
    this.topNodes = const [],
  });

  final TrafficStatsPeriod period;
  final int proxyUpBytes;
  final int proxyDownBytes;
  final int directUpBytes;
  final int directDownBytes;
  final List<RankedTrafficEntry> topApps;
  final List<RankedTrafficEntry> topDomains;
  final List<RankedTrafficEntry> topNodes;

  int get proxyTotalBytes => proxyUpBytes + proxyDownBytes;
  int get directTotalBytes => directUpBytes + directDownBytes;
  int get totalUpBytes => proxyUpBytes + directUpBytes;
  int get totalDownBytes => proxyDownBytes + directDownBytes;
  int get totalBytes => proxyTotalBytes + directTotalBytes;

  double get proxyRatio {
    final t = totalBytes;
    if (t <= 0) return 0.0;
    return (proxyTotalBytes / t).clamp(0.0, 1.0);
  }

  List<RankedTrafficEntry> entriesFor(TrafficRankDimension dim) => switch (dim) {
        TrafficRankDimension.apps => topApps,
        TrafficRankDimension.domains => topDomains,
        TrafficRankDimension.nodes => topNodes,
      };
}

class _DailyTrafficBucket {
  int proxyUp = 0;
  int proxyDown = 0;
  int directUp = 0;
  int directDown = 0;
  final Map<String, TrafficCounter> apps = <String, TrafficCounter>{};
  final Map<String, TrafficCounter> domains = <String, TrafficCounter>{};
  final Map<String, TrafficCounter> nodes = <String, TrafficCounter>{};

  Map<String, dynamic> toJson() => {
        'pu': proxyUp,
        'pd': proxyDown,
        'du': directUp,
        'dd': directDown,
        'apps': {for (final e in apps.entries) e.key: e.value.toJson()},
        'domains': {for (final e in domains.entries) e.key: e.value.toJson()},
        'nodes': {for (final e in nodes.entries) e.key: e.value.toJson()},
      };

  static _DailyTrafficBucket fromJson(Map<String, dynamic> json) {
    final b = _DailyTrafficBucket()
      ..proxyUp = (json['pu'] as num?)?.toInt() ?? 0
      ..proxyDown = (json['pd'] as num?)?.toInt() ?? 0
      ..directUp = (json['du'] as num?)?.toInt() ?? 0
      ..directDown = (json['dd'] as num?)?.toInt() ?? 0;

    void readMap(
      dynamic raw,
      Map<String, TrafficCounter> out, {
      bool normalizeAppKey = false,
    }) {
      if (raw is! Map) return;
      for (final entry in raw.entries) {
        final rawKey = entry.key.toString().trim();
        final k = normalizeAppKey
            ? ActiveConnection.normalizeProcessOrApp(rawKey)
            : rawKey;
        if (k.isEmpty || entry.value is! Map) continue;
        final counter = TrafficCounter.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
        );
        final existing = out[k];
        out[k] = existing == null
            ? counter
            : existing.add(counter.upBytes, counter.downBytes);
      }
    }

    readMap(json['apps'], b.apps, normalizeAppKey: true);
    readMap(json['domains'], b.domains);
    readMap(json['nodes'], b.nodes);
    return b;
  }
}

/// Persists bounded 32-day daily traffic buckets and computes accurate per-connection
/// byte deltas across Apps, Root Domains, and Outbound Nodes.
class TrafficStatsTracker {
  TrafficStatsTracker({Directory? storageDir}) : _storageDir = storageDir;

  static const int _maxRetentionDays = 32;
  static const int _maxEntriesPerDimension = 120;

  static const Set<String> _multiPartTlds = <String>{
    'com.cn',
    'net.cn',
    'org.cn',
    'gov.cn',
    'edu.cn',
    'co.jp',
    'co.uk',
    'com.hk',
    'com.tw',
    'co.kr',
    'com.au',
    'com.sg',
  };

  final Directory? _storageDir;
  final Map<String, _DailyTrafficBucket> _buckets =
      <String, _DailyTrafficBucket>{};
  final Map<String, ({int up, int down})> _seenConnectionTotals =
      <String, ({int up, int down})>{};

  Timer? _saveDebounceTimer;
  Future<void> _writeChain = Future<void>.value();
  bool _dirty = false;
  int _revision = 0;

  int get revision => _revision;

  File? get _storeFile => _storageDir == null
      ? null
      : File(
          '${_storageDir.path}${Platform.pathSeparator}traffic_usage_stats.json',
        );

  static String dateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String normalizeRootDomain(String host, String fallbackIp) {
    final native = AxiomCoreFfi.instance.normalizeRootDomain(host, fallbackIp);
    if (native != null) return native;
    final h = host.trim().toLowerCase();
    if (h.isEmpty) return fallbackIp.trim();
    if (InternetAddress.tryParse(h) != null) return h;
    final parts = h.split('.').where((s) => s.isNotEmpty).toList();
    if (parts.length <= 2) return h;
    final lastTwo = '${parts[parts.length - 2]}.${parts.last}';
    if (_multiPartTlds.contains(lastTwo) && parts.length >= 3) {
      return '${parts[parts.length - 3]}.$lastTwo';
    }
    return lastTwo;
  }

  Future<void> load() async {
    final file = _storeFile;
    if (file == null) return;
    try {
      if (!await file.exists()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final rawDays = decoded['days'];
      if (rawDays is Map) {
        _buckets.clear();
        for (final entry in rawDays.entries) {
          final k = entry.key.toString();
          if (entry.value is Map) {
            _buckets[k] = _DailyTrafficBucket.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            );
          }
        }
        _pruneOldDays(DateTime.now());
        _revision++;
      }
    } catch (_) {}
  }

  /// Resets connection-ID delta tracking when a tunnel starts or stops.
  void resetSessionTracking() {
    _seenConnectionTotals.clear();
  }

  /// Clears all historical statistics from memory and disk.
  Future<void> clearAll() async {
    _buckets.clear();
    _seenConnectionTotals.clear();
    _dirty = true;
    _revision++;
    await flush();
  }

  /// Ingests a `/connections` snapshot, crediting only newly transferred byte deltas.
  /// Returns `true` if any non-zero byte delta was recorded.
  bool ingestConnectionsSnapshot(
    List<ActiveConnection> connections, {
    required String Function(ActiveConnection conn) resolveNodeLabel,
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final key = dateKey(ts);
    final bucket = _buckets.putIfAbsent(key, _DailyTrafficBucket.new);
    final activeIds = <String>{};
    bool mutated = false;

    for (final conn in connections) {
      if (conn.id.isEmpty) continue;
      activeIds.add(conn.id);
      final prev = _seenConnectionTotals[conn.id];
      final deltaUp = prev == null
          ? conn.uploadBytes
          : math.max(0, conn.uploadBytes - prev.up);
      final deltaDown = prev == null
          ? conn.downloadBytes
          : math.max(0, conn.downloadBytes - prev.down);
      _seenConnectionTotals[conn.id] =
          (up: conn.uploadBytes, down: conn.downloadBytes);

      if (deltaUp <= 0 && deltaDown <= 0) continue;
      mutated = true;

      final isDirect = _isDirectConnection(conn);
      if (isDirect) {
        bucket.directUp += deltaUp;
        bucket.directDown += deltaDown;
      } else {
        bucket.proxyUp += deltaUp;
        bucket.proxyDown += deltaDown;
      }

      final appKey = ActiveConnection.normalizeProcessOrApp(conn.processOrApp);
      if (appKey.isNotEmpty) {
        _credit(bucket.apps, appKey, deltaUp, deltaDown);
      }

      final domainKey = normalizeRootDomain(conn.host, conn.destinationIp);
      if (domainKey.isNotEmpty) {
        _credit(bucket.domains, domainKey, deltaUp, deltaDown);
      }

      final nodeKey = isDirect ? 'DIRECT' : resolveNodeLabel(conn).trim();
      if (nodeKey.isNotEmpty) {
        _credit(bucket.nodes, nodeKey, deltaUp, deltaDown);
      }
    }

    // Prune closed connection IDs so map stays O(active_connections)
    if (_seenConnectionTotals.length > activeIds.length + 32) {
      _seenConnectionTotals.removeWhere((id, _) => !activeIds.contains(id));
    }

    if (mutated) {
      _dirty = true;
      _revision++;
      _pruneOldDays(ts);
      _capBucketMaps(bucket);
      _scheduleDebouncedSave();
    }
    return mutated;
  }

  TrafficPeriodReport buildReport(
    TrafficStatsPeriod period, {
    DateTime? now,
    int maxTopItems = 50,
  }) {
    final anchor = now ?? DateTime.now();
    final todayDate = DateTime(anchor.year, anchor.month, anchor.day);

    int proxyUp = 0;
    int proxyDown = 0;
    int directUp = 0;
    int directDown = 0;
    final appsAgg = <String, TrafficCounter>{};
    final domainsAgg = <String, TrafficCounter>{};
    final nodesAgg = <String, TrafficCounter>{};

    for (int offset = 0; offset < period.days; offset++) {
      final d = todayDate.subtract(Duration(days: offset));
      final b = _buckets[dateKey(d)];
      if (b == null) continue;
      proxyUp += b.proxyUp;
      proxyDown += b.proxyDown;
      directUp += b.directUp;
      directDown += b.directDown;
      _mergeCounters(appsAgg, b.apps);
      _mergeCounters(domainsAgg, b.domains);
      _mergeCounters(nodesAgg, b.nodes);
    }

    return TrafficPeriodReport(
      period: period,
      proxyUpBytes: proxyUp,
      proxyDownBytes: proxyDown,
      directUpBytes: directUp,
      directDownBytes: directDown,
      topApps: _rank(appsAgg, maxTopItems),
      topDomains: _rank(domainsAgg, maxTopItems),
      topNodes: _rank(nodesAgg, maxTopItems),
    );
  }

  static bool _isDirectConnection(ActiveConnection conn) {
    for (final c in conn.chains) {
      final low = c.trim().toLowerCase();
      if (low == 'direct' || low == 'block' || low == 'reject') {
        return low == 'direct';
      }
    }
    return conn.rule.toLowerCase().contains('direct');
  }

  static void _credit(
    Map<String, TrafficCounter> map,
    String key,
    int deltaUp,
    int deltaDown,
  ) {
    final cur = map[key] ?? const TrafficCounter();
    map[key] = cur.add(deltaUp, deltaDown);
  }

  static void _mergeCounters(
    Map<String, TrafficCounter> target,
    Map<String, TrafficCounter> source,
  ) {
    for (final e in source.entries) {
      final cur = target[e.key] ?? const TrafficCounter();
      target[e.key] = cur.add(e.value.upBytes, e.value.downBytes);
    }
  }

  static List<RankedTrafficEntry> _rank(
    Map<String, TrafficCounter> agg,
    int limit,
  ) {
    if (agg.isEmpty) return const [];
    final entries = agg.entries.where((e) => e.value.totalBytes > 0).toList()
      ..sort((a, b) => b.value.totalBytes.compareTo(a.value.totalBytes));
    if (entries.isEmpty) return const [];
    final sumTotal = entries.fold<int>(0, (acc, e) => acc + e.value.totalBytes);
    final top = entries.take(limit);
    return [
      for (final e in top)
        RankedTrafficEntry(
          key: e.key,
          upBytes: e.value.upBytes,
          downBytes: e.value.downBytes,
          shareRatio: sumTotal > 0
              ? (e.value.totalBytes / sumTotal).clamp(0.0, 1.0)
              : 0.0,
        ),
    ];
  }

  void _pruneOldDays(DateTime now) {
    final cutoff = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: _maxRetentionDays));
    final cutoffKey = dateKey(cutoff);
    _buckets.removeWhere((k, _) => k.compareTo(cutoffKey) < 0);
  }

  static void _capBucketMaps(_DailyTrafficBucket b) {
    void trim(Map<String, TrafficCounter> m) {
      if (m.length <= _maxEntriesPerDimension + 24) return;
      final sorted = m.entries.toList()
        ..sort((a, b) => b.value.totalBytes.compareTo(a.value.totalBytes));
      m
        ..clear()
        ..addEntries(sorted.take(_maxEntriesPerDimension));
    }

    trim(b.apps);
    trim(b.domains);
    trim(b.nodes);
  }

  void _scheduleDebouncedSave() {
    if (_storeFile == null) return;
    _saveDebounceTimer ??= Timer(const Duration(seconds: 12), () {
      _saveDebounceTimer = null;
      unawaited(flush());
    });
  }

  Future<void> flush() {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    final file = _storeFile;
    if (file == null || !_dirty) return _writeChain;
    _dirty = false;
    final payload = jsonEncode({
      'schemaVersion': 1,
      'days': {for (final e in _buckets.entries) e.key: e.value.toJson()},
    });

    _writeChain = _writeChain.then((_) async {
      try {
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(payload, flush: true);
        if (await file.exists()) {
          try {
            await tmp.rename(file.path);
          } catch (_) {
            await tmp.copy(file.path);
            await tmp.delete();
          }
        } else {
          await tmp.rename(file.path);
        }
      } catch (_) {}
    });
    return _writeChain;
  }
}
