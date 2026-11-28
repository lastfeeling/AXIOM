import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../compiler/singbox_config_compiler.dart';

/// Extracts bundled binary `.srs` rule-set assets to local writable storage
/// so sing-box can load them offline with zero remote download latency.
class RulesetManager {
  static const _bundledAssets = <String, String>{
    'geosite-cn.srs': 'assets/rulesets/geosite-cn.srs',
    'geosite-geolocation-!cn.srs': 'assets/rulesets/geosite-geolocation-!cn.srs',
    'geosite-category-ads-all.srs': 'assets/rulesets/geosite-category-ads-all.srs',
    'geoip-cn.srs': 'assets/rulesets/geoip-cn.srs',
  };

  static Future<RulesetPaths> ensureExtracted() async {
    final supportDir = await getApplicationSupportDirectory();
    final rulesDir =
        Directory('${supportDir.path}${Platform.pathSeparator}rulesets');
    if (!await rulesDir.exists()) {
      await rulesDir.create(recursive: true);
    }

    Future<String> extractOne(String fileName) async {
      final assetKey = _bundledAssets[fileName]!;
      final outFile =
          File('${rulesDir.path}${Platform.pathSeparator}$fileName');
      if (!await outFile.exists() || await outFile.length() < 64) {
        try {
          final data = await rootBundle.load(assetKey);
          await outFile.writeAsBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            flush: true,
          );
        } catch (_) {
          // If bundled asset wasn't generated yet, return empty path so compiler skips gracefully
          return '';
        }
      }
      return outFile.path;
    }

    final geositeCn = await extractOne('geosite-cn.srs');
    final geositeNotCn = await extractOne('geosite-geolocation-!cn.srs');
    final geositeAds = await extractOne('geosite-category-ads-all.srs');
    final geoipCn = await extractOne('geoip-cn.srs');
    final cacheDbPath =
        '${supportDir.path}${Platform.pathSeparator}cache.db';

    return RulesetPaths(
      geositeCn: geositeCn,
      geositeNotCn: geositeNotCn,
      geositeAds: geositeAds,
      geoipCn: geoipCn,
      cacheDbPath: cacheDbPath,
    );
  }
}
