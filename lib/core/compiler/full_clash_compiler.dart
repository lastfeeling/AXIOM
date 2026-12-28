import 'package:yaml/yaml.dart';

import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../l10n/app_i18n.dart';
import '../parser/clash_provider_resolver.dart';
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
    int probePort = 0,
  }) {
    final doc = loadYaml(yamlText);
    if (doc is! YamlMap) {
      throw FormatException(tr('Invalid Clash YAML profile'));
    }

    final parsed = ClashYamlParser.parse(yamlText, groupId: 'clash_profile');
    final nodes = parsed?.nodes ?? const <ProxyNode>[];
    if (nodes.isEmpty) {
      throw FormatException(tr('No valid proxy nodes found in Clash profile'));
    }

    final byId = {for (final n in nodes) n.id: n};
    final validOutboundTags = <String>{'DIRECT', 'REJECT'};
    final emittedNodeTags = <String>{};
    final nodeOutbounds = <Map<String, dynamic>>[];
    final nodeEndpoints = <Map<String, dynamic>>[];

    for (final node in nodes) {
      if (node.name.isEmpty || emittedNodeTags.contains(node.name)) continue;
      if (SingBoxConfigCompiler.isEndpointNode(node)) {
        final ep = SingBoxConfigCompiler.compileWireGuardEndpoint(node, byId);
        ep['tag'] = node.name;
        nodeEndpoints.add(ep);
      } else {
        final out = SingBoxConfigCompiler.compileNodeOutbound(node, byId);
        out['tag'] = node.name;
        nodeOutbounds.add(out);
      }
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

        final isEp = SingBoxConfigCompiler.isEndpointNode(node);
        final out = isEp
            ? SingBoxConfigCompiler.compileWireGuardEndpoint(node, lookupById)
            : SingBoxConfigCompiler.compileNodeOutbound(node, lookupById);
        out['tag'] = outTag;
        if (resolvedRelayTag != null && resolvedRelayTag.isNotEmpty) {
          out['detour'] = resolvedRelayTag;
        } else {
          out.remove('detour');
        }
        if (isEp) {
          nodeEndpoints.add(out);
        } else {
          nodeOutbounds.add(out);
        }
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
        if (name.isEmpty) continue;
        final rawProxies = g['proxies'];
        final includeAll = g['include-all'] == true ||
            g['include-all-proxies'] == true ||
            g['include_all'] == true;
        final filterStr = g['filter']?.toString().trim() ?? '';
        final excludeStr =
            (g['exclude-filter'] ?? g['exclude_filter'])?.toString().trim() ??
                '';
        if (rawProxies is! YamlList && !includeAll) continue;

        final members = <String>[];
        if (rawProxies is YamlList) {
          for (final p in rawProxies) {
            final memberName = p.toString().trim();
            if (memberName == 'DIRECT') {
              if (!members.contains('direct')) members.add('direct');
            } else if (memberName == 'REJECT') {
              continue;
            } else if (validOutboundTags.contains(memberName) &&
                memberName != name &&
                !members.contains(memberName)) {
              members.add(memberName);
            }
          }
        }
        if (includeAll) {
          for (final nodeTag in emittedNodeTags) {
            if (nodeTag != name &&
                !members.contains(nodeTag) &&
                ClashProviderResolver.matchesGroupFilter(
                  nodeTag,
                  filter: filterStr,
                  excludeFilter: excludeStr,
                )) {
              members.add(nodeTag);
            }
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
          final parsedInterval =
              num.tryParse('${g['interval'] ?? ''}')?.toInt() ?? 300;
          final parsedTolerance =
              num.tryParse('${g['tolerance'] ?? ''}')?.toInt() ?? 50;
          groupOutbounds.add({
            'type': 'urltest',
            'tag': name,
            'outbounds': members,
            'url': g['url']?.toString() ?? settings.urlTestUrl,
            'interval': '${parsedInterval.clamp(60, 86400)}s',
            'tolerance': parsedTolerance.clamp(1, 5000),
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
            low == 'tg' ||
            low.startsWith('tg ') ||
            low.contains(' tg') ||
            low.contains('msg');
      },
      orElse: () => primaryTag,
    );

    final outbounds = <Map<String, dynamic>>[
      ...groupOutbounds,
      ...nodeOutbounds,
      {'type': 'direct', 'tag': 'direct'},
    ];

    final tailscale = settings.tailscale;
    final hasTailscaleExitNode =
        tailscale.enabled && tailscale.normalizedExitNode.isNotEmpty;
    final allowLocalLan =
        !hasTailscaleExitNode || tailscale.exitNodeAllowLanAccess;
    if (tailscale.enabled) {
      nodeEndpoints.add(
        SingBoxConfigCompiler.compileTailscaleEndpoint(
          tailscale,
          isAndroid: isAndroid,
          detourTag: primaryTag,
        ),
      );
    }

    final routeRules = <Map<String, dynamic>>[
      if (routing.sniffEnabled) {'action': 'sniff', 'timeout': '100ms'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      if (probePort > 0)
        {
          'inbound': [SingBoxConfigCompiler.kProbeInboundTag],
          'outbound': hasTailscaleExitNode
              ? TailscaleConfig.kEndpointTag
              : primaryTag,
        },
      if (tailscale.enabled)
        ...SingBoxConfigCompiler.buildTailscaleTopRouteRules(tailscale),
      if (allowLocalLan) {'ip_is_private': true, 'outbound': 'direct'},
    ];

    final neededRuleSets = <String>{};
    final remoteRuleSetDefs = <Map<String, dynamic>>[];
    final registeredRemoteTags = <String>{};

    // Optional overlay: inject user's custom rules (incl. Windows .exe process rules
    // and Android package rules) + custom remote .srs rule-sets at the top of Full Profile!
    if (routing.applyCustomRulesToFullProfile) {
      for (final rule in routing.customRules) {
        if (!rule.enabled || rule.value.trim().isEmpty) continue;
        final compiled = SingBoxConfigCompiler.compileCustomRuleForFullProfile(
          rule: rule,
          primaryTag: primaryTag,
          validOutboundTags: validOutboundTags,
          allNodesById: allNodesById,
          rulesetPaths: rulesetPaths,
          usedRuleSetTags: neededRuleSets,
        );
        if (compiled != null) {
          routeRules.add(compiled);
        }
      }
      for (final rs in routing.customRemoteRuleSets) {
        final url = rs.url.trim();
        if (!rs.enabled ||
            (!url.startsWith('http://') && !url.startsWith('https://'))) {
          continue;
        }
        final tag =
            'remote_${rs.id.isNotEmpty ? rs.id : rs.tag.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}';
        if (registeredRemoteTags.add(tag)) {
          remoteRuleSetDefs.add({
            'tag': tag,
            'type': 'remote',
            'format': rs.format,
            'url': url,
            'download_detour': rs.downloadViaProxy ? primaryTag : 'direct',
            'update_interval': '1d',
          });
        }
        final ruleMap = <String, dynamic>{
          'rule_set': [tag],
        };
        switch (rs.action) {
          case RuleActionType.reject:
            ruleMap['action'] = 'reject';
          case RuleActionType.direct:
            ruleMap['outbound'] = 'direct';
          case RuleActionType.proxy:
            ruleMap['outbound'] = primaryTag;
          case RuleActionType.specificNode:
            final targetNode =
                rs.targetNodeId != null ? allNodesById[rs.targetNodeId] : null;
            final targetTag =
                targetNode != null && validOutboundTags.contains(targetNode.name)
                    ? targetNode.name
                    : primaryTag;
            ruleMap['outbound'] = targetTag;
        }
        routeRules.add(ruleMap);
      }
    }
    // Reject proxy-bound QUIC / UDP:443 after user custom rules while preserving domestic direct QUIC
    routeRules.addAll(
      SingBoxConfigCompiler.buildQuicBlockRules(
        routing: routing,
        rulesetPaths: rulesetPaths,
        usedRuleSetTags: neededRuleSets,
        forceBypassCn: true,
      ),
    );
    final preProfileRuleCount = routeRules.length;

    // Parse native Clash YAML `rule-providers` that already expose direct `.srs` binary URLs
    // and pre-resolved inline `x-axiom-rule-providers` match maps from ClashProviderResolver.
    final clashSrsProviderUrls = <String, String>{};
    final rawProviders = doc['rule-providers'];
    if (rawProviders is YamlMap) {
      for (final entry in rawProviders.entries) {
        final name = entry.key.toString().trim().toLowerCase();
        final val = entry.value;
        if (val is YamlMap) {
          final url = val['url']?.toString().trim() ?? '';
          if ((url.startsWith('http://') || url.startsWith('https://')) &&
              url.toLowerCase().endsWith('.srs')) {
            clashSrsProviderUrls[name] = url;
          }
        }
      }
    }
    final resolvedInlineRuleProviders =
        <String, List<Map<String, dynamic>>>{};
    final rawInlineProviders = doc['x-axiom-rule-providers'];
    if (rawInlineProviders is YamlMap) {
      for (final entry in rawInlineProviders.entries) {
        final key = entry.key.toString().trim().toLowerCase();
        final val = entry.value;
        if (val is YamlList) {
          final rulesList = <Map<String, dynamic>>[];
          for (final item in val) {
            if (item is YamlMap) {
              rulesList.add(_yamlToPlainMap(item));
            }
          }
          if (rulesList.isNotEmpty) {
            resolvedInlineRuleProviders[key] = rulesList;
          }
        }
      }
    }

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
          case 'DOMAIN-REGEX':
            addResolvedRule(
              {'domain_regex': [payload]},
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
            } else if (payload.contains('-') || payload.contains(':')) {
              addResolvedRule(
                {'port_range': [payload.replaceAll('-', ':')]},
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
          case 'PACKAGE-NAME':
            if (isAndroid) {
              addResolvedRule(
                {'package_name': [payload]},
                isReject: isReject,
                resolvedOut: resolvedOut,
              );
            }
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
            // 1. Prefer pre-resolved external `rule-providers` payload maps (YAML/text)
            final inlineRules = resolvedInlineRuleProviders[low];
            if (inlineRules != null && inlineRules.isNotEmpty) {
              for (final matchMap in inlineRules) {
                addResolvedRule(
                  matchMap,
                  isReject: isReject,
                  resolvedOut: resolvedOut,
                );
              }
              continue;
            }
            // 2. Prefer exact native remote `.srs` URL if declared in Clash YAML `rule-providers`
            final directSrsUrl = clashSrsProviderUrls[low];
            if (directSrsUrl != null) {
              final tag =
                  'clash_rs_${low.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}';
              if (registeredRemoteTags.add(tag)) {
                remoteRuleSetDefs.add({
                  'tag': tag,
                  'type': 'remote',
                  'format': 'binary',
                  'url': directSrsUrl,
                  'download_detour': primaryTag,
                  'update_interval': '1d',
                });
              }
              addResolvedRule(
                {'rule_set': [tag]},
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
    // or omitted Telegram IPv6 CIDRs (placed right after user override rules so user rules win)!
    if (!hasExplicitTelegramRule) {
      final insertBase = preProfileRuleCount.clamp(0, routeRules.length);
      final tgFallback = <Map<String, dynamic>>[
        {
          'ip_cidr': SingBoxConfigCompiler.telegramCidrs,
          'outbound': telegramGroupTag,
        },
        {
          'domain_suffix': SingBoxConfigCompiler.telegramDomains,
          'outbound': telegramGroupTag,
        },
        if (isAndroid)
          {
            'package_name': SingBoxConfigCompiler.telegramAndroidPackages,
            'outbound': telegramGroupTag,
          },
      ];
      routeRules.insertAll(insertBase, tgFallback);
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
      ...remoteRuleSetDefs,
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
      if (probePort > 0)
        {
          'type': 'mixed',
          'tag': SingBoxConfigCompiler.kProbeInboundTag,
          'listen': '127.0.0.1',
          'listen_port': probePort,
        },
      if (includeTun)
        {
          'type': 'tun',
          'tag': 'tun-in',
          'address': [
            '172.19.0.1/30',
            if (routing.ipv6Enabled) 'fdfe:dcba:9876::1/126',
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
    final hostsDns = routing.applyCustomRulesToFullProfile
        ? SingBoxConfigCompiler.buildCustomHostsDns(routing.customHosts)
        : null;

    final config = <String, dynamic>{
      'log': {
        'level': SingBoxConfigCompiler.effectiveLogLevel(settings),
        'timestamp': true,
      },
      'dns': {
        'servers': [
          if (hostsDns != null) hostsDns.server,
          if (tailscale.enabled) SingBoxConfigCompiler.buildTailscaleDnsServer(),
          if (useAndroidLocalDirect)
            {'tag': 'dns_direct', 'type': 'local'}
          else
            SingBoxConfigCompiler.buildDnsServerEntry(
              tag: 'dns_direct',
              endpoint: routing.directDnsServer,
              detour: null,
            ),
          SingBoxConfigCompiler.buildDnsServerEntry(
            tag: 'dns_remote',
            endpoint: routing.remoteDnsServer,
            detour: primaryTag,
            preferHttps: true,
          ),
          if (routing.dnsMode == DnsMode.fakeIp)
            {
              'tag': 'dns_fakeip',
              'type': 'fakeip',
              'inet4_range': routing.fakeIpIpv4Range,
              if (routing.ipv6Enabled) 'inet6_range': routing.fakeIpIpv6Range,
            },
        ],
        'rules': [
          if (hostsDns != null) hostsDns.rule,
          if (probePort > 0)
            {
              'inbound': [SingBoxConfigCompiler.kProbeInboundTag],
              'action': 'route',
              'server': 'dns_remote',
            },
          if (tailscale.enabled)
            SingBoxConfigCompiler.buildTailscaleDnsRule(tailscale),
          if (routing.dnsMode == DnsMode.fakeIp) ...[
            {
              'domain_suffix':
                  SingBoxConfigCompiler.fakeIpDirectBypassSuffixes,
              'action': 'route',
              'server': 'dns_direct',
            },
            {
              'domain': SingBoxConfigCompiler.domesticHttpDnsDomains,
              'action': 'route',
              'server': 'dns_direct',
            },
          ],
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
      if (nodeEndpoints.isNotEmpty) 'endpoints': nodeEndpoints,
      'inbounds': inbounds,
      'outbounds': outbounds,
      'route': {
        'auto_detect_interface': true,
        'default_domain_resolver': 'dns_direct',
        if (ruleSets.isNotEmpty) 'rule_set': ruleSets,
        'rules': routeRules,
        'final': hasTailscaleExitNode
            ? TailscaleConfig.kEndpointTag
            : finalOutbound,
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
      probePort: probePort,
    );
  }

  static List<String> _mapRuleProviderToBundledSrs(String low) {
    if (low.contains('telegram') || low == 'tg' || low.contains('tgcidr')) {
      return const ['geosite-telegram', 'geoip-telegram'];
    }
    if (low.contains('discord')) {
      return const ['geosite-discord'];
    }
    if (low.contains('whatsapp')) {
      return const ['geosite-whatsapp'];
    }
    if (low == 'line' || low.contains('line_')) {
      return const ['geosite-line'];
    }
    if (low.contains('twitter') || low == 'x') {
      return const ['geosite-twitter', 'geoip-twitter'];
    }
    if (low.contains('reddit')) {
      return const ['geosite-reddit'];
    }
    if (low.contains('instagram')) {
      return const ['geosite-instagram'];
    }
    if (low.contains('facebook') || low.contains('meta')) {
      return const ['geosite-facebook', 'geoip-facebook'];
    }
    if (low.contains('openai') || low.contains('chatgpt')) {
      return const ['geosite-openai'];
    }
    if (low.contains('claude') || low.contains('anthropic')) {
      return const ['geosite-anthropic'];
    }
    if (low.contains('gemini')) {
      return const ['geosite-google-gemini'];
    }
    if (low.contains('grok') || low == 'xai') {
      return const ['geosite-xai'];
    }
    if (low.contains('perplexity')) {
      return const ['geosite-perplexity'];
    }
    if (low.contains('cursor')) {
      return const ['geosite-cursor'];
    }
    if (low == 'ai' ||
        low.contains('ai_') ||
        low.contains('ai-') ||
        low.contains('aigc') ||
        low.contains('copilot')) {
      return const [
        'geosite-category-ai-!cn',
        'geosite-openai',
        'geosite-anthropic',
        'geosite-google-gemini',
        'geosite-xai',
        'geosite-perplexity',
      ];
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
    if (low.contains('hbo') || low == 'max') {
      return const ['geosite-hbo'];
    }
    if (low.contains('primevideo') || low.contains('prime_video')) {
      return const ['geosite-primevideo'];
    }
    if (low.contains('spotify')) {
      return const ['geosite-spotify'];
    }
    if (low.contains('twitch')) {
      return const ['geosite-twitch'];
    }
    if (low.contains('tiktok')) {
      return const ['geosite-tiktok'];
    }
    if (low.contains('bahamut') || low.contains('baha')) {
      return const ['geosite-bahamut'];
    }
    if (low.contains('pixiv')) {
      return const ['geosite-pixiv'];
    }
    if (low.contains('niconico')) {
      return const ['geosite-niconico'];
    }
    if (low.contains('bilibili') || low.contains('bili')) {
      return const ['geosite-bilibili'];
    }
    if (low.contains('douyin')) {
      return const ['geosite-douyin'];
    }
    if (low.contains('iqiyi')) {
      return const ['geosite-iqiyi'];
    }
    if (low.contains('youku')) {
      return const ['geosite-youku'];
    }
    if (low.contains('tencent')) {
      return const ['geosite-tencent'];
    }
    if (low.contains('alibaba') || low.contains('aliyun')) {
      return const ['geosite-alibaba'];
    }
    if (low.contains('netease')) {
      return const ['geosite-netease'];
    }
    if (low.contains('bytedance')) {
      return const ['geosite-bytedance'];
    }
    if (low.contains('github')) {
      return const ['geosite-github'];
    }
    if (low.contains('gitlab')) {
      return const ['geosite-gitlab'];
    }
    if (low.contains('docker')) {
      return const ['geosite-docker'];
    }
    if (low.contains('jetbrains')) {
      return const ['geosite-jetbrains'];
    }
    if (low.contains('cloudflare')) {
      return const ['geosite-cloudflare', 'geoip-cloudflare'];
    }
    if (low.contains('scholar')) {
      return low.contains('cn') && !low.contains('!cn')
          ? const ['geosite-category-scholar-cn']
          : const ['geosite-category-scholar-!cn'];
    }
    if (low.contains('google') && low.contains('cn')) {
      return const ['geosite-google@cn'];
    }
    if (low.contains('google')) {
      return const ['geosite-google', 'geoip-google'];
    }
    if (low.contains('apple') && low.contains('cn')) {
      return const ['geosite-apple-cn', 'geosite-apple@cn'];
    }
    if (low.contains('icloud')) {
      return const ['geosite-icloud'];
    }
    if (low.contains('apple')) {
      return const ['geosite-apple', 'geosite-icloud'];
    }
    if (low.contains('onedrive')) {
      return const ['geosite-onedrive'];
    }
    if (low.contains('bing')) {
      return const ['geosite-bing'];
    }
    if (low.contains('microsoft') && low.contains('cn')) {
      return const ['geosite-microsoft@cn'];
    }
    if (low.contains('microsoft')) {
      return const ['geosite-microsoft', 'geosite-onedrive', 'geosite-bing'];
    }
    if (low.contains('steamcn') || (low.contains('steam') && low.contains('cn'))) {
      return const ['geosite-steam@cn'];
    }
    if (low.contains('gamedownload') || low.contains('game-download')) {
      return const ['geosite-category-game-platforms-download'];
    }
    if (low.contains('steam')) {
      return const ['geosite-steam'];
    }
    if (low.contains('epic')) {
      return const ['geosite-epicgames'];
    }
    if (low.contains('playstation') || low.contains('psn')) {
      return const ['geosite-playstation'];
    }
    if (low.contains('nintendo')) {
      return const ['geosite-nintendo'];
    }
    if (low.contains('xbox')) {
      return const ['geosite-xbox'];
    }
    if (low.contains('blizzard')) {
      return const ['geosite-blizzard'];
    }
    if (low.contains('ubisoft')) {
      return const ['geosite-ubisoft'];
    }
    if (low.contains('riot')) {
      return const ['geosite-riot'];
    }
    if (low.contains('game')) {
      return const ['geosite-steam', 'geosite-category-games-!cn'];
    }
    if (low.contains('paypal')) {
      return const ['geosite-paypal'];
    }
    if (low.contains('stripe')) {
      return const ['geosite-stripe'];
    }
    if (low.contains('wise')) {
      return const ['geosite-wise'];
    }
    if (low.contains('binance')) {
      return const ['geosite-binance'];
    }
    if (low.contains('okx') || low.contains('okex')) {
      return const ['geosite-okx'];
    }
    if (low.contains('crypto')) {
      return const ['geosite-category-cryptocurrency'];
    }
    if (low.contains('amazon')) {
      return const ['geosite-amazon'];
    }
    if (low.contains('speedtest')) {
      return const ['geosite-speedtest'];
    }
    if (low == 'pt' || low.contains('tracker') || low.contains('torrent')) {
      return const ['geosite-category-pt', 'geosite-category-public-tracker'];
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
    if (low == 'gfw' || low.contains('greatfire')) {
      return const ['geosite-gfw', 'geosite-geolocation-!cn'];
    }
    if (low == 'proxy' || low.contains('tld-not-cn')) {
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

  static Map<String, dynamic> _yamlToPlainMap(YamlMap map) {
    final out = <String, dynamic>{};
    for (final entry in map.entries) {
      final v = entry.value;
      if (v is YamlMap) {
        out[entry.key.toString()] = _yamlToPlainMap(v);
      } else if (v is YamlList) {
        out[entry.key.toString()] = [
          for (final e in v) e is YamlMap ? _yamlToPlainMap(e) : e,
        ];
      } else {
        out[entry.key.toString()] = v;
      }
    }
    return out;
  }
}
