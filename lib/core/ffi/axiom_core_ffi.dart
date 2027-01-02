import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';

import '../../models/proxy_node.dart';
import '../../models/subscription_group.dart';

class NodeHealthMetric {
  const NodeHealthMetric({
    required this.nodeId,
    required this.score,
    required this.effectiveMs,
    required this.medianMs,
    required this.p90Ms,
    required this.availability,
    required this.samples,
    this.untested = false,
  });

  const NodeHealthMetric.untested(this.nodeId)
      : score = -1,
        effectiveMs = 0,
        medianMs = 0,
        p90Ms = 0,
        availability = 0.0,
        samples = 0,
        untested = true;

  final String nodeId;
  final int score;
  final int effectiveMs;
  final int medianMs;
  final int p90Ms;
  final double availability;
  final int samples;
  final bool untested;

  bool get isUntested => untested || samples <= 0 || score < 0;

  factory NodeHealthMetric.fromJson(Map<String, dynamic> json) {
    final score = (json['score'] as num?)?.toInt() ?? -1;
    final samples = (json['samples'] as num?)?.toInt() ?? 0;
    final untestedFlag = json['untested'] == true || samples <= 0 || score < 0;
    return NodeHealthMetric(
      nodeId: json['nodeId']?.toString() ?? '',
      score: score,
      effectiveMs: (json['effectiveMs'] as num?)?.toInt() ?? 0,
      medianMs: (json['medianMs'] as num?)?.toInt() ?? 0,
      p90Ms: (json['p90Ms'] as num?)?.toInt() ?? 0,
      availability: (json['availability'] as num?)?.toDouble() ?? 0.0,
      samples: samples,
      untested: untestedFlag,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'nodeId': nodeId,
        'score': score,
        'effectiveMs': effectiveMs,
        'medianMs': medianMs,
        'p90Ms': p90Ms,
        'availability': availability,
        'samples': samples,
        'untested': isUntested,
      };
}

class SrsRuleEntry {
  const SrsRuleEntry({
    required this.type,
    required this.value,
  });

  final String type;
  final String value;
}

class SrsRuleCounts {
  const SrsRuleCounts({
    this.domainSuffix = 0,
    this.domain = 0,
    this.domainKeyword = 0,
    this.domainRegex = 0,
    this.adguard = 0,
    this.ipCidr = 0,
    this.process = 0,
    this.total = 0,
  });

  final int domainSuffix;
  final int domain;
  final int domainKeyword;
  final int domainRegex;
  final int adguard;
  final int ipCidr;
  final int process;
  final int total;

  factory SrsRuleCounts.fromJson(Map<String, dynamic> json) {
    return SrsRuleCounts(
      domainSuffix: (json['domainSuffix'] as num?)?.toInt() ?? 0,
      domain: (json['domain'] as num?)?.toInt() ?? 0,
      domainKeyword: (json['domainKeyword'] as num?)?.toInt() ?? 0,
      domainRegex: (json['domainRegex'] as num?)?.toInt() ?? 0,
      adguard: (json['adguard'] as num?)?.toInt() ?? 0,
      ipCidr: (json['ipCidr'] as num?)?.toInt() ?? 0,
      process: (json['process'] as num?)?.toInt() ?? 0,
      total: (json['total'] as num?)?.toInt() ?? 0,
    );
  }
}

class SrsInspectResult {
  const SrsInspectResult({
    required this.ok,
    this.error,
    this.version = 0,
    this.fileSize = 0,
    this.ruleCount = 0,
    this.counts = const SrsRuleCounts(),
    this.totalFiltered = 0,
    this.entries = const [],
  });

  final bool ok;
  final String? error;
  final int version;
  final int fileSize;
  final int ruleCount;
  final SrsRuleCounts counts;
  final int totalFiltered;
  final List<SrsRuleEntry> entries;
}

typedef _VersionNative = Pointer<Utf8> Function();
typedef _VersionDart = Pointer<Utf8> Function();

typedef _StringFreeNative = Void Function(Pointer<Utf8>);
typedef _StringFreeDart = void Function(Pointer<Utf8>);

typedef _ClearCacheNative = Void Function();
typedef _ClearCacheDart = void Function();

typedef _MatchFileNative = Int32 Function(
  Pointer<Utf8> path,
  Pointer<Utf8> kind,
  Pointer<Utf8> target,
  Pointer<Utf8> ipOpt,
  Uint16 port,
  Pointer<Utf8> network,
);
typedef _MatchFileDart = int Function(
  Pointer<Utf8> path,
  Pointer<Utf8> kind,
  Pointer<Utf8> target,
  Pointer<Utf8> ipOpt,
  int port,
  Pointer<Utf8> network,
);

typedef _MatchFirstTagNative = Pointer<Utf8> Function(
  Pointer<Utf8> listJson,
  Pointer<Utf8> kind,
  Pointer<Utf8> target,
  Pointer<Utf8> ipOpt,
  Uint16 port,
  Pointer<Utf8> network,
);
typedef _MatchFirstTagDart = Pointer<Utf8> Function(
  Pointer<Utf8> listJson,
  Pointer<Utf8> kind,
  Pointer<Utf8> target,
  Pointer<Utf8> ipOpt,
  int port,
  Pointer<Utf8> network,
);

typedef _InspectFileNative = Pointer<Utf8> Function(
  Pointer<Utf8> path,
  Pointer<Utf8> searchQuery,
  Pointer<Utf8> typeFilter,
  Size offset,
  Size limit,
);
typedef _InspectFileDart = Pointer<Utf8> Function(
  Pointer<Utf8> path,
  Pointer<Utf8> searchQuery,
  Pointer<Utf8> typeFilter,
  int offset,
  int limit,
);

typedef _ParseSubNative = Pointer<Utf8> Function(
  Pointer<Utf8> rawText,
  Pointer<Utf8> groupId,
);
typedef _ParseSubDart = Pointer<Utf8> Function(
  Pointer<Utf8> rawText,
  Pointer<Utf8> groupId,
);

typedef _NormalizeDomainNative = Pointer<Utf8> Function(
  Pointer<Utf8> host,
  Pointer<Utf8> fallbackIp,
);
typedef _NormalizeDomainDart = Pointer<Utf8> Function(
  Pointer<Utf8> host,
  Pointer<Utf8> fallbackIp,
);

typedef _HealthRecordSampleNative = Void Function(
  Pointer<Utf8> networkKey,
  Pointer<Utf8> nodeId,
  Int32 delayMs,
  Int64 nowSec,
);
typedef _HealthRecordSampleDart = void Function(
  Pointer<Utf8> networkKey,
  Pointer<Utf8> nodeId,
  int delayMs,
  int nowSec,
);

typedef _HealthRecordBatchNative = Void Function(
  Pointer<Utf8> networkKey,
  Pointer<Utf8> samplesJson,
  Int64 nowSec,
);
typedef _HealthRecordBatchDart = void Function(
  Pointer<Utf8> networkKey,
  Pointer<Utf8> samplesJson,
  int nowSec,
);

typedef _HealthScoreNodesNative = Pointer<Utf8> Function(
  Pointer<Utf8> networkKey,
  Pointer<Utf8> nodeIdsJson,
  Int64 nowSec,
);
typedef _HealthScoreNodesDart = Pointer<Utf8> Function(
  Pointer<Utf8> networkKey,
  Pointer<Utf8> nodeIdsJson,
  int nowSec,
);

typedef _HealthExportNative = Pointer<Utf8> Function();
typedef _HealthExportDart = Pointer<Utf8> Function();

typedef _HealthImportNative = Int32 Function(Pointer<Utf8> rawJson);
typedef _HealthImportDart = int Function(Pointer<Utf8> rawJson);

typedef _HealthClearNative = Void Function();
typedef _HealthClearDart = void Function();

/// Zero-overhead `dart:ffi` bridge to `native/axiom_core` (`axiom_core.dll` on Windows,
/// `libaxiom_core.so` on Android & Linux CI). Gracefully degrades if native binary is absent.
class AxiomCoreFfi {
  AxiomCoreFfi._() {
    _init();
  }

  static final AxiomCoreFfi instance = AxiomCoreFfi._();

  bool _available = false;
  bool _healthAvailable = false;
  final PureDartNodeHealthStore _fallbackHealthStore =
      PureDartNodeHealthStore();

  late final _VersionDart _versionFn;
  late final _StringFreeDart _freeStringFn;
  late final _ClearCacheDart _clearSrsCacheFn;
  late final _MatchFileDart _matchFileFn;
  late final _MatchFirstTagDart _matchFirstTagFn;
  late final _InspectFileDart _inspectFileFn;
  late final _ParseSubDart _parseSubFn;
  late final _NormalizeDomainDart _normalizeDomainFn;

  late final _HealthRecordSampleDart _healthRecordSampleFn;
  late final _HealthRecordBatchDart _healthRecordBatchFn;
  late final _HealthScoreNodesDart _healthScoreNodesFn;
  late final _HealthExportDart _healthExportFn;
  late final _HealthImportDart _healthImportFn;
  late final _HealthClearDart _healthClearFn;

  bool get isAvailable => _available;
  bool get isHealthNativeAvailable => _healthAvailable;

  void _init() {
    final lib = _tryOpenLibrary();
    if (lib == null) return;
    try {
      _versionFn = lib
          .lookupFunction<_VersionNative, _VersionDart>('axiom_core_version');
      _freeStringFn = lib.lookupFunction<_StringFreeNative, _StringFreeDart>(
        'axiom_string_free',
      );
      _clearSrsCacheFn = lib.lookupFunction<_ClearCacheNative, _ClearCacheDart>(
        'axiom_srs_clear_cache',
      );
      _matchFileFn = lib.lookupFunction<_MatchFileNative, _MatchFileDart>(
        'axiom_srs_match_file',
      );
      _matchFirstTagFn =
          lib.lookupFunction<_MatchFirstTagNative, _MatchFirstTagDart>(
        'axiom_srs_match_first_tag',
      );
      _inspectFileFn = lib.lookupFunction<_InspectFileNative, _InspectFileDart>(
        'axiom_srs_inspect_file',
      );
      _parseSubFn = lib.lookupFunction<_ParseSubNative, _ParseSubDart>(
        'axiom_parse_subscription_json',
      );
      _normalizeDomainFn =
          lib.lookupFunction<_NormalizeDomainNative, _NormalizeDomainDart>(
        'axiom_normalize_root_domain',
      );
      _available = version.startsWith('axiom_core/');
    } catch (_) {
      _available = false;
    }

    if (_available) {
      try {
        _healthRecordSampleFn = lib.lookupFunction<_HealthRecordSampleNative,
            _HealthRecordSampleDart>('axiom_health_record_sample');
        _healthRecordBatchFn = lib.lookupFunction<_HealthRecordBatchNative,
            _HealthRecordBatchDart>('axiom_health_record_batch_json');
        _healthScoreNodesFn = lib.lookupFunction<_HealthScoreNodesNative,
            _HealthScoreNodesDart>('axiom_health_score_nodes_json');
        _healthExportFn =
            lib.lookupFunction<_HealthExportNative, _HealthExportDart>(
          'axiom_health_export_json',
        );
        _healthImportFn =
            lib.lookupFunction<_HealthImportNative, _HealthImportDart>(
          'axiom_health_import_json',
        );
        _healthClearFn =
            lib.lookupFunction<_HealthClearNative, _HealthClearDart>(
          'axiom_health_clear',
        );
        _healthAvailable = true;
      } catch (_) {
        _healthAvailable = false;
      }
    }
  }

  static DynamicLibrary? _tryOpenLibrary() {
    final candidates = <String>[];
    final cwd = Directory.current.path;
    final sep = Platform.pathSeparator;

    if (Platform.isAndroid) {
      candidates.add('libaxiom_core.so');
    } else if (Platform.isWindows) {
      try {
        final exeDir = File(Platform.resolvedExecutable).parent.path;
        candidates.add('$exeDir${sep}axiom_core.dll');
      } catch (_) {}
      candidates.addAll([
        '$cwd${sep}native${sep}target${sep}release${sep}axiom_core.dll',
        '$cwd${sep}native${sep}target${sep}x86_64-pc-windows-msvc${sep}release${sep}axiom_core.dll',
        '$cwd${sep}native${sep}target${sep}x86_64-pc-windows-gnu${sep}release${sep}axiom_core.dll',
        '$cwd${sep}native${sep}target${sep}debug${sep}axiom_core.dll',
        'axiom_core.dll',
      ]);
    } else if (Platform.isLinux) {
      candidates.addAll([
        '$cwd${sep}native${sep}target${sep}release${sep}libaxiom_core.so',
        '$cwd${sep}native${sep}target${sep}debug${sep}libaxiom_core.so',
        'libaxiom_core.so',
      ]);
    }

    for (final path in candidates) {
      try {
        if (path.contains(sep) && !File(path).existsSync()) {
          continue;
        }
        return DynamicLibrary.open(path);
      } catch (_) {}
    }
    return null;
  }

  String get version {
    try {
      final ptr = _versionFn();
      if (ptr == nullptr) return '';
      return ptr.toDartString();
    } catch (_) {
      return '';
    }
  }

  void clearSrsCache() {
    if (!_available) return;
    _clearSrsCacheFn();
  }

  /// Resolves a `.srs` file path on disk from [rulesetPathsByTag] or workspace `assets/rulesets/`.
  static String? resolveSrsFilePath(
    String tag, {
    Map<String, String>? rulesetPathsByTag,
  }) {
    final direct = rulesetPathsByTag?[tag];
    if (direct != null && direct.isNotEmpty && File(direct).existsSync()) {
      return direct;
    }
    final sep = Platform.pathSeparator;
    final assetFallback =
        '${Directory.current.path}${sep}assets${sep}rulesets$sep$tag.srs';
    if (File(assetFallback).existsSync()) {
      return assetFallback;
    }
    return null;
  }

  /// Evaluates a single `.srs` binary file. Returns `true` (hit), `false` (miss),
  /// or `null` when FFI or the `.srs` file is unavailable.
  bool? matchSrsFile({
    required String srsPath,
    required String kind,
    required String target,
    String ip = '',
    int port = 443,
    String network = 'tcp',
  }) {
    if (!_available || srsPath.isEmpty) return null;
    return using((arena) {
      final res = _matchFileFn(
        srsPath.toNativeUtf8(allocator: arena),
        kind.toNativeUtf8(allocator: arena),
        target.toNativeUtf8(allocator: arena),
        ip.toNativeUtf8(allocator: arena),
        port.clamp(0, 65535),
        network.toNativeUtf8(allocator: arena),
      );
      if (res < 0) return null;
      return res == 1;
    });
  }

  /// Evaluates a list of `.srs` tags in precedence order in a single FFI call.
  /// Returns `(hasAnyFile, matchedTag)`.
  ({bool evaluated, String? matchedTag}) matchFirstSrsTag({
    required List<String> tags,
    required String kind,
    required String target,
    String ip = '',
    int port = 443,
    String network = 'tcp',
    Map<String, String>? rulesetPathsByTag,
  }) {
    if (!_available || tags.isEmpty) {
      return (evaluated: false, matchedTag: null);
    }
    final items = <Map<String, String>>[];
    for (final tag in tags) {
      final p = resolveSrsFilePath(tag, rulesetPathsByTag: rulesetPathsByTag);
      if (p != null) {
        items.add({'tag': tag, 'path': p});
      }
    }
    if (items.isEmpty) {
      return (evaluated: false, matchedTag: null);
    }

    final listJson = jsonEncode(items);
    return using((arena) {
      final ptr = _matchFirstTagFn(
        listJson.toNativeUtf8(allocator: arena),
        kind.toNativeUtf8(allocator: arena),
        target.toNativeUtf8(allocator: arena),
        ip.toNativeUtf8(allocator: arena),
        port.clamp(0, 65535),
        network.toNativeUtf8(allocator: arena),
      );
      if (ptr == nullptr) {
        return (evaluated: true, matchedTag: null);
      }
      try {
        final s = ptr.toDartString();
        return (evaluated: true, matchedTag: s.isEmpty ? null : s);
      } finally {
        _freeStringFn(ptr);
      }
    });
  }

  /// Decodes and searches a binary `.srs` rule-set in <1 ms via native Rust Succinct Trie dump.
  SrsInspectResult inspectSrsFile({
    required String srsPath,
    String searchQuery = '',
    String typeFilter = 'ALL',
    int offset = 0,
    int limit = 200,
  }) {
    if (!_available) {
      return const SrsInspectResult(
        ok: false,
        error: 'Native axiom_core library unavailable',
      );
    }
    return using((arena) {
      final ptr = _inspectFileFn(
        srsPath.toNativeUtf8(allocator: arena),
        searchQuery.toNativeUtf8(allocator: arena),
        typeFilter.toNativeUtf8(allocator: arena),
        offset < 0 ? 0 : offset,
        limit.clamp(1, 500),
      );
      if (ptr == nullptr) {
        return const SrsInspectResult(ok: false, error: 'Empty FFI response');
      }
      final String rawJson;
      try {
        rawJson = ptr.toDartString();
      } finally {
        _freeStringFn(ptr);
      }

      try {
        final map = jsonDecode(rawJson) as Map<String, dynamic>;
        if (map['ok'] != true) {
          return SrsInspectResult(
            ok: false,
            error: map['error']?.toString() ?? 'Failed to decode .srs file',
          );
        }
        final rawEntries = map['entries'];
        final entries = <SrsRuleEntry>[
          if (rawEntries is List)
            for (final item in rawEntries)
              if (item is Map)
                SrsRuleEntry(
                  type: item['type']?.toString() ?? '',
                  value: item['value']?.toString() ?? '',
                ),
        ];
        final countsMap = map['counts'] is Map
            ? Map<String, dynamic>.from(map['counts'] as Map)
            : const <String, dynamic>{};
        return SrsInspectResult(
          ok: true,
          version: (map['version'] as num?)?.toInt() ?? 1,
          fileSize: (map['fileSize'] as num?)?.toInt() ?? 0,
          ruleCount: (map['ruleCount'] as num?)?.toInt() ?? 0,
          counts: SrsRuleCounts.fromJson(countsMap),
          totalFiltered: (map['totalFiltered'] as num?)?.toInt() ?? 0,
          entries: entries,
        );
      } catch (e) {
        return SrsInspectResult(ok: false, error: e.toString());
      }
    });
  }

  /// Parses Share URIs, Base64 URI bundles, or Clash YAML subscriptions in native Rust.
  /// Returns `null` if native engine defers to Dart (e.g. raw `sing-box` JSON).
  ({
    List<ProxyNode> nodes,
    RawProfileFormat rawFormat,
    bool isFullProfileCapable,
  })? tryParseSubscription(
    String rawText, {
    String groupId = 'default',
  }) {
    if (!_available || rawText.isEmpty) return null;
    return using((arena) {
      final ptr = _parseSubFn(
        rawText.toNativeUtf8(allocator: arena),
        groupId.toNativeUtf8(allocator: arena),
      );
      if (ptr == nullptr) return null;
      final String jsonStr;
      try {
        jsonStr = ptr.toDartString();
      } finally {
        _freeStringFn(ptr);
      }
      try {
        final decoded = jsonDecode(jsonStr);
        if (decoded is! Map) return null;
        final rawNodes = decoded['nodes'];
        if (rawNodes is! List) return null;
        final fmtStr = decoded['rawFormat']?.toString() ?? 'none';
        final fmt = fmtStr == 'clashYaml'
            ? RawProfileFormat.clashYaml
            : RawProfileFormat.none;
        final isFull = decoded['isFullProfileCapable'] == true;
        final nodes = <ProxyNode>[
          for (final item in rawNodes)
            if (item is Map)
              ProxyNode.fromJson(Map<String, dynamic>.from(item)),
        ];
        if (nodes.isEmpty && !isFull) return null;
        return (
          nodes: nodes,
          rawFormat: fmt,
          isFullProfileCapable: isFull,
        );
      } catch (_) {
        return null;
      }
    });
  }

  String? normalizeRootDomain(String host, String fallbackIp) {
    if (!_available) return null;
    return using((arena) {
      final ptr = _normalizeDomainFn(
        host.toNativeUtf8(allocator: arena),
        fallbackIp.toNativeUtf8(allocator: arena),
      );
      if (ptr == nullptr) return null;
      try {
        return ptr.toDartString();
      } finally {
        _freeStringFn(ptr);
      }
    });
  }

  /// Records a single delay observation (`delayMs <= 0` means failure/timeout)
  /// scoped to [networkKey] (`"gw:192.168.1.1"`, `"cellular"`, etc.).
  void recordNodeHealthSample(
    String networkKey,
    String nodeId,
    int delayMs, {
    int? nowSec,
  }) {
    if (nodeId.trim().isEmpty) return;
    final ts = nowSec ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    if (!_healthAvailable) {
      _fallbackHealthStore.recordSample(networkKey, nodeId, delayMs, ts);
      return;
    }
    using((arena) {
      _healthRecordSampleFn(
        networkKey.toNativeUtf8(allocator: arena),
        nodeId.toNativeUtf8(allocator: arena),
        delayMs,
        ts,
      );
    });
  }

  /// Records a batch of delay observations for [networkKey].
  ///
  /// [samples] may be a `Map<String, int>` (`nodeId -> delayMs`),
  /// an `Iterable<({String nodeId, int delayMs})>`, or a JSON-encodable list of
  /// `{"nodeId": "...", "delayMs": 42}` maps.
  void recordNodeHealthBatch(
    String networkKey,
    Object samples, {
    int? nowSec,
  }) {
    final ts = nowSec ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final payload = <Map<String, Object>>[];
    if (samples is Map) {
      samples.forEach((key, value) {
        final id = key?.toString().trim() ?? '';
        if (id.isNotEmpty && value is num) {
          payload.add(<String, Object>{'nodeId': id, 'delayMs': value.toInt()});
        }
      });
    } else if (samples is Iterable) {
      for (final entry in samples) {
        if (entry is ({String nodeId, int delayMs})) {
          final id = entry.nodeId.trim();
          if (id.isNotEmpty) {
            payload.add(<String, Object>{
              'nodeId': id,
              'delayMs': entry.delayMs,
            });
          }
        } else if (entry is Map) {
          final id = (entry['nodeId'] ?? entry['node_id'])?.toString().trim() ?? '';
          final ms = entry['delayMs'] ?? entry['delay_ms'];
          if (id.isNotEmpty && ms is num) {
            payload.add(<String, Object>{'nodeId': id, 'delayMs': ms.toInt()});
          }
        }
      }
    }
    if (payload.isEmpty) return;

    if (!_healthAvailable) {
      for (final item in payload) {
        _fallbackHealthStore.recordSample(
          networkKey,
          item['nodeId']! as String,
          item['delayMs']! as int,
          ts,
        );
      }
      return;
    }

    final encoded = jsonEncode(payload);
    using((arena) {
      _healthRecordBatchFn(
        networkKey.toNativeUtf8(allocator: arena),
        encoded.toNativeUtf8(allocator: arena),
        ts,
      );
    });
  }

  /// Computes health scores for [nodeIds] under [networkKey].
  List<NodeHealthMetric> scoreNodesHealth(
    String networkKey,
    Iterable<String> nodeIds, {
    int? nowSec,
  }) {
    final ids = nodeIds.toList(growable: false);
    if (ids.isEmpty) return const [];
    final ts = nowSec ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);

    if (!_healthAvailable) {
      return _fallbackHealthStore.scoreNodes(networkKey, ids, ts);
    }

    final idsJson = jsonEncode(ids);
    return using((arena) {
      final ptr = _healthScoreNodesFn(
        networkKey.toNativeUtf8(allocator: arena),
        idsJson.toNativeUtf8(allocator: arena),
        ts,
      );
      if (ptr == nullptr) {
        return [for (final id in ids) NodeHealthMetric.untested(id)];
      }
      final String rawJson;
      try {
        rawJson = ptr.toDartString();
      } finally {
        _freeStringFn(ptr);
      }
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is! List) {
          return [for (final id in ids) NodeHealthMetric.untested(id)];
        }
        return [
          for (final item in decoded)
            if (item is Map)
              NodeHealthMetric.fromJson(Map<String, dynamic>.from(item)),
        ];
      } catch (_) {
        return [for (final id in ids) NodeHealthMetric.untested(id)];
      }
    });
  }

  /// Convenience map lookup (`nodeId -> NodeHealthMetric`) for [nodeIds].
  Map<String, NodeHealthMetric> scoreNodesHealthMap(
    String networkKey,
    Iterable<String> nodeIds, {
    int? nowSec,
  }) {
    final list = scoreNodesHealth(networkKey, nodeIds, nowSec: nowSec);
    return <String, NodeHealthMetric>{
      for (final m in list) m.nodeId: m,
    };
  }

  /// Exports versioned JSON snapshot of rolling node health history (pruning >7d samples).
  String exportNodeHealthJson() {
    if (!_healthAvailable) {
      return _fallbackHealthStore.exportJson();
    }
    final ptr = _healthExportFn();
    if (ptr == nullptr) {
      return '{"version":1,"referenceSec":0,"networks":{}}';
    }
    try {
      return ptr.toDartString();
    } finally {
      _freeStringFn(ptr);
    }
  }

  /// Restores rolling node health history from [rawJson]. Returns `true` on valid v1 payload.
  bool importNodeHealthJson(String rawJson) {
    if (rawJson.trim().isEmpty) return false;
    if (!_healthAvailable) {
      return _fallbackHealthStore.importJson(rawJson);
    }
    return using((arena) {
      final res = _healthImportFn(rawJson.toNativeUtf8(allocator: arena));
      return res == 1;
    });
  }

  /// Clears all in-memory node health observations.
  void clearNodeHealth() {
    _fallbackHealthStore.clear();
    if (_healthAvailable) {
      _healthClearFn();
    }
  }
}

class _DartObservation {
  const _DartObservation(this.sec, this.delayMs);

  final int sec;
  final int delayMs;

  Map<String, int> toJson() => <String, int>{'sec': sec, 'delayMs': delayMs};
}

class _DartNetworkBucket {
  _DartNetworkBucket({
    required this.lastTouchedSeq,
    required this.lastTouchedSec,
  });

  int lastTouchedSeq;
  int lastTouchedSec;
  final LinkedHashMap<String, ListQueue<_DartObservation>> nodes =
      LinkedHashMap<String, ListQueue<_DartObservation>>();
}

/// Pure-Dart mirror of `native/axiom_core/src/health.rs` used whenever native FFI
/// is unavailable (or an older shared library lacks `axiom_health_*` symbols).
class PureDartNodeHealthStore {
  static const int exportSchemaVersion = 1;
  static const double halfLifeSec = 43200.0;
  static const int retentionSec = 7 * 86400;
  static const int maxSamplesPerNode = 48;
  static const int maxNetworkKeys = 64;
  static const int maxNodesPerNetwork = 512;
  static const double _priorWeight = 2.5;
  static const double _priorLatencyMs = 80.0;

  int _seq = 0;
  int _latestSec = 0;
  final Map<String, _DartNetworkBucket> _networks =
      <String, _DartNetworkBucket>{};

  static String _normalizeNetKey(String raw) {
    final t = raw.trim();
    return t.isEmpty ? 'default' : t;
  }

  int _resolveNowSec(int nowSec) =>
      nowSec > 0 ? nowSec : (DateTime.now().millisecondsSinceEpoch ~/ 1000);

  void clear() {
    _seq = 0;
    _latestSec = 0;
    _networks.clear();
  }

  void recordSample(String networkKey, String nodeId, int delayMs, int nowSec) {
    final cleanNode = nodeId.trim();
    if (cleanNode.isEmpty) return;
    final ts = _resolveNowSec(nowSec);
    if (ts > _latestSec) _latestSec = ts;
    final netKey = _normalizeNetKey(networkKey);

    if (!_networks.containsKey(netKey) && _networks.length >= maxNetworkKeys) {
      String? evictKey;
      int? minSeq;
      for (final entry in _networks.entries) {
        if (minSeq == null || entry.value.lastTouchedSeq < minSeq) {
          minSeq = entry.value.lastTouchedSeq;
          evictKey = entry.key;
        }
      }
      if (evictKey != null) {
        _networks.remove(evictKey);
      }
    }

    final touchSeq = ++_seq;
    final cutoff = ts - retentionSec;
    final bucket = _networks.putIfAbsent(
      netKey,
      () => _DartNetworkBucket(
        lastTouchedSeq: touchSeq,
        lastTouchedSec: ts,
      ),
    );
    bucket.lastTouchedSeq = touchSeq;
    bucket.lastTouchedSec = ts;

    if (!bucket.nodes.containsKey(cleanNode) &&
        bucket.nodes.length >= maxNodesPerNetwork) {
      bucket.nodes.remove(bucket.nodes.keys.first);
    }

    final queue = bucket.nodes.remove(cleanNode) ?? ListQueue<_DartObservation>();
    bucket.nodes[cleanNode] = queue;

    queue.removeWhere((obs) => obs.sec < cutoff);
    while (queue.length >= maxSamplesPerNode) {
      queue.removeFirst();
    }
    queue.addLast(_DartObservation(ts, delayMs));
  }

  NodeHealthMetric scoreNode(String networkKey, String nodeId, int nowSec) {
    final cleanNode = nodeId.trim();
    final ts = _resolveNowSec(nowSec);
    final netKey = _normalizeNetKey(networkKey);
    final queue = _networks[netKey]?.nodes[cleanNode];
    if (queue == null || queue.isEmpty) {
      return NodeHealthMetric.untested(cleanNode);
    }
    return _computeScore(cleanNode, queue, ts);
  }

  List<NodeHealthMetric> scoreNodes(
    String networkKey,
    List<String> nodeIds,
    int nowSec,
  ) {
    final ts = _resolveNowSec(nowSec);
    if (ts > _latestSec) _latestSec = ts;
    final netKey = _normalizeNetKey(networkKey);
    final bucket = _networks[netKey];
    if (bucket != null) {
      bucket.lastTouchedSeq = ++_seq;
    }
    return [for (final id in nodeIds) scoreNode(netKey, id, ts)];
  }

  static double _weightedQuantile(
    List<(double, double)> sorted,
    double totalWeight,
    double q,
  ) {
    if (sorted.isEmpty) return 0.0;
    if (sorted.length == 1 || totalWeight <= 0.0) return sorted.first.$1;
    final target = q.clamp(0.0, 1.0) * totalWeight;
    final firstCenter = 0.5 * sorted.first.$2;
    if (target <= firstCenter) return sorted.first.$1;
    var cumBefore = sorted.first.$2;
    var prevCenter = firstCenter;
    for (var i = 1; i < sorted.length; i++) {
      final w = sorted[i].$2;
      final currCenter = cumBefore + 0.5 * w;
      if (target <= currCenter) {
        final span = currCenter - prevCenter;
        if (span <= 1e-12) return sorted[i].$1;
        final t = ((target - prevCenter) / span).clamp(0.0, 1.0);
        return sorted[i - 1].$1 + t * (sorted[i].$1 - sorted[i - 1].$1);
      }
      cumBefore += w;
      prevCenter = currCenter;
    }
    return sorted.last.$1;
  }

  static NodeHealthMetric _computeScore(
    String nodeId,
    Iterable<_DartObservation> samples,
    int nowSec,
  ) {
    final cutoff = nowSec - retentionSec;
    var totalSamples = 0;
    var okCount = 0;
    var wAll = 0.0;
    var okWeight = 0.0;
    final okSamples = <(double, double)>[];

    for (final obs in samples) {
      if (obs.sec < cutoff) continue;
      totalSamples++;
      final age = math.max(0, nowSec - obs.sec).toDouble();
      final w = math.pow(0.5, age / halfLifeSec).toDouble();
      wAll += w;
      if (obs.delayMs > 0) {
        okCount++;
        okWeight += w;
        okSamples.add((obs.delayMs.toDouble(), w));
      }
    }

    if (totalSamples == 0) {
      return NodeHealthMetric.untested(nodeId);
    }
    if (okCount == 0 || okWeight <= 0.0) {
      return NodeHealthMetric(
        nodeId: nodeId,
        score: 0,
        effectiveMs: 99999,
        medianMs: 0,
        p90Ms: 0,
        availability: 0.0,
        samples: totalSamples,
        untested: false,
      );
    }

    final avail = wAll > 0.0 ? (okWeight / wAll).clamp(0.0, 1.0) : 0.0;
    okSamples.sort((a, b) => a.$1.compareTo(b.$1));
    final medianMs = _weightedQuantile(okSamples, okWeight, 0.50);
    final p90Ms =
        math.max(medianMs, _weightedQuantile(okSamples, okWeight, 0.90));

    final shrunkMs =
        (okWeight * medianMs + _priorWeight * _priorLatencyMs) /
            (okWeight + _priorWeight);

    final spikeThreshold = math.max(2.0 * medianMs, medianMs + 100.0);
    var spikeWeight = 0.0;
    for (final s in okSamples) {
      if (s.$1 > spikeThreshold) {
        spikeWeight += s.$2;
      }
    }
    final weightedSpikeRatio = (spikeWeight / okWeight).clamp(0.0, 1.0);
    final jitterPenaltyMs =
        0.35 * math.max(0.0, p90Ms - medianMs) + 120.0 * weightedSpikeRatio;

    final availSq = avail * avail;
    final effectiveMsF = (shrunkMs + jitterPenaltyMs) / math.max(0.08, availSq);

    final rawScore = 100.0 *
        availSq *
        (1.0 / (1.0 + math.max(0.0, effectiveMsF - 30.0) / 350.0));
    final score = rawScore.round().clamp(1, 100);
    final effectiveMs = effectiveMsF.round().clamp(1, 99999);
    final medianI = math.max(1, medianMs.round());
    final p90I = math.max(medianI, p90Ms.round());
    final availRounded = (avail * 10000.0).round() / 10000.0;

    return NodeHealthMetric(
      nodeId: nodeId,
      score: score,
      effectiveMs: effectiveMs,
      medianMs: medianI,
      p90Ms: p90I,
      availability: availRounded,
      samples: totalSamples,
      untested: false,
    );
  }

  String exportJson() {
    var maxSampleSec = 0;
    for (final bucket in _networks.values) {
      for (final q in bucket.nodes.values) {
        for (final o in q) {
          if (o.sec > maxSampleSec) maxSampleSec = o.sec;
        }
      }
    }
    final refSec = math.max(_latestSec, maxSampleSec);
    final cutoff = refSec > 0 ? (refSec - retentionSec) : -0x7fffffffffffffff;

    final networksJson = <String, Object>{};
    _networks.forEach((netKey, bucket) {
      final nodesJson = <String, Object>{};
      bucket.nodes.forEach((nodeId, q) {
        final kept = q.where((o) => o.sec >= cutoff).toList();
        if (kept.length > maxSamplesPerNode) {
          kept.removeRange(0, kept.length - maxSamplesPerNode);
        }
        if (kept.isNotEmpty) {
          nodesJson[nodeId] = [for (final o in kept) o.toJson()];
        }
      });
      if (nodesJson.isNotEmpty) {
        networksJson[netKey] = <String, Object>{
          'lastTouchedSec': bucket.lastTouchedSec,
          'nodes': nodesJson,
        };
      }
    });

    return jsonEncode(<String, Object>{
      'version': exportSchemaVersion,
      'referenceSec': refSec,
      'networks': networksJson,
    });
  }

  bool importJson(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) return false;
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return false;
    }
    if (decoded is! Map) return false;
    if ((decoded['version'] as num?)?.toInt() != exportSchemaVersion) {
      return false;
    }
    final rawNetworks = decoded['networks'];
    if (rawNetworks != null && rawNetworks is! Map) return false;

    var maxSampleSec = 0;
    if (rawNetworks is Map) {
      for (final netVal in rawNetworks.values) {
        if (netVal is! Map) return false;
        final rawNodes = netVal['nodes'];
        if (rawNodes != null && rawNodes is! Map) return false;
        if (rawNodes is Map) {
          for (final listVal in rawNodes.values) {
            if (listVal is! List) return false;
            for (final item in listVal) {
              if (item is! Map) return false;
              final sec = (item['sec'] as num?)?.toInt();
              final ms = (item['delayMs'] ?? item['delay_ms']);
              if (sec == null || ms is! num) return false;
              if (sec > maxSampleSec) maxSampleSec = sec;
            }
          }
        }
      }
    }

    final refSec = math.max(
      (decoded['referenceSec'] as num?)?.toInt() ?? 0,
      maxSampleSec,
    );
    final cutoff = refSec > 0 ? (refSec - retentionSec) : -0x7fffffffffffffff;

    final parsedNetworks = <({String key, int touched, Map<String, List<_DartObservation>> nodes})>[];
    if (rawNetworks is Map) {
      rawNetworks.forEach((rawKey, netVal) {
        if (netVal is! Map) return;
        final netKey = _normalizeNetKey(rawKey.toString());
        var netMax = (netVal['lastTouchedSec'] as num?)?.toInt() ?? 0;
        final nodeMap = <String, List<_DartObservation>>{};
        final rawNodes = netVal['nodes'];
        if (rawNodes is Map) {
          rawNodes.forEach((nodeKey, listVal) {
            final cleanNode = nodeKey.toString().trim();
            if (cleanNode.isEmpty || listVal is! List) return;
            final obsList = <_DartObservation>[];
            for (final item in listVal) {
              if (item is Map) {
                final sec = (item['sec'] as num?)?.toInt() ?? 0;
                final ms =
                    ((item['delayMs'] ?? item['delay_ms']) as num?)?.toInt() ??
                        0;
                if (sec >= cutoff) {
                  obsList.add(_DartObservation(sec, ms));
                  if (sec > netMax) netMax = sec;
                }
              }
            }
            obsList.sort((a, b) => a.sec.compareTo(b.sec));
            if (obsList.length > maxSamplesPerNode) {
              obsList.removeRange(0, obsList.length - maxSamplesPerNode);
            }
            if (obsList.isNotEmpty) {
              nodeMap[cleanNode] = obsList;
            }
          });
        }
        if (nodeMap.isNotEmpty) {
          parsedNetworks.add((key: netKey, touched: netMax, nodes: nodeMap));
        }
      });
    }

    parsedNetworks.sort((a, b) => a.touched.compareTo(b.touched));
    if (parsedNetworks.length > maxNetworkKeys) {
      parsedNetworks.removeRange(0, parsedNetworks.length - maxNetworkKeys);
    }

    _networks.clear();
    _seq = 0;
    _latestSec = refSec;
    for (final item in parsedNetworks) {
      final bucket = _DartNetworkBucket(
        lastTouchedSeq: ++_seq,
        lastTouchedSec: item.touched,
      );
      final entries = item.nodes.entries.toList();
      if (entries.length > maxNodesPerNetwork) {
        entries.removeRange(0, entries.length - maxNodesPerNetwork);
      }
      for (final e in entries) {
        bucket.nodes[e.key] = ListQueue<_DartObservation>.of(e.value);
      }
      _networks[item.key] = bucket;
    }
    return true;
  }
}
