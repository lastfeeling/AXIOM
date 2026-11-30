import 'package:yaml/yaml.dart';

import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../parser/clash_yaml_parser.dart';
import 'singbox_config_compiler.dart';

/// Compiles a complete Clash / Mihomo YAML profile (preserving `proxy-groups`, `rules`,
/// `RULE-SET` mappings, Telegram DC CIDRs, AND applying user's offline `selectedGroupOverrides`)
/// into a modern sing-box v1.14+ config.
class FullClashProfileCompiler {
  static CompiledSingBoxConfig compile({
    required String yamlText,
    required RoutingAndDnsConfig routing,
    required AppSettings settings,
    required RulesetPaths rulesetPaths,
    required String clashSecret,
    required bool includeTun,
    required bool isAndroid,
    Map<String, String> selectedGroupOverrides = const {},
    List<ProxyNode> extraChainedNodes = const [],
    Map<String, ProxyNode> allNodesById = const {},
  }) {
    final doc = loadYaml(yamlText);
    if (doc is! YamlMap) {
      throw const FormatException('无效的 Clash YAML 配置文件');
    }

    final parsed = ClashYamlParser.parse(yamlText, groupId: 'clash_profile');
    final nodes = parsed?.nodes ?? const <ProxyNode>[];
    if (nodes.isEmpty) {
      throw const FormatException('Clash 配置档中未找到任何可用代理节点');
    }

    final byId = {for (final n in nodes) n.id: n};
    final validOutboundTags = <String>{'DIRECT', 'REJECT'};
    final emittedNodeTags = <String>{};
    final nodeOutbounds = <Map<String, dynamic>>[];

    for (final node in nodes) {
      if (node.name.isEmpty || emittedNodeTags.contains(node.name)) continue;
      final out = SingBoxConfigCompiler.compileNodeOutbound(node, byId);
      out['tag'] = node.name;
      nodeOutbounds.add(out);
      emittedNodeTags.add(node.name);
      validOutboundTags.add(node.name);
    }

    // Inject user-created chained nodes belonging to this Full Profile group
    // (along with any external relay dependencies from other groups).
    final extraChainedTags = <String>[];
    final emittedExternalById = <String, String>{};
    if (extraChainedNodes.isNotEmpty) {
      final lookupById = <String, ProxyNode>{
        ...byId,
        ...allNodesById,
        for (final n in extraChainedNodes) n.id: n,
      };

      String? ensureOutbound(ProxyNode node, Set<String> visiting) {
        if (visiting.contains(node.id)) return null;
        if (emittedExternalById.containsKey(node.id)) {
          return emittedExternalById[node.id];
        }
        if (!node.isChained && emittedNodeTags.contains(node.name)) {
          return node.name;
        }
        if (node.server.trim().isEmpty ||
            node.port <= 0 ||
            node.port > 65535) {
          return null;
        }

        visiting.add(node.id);
        String? resolvedRelayTag;
        if (node.isChained) {
          final relay = lookupById[node.detourNodeId];
          if (relay != null) {
            resolvedRelayTag = ensureOutbound(relay, visiting);
          }
        }
        visiting.remove(node.id);

        final desiredTag = node.name.trim().isNotEmpty ? node.name.trim() : node.tag;
        final outTag =
            emittedNodeTags.contains(desiredTag) ? node.tag : desiredTag;
        if (emittedNodeTags.contains(outTag)) return outTag;

        final out = SingBoxConfigCompiler.compileNodeOutbound(node, lookupById);
        out['tag'] = outTag;
        if (resolvedRelayTag != null && resolvedRelayTag.isNotEmpty) {
          out['detour'] = resolvedRelayTag;
        } else {
          out.remove('detour');
        }
        nodeOutbounds.add(out);
        emittedNodeTags.add(outTag);
        validOutboundTags.add(outTag);
        emittedExternalById[node.id] = outTag;
        return outTag;
      }

      for (final chained in extraChainedNodes) {
        if (!chained.isChained) continue;
        final tag = ensureOutbound(chained, <String>{});
        if (tag != null && !extraChainedTags.contains(tag)) {
          extraChainedTags.add(tag);
        }
      }
    }

    final rawGroups = doc['proxy-groups'];
    final groupOutbounds = <Map<String, dynamic>>[];
    final groupNames = <String>[];
    if (rawGroups is YamlList) {
      for (final g in rawGroups) {
        if (g is YamlMap && g['name'] != null) {
          final name = g['name'].toString().trim();
          if (name.isNotEmpty) {
            validOutboundTags.add(name);
            groupNames.add(name);
          }
        }
      }

      for (final g in rawGroups) {
        if (g is! YamlMap) continue;
        final name = g['name']?.toString().trim() ?? '';
        final type = g['type']?.toString().toLowerCase().trim() ?? 'select';
        final rawProxies = g['proxies'];
        if (name.isEmpty || rawProxies is! YamlList) continue;

        final members = <String>[];
        for (final p in rawProxies) {
          final memberName = p.toString().trim();
          if (memberName == 'DIRECT') {
            members.add('direct');
          } else if (memberName == 'REJECT') {
            continue;
          } else if (validOutboundTags.contains(memberName) &&
              memberName != name) {
            members.add(memberName);
          }
        }
        if (type != 'url-test' &&
            type != 'fallback' &&
            type != 'load-balance') {
          for (final chainedTag in extraChainedTags) {
            if (chainedTag != name && !members.contains(chainedTag)) {
              members.add(chainedTag);
            }
          }
        }
        if (members.isEmpty) continue;

        if (type == 'url-test' || type == 'fallback' || type == 'load-balance') {
          groupOutbounds.add({
            'type': 'urltest',
            'tag': name,
            'outbounds': members,
            'url': g['url']?.toString() ?? settings.urlTestUrl,
            'interval': '${(g['interval'] as num?)?.toInt() ?? 300}s',
            'tolerance': (g['tolerance'] as num?)?.toInt() ?? 50,
          });
        } else {
          final rawOverride = selectedGroupOverrides[name];
          final normalizedOverride =
              rawOverride == 'DIRECT' ? 'direct' : rawOverride;
          final defaultChoice = (normalizedOverride != null &&
                  members.contains(normalizedOverride))
              ? normalizedOverride
              : members.first;

          groupOutbounds.add({
            'type': 'selector',
            'tag': name,
            'outbounds': members,
            'default': defaultChoice,
          });
        }
      }
    }

    final primaryTag =
        groupNames.isNotEmpty ? groupNames.first : nodes.first.name;
    final telegramGroupTag = groupNames.firstWhere(
      (g) {
        final low = g.toLowerCase();
        return low.contains('telegram') ||
            low.contains('电报') ||
            low == 'tg' ||
            low.contains('tg ') ||
            low.contains('讯息');
      },
      orElse: () => primaryTag,
    );

    final outbounds = <Map<String, dynamic>>[
      ...groupOutbounds,
      ...nodeOutbounds,
      {'type': 'direct', 'tag': 'direct'},
    ];

    final routeRules = <Map<String, dynamic>>[
      if (routing.sniffEnabled) {'action': 'sniff', 'timeout': '100ms'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      {'ip_is_private': true, 'outbound': 'direct'},
    ];

    final neededRuleSets = <String>{};
    bool hasExplicitTelegramRule = false;
    String finalOutbound = primaryTag;
    final rawRules = doc['rules'];

    void addResolvedRule(
      Map<String, dynamic> matchMap, {
      required bool isReject,
      required String resolvedOut,
    }) {
      final copy = Map<String, dynamic>.from(matchMap);
      if (isReject) {
        copy['action'] = 'reject';
      } else {
        copy['outbound'] = resolvedOut;
      }
      routeRules.add(copy);
    }

    if (rawRules is YamlList) {
      for (final rawRule in rawRules) {
        final line = rawRule.toString().trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final parts = line.split(',').map((e) => e.trim()).toList();
        if (parts.length < 2) continue;

        final ruleType = parts[0].toUpperCase();
        if (ruleType == 'MATCH' || ruleType == 'FINAL') {
          final target = parts[1];
          finalOutbound = _resolveTarget(target, validOutboundTags, primaryTag);
          continue;
        }
        if (parts.length < 3) continue;
        final payload = parts[1];
        final target = parts[2];

        final isReject = target.toUpperCase() == 'REJECT' ||
            target.toUpperCase() == 'REJECT-DROP';
        final resolvedOut =
            _resolveTarget(target, validOutboundTags, primaryTag);

        switch (ruleType) {
          case 'DOMAIN':
            addResolvedRule(
              {'domain': [payload]},
              isReject: isReject,
              resolvedOut: resolvedOut,
            );
          case 'DOMAIN-SUFFIX':
            if (payload.toLowerCase().contains('telegram') ||
                payload.toLowerCase() == 't.me') {
              hasExplicitTelegramRule = true;
            }
            addResolvedRule(
              {'domain_suffix': [payload]},
              isReject: isReject,
              resolvedOut: resolvedOut,
            );
          case 'DOMAIN-KEYWORD':
            if (payload.toLowerCase().contains('telegram')) {
              hasExplicitTelegramRule = true;
            }
            addResolvedRule(
              {'domain_keyword': [payload]},
              isReject: isReject,
              resolvedOut: resolvedOut,
            );
          case 'IP-CIDR':
          case 'IP-CIDR6':
            if (payload.startsWith('91.108.') ||
                payload.startsWith('149.154.')) {
              hasExplicitTelegramRule = true;
            }
            addResolvedRule(
              {'ip_cidr': [payload]},
              isReject: isReject,
              resolvedOut: resolvedOut,
            );
          case 'DST-PORT':
            final p = int.tryParse(payload);
            if (p != null) {
              addResolvedRule(
                {'port': [p]},
                isReject: isReject,
                resolvedOut: resolvedOut,
              );
            }
          case 'PROCESS-NAME':
            addResolvedRule(
              {'process_name': [payload]},
              isReject: isReject,
              resolvedOut: resolvedOut,
            );
          case 'GEOIP':
            final geoKey = payload.toLowerCase();
            if (geoKey == 'telegram') {
              hasExplicitTelegramRule = true;
              addResolvedRule(
                {'ip_cidr': SingBoxConfigCompiler.telegramCidrs},
                isReject: isReject,
                resolvedOut: resolvedOut,
              );
            }
            if (geoKey == 'lan' || geoKey == 'private') {
              addResolvedRule(
                {'ip_is_private': true},
                isReject: isReject,
                resolvedOut: resolvedOut,
              );
            } else {
              final tag = 'geoip-$geoKey';
              if (rulesetPaths.has(tag)) {
                neededRuleSets.add(tag);
                addResolvedRule(
                  {'rule_set': [tag]},
                  isReject: isReject,
                  resolvedOut: resolvedOut,
                );
              }
            }
          case 'GEOSITE':
            final gsKey = payload.toLowerCase();
            if (gsKey == 'telegram') {
              hasExplicitTelegramRule = true;
            }
            final tag = 'geosite-$gsKey';
            if (rulesetPaths.has(tag)) {
              neededRuleSets.add(tag);
              addResolvedRule(
                {'rule_set': [tag]},
                isReject: isReject,
                resolvedOut: resolvedOut,
              );
            }
          case 'RULE-SET':
            final low = payload.toLowerCase();
            if (low.contains('telegram') || low == 'tg' || low.contains('tgcidr')) {
              hasExplicitTelegramRule = true;
              addResolvedRule(
                {'ip_cidr': SingBoxConfigCompiler.telegramCidrs},
                isReject: isReject,
                resolvedOut: resolvedOut,
              );
              addResolvedRule(
                {'domain_suffix': SingBoxConfigCompiler.telegramDomains},
                isReject: isReject,
                resolvedOut: resolvedOut,
              );
              if (isAndroid) {
                addResolvedRule(
                  {'package_name': SingBoxConfigCompiler.telegramAndroidPackages},
                  isReject: isReject,
                  resolvedOut: resolvedOut,
                );
              }
            }
            if (low == 'lan' || low == 'lancidr' || low == 'private') {
              addResolvedRule(
                {'ip_is_private': true},
                isReject: isReject,
                resolvedOut: resolvedOut,
              );
              continue;
            }
            final mappedTags = _mapRuleProviderToBundledSrs(low)
                .where(rulesetPaths.has)
                .toList();
            if (mappedTags.isNotEmpty) {
              neededRuleSets.addAll(mappedTags);
              addResolvedRule(
                {'rule_set': mappedTags},
                isReject: isReject,
                resolvedOut: resolvedOut,
              );
            }
        }
      }
    }

    // Guarantee Telegram connectivity even if the Clash profile used custom unmapped RULE-SETs
    // or omitted Telegram IPv6 CIDRs!
    if (!hasExplicitTelegramRule) {
      routeRules.insert(
        routeRules.length > 3 ? 3 : routeRules.length,
        {
          'ip_cidr': SingBoxConfigCompiler.telegramCidrs,
          'outbound': telegramGroupTag,
        },
      );
      routeRules.insert(
        routeRules.length > 4 ? 4 : routeRules.length,
        {
          'domain_suffix': SingBoxConfigCompiler.telegramDomains,
          'outbound': telegramGroupTag,
        },
      );
      if (isAndroid) {
        routeRules.insert(
          routeRules.length > 5 ? 5 : routeRules.length,
          {
            'package_name': SingBoxConfigCompiler.telegramAndroidPackages,
            'outbound': telegramGroupTag,
          },
        );
      }
    } else if (isAndroid) {
      // Even when IPv4 CIDRs were present in the Clash YAML, many older Clash YAMLs omit
      // Telegram IPv6 CIDRs (`2001:b28:f23f::/48`, `2001:67c:4e8::/48`); ensure they never hit DIRECT!
      routeRules.add({
        'ip_cidr': SingBoxConfigCompiler.telegramCidrs,
        'outbound': telegramGroupTag,
      });
    }

    // Always load geosite-cn for DNS splitting if available so domestic domains never leak to remote DNS
    if (rulesetPaths.has('geosite-cn')) {
      neededRuleSets.add('geosite-cn');
    }

    final ruleSets = <Map<String, dynamic>>[
      for (final tag in neededRuleSets)
        if (rulesetPaths.pathFor(tag) != null)
          {
            'tag': tag,
            'type': 'local',
            'format': 'binary',
            'path': rulesetPaths.pathFor(tag)!,
          },
    ];

    final effectiveMtu = isAndroid
        ? ((settings.tunMtu >= 1280 && settings.tunMtu <= 1500)
            ? settings.tunMtu
            : 1400)
        : settings.tunMtu;
    final effectiveStack = isAndroid ? 'gvisor' : settings.tunStack.singBoxValue;

    final inbounds = <Map<String, dynamic>>[
      {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': settings.allowLan ? '0.0.0.0' : '127.0.0.1',
        'listen_port': settings.mixedPort,
      },
      if (includeTun)
        {
          'type': 'tun',
          'tag': 'tun-in',
          'address': [
            '172.19.0.1/30',
            if (routing.ipv6Enabled || isAndroid) 'fdfe:dcba:9876::1/126',
          ],
          'mtu': effectiveMtu,
          'auto_route': true,
          'strict_route': settings.strictRoute,
          'stack': effectiveStack,
          if (isAndroid &&
              routing.perAppConfig.mode == PerAppProxyMode.allowSelected &&
              routing.perAppConfig.packages.isNotEmpty)
            'include_package': routing.perAppConfig.packages,
          if (isAndroid &&
              routing.perAppConfig.mode == PerAppProxyMode.bypassSelected &&
              routing.perAppConfig.packages.isNotEmpty)
            'exclude_package': routing.perAppConfig.packages,
        },
    ];

    final directEndpoint = routing.directDnsServer.trim();
    final useAndroidLocalDirect = isAndroid &&
        !directEndpoint.startsWith('https://') &&
        !directEndpoint.startsWith('tls://');

    final config = <String, dynamic>{
      'log': {'level': settings.logLevel, 'timestamp': true},
      'dns': {
        'servers': [
          if (useAndroidLocalDirect)
            {'tag': 'dns_direct', 'type': 'local'}
          else
            {
              'tag': 'dns_direct',
              'type': 'udp',
              'server': routing.directDnsServer,
              'server_port': 53,
            },
          {
            'tag': 'dns_remote',
            'type': 'https',
            'server': routing.remoteDnsServer.startsWith('https://')
                ? (Uri.tryParse(routing.remoteDnsServer)?.host ?? '1.1.1.1')
                : routing.remoteDnsServer,
            'detour': primaryTag,
          },
          if (routing.dnsMode == DnsMode.fakeIp)
            {
              'tag': 'dns_fakeip',
              'type': 'fakeip',
              'inet4_range': routing.fakeIpIpv4Range,
              if (routing.ipv6Enabled) 'inet6_range': routing.fakeIpIpv6Range,
            },
        ],
        'rules': [
          if (neededRuleSets.contains('geosite-cn'))
            {
              'rule_set': ['geosite-cn'],
              'action': 'route',
              'server': 'dns_direct',
            },
          if (routing.dnsMode == DnsMode.fakeIp)
            {
              'query_type': ['A', 'AAAA'],
              'action': 'route',
              'server': 'dns_fakeip',
            },
        ],
        'final': 'dns_remote',
        'strategy': routing.ipv6Enabled ? 'prefer_ipv4' : 'ipv4_only',
      },
      'inbounds': inbounds,
      'outbounds': outbounds,
      'route': {
        'auto_detect_interface': true,
        'default_domain_resolver': 'dns_direct',
        if (ruleSets.isNotEmpty) 'rule_set': ruleSets,
        'rules': routeRules,
        'final': finalOutbound,
      },
      'experimental': {
        'clash_api': {
          'external_controller': '127.0.0.1:${settings.clashApiPort}',
          'secret': clashSecret,
        },
        'cache_file': {
          'enabled': true,
          'path': rulesetPaths.cacheDbPath,
          'store_fakeip': routing.dnsMode == DnsMode.fakeIp,
        },
      },
    };

    return CompiledSingBoxConfig(
      configMap: config,
      clashSecret: clashSecret,
      clashApiPort: settings.clashApiPort,
      mixedPort: settings.mixedPort,
    );
  }

  static List<String> _mapRuleProviderToBundledSrs(String low) {
    if (low.contains('telegram') || low == 'tg' || low.contains('tgcidr')) {
      return const ['geosite-telegram', 'geoip-telegram'];
    }
    if (low.contains('openai') ||
        low.contains('chatgpt') ||
        low.contains('claude') ||
        low.contains('anthropic') ||
        low == 'ai' ||
        low.contains('ai_') ||
        low.contains('ai-')) {
      return const ['geosite-openai', 'geosite-anthropic'];
    }
    if (low.contains('gemini')) {
      return const ['geosite-google-gemini'];
    }
    if (low.contains('youtube')) {
      return const ['geosite-youtube'];
    }
    if (low.contains('netflix')) {
      return const ['geosite-netflix', 'geoip-netflix'];
    }
    if (low.contains('disney')) {
      return const ['geosite-disney'];
    }
    if (low.contains('spotify')) {
      return const ['geosite-spotify'];
    }
    if (low.contains('tiktok') || low.contains('bytedance')) {
      return const ['geosite-tiktok'];
    }
    if (low.contains('bilibili') || low.contains('bili')) {
      return const ['geosite-bilibili'];
    }
    if (low.contains('github') || low.contains('git')) {
      return const ['geosite-github'];
    }
    if (low.contains('google')) {
      return const ['geosite-google', 'geoip-google'];
    }
    if (low.contains('apple') || low.contains('icloud')) {
      return const ['geosite-apple'];
    }
    if (low.contains('microsoft') || low.contains('onedrive')) {
      return const ['geosite-microsoft'];
    }
    if (low.contains('steam') || low.contains('game')) {
      return const ['geosite-steam'];
    }
    if (low.contains('reject') ||
        low.contains('advertising') ||
        low == 'ad' ||
        low.contains('adblock') ||
        low.contains('ban') ||
        low.contains('privacy')) {
      return const ['geosite-category-ads-all'];
    }
    if (low == 'cncidr' || low == 'chinaip') {
      return const ['geoip-cn'];
    }
    if (low == 'cn' ||
        low == 'china' ||
        low == 'chinadomain' ||
        low == 'direct' ||
        low == 'applications') {
      return const ['geosite-cn', 'geoip-cn'];
    }
    if (low == 'proxy' ||
        low == 'gfw' ||
        low.contains('greatfire') ||
        low.contains('tld-not-cn')) {
      return const ['geosite-geolocation-!cn'];
    }
    return const [];
  }

  static String _resolveTarget(
    String target,
    Set<String> validTags,
    String fallback,
  ) {
    final trimmed = target.trim();
    if (trimmed.toUpperCase() == 'DIRECT') return 'direct';
    if (validTags.contains(trimmed)) return trimmed;
    return fallback;
  }
}
