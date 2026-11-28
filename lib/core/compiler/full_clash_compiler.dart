import 'package:yaml/yaml.dart';

import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../parser/clash_yaml_parser.dart';
import 'singbox_config_compiler.dart';

/// Compiles a complete Clash / Mihomo YAML profile (preserving `proxy-groups` and `rules`)
/// into a modern sing-box v1.12–v1.14+ configuration so mobile users can run Clash profiles natively.
class FullClashProfileCompiler {
  static CompiledSingBoxConfig compile({
    required String yamlText,
    required RoutingAndDnsConfig routing,
    required AppSettings settings,
    required RulesetPaths rulesetPaths,
    required String clashSecret,
    required bool includeTun,
    required bool isAndroid,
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

    // Keep original Clash proxy names as sing-box outbound tags so proxy-groups & rules match 1:1
    final byId = {for (final n in nodes) n.id: n};
    final validOutboundTags = <String>{'DIRECT', 'REJECT'};
    final nodeOutbounds = <Map<String, dynamic>>[];

    for (final node in nodes) {
      final out = SingBoxConfigCompiler.compileNodeOutbound(node, byId);
      out['tag'] = node.name;
      nodeOutbounds.add(out);
      validOutboundTags.add(node.name);
    }

    // First register all proxy-group names so cross-group references resolve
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
            // sing-box v1.13+ removed block outbound; skip REJECT inside selectors
            continue;
          } else if (validOutboundTags.contains(memberName) &&
              memberName != name) {
            members.add(memberName);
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
          groupOutbounds.add({
            'type': 'selector',
            'tag': name,
            'outbounds': members,
            'default': members.first,
          });
        }
      }
    }

    final primaryTag = groupNames.isNotEmpty ? groupNames.first : nodes.first.name;
    final outbounds = <Map<String, dynamic>>[
      ...groupOutbounds,
      ...nodeOutbounds,
      {'type': 'direct', 'tag': 'direct'},
    ];

    // Translate Clash rules
    final routeRules = <Map<String, dynamic>>[
      if (routing.sniffEnabled) {'action': 'sniff'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      {'ip_is_private': true, 'outbound': 'direct'},
    ];

    final neededRuleSets = <String>{};
    String finalOutbound = primaryTag;
    final rawRules = doc['rules'];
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

        Map<String, dynamic>? ruleMap;
        switch (ruleType) {
          case 'DOMAIN':
            ruleMap = {'domain': [payload]};
          case 'DOMAIN-SUFFIX':
            ruleMap = {'domain_suffix': [payload]};
          case 'DOMAIN-KEYWORD':
            ruleMap = {'domain_keyword': [payload]};
          case 'IP-CIDR':
          case 'IP-CIDR6':
            ruleMap = {'ip_cidr': [payload]};
          case 'DST-PORT':
            final p = int.tryParse(payload);
            if (p != null) ruleMap = {'port': [p]};
          case 'PROCESS-NAME':
            ruleMap = {'process_name': [payload]};
          case 'GEOIP':
            if (payload.toUpperCase() == 'LAN') {
              ruleMap = {'ip_is_private': true};
            } else if (payload.toUpperCase() == 'CN' &&
                rulesetPaths.geoipCn.isNotEmpty) {
              neededRuleSets.add('geoip-cn');
              ruleMap = {'rule_set': ['geoip-cn']};
            }
          case 'GEOSITE':
            if (payload.toLowerCase() == 'cn' &&
                rulesetPaths.geositeCn.isNotEmpty) {
              neededRuleSets.add('geosite-cn');
              ruleMap = {'rule_set': ['geosite-cn']};
            } else if (payload.toLowerCase() == 'geolocation-!cn' &&
                rulesetPaths.geositeNotCn.isNotEmpty) {
              neededRuleSets.add('geosite-geolocation-!cn');
              ruleMap = {'rule_set': ['geosite-geolocation-!cn']};
            }
        }

        if (ruleMap != null) {
          if (isReject) {
            ruleMap['action'] = 'reject';
          } else {
            ruleMap['outbound'] = resolvedOut;
          }
          routeRules.add(ruleMap);
        }
      }
    }

    final ruleSets = <Map<String, dynamic>>[
      if (neededRuleSets.contains('geoip-cn'))
        {
          'tag': 'geoip-cn',
          'type': 'local',
          'format': 'binary',
          'path': rulesetPaths.geoipCn,
        },
      if (neededRuleSets.contains('geosite-cn'))
        {
          'tag': 'geosite-cn',
          'type': 'local',
          'format': 'binary',
          'path': rulesetPaths.geositeCn,
        },
      if (neededRuleSets.contains('geosite-geolocation-!cn'))
        {
          'tag': 'geosite-geolocation-!cn',
          'type': 'local',
          'format': 'binary',
          'path': rulesetPaths.geositeNotCn,
        },
    ];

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
            if (routing.ipv6Enabled) 'fdfe:dcba:9876::1/126',
          ],
          'mtu': settings.tunMtu,
          'auto_route': true,
          'strict_route': settings.strictRoute,
          'stack': settings.tunStack.singBoxValue,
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

    final config = <String, dynamic>{
      'log': {'level': settings.logLevel, 'timestamp': true},
      'dns': {
        'servers': [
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
        'default_domain_resolver': 'dns_direct',
        if (!isAndroid) 'auto_detect_interface': true,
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
