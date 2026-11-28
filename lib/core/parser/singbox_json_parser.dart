import 'dart:convert';

import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../utils/formatters.dart';

class SingBoxJsonParseResult {
  const SingBoxJsonParseResult({
    required this.nodes,
    required this.isFullProfile,
  });

  final List<ProxyNode> nodes;
  final bool isFullProfile;
}

/// Parses native sing-box JSON configs and extracts editable [ProxyNode] outbounds.
class SingBoxJsonParser {
  static SingBoxJsonParseResult? parse(
    String jsonText, {
    String groupId = 'default',
  }) {
    final trimmed = jsonText.trim();
    if (!trimmed.startsWith('{')) return null;

    final decoded = jsonDecode(trimmed);
    if (decoded is! Map<String, dynamic>) return null;

    final outbounds = decoded['outbounds'];
    if (outbounds is! List) return null;

    final hasRouteOrGroups = decoded['route'] is Map ||
        outbounds.any((o) =>
            o is Map &&
            (o['type'] == 'selector' || o['type'] == 'urltest'));

    final nodes = <ProxyNode>[];
    final tagToNodeId = <String, String>{};
    final pendingDetourTags = <String, String>{};

    for (final raw in outbounds) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final node = _parseOutbound(map, groupId);
      if (node != null) {
        nodes.add(node);
        final tag = map['tag']?.toString();
        if (tag != null && tag.isNotEmpty) {
          tagToNodeId[tag] = node.id;
        }
        final detour = map['detour']?.toString();
        if (detour != null && detour.isNotEmpty) {
          pendingDetourTags[node.id] = detour;
        }
      }
    }

    // Resolve detour chain references if the target outbound was also imported
    final resolvedNodes = nodes.map((n) {
      final detourTag = pendingDetourTags[n.id];
      if (detourTag != null && tagToNodeId.containsKey(detourTag)) {
        return n.copyWith(detourNodeId: tagToNodeId[detourTag]);
      }
      return n;
    }).toList();

    return SingBoxJsonParseResult(
      nodes: resolvedNodes,
      isFullProfile: hasRouteOrGroups,
    );
  }

  static ProxyNode? _parseOutbound(Map<String, dynamic> m, String groupId) {
    final type = m['type']?.toString().toLowerCase() ?? '';
    final protocol = switch (type) {
      'vless' => ProxyProtocol.vless,
      'vmess' => ProxyProtocol.vmess,
      'trojan' => ProxyProtocol.trojan,
      'shadowsocks' => ProxyProtocol.shadowsocks,
      'hysteria2' => ProxyProtocol.hysteria2,
      'tuic' => ProxyProtocol.tuic,
      'socks' => ProxyProtocol.socks,
      'http' => ProxyProtocol.http,
      _ => null,
    };
    if (protocol == null) return null;

    final server = m['server']?.toString() ?? '';
    final port = (m['server_port'] as num?)?.toInt() ?? protocol.defaultPort;
    if (server.isEmpty) return null;

    final name = m['tag']?.toString().isNotEmpty == true
        ? m['tag'].toString()
        : '$server:$port';

    // TLS / REALITY
    TlsSecurityType tlsType = TlsSecurityType.none;
    String sni = '';
    List<String> alpn = const [];
    String fingerprint = '';
    bool allowInsecure = false;
    String realityPbk = '';
    String realitySid = '';

    final tlsMap = m['tls'];
    if (tlsMap is Map && tlsMap['enabled'] == true) {
      tlsType = TlsSecurityType.tls;
      sni = tlsMap['server_name']?.toString() ?? '';
      allowInsecure = tlsMap['insecure'] == true;
      if (tlsMap['alpn'] is List) {
        alpn = (tlsMap['alpn'] as List).map((e) => e.toString()).toList();
      }
      if (tlsMap['utls'] is Map && tlsMap['utls']['enabled'] == true) {
        fingerprint = tlsMap['utls']['fingerprint']?.toString() ?? '';
      }
      if (tlsMap['reality'] is Map && tlsMap['reality']['enabled'] == true) {
        tlsType = TlsSecurityType.reality;
        realityPbk = tlsMap['reality']['public_key']?.toString() ?? '';
        realitySid = tlsMap['reality']['short_id']?.toString() ?? '';
      }
    }

    // Transport
    TransportType transport = TransportType.tcp;
    String path = '';
    String host = '';
    String serviceName = '';
    final headers = <String, String>{};
    final tr = m['transport'];
    if (tr is Map) {
      transport = TransportType.fromString(tr['type']?.toString());
      path = tr['path']?.toString() ?? '';
      serviceName = tr['service_name']?.toString() ?? '';
      if (tr['host'] is String) {
        host = tr['host'].toString();
      } else if (tr['host'] is List && (tr['host'] as List).isNotEmpty) {
        host = (tr['host'] as List).first.toString();
      }
      if (tr['headers'] is Map) {
        for (final entry in (tr['headers'] as Map).entries) {
          headers[entry.key.toString()] = entry.value.toString();
        }
        if (host.isEmpty) {
          host = headers['Host'] ?? headers['host'] ?? '';
        }
      }
    }

    // Hysteria2 obfs
    String obfsType = '';
    String obfsPass = '';
    if (m['obfs'] is Map) {
      obfsType = m['obfs']['type']?.toString() ?? '';
      obfsPass = m['obfs']['password']?.toString() ?? '';
    }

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
      method: m['method']?.toString() ?? m['security']?.toString() ?? '',
      flow: m['flow']?.toString() ?? '',
      alterId: (m['alter_id'] as num?)?.toInt() ?? 0,
      transport: transport,
      path: path,
      host: host,
      serviceName: serviceName,
      headers: headers,
      tls: tlsType,
      sni: sni,
      alpn: alpn,
      fingerprint: fingerprint,
      allowInsecure: allowInsecure,
      realityPublicKey: realityPbk,
      realityShortId: realitySid,
      upMbps: (m['up_mbps'] as num?)?.toInt(),
      downMbps: (m['down_mbps'] as num?)?.toInt(),
      obfsType: obfsType,
      obfsPassword: obfsPass,
      congestionControl: m['congestion_control']?.toString() ?? 'bbr',
      udpRelayMode: m['udp_relay_mode']?.toString() ?? 'native',
      plugin: m['plugin']?.toString() ?? '',
      pluginOpts: m['plugin_opts']?.toString() ?? '',
    );
  }
}
