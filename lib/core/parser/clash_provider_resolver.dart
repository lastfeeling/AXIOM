import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:yaml/yaml.dart';

import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/subscription_group.dart';
import 'clash_yaml_parser.dart';
import 'subscription_parser.dart';

/// Resolves external Clash / Mihomo `proxy-providers` and `rule-providers` into a
/// self-contained Clash YAML document so both Node List Mode and Full Profile Mode
/// compile instantaneously and work offline after subscription refresh.
class ClashProviderResolver {
  static final RegExp _providerSectionRegex = RegExp(
    r'(?:^|\n)\s*(?:proxy-providers|rule-providers)\s*:',
    caseSensitive: false,
  );

  /// Fast pre-check avoiding YAML AST parsing when no external providers exist.
  static bool hasExternalProviders(String rawText) {
    if (rawText.isEmpty || rawText.trimLeft().startsWith('{')) return false;
    return _providerSectionRegex.hasMatch(rawText);
  }

  /// Fetches HTTP(S) `proxy-providers` and `rule-providers` referenced by [yamlText],
  /// expands `proxy-groups` (`use:`, `include-all:`, `filter:`, `exclude-filter:`),
  /// and embeds pre-compiled rule-provider match maps under `x-axiom-rule-providers`.
  ///
  /// Never throws on individual provider network failures; degrades gracefully to any
  /// providers that succeeded plus built-in `.srs` rule-set fallbacks.
  static Future<String> resolveYamlProviders(
    String yamlText, {
    String userAgent = kDefaultSubscriptionUserAgent,
    int? localProxyPort,
    bool requireProxy = false,
    Duration perRequestTimeout = const Duration(seconds: 12),
    Future<String?> Function(String url)? customFetcher,
  }) async {
    if (!hasExternalProviders(yamlText)) return yamlText;
    if (requireProxy &&
        customFetcher == null &&
        (localProxyPort == null || localProxyPort <= 0)) {
      return yamlText;
    }

    final dynamic decoded;
    try {
      decoded = loadYaml(yamlText);
    } catch (_) {
      return yamlText;
    }
    if (decoded is! YamlMap) return yamlText;

    final root = _yamlToPlainMap(decoded);

    // 1. Resolve `proxy-providers`
    final rawProxyProviders =
        root['proxy-providers'] ?? root['proxy_providers'];
    final providerProxiesByName = <String, List<Map<String, dynamic>>>{};

    if (rawProxyProviders is Map && rawProxyProviders.isNotEmpty) {
      final entries = rawProxyProviders.entries.take(20).toList();
      final fetchedPayloads = await _fetchBoundedBatch(
        urls: [
          for (final e in entries)
            if (e.value is Map)
              ((e.value as Map)['url']?.toString().trim() ?? '')
            else
              '',
        ],
        userAgent: userAgent,
        localProxyPort: localProxyPort,
        requireProxy: requireProxy,
        timeout: perRequestTimeout,
        customFetcher: customFetcher,
      );

      final existingProxies = <Map<String, dynamic>>[];
      if (root['proxies'] is List) {
        for (final item in root['proxies'] as List) {
          if (item is Map) {
            existingProxies.add(Map<String, dynamic>.from(item));
          }
        }
      }
      final usedProxyNames = <String>{
        for (final p in existingProxies)
          if (p['name'] != null) p['name'].toString().trim(),
      };

      for (int i = 0; i < entries.length; i++) {
        final providerName = entries[i].key.toString().trim();
        final spec = entries[i].value;
        if (providerName.isEmpty || spec is! Map) continue;
        final body = fetchedPayloads[i];
        if (body == null || body.trim().isEmpty) continue;

        final parsedMaps = _parseProviderProxyMaps(body);
        if (parsedMaps.isEmpty) continue;

        final filterStr = spec['filter']?.toString().trim() ?? '';
        final excludeStr = (spec['exclude-filter'] ?? spec['exclude_filter'])
                ?.toString()
                .trim() ??
            '';
        final overrideMap =
            spec['override'] is Map ? spec['override'] as Map : null;
        final addPrefix = (overrideMap?['additional-prefix'] ??
                    overrideMap?['additional_prefix'])
                ?.toString() ??
            '';
        final addSuffix = (overrideMap?['additional-suffix'] ??
                    overrideMap?['additional_suffix'])
                ?.toString() ??
            '';

        final resolvedForProvider = <Map<String, dynamic>>[];
        for (final rawProxy in parsedMaps) {
          final origName = rawProxy['name']?.toString().trim() ?? '';
          if (origName.isEmpty) continue;
          if (!_matchesFilter(origName, filterStr, excludeStr)) continue;

          var nextName = '$addPrefix$origName$addSuffix'.trim();
          if (usedProxyNames.contains(nextName)) {
            var idx = 2;
            while (usedProxyNames.contains('$nextName ($idx)')) {
              idx++;
            }
            nextName = '$nextName ($idx)';
          }
          usedProxyNames.add(nextName);
          final cloned = Map<String, dynamic>.from(rawProxy)..['name'] = nextName;
          resolvedForProvider.add(cloned);
          existingProxies.add(cloned);
        }

        if (resolvedForProvider.isNotEmpty) {
          providerProxiesByName[providerName] = resolvedForProvider;
        }
      }

      if (providerProxiesByName.isNotEmpty) {
        root['proxies'] = existingProxies;
        _expandProxyGroups(root, existingProxies, providerProxiesByName);
      }
    } else if (root['proxies'] is List && root['proxy-groups'] is List) {
      // Expand `include-all` + `filter` even when no external proxy-providers were needed
      final existingProxies = <Map<String, dynamic>>[
        for (final item in root['proxies'] as List)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
      _expandProxyGroups(root, existingProxies, const {});
    }

    // 2. Resolve external non-SRS `rule-providers` referenced by `rules`
    final rawRuleProviders = root['rule-providers'] ?? root['rule_providers'];
    final rawRules = root['rules'];
    if (rawRuleProviders is Map &&
        rawRuleProviders.isNotEmpty &&
        rawRules is List) {
      final referencedProviders = <String>{};
      for (final r in rawRules) {
        final line = r?.toString().trim() ?? '';
        if (line.isEmpty || line.startsWith('#')) continue;
        final parts = line.split(',');
        if (parts.length >= 3 && parts[0].trim().toUpperCase() == 'RULE-SET') {
          referencedProviders.add(parts[1].trim());
        }
      }

      final candidates = <({String key, Map<dynamic, dynamic> spec, String url})>[];
      for (final entry in rawRuleProviders.entries) {
        final key = entry.key.toString().trim();
        if (!referencedProviders.any(
          (ref) => ref.toLowerCase() == key.toLowerCase(),
        )) {
          continue;
        }
        final spec = entry.value;
        if (spec is! Map) continue;
        final url = spec['url']?.toString().trim() ?? '';
        if (!url.startsWith('http://') && !url.startsWith('https://')) continue;
        // Native `.srs` binary rule-sets are handled directly by sing-box remote rule_set
        if (url.toLowerCase().endsWith('.srs')) continue;
        candidates.add((key: key, spec: spec, url: url));
        if (candidates.length >= 24) break;
      }

      if (candidates.isNotEmpty) {
        final fetchedRules = await _fetchBoundedBatch(
          urls: [for (final c in candidates) c.url],
          userAgent: userAgent,
          localProxyPort: localProxyPort,
          requireProxy: requireProxy,
          timeout: perRequestTimeout,
          customFetcher: customFetcher,
          maxBytesPerItem: 2 * 1024 * 1024,
        );

        final resolvedRuleMap = <String, List<Map<String, dynamic>>>{};
        for (int i = 0; i < candidates.length; i++) {
          final body = fetchedRules[i];
          if (body == null || body.trim().isEmpty) continue;
          final c = candidates[i];
          final behavior =
              c.spec['behavior']?.toString().trim().toLowerCase() ?? 'classical';
          final format =
              c.spec['format']?.toString().trim().toLowerCase() ?? 'yaml';
          final compiled = parseRuleProviderPayload(
            body,
            behavior: behavior,
            format: format,
          );
          if (compiled.isNotEmpty) {
            resolvedRuleMap[c.key.toLowerCase()] = compiled;
          }
        }

        if (resolvedRuleMap.isNotEmpty) {
          root['x-axiom-rule-providers'] = resolvedRuleMap;
        }
      }
    }

    if (providerProxiesByName.isEmpty &&
        !root.containsKey('x-axiom-rule-providers')) {
      return yamlText;
    }

    return json2CompatibleYaml(root);
  }

  /// Expands `use:`, `include-all:`, `filter:`, and `exclude-filter:` inside `proxy-groups`
  /// into explicit `proxies:` lists so offline structure inspection and `sing-box` compilation
  /// see the complete resolved membership.
  static void _expandProxyGroups(
    Map<String, dynamic> root,
    List<Map<String, dynamic>> allProxies,
    Map<String, List<Map<String, dynamic>>> providerProxiesByName,
  ) {
    final rawGroups = root['proxy-groups'];
    if (rawGroups is! List) return;

    final patchedGroups = <dynamic>[];
    for (final g in rawGroups) {
      if (g is! Map) {
        patchedGroups.add(g);
        continue;
      }
      final gMap = Map<String, dynamic>.from(g);
      final filterStr = gMap['filter']?.toString().trim() ?? '';
      final excludeStr = (gMap['exclude-filter'] ?? gMap['exclude_filter'])
              ?.toString()
              .trim() ??
          '';
      final includeAll = gMap['include-all'] == true ||
          gMap['include-all-proxies'] == true ||
          gMap['include_all'] == true;
      final useList = gMap['use'] is List
          ? (gMap['use'] as List).map((e) => e.toString().trim()).toList()
          : const <String>[];

      if (!includeAll && useList.isEmpty && filterStr.isEmpty && excludeStr.isEmpty) {
        patchedGroups.add(gMap);
        continue;
      }

      final members = <String>[];
      final seen = <String>{};
      void addMember(String m) {
        final t = m.trim();
        if (t.isNotEmpty && seen.add(t)) {
          members.add(t);
        }
      }

      // Preserve explicit static `proxies:` entries first (e.g. `Auto`, `DIRECT`)
      if (gMap['proxies'] is List) {
        for (final p in gMap['proxies'] as List) {
          final name = p?.toString().trim() ?? '';
          if (name.isEmpty) continue;
          addMember(name);
        }
      }

      // Expand `use:` providers
      for (final provName in useList) {
        final provList = providerProxiesByName[provName] ??
            providerProxiesByName.entries
                .where((e) => e.key.toLowerCase() == provName.toLowerCase())
                .map((e) => e.value)
                .firstOrNull;
        if (provList == null) continue;
        for (final p in provList) {
          final pName = p['name']?.toString().trim() ?? '';
          if (pName.isNotEmpty && _matchesFilter(pName, filterStr, excludeStr)) {
            addMember(pName);
          }
        }
      }

      // Expand `include-all: true`
      if (includeAll) {
        for (final p in allProxies) {
          final pName = p['name']?.toString().trim() ?? '';
          if (pName.isNotEmpty && _matchesFilter(pName, filterStr, excludeStr)) {
            addMember(pName);
          }
        }
      }

      if (members.isNotEmpty) {
        gMap['proxies'] = members;
      }
      patchedGroups.add(gMap);
    }
    root['proxy-groups'] = patchedGroups;
  }

  static List<Map<String, dynamic>> _parseProviderProxyMaps(String rawBody) {
    final trimmed = rawBody.replaceFirst('\uFEFF', '').trim();
    if (trimmed.isEmpty) return const [];

    // 1. Try Clash YAML `proxies:` directly to preserve every raw Clash field
    if (RegExp(r'(?:^|\n)\s*proxies\s*:', caseSensitive: false)
        .hasMatch(trimmed)) {
      try {
        final doc = loadYaml(trimmed);
        if (doc is YamlMap && doc['proxies'] is YamlList) {
          final list = <Map<String, dynamic>>[];
          for (final item in doc['proxies'] as YamlList) {
            if (item is YamlMap) {
              // Validate through ClashYamlParser so unsupported types are skipped cleanly
              final parsed = ClashYamlParser.parse(
                json2CompatibleYaml({'proxies': [_yamlToPlainMap(item)]}),
              );
              if (parsed != null && parsed.nodes.isNotEmpty) {
                list.add(_yamlToPlainMap(item));
              }
            }
          }
          if (list.isNotEmpty) return list;
        }
      } catch (_) {}
    }

    // 2. Fallback: URI lines or Base64 subscription payload -> ProxyNode -> Clash Map
    final parsed = SubscriptionParser.parseContent(trimmed, groupId: '_prov');
    if (parsed.nodes.isEmpty) return const [];
    return [for (final n in parsed.nodes) proxyNodeToClashMap(n)];
  }

  /// Converts a [ProxyNode] back into a standard Clash Meta proxy map.
  static Map<String, dynamic> proxyNodeToClashMap(ProxyNode n) {
    final m = <String, dynamic>{
      'name': n.name,
      'type': switch (n.protocol) {
        ProxyProtocol.shadowsocks => 'ss',
        ProxyProtocol.socks => 'socks5',
        _ => n.protocol.singBoxType,
      },
      'server': n.server,
      'port': n.port,
    };

    switch (n.protocol) {
      case ProxyProtocol.vless:
        m['uuid'] = n.uuid;
        m['udp'] = true;
        if (n.flow.isNotEmpty) m['flow'] = n.flow;
      case ProxyProtocol.vmess:
        m['uuid'] = n.uuid;
        m['alterId'] = n.alterId;
        m['cipher'] = n.method.isEmpty ? 'auto' : n.method;
        m['udp'] = true;
      case ProxyProtocol.trojan:
        m['password'] = n.password;
        m['udp'] = true;
      case ProxyProtocol.shadowsocks:
        m['cipher'] = n.method.isEmpty ? 'aes-256-gcm' : n.method;
        m['password'] = n.password;
        m['udp'] = true;
        if (n.plugin.isNotEmpty) m['plugin'] = n.plugin;
        if (n.pluginOpts.isNotEmpty) m['plugin-opts'] = n.pluginOpts;
      case ProxyProtocol.hysteria2:
        m['password'] = n.password;
        if (n.upMbps != null) m['up'] = '${n.upMbps} Mbps';
        if (n.downMbps != null) m['down'] = '${n.downMbps} Mbps';
        if (n.obfsType.isNotEmpty) m['obfs'] = n.obfsType;
        if (n.obfsPassword.isNotEmpty) m['obfs-password'] = n.obfsPassword;
        if (n.serverPorts.isNotEmpty) m['ports'] = n.serverPorts;
        if (n.hopIntervalSec != null) m['hop-interval'] = n.hopIntervalSec;
      case ProxyProtocol.tuic:
        m['uuid'] = n.uuid;
        m['password'] = n.password;
        m['congestion-controller'] = n.congestionControl;
        m['udp-relay-mode'] = n.udpRelayMode;
      case ProxyProtocol.anytls:
        m['password'] = n.password;
        if (n.idleSessionCheckInterval != null) {
          m['idle-session-check-interval'] = n.idleSessionCheckInterval;
        }
        if (n.idleSessionTimeout != null) {
          m['idle-session-timeout'] = n.idleSessionTimeout;
        }
        if (n.minIdleSession != null) {
          m['min-idle-session'] = n.minIdleSession;
        }
      case ProxyProtocol.tsubasa:
        m['password'] = n.password;
        m['fec'] = n.tsubasaFec;
        m['look'] = n.tsubasaLook.isEmpty ? 'none' : n.tsubasaLook;
        if (n.tsubasaLookName.isNotEmpty) {
          m['look-name'] = n.tsubasaLookName;
        }
        if (n.tsubasaObfs) m['obfs'] = true;
        m['paths'] = n.tsubasaPaths;
        if (n.hopIntervalSec != null) m['hop'] = '${n.hopIntervalSec}s';
        m['udp'] = true;
      case ProxyProtocol.wireguard:
        m['private-key'] = n.wgPrivateKey;
        m['public-key'] = n.wgPublicKey;
        if (n.wgPreSharedKey.isNotEmpty) {
          m['pre-shared-key'] = n.wgPreSharedKey;
        }
        if (n.wgLocalAddresses.isNotEmpty) {
          m['address'] = n.wgLocalAddresses;
        }
        if (n.wgReserved.length == 3) {
          m['reserved'] = n.wgReserved;
        }
        if (n.wgMtu != null) {
          m['mtu'] = n.wgMtu;
        }
        m['udp'] = true;
      case ProxyProtocol.socks:
      case ProxyProtocol.http:
        if (n.username.isNotEmpty) m['username'] = n.username;
        if (n.password.isNotEmpty) m['password'] = n.password;
    }

    if (n.transport != TransportType.tcp) {
      m['network'] = switch (n.transport) {
        TransportType.ws => 'ws',
        TransportType.grpc => 'grpc',
        TransportType.httpUpgrade => 'httpupgrade',
        TransportType.http => 'h2',
        TransportType.tcp => 'tcp',
      };
      if (n.transport == TransportType.ws) {
        m['ws-opts'] = {
          if (n.path.isNotEmpty) 'path': n.path,
          if (n.host.isNotEmpty || n.headers.isNotEmpty)
            'headers': {
              ...n.headers,
              if (n.host.isNotEmpty) 'Host': n.host,
            },
        };
      } else if (n.transport == TransportType.grpc) {
        m['grpc-opts'] = {
          if (n.serviceName.isNotEmpty) 'grpc-service-name': n.serviceName,
        };
      } else if (n.transport == TransportType.http) {
        m['h2-opts'] = {
          if (n.path.isNotEmpty) 'path': n.path,
          if (n.host.isNotEmpty) 'host': [n.host],
        };
      }
    }

    if (n.tls != TlsSecurityType.none) {
      m['tls'] = true;
      if (n.sni.isNotEmpty) {
        m['servername'] = n.sni;
        m['sni'] = n.sni;
      }
      if (n.alpn.isNotEmpty) m['alpn'] = n.alpn;
      if (n.fingerprint.isNotEmpty) m['client-fingerprint'] = n.fingerprint;
      if (n.allowInsecure) m['skip-cert-verify'] = true;
      if (n.tls == TlsSecurityType.reality && n.realityPublicKey.isNotEmpty) {
        m['reality-opts'] = {
          'public-key': n.realityPublicKey,
          if (n.realityShortId.isNotEmpty) 'short-id': n.realityShortId,
        };
      }
      if (n.tlsFragment) m['tls-fragment'] = true;
      if (n.tlsRecordFragment) m['tls-record-fragment'] = true;
      if (n.echEnabled) {
        m['ech-opts'] = {
          'enable': true,
          if (n.echConfig.isNotEmpty) 'config': n.echConfig,
        };
      }
    }

    return m;
  }

  /// Parses a Clash `rule-provider` document (`yaml` or `text`, `domain` / `ipcidr` / `classical`)
  /// into compact sing-box headless match maps (preserving exact OR semantics across condition groups).
  static List<Map<String, dynamic>> parseRuleProviderPayload(
    String rawBody, {
    required String behavior,
    String format = 'yaml',
    int maxEntries = 4000,
  }) {
    final lines = <String>[];
    final trimmed = rawBody.replaceFirst('\uFEFF', '').trim();
    if (trimmed.isEmpty) return const [];

    bool parsedAsYaml = false;
    if (format != 'text' &&
        RegExp(r'(?:^|\n)\s*payload\s*:', caseSensitive: false)
            .hasMatch(trimmed)) {
      try {
        final doc = loadYaml(trimmed);
        if (doc is YamlMap && doc['payload'] is YamlList) {
          parsedAsYaml = true;
          for (final item in doc['payload'] as YamlList) {
            final s = item?.toString().trim() ?? '';
            if (s.isNotEmpty && !s.startsWith('#')) {
              lines.add(s);
              if (lines.length >= maxEntries) break;
            }
          }
        }
      } catch (_) {}
    }

    if (!parsedAsYaml) {
      for (final rawLine in const LineSplitter().convert(trimmed)) {
        var s = rawLine.trim();
        if (s.isEmpty || s.startsWith('#') || s.startsWith('//')) continue;
        if (s.toLowerCase() == 'payload:') continue;
        if (s.startsWith('- ')) s = s.substring(2).trim();
        if ((s.startsWith("'") && s.endsWith("'")) ||
            (s.startsWith('"') && s.endsWith('"'))) {
          if (s.length >= 2) s = s.substring(1, s.length - 1).trim();
        }
        if (s.isNotEmpty) {
          lines.add(s);
          if (lines.length >= maxEntries) break;
        }
      }
    }

    if (lines.isEmpty) return const [];

    final domains = <String>[];
    final suffixes = <String>[];
    final keywords = <String>[];
    final regexes = <String>[];
    final ipCidrs = <String>[];
    final ports = <int>[];
    final portRanges = <String>[];
    final processNames = <String>[];

    void ingestDomainPattern(String pattern) {
      final p = pattern.trim().toLowerCase();
      if (p.isEmpty) return;
      if (p.startsWith('+.')) {
        final suf = p.substring(2).trim();
        if (suf.isNotEmpty) suffixes.add(suf);
      } else if (p.startsWith('.')) {
        final suf = p.substring(1).trim();
        if (suf.isNotEmpty) suffixes.add(suf);
      } else if (p.contains('*')) {
        final escaped = RegExp.escape(p).replaceAll(r'\*', r'[^.]+');
        regexes.add('^$escaped\$');
      } else {
        domains.add(p);
      }
    }

    void ingestIpCidr(String rawIp) {
      final p = rawIp.trim();
      if (p.isEmpty) return;
      if (p.contains('/')) {
        ipCidrs.add(p);
      } else if (p.contains(':')) {
        ipCidrs.add('$p/128');
      } else if (RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(p)) {
        ipCidrs.add('$p/32');
      }
    }

    final normBehavior = behavior.toLowerCase().trim();
    for (final entry in lines) {
      if (normBehavior == 'domain') {
        ingestDomainPattern(entry);
      } else if (normBehavior == 'ipcidr') {
        ingestIpCidr(entry.split(',').first);
      } else {
        // classical (or auto-detect plain domain / CIDR fallback)
        if (!entry.contains(',')) {
          if (entry.contains('/') ||
              RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(entry)) {
            ingestIpCidr(entry);
          } else {
            ingestDomainPattern(entry);
          }
          continue;
        }
        final parts = entry.split(',').map((e) => e.trim()).toList();
        if (parts.length < 2) continue;
        final rType = parts[0].toUpperCase();
        final val = parts[1];
        if (val.isEmpty) continue;
        switch (rType) {
          case 'DOMAIN':
            domains.add(val.toLowerCase());
          case 'DOMAIN-SUFFIX':
            suffixes.add(
              val.startsWith('.') ? val.substring(1).toLowerCase() : val.toLowerCase(),
            );
          case 'DOMAIN-KEYWORD':
            keywords.add(val.toLowerCase());
          case 'DOMAIN-REGEX':
            regexes.add(val);
          case 'IP-CIDR':
          case 'IP-CIDR6':
            ingestIpCidr(val);
          case 'DST-PORT':
            final p = int.tryParse(val);
            if (p != null && p > 0 && p <= 65535) {
              ports.add(p);
            } else if (val.contains('-') || val.contains(':')) {
              portRanges.add(val.replaceAll('-', ':'));
            }
          case 'PROCESS-NAME':
            processNames.add(val);
        }
      }
    }

    final out = <Map<String, dynamic>>[];
    if (domains.isNotEmpty ||
        suffixes.isNotEmpty ||
        keywords.isNotEmpty ||
        regexes.isNotEmpty) {
      out.add({
        if (domains.isNotEmpty) 'domain': domains.toSet().toList(),
        if (suffixes.isNotEmpty) 'domain_suffix': suffixes.toSet().toList(),
        if (keywords.isNotEmpty) 'domain_keyword': keywords.toSet().toList(),
        if (regexes.isNotEmpty) 'domain_regex': regexes.toSet().toList(),
      });
    }
    if (ipCidrs.isNotEmpty) {
      out.add({'ip_cidr': ipCidrs.toSet().toList()});
    }
    if (ports.isNotEmpty || portRanges.isNotEmpty) {
      out.add({
        if (ports.isNotEmpty) 'port': ports.toSet().toList(),
        if (portRanges.isNotEmpty) 'port_range': portRanges.toSet().toList(),
      });
    }
    if (processNames.isNotEmpty) {
      out.add({'process_name': processNames.toSet().toList()});
    }
    return out;
  }

  static bool matchesGroupFilter(
    String name, {
    String filter = '',
    String excludeFilter = '',
  }) =>
      _matchesFilter(name, filter, excludeFilter);

  static bool _matchesFilter(
    String name,
    String filterPattern,
    String excludePattern,
  ) {
    if (filterPattern.isNotEmpty) {
      final ok = _matchesClashRegex(name, filterPattern);
      if (!ok) return false;
    }
    if (excludePattern.isNotEmpty) {
      final excluded = _matchesClashRegex(name, excludePattern);
      if (excluded) return false;
    }
    return true;
  }

  static bool _matchesClashRegex(String input, String rawPattern) {
    // Support Go/PCRE inline `(?i)` prefix used ubiquitously in Clash YAMLs
    var pat = rawPattern.trim();
    var caseSensitive = true;
    if (pat.startsWith('(?i)')) {
      caseSensitive = false;
      pat = pat.substring(4);
    }
    // Clash sometimes joins multiple filters with backtick `` ` ``
    final subPatterns = pat.contains('`') ? pat.split('`') : [pat];
    for (var sp in subPatterns) {
      var subCs = caseSensitive;
      if (sp.startsWith('(?i)')) {
        subCs = false;
        sp = sp.substring(4);
      }
      if (sp.isEmpty) continue;
      try {
        if (RegExp(sp, caseSensitive: subCs).hasMatch(input)) {
          return true;
        }
      } catch (_) {
        if (input.toLowerCase().contains(sp.toLowerCase())) {
          return true;
        }
      }
    }
    return false;
  }

  /// Since JSON is a strict subset of YAML 1.2 (fully parsed by `package:yaml`),
  /// a YAML header comment + pretty flow mapping is valid, fast, unambiguous Clash YAML.
  static String json2CompatibleYaml(Map<String, dynamic> map) =>
      '# AXIOM Resolved Clash Profile\n${const JsonEncoder.withIndent('  ').convert(map)}';

  static Map<String, dynamic> _yamlToPlainMap(YamlMap map) {
    final result = <String, dynamic>{};
    for (final entry in map.entries) {
      result[entry.key.toString()] = _yamlToPlainValue(entry.value);
    }
    return result;
  }

  static dynamic _yamlToPlainValue(dynamic v) {
    if (v is YamlMap) return _yamlToPlainMap(v);
    if (v is YamlList) return [for (final item in v) _yamlToPlainValue(item)];
    return v;
  }

  static Future<List<String?>> _fetchBoundedBatch({
    required List<String> urls,
    required String userAgent,
    required int? localProxyPort,
    required bool requireProxy,
    required Duration timeout,
    required Future<String?> Function(String url)? customFetcher,
    int maxBytesPerItem = 10 * 1024 * 1024,
    int concurrency = 4,
  }) async {
    final results = List<String?>.filled(urls.length, null);
    int cursor = 0;

    Future<void> worker() async {
      while (true) {
        final idx = cursor++;
        if (idx >= urls.length) return;
        final url = urls[idx].trim();
        if (!url.startsWith('http://') && !url.startsWith('https://')) {
          continue;
        }
        if (customFetcher != null) {
          try {
            results[idx] = await customFetcher(url).timeout(timeout);
          } catch (_) {}
          continue;
        }
        results[idx] = await _fetchTextWithFallback(
          url: url,
          userAgent: userAgent,
          localProxyPort: localProxyPort,
          requireProxy: requireProxy,
          timeout: timeout,
          maxBytes: maxBytesPerItem,
        );
      }
    }

    await Future.wait([
      for (int w = 0; w < concurrency && w < urls.length; w++) worker(),
    ]);
    return results;
  }

  static Future<String?> _fetchTextWithFallback({
    required String url,
    required String userAgent,
    required int? localProxyPort,
    required bool requireProxy,
    required Duration timeout,
    required int maxBytes,
  }) async {
    if (localProxyPort != null && localProxyPort > 0) {
      final viaProxy = await _fetchSingle(
        url: url,
        userAgent: userAgent,
        proxyPort: localProxyPort,
        timeout: timeout,
        maxBytes: maxBytes,
      );
      if (viaProxy != null) return viaProxy;
      if (requireProxy) return null;
    } else if (requireProxy) {
      return null;
    }

    return _fetchSingle(
      url: url,
      userAgent: userAgent,
      proxyPort: null,
      timeout: timeout,
      maxBytes: maxBytes,
    );
  }

  static Future<String?> _fetchSingle({
    required String url,
    required String userAgent,
    required int? proxyPort,
    required Duration timeout,
    required int maxBytes,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return null;
    final primaryUa = userAgent.trim().isEmpty
        ? kDefaultSubscriptionUserAgent
        : userAgent.trim();
    const fallbackUserAgents = <String>[
      'mihomo/1.19.36',
      kDefaultSubscriptionUserAgent,
    ];
    final candidateUas = <String>[
      primaryUa,
      for (final ua in fallbackUserAgents)
        if (ua != primaryUa) ua,
    ];

    final client = HttpClient()..connectionTimeout = timeout;
    if (proxyPort != null && proxyPort > 0) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
    }
    try {
      for (final candidateUa in candidateUas) {
        final req = await client.getUrl(uri).timeout(timeout);
        req.headers.set(HttpHeaders.userAgentHeader, candidateUa);
        req.headers.set(HttpHeaders.acceptHeader, '*/*');
        final res = await req.close().timeout(timeout);
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final builder = BytesBuilder(copy: false);
          await for (final chunk in res.timeout(timeout)) {
            if (builder.length + chunk.length > maxBytes) return null;
            builder.add(chunk);
          }
          return utf8.decode(builder.takeBytes(), allowMalformed: true);
        }
        try {
          await res.drain<void>().timeout(const Duration(seconds: 2));
        } catch (_) {}
        if (res.statusCode != 422 && res.statusCode != 403) {
          return null;
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
