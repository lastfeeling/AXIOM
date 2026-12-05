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

/// Lightweight, zero-overhead English-default localization registry.
///
/// - Default language is [AppLanguage.en], returning English source strings in O(1).
/// - When switched to [AppLanguage.zh], translates keys via `assets/l10n/zh.json`.
class AppI18n {
  AppI18n._();

  static AppLanguage _language = AppLanguage.en;
  static Map<String, String> _zh = const <String, String>{};
  static bool _loaded = false;

  static AppLanguage get language => _language;
  static bool get isZh => _language == AppLanguage.zh;
  static bool get isEn => _language == AppLanguage.en;

  static String get zhNativeLabel => _zh['__native_zh__'] ?? 'Chinese';

  static void setLanguage(AppLanguage next) {
    _language = next;
  }

  static Future<void> ensureLoaded() async {
    if (_loaded && _zh.isNotEmpty) return;
    try {
      final raw = await rootBundle.loadString('assets/l10n/zh.json');
      loadFromJsonString(raw);
      return;
    } catch (_) {
      // Fallback for standalone unit tests running without asset bundle binding.
    }
    try {
      final file = File('assets/l10n/zh.json');
      if (file.existsSync()) {
        loadFromJsonString(file.readAsStringSync());
      }
    } catch (_) {}
  }

  static void ensureLoadedSyncForTests() {
    if (_loaded && _zh.isNotEmpty) return;
    try {
      final file = File('assets/l10n/zh.json');
      if (file.existsSync()) {
        loadFromJsonString(file.readAsStringSync());
      }
    } catch (_) {}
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
