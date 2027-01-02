import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum AppLanguage {
  en,
  zh;

  Locale get locale => switch (this) {
        AppLanguage.en => const Locale('en', 'US'),
        AppLanguage.zh => const Locale('zh', 'CN'),
      };

  String get nativeLabel => switch (this) {
        AppLanguage.en => 'English',
        AppLanguage.zh => AppI18n.zhNativeLabel,
      };

  static AppLanguage fromString(String? value) {
    if (value == 'zh' || value == 'zh_CN' || value == 'zh-CN') {
      return AppLanguage.zh;
    }
    return AppLanguage.en;
  }
}

/// Pre-compiled localized pattern bundle loaded from `assets/l10n/node_matchers.json`
/// so regional grouping, info-node filtering, and tag extraction work on non-ASCII
/// subscription names regardless of active UI language.
class NodeMatcherBundle {
  const NodeMatcherBundle({
    this.regionAliases = const [],
    this.leadingStripAliases = const {},
    this.infoNodeRegex,
    this.trafficExtractRegex,
    this.resetDaysExtractRegex,
    this.expireDateExtractRegex,
    this.tagAliases = const {},
  });

  static const empty = NodeMatcherBundle();

  final List<(String, RegExp)> regionAliases;
  final Map<String, RegExp> leadingStripAliases;
  final RegExp? infoNodeRegex;
  final RegExp? trafficExtractRegex;
  final RegExp? resetDaysExtractRegex;
  final RegExp? expireDateExtractRegex;
  final Map<String, RegExp> tagAliases;

  static NodeMatcherBundle fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return empty;

    final regions = <(String, RegExp)>[];
    final rawRegions = decoded['regionAliases'];
    if (rawRegions is List) {
      for (final item in rawRegions) {
        if (item is! Map) continue;
        final code = item['code']?.toString().trim().toUpperCase() ?? '';
        final pat = item['pattern']?.toString().trim() ?? '';
        if (code.isNotEmpty && pat.isNotEmpty) {
          regions.add((code, RegExp(pat, caseSensitive: false)));
        }
      }
    }

    final strips = <String, RegExp>{};
    final rawStrips = decoded['leadingStripAliases'];
    if (rawStrips is Map) {
      rawStrips.forEach((k, v) {
        final code = k.toString().trim().toUpperCase();
        final pat = v?.toString().trim() ?? '';
        if (code.isNotEmpty && pat.isNotEmpty) {
          strips[code] = RegExp(pat, caseSensitive: false);
        }
      });
    }

    RegExp? compileOpt(Object? raw) {
      final s = raw?.toString().trim() ?? '';
      return s.isEmpty ? null : RegExp(s, caseSensitive: false);
    }

    final tags = <String, RegExp>{};
    final rawTags = decoded['tagAliases'];
    if (rawTags is Map) {
      rawTags.forEach((k, v) {
        final key = k.toString().trim();
        final pat = v?.toString().trim() ?? '';
        if (key.isNotEmpty && pat.isNotEmpty) {
          tags[key] = RegExp(pat, caseSensitive: false);
        }
      });
    }

    return NodeMatcherBundle(
      regionAliases: regions,
      leadingStripAliases: strips,
      infoNodeRegex: compileOpt(decoded['infoNodePattern']),
      trafficExtractRegex: compileOpt(decoded['trafficExtractPattern']),
      resetDaysExtractRegex: compileOpt(decoded['resetDaysExtractPattern']),
      expireDateExtractRegex: compileOpt(decoded['expireDateExtractPattern']),
      tagAliases: tags,
    );
  }
}

/// Lightweight, zero-overhead English-default localization registry.
///
/// - Default language is [AppLanguage.en], returning English source strings in O(1).
/// - When switched to [AppLanguage.zh], translates keys via `assets/l10n/zh.json`.
class AppI18n {
  AppI18n._();

  static AppLanguage _language = AppLanguage.en;
  static Map<String, String> _zh = const <String, String>{};
  static bool _loaded = false;
  static NodeMatcherBundle _nodeMatchers = NodeMatcherBundle.empty;
  static bool _nodeMatchersLoaded = false;

  static AppLanguage get language => _language;
  static bool get isZh => _language == AppLanguage.zh;
  static bool get isEn => _language == AppLanguage.en;

  static String get zhNativeLabel => _zh['__native_zh__'] ?? 'Chinese';

  static NodeMatcherBundle get nodeMatchers {
    if (!_nodeMatchersLoaded) {
      ensureNodeMatchersSyncForTests();
    }
    return _nodeMatchers;
  }

  static void setLanguage(AppLanguage next) {
    _language = next;
  }

  static Future<String> _loadAssetUtf8(String assetKey) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      final file = File(assetKey);
      if (file.existsSync()) {
        return file.readAsStringSync();
      }
    }
    final data = await rootBundle.load(assetKey);
    return utf8.decode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      allowMalformed: true,
    );
  }

  static Future<void> ensureLoaded() async {
    if (!_loaded || _zh.isEmpty) {
      var ok = false;
      try {
        final raw = await _loadAssetUtf8('assets/l10n/zh.json');
        loadFromJsonString(raw);
        ok = true;
      } catch (_) {
        // Fallback for standalone unit tests running without asset bundle binding.
      }
      if (!ok) {
        try {
          final file = File('assets/l10n/zh.json');
          if (file.existsSync()) {
            loadFromJsonString(file.readAsStringSync());
          }
        } catch (_) {}
      }
    }
    if (!_nodeMatchersLoaded) {
      var ok = false;
      try {
        final raw = await _loadAssetUtf8('assets/l10n/node_matchers.json');
        loadNodeMatchersFromJsonString(raw);
        ok = true;
      } catch (_) {
        // Fallback for standalone unit tests.
      }
      if (!ok) {
        ensureNodeMatchersSyncForTests();
      }
    }
  }

  static void ensureLoadedSyncForTests() {
    if (!_loaded || _zh.isEmpty) {
      try {
        final file = File('assets/l10n/zh.json');
        if (file.existsSync()) {
          loadFromJsonString(file.readAsStringSync());
        }
      } catch (_) {}
    }
    if (!_nodeMatchersLoaded) {
      ensureNodeMatchersSyncForTests();
    }
  }

  static void ensureNodeMatchersSyncForTests() {
    if (_nodeMatchersLoaded) return;
    try {
      final file = File('assets/l10n/node_matchers.json');
      if (file.existsSync()) {
        loadNodeMatchersFromJsonString(file.readAsStringSync());
      }
    } catch (_) {}
  }

  static void loadNodeMatchersFromJsonString(String rawJson) {
    _nodeMatchers = NodeMatcherBundle.fromJsonString(rawJson);
    _nodeMatchersLoaded = true;
  }

  static void loadFromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is Map) {
      _zh = <String, String>{
        for (final entry in decoded.entries)
          entry.key.toString(): entry.value.toString(),
      };
      _loaded = true;
    }
  }

  static String translate(String en) {
    if (_language == AppLanguage.en) return en;
    if (!_loaded) ensureLoadedSyncForTests();
    return _zh[en] ?? en;
  }

  static String translateArgs(String enTemplate, Map<String, Object?> args) {
    var out = translate(enTemplate);
    args.forEach((key, value) {
      out = out.replaceAll('{$key}', value?.toString() ?? '');
    });
    return out;
  }
}

/// Translates [en] into the active [AppLanguage] (returns [en] directly in English mode).
String tr(String en) => AppI18n.translate(en);

/// Translates [enTemplate] and interpolates `{placeholder}` arguments.
String trArgs(String enTemplate, Map<String, Object?> args) =>
    AppI18n.translateArgs(enTemplate, args);
