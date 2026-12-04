import 'package:yaml/yaml.dart';

import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../utils/formatters.dart';

class ClashYamlParseResult {
  const ClashYamlParseResult({
    required this.nodes,
    required this.hasGroupsOrRules,
  });

  final List<ProxyNode> nodes;
  final bool hasGroupsOrRules;
}

/// Parses Clash / Mihomo YAML subscription documents into unified [ProxyNode]s.
class ClashYamlParser {
  static ClashYamlParseResult? parse(
    String yamlText, {
    String groupId = 'default',
  }) {
    final doc = loadYaml(yamlText);
    if (doc is! YamlMap) return null;

    final rawProxies = doc['proxies'] ?? doc['Proxies'] ?? doc['Proxy'];
    final rawGroups =
        doc['proxy-groups'] ?? doc['Proxy Group'] ?? doc['proxy_groups'];
    final rawRules = doc['rules'] ?? doc['Rule'];
    final hasGroups = rawGroups is YamlList && rawGroups.isNotEmpty;
    final hasRules = rawRules is YamlList && rawRules.isNotEmpty;

    if (rawProxies is! YamlList) {
      if (hasGroups || hasRules) {
        return const ClashYamlParseResult(nodes: [], hasGroupsOrRules: true);
      }
      return null;
    }

    final nodes = <ProxyNode>[];
    for (final item in rawProxies) {
      if (item is! YamlMap) continue;
      final node = _parseProxyMap(item, groupId);
      if (node != null) {
        nodes.add(node);
      }
    }

    return ClashYamlParseResult(
      nodes: nodes,
      hasGroupsOrRules: hasGroups || hasRules,
    );
  }

  static ProxyNode? _parseProxyMap(YamlMap m, String groupId) {
    final typeStr = m['type']?.toString().toLowerCase().trim() ?? '';
    final server = m['server']?.toString().trim() ?? '';
    final port = (m['port'] as num?)?.toInt() ??
        int.tryParse(m['port']?.toString() ?? '') ??
        0;
    if (server.isEmpty || port <= 0) return null;

    final name = m['name']?.toString().trim().isNotEmpty == true
        ? m['name'].toString().trim()
        : '$server:$port';

    final protocol = switch (typeStr) {
      'vless' => ProxyProtocol.vless,
      'vmess' => ProxyProtocol.vmess,
      'trojan' => ProxyProtocol.trojan,
      'ss' || 'shadowsocks' => ProxyProtocol.shadowsocks,
      'hysteria2' || 'hy2' => ProxyProtocol.hysteria2,
      'tuic' => ProxyProtocol.tuic,
      'anytls' || 'any_tls' => ProxyProtocol.anytls,
      'socks5' || 'socks' => ProxyProtocol.socks,
      'http' || 'https' => ProxyProtocol.http,
      _ => null,
    };
    if (protocol == null) return null;

    final transport = TransportType.fromString(m['network']?.toString());
    String path = '';
    String host = '';
    String serviceName = '';
    final headers = <String, String>{};

    final wsOpts = m['ws-opts'];
    if (wsOpts is YamlMap) {
      path = wsOpts['path']?.toString() ?? '';
      final wsHeaders = wsOpts['headers'];
      if (wsHeaders is YamlMap) {
        for (final entry in wsHeaders.entries) {
          headers[entry.key.toString()] = entry.value.toString();
        }
        host = headers['Host'] ?? headers['host'] ?? '';
      }
    }

    final grpcOpts = m['grpc-opts'];
    if (grpcOpts is YamlMap) {
      serviceName = grpcOpts['grpc-service-name']?.toString() ?? '';
    }

    final h2Opts = m['h2-opts'];
    if (h2Opts is YamlMap) {
      path = h2Opts['path']?.toString() ?? path;
      final h2Host = h2Opts['host'];
      if (h2Host is YamlList && h2Host.isNotEmpty) {
        host = h2Host.first.toString();
      } else if (h2Host is String) {
        host = h2Host;
      }
    }

    final realityOpts = m['reality-opts'];
    String realityPbk = '';
    String realitySid = '';
    if (realityOpts is YamlMap) {
      realityPbk = realityOpts['public-key']?.toString() ?? '';
      realitySid = realityOpts['short-id']?.toString() ?? '';
    }

    TlsSecurityType tls = TlsSecurityType.none;
    if (realityPbk.isNotEmpty) {
      tls = TlsSecurityType.reality;
    } else if (m['tls'] == true ||
        protocol == ProxyProtocol.trojan ||
        protocol == ProxyProtocol.hysteria2 ||
        protocol == ProxyProtocol.tuic ||
        protocol == ProxyProtocol.anytls) {
      tls = TlsSecurityType.tls;
    }

    final sni = _firstNonEmpty([
          m['servername'],
          m['sni'],
        ]) ??
        (tls != TlsSecurityType.none ? server : '');

    final alpn = <String>[];
    final rawAlpn = m['alpn'];
    if (rawAlpn is YamlList) {
      alpn.addAll(
        rawAlpn.map((e) => e.toString().trim()).where((e) => e.isNotEmpty),
      );
    } else if (rawAlpn is String && rawAlpn.isNotEmpty) {
      alpn.addAll(
        rawAlpn.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty),
      );
    }

    final rawClientFp = m['client-fingerprint']?.toString().trim() ?? '';

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: name,
      protocol: protocol,
      server: server,
      port: port,
      uuid: m['uuid']?.toString() ?? '',
      password: m['password']?.toString() ?? '',
      username: m['username']?.toString() ?? '',
      method: m['cipher']?.toString() ?? '',
      flow: m['flow']?.toString() ?? '',
      alterId: (m['alterId'] as num?)?.toInt() ?? 0,
      transport: transport,
      path: path,
      host: host,
      serviceName: serviceName,
      headers: headers,
      tls: tls,
      sni: sni,
      alpn: alpn,
      fingerprint: rawClientFp.toLowerCase() == 'none' ? '' : rawClientFp,
      allowInsecure: m['skip-cert-verify'] == true,
      realityPublicKey: realityPbk,
      realityShortId: realitySid,
      upMbps: _parseBandwidthMbps(m['up']),
      downMbps: _parseBandwidthMbps(m['down']),
      obfsType: m['obfs']?.toString() ?? '',
      obfsPassword: m['obfs-password']?.toString() ?? '',
      serverPorts: m['ports']?.toString() ?? '',
      congestionControl: m['congestion-controller']?.toString() ?? 'bbr',
      udpRelayMode: m['udp-relay-mode']?.toString() ?? 'native',
      idleSessionCheckInterval: _parseDurationSeconds(
        m['idle-session-check-interval'] ?? m['idle_session_check_interval'],
      ),
      idleSessionTimeout: _parseDurationSeconds(
        m['idle-session-timeout'] ?? m['idle_session_timeout'],
      ),
      minIdleSession: _parseOptionalInt(
        m['min-idle-session'] ?? m['min_idle_session'],
      ),
      plugin: m['plugin']?.toString() ?? '',
      pluginOpts: m['plugin-opts']?.toString() ?? '',
    );
  }

  static String? _firstNonEmpty(List<dynamic> candidates) {
    for (final raw in candidates) {
      if (raw == null) continue;
      final s = raw.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return null;
  }

  static int? _parseOptionalInt(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw.toString().trim());
  }

  static int? _parseDurationSeconds(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toInt();
    final str = raw.toString().trim().toLowerCase();
    if (str.isEmpty) return null;
    final direct = int.tryParse(str);
    if (direct != null) return direct;
    final match = RegExp(r'^(\d+)\s*(ms|s|m|h)$').firstMatch(str);
    if (match == null) return null;
    final val = int.tryParse(match.group(1)!);
    if (val == null) return null;
    return switch (match.group(2)) {
      'h' => val * 3600,
      'm' => val * 60,
      's' => val,
      'ms' => (val / 1000).ceil(),
      _ => val,
    };
  }

  static int? _parseBandwidthMbps(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toInt();
    final str = raw.toString().trim().toLowerCase();
    final match = RegExp(r'(\d+)').firstMatch(str);
    if (match == null) return null;
    final val = int.tryParse(match.group(1)!);
    if (val == null) return null;
    if (str.contains('gbps')) return val * 1000;
    return val;
  }
}
