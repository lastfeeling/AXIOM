import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../compiler/singbox_config_compiler.dart';
import '../ffi/axiom_core_ffi.dart';

class RulesetUpdateProgress {
  const RulesetUpdateProgress({
    required this.total,
    required this.completed,
    required this.succeeded,
    required this.failed,
  });

  final int total;
  final int completed;
  final int succeeded;
  final int failed;
}

class RulesetStatusInfo {
  const RulesetStatusInfo({
    required this.installedCount,
    required this.totalCount,
    this.lastUpdatedAt,
    this.geoipCount = 0,
    this.geoipBytes = 0,
    this.geoipUpdatedAt,
    this.geositeCount = 0,
    this.geositeBytes = 0,
    this.geositeUpdatedAt,
    this.cacheDbBytes = 0,
    this.cacheDbUpdatedAt,
  });

  final int installedCount;
  final int totalCount;
  final DateTime? lastUpdatedAt;
  final int geoipCount;
  final int geoipBytes;
  final DateTime? geoipUpdatedAt;
  final int geositeCount;
  final int geositeBytes;
  final DateTime? geositeUpdatedAt;
  final int cacheDbBytes;
  final DateTime? cacheDbUpdatedAt;

  int get totalBytes => geoipBytes + geositeBytes + cacheDbBytes;
}

/// Manages all 75 bundled binary `.srs` rule-set assets (curated from MetaCubeX/meta-rules-dat `sing`)
/// — extracts offline assets on startup and supports 6-worker concurrent in-app online updates with atomic swap.
class RulesetManager {
  static const String metaCubeXBaseUrl =
      'https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo';

  /// Complete verified catalog of bundled MetaCubeX binary `.srs` tags.
  static const List<String> allRuleSetTags = [
    // 1. Core CN / Non-CN / Private / GFW
    'geosite-cn',
    'geoip-cn',
    'geosite-geolocation-!cn',
    'geosite-gfw',
    'geosite-private',
    'geoip-private',

    // 2. Ads & PT / BitTorrent Trackers
    'geosite-category-ads-all',
    'geosite-category-pt',
    'geosite-category-public-tracker',

    // 3. AI Services (Granular)
    'geosite-openai',
    'geosite-anthropic',
    'geosite-google-gemini',
    'geosite-xai',
    'geosite-perplexity',
    'geosite-cursor',
    'geosite-apple-intelligence',
    'geosite-category-ai-!cn',

    // 4. Messaging & Global Social Media
    'geosite-telegram',
    'geoip-telegram',
    'geosite-discord',
    'geosite-twitter',
    'geoip-twitter',
    'geosite-reddit',
    'geosite-instagram',
    'geosite-facebook',
    'geoip-facebook',
    'geosite-whatsapp',
    'geosite-line',
    'geosite-category-social-media-!cn',

    // 5. Global Streaming & ACG
    'geosite-youtube',
    'geosite-netflix',
    'geoip-netflix',
    'geosite-disney',
    'geosite-hbo',
    'geosite-primevideo',
    'geosite-spotify',
    'geosite-twitch',
    'geosite-tiktok',
    'geosite-bahamut',
    'geosite-pixiv',
    'geosite-niconico',

    // 6. Developer, Cloud & Scholar
    'geosite-github',
    'geosite-gitlab',
    'geosite-docker',
    'geosite-jetbrains',
    'geosite-category-dev',
    'geosite-google@cn',
    'geosite-google',
    'geoip-google',
    'geosite-cloudflare',
    'geoip-cloudflare',
    'geosite-category-scholar-!cn',
    'geosite-category-scholar-cn',

    // 7. Apple & Microsoft (CN vs Global Split)
    'geosite-apple-cn',
    'geosite-apple@cn',
    'geosite-apple',
    'geosite-icloud',
    'geosite-microsoft@cn',
    'geosite-bing',
    'geosite-onedrive',
    'geosite-microsoft',

    // 8. Gaming Platforms (Download CDN vs Community/Store Split)
    'geosite-steam@cn',
    'geosite-category-game-platforms-download',
    'geosite-category-games@cn',
    'geosite-steam',
    'geosite-epicgames',
    'geosite-playstation',
    'geosite-nintendo',
    'geosite-xbox',
    'geosite-ea',
    'geosite-ubisoft',
    'geosite-blizzard',
    'geosite-riot',
    'geosite-category-games-!cn',

    // 9. Finance, Crypto, E-Commerce & Speedtest
    'geosite-paypal',
    'geosite-stripe',
    'geosite-wise',
    'geosite-category-cryptocurrency',
    'geosite-binance',
    'geosite-okx',
    'geosite-amazon',
    'geosite-speedtest',

    // 10. Domestic Media & Tech Giants
    'geosite-bilibili',
    'geosite-douyin',
    'geosite-tencent',
    'geosite-alibaba',
    'geosite-netease',
    'geosite-bytedance',
    'geosite-iqiyi',
    'geosite-youku',
  ];

  /// Maps a bundled tag (e.g. `geosite-openai` or `geoip-cn`) to its upstream MetaCubeX URL.
  static String remoteUrlForTag(String tag) {
    if (tag.startsWith('geoip-')) {
      final name = tag.substring('geoip-'.length);
      return '$metaCubeXBaseUrl/geoip/$name.srs';
    }
    if (tag.startsWith('geosite-')) {
      final name = tag.substring('geosite-'.length);
      return '$metaCubeXBaseUrl/geosite/$name.srs';
    }
    return '$metaCubeXBaseUrl/geosite/$tag.srs';
  }

  static Future<Directory> _rulesDir() async {
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory('${supportDir.path}${Platform.pathSeparator}rulesets');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Resolves the best on-disk `.srs` file path for [tag] (extracted ApplicationSupport copy
  /// first, falling back to bundled workspace `assets/rulesets/<tag>.srs` during desktop dev/tests).
  static Future<String?> resolveTagFilePath(String tag) async {
    try {
      final dir = await _rulesDir();
      final f = File('${dir.path}${Platform.pathSeparator}$tag.srs');
      if (await f.exists() && await f.length() >= 12) {
        return f.path;
      }
    } catch (_) {}
    return AxiomCoreFfi.resolveSrsFilePath(tag);
  }

  static Future<RulesetPaths> ensureExtracted() async {
    final supportDir = await getApplicationSupportDirectory();
    final rulesDir = await _rulesDir();

    final resolved = <String, String>{};
    for (final tag in allRuleSetTags) {
      final fileName = '$tag.srs';
      final assetKey = 'assets/rulesets/$fileName';
      final outFile = File('${rulesDir.path}${Platform.pathSeparator}$fileName');
      final bakFile = File('${outFile.path}.bak');
      if (!await outFile.exists() && await bakFile.exists()) {
        try {
          final bakBytes = await bakFile.readAsBytes();
          if (isValidSrsBytes(bakBytes)) {
            await bakFile.rename(outFile.path);
          } else {
            await bakFile.delete();
          }
        } catch (_) {}
      }
      if (!await outFile.exists() || await outFile.length() < 12) {
        try {
          final data = await rootBundle.load(assetKey);
          await outFile.writeAsBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            flush: true,
          );
          resolved[tag] = outFile.path;
        } catch (_) {
          // Skip missing optional asset gracefully
        }
      } else {
        resolved[tag] = outFile.path;
      }
    }

    final cacheDbPath = '${supportDir.path}${Platform.pathSeparator}cache.db';
    return RulesetPaths(
      pathsByTag: resolved,
      cacheDbPath: cacheDbPath,
    );
  }

  static Future<RulesetStatusInfo> loadStatus() async {
    final supportDir = await getApplicationSupportDirectory();
    final rulesDir = await _rulesDir();
    var count = 0;
    var geoipCount = 0;
    var geoipBytes = 0;
    DateTime? geoipMtime;
    var geositeCount = 0;
    var geositeBytes = 0;
    DateTime? geositeMtime;

    for (final tag in allRuleSetTags) {
      final f = File('${rulesDir.path}${Platform.pathSeparator}$tag.srs');
      if (await f.exists()) {
        final stat = await f.stat();
        if (stat.size >= 32) {
          count++;
          if (tag.startsWith('geoip-')) {
            geoipCount++;
            geoipBytes += stat.size;
            if (geoipMtime == null || stat.modified.isAfter(geoipMtime)) {
              geoipMtime = stat.modified;
            }
          } else {
            geositeCount++;
            geositeBytes += stat.size;
            if (geositeMtime == null || stat.modified.isAfter(geositeMtime)) {
              geositeMtime = stat.modified;
            }
          }
        }
      }
    }

    var cacheDbBytes = 0;
    DateTime? cacheDbUpdatedAt;
    final cacheFile =
        File('${supportDir.path}${Platform.pathSeparator}cache.db');
    if (await cacheFile.exists()) {
      final stat = await cacheFile.stat();
      cacheDbBytes = stat.size;
      cacheDbUpdatedAt = stat.modified;
    }

    DateTime? lastUpdatedAt;
    DateTime? metaGeoipAt;
    DateTime? metaGeositeAt;
    final metaFile =
        File('${rulesDir.path}${Platform.pathSeparator}ruleset_meta.json');
    if (await metaFile.exists()) {
      try {
        final decoded =
            jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
        final raw = decoded['lastUpdatedAt']?.toString();
        if (raw != null) lastUpdatedAt = DateTime.tryParse(raw);
        final rawGeoip = decoded['geoipUpdatedAt']?.toString();
        if (rawGeoip != null) metaGeoipAt = DateTime.tryParse(rawGeoip);
        final rawGeosite = decoded['geositeUpdatedAt']?.toString();
        if (rawGeosite != null) metaGeositeAt = DateTime.tryParse(rawGeosite);
      } catch (_) {}
    }

    return RulesetStatusInfo(
      installedCount: count,
      totalCount: allRuleSetTags.length,
      lastUpdatedAt: lastUpdatedAt,
      geoipCount: geoipCount,
      geoipBytes: geoipBytes,
      geoipUpdatedAt: metaGeoipAt ?? lastUpdatedAt ?? geoipMtime,
      geositeCount: geositeCount,
      geositeBytes: geositeBytes,
      geositeUpdatedAt: metaGeositeAt ?? lastUpdatedAt ?? geositeMtime,
      cacheDbBytes: cacheDbBytes,
      cacheDbUpdatedAt: cacheDbUpdatedAt,
    );
  }

  /// Verifies that [bytes] is a genuine sing-box binary `.srs` rule-set:
  /// 3-byte magic header `"SRS"`, supported version byte `1..16`, and intact zlib payload.
  static bool isValidSrsBytes(List<int> bytes) {
    if (bytes.length < 12) return false;
    if (bytes[0] != 0x53 || bytes[1] != 0x52 || bytes[2] != 0x53) {
      return false;
    }
    final version = bytes[3];
    if (version < 1 || version > 16) return false;
    try {
      final decompressed = zlib.decode(bytes.sublist(4));
      return decompressed.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Atomically replaces [destFile] with [tmpFile] without ever leaving [destFile]
  /// missing on failure: attempts direct atomic rename first, falling back on Windows
  /// to `.bak` swap with automatic rollback if replacing [destFile] fails.
  static Future<void> replaceRulesetFileSafely(
    File tmpFile,
    File destFile,
  ) async {
    try {
      await tmpFile.rename(destFile.path);
      return;
    } on FileSystemException {
      final bakFile = File('${destFile.path}.bak');
      final hadDest = await destFile.exists();
      if (hadDest) {
        if (await bakFile.exists()) {
          try {
            await bakFile.delete();
          } catch (_) {}
        }
        await destFile.rename(bakFile.path);
      }
      try {
        await tmpFile.rename(destFile.path);
      } catch (_) {
        if (hadDest && !await destFile.exists() && await bakFile.exists()) {
          try {
            await bakFile.rename(destFile.path);
          } catch (_) {}
        }
        rethrow;
      }
      if (await bakFile.exists()) {
        try {
          await bakFile.delete();
        } catch (_) {}
      }
    }
  }

  /// Safely deletes `cache.db` (sing-box routing & FakeIP cache) to reclaim space.
  static Future<bool> clearCacheDb() async {
    final supportDir = await getApplicationSupportDirectory();
    final cacheFile =
        File('${supportDir.path}${Platform.pathSeparator}cache.db');
    if (!await cacheFile.exists()) return true;
    try {
      await cacheFile.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Downloads fresh MetaCubeX `.srs` binary rule-sets concurrently (6 workers) with
  /// atomic temp-file swap so partial network drops never corrupt existing offline rulesets.
  /// Pass [tagPrefix] (e.g. `'geoip-'` or `'geosite-'`) to refresh only one category.
  static Future<({RulesetPaths paths, int succeeded, int failed})>
      updateAllOnline({
    String? tagPrefix,
    int? localProxyPort,
    void Function(RulesetUpdateProgress progress)? onProgress,
  }) async {
    final supportDir = await getApplicationSupportDirectory();
    final rulesDir = await _rulesDir();
    final targetTags = (tagPrefix == null || tagPrefix.isEmpty)
        ? allRuleSetTags
        : allRuleSetTags.where((t) => t.startsWith(tagPrefix)).toList();
    final total = targetTags.length;
    var completed = 0;
    var succeeded = 0;
    var failed = 0;

    final queue = Queue<String>.from(targetTags);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 10);
    if (localProxyPort != null && localProxyPort > 0) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$localProxyPort';
    }

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final tag = queue.removeFirst();
        final url = remoteUrlForTag(tag);
        final destFile =
            File('${rulesDir.path}${Platform.pathSeparator}$tag.srs');
        final tmpFile =
            File('${rulesDir.path}${Platform.pathSeparator}$tag.srs.tmp');
        try {
          final req = await client.getUrl(Uri.parse(url));
          req.headers.set(HttpHeaders.userAgentHeader, 'AXIOM-RulesetUpdater');
          final resp = await req.close().timeout(const Duration(seconds: 25));
          if (resp.statusCode != 200) {
            await resp.drain<void>();
            throw HttpException('HTTP ${resp.statusCode}');
          }
          final bytes = <int>[];
          await for (final chunk in resp) {
            bytes.addAll(chunk);
          }
          if (!isValidSrsBytes(bytes)) {
            throw const FormatException('Invalid .srs binary payload');
          }
          await tmpFile.writeAsBytes(bytes, flush: true);
          await replaceRulesetFileSafely(tmpFile, destFile);
          succeeded++;
        } catch (_) {
          failed++;
          if (await tmpFile.exists()) {
            try {
              await tmpFile.delete();
            } catch (_) {}
          }
        } finally {
          completed++;
          onProgress?.call(
            RulesetUpdateProgress(
              total: total,
              completed: completed,
              succeeded: succeeded,
              failed: failed,
            ),
          );
        }
      }
    }

    try {
      await Future.wait([for (int i = 0; i < 6; i++) worker()]);
    } finally {
      client.close(force: true);
    }

    if (succeeded > 0) {
      AxiomCoreFfi.instance.clearSrsCache();
      final metaFile =
          File('${rulesDir.path}${Platform.pathSeparator}ruleset_meta.json');
      Map<String, dynamic> prev = {};
      if (await metaFile.exists()) {
        try {
          prev = Map<String, dynamic>.from(
            jsonDecode(await metaFile.readAsString()) as Map,
          );
        } catch (_) {}
      }
      final nowIso = DateTime.now().toIso8601String();
      prev['lastUpdatedAt'] = nowIso;
      if (tagPrefix == null || tagPrefix.isEmpty || tagPrefix == 'geoip-') {
        prev['geoipUpdatedAt'] = nowIso;
      }
      if (tagPrefix == null || tagPrefix.isEmpty || tagPrefix == 'geosite-') {
        prev['geositeUpdatedAt'] = nowIso;
      }
      prev['succeeded'] = succeeded;
      prev['failed'] = failed;
      await metaFile.writeAsString(jsonEncode(prev), flush: true);
    }

    final resolved = <String, String>{};
    for (final tag in allRuleSetTags) {
      final f = File('${rulesDir.path}${Platform.pathSeparator}$tag.srs');
      if (await f.exists() && await f.length() >= 16) {
        resolved[tag] = f.path;
      }
    }

    return (
      paths: RulesetPaths(
        pathsByTag: resolved,
        cacheDbPath: '${supportDir.path}${Platform.pathSeparator}cache.db',
      ),
      succeeded: succeeded,
      failed: failed,
    );
  }
}
