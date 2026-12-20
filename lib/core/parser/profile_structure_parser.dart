import 'dart:convert';

import 'package:yaml/yaml.dart';

import '../../models/subscription_group.dart';
import '../l10n/app_i18n.dart';
import 'clash_provider_resolver.dart';

class StaticPolicyGroup {
  const StaticPolicyGroup({
    required this.name,
    required this.type,
    required this.members,
    required this.defaultMember,
    this.isSelectable = true,
  });

  final String name;
  final String type;
  final List<String> members;
  final String defaultMember;
  final bool isSelectable;
}

class StaticProfileRule {
  const StaticProfileRule({
    required this.type,
    required this.payload,
    required this.target,
  });

  final String type;
  final String payload;
  final String target;

  String get displayLine =>
      payload.isEmpty ? '$type → $target' : '$type, $payload → $target';
}

class ParsedProfileStructure {
  const ParsedProfileStructure({
    required this.policyGroups,
    required this.rules,
    required this.ruleCountByTarget,
  });

  final List<StaticPolicyGroup> policyGroups;
  final List<StaticProfileRule> rules;
  final Map<String, int> ruleCountByTarget;

  static const empty = ParsedProfileStructure(
    policyGroups: [],
    rules: [],
    ruleCountByTarget: {},
  );
}

/// Offline static inspector for Full Profile Mode (Clash YAML & sing-box JSON).
/// Allows inspecting policy groups & routing rules and pre-selecting outbounds BEFORE connecting.
class ProfileStructureParser {
  static final Map<
          int,
          ({
            String raw,
            RawProfileFormat? format,
            AppLanguage lang,
            ParsedProfileStructure parsed,
          })>
      _cache = {};
  static const int _maxCacheEntries = 12;

  static ParsedProfileStructure parse(SubscriptionGroup group) {
    final raw = group.rawContent;
    if (raw == null || raw.isEmpty) return ParsedProfileStructure.empty;
    final content = raw.trim();
    if (content.isEmpty) return ParsedProfileStructure.empty;

    final lang = AppI18n.language;
    final key = Object.hash(
      group.id,
      group.rawFormat,
      lang,
      content.length,
      content.hashCode,
    );
    final hit = _cache[key];
    if (hit != null &&
        hit.format == group.rawFormat &&
        hit.lang == lang &&
        (identical(hit.raw, raw) || hit.raw == content)) {
      return hit.parsed;
    }

    final result = _parseUncached(group, content);
    if (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = (
      raw: raw,
      format: group.rawFormat,
      lang: lang,
      parsed: result,
    );
    return result;
  }

  static ParsedProfileStructure _parseUncached(
    SubscriptionGroup group,
    String content,
  ) {
    try {
      if (group.rawFormat == RawProfileFormat.clashYaml ||
          (!content.startsWith('{') &&
              (content.contains('proxy-groups:') || content.contains('rules:')))) {
        return _parseClashYaml(content);
      }
      if (group.rawFormat == RawProfileFormat.singBoxJson ||
          content.startsWith('{')) {
        return _parseSingBoxJson(content);
      }
    } catch (_) {
      return ParsedProfileStructure.empty;
    }
    return ParsedProfileStructure.empty;
  }

  static ParsedProfileStructure _parseClashYaml(String yamlText) {
    final doc = loadYaml(yamlText);
    if (doc is! YamlMap) return ParsedProfileStructure.empty;

    final allProxyNames = <String>[];
    final rawTopProxies = doc['proxies'];
    if (rawTopProxies is YamlList) {
      for (final p in rawTopProxies) {
        if (p is YamlMap && p['name'] != null) {
          final n = p['name'].toString().trim();
          if (n.isNotEmpty) allProxyNames.add(n);
        }
      }
    }

    final groups = <StaticPolicyGroup>[];
    final rawGroups = doc['proxy-groups'];
    if (rawGroups is YamlList) {
      for (final g in rawGroups) {
        if (g is! YamlMap) continue;
        final name = g['name']?.toString().trim() ?? '';
        final type = g['type']?.toString().trim() ?? 'select';
        if (name.isEmpty) continue;
        final rawProxies = g['proxies'];
        final includeAll = g['include-all'] == true ||
            g['include-all-proxies'] == true ||
            g['include_all'] == true;
        final filterStr = g['filter']?.toString().trim() ?? '';
        final excludeStr =
            (g['exclude-filter'] ?? g['exclude_filter'])?.toString().trim() ??
                '';

        final members = <String>[];
        if (rawProxies is YamlList) {
          for (final e in rawProxies) {
            final m = e.toString().trim();
            if (m.isNotEmpty && !members.contains(m)) members.add(m);
          }
        }
        if (includeAll) {
          for (final pName in allProxyNames) {
            if (!members.contains(pName) &&
                ClashProviderResolver.matchesGroupFilter(
                  pName,
                  filter: filterStr,
                  excludeFilter: excludeStr,
                )) {
              members.add(pName);
            }
          }
        }
        if (members.isEmpty) continue;
        groups.add(
          StaticPolicyGroup(
            name: name,
            type: type,
            members: members,
            defaultMember: members.first,
            isSelectable: type.toLowerCase() == 'select',
          ),
        );
      }
    }

    final rules = <StaticProfileRule>[];
    final countByTarget = <String, int>{};
    final rawRules = doc['rules'];
    if (rawRules is YamlList) {
      for (final r in rawRules) {
        final line = r.toString().trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final parts = line.split(',').map((e) => e.trim()).toList();
        if (parts.length < 2) continue;
        final type = parts[0];
        String payload;
        String target;
        if (type.toUpperCase() == 'MATCH' || type.toUpperCase() == 'FINAL') {
          payload = tr('Fallback Match');
          target = parts[1];
        } else if (parts.length >= 3) {
          payload = parts[1];
          target = parts[2];
        } else {
          continue;
        }
        rules.add(StaticProfileRule(type: type, payload: payload, target: target));
        countByTarget[target] = (countByTarget[target] ?? 0) + 1;
      }
    }

    return ParsedProfileStructure(
      policyGroups: groups,
      rules: rules,
      ruleCountByTarget: countByTarget,
    );
  }

  static ParsedProfileStructure _parseSingBoxJson(String jsonText) {
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map<String, dynamic>) return ParsedProfileStructure.empty;

    final groups = <StaticPolicyGroup>[];
    final rawOutbounds = decoded['outbounds'];
    if (rawOutbounds is List) {
      for (final item in rawOutbounds) {
        if (item is! Map) continue;
        final type = item['type']?.toString().toLowerCase() ?? '';
        if (type != 'selector' && type != 'urltest') continue;
        final tag = item['tag']?.toString() ?? '';
        final outList = item['outbounds'];
        if (tag.isEmpty || outList is! List) continue;
        final members = outList.map((e) => e.toString()).toList();
        if (members.isEmpty) continue;
        final def = item['default']?.toString();
        groups.add(
          StaticPolicyGroup(
            name: tag,
            type: type,
            members: members,
            defaultMember:
                (def != null && members.contains(def)) ? def : members.first,
            isSelectable: type == 'selector',
          ),
        );
      }
    }

    final rules = <StaticProfileRule>[];
    final countByTarget = <String, int>{};
    final route = decoded['route'];
    if (route is Map) {
      final rawRules = route['rules'];
      if (rawRules is List) {
        for (final r in rawRules) {
          if (r is! Map) continue;
          final target =
              r['outbound']?.toString() ?? r['action']?.toString() ?? 'route';
          if (target == 'sniff' || target == 'hijack-dns') continue;

          String type = 'RULE';
          String payload = '';
          if (r['rule_set'] != null) {
            type = 'RULE-SET';
            payload = _flattenValue(r['rule_set']);
          } else if (r['domain_suffix'] != null) {
            type = 'DOMAIN-SUFFIX';
            payload = _flattenValue(r['domain_suffix']);
          } else if (r['domain'] != null) {
            type = 'DOMAIN';
            payload = _flattenValue(r['domain']);
          } else if (r['domain_keyword'] != null) {
            type = 'DOMAIN-KEYWORD';
            payload = _flattenValue(r['domain_keyword']);
          } else if (r['ip_cidr'] != null) {
            type = 'IP-CIDR';
            payload = _flattenValue(r['ip_cidr']);
          } else if (r['package_name'] != null) {
            type = 'PACKAGE';
            payload = _flattenValue(r['package_name']);
          } else if (r['process_name'] != null) {
            type = 'PROCESS';
            payload = _flattenValue(r['process_name']);
          } else if (r['ip_is_private'] == true) {
            type = 'GEOIP';
            payload = 'PRIVATE/LAN';
          }
          rules.add(StaticProfileRule(type: type, payload: payload, target: target));
          countByTarget[target] = (countByTarget[target] ?? 0) + 1;
        }
      }
      final finalOut = route['final']?.toString();
      if (finalOut != null && finalOut.isNotEmpty) {
        rules.add(
          StaticProfileRule(
            type: 'FINAL',
            payload: tr('Default Fallback'),
            target: finalOut,
          ),
        );
        countByTarget[finalOut] = (countByTarget[finalOut] ?? 0) + 1;
      }
    }

    return ParsedProfileStructure(
      policyGroups: groups,
      rules: rules,
      ruleCountByTarget: countByTarget,
    );
  }

  static String _flattenValue(dynamic val) {
    if (val is List) return val.map((e) => e.toString()).join(', ');
    return val.toString();
  }
}
