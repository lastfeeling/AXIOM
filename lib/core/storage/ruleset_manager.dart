import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../compiler/singbox_config_compiler.dart';

/// Extracts all 20 bundled binary `.srs` rule-set assets (curated from MetaCubeX/meta-rules-dat)
/// to local writable storage so sing-box runs full categorized routing 100% offline.
class RulesetManager {
  static const List<String> allRuleSetTags = [
    'geosite-category-ads-all',
    'geosite-category-ai-!cn',
    'geosite-openai',
    'geosite-anthropic',
    'geosite-telegram',
    'geoip-telegram',
    'geosite-youtube',
    'geosite-netflix',
    'geosite-disney',
    'geosite-spotify',
    'geosite-tiktok',
    'geosite-github',
    'geosite-google',
    'geosite-microsoft',
    'geosite-apple',
    'geosite-steam',
    'geosite-bilibili',
    'geosite-cn',
    'geoip-cn',
    'geosite-geolocation-!cn',
  ];

  static Future<RulesetPaths> ensureExtracted() async {
    final supportDir = await getApplicationSupportDirectory();
    final rulesDir =
        Directory('${supportDir.path}${Platform.pathSeparator}rulesets');
    if (!await rulesDir.exists()) {
      await rulesDir.create(recursive: true);
    }

    final resolved = <String, String>{};
    for (final tag in allRuleSetTags) {
      final fileName = '$tag.srs';
      final assetKey = 'assets/rulesets/$fileName';
      final outFile = File('${rulesDir.path}${Platform.pathSeparator}$fileName');
      if (!await outFile.exists() || await outFile.length() < 64) {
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
}
