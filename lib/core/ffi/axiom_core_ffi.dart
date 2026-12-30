import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../../models/proxy_node.dart';
import '../../models/subscription_group.dart';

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

/// Zero-overhead `dart:ffi` bridge to `native/axiom_core` (`axiom_core.dll` on Windows,
/// `libaxiom_core.so` on Android & Linux CI). Gracefully degrades if native binary is absent.
class AxiomCoreFfi {
  AxiomCoreFfi._() {
    _init();
  }

  static final AxiomCoreFfi instance = AxiomCoreFfi._();

  bool _available = false;
  late final _VersionDart _versionFn;
  late final _StringFreeDart _freeStringFn;
  late final _ClearCacheDart _clearSrsCacheFn;
  late final _MatchFileDart _matchFileFn;
  late final _MatchFirstTagDart _matchFirstTagFn;
  late final _InspectFileDart _inspectFileFn;
  late final _ParseSubDart _parseSubFn;
  late final _NormalizeDomainDart _normalizeDomainFn;

  bool get isAvailable => _available;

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
}
