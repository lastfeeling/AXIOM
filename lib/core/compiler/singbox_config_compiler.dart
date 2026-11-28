import 'dart:convert';

import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/routing_config.dart';

class RulesetPaths {
  const RulesetPaths({
    required this.geositeCn,
    required this.geositeNotCn,
    required this.geositeAds,
    required this.geoipCn,
    required this.cacheDbPath,
  });

  final String geositeCn;
  final String geositeNotCn;
  final String geositeAds;
  final String geoipCn;
  final String cacheDbPath;
}

class CompiledSingBoxConfig {
  const CompiledSingBoxConfig({
    required this.configMap,
    required this.clashSecret,
    required this.clashApiPort,
    required this.mixedPort,
  });

  final Map<String, dynamic> configMap;
  final String clashSecret;
  final int clashApiPort;
  final int mixedPort;

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(configMap);
}

/// Validates that chain-proxy detour links form a Directed Acyclic Graph (DAG).
class ChainProxyValidator {
  /// Returns `null` if valid, or a Chinese error message describing the cycle/error.
  static String? validateDetour({
    required String nodeId,
    required String? newDetourId,
    required List<ProxyNode> allNodes,
  }) {
    if (newDetourId == null || newDetourId.isEmpty) return null;
    if (newDetourId == nodeId) {
      return '不能将节点自身设为前置代理';
    }
    final byId = {for (final n in allNodes) n.id: n};
    final visited = <String>{nodeId};
    String? cursor = newDetourId;
    int depth = 0;
    while (cursor != null && cursor.isNotEmpty) {
      if (visited.contains(cursor)) {
        return '检测到链式代理环路，请重新选择前置节点';
      }
      visited.add(cursor);
      depth++;
      if (depth > 8) {
        return '代理链层级过深（最多支持 8 级）';
      }
      cursor = byId[cursor]?.detourNodeId;
    }
    return null;
  }

  /// Resolves the ordered chain [entryRelay, ..., landingNode].
  static List<ProxyNode> resolveChain(
    ProxyNode landing,
    Map<String, ProxyNode> byId,
  ) {
    final chain = <ProxyNode>[];
    final visited = <String>{};
    ProxyNode? cur = landing;
    while (cur != null && !visited.contains(cur.id)) {
      visited.add(cur.id);
      chain.add(cur);
      final nextId = cur.detourNodeId;
      cur = (nextId != null && nextId.isNotEmpty) ? byId[nextId] : null;
    }
    return chain.reversed.toList();
  }
}

/// Compiles Mifan domain models into a modern sing-box v1.12–v1.14+ JSON configuration.
class SingBoxConfigCompiler {
  static CompiledSingBoxConfig compileNodeMode({
    required ProxyNode activeNode,
    required List<ProxyNode> allNodes,
    required List<ProxyNode> groupNodes,
    required RoutingAndDnsConfig routing,
    required AppSettings settings,
    required RulesetPaths rulesetPaths,
    required String clashSecret,
    required bool includeTun,
    required bool isAndroid,
  }) {
    final byId = {for (final n in allNodes) n.id: n};

    // Collect every outbound needed: active node + group peers (for URLTest/fast switch)
    // + any custom rule target nodes + all transitive detour relays.
    final neededIds = <String>{activeNode.id};
    for (final n in groupNodes) {
      neededIds.add(n.id);
    }
    for (final r in routing.customRules) {
      if (r.enabled &&
          r.action == RuleActionType.specificNode &&
          r.targetNodeId != null &&
          byId.containsKey(r.targetNodeId)) {
        neededIds.add(r.targetNodeId!);
      }
    }

    // Expand detour dependencies transitively
    final queue = neededIds.toList();
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      final detourId = byId[id]?.detourNodeId;
      if (detourId != null &&
          byId.containsKey(detourId) &&
          !neededIds.contains(detourId)) {
        neededIds.add(detourId);
        queue.add(detourId);
      }
    }

    final compiledNodeOutbounds = <Map<String, dynamic>>[];
    final selectableTags = <String>[];

    // Keep active node first in selector list
    final orderedNodes = <ProxyNode>[
      activeNode,
      ...neededIds
          .where((id) => id != activeNode.id)
          .map((id) => byId[id])
          .whereType<ProxyNode>(),
    ];

    for (final node in orderedNodes) {
      final outbound = compileNodeOutbound(node, byId);
      compiledNodeOutbounds.add(outbound);
      selectableTags.add(node.tag);
    }

    final outbounds = <Map<String, dynamic>>[
      {
        'type': 'selector',
        'tag': 'proxy',
        'outbounds': selectableTags,
        'default': activeNode.tag,
        'interrupt_exist_connections': false,
      },
      ...compiledNodeOutbounds,
      {'type': 'direct', 'tag': 'direct'},
    ];

    final inbounds = _buildInbounds(
      settings: settings,
      routing: routing,
      includeTun: includeTun,
      isAndroid: isAndroid,
    );

    final dns = _buildDns(routing: routing);
    final route = _buildRoute(
      routing: routing,
      rulesetPaths: rulesetPaths,
      byId: byId,
      isAndroid: isAndroid,
    );

    final config = <String, dynamic>{
      'log': {
        'level': settings.logLevel,
        'timestamp': true,
      },
      'dns': dns,
      'inbounds': inbounds,
      'outbounds': outbounds,
      'route': route,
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

  /// Compiles a lightweight TUN-free config purely for batch HTTP 204 URLTest when disconnected.
  static CompiledSingBoxConfig compileEphemeralTestConfig({
    required List<ProxyNode> targetNodes,
    required List<ProxyNode> allNodes,
    required int clashApiPort,
    required String clashSecret,
  }) {
    final byId = {for (final n in allNodes) n.id: n};
    final neededIds = <String>{};
    for (final n in targetNodes) {
      neededIds.add(n.id);
    }
    final queue = neededIds.toList();
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      final detourId = byId[id]?.detourNodeId;
      if (detourId != null &&
          byId.containsKey(detourId) &&
          !neededIds.contains(detourId)) {
        neededIds.add(detourId);
        queue.add(detourId);
      }
    }

    final outbounds = <Map<String, dynamic>>[
      for (final id in neededIds)
        if (byId[id] != null) compileNodeOutbound(byId[id]!, byId),
      {'type': 'direct', 'tag': 'direct'},
    ];

    final config = <String, dynamic>{
      'log': {'level': 'error', 'timestamp': false},
      'dns': {
        'servers': [
          {'tag': 'dns_direct', 'type': 'udp', 'server': '223.5.5.5', 'server_port': 53},
        ],
        'final': 'dns_direct',
      },
      'inbounds': const <Map<String, dynamic>>[],
      'outbounds': outbounds,
      'route': {
        'default_domain_resolver': 'dns_direct',
        'final': 'direct',
      },
      'experimental': {
        'clash_api': {
          'external_controller': '127.0.0.1:$clashApiPort',
          'secret': clashSecret,
        },
      },
    };

    return CompiledSingBoxConfig(
      configMap: config,
      clashSecret: clashSecret,
      clashApiPort: clashApiPort,
      mixedPort: 0,
    );
  }

  /// Patches an imported native sing-box JSON profile so it uses platform-appropriate
  /// TUN/Mixed inbounds & Clash API while preserving user's original outbounds & rules.
  static CompiledSingBoxConfig compileRawSingBoxProfile({
    required String rawJson,
    required RoutingAndDnsConfig routing,
    required AppSettings settings,
    required String clashSecret,
    required bool includeTun,
    required bool isAndroid,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('sing-box 配置文件不是合法 JSON 对象');
    }
    final config = Map<String, dynamic>.from(decoded);

    config['inbounds'] = _buildInbounds(
      settings: settings,
      routing: routing,
      includeTun: includeTun,
      isAndroid: isAndroid,
    );

    final experimental = config['experimental'] is Map
        ? Map<String, dynamic>.from(config['experimental'] as Map)
        : <String, dynamic>{};
    experimental['clash_api'] = {
      'external_controller': '127.0.0.1:${settings.clashApiPort}',
      'secret': clashSecret,
    };
    config['experimental'] = experimental;

    return CompiledSingBoxConfig(
      configMap: config,
      clashSecret: clashSecret,
      clashApiPort: settings.clashApiPort,
      mixedPort: settings.mixedPort,
    );
  }

  static Map<String, dynamic> compileNodeOutbound(
    ProxyNode node,
    Map<String, ProxyNode> byId,
  ) {
    final out = <String, dynamic>{
      'type': node.protocol.singBoxType,
      'tag': node.tag,
      'server': node.server,
      'server_port': node.port,
    };

    switch (node.protocol) {
      case ProxyProtocol.vless:
        out['uuid'] = node.uuid;
        if (node.flow.isNotEmpty) {
          out['flow'] = node.flow;
        }
        _attachTransport(out, node);
        _attachTls(out, node);

      case ProxyProtocol.vmess:
        out['uuid'] = node.uuid;
        out['security'] = node.method.isEmpty ? 'auto' : node.method;
        if (node.alterId > 0) {
          out['alter_id'] = node.alterId;
        }
        _attachTransport(out, node);
        _attachTls(out, node);

      case ProxyProtocol.trojan:
        out['password'] = node.password;
        _attachTransport(out, node);
        _attachTls(out, node, defaultTls: true);

      case ProxyProtocol.shadowsocks:
        out['method'] =
            node.method.isEmpty ? 'aes-256-gcm' : node.method;
        out['password'] = node.password;
        if (node.plugin.isNotEmpty) {
          out['plugin'] = node.plugin;
          if (node.pluginOpts.isNotEmpty) {
            out['plugin_opts'] = node.pluginOpts;
          }
        }

      case ProxyProtocol.hysteria2:
        out['password'] = node.password;
        if (node.upMbps != null && node.upMbps! > 0) {
          out['up_mbps'] = node.upMbps;
        }
        if (node.downMbps != null && node.downMbps! > 0) {
          out['down_mbps'] = node.downMbps;
        }
        if (node.obfsType.isNotEmpty && node.obfsPassword.isNotEmpty) {
          out['obfs'] = {
            'type': node.obfsType,
            'password': node.obfsPassword,
          };
        }
        if (node.serverPorts.isNotEmpty) {
          out['server_ports'] = node.serverPorts
              .split(',')
              .map((s) => s.trim().replaceAll('-', ':'))
              .where((s) => s.isNotEmpty)
              .toList();
        }
        _attachTls(out, node, defaultTls: true);

      case ProxyProtocol.tuic:
        out['uuid'] = node.uuid;
        out['password'] = node.password;
        out['congestion_control'] = node.congestionControl.isEmpty
            ? 'bbr'
            : node.congestionControl;
        out['udp_relay_mode'] =
            node.udpRelayMode.isEmpty ? 'native' : node.udpRelayMode;
        _attachTls(out, node, defaultTls: true);

      case ProxyProtocol.socks:
        out['version'] = '5';
        if (node.username.isNotEmpty) out['username'] = node.username;
        if (node.password.isNotEmpty) out['password'] = node.password;

      case ProxyProtocol.http:
        if (node.username.isNotEmpty) out['username'] = node.username;
        if (node.password.isNotEmpty) out['password'] = node.password;
        if (node.tls != TlsSecurityType.none) {
          _attachTls(out, node);
        }
    }

    // Chain proxy detour (relay -> landing)
    if (node.detourNodeId != null &&
        node.detourNodeId!.isNotEmpty &&
        byId.containsKey(node.detourNodeId) &&
        node.detourNodeId != node.id) {
      out['detour'] = byId[node.detourNodeId]!.tag;
    }

    return out;
  }

  static void _attachTransport(Map<String, dynamic> out, ProxyNode node) {
    switch (node.transport) {
      case TransportType.tcp:
        return;
      case TransportType.ws:
        final headers = <String, String>{...node.headers};
        if (node.host.isNotEmpty &&
            !headers.containsKey('Host') &&
            !headers.containsKey('host')) {
          headers['Host'] = node.host;
        }
        out['transport'] = {
          'type': 'ws',
          if (node.path.isNotEmpty) 'path': node.path,
          if (headers.isNotEmpty) 'headers': headers,
        };
      case TransportType.grpc:
        out['transport'] = {
          'type': 'grpc',
          if (node.serviceName.isNotEmpty) 'service_name': node.serviceName,
        };
      case TransportType.httpUpgrade:
        out['transport'] = {
          'type': 'httpupgrade',
          if (node.host.isNotEmpty) 'host': node.host,
          if (node.path.isNotEmpty) 'path': node.path,
          if (node.headers.isNotEmpty) 'headers': node.headers,
        };
      case TransportType.http:
        out['transport'] = {
          'type': 'http',
          if (node.host.isNotEmpty) 'host': [node.host],
          if (node.path.isNotEmpty) 'path': node.path,
          if (node.headers.isNotEmpty) 'headers': node.headers,
        };
    }
  }

  static void _attachTls(
    Map<String, dynamic> out,
    ProxyNode node, {
    bool defaultTls = false,
  }) {
    final effectiveTls =
        (node.tls == TlsSecurityType.none && defaultTls)
            ? TlsSecurityType.tls
            : node.tls;
    if (effectiveTls == TlsSecurityType.none) return;

    final tlsMap = <String, dynamic>{
      'enabled': true,
      if (node.sni.isNotEmpty)
        'server_name': node.sni
      else
        'server_name': node.server,
      if (node.allowInsecure) 'insecure': true,
      if (node.alpn.isNotEmpty) 'alpn': node.alpn,
    };

    if (node.fingerprint.isNotEmpty) {
      tlsMap['utls'] = {
        'enabled': true,
        'fingerprint': node.fingerprint,
      };
    }

    if (effectiveTls == TlsSecurityType.reality) {
      tlsMap['utls'] ??= {'enabled': true, 'fingerprint': 'chrome'};
      tlsMap['reality'] = {
        'enabled': true,
        'public_key': node.realityPublicKey,
        if (node.realityShortId.isNotEmpty) 'short_id': node.realityShortId,
      };
    }

    out['tls'] = tlsMap;
  }

  static List<Map<String, dynamic>> _buildInbounds({
    required AppSettings settings,
    required RoutingAndDnsConfig routing,
    required bool includeTun,
    required bool isAndroid,
  }) {
    final inbounds = <Map<String, dynamic>>[
      {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': settings.allowLan ? '0.0.0.0' : '127.0.0.1',
        'listen_port': settings.mixedPort,
      },
    ];

    if (includeTun) {
      final addresses = <String>[
        '172.19.0.1/30',
        if (routing.ipv6Enabled) 'fdfe:dcba:9876::1/126',
      ];
      final tun = <String, dynamic>{
        'type': 'tun',
        'tag': 'tun-in',
        'address': addresses,
        'mtu': settings.tunMtu,
        'auto_route': true,
        'strict_route': settings.strictRoute,
        'stack': settings.tunStack.singBoxValue,
      };

      if (isAndroid) {
        final perApp = routing.perAppConfig;
        if (perApp.mode == PerAppProxyMode.allowSelected &&
            perApp.packages.isNotEmpty) {
          tun['include_package'] = perApp.packages;
        } else if (perApp.mode == PerAppProxyMode.bypassSelected &&
            perApp.packages.isNotEmpty) {
          tun['exclude_package'] = perApp.packages;
        }
      }

      inbounds.add(tun);
    }

    return inbounds;
  }

  static Map<String, dynamic> _buildDns({
    required RoutingAndDnsConfig routing,
  }) {
    final servers = <Map<String, dynamic>>[
      _buildDnsServer(
        tag: 'dns_direct',
        endpoint: routing.directDnsServer,
        detour: null,
      ),
      _buildDnsServer(
        tag: 'dns_remote',
        endpoint: routing.remoteDnsServer,
        detour: 'proxy',
        preferHttps: true,
      ),
    ];

    if (routing.dnsMode == DnsMode.fakeIp) {
      servers.add({
        'tag': 'dns_fakeip',
        'type': 'fakeip',
        'inet4_range': routing.fakeIpIpv4Range,
        if (routing.ipv6Enabled) 'inet6_range': routing.fakeIpIpv6Range,
      });
    }

    final rules = <Map<String, dynamic>>[];

    if (routing.adBlockEnabled) {
      rules.add({
        'rule_set': ['geosite-category-ads-all'],
        'action': 'reject',
      });
    }

    // Custom domain rules reflected in DNS routing to avoid DNS leaks
    for (final rule in routing.customRules) {
      if (!rule.enabled) continue;
      final match = _domainOnlyMatchMap(rule);
      if (match == null) continue;
      switch (rule.action) {
        case RuleActionType.reject:
          rules.add({...match, 'action': 'reject'});
        case RuleActionType.direct:
          rules.add({...match, 'action': 'route', 'server': 'dns_direct'});
        case RuleActionType.proxy:
        case RuleActionType.specificNode:
          rules.add({
            ...match,
            'action': 'route',
            'server': routing.dnsMode == DnsMode.fakeIp
                ? 'dns_fakeip'
                : 'dns_remote',
          });
      }
    }

    String finalDns;
    switch (routing.preset) {
      case RoutingPreset.bypassLanAndCn:
        rules.add({
          'rule_set': ['geosite-cn'],
          'action': 'route',
          'server': 'dns_direct',
        });
        if (routing.dnsMode == DnsMode.fakeIp) {
          rules.add({
            'query_type': ['A', 'AAAA'],
            'action': 'route',
            'server': 'dns_fakeip',
          });
        }
        finalDns = 'dns_remote';

      case RoutingPreset.gfwOnly:
        rules.add({
          'rule_set': ['geosite-geolocation-!cn'],
          'action': 'route',
          'server': routing.dnsMode == DnsMode.fakeIp
              ? 'dns_fakeip'
              : 'dns_remote',
        });
        finalDns = 'dns_direct';

      case RoutingPreset.globalProxy:
        if (routing.dnsMode == DnsMode.fakeIp) {
          rules.add({
            'query_type': ['A', 'AAAA'],
            'action': 'route',
            'server': 'dns_fakeip',
          });
        }
        finalDns = 'dns_remote';

      case RoutingPreset.directAll:
        finalDns = 'dns_direct';
    }

    return {
      'servers': servers,
      'rules': rules,
      'final': finalDns,
      'strategy': routing.ipv6Enabled ? 'prefer_ipv4' : 'ipv4_only',
    };
  }

  static Map<String, dynamic> _buildDnsServer({
    required String tag,
    required String endpoint,
    required String? detour,
    bool preferHttps = false,
  }) {
    final trimmed = endpoint.trim();
    Map<String, dynamic> map;

    if (trimmed.startsWith('https://')) {
      final uri = Uri.tryParse(trimmed);
      map = {
        'tag': tag,
        'type': 'https',
        'server': uri?.host.isNotEmpty == true ? uri!.host : '1.1.1.1',
        if (uri != null && uri.hasPort) 'server_port': uri.port,
        if (uri != null && uri.path.isNotEmpty && uri.path != '/dns-query')
          'path': uri.path,
      };
    } else if (trimmed.startsWith('tls://')) {
      final uri = Uri.tryParse(trimmed);
      map = {
        'tag': tag,
        'type': 'tls',
        'server': uri?.host.isNotEmpty == true ? uri!.host : '1.1.1.1',
        'server_port': uri?.hasPort == true ? uri!.port : 853,
      };
    } else if (trimmed == 'local') {
      map = {'tag': tag, 'type': 'local'};
    } else if (preferHttps) {
      map = {
        'tag': tag,
        'type': 'https',
        'server': trimmed.isEmpty ? '1.1.1.1' : trimmed,
      };
    } else {
      map = {
        'tag': tag,
        'type': 'udp',
        'server': trimmed.isEmpty ? '223.5.5.5' : trimmed,
        'server_port': 53,
      };
    }

    if (detour != null && detour.isNotEmpty) {
      map['detour'] = detour;
    }
    return map;
  }

  static Map<String, dynamic> _buildRoute({
    required RoutingAndDnsConfig routing,
    required RulesetPaths rulesetPaths,
    required Map<String, ProxyNode> byId,
    required bool isAndroid,
  }) {
    final ruleSets = <Map<String, dynamic>>[];
    void addLocalRuleSet(String tag, String path) {
      if (path.isNotEmpty && !ruleSets.any((e) => e['tag'] == tag)) {
        ruleSets.add({
          'tag': tag,
          'type': 'local',
          'format': 'binary',
          'path': path,
        });
      }
    }

    if (routing.adBlockEnabled) {
      addLocalRuleSet('geosite-category-ads-all', rulesetPaths.geositeAds);
    }
    if (routing.preset == RoutingPreset.bypassLanAndCn) {
      addLocalRuleSet('geosite-cn', rulesetPaths.geositeCn);
      addLocalRuleSet('geoip-cn', rulesetPaths.geoipCn);
    } else if (routing.preset == RoutingPreset.gfwOnly) {
      addLocalRuleSet('geosite-geolocation-!cn', rulesetPaths.geositeNotCn);
    }

    final rules = <Map<String, dynamic>>[
      if (routing.sniffEnabled) {'action': 'sniff'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      {'ip_is_private': true, 'outbound': 'direct'},
    ];

    if (routing.adBlockEnabled) {
      rules.add({
        'rule_set': ['geosite-category-ads-all'],
        'action': 'reject',
      });
    }

    // User custom rules (in exact priority order)
    for (final rule in routing.customRules) {
      if (!rule.enabled || rule.value.trim().isEmpty) continue;
      final compiled = _compileCustomRouteRule(rule, byId);
      if (compiled != null) {
        rules.add(compiled);
      }
    }

    String finalOutbound;
    switch (routing.preset) {
      case RoutingPreset.bypassLanAndCn:
        rules.add({
          'rule_set': ['geosite-cn', 'geoip-cn'],
          'outbound': 'direct',
        });
        finalOutbound = 'proxy';
      case RoutingPreset.gfwOnly:
        rules.add({
          'rule_set': ['geosite-geolocation-!cn'],
          'outbound': 'proxy',
        });
        finalOutbound = 'direct';
      case RoutingPreset.globalProxy:
        finalOutbound = 'proxy';
      case RoutingPreset.directAll:
        finalOutbound = 'direct';
    }

    return {
      'default_domain_resolver': 'dns_direct',
      if (!isAndroid) 'auto_detect_interface': true,
      if (ruleSets.isNotEmpty) 'rule_set': ruleSets,
      'rules': rules,
      'final': finalOutbound,
    };
  }

  static Map<String, dynamic>? _domainOnlyMatchMap(CustomRouteRule rule) {
    final val = rule.value.trim();
    if (val.isEmpty) return null;
    return switch (rule.matchType) {
      RuleMatchType.domainSuffix => {'domain_suffix': [val]},
      RuleMatchType.domainKeyword => {'domain_keyword': [val]},
      RuleMatchType.domainFull => {'domain': [val]},
      _ => null,
    };
  }

  static Map<String, dynamic>? _compileCustomRouteRule(
    CustomRouteRule rule,
    Map<String, ProxyNode> byId,
  ) {
    final val = rule.value.trim();
    if (val.isEmpty) return null;

    final map = <String, dynamic>{};
    switch (rule.matchType) {
      case RuleMatchType.domainSuffix:
        map['domain_suffix'] = [val];
      case RuleMatchType.domainKeyword:
        map['domain_keyword'] = [val];
      case RuleMatchType.domainFull:
        map['domain'] = [val];
      case RuleMatchType.ipCidr:
        map['ip_cidr'] = [val];
      case RuleMatchType.packageName:
        map['package_name'] = [val];
      case RuleMatchType.processName:
        map['process_name'] = [val];
      case RuleMatchType.geoSite:
        map['rule_set'] = [val];
      case RuleMatchType.geoIp:
        map['rule_set'] = [val];
    }

    switch (rule.action) {
      case RuleActionType.reject:
        map['action'] = 'reject';
      case RuleActionType.direct:
        map['outbound'] = 'direct';
      case RuleActionType.proxy:
        map['outbound'] = 'proxy';
      case RuleActionType.specificNode:
        final target = rule.targetNodeId != null ? byId[rule.targetNodeId] : null;
        map['outbound'] = target?.tag ?? 'proxy';
    }
    return map;
  }
}
