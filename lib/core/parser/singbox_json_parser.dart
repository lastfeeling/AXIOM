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
    final endpoints = decoded['endpoints'];
    if (outbounds is! List && endpoints is! List) return null;

    final outList = outbounds is List ? outbounds : const <dynamic>[];
    final epList = endpoints is List ? endpoints : const <dynamic>[];

    final hasRouteOrGroups = decoded['route'] is Map ||
        outList.any((o) =>
            o is Map &&
            (o['type'] == 'selector' || o['type'] == 'urltest'));

    final nodes = <ProxyNode>[];
    final tagToNodeId = <String, String>{};
    final pendingDetourTags = <String, String>{};

    for (final raw in epList) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final node = _parseEndpoint(map, groupId);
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

    for (final raw in outList) {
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

  static ProxyNode? _parseEndpoint(Map<String, dynamic> m, String groupId) {
    final type = m['type']?.toString().toLowerCase() ?? '';
    if (type != 'wireguard') return null;

    Map<String, dynamic>? firstPeer;
    if (m['peers'] is List && (m['peers'] as List).isNotEmpty) {
      final p0 = (m['peers'] as List).first;
      if (p0 is Map) firstPeer = Map<String, dynamic>.from(p0);
    }

    final server =
        (firstPeer?['address'] ?? m['server'])?.toString().trim() ?? '';
    final port = ((firstPeer?['port'] ?? m['server_port']) as num?)?.toInt() ??
        ProxyProtocol.wireguard.defaultPort;
    if (server.isEmpty) return null;

    final name = m['tag']?.toString().isNotEmpty == true
        ? m['tag'].toString()
        : '$server:$port';

    final addrs = <String>[];
    if (m['address'] is List) {
      addrs.addAll(
        (m['address'] as List)
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty),
      );
    } else if (m['local_address'] is List) {
      addrs.addAll(
        (m['local_address'] as List)
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty),
      );
    } else if (m['local_address'] is String) {
      addrs.add(m['local_address'].toString().trim());
    }

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: name,
      protocol: ProxyProtocol.wireguard,
      server: server,
      port: port,
      wgPrivateKey: m['private_key']?.toString() ?? '',
      wgPublicKey:
          (firstPeer?['public_key'] ?? m['peer_public_key'])?.toString() ?? '',
      wgPreSharedKey:
          (firstPeer?['pre_shared_key'] ?? m['pre_shared_key'])?.toString() ??
              '',
      wgLocalAddresses: addrs.isNotEmpty ? addrs : const ['172.16.0.2/32'],
      wgReserved: ProxyNode.parseWireGuardReserved(
        firstPeer?['reserved'] ?? m['reserved'],
      ),
      wgMtu: (m['mtu'] as num?)?.toInt(),
    );
  }

  static ProxyNode? _parseOutbound(Map<String, dynamic> m, String groupId) {
    final type = m['type']?.toString().toLowerCase() ?? '';
    if (type == 'wireguard') {
      return _parseEndpoint(m, groupId);
    }
    final protocol = switch (type) {
      'vless' => ProxyProtocol.vless,
      'vmess' => ProxyProtocol.vmess,
      'trojan' => ProxyProtocol.trojan,
      'shadowsocks' => ProxyProtocol.shadowsocks,
      'hysteria2' => ProxyProtocol.hysteria2,
      'tuic' => ProxyProtocol.tuic,
      'anytls' => ProxyProtocol.anytls,
      'tsubasa' => ProxyProtocol.tsubasa,
      'socks' => ProxyProtocol.socks,
      'http' => ProxyProtocol.http,
      _ => null,
    };
    if (protocol == null) return null;

    final server = m['server']?.toString() ?? '';
    String serverPorts = '';
    if (m['server_ports'] is List) {
      serverPorts = (m['server_ports'] as List)
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .join(',');
    } else if (m['server_ports'] is String) {
      serverPorts = m['server_ports'].toString().trim();
    }
    int port = (m['server_port'] as num?)?.toInt() ?? 0;
    if (port <= 0 && serverPorts.isNotEmpty) {
      final firstPort = serverPorts.split(',').first.split(RegExp(r'[:-]')).first;
      port = int.tryParse(firstPort.trim()) ?? protocol.defaultPort;
    }
    if (port <= 0) port = protocol.defaultPort;
    if (server.isEmpty) return null;

    final name = m['tag']?.toString().isNotEmpty == true
        ? m['tag'].toString()
        : '$server:$port';

    // TLS / REALITY
    TlsSecurityType tlsType = protocol == ProxyProtocol.anytls
        ? TlsSecurityType.tls
        : TlsSecurityType.none;
    String sni = '';
    List<String> alpn = const [];
    String fingerprint = '';
    bool allowInsecure = false;
    String realityPbk = '';
    String realitySid = '';

    bool tlsFragment = false;
    bool tlsRecordFragment = false;
    bool echEnabled = false;
    String echConfig = '';

    final tlsMap = m['tls'];
    if (tlsMap is Map &&
        (tlsMap['enabled'] == true ||
            (protocol == ProxyProtocol.anytls && tlsMap['enabled'] != false))) {
      tlsType = TlsSecurityType.tls;
      sni = tlsMap['server_name']?.toString() ?? '';
      allowInsecure = tlsMap['insecure'] == true;
      tlsFragment = tlsMap['fragment'] == true;
      tlsRecordFragment = tlsMap['record_fragment'] == true;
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
      if (tlsMap['ech'] is Map && tlsMap['ech']['enabled'] == true) {
        echEnabled = true;
        final echMap = tlsMap['ech'] as Map;
        if (echMap['config'] is List && (echMap['config'] as List).isNotEmpty) {
          echConfig = (echMap['config'] as List).first.toString();
        } else if (echMap['config'] is String) {
          echConfig = echMap['config'].toString();
        } else if (echMap['query_server_name'] != null) {
          echConfig = echMap['query_server_name'].toString();
        }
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
      serverPorts: serverPorts,
      hopIntervalSec: _parseDurationSeconds(m['hop_interval'] ?? m['hop']),
      congestionControl: m['congestion_control']?.toString() ?? 'bbr',
      udpRelayMode: m['udp_relay_mode']?.toString() ?? 'native',
      idleSessionCheckInterval:
          _parseDurationSeconds(m['idle_session_check_interval']),
      idleSessionTimeout: _parseDurationSeconds(m['idle_session_timeout']),
      minIdleSession: (m['min_idle_session'] as num?)?.toInt(),
      plugin: m['plugin']?.toString() ?? '',
      pluginOpts: m['plugin_opts']?.toString() ?? '',
      tsubasaFec: m['fec'] != false,
      tsubasaObfs: m['obfs'] == true,
      tsubasaLook: () {
        final rawLook = m['look']?.toString().trim().toLowerCase() ?? '';
        if (rawLook == 'none') return '';
        if (rawLook.isNotEmpty) return rawLook;
        return m['obfs'] == true ? '' : (protocol == ProxyProtocol.tsubasa ? '' : 'quic');
      }(),
      tsubasaLookName: m['look_name']?.toString() ?? '',
      tsubasaPaths: ((m['paths'] as num?)?.toInt() ?? 4).clamp(1, 16),
      tlsFragment: tlsFragment,
      tlsRecordFragment: tlsRecordFragment,
      echEnabled: echEnabled,
      echConfig: echConfig,
    );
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
}
