import 'dart:convert';

import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../utils/formatters.dart';

/// Bidirectional parser & serializer for standard proxy share URIs:
/// vless://, vmess://, trojan://, ss://, hy2://, hysteria2://, tuic://, anytls://, wireguard://, wg://, socks://, http(s)://
class ShareUriParser {
  static ProxyNode? parseLine(
    String rawLine, {
    String groupId = 'default',
  }) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) return null;

    final schemeIdx = line.indexOf('://');
    if (schemeIdx <= 0) return null;
    final scheme = line.substring(0, schemeIdx).toLowerCase();

    try {
      return switch (scheme) {
        'vless' => _parseVless(line, groupId),
        'vmess' => _parseVmess(line, groupId),
        'trojan' => _parseTrojan(line, groupId),
        'ss' => _parseShadowsocks(line, groupId),
        'hy2' || 'hysteria2' => _parseHysteria2(line, groupId),
        'tuic' => _parseTuic(line, groupId),
        'anytls' => _parseAnyTls(line, groupId),
        'tsubasa' => _parseTsubasa(line, groupId),
        'wg' || 'wireguard' => _parseWireGuard(line, groupId),
        'socks' || 'socks5' => _parseSocks(line, groupId),
        'http' || 'https' => _parseHttp(line, groupId, scheme == 'https'),
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }

  static ProxyNode? _parseVless(String line, String groupId) {
    final uri = Uri.parse(line);
    if (uri.host.isEmpty) return null;
    final q = uri.queryParameters;
    final name = _decodeFragment(uri.fragment, '${uri.host}:${uri.port}');
    final security = TlsSecurityType.fromString(q['security']);
    final transport = TransportType.fromString(q['type']);
    final alpn = (q['alpn'] ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: name,
      protocol: ProxyProtocol.vless,
      server: uri.host,
      port: uri.hasPort ? uri.port : 443,
      uuid: Uri.decodeComponent(uri.userInfo),
      flow: q['flow'] ?? '',
      transport: transport,
      path: q['path'] ?? '',
      host: q['host'] ?? '',
      serviceName: q['serviceName'] ?? q['service_name'] ?? '',
      tls: security,
      sni: q['sni'] ?? q['peer'] ?? '',
      alpn: alpn,
      fingerprint: q['fp'] ?? q['fingerprint'] ?? '',
      allowInsecure: _isTruthy(q['allowInsecure'] ?? q['insecure']),
      realityPublicKey: q['pbk'] ?? '',
      realityShortId: q['sid'] ?? '',
      realitySpiderX: q['spx'] ?? '',
      tlsFragment: _isTruthy(q['fragment'] ?? q['tls_fragment']),
      tlsRecordFragment:
          _isTruthy(q['record_fragment'] ?? q['tls_record_fragment']),
      echEnabled: _parseEchParam(q['ech']).$1,
      echConfig: _parseEchParam(q['ech']).$2,
    );
  }

  static ProxyNode? _parseVmess(String line, String groupId) {
    final payload = line.substring('vmess://'.length).trim();
    // Standard V2RayN JSON base64 format
    if (!payload.contains('@')) {
      final decoded = utf8.decode(base64.decode(decodeBase64Flexible(payload)));
      final map = jsonDecode(decoded);
      if (map is! Map<String, dynamic>) return null;

      final server = map['add']?.toString().trim() ?? '';
      if (server.isEmpty) return null;
      final port = int.tryParse(map['port']?.toString() ?? '') ?? 443;
      final tlsStr = map['tls']?.toString().toLowerCase() ?? '';
      final tls = (tlsStr == 'tls' || tlsStr == '1' || tlsStr == 'true')
          ? TlsSecurityType.tls
          : TlsSecurityType.none;
      final net = map['net']?.toString() ?? 'tcp';
      final transport = TransportType.fromString(net);
      final alpnStr = map['alpn']?.toString() ?? '';
      final alpn = alpnStr
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();

      return ProxyNode(
        id: generateId('n'),
        groupId: groupId,
        name: (map['ps']?.toString().trim().isNotEmpty == true)
            ? map['ps'].toString().trim()
            : '$server:$port',
        protocol: ProxyProtocol.vmess,
        server: server,
        port: port,
        uuid: map['id']?.toString().trim() ?? '',
        alterId: int.tryParse(map['aid']?.toString() ?? '0') ?? 0,
        method: map['scy']?.toString().isNotEmpty == true
            ? map['scy'].toString()
            : 'auto',
        transport: transport,
        host: map['host']?.toString() ?? '',
        path: map['path']?.toString() ?? '',
        serviceName: transport == TransportType.grpc
            ? (map['path']?.toString() ?? '')
            : '',
        tls: tls,
        sni: map['sni']?.toString().isNotEmpty == true
            ? map['sni'].toString()
            : (map['host']?.toString() ?? ''),
        alpn: alpn,
        fingerprint: map['fp']?.toString() ?? '',
        allowInsecure: _isTruthy(map['skip-cert-verify']?.toString()),
      );
    }

    // Fallback URI format: vmess://uuid@host:port?...
    final uri = Uri.parse(line);
    if (uri.host.isEmpty) return null;
    final q = uri.queryParameters;
    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(uri.fragment, '${uri.host}:${uri.port}'),
      protocol: ProxyProtocol.vmess,
      server: uri.host,
      port: uri.hasPort ? uri.port : 443,
      uuid: Uri.decodeComponent(uri.userInfo),
      method: q['encryption'] ?? q['scy'] ?? 'auto',
      transport: TransportType.fromString(q['type']),
      path: q['path'] ?? '',
      host: q['host'] ?? '',
      serviceName: q['serviceName'] ?? '',
      tls: TlsSecurityType.fromString(q['security']),
      sni: q['sni'] ?? '',
      fingerprint: q['fp'] ?? '',
      allowInsecure: _isTruthy(q['allowInsecure'] ?? q['insecure']),
    );
  }

  static ProxyNode? _parseTrojan(String line, String groupId) {
    final uri = Uri.parse(line);
    if (uri.host.isEmpty) return null;
    final q = uri.queryParameters;
    final secParam = q['security'];
    final tls = secParam == null || secParam.isEmpty
        ? TlsSecurityType.tls
        : TlsSecurityType.fromString(secParam);
    final alpn = (q['alpn'] ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(uri.fragment, '${uri.host}:${uri.port}'),
      protocol: ProxyProtocol.trojan,
      server: uri.host,
      port: uri.hasPort ? uri.port : 443,
      password: Uri.decodeComponent(uri.userInfo),
      transport: TransportType.fromString(q['type']),
      path: q['path'] ?? '',
      host: q['host'] ?? '',
      serviceName: q['serviceName'] ?? '',
      tls: tls,
      sni: q['sni'] ?? q['peer'] ?? uri.host,
      alpn: alpn,
      fingerprint: q['fp'] ?? '',
      allowInsecure: _isTruthy(q['allowInsecure'] ?? q['insecure']),
      realityPublicKey: q['pbk'] ?? '',
      realityShortId: q['sid'] ?? '',
      tlsFragment: _isTruthy(q['fragment'] ?? q['tls_fragment']),
      tlsRecordFragment:
          _isTruthy(q['record_fragment'] ?? q['tls_record_fragment']),
      echEnabled: _parseEchParam(q['ech']).$1,
      echConfig: _parseEchParam(q['ech']).$2,
    );
  }

  static ProxyNode? _parseShadowsocks(String line, String groupId) {
    // Handles:
    // 1. SIP002: ss://BASE64(method:pass)@host:port/?plugin=...#name
    // 2. Plain SIP002: ss://method:pass@host:port#name
    // 3. Legacy: ss://BASE64(method:pass@host:port)#name
    var rest = line.substring('ss://'.length);
    String fragment = '';
    final hashIdx = rest.indexOf('#');
    if (hashIdx >= 0) {
      fragment = rest.substring(hashIdx + 1);
      rest = rest.substring(0, hashIdx);
    }

    String query = '';
    final qIdx = rest.indexOf('?');
    if (qIdx >= 0) {
      query = rest.substring(qIdx + 1);
      rest = rest.substring(0, qIdx);
    }

    String method = '';
    String password = '';
    String host = '';
    int port = 8388;

    if (rest.contains('@')) {
      final atIdx = rest.lastIndexOf('@');
      final userPart = rest.substring(0, atIdx);
      final hostPort = rest.substring(atIdx + 1).replaceAll('/', '');
      final decodedUser = _tryDecodeSsUserInfo(userPart);
      final colonIdx = decodedUser.indexOf(':');
      if (colonIdx <= 0) return null;
      method = decodedUser.substring(0, colonIdx);
      password = decodedUser.substring(colonIdx + 1);
      final parsedHp = _splitHostPort(hostPort);
      host = parsedHp.$1;
      port = parsedHp.$2;
    } else {
      final decoded = utf8.decode(base64.decode(decodeBase64Flexible(rest)));
      final atIdx = decoded.lastIndexOf('@');
      if (atIdx <= 0) return null;
      final userPart = decoded.substring(0, atIdx);
      final hostPort = decoded.substring(atIdx + 1);
      final colonIdx = userPart.indexOf(':');
      if (colonIdx <= 0) return null;
      method = userPart.substring(0, colonIdx);
      password = userPart.substring(colonIdx + 1);
      final parsedHp = _splitHostPort(hostPort);
      host = parsedHp.$1;
      port = parsedHp.$2;
    }

    if (host.isEmpty || port <= 0) return null;
    final queryParams =
        query.isEmpty ? const <String, String>{} : Uri.splitQueryString(query);
    String plugin = '';
    String pluginOpts = '';
    final pluginRaw = queryParams['plugin'] ?? '';
    if (pluginRaw.isNotEmpty) {
      final semiIdx = pluginRaw.indexOf(';');
      if (semiIdx >= 0) {
        plugin = pluginRaw.substring(0, semiIdx);
        pluginOpts = pluginRaw.substring(semiIdx + 1);
      } else {
        plugin = pluginRaw;
      }
    }

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(fragment, '$host:$port'),
      protocol: ProxyProtocol.shadowsocks,
      server: host,
      port: port,
      method: method.trim(),
      password: password,
      plugin: plugin,
      pluginOpts: pluginOpts,
    );
  }

  static ProxyNode? _parseHysteria2(String line, String groupId) {
    final normalized = line.replaceFirst(RegExp(r'^hy2://', caseSensitive: false), 'hysteria2://');
    final uri = Uri.parse(normalized);
    if (uri.host.isEmpty) return null;
    final q = uri.queryParameters;
    final alpn = (q['alpn'] ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(uri.fragment, '${uri.host}:${uri.port}'),
      protocol: ProxyProtocol.hysteria2,
      server: uri.host,
      port: uri.hasPort ? uri.port : 443,
      password: Uri.decodeComponent(uri.userInfo),
      tls: TlsSecurityType.tls,
      sni: q['sni'] ?? q['peer'] ?? uri.host,
      alpn: alpn,
      allowInsecure: _isTruthy(q['insecure'] ?? q['allowInsecure']),
      obfsType: q['obfs'] ?? '',
      obfsPassword: q['obfs-password'] ?? '',
      serverPorts: q['mport'] ?? q['ports'] ?? '',
      hopIntervalSec: _parseDurationSeconds(
        q['hop_interval'] ?? q['hop-interval'] ?? q['hopInterval'],
      ),
      upMbps: int.tryParse(q['upmbps'] ?? q['up'] ?? ''),
      downMbps: int.tryParse(q['downmbps'] ?? q['down'] ?? ''),
      echEnabled: _parseEchParam(q['ech']).$1,
      echConfig: _parseEchParam(q['ech']).$2,
    );
  }

  static ProxyNode? _parseTuic(String line, String groupId) {
    final uri = Uri.parse(line);
    if (uri.host.isEmpty) return null;
    final q = uri.queryParameters;
    String uuid = '';
    String password = '';
    final userInfo = Uri.decodeComponent(uri.userInfo);
    final colonIdx = userInfo.indexOf(':');
    if (colonIdx >= 0) {
      uuid = userInfo.substring(0, colonIdx);
      password = userInfo.substring(colonIdx + 1);
    } else {
      uuid = userInfo;
    }

    final alpn = (q['alpn'] ?? 'h3')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(uri.fragment, '${uri.host}:${uri.port}'),
      protocol: ProxyProtocol.tuic,
      server: uri.host,
      port: uri.hasPort ? uri.port : 443,
      uuid: uuid,
      password: password,
      tls: TlsSecurityType.tls,
      sni: q['sni'] ?? uri.host,
      alpn: alpn,
      allowInsecure: _isTruthy(q['allow_insecure'] ?? q['insecure']),
      congestionControl: q['congestion_control'] ?? 'bbr',
      udpRelayMode: q['udp_relay_mode'] ?? 'native',
    );
  }

  static ProxyNode? _parseAnyTls(String line, String groupId) {
    final uri = Uri.parse(line);
    if (uri.host.isEmpty) return null;
    final q = uri.queryParameters;
    final alpn = (q['alpn'] ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final rawFp = (q['fp'] ?? q['fingerprint'] ?? q['client-fingerprint'] ?? '')
        .trim();
    final sec = (q['security'] ?? '').trim().toLowerCase();
    final pbk = q['pbk'] ?? '';
    final tls = (sec == 'reality' || pbk.isNotEmpty)
        ? TlsSecurityType.reality
        : TlsSecurityType.tls;

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(uri.fragment, '${uri.host}:${uri.port}'),
      protocol: ProxyProtocol.anytls,
      server: uri.host,
      port: uri.hasPort ? uri.port : 443,
      password: Uri.decodeComponent(uri.userInfo),
      tls: tls,
      sni: (q['sni']?.trim().isNotEmpty == true)
          ? q['sni']!.trim()
          : ((q['peer']?.trim().isNotEmpty == true)
              ? q['peer']!.trim()
              : uri.host),
      alpn: alpn,
      fingerprint: rawFp.toLowerCase() == 'none' ? '' : rawFp,
      allowInsecure: _isTruthy(
        q['insecure'] ?? q['allowInsecure'] ?? q['allow_insecure'],
      ),
      realityPublicKey: pbk,
      realityShortId: q['sid'] ?? '',
      idleSessionCheckInterval: _parseDurationSeconds(
        q['idle_session_check_interval'] ?? q['idle-session-check-interval'],
      ),
      idleSessionTimeout: _parseDurationSeconds(
        q['idle_session_timeout'] ?? q['idle-session-timeout'],
      ),
      minIdleSession: int.tryParse(
        q['min_idle_session'] ?? q['min-idle-session'] ?? '',
      ),
      tlsFragment: _isTruthy(q['fragment'] ?? q['tls_fragment']),
      tlsRecordFragment:
          _isTruthy(q['record_fragment'] ?? q['tls_record_fragment']),
      echEnabled: _parseEchParam(q['ech']).$1,
      echConfig: _parseEchParam(q['ech']).$2,
    );
  }

  static ProxyNode? _parseWireGuard(String line, String groupId) {
    final normalized = line.replaceFirst(
      RegExp(r'^wg://', caseSensitive: false),
      'wireguard://',
    );
    final uri = Uri.parse(normalized);
    if (uri.host.isEmpty) return null;
    final q = uri.queryParameters;
    final privKey = uri.userInfo.isNotEmpty
        ? Uri.decodeComponent(uri.userInfo).trim()
        : (q['privatekey'] ?? q['private_key'] ?? q['secretkey'] ?? '').trim();
    final pubKey = (q['publickey'] ??
            q['public_key'] ??
            q['pbk'] ??
            q['peer_public_key'] ??
            '')
        .trim();
    final psk = (q['presharedkey'] ??
            q['pre_shared_key'] ??
            q['preshared_key'] ??
            q['psk'] ??
            '')
        .trim();
    final rawAddr = q['address'] ?? q['ip'] ?? q['local_address'] ?? '';
    final addresses = rawAddr
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final reserved = ProxyNode.parseWireGuardReserved(q['reserved']);
    final mtu = int.tryParse((q['mtu'] ?? '').trim());
    final port = uri.hasPort ? uri.port : 51820;

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(uri.fragment, '${uri.host}:$port'),
      protocol: ProxyProtocol.wireguard,
      server: uri.host,
      port: port,
      wgPrivateKey: privKey,
      wgPublicKey: pubKey,
      wgPreSharedKey: psk,
      wgLocalAddresses:
          addresses.isNotEmpty ? addresses : const ['172.16.0.2/32'],
      wgReserved: reserved,
      wgMtu: (mtu != null && mtu >= 1200 && mtu <= 9000) ? mtu : null,
    );
  }

  static ProxyNode? _parseTsubasa(String line, String groupId) {
    final uri = Uri.parse(line);
    if (uri.host.isEmpty) return null;
    final q = uri.queryParameters;
    final port = uri.hasPort ? uri.port : 15300;
    final password = uri.userInfo.isNotEmpty
        ? Uri.decodeComponent(uri.userInfo).trim()
        : (q['password'] ?? q['psk'] ?? '').trim();
    final fec = q['fec'] == null ? true : _isTruthy(q['fec']);
    final obfs = _isTruthy(q['obfs']);
    final rawLook = (q['look'] ?? '').trim().toLowerCase();
    final look = switch (rawLook) {
      'none' || 'off' || '0' => '',
      '' => obfs ? '' : 'quic',
      _ => rawLook,
    };
    final lookName = (q['look_name'] ?? q['sni'] ?? '').trim();
    final paths = (int.tryParse((q['paths'] ?? '').trim()) ?? 4).clamp(1, 16);
    final hopSec = _parseDurationSeconds(q['hop'] ?? q['hop_interval']);

    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(uri.fragment, '${uri.host}:$port'),
      protocol: ProxyProtocol.tsubasa,
      server: uri.host,
      port: port,
      password: password,
      tsubasaFec: fec,
      tsubasaObfs: obfs && look.isEmpty,
      tsubasaLook: look,
      tsubasaLookName: lookName,
      tsubasaPaths: paths,
      hopIntervalSec: hopSec,
    );
  }

  static (bool, String) _parseEchParam(String? raw) {
    if (raw == null || raw.trim().isEmpty) return (false, '');
    final s = raw.trim();
    final low = s.toLowerCase();
    if (low == '0' || low == 'false' || low == 'no' || low == 'off') {
      return (false, '');
    }
    if (low == '1' || low == 'true' || low == 'yes' || low == 'on') {
      return (true, '');
    }
    return (true, s);
  }

  static int? _parseDurationSeconds(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final s = raw.trim().toLowerCase();
    final direct = int.tryParse(s);
    if (direct != null) return direct;
    final match = RegExp(r'^(\d+)\s*(ms|s|m|h)$').firstMatch(s);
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

  static ProxyNode? _parseSocks(String line, String groupId) {
    final uri = Uri.parse(line);
    if (uri.host.isEmpty) return null;
    String username = '';
    String password = '';
    if (uri.userInfo.isNotEmpty) {
      final decoded = _tryDecodeSsUserInfo(uri.userInfo);
      final idx = decoded.indexOf(':');
      if (idx >= 0) {
        username = decoded.substring(0, idx);
        password = decoded.substring(idx + 1);
      } else {
        username = decoded;
      }
    }
    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(uri.fragment, '${uri.host}:${uri.port}'),
      protocol: ProxyProtocol.socks,
      server: uri.host,
      port: uri.hasPort ? uri.port : 1080,
      username: username,
      password: password,
    );
  }

  static ProxyNode? _parseHttp(String line, String groupId, bool isHttps) {
    final uri = Uri.parse(line);
    if (uri.host.isEmpty) return null;
    String username = '';
    String password = '';
    if (uri.userInfo.isNotEmpty) {
      final decoded = Uri.decodeComponent(uri.userInfo);
      final idx = decoded.indexOf(':');
      if (idx >= 0) {
        username = decoded.substring(0, idx);
        password = decoded.substring(idx + 1);
      } else {
        username = decoded;
      }
    }
    return ProxyNode(
      id: generateId('n'),
      groupId: groupId,
      name: _decodeFragment(uri.fragment, '${uri.host}:${uri.port}'),
      protocol: ProxyProtocol.http,
      server: uri.host,
      port: uri.hasPort ? uri.port : (isHttps ? 443 : 8080),
      username: username,
      password: password,
      tls: isHttps ? TlsSecurityType.tls : TlsSecurityType.none,
      sni: isHttps ? uri.host : '',
    );
  }

  /// Serializes a [ProxyNode] back into a standard share URI for QR code / clipboard export.
  static String toShareUri(ProxyNode node) {
    final frag = Uri.encodeComponent(node.name);
    final hostFormatted =
        node.server.contains(':') && !node.server.startsWith('[')
            ? '[${node.server}]'
            : node.server;

    switch (node.protocol) {
      case ProxyProtocol.vless:
        final params = <String, String>{
          'encryption': 'none',
          'security': node.tls.name,
          'type': node.transport == TransportType.httpUpgrade
              ? 'httpupgrade'
              : node.transport.name,
          if (node.flow.isNotEmpty) 'flow': node.flow,
          if (node.sni.isNotEmpty) 'sni': node.sni,
          if (node.fingerprint.isNotEmpty) 'fp': node.fingerprint,
          if (node.alpn.isNotEmpty) 'alpn': node.alpn.join(','),
          if (node.path.isNotEmpty) 'path': node.path,
          if (node.host.isNotEmpty) 'host': node.host,
          if (node.serviceName.isNotEmpty) 'serviceName': node.serviceName,
          if (node.tls == TlsSecurityType.reality &&
              node.realityPublicKey.isNotEmpty)
            'pbk': node.realityPublicKey,
          if (node.tls == TlsSecurityType.reality &&
              node.realityShortId.isNotEmpty)
            'sid': node.realityShortId,
          if (node.tls == TlsSecurityType.reality &&
              node.realitySpiderX.isNotEmpty)
            'spx': node.realitySpiderX,
          if (node.allowInsecure) 'allowInsecure': '1',
          if (node.tlsFragment) 'fragment': '1',
          if (node.tlsRecordFragment) 'record_fragment': '1',
          if (node.echEnabled)
            'ech': node.echConfig.isNotEmpty ? node.echConfig : '1',
        };
        return 'vless://${Uri.encodeComponent(node.uuid)}@$hostFormatted:${node.port}?${_encodeQuery(params)}#$frag';

      case ProxyProtocol.vmess:
        final map = <String, dynamic>{
          'v': '2',
          'ps': node.name,
          'add': node.server,
          'port': node.port,
          'id': node.uuid,
          'aid': node.alterId,
          'scy': node.method.isEmpty ? 'auto' : node.method,
          'net': node.transport == TransportType.httpUpgrade
              ? 'httpupgrade'
              : node.transport.name,
          'type': 'none',
          'host': node.host,
          'path': node.transport == TransportType.grpc
              ? node.serviceName
              : node.path,
          'tls': node.tls == TlsSecurityType.tls ? 'tls' : '',
          'sni': node.sni,
          'alpn': node.alpn.join(','),
          'fp': node.fingerprint,
        };
        return 'vmess://${base64.encode(utf8.encode(jsonEncode(map)))}';

      case ProxyProtocol.trojan:
        final params = <String, String>{
          'security': node.tls.name,
          'type': node.transport == TransportType.httpUpgrade
              ? 'httpupgrade'
              : node.transport.name,
          if (node.sni.isNotEmpty) 'sni': node.sni,
          if (node.fingerprint.isNotEmpty) 'fp': node.fingerprint,
          if (node.alpn.isNotEmpty) 'alpn': node.alpn.join(','),
          if (node.path.isNotEmpty) 'path': node.path,
          if (node.host.isNotEmpty) 'host': node.host,
          if (node.serviceName.isNotEmpty) 'serviceName': node.serviceName,
          if (node.allowInsecure) 'allowInsecure': '1',
          if (node.tlsFragment) 'fragment': '1',
          if (node.tlsRecordFragment) 'record_fragment': '1',
          if (node.echEnabled)
            'ech': node.echConfig.isNotEmpty ? node.echConfig : '1',
        };
        return 'trojan://${Uri.encodeComponent(node.password)}@$hostFormatted:${node.port}?${_encodeQuery(params)}#$frag';

      case ProxyProtocol.shadowsocks:
        final userInfo = base64Url
            .encode(utf8.encode('${node.method}:${node.password}'))
            .replaceAll('=', '');
        final pluginQuery = node.plugin.isNotEmpty
            ? '?plugin=${Uri.encodeComponent(node.pluginOpts.isNotEmpty ? '${node.plugin};${node.pluginOpts}' : node.plugin)}'
            : '';
        return 'ss://$userInfo@$hostFormatted:${node.port}$pluginQuery#$frag';

      case ProxyProtocol.hysteria2:
        final params = <String, String>{
          if (node.sni.isNotEmpty) 'sni': node.sni,
          if (node.obfsType.isNotEmpty) 'obfs': node.obfsType,
          if (node.obfsPassword.isNotEmpty) 'obfs-password': node.obfsPassword,
          if (node.serverPorts.isNotEmpty) 'mport': node.serverPorts,
          if (node.hopIntervalSec != null && node.hopIntervalSec! > 0)
            'hop_interval': '${node.hopIntervalSec}s',
          if (node.upMbps != null) 'upmbps': '${node.upMbps}',
          if (node.downMbps != null) 'downmbps': '${node.downMbps}',
          if (node.allowInsecure) 'insecure': '1',
          if (node.echEnabled)
            'ech': node.echConfig.isNotEmpty ? node.echConfig : '1',
        };
        final qStr = params.isEmpty ? '' : '?${_encodeQuery(params)}';
        return 'hysteria2://${Uri.encodeComponent(node.password)}@$hostFormatted:${node.port}$qStr#$frag';

      case ProxyProtocol.tuic:
        final params = <String, String>{
          'congestion_control': node.congestionControl,
          'udp_relay_mode': node.udpRelayMode,
          if (node.sni.isNotEmpty) 'sni': node.sni,
          if (node.alpn.isNotEmpty) 'alpn': node.alpn.join(','),
          if (node.allowInsecure) 'allow_insecure': '1',
        };
        return 'tuic://${Uri.encodeComponent(node.uuid)}:${Uri.encodeComponent(node.password)}@$hostFormatted:${node.port}?${_encodeQuery(params)}#$frag';

      case ProxyProtocol.anytls:
        final params = <String, String>{
          if (node.sni.isNotEmpty) 'sni': node.sni,
          if (node.fingerprint.isNotEmpty) 'fp': node.fingerprint,
          if (node.alpn.isNotEmpty) 'alpn': node.alpn.join(','),
          if (node.allowInsecure) 'insecure': '1',
          if (node.tls == TlsSecurityType.reality &&
              node.realityPublicKey.isNotEmpty)
            'security': 'reality',
          if (node.tls == TlsSecurityType.reality &&
              node.realityPublicKey.isNotEmpty)
            'pbk': node.realityPublicKey,
          if (node.tls == TlsSecurityType.reality &&
              node.realityShortId.isNotEmpty)
            'sid': node.realityShortId,
          if (node.idleSessionCheckInterval != null)
            'idle_session_check_interval': '${node.idleSessionCheckInterval}s',
          if (node.idleSessionTimeout != null)
            'idle_session_timeout': '${node.idleSessionTimeout}s',
          if (node.minIdleSession != null)
            'min_idle_session': '${node.minIdleSession}',
          if (node.tlsFragment) 'fragment': '1',
          if (node.tlsRecordFragment) 'record_fragment': '1',
          if (node.echEnabled)
            'ech': node.echConfig.isNotEmpty ? node.echConfig : '1',
        };
        final qStr = params.isEmpty ? '' : '?${_encodeQuery(params)}';
        return 'anytls://${Uri.encodeComponent(node.password)}@$hostFormatted:${node.port}$qStr#$frag';

      case ProxyProtocol.tsubasa:
        final lookVal = node.tsubasaLook.isEmpty ? 'none' : node.tsubasaLook;
        final params = <String, String>{
          'fec': node.tsubasaFec ? '1' : '0',
          'look': lookVal,
          if (node.tsubasaLook == 'quic' && node.tsubasaLookName.isNotEmpty)
            'sni': node.tsubasaLookName,
          if (node.tsubasaLook.isEmpty && node.tsubasaObfs) 'obfs': '1',
          'paths': '${node.tsubasaPaths.clamp(1, 16)}',
          if (node.hopIntervalSec != null && node.hopIntervalSec! > 0)
            'hop': '${node.hopIntervalSec}s',
        };
        return 'tsubasa://${Uri.encodeComponent(node.password)}@$hostFormatted:${node.port}?${_encodeQuery(params)}#$frag';

      case ProxyProtocol.wireguard:
        final params = <String, String>{
          if (node.wgPublicKey.isNotEmpty) 'publickey': node.wgPublicKey,
          if (node.wgPreSharedKey.isNotEmpty)
            'presharedkey': node.wgPreSharedKey,
          'address': (node.wgLocalAddresses.isNotEmpty
                  ? node.wgLocalAddresses
                  : const ['172.16.0.2/32'])
              .join(','),
          if (node.wgReserved.length == 3)
            'reserved': node.wgReserved.join(','),
          if (node.wgMtu != null) 'mtu': '${node.wgMtu}',
        };
        return 'wireguard://${Uri.encodeComponent(node.wgPrivateKey)}@$hostFormatted:${node.port}?${_encodeQuery(params)}#$frag';

      case ProxyProtocol.socks:
        final auth = node.username.isNotEmpty
            ? '${Uri.encodeComponent(node.username)}:${Uri.encodeComponent(node.password)}@'
            : '';
        return 'socks5://$auth$hostFormatted:${node.port}#$frag';

      case ProxyProtocol.http:
        final scheme = node.tls == TlsSecurityType.tls ? 'https' : 'http';
        final auth = node.username.isNotEmpty
            ? '${Uri.encodeComponent(node.username)}:${Uri.encodeComponent(node.password)}@'
            : '';
        return '$scheme://$auth$hostFormatted:${node.port}#$frag';
    }
  }

  static String _decodeFragment(String fragment, String fallback) {
    if (fragment.isEmpty) return fallback;
    try {
      final decoded = Uri.decodeComponent(fragment).trim();
      return decoded.isEmpty ? fallback : decoded;
    } catch (_) {
      return fragment.trim().isEmpty ? fallback : fragment.trim();
    }
  }

  static bool _isTruthy(String? val) {
    if (val == null) return false;
    final v = val.trim().toLowerCase();
    return v == '1' || v == 'true' || v == 'yes';
  }

  static String _tryDecodeSsUserInfo(String raw) {
    final unescaped = Uri.decodeComponent(raw);
    if (unescaped.contains(':')) return unescaped;
    try {
      return utf8.decode(base64.decode(decodeBase64Flexible(unescaped)));
    } catch (_) {
      return unescaped;
    }
  }

  static (String, int) _splitHostPort(String hostPort) {
    final trimmed = hostPort.trim();
    if (trimmed.startsWith('[')) {
      final endBracket = trimmed.indexOf(']');
      if (endBracket > 0) {
        final host = trimmed.substring(1, endBracket);
        final portPart = trimmed.substring(endBracket + 1);
        final port = portPart.startsWith(':')
            ? (int.tryParse(portPart.substring(1)) ?? 0)
            : 0;
        return (host, port);
      }
    }
    final lastColon = trimmed.lastIndexOf(':');
    if (lastColon <= 0) return (trimmed, 0);
    final host = trimmed.substring(0, lastColon);
    final port = int.tryParse(trimmed.substring(lastColon + 1)) ?? 0;
    return (host, port);
  }

  static String _encodeQuery(Map<String, String> params) {
    return params.entries
        .map((e) =>
            '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
  }
}
