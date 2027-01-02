import 'dart:convert';

import '../constants/app_version.dart';
import '../l10n/app_i18n.dart';
import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/routing_config.dart';

class RulesetPaths {
  const RulesetPaths({
    this.pathsByTag = const {},
    this.cacheDbPath = 'cache.db',
  });

  /// Map of rule-set tag (e.g. `geosite-openai`, `geoip-cn`) -> absolute local `.srs` file path.
  final Map<String, String> pathsByTag;
  final String cacheDbPath;

  String? pathFor(String tag) {
    final p = pathsByTag[tag];
    return (p != null && p.isNotEmpty) ? p : null;
  }

  bool has(String tag) => pathFor(tag) != null;
}

class CompiledSingBoxConfig {
  const CompiledSingBoxConfig({
    required this.configMap,
    required this.clashSecret,
    required this.clashApiPort,
    required this.mixedPort,
    this.probePort = 0,
  });

  final Map<String, dynamic> configMap;
  final String clashSecret;
  final int clashApiPort;
  final int mixedPort;

  /// Dedicated loopback-only `mixed` inbound port routed straight to the active
  /// proxy outbound so Exit IP probing always measures node exit IP even when
  /// final fallback (`route.final`) is `direct` or `reject`.
  final int probePort;

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(configMap);
}

/// Validates that chain-proxy detour links form a Directed Acyclic Graph (DAG).
class ChainProxyValidator {
  static String? validateDetour({
    required String nodeId,
    required String? newDetourId,
    required List<ProxyNode> allNodes,
  }) {
    if (newDetourId == null || newDetourId.isEmpty) return null;
    if (newDetourId == nodeId) {
      return tr('Cannot set a node as its own upstream relay');
    }
    final byId = {for (final n in allNodes) n.id: n};
    final visited = <String>{nodeId};
    String? cursor = newDetourId;
    int depth = 0;
    while (cursor != null && cursor.isNotEmpty) {
      if (visited.contains(cursor)) {
        return tr('Proxy chain loop detected; please select another upstream node');
      }
      visited.add(cursor);
      depth++;
      if (depth > 8) {
        return tr('Proxy chain exceeds maximum depth (up to 8 hops)');
      }
      cursor = byId[cursor]?.detourNodeId;
    }
    return null;
  }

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

/// Compiles AXIOM domain models into a modern sing-box v1.12–v1.14+ JSON configuration.
class SingBoxConfigCompiler {
  /// Official Telegram DC IPv4 & IPv6 CIDR blocks (Telegram Android connects by raw IP without DNS).
  static const List<String> telegramCidrs = <String>[
    '91.108.4.0/22',
    '91.108.8.0/22',
    '91.108.12.0/22',
    '91.108.16.0/22',
    '91.108.20.0/22',
    '91.108.56.0/22',
    '91.105.192.0/23',
    '95.161.64.0/20',
    '149.154.160.0/20',
    '185.76.151.0/24',
    '2001:b28:f23d::/48',
    '2001:b28:f23f::/48',
    '2001:b28:f23c::/48',
    '2001:67c:4e8::/48',
    '2a0a:f280::/32',
  ];

  static const List<String> telegramDomains = <String>[
    'telegram.org',
    't.me',
    'tdesktop.com',
    'telegra.ph',
    'telesco.pe',
    'telegram.me',
  ];

  static const List<String> telegramAndroidPackages = <String>[
    'org.telegram.messenger',
    'org.telegram.messenger.web',
    'org.thunderdog.challegram',
    'tw.nekomimi.nekogram',
    'uz.unnarsx.cherrygram',
    'it.octogram.android',
  ];

  /// Domestic HTTPDNS & local-auth domains that must resolve via direct DNS (never FakeIP)
  /// and bypass `geosite-category-ads-all` when Regional Direct Services are direct.
  static const List<String> domesticHttpDnsDomains = <String>[
    'dig.bdurl.net',
    'sf3-ttcdn-tos.pstatp.com',
    'dns.weixin.qq.com',
    'dns.weixin.qq.com.cn',
    'httpdns.alicdn.com',
    'httpdns.n.netease.com',
    'httpdns.bilivideo.com',
    'httpdns.meituan.com',
    'httpdns.baidu.com',
    'dns.jd.com',
    'resolver.msg.xiaomi.net',
    'localhost.ptlogin2.qq.com',
    'localhost.sec.qq.com',
  ];

  /// Extra ByteDance / Douyin image CDN suffixes not yet covered by older geosite snapshots.
  static const List<String> domesticMediaExtraSuffixes = <String>[
    'bytedtos.com',
    'byteeffecttos.com',
    'bdxiguapic.com',
  ];

  /// Local LAN, OS connectivity probes, and NTP suffixes that must always resolve via real IP
  /// rather than FakeIP (`198.18.0.0/15`).
  static const List<String> fakeIpDirectBypassSuffixes = <String>[
    'lan',
    'local',
    'home.arpa',
    'msftconnecttest.com',
    'msftncsi.com',
    'pool.ntp.org',
    'ntp.aliyun.com',
    'time.windows.com',
    'time.apple.com',
  ];

  /// Builds `blockQuic` route rules that reject proxy-bound QUIC / UDP:443 without breaking
  /// domestic direct QUIC traffic (Douyin, Bilibili, WeChat, etc.).
  static List<Map<String, dynamic>> buildQuicBlockRules({
    required RoutingAndDnsConfig routing,
    required RulesetPaths rulesetPaths,
    required Set<String> usedRuleSetTags,
    bool forceBypassCn = false,
  }) {
    if (!routing.blockQuic) return const [];
    if (!forceBypassCn && routing.preset == RoutingPreset.directAll) {
      return const [];
    }
    if (!forceBypassCn && routing.preset == RoutingPreset.globalProxy) {
      return [
        {'protocol': 'quic', 'action': 'reject'},
        {'network': 'udp', 'port': [443], 'action': 'reject'},
      ];
    }

    final cnTags = <String>[
      if (rulesetPaths.has('geosite-cn')) 'geosite-cn',
      if (rulesetPaths.has('geoip-cn')) 'geoip-cn',
    ];
    if (cnTags.isNotEmpty) {
      usedRuleSetTags.addAll(cnTags);
      return [
        {
          'type': 'logical',
          'mode': 'and',
          'rules': [
            {
              'type': 'logical',
              'mode': 'or',
              'rules': [
                {'protocol': 'quic'},
                {'network': 'udp', 'port': [443]},
              ],
            },
            {'rule_set': cnTags, 'invert': true},
            {'domain_suffix': domesticMediaExtraSuffixes, 'invert': true},
            {'domain': domesticHttpDnsDomains, 'invert': true},
          ],
          'action': 'reject',
        },
      ];
    }

    return [
      {
        'type': 'logical',
        'mode': 'and',
        'rules': [
          {
            'type': 'logical',
            'mode': 'or',
            'rules': [
              {'protocol': 'quic'},
              {'network': 'udp', 'port': [443]},
            ],
          },
          {'domain_suffix': domesticMediaExtraSuffixes, 'invert': true},
          {'domain': domesticHttpDnsDomains, 'invert': true},
        ],
        'action': 'reject',
      },
    ];
  }

  static const String kProbeInboundTag = 'axiom-probe-in';

  /// Upgrades strict `warn`/`error` log levels to `info` when Tailscale is enabled
  /// without an Auth Key so interactive login URLs (`Waiting for authentication: ...`)
  /// are always emitted by `sing-box`.
  static String effectiveLogLevel(AppSettings settings) {
    final raw = settings.logLevel.trim().toLowerCase();
    if (settings.tailscale.enabled && settings.tailscale.usesInteractiveLogin) {
      if (raw == 'warn' ||
          raw == 'warning' ||
          raw == 'error' ||
          raw == 'fatal' ||
          raw == 'panic') {
        return 'info';
      }
    }
    return settings.logLevel;
  }

  /// Compiles a native `sing-box v1.14+` `type: "tailscale"` endpoint entry.
  static Map<String, dynamic> compileTailscaleEndpoint(
    TailscaleConfig ts, {
    required bool isAndroid,
    String? detourTag,
  }) {
    final controlUrl = ts.normalizedControlUrl;
    final authKey = ts.authKey.trim();
    final exitNode = ts.normalizedExitNode;
    final advertiseRoutes = ts.normalizedAdvertiseRoutes;
    final advertiseTags = ts.normalizedAdvertiseTags;

    return <String, dynamic>{
      'type': 'tailscale',
      'tag': TailscaleConfig.kEndpointTag,
      'state_directory': TailscaleConfig.kDefaultStateDirectory,
      if (authKey.isNotEmpty) 'auth_key': authKey,
      if (controlUrl.isNotEmpty) 'control_url': controlUrl,
      if (ts.ephemeral) 'ephemeral': true,
      'hostname': ts.effectiveHostname(isAndroid: isAndroid),
      'accept_routes': ts.acceptRoutes,
      if (exitNode.isNotEmpty) 'exit_node': exitNode,
      if (exitNode.isNotEmpty)
        'exit_node_allow_lan_access': ts.exitNodeAllowLanAccess,
      if (advertiseRoutes.isNotEmpty) 'advertise_routes': advertiseRoutes,
      if (ts.effectiveAdvertiseExitNode) 'advertise_exit_node': true,
      if (advertiseTags.isNotEmpty) 'advertise_tags': advertiseTags,
      if (ts.detourViaProxy && detourTag != null && detourTag.isNotEmpty)
        'detour': detourTag,
    };
  }

  static Map<String, dynamic> buildTailscaleDnsServer() => <String, dynamic>{
        'tag': TailscaleConfig.kDnsServerTag,
        'type': 'tailscale',
        'endpoint': TailscaleConfig.kEndpointTag,
      };

  static Map<String, dynamic> buildTailscaleDnsRule(TailscaleConfig ts) =>
      <String, dynamic>{
        'domain_suffix': ts.normalizedMagicDnsSuffixes,
        'action': 'route',
        'server': TailscaleConfig.kDnsServerTag,
      };

  /// Top-priority Tailscale mesh & remote subnet rules that MUST sit ahead of
  /// `{'ip_is_private': true, 'outbound': 'direct'}` so Tailscale IPv6 (`fd7a::/48`,
  /// part of `fc00::/7`) and remote home/office LAN CIDRs are never hijacked by local direct.
  static List<Map<String, dynamic>> buildTailscaleTopRouteRules(
    TailscaleConfig ts,
  ) {
    final meshCidrs = <String>[
      ...TailscaleConfig.kMeshIpv4Cidrs,
      ...TailscaleConfig.kMeshIpv6Cidrs,
      ...ts.normalizedExtraSubnetCidrs,
    ];
    return <Map<String, dynamic>>[
      {
        'inbound': [TailscaleConfig.kEndpointTag],
        'outbound': 'direct',
      },
      {
        'ip_cidr': meshCidrs,
        'outbound': TailscaleConfig.kEndpointTag,
      },
      {
        'domain_suffix': ts.normalizedMagicDnsSuffixes,
        'outbound': TailscaleConfig.kEndpointTag,
      },
    ];
  }

  /// Injects AXIOM's managed Tailscale endpoint, MagicDNS server/rule, and mesh route
  /// rules into an imported raw `sing-box` JSON configuration when enabled.
  static void applyTailscaleOverlayToRawConfig(
    Map<String, dynamic> config, {
    required AppSettings settings,
    required bool isAndroid,
    String? primaryOutboundTag,
  }) {
    final ts = settings.tailscale;
    if (!ts.enabled) return;

    final rawEndpoints = config['endpoints'] is List
        ? List<dynamic>.from(config['endpoints'] as List)
        : <dynamic>[];
    final alreadyHasTailscale = rawEndpoints.any(
      (e) =>
          e is Map &&
          (e['tag']?.toString() == TailscaleConfig.kEndpointTag ||
              e['type']?.toString() == 'tailscale'),
    );
    if (alreadyHasTailscale) return;

    rawEndpoints.add(
      compileTailscaleEndpoint(
        ts,
        isAndroid: isAndroid,
        detourTag: primaryOutboundTag,
      ),
    );
    config['endpoints'] = rawEndpoints;

    final logMap = config['log'] is Map
        ? Map<String, dynamic>.from(config['log'] as Map)
        : <String, dynamic>{'timestamp': true};
    logMap['level'] = effectiveLogLevel(settings);
    config['log'] = logMap;

    if (config['dns'] is Map) {
      final dnsMap = Map<String, dynamic>.from(config['dns'] as Map);
      final servers = dnsMap['servers'] is List
          ? List<dynamic>.from(dnsMap['servers'] as List)
          : <dynamic>[];
      servers.add(buildTailscaleDnsServer());
      dnsMap['servers'] = servers;

      final dnsRules = dnsMap['rules'] is List
          ? List<dynamic>.from(dnsMap['rules'] as List)
          : <dynamic>[];
      dnsRules.insert(0, buildTailscaleDnsRule(ts));
      dnsMap['rules'] = dnsRules;
      config['dns'] = dnsMap;
    }

    final routeMap = config['route'] is Map
        ? Map<String, dynamic>.from(config['route'] as Map)
        : <String, dynamic>{'auto_detect_interface': true};
    final rawRules = routeMap['rules'] is List
        ? List<dynamic>.from(routeMap['rules'] as List)
        : <dynamic>[];
    int insertIdx = 0;
    while (insertIdx < rawRules.length) {
      final r = rawRules[insertIdx];
      if (r is Map &&
          (r['action'] == 'sniff' ||
              r['action'] == 'hijack-dns' ||
              (r['inbound'] is List &&
                  (r['inbound'] as List).contains(kProbeInboundTag)))) {
        insertIdx++;
      } else {
        break;
      }
    }
    rawRules.insertAll(insertIdx, buildTailscaleTopRouteRules(ts));
    routeMap['rules'] = rawRules;
    if (ts.normalizedExitNode.isNotEmpty) {
      routeMap['final'] = TailscaleConfig.kEndpointTag;
    }
    config['route'] = routeMap;
  }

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
    bool useAutoFastest = false,
    int probePort = 0,
  }) {
    final byId = {for (final n in allNodes) n.id: n};
    final builtIns = routing.effectiveBuiltInPolicies;

    // Collect every outbound needed: active node + group peers + custom rule targets
    // + built-in category specific-node targets + all transitive detour relays.
    final neededIds = <String>{activeNode.id};
    for (final n in groupNodes) {
      neededIds.add(n.id);
    }
    for (final p in builtIns) {
      if (p.enabled &&
          p.action == RuleActionType.specificNode &&
          p.targetNodeId != null &&
          byId.containsKey(p.targetNodeId)) {
        neededIds.add(p.targetNodeId!);
      }
    }
    for (final r in routing.customRules) {
      if (r.enabled &&
          r.action == RuleActionType.specificNode &&
          r.targetNodeId != null &&
          byId.containsKey(r.targetNodeId)) {
        neededIds.add(r.targetNodeId!);
      }
    }
    for (final rs in routing.customRemoteRuleSets) {
      if (rs.enabled &&
          rs.action == RuleActionType.specificNode &&
          rs.targetNodeId != null &&
          byId.containsKey(rs.targetNodeId)) {
        neededIds.add(rs.targetNodeId!);
      }
    }
    if (routing.effectiveFinalAction == RuleActionType.specificNode &&
        routing.finalTargetNodeId != null &&
        byId.containsKey(routing.finalTargetNodeId)) {
      neededIds.add(routing.finalTargetNodeId!);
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

    final compiledNodeOutbounds = <Map<String, dynamic>>[];
    final compiledEndpoints = <Map<String, dynamic>>[];
    final selectableTags = <String>[];
    final groupNodeIdSet = {for (final n in groupNodes) n.id};
    final autoTestTags = <String>[];

    final orderedNodes = <ProxyNode>[
      activeNode,
      ...neededIds
          .where((id) => id != activeNode.id)
          .map((id) => byId[id])
          .whereType<ProxyNode>(),
    ];

    for (final node in orderedNodes) {
      if (isEndpointNode(node)) {
        compiledEndpoints.add(compileWireGuardEndpoint(node, byId));
      } else {
        compiledNodeOutbounds.add(compileNodeOutbound(node, byId));
      }
      selectableTags.add(node.tag);
      if (groupNodeIdSet.contains(node.id)) {
        autoTestTags.add(node.tag);
      }
    }

    if (settings.tailscale.enabled) {
      compiledEndpoints.add(
        compileTailscaleEndpoint(
          settings.tailscale,
          isAndroid: isAndroid,
          detourTag: routing.preset == RoutingPreset.directAll ? null : 'proxy',
        ),
      );
    }

    final hasAutoFastest = useAutoFastest && autoTestTags.length >= 2;
    final selectorMembers = <String>[
      if (hasAutoFastest) kAutoFastestOutboundTag,
      ...selectableTags,
    ];
    final defaultTag = (useAutoFastest && hasAutoFastest)
        ? kAutoFastestOutboundTag
        : activeNode.tag;

    final outbounds = <Map<String, dynamic>>[
      {
        'type': 'selector',
        'tag': 'proxy',
        'outbounds': selectorMembers,
        'default': defaultTag,
        'interrupt_exist_connections': false,
      },
      if (hasAutoFastest)
        {
          'type': 'urltest',
          'tag': kAutoFastestOutboundTag,
          'outbounds': autoTestTags,
          'url': settings.urlTestUrl,
          'interval': '3m',
          'tolerance': 50,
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
      probePort: probePort,
    );

    final usedRuleSetTags = <String>{};
    final route = _buildRoute(
      routing: routing,
      tailscale: settings.tailscale,
      builtIns: builtIns,
      rulesetPaths: rulesetPaths,
      byId: byId,
      isAndroid: isAndroid,
      usedRuleSetTags: usedRuleSetTags,
      probePort: probePort,
    );
    final dns = _buildDns(
      routing: routing,
      tailscale: settings.tailscale,
      builtIns: builtIns,
      rulesetPaths: rulesetPaths,
      usedRuleSetTags: usedRuleSetTags,
      isAndroid: isAndroid,
      probePort: probePort,
    );

    // Ensure every rule_set referenced by DNS or Route is declared in route.rule_set
    final ruleSetDefs = <Map<String, dynamic>>[];
    final declaredTags = <String>{};
    for (final tag in usedRuleSetTags) {
      final p = rulesetPaths.pathFor(tag);
      if (p != null && declaredTags.add(tag)) {
        ruleSetDefs.add({
          'tag': tag,
          'type': 'local',
          'format': 'binary',
          'path': p,
        });
      }
    }
    for (final rs in routing.customRemoteRuleSets) {
      final url = rs.url.trim();
      if (!rs.enabled ||
          (!url.startsWith('http://') && !url.startsWith('https://'))) {
        continue;
      }
      final tag = _remoteRuleSetTag(rs);
      if (declaredTags.add(tag)) {
        ruleSetDefs.add({
          'tag': tag,
          'type': 'remote',
          'format': rs.format,
          'url': url,
          'download_detour': rs.downloadViaProxy ? 'proxy' : 'direct',
          'update_interval': '1d',
        });
      }
    }
    if (ruleSetDefs.isNotEmpty) {
      route['rule_set'] = ruleSetDefs;
    }

    final config = <String, dynamic>{
      'log': {
        'level': effectiveLogLevel(settings),
        'timestamp': true,
      },
      'dns': dns,
      if (compiledEndpoints.isNotEmpty) 'endpoints': compiledEndpoints,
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
      probePort: probePort,
    );
  }

  static CompiledSingBoxConfig compileEphemeralTestConfig({
    required List<ProxyNode> targetNodes,
    required List<ProxyNode> allNodes,
    required int clashApiPort,
    required String clashSecret,
    bool isAndroid = false,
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

    final endpoints = <Map<String, dynamic>>[];
    final outbounds = <Map<String, dynamic>>[];
    for (final id in neededIds) {
      final n = byId[id];
      if (n == null ||
          n.server.trim().isEmpty ||
          n.port <= 0 ||
          n.port > 65535) {
        continue;
      }
      if (isEndpointNode(n)) {
        endpoints.add(compileWireGuardEndpoint(n, byId));
      } else {
        outbounds.add(compileNodeOutbound(n, byId, isEphemeralTest: true));
      }
    }
    outbounds.add({'type': 'direct', 'tag': 'direct'});

    final config = <String, dynamic>{
      'log': {'level': 'error', 'timestamp': false},
      'dns': {
        'servers': [
          if (isAndroid)
            {'tag': 'dns_direct', 'type': 'local'}
          else
            {
              'tag': 'dns_direct',
              'type': 'udp',
              'server': '223.5.5.5',
              'server_port': 53,
            },
        ],
        'final': 'dns_direct',
      },
      if (endpoints.isNotEmpty) 'endpoints': endpoints,
      'inbounds': const <Map<String, dynamic>>[],
      'outbounds': outbounds,
      'route': {
        'auto_detect_interface': true,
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

  /// Compiles a TUN-free ephemeral sing-box configuration dedicated to hop-by-hop
  /// chain proxy diagnostics. Each hop `i` in [chain] gets its own local `mixed`
  /// inbound (`127.0.0.1:${hopMixedPorts[i]}`) routed directly to `chain[i].tag`,
  /// enabling real HTTP 204 delay testing AND exit IP verification at every hop.
  static CompiledSingBoxConfig compileChainDiagnosticsConfig({
    required List<ProxyNode> chain,
    required List<ProxyNode> allNodes,
    required int clashApiPort,
    required String clashSecret,
    required List<int> hopMixedPorts,
    bool isAndroid = false,
  }) {
    final byId = {for (final n in allNodes) n.id: n};
    for (final n in chain) {
      byId[n.id] = n;
    }

    final endpoints = <Map<String, dynamic>>[];
    final outbounds = <Map<String, dynamic>>[];
    for (final hop in chain) {
      if (hop.server.trim().isEmpty || hop.port <= 0 || hop.port > 65535) {
        continue;
      }
      if (isEndpointNode(hop)) {
        endpoints.add(compileWireGuardEndpoint(hop, byId));
      } else {
        outbounds.add(compileNodeOutbound(hop, byId, isEphemeralTest: true));
      }
    }
    outbounds.add({'type': 'direct', 'tag': 'direct'});

    final inbounds = <Map<String, dynamic>>[];
    final routeRules = <Map<String, dynamic>>[];
    for (int i = 0; i < chain.length; i++) {
      if (i >= hopMixedPorts.length || hopMixedPorts[i] <= 0) continue;
      final inboundTag = 'diag_hop_$i';
      inbounds.add({
        'type': 'mixed',
        'tag': inboundTag,
        'listen': '127.0.0.1',
        'listen_port': hopMixedPorts[i],
      });
      routeRules.add({
        'inbound': [inboundTag],
        'outbound': chain[i].tag,
      });
    }

    final config = <String, dynamic>{
      'log': {'level': 'error', 'timestamp': false},
      'dns': {
        'servers': [
          if (isAndroid)
            {'tag': 'dns_direct', 'type': 'local'}
          else
            {
              'tag': 'dns_direct',
              'type': 'udp',
              'server': '223.5.5.5',
              'server_port': 53,
            },
        ],
        'final': 'dns_direct',
      },
      if (endpoints.isNotEmpty) 'endpoints': endpoints,
      'inbounds': inbounds,
      'outbounds': outbounds,
      'route': {
        'auto_detect_interface': true,
        'default_domain_resolver': 'dns_direct',
        if (routeRules.isNotEmpty) 'rules': routeRules,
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
      mixedPort: hopMixedPorts.isNotEmpty ? hopMixedPorts.first : 0,
    );
  }

  /// Patches an imported native sing-box JSON profile so it uses platform-appropriate
  /// TUN/Mixed inbounds, Clash API, and user's offline pre-selected selector defaults.
  static CompiledSingBoxConfig compileRawSingBoxProfile({
    required String rawJson,
    required RoutingAndDnsConfig routing,
    required AppSettings settings,
    required String clashSecret,
    required bool includeTun,
    required bool isAndroid,
    Map<String, String> selectedGroupOverrides = const {},
    List<ProxyNode> extraChainedNodes = const [],
    Map<String, ProxyNode> allNodesById = const {},
    int probePort = 0,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw FormatException(tr('sing-box profile is not a valid JSON object'));
    }
    final config = Map<String, dynamic>.from(decoded);

    if (config['outbounds'] is List) {
      final rawOutbounds = List<dynamic>.from(config['outbounds'] as List);
      final rawEndpoints = config['endpoints'] is List
          ? List<dynamic>.from(config['endpoints'] as List)
          : <dynamic>[];
      final existingTags = <String>{
        for (final item in rawOutbounds)
          if (item is Map && item['tag'] != null) item['tag'].toString(),
        for (final item in rawEndpoints)
          if (item is Map && item['tag'] != null) item['tag'].toString(),
      };

      // Inject user-created chained nodes + external relay dependencies
      final extraChainedTags = <String>[];
      final emittedExternalById = <String, String>{};
      if (extraChainedNodes.isNotEmpty) {
        final lookupById = <String, ProxyNode>{
          ...allNodesById,
          for (final n in extraChainedNodes) n.id: n,
        };

        String? ensureOutbound(ProxyNode node, Set<String> visiting) {
          if (visiting.contains(node.id)) return null;
          if (emittedExternalById.containsKey(node.id)) {
            return emittedExternalById[node.id];
          }
          if (!node.isChained && existingTags.contains(node.name)) {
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

          final desiredTag =
              node.name.trim().isNotEmpty ? node.name.trim() : node.tag;
          final outTag =
              existingTags.contains(desiredTag) ? node.tag : desiredTag;
          if (existingTags.contains(outTag)) return outTag;

          final out = isEndpointNode(node)
              ? compileWireGuardEndpoint(node, lookupById)
              : compileNodeOutbound(node, lookupById);
          out['tag'] = outTag;
          if (resolvedRelayTag != null && resolvedRelayTag.isNotEmpty) {
            out['detour'] = resolvedRelayTag;
          } else {
            out.remove('detour');
          }
          if (isEndpointNode(node)) {
            rawEndpoints.add(out);
          } else {
            rawOutbounds.add(out);
          }
          existingTags.add(outTag);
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
      if (rawEndpoints.isNotEmpty) {
        config['endpoints'] = rawEndpoints;
      }

      // Inject chained tags into selector groups & apply user's offline selectedGroupOverrides
      final patchedOutbounds = <dynamic>[];
      for (final item in rawOutbounds) {
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          final tag = map['tag']?.toString();
          final type = map['type']?.toString().toLowerCase();
          if (type == 'selector' && tag != null) {
            final members = map['outbounds'] is List
                ? (map['outbounds'] as List).map((e) => e.toString()).toList()
                : <String>[];
            for (final chainedTag in extraChainedTags) {
              if (chainedTag != tag && !members.contains(chainedTag)) {
                members.add(chainedTag);
              }
            }
            if (extraChainedTags.isNotEmpty) {
              map['outbounds'] = members;
            }
            if (selectedGroupOverrides.containsKey(tag)) {
              final desired = selectedGroupOverrides[tag]!;
              if (members.contains(desired)) {
                map['default'] = desired;
              }
            }
          }
          patchedOutbounds.add(map);
        } else {
          patchedOutbounds.add(item);
        }
      }
      config['outbounds'] = patchedOutbounds;
    }

    config['inbounds'] = _buildInbounds(
      settings: settings,
      routing: routing,
      includeTun: includeTun,
      isAndroid: isAndroid,
      probePort: probePort,
    );

    String? primaryOutTag;
    if (config['outbounds'] is List) {
      final outs = config['outbounds'] as List;
      for (final item in outs) {
        if (item is Map &&
            item['type']?.toString().toLowerCase() == 'selector' &&
            item['tag'] != null) {
          primaryOutTag = item['tag'].toString();
          break;
        }
      }
      if (primaryOutTag == null) {
        for (final item in outs) {
          if (item is Map && item['tag'] != null) {
            final t = item['type']?.toString().toLowerCase() ?? '';
            if (t != 'direct' && t != 'block' && t != 'dns') {
              primaryOutTag = item['tag'].toString();
              break;
            }
          }
        }
      }
    }

    if (probePort > 0) {
      final hasTsExit = settings.tailscale.enabled &&
          settings.tailscale.normalizedExitNode.isNotEmpty;
      final probeTarget =
          hasTsExit ? TailscaleConfig.kEndpointTag : primaryOutTag;
      if (probeTarget != null && probeTarget.isNotEmpty) {
        final routeMap = config['route'] is Map
            ? Map<String, dynamic>.from(config['route'] as Map)
            : <String, dynamic>{'auto_detect_interface': true};
        final rawRules = routeMap['rules'] is List
            ? List<dynamic>.from(routeMap['rules'] as List)
            : <dynamic>[];
        int insertIdx = 0;
        while (insertIdx < rawRules.length) {
          final r = rawRules[insertIdx];
          if (r is Map &&
              (r['action'] == 'sniff' || r['action'] == 'hijack-dns')) {
            insertIdx++;
          } else {
            break;
          }
        }
        rawRules.insert(insertIdx, {
          'inbound': [kProbeInboundTag],
          'outbound': probeTarget,
        });
        routeMap['rules'] = rawRules;
        config['route'] = routeMap;
      }
    }

    applyTailscaleOverlayToRawConfig(
      config,
      settings: settings,
      isAndroid: isAndroid,
      primaryOutboundTag: primaryOutTag,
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
      probePort: probePort,
    );
  }

  /// Verified uTLS fingerprints accepted by sing-box v1.14.13.
  /// Passing invalid strings such as `none` or a SHA-256 cert hash causes sing-box to reject the entire config.
  static const Set<String> _validUtlsFingerprints = <String>{
    'chrome',
    'firefox',
    'safari',
    'ios',
    'android',
    'edge',
    '360',
    'qq',
    'random',
    'randomized',
  };

  static String? _sanitizeUtlsFingerprint(String raw) {
    final fp = raw.trim().toLowerCase();
    if (fp.isEmpty || !_validUtlsFingerprints.contains(fp)) return null;
    return fp;
  }

  static bool isEndpointNode(ProxyNode node) =>
      node.protocol == ProxyProtocol.wireguard;

  /// Normalizes Hysteria2 multi-port specs (e.g. `443, 20000-50000`) into sing-box
  /// `start:end` range strings (`["443:443", "20000:50000"]`).
  static List<String> normalizeHy2ServerPorts(String raw) {
    if (raw.trim().isEmpty) return const [];
    final result = <String>[];
    for (final part in raw.split(RegExp(r'[,;]+'))) {
      final s = part.trim().replaceAll('-', ':');
      if (s.isEmpty) continue;
      if (RegExp(r'^\d+$').hasMatch(s)) {
        final p = int.tryParse(s);
        if (p != null && p >= 1 && p <= 65535) {
          result.add('$p:$p');
        }
      } else if (RegExp(r'^\d+:\d+$').hasMatch(s)) {
        result.add(s);
      }
    }
    return result;
  }

  /// Compiles a WireGuard / Cloudflare WARP [ProxyNode] into a sing-box v1.11–v1.14+ `endpoints` entry.
  static Map<String, dynamic> compileWireGuardEndpoint(
    ProxyNode node,
    Map<String, ProxyNode> byId,
  ) {
    final rawAddrs = node.wgLocalAddresses.isNotEmpty
        ? node.wgLocalAddresses
        : const ['172.16.0.2/32'];
    final addresses = <String>[
      for (final raw in rawAddrs)
        if (raw.trim().isNotEmpty)
          raw.contains('/')
              ? raw.trim()
              : (raw.contains(':') ? '${raw.trim()}/128' : '${raw.trim()}/32'),
    ];
    if (addresses.isEmpty) {
      addresses.add('172.16.0.2/32');
    }

    final peer = <String, dynamic>{
      'address': node.server,
      'port': node.port,
      'public_key': node.wgPublicKey,
      if (node.wgPreSharedKey.isNotEmpty)
        'pre_shared_key': node.wgPreSharedKey,
      'allowed_ips': const ['0.0.0.0/0', '::/0'],
      if (node.wgReserved.length == 3) 'reserved': node.wgReserved,
    };

    final ep = <String, dynamic>{
      'type': 'wireguard',
      'tag': node.tag,
      'address': addresses,
      'private_key': node.wgPrivateKey,
      if (node.wgMtu != null && node.wgMtu! >= 1200 && node.wgMtu! <= 9000)
        'mtu': node.wgMtu,
      'peers': [peer],
    };

    if (node.detourNodeId != null &&
        node.detourNodeId!.isNotEmpty &&
        byId.containsKey(node.detourNodeId) &&
        node.detourNodeId != node.id) {
      ep['detour'] = byId[node.detourNodeId]!.tag;
    }
    return ep;
  }

  static Map<String, dynamic> compileNodeOutbound(
    ProxyNode node,
    Map<String, ProxyNode> byId, {
    bool isEphemeralTest = false,
  }) {
    if (isEndpointNode(node)) {
      return compileWireGuardEndpoint(node, byId);
    }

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
        out['method'] = node.method.isEmpty ? 'aes-256-gcm' : node.method;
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
        final hy2Ports = normalizeHy2ServerPorts(node.serverPorts);
        if (hy2Ports.isNotEmpty) {
          out.remove('server_port');
          out['server_ports'] = hy2Ports;
          if (node.hopIntervalSec != null && node.hopIntervalSec! > 0) {
            out['hop_interval'] = '${node.hopIntervalSec}s';
          }
        }
        _attachTls(out, node, defaultTls: true);

      case ProxyProtocol.tuic:
        out['uuid'] = node.uuid;
        out['password'] = node.password;
        out['congestion_control'] =
            node.congestionControl.isEmpty ? 'bbr' : node.congestionControl;
        out['udp_relay_mode'] =
            node.udpRelayMode.isEmpty ? 'native' : node.udpRelayMode;
        _attachTls(out, node, defaultTls: true);

      case ProxyProtocol.anytls:
        out['password'] = node.password;
        if (!isEphemeralTest) {
          if (node.idleSessionCheckInterval != null &&
              node.idleSessionCheckInterval! > 0) {
            out['idle_session_check_interval'] =
                '${node.idleSessionCheckInterval}s';
          }
          if (node.idleSessionTimeout != null && node.idleSessionTimeout! > 0) {
            out['idle_session_timeout'] = '${node.idleSessionTimeout}s';
          }
          if (node.minIdleSession != null && node.minIdleSession! >= 0) {
            out['min_idle_session'] = node.minIdleSession;
          }
        } else {
          // Keep ephemeral URLTest sessions lightweight so connections close cleanly
          out['min_idle_session'] = 0;
        }
        _attachTls(out, node, defaultTls: true);

      case ProxyProtocol.tsubasa:
        out['password'] = node.password;
        out['fec'] = node.tsubasaFec;
        if (node.tsubasaLook.isNotEmpty) {
          out['look'] = node.tsubasaLook;
          final effectiveLookName = node.tsubasaLookName.trim().isNotEmpty
              ? node.tsubasaLookName.trim()
              : (node.sni.trim().isNotEmpty
                  ? node.sni.trim()
                  : 'www.cloudflare.com');
          out['look_name'] = effectiveLookName;
        } else if (node.tsubasaObfs) {
          out['obfs'] = true;
        }
        out['paths'] = node.tsubasaPaths.clamp(1, 16);
        if (node.hopIntervalSec != null && node.hopIntervalSec! > 0) {
          out['hop'] = '${node.hopIntervalSec}s';
        }

      case ProxyProtocol.wireguard:
        return compileWireGuardEndpoint(node, byId);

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
    final effectiveTls = (node.tls == TlsSecurityType.none && defaultTls)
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

    final validFp = _sanitizeUtlsFingerprint(node.fingerprint);
    if (validFp != null) {
      tlsMap['utls'] = {
        'enabled': true,
        'fingerprint': validFp,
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

    if (node.tlsFragment) {
      tlsMap['fragment'] = true;
    }
    if (node.tlsRecordFragment) {
      tlsMap['record_fragment'] = true;
    }
    if (node.echEnabled) {
      final echRaw = node.echConfig.trim();
      final echMap = <String, dynamic>{'enabled': true};
      if (echRaw.isNotEmpty) {
        if (echRaw.contains('-----BEGIN') ||
            echRaw.length > 128 ||
            echRaw.contains('/')) {
          echMap['config'] = [echRaw];
        } else {
          echMap['query_server_name'] = echRaw;
        }
      }
      tlsMap['ech'] = echMap;
    }

    out['tls'] = tlsMap;
  }

  static List<Map<String, dynamic>> _buildInbounds({
    required AppSettings settings,
    required RoutingAndDnsConfig routing,
    required bool includeTun,
    required bool isAndroid,
    int probePort = 0,
  }) {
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
          'tag': kProbeInboundTag,
          'listen': '127.0.0.1',
          'listen_port': probePort,
        },
    ];

    if (includeTun) {
      final addresses = <String>[
        '172.19.0.1/30',
        if (routing.ipv6Enabled) 'fdfe:dcba:9876::1/126',
      ];
      final effectiveMtu = isAndroid
          ? ((settings.tunMtu >= 1280 && settings.tunMtu <= 1500)
              ? settings.tunMtu
              : 1400)
          : settings.tunMtu;
      final effectiveStack = isAndroid ? 'gvisor' : settings.tunStack.singBoxValue;
      final tun = <String, dynamic>{
        'type': 'tun',
        'tag': 'tun-in',
        'address': addresses,
        'mtu': effectiveMtu,
        'auto_route': true,
        'strict_route': settings.strictRoute,
        'stack': effectiveStack,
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

  /// Builds optional sing-box `type: "hosts"` DNS server + top-priority DNS rule
  /// for enabled [CustomHostEntry] mappings.
  static ({Map<String, dynamic> server, Map<String, dynamic> rule})?
      buildCustomHostsDns(List<CustomHostEntry> customHosts) {
    final predefined = <String, List<String>>{};
    for (final h in customHosts) {
      if (!h.enabled) continue;
      final dom = h.domain.trim().toLowerCase();
      if (dom.isEmpty) continue;
      final ips = h.ipList;
      if (ips.isEmpty) continue;
      final list = predefined.putIfAbsent(dom, () => <String>[]);
      for (final ip in ips) {
        if (!list.contains(ip)) list.add(ip);
      }
    }
    if (predefined.isEmpty) return null;
    return (
      server: {
        'type': 'hosts',
        'tag': 'dns_hosts',
        'predefined': predefined,
      },
      rule: {
        'domain': predefined.keys.toList(),
        'action': 'route',
        'server': 'dns_hosts',
      },
    );
  }

  static Map<String, dynamic> _buildDns({
    required RoutingAndDnsConfig routing,
    required TailscaleConfig tailscale,
    required List<BuiltInRulePolicy> builtIns,
    required RulesetPaths rulesetPaths,
    required Set<String> usedRuleSetTags,
    required bool isAndroid,
    int probePort = 0,
  }) {
    final directEndpoint = routing.directDnsServer.trim();
    final useAndroidLocalDirect = isAndroid &&
        !directEndpoint.startsWith('https://') &&
        !directEndpoint.startsWith('tls://');

    final hostsDns = buildCustomHostsDns(routing.customHosts);

    final servers = <Map<String, dynamic>>[
      if (hostsDns != null) hostsDns.server,
      if (tailscale.enabled) buildTailscaleDnsServer(),
      if (useAndroidLocalDirect)
        {'tag': 'dns_direct', 'type': 'local'}
      else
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

    final rules = <Map<String, dynamic>>[
      if (hostsDns != null) hostsDns.rule,
      if (probePort > 0)
        {
          'inbound': [kProbeInboundTag],
          'action': 'route',
          'server': routing.preset == RoutingPreset.directAll
              ? 'dns_direct'
              : 'dns_remote',
        },
      if (tailscale.enabled) buildTailscaleDnsRule(tailscale),
    ];

    // Custom domain rules reflected in DNS first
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

    // Always resolve LAN, OS connectivity probes, and NTP servers with real direct IPs (never FakeIP)
    if (routing.dnsMode == DnsMode.fakeIp) {
      rules.add({
        'domain_suffix': fakeIpDirectBypassSuffixes,
        'action': 'route',
        'server': 'dns_direct',
      });
    }

    // Built-in category DNS rules (only in non-directAll/non-globalProxy presets, except adblock)
    final hasDomesticDirect = routing.preset != RoutingPreset.globalProxy &&
        builtIns.any(
          (p) =>
              p.enabled &&
              p.category == BuiltInRuleCategory.domesticMedia &&
              p.action == RuleActionType.direct,
        );
    if (hasDomesticDirect) {
      rules.add({
        'domain': domesticHttpDnsDomains,
        'action': 'route',
        'server': 'dns_direct',
      });
    }
    for (final policy in builtIns) {
      if (!policy.enabled) continue;
      final isAd = policy.category == BuiltInRuleCategory.adBlock;
      if (!isAd &&
          (routing.preset == RoutingPreset.globalProxy ||
              routing.preset == RoutingPreset.directAll)) {
        continue;
      }
      if (policy.category == BuiltInRuleCategory.domesticMedia) {
        rules.add({
          'domain_suffix': domesticMediaExtraSuffixes,
          'action': 'route',
          'server': policy.action == RuleActionType.direct
              ? 'dns_direct'
              : (routing.dnsMode == DnsMode.fakeIp
                  ? 'dns_fakeip'
                  : 'dns_remote'),
        });
      }
      final availableTags =
          policy.category.dnsRuleSetTags.where(rulesetPaths.has).toList();
      if (availableTags.isEmpty) continue;
      usedRuleSetTags.addAll(availableTags);

      switch (policy.action) {
        case RuleActionType.reject:
          rules.add({'rule_set': availableTags, 'action': 'reject'});
        case RuleActionType.direct:
          rules.add({
            'rule_set': availableTags,
            'action': 'route',
            'server': 'dns_direct',
          });
        case RuleActionType.proxy:
        case RuleActionType.specificNode:
          rules.add({
            'rule_set': availableTags,
            'action': 'route',
            'server': routing.dnsMode == DnsMode.fakeIp
                ? 'dns_fakeip'
                : 'dns_remote',
          });
      }
    }

    final effectiveFinal = routing.effectiveFinalAction;
    final finalUsesProxy = effectiveFinal != RuleActionType.direct;
    String finalDns;
    switch (routing.preset) {
      case RoutingPreset.bypassLanAndCn:
        if (rulesetPaths.has('geosite-cn')) {
          usedRuleSetTags.add('geosite-cn');
          rules.add({
            'rule_set': ['geosite-cn'],
            'action': 'route',
            'server': 'dns_direct',
          });
        }
        if (routing.dnsMode == DnsMode.fakeIp && finalUsesProxy) {
          rules.add({
            'query_type': ['A', 'AAAA'],
            'action': 'route',
            'server': 'dns_fakeip',
          });
        }
        finalDns = finalUsesProxy ? 'dns_remote' : 'dns_direct';

      case RoutingPreset.gfwOnly:
        if (rulesetPaths.has('geosite-geolocation-!cn')) {
          usedRuleSetTags.add('geosite-geolocation-!cn');
          rules.add({
            'rule_set': ['geosite-geolocation-!cn'],
            'action': 'route',
            'server': routing.dnsMode == DnsMode.fakeIp
                ? 'dns_fakeip'
                : 'dns_remote',
          });
        }
        if (routing.dnsMode == DnsMode.fakeIp && finalUsesProxy) {
          rules.add({
            'query_type': ['A', 'AAAA'],
            'action': 'route',
            'server': 'dns_fakeip',
          });
        }
        finalDns = finalUsesProxy ? 'dns_remote' : 'dns_direct';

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

  static Map<String, dynamic> buildDnsServerEntry({
    required String tag,
    required String endpoint,
    required String? detour,
    bool preferHttps = false,
  }) =>
      _buildDnsServer(
        tag: tag,
        endpoint: endpoint,
        detour: detour,
        preferHttps: preferHttps,
      );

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
      var host = trimmed.isEmpty ? '223.5.5.5' : trimmed;
      var port = 53;
      final colonIdx = host.lastIndexOf(':');
      if (colonIdx > 0 && !host.contains(']')) {
        final maybePort = int.tryParse(host.substring(colonIdx + 1));
        if (maybePort != null && maybePort > 0 && maybePort <= 65535) {
          host = host.substring(0, colonIdx);
          port = maybePort;
        }
      }
      map = {
        'tag': tag,
        'type': 'udp',
        'server': host,
        'server_port': port,
      };
    }

    if (detour != null && detour.isNotEmpty) {
      map['detour'] = detour;
    }
    return map;
  }

  static String _remoteRuleSetTag(CustomRemoteRuleSet rs) {
    final base = rs.id.isNotEmpty
        ? rs.id
        : rs.tag.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return 'remote_$base';
  }

  static Map<String, dynamic> _buildRoute({
    required RoutingAndDnsConfig routing,
    required TailscaleConfig tailscale,
    required List<BuiltInRulePolicy> builtIns,
    required RulesetPaths rulesetPaths,
    required Map<String, ProxyNode> byId,
    required bool isAndroid,
    required Set<String> usedRuleSetTags,
    int probePort = 0,
  }) {
    final hasTailscaleExitNode =
        tailscale.enabled && tailscale.normalizedExitNode.isNotEmpty;
    final allowLocalLan =
        !hasTailscaleExitNode || tailscale.exitNodeAllowLanAccess;

    final rules = <Map<String, dynamic>>[
      if (routing.sniffEnabled) {'action': 'sniff', 'timeout': '100ms'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      if (probePort > 0)
        {
          'inbound': [kProbeInboundTag],
          'outbound': hasTailscaleExitNode
              ? TailscaleConfig.kEndpointTag
              : (routing.preset == RoutingPreset.directAll
                  ? 'direct'
                  : 'proxy'),
        },
      if (tailscale.enabled) ...buildTailscaleTopRouteRules(tailscale),
      if (allowLocalLan) {'ip_is_private': true, 'outbound': 'direct'},
    ];

    // 1. User custom rules (highest priority)
    for (final rule in routing.customRules) {
      if (!rule.enabled || rule.value.trim().isEmpty) continue;
      final compiled =
          _compileCustomRouteRule(rule, byId, rulesetPaths, usedRuleSetTags);
      if (compiled != null) {
        rules.add(compiled);
      }
    }

    // 1b. User custom external remote `.srs`/`.json` rule-sets
    for (final rs in routing.customRemoteRuleSets) {
      final url = rs.url.trim();
      if (!rs.enabled ||
          (!url.startsWith('http://') && !url.startsWith('https://'))) {
        continue;
      }
      final tag = _remoteRuleSetTag(rs);
      final map = <String, dynamic>{
        'rule_set': [tag],
      };
      switch (rs.action) {
        case RuleActionType.reject:
          map['action'] = 'reject';
        case RuleActionType.direct:
          map['outbound'] = 'direct';
        case RuleActionType.proxy:
          map['outbound'] = 'proxy';
        case RuleActionType.specificNode:
          final target =
              rs.targetNodeId != null ? byId[rs.targetNodeId] : null;
          map['outbound'] = target?.tag ?? 'proxy';
      }
      rules.add(map);
    }

    // 1c. Reject proxy-bound QUIC / UDP:443 after user custom rules while preserving domestic direct QUIC
    rules.addAll(
      buildQuicBlockRules(
        routing: routing,
        rulesetPaths: rulesetPaths,
        usedRuleSetTags: usedRuleSetTags,
      ),
    );

    // 2. Built-in 32 ultra-granular rule categories
    final hasDomesticDirect = !hasTailscaleExitNode &&
        routing.preset != RoutingPreset.globalProxy &&
        builtIns.any(
          (p) =>
              p.enabled &&
              p.category == BuiltInRuleCategory.domesticMedia &&
              p.action == RuleActionType.direct,
        );
    if (hasDomesticDirect) {
      // Prevent geosite-category-ads-all from blocking major domestic HTTPDNS & core CDN assets
      rules.add({
        'domain': domesticHttpDnsDomains,
        'outbound': 'direct',
      });
    }
    for (final policy in builtIns) {
      if (!policy.enabled) continue;
      if (hasTailscaleExitNode &&
          policy.category != BuiltInRuleCategory.adBlock) {
        continue;
      }
      final isAlwaysHonored = policy.category == BuiltInRuleCategory.adBlock ||
          policy.category == BuiltInRuleCategory.privateLan ||
          policy.category == BuiltInRuleCategory.btPtDirect;
      final hasSpecificNode = policy.action == RuleActionType.specificNode &&
          policy.targetNodeId != null &&
          byId.containsKey(policy.targetNodeId);
      if (!isAlwaysHonored &&
          !hasSpecificNode &&
          (routing.preset == RoutingPreset.globalProxy ||
              routing.preset == RoutingPreset.directAll)) {
        continue;
      }

      Map<String, dynamic> attachAction(Map<String, dynamic> base) {
        switch (policy.action) {
          case RuleActionType.reject:
            return {...base, 'action': 'reject'};
          case RuleActionType.direct:
            return {...base, 'outbound': 'direct'};
          case RuleActionType.proxy:
            return {...base, 'outbound': 'proxy'};
          case RuleActionType.specificNode:
            final target =
                policy.targetNodeId != null ? byId[policy.targetNodeId] : null;
            return {...base, 'outbound': target?.tag ?? 'proxy'};
        }
      }

      // Supplement missing ByteDance image CDN suffixes for Domestic Media
      if (policy.category == BuiltInRuleCategory.domesticMedia) {
        rules.add(attachAction({
          'domain_suffix': domesticMediaExtraSuffixes,
        }));
      }

      // Protocol-level BitTorrent / PT guard (catches raw BT/uTP peers beyond tracker domains!)
      if (policy.category == BuiltInRuleCategory.btPtDirect) {
        rules.add(attachAction({'protocol': 'bittorrent'}));
      }

      // Guarantee Telegram raw DC IPv4/IPv6 CIDRs, domains & Android client packages match
      // immediately even before .srs lookup or in GFW-only mode!
      if (policy.category == BuiltInRuleCategory.telegram) {
        rules.add(attachAction({'ip_cidr': telegramCidrs}));
        rules.add(attachAction({'domain_suffix': telegramDomains}));
        if (isAndroid) {
          rules.add(attachAction({'package_name': telegramAndroidPackages}));
        }
      }

      final availableTags =
          policy.category.ruleSetTags.where(rulesetPaths.has).toList();
      if (availableTags.isEmpty) continue;
      usedRuleSetTags.addAll(availableTags);
      rules.add(attachAction({'rule_set': availableTags}));
    }

    // 3. Preset base rules & final outbound
    if (!hasTailscaleExitNode) {
      switch (routing.preset) {
        case RoutingPreset.bypassLanAndCn:
          final cnTags = <String>[
            if (rulesetPaths.has('geosite-cn')) 'geosite-cn',
            if (rulesetPaths.has('geoip-cn')) 'geoip-cn',
          ];
          if (cnTags.isNotEmpty) {
            usedRuleSetTags.addAll(cnTags);
            rules.add({'rule_set': cnTags, 'outbound': 'direct'});
          }

        case RoutingPreset.gfwOnly:
          if (rulesetPaths.has('geosite-geolocation-!cn')) {
            usedRuleSetTags.add('geosite-geolocation-!cn');
            rules.add({
              'rule_set': ['geosite-geolocation-!cn'],
              'outbound': 'proxy',
            });
          }

        case RoutingPreset.globalProxy:
        case RoutingPreset.directAll:
          break;
      }
    }

    final String finalOutbound = hasTailscaleExitNode
        ? TailscaleConfig.kEndpointTag
        : switch (routing.effectiveFinalAction) {
            RuleActionType.direct => 'direct',
            RuleActionType.specificNode =>
              (routing.finalTargetNodeId != null
                      ? byId[routing.finalTargetNodeId]?.tag
                      : null) ??
                  'proxy',
            RuleActionType.proxy || RuleActionType.reject => 'proxy',
          };

    return {
      'auto_detect_interface': true,
      'default_domain_resolver': 'dns_direct',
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
      RuleMatchType.domainRegex => {'domain_regex': [val]},
      _ => null,
    };
  }

  static Map<String, dynamic>? _buildCustomMatchFields(
    CustomRouteRule rule,
    RulesetPaths rulesetPaths,
    Set<String> usedRuleSetTags,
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
      case RuleMatchType.domainRegex:
        map['domain_regex'] = [val];
      case RuleMatchType.ipCidr:
        final cidr = val.contains('/')
            ? val
            : (val.contains(':') ? '$val/128' : '$val/32');
        map['ip_cidr'] = [cidr];
      case RuleMatchType.port:
        final single = int.tryParse(val);
        if (single != null && single > 0 && single <= 65535) {
          map['port'] = [single];
        } else if (val.contains(':') || val.contains('-')) {
          map['port_range'] = [val.replaceAll('-', ':')];
        } else {
          final ports = val
              .split(',')
              .map((s) => int.tryParse(s.trim()))
              .whereType<int>()
              .where((p) => p > 0 && p <= 65535)
              .toList();
          if (ports.isEmpty) return null;
          map['port'] = ports;
        }
      case RuleMatchType.packageName:
        map['package_name'] = [val];
      case RuleMatchType.processName:
        map['process_name'] = [val];
      case RuleMatchType.geoSite:
        final tag = val.startsWith('geosite-') ? val : 'geosite-$val';
        if (!rulesetPaths.has(tag)) return null;
        usedRuleSetTags.add(tag);
        map['rule_set'] = [tag];
      case RuleMatchType.geoIp:
        final tag = val.startsWith('geoip-') ? val : 'geoip-$val';
        if (!rulesetPaths.has(tag)) return null;
        usedRuleSetTags.add(tag);
        map['rule_set'] = [tag];
    }
    return map;
  }

  static Map<String, dynamic>? _compileCustomRouteRule(
    CustomRouteRule rule,
    Map<String, ProxyNode> byId,
    RulesetPaths rulesetPaths,
    Set<String> usedRuleSetTags,
  ) {
    final map = _buildCustomMatchFields(rule, rulesetPaths, usedRuleSetTags);
    if (map == null) return null;

    switch (rule.action) {
      case RuleActionType.reject:
        map['action'] = 'reject';
      case RuleActionType.direct:
        map['outbound'] = 'direct';
      case RuleActionType.proxy:
        map['outbound'] = 'proxy';
      case RuleActionType.specificNode:
        final target =
            rule.targetNodeId != null ? byId[rule.targetNodeId] : null;
        map['outbound'] = target?.tag ?? 'proxy';
    }
    return map;
  }

  /// Compiles a user custom rule for top-priority overlay inside Full Clash Profile mode.
  static Map<String, dynamic>? compileCustomRuleForFullProfile({
    required CustomRouteRule rule,
    required String primaryTag,
    required Set<String> validOutboundTags,
    required Map<String, ProxyNode> allNodesById,
    required RulesetPaths rulesetPaths,
    required Set<String> usedRuleSetTags,
  }) {
    final map = _buildCustomMatchFields(rule, rulesetPaths, usedRuleSetTags);
    if (map == null) return null;

    switch (rule.action) {
      case RuleActionType.reject:
        map['action'] = 'reject';
      case RuleActionType.direct:
        map['outbound'] = 'direct';
      case RuleActionType.proxy:
        map['outbound'] = primaryTag;
      case RuleActionType.specificNode:
        final target =
            rule.targetNodeId != null ? allNodesById[rule.targetNodeId] : null;
        final targetTag =
            target != null && validOutboundTags.contains(target.name)
                ? target.name
                : primaryTag;
        map['outbound'] = targetTag;
    }
    return map;
  }
}
