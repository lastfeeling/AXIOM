import 'dart:convert';

import 'proxy_protocol.dart';

class ProxyNode {
  const ProxyNode({
    required this.id,
    required this.groupId,
    required this.name,
    required this.protocol,
    required this.server,
    required this.port,
    this.uuid = '',
    this.password = '',
    this.username = '',
    this.method = '',
    this.flow = '',
    this.alterId = 0,
    this.transport = TransportType.tcp,
    this.path = '',
    this.host = '',
    this.serviceName = '',
    this.headers = const {},
    this.tls = TlsSecurityType.none,
    this.sni = '',
    this.alpn = const [],
    this.fingerprint = '',
    this.allowInsecure = false,
    this.realityPublicKey = '',
    this.realityShortId = '',
    this.realitySpiderX = '',
    this.upMbps,
    this.downMbps,
    this.obfsType = '',
    this.obfsPassword = '',
    this.serverPorts = '',
    this.hopIntervalSec,
    this.congestionControl = 'bbr',
    this.udpRelayMode = 'native',
    this.idleSessionCheckInterval,
    this.idleSessionTimeout,
    this.minIdleSession,
    this.plugin = '',
    this.pluginOpts = '',
    this.wgPrivateKey = '',
    this.wgPublicKey = '',
    this.wgPreSharedKey = '',
    this.wgLocalAddresses = const [],
    this.wgReserved = const [],
    this.wgMtu,
    this.tsubasaFec = true,
    this.tsubasaObfs = false,
    this.tsubasaLook = 'quic',
    this.tsubasaLookName = '',
    this.tsubasaPaths = 4,
    this.tlsFragment = false,
    this.tlsRecordFragment = false,
    this.echEnabled = false,
    this.echConfig = '',
    this.detourNodeId,
    this.sourceId,
    this.rawName,
    this.hiddenByFilter = false,
    this.latencyMs,
    this.tcpPingMs,
    this.lastTestedAt,
    this.rawExtra = const {},
  });

  final String id;
  final String groupId;
  final String name;
  final ProxyProtocol protocol;
  final String server;
  final int port;

  final String uuid;
  final String password;
  final String username;
  final String method;
  final String flow;
  final int alterId;

  final TransportType transport;
  final String path;
  final String host;
  final String serviceName;
  final Map<String, String> headers;

  final TlsSecurityType tls;
  final String sni;
  final List<String> alpn;
  final String fingerprint;
  final bool allowInsecure;
  final String realityPublicKey;
  final String realityShortId;
  final String realitySpiderX;

  final int? upMbps;
  final int? downMbps;
  final String obfsType;
  final String obfsPassword;
  final String serverPorts;
  final int? hopIntervalSec;

  final String congestionControl;
  final String udpRelayMode;

  /// AnyTLS session pool parameters (in seconds for intervals/timeouts).
  final int? idleSessionCheckInterval;
  final int? idleSessionTimeout;
  final int? minIdleSession;

  final String plugin;
  final String pluginOpts;

  /// WireGuard / Cloudflare WARP endpoint fields.
  final String wgPrivateKey;
  final String wgPublicKey;
  final String wgPreSharedKey;
  final List<String> wgLocalAddresses;
  final List<int> wgReserved;
  final int? wgMtu;

  /// Tsubasa Wire-310 protocol options.
  final bool tsubasaFec;
  final bool tsubasaObfs;
  final String tsubasaLook;
  final String tsubasaLookName;
  final int tsubasaPaths;

  /// Anti-censorship TLS options (sing-box v1.12+).
  final bool tlsFragment;
  final bool tlsRecordFragment;
  final bool echEnabled;
  final String echConfig;

  /// Optional upstream relay node ID (NekoBox-style chain proxy: relay -> landing).
  final String? detourNodeId;

  /// Optional sub-subscription source ID when belonging to an aggregated group.
  final String? sourceId;

  /// Original subscription node name preserved before regex renaming / prefixing / numbering.
  final String? rawName;

  /// Non-destructively hides nodes matched by group filter rules (restored instantly when filter changes).
  final bool hiddenByFilter;

  /// Real end-to-end HTTP 204 delay in ms (-1 means failed/timeout, null untested).
  final int? latencyMs;

  /// Fast TCP handshake RTT in ms (-1 means failed/timeout, null untested).
  final int? tcpPingMs;
  final DateTime? lastTestedAt;
  final Map<String, dynamic> rawExtra;

  bool get isChained => detourNodeId != null && detourNodeId!.isNotEmpty;

  String get originalName =>
      (rawName != null && rawName!.isNotEmpty) ? rawName! : name;

  String get endpointSummary => '$server:$port';

  String get tag => 'node_$id';

  ProxyNode copyWith({
    String? id,
    String? groupId,
    String? name,
    ProxyProtocol? protocol,
    String? server,
    int? port,
    String? uuid,
    String? password,
    String? username,
    String? method,
    String? flow,
    int? alterId,
    TransportType? transport,
    String? path,
    String? host,
    String? serviceName,
    Map<String, String>? headers,
    TlsSecurityType? tls,
    String? sni,
    List<String>? alpn,
    String? fingerprint,
    bool? allowInsecure,
    String? realityPublicKey,
    String? realityShortId,
    String? realitySpiderX,
    int? upMbps,
    bool clearUpMbps = false,
    int? downMbps,
    bool clearDownMbps = false,
    String? obfsType,
    String? obfsPassword,
    String? serverPorts,
    int? hopIntervalSec,
    bool clearHopInterval = false,
    String? congestionControl,
    String? udpRelayMode,
    int? idleSessionCheckInterval,
    int? idleSessionTimeout,
    int? minIdleSession,
    String? plugin,
    String? pluginOpts,
    String? wgPrivateKey,
    String? wgPublicKey,
    String? wgPreSharedKey,
    List<String>? wgLocalAddresses,
    List<int>? wgReserved,
    int? wgMtu,
    bool clearWgMtu = false,
    bool? tsubasaFec,
    bool? tsubasaObfs,
    String? tsubasaLook,
    String? tsubasaLookName,
    int? tsubasaPaths,
    bool? tlsFragment,
    bool? tlsRecordFragment,
    bool? echEnabled,
    String? echConfig,
    String? detourNodeId,
    bool clearDetour = false,
    String? sourceId,
    bool clearSourceId = false,
    String? rawName,
    bool clearRawName = false,
    bool? hiddenByFilter,
    int? latencyMs,
    bool clearLatency = false,
    int? tcpPingMs,
    bool clearTcpPing = false,
    DateTime? lastTestedAt,
    Map<String, dynamic>? rawExtra,
  }) {
    return ProxyNode(
      id: id ?? this.id,
      groupId: groupId ?? this.groupId,
      name: name ?? this.name,
      protocol: protocol ?? this.protocol,
      server: server ?? this.server,
      port: port ?? this.port,
      uuid: uuid ?? this.uuid,
      password: password ?? this.password,
      username: username ?? this.username,
      method: method ?? this.method,
      flow: flow ?? this.flow,
      alterId: alterId ?? this.alterId,
      transport: transport ?? this.transport,
      path: path ?? this.path,
      host: host ?? this.host,
      serviceName: serviceName ?? this.serviceName,
      headers: headers ?? this.headers,
      tls: tls ?? this.tls,
      sni: sni ?? this.sni,
      alpn: alpn ?? this.alpn,
      fingerprint: fingerprint ?? this.fingerprint,
      allowInsecure: allowInsecure ?? this.allowInsecure,
      realityPublicKey: realityPublicKey ?? this.realityPublicKey,
      realityShortId: realityShortId ?? this.realityShortId,
      realitySpiderX: realitySpiderX ?? this.realitySpiderX,
      upMbps: clearUpMbps ? null : (upMbps ?? this.upMbps),
      downMbps: clearDownMbps ? null : (downMbps ?? this.downMbps),
      obfsType: obfsType ?? this.obfsType,
      obfsPassword: obfsPassword ?? this.obfsPassword,
      serverPorts: serverPorts ?? this.serverPorts,
      hopIntervalSec:
          clearHopInterval ? null : (hopIntervalSec ?? this.hopIntervalSec),
      congestionControl: congestionControl ?? this.congestionControl,
      udpRelayMode: udpRelayMode ?? this.udpRelayMode,
      idleSessionCheckInterval:
          idleSessionCheckInterval ?? this.idleSessionCheckInterval,
      idleSessionTimeout: idleSessionTimeout ?? this.idleSessionTimeout,
      minIdleSession: minIdleSession ?? this.minIdleSession,
      plugin: plugin ?? this.plugin,
      pluginOpts: pluginOpts ?? this.pluginOpts,
      wgPrivateKey: wgPrivateKey ?? this.wgPrivateKey,
      wgPublicKey: wgPublicKey ?? this.wgPublicKey,
      wgPreSharedKey: wgPreSharedKey ?? this.wgPreSharedKey,
      wgLocalAddresses: wgLocalAddresses ?? this.wgLocalAddresses,
      wgReserved: wgReserved ?? this.wgReserved,
      wgMtu: clearWgMtu ? null : (wgMtu ?? this.wgMtu),
      tsubasaFec: tsubasaFec ?? this.tsubasaFec,
      tsubasaObfs: tsubasaObfs ?? this.tsubasaObfs,
      tsubasaLook: tsubasaLook ?? this.tsubasaLook,
      tsubasaLookName: tsubasaLookName ?? this.tsubasaLookName,
      tsubasaPaths: tsubasaPaths ?? this.tsubasaPaths,
      tlsFragment: tlsFragment ?? this.tlsFragment,
      tlsRecordFragment: tlsRecordFragment ?? this.tlsRecordFragment,
      echEnabled: echEnabled ?? this.echEnabled,
      echConfig: echConfig ?? this.echConfig,
      detourNodeId: clearDetour ? null : (detourNodeId ?? this.detourNodeId),
      sourceId: clearSourceId ? null : (sourceId ?? this.sourceId),
      rawName: clearRawName ? null : (rawName ?? this.rawName),
      hiddenByFilter: hiddenByFilter ?? this.hiddenByFilter,
      latencyMs: clearLatency ? null : (latencyMs ?? this.latencyMs),
      tcpPingMs: clearTcpPing ? null : (tcpPingMs ?? this.tcpPingMs),
      lastTestedAt: lastTestedAt ?? this.lastTestedAt,
      rawExtra: rawExtra ?? this.rawExtra,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'groupId': groupId,
        'name': name,
        'protocol': protocol.name,
        'server': server,
        'port': port,
        'uuid': uuid,
        'password': password,
        'username': username,
        'method': method,
        'flow': flow,
        'alterId': alterId,
        'transport': transport.name,
        'path': path,
        'host': host,
        'serviceName': serviceName,
        'headers': headers,
        'tls': tls.name,
        'sni': sni,
        'alpn': alpn,
        'fingerprint': fingerprint,
        'allowInsecure': allowInsecure,
        'realityPublicKey': realityPublicKey,
        'realityShortId': realityShortId,
        'realitySpiderX': realitySpiderX,
        'upMbps': upMbps,
        'downMbps': downMbps,
        'obfsType': obfsType,
        'obfsPassword': obfsPassword,
        'serverPorts': serverPorts,
        if (hopIntervalSec != null) 'hopIntervalSec': hopIntervalSec,
        'congestionControl': congestionControl,
        'udpRelayMode': udpRelayMode,
        if (idleSessionCheckInterval != null)
          'idleSessionCheckInterval': idleSessionCheckInterval,
        if (idleSessionTimeout != null)
          'idleSessionTimeout': idleSessionTimeout,
        if (minIdleSession != null) 'minIdleSession': minIdleSession,
        'plugin': plugin,
        'pluginOpts': pluginOpts,
        if (wgPrivateKey.isNotEmpty) 'wgPrivateKey': wgPrivateKey,
        if (wgPublicKey.isNotEmpty) 'wgPublicKey': wgPublicKey,
        if (wgPreSharedKey.isNotEmpty) 'wgPreSharedKey': wgPreSharedKey,
        if (wgLocalAddresses.isNotEmpty) 'wgLocalAddresses': wgLocalAddresses,
        if (wgReserved.isNotEmpty) 'wgReserved': wgReserved,
        if (wgMtu != null) 'wgMtu': wgMtu,
        if (!tsubasaFec) 'tsubasaFec': false,
        if (tsubasaObfs) 'tsubasaObfs': true,
        if (tsubasaLook != 'quic') 'tsubasaLook': tsubasaLook,
        if (tsubasaLookName.isNotEmpty) 'tsubasaLookName': tsubasaLookName,
        if (tsubasaPaths != 4) 'tsubasaPaths': tsubasaPaths,
        if (tlsFragment) 'tlsFragment': true,
        if (tlsRecordFragment) 'tlsRecordFragment': true,
        if (echEnabled) 'echEnabled': true,
        if (echConfig.isNotEmpty) 'echConfig': echConfig,
        'detourNodeId': detourNodeId,
        if (sourceId != null) 'sourceId': sourceId,
        if (rawName != null) 'rawName': rawName,
        if (hiddenByFilter) 'hiddenByFilter': true,
        'latencyMs': latencyMs,
        'tcpPingMs': tcpPingMs,
        'lastTestedAt': lastTestedAt?.toIso8601String(),
        'rawExtra': rawExtra,
      };

  factory ProxyNode.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final headersMap = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        headersMap[entry.key.toString()] = entry.value.toString();
      }
    }
    final rawAlpn = json['alpn'];
    final alpnList = rawAlpn is List
        ? rawAlpn.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];

    final rawWgAddrs = json['wgLocalAddresses'];
    final wgAddrs = rawWgAddrs is List
        ? rawWgAddrs
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[];
    final rawWgReserved = json['wgReserved'];
    final wgRes = rawWgReserved is List
        ? rawWgReserved
            .map((e) => (e as num?)?.toInt() ?? int.tryParse('$e') ?? 0)
            .toList()
        : <int>[];

    return ProxyNode(
      id: json['id']?.toString() ?? '',
      groupId: json['groupId']?.toString() ?? 'default',
      name: json['name']?.toString() ?? 'Unnamed',
      protocol: ProxyProtocol.fromString(json['protocol']?.toString() ?? 'vless'),
      server: json['server']?.toString() ?? '',
      port: (json['port'] as num?)?.toInt() ?? 443,
      uuid: json['uuid']?.toString() ?? '',
      password: json['password']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      method: json['method']?.toString() ?? '',
      flow: json['flow']?.toString() ?? '',
      alterId: (json['alterId'] as num?)?.toInt() ?? 0,
      transport: TransportType.fromString(json['transport']?.toString()),
      path: json['path']?.toString() ?? '',
      host: json['host']?.toString() ?? '',
      serviceName: json['serviceName']?.toString() ?? '',
      headers: headersMap,
      tls: TlsSecurityType.fromString(json['tls']?.toString()),
      sni: json['sni']?.toString() ?? '',
      alpn: alpnList,
      fingerprint: json['fingerprint']?.toString() ?? '',
      allowInsecure: json['allowInsecure'] == true,
      realityPublicKey: json['realityPublicKey']?.toString() ?? '',
      realityShortId: json['realityShortId']?.toString() ?? '',
      realitySpiderX: json['realitySpiderX']?.toString() ?? '',
      upMbps: (json['upMbps'] as num?)?.toInt(),
      downMbps: (json['downMbps'] as num?)?.toInt(),
      obfsType: json['obfsType']?.toString() ?? '',
      obfsPassword: json['obfsPassword']?.toString() ?? '',
      serverPorts: json['serverPorts']?.toString() ?? '',
      hopIntervalSec: (json['hopIntervalSec'] as num?)?.toInt(),
      congestionControl: json['congestionControl']?.toString() ?? 'bbr',
      udpRelayMode: json['udpRelayMode']?.toString() ?? 'native',
      idleSessionCheckInterval:
          (json['idleSessionCheckInterval'] as num?)?.toInt(),
      idleSessionTimeout: (json['idleSessionTimeout'] as num?)?.toInt(),
      minIdleSession: (json['minIdleSession'] as num?)?.toInt(),
      plugin: json['plugin']?.toString() ?? '',
      pluginOpts: json['pluginOpts']?.toString() ?? '',
      wgPrivateKey: json['wgPrivateKey']?.toString() ?? '',
      wgPublicKey: json['wgPublicKey']?.toString() ?? '',
      wgPreSharedKey: json['wgPreSharedKey']?.toString() ?? '',
      wgLocalAddresses: wgAddrs,
      wgReserved: wgRes,
      wgMtu: (json['wgMtu'] as num?)?.toInt(),
      tsubasaFec: json['tsubasaFec'] != false,
      tsubasaObfs: json['tsubasaObfs'] == true,
      tsubasaLook: json['tsubasaLook']?.toString() ?? 'quic',
      tsubasaLookName: json['tsubasaLookName']?.toString() ?? '',
      tsubasaPaths: ((json['tsubasaPaths'] as num?)?.toInt() ?? 4).clamp(1, 16),
      tlsFragment: json['tlsFragment'] == true,
      tlsRecordFragment: json['tlsRecordFragment'] == true,
      echEnabled: json['echEnabled'] == true,
      echConfig: json['echConfig']?.toString() ?? '',
      detourNodeId: json['detourNodeId']?.toString(),
      sourceId: json['sourceId']?.toString(),
      rawName: json['rawName']?.toString(),
      hiddenByFilter: json['hiddenByFilter'] == true,
      latencyMs: (json['latencyMs'] as num?)?.toInt(),
      tcpPingMs: (json['tcpPingMs'] as num?)?.toInt(),
      lastTestedAt: json['lastTestedAt'] != null
          ? DateTime.tryParse(json['lastTestedAt'].toString())
          : null,
      rawExtra: json['rawExtra'] is Map
          ? Map<String, dynamic>.from(json['rawExtra'] as Map)
          : const {},
    );
  }

  /// Parses WireGuard 3-byte client-id `reserved` from `[12, 34, 56]`, `"12,34,56"`, or 4-char Base64.
  static List<int> parseWireGuardReserved(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      final nums = <int>[];
      for (final item in raw) {
        final v = (item is num) ? item.toInt() : int.tryParse('$item'.trim());
        if (v == null || v < 0 || v > 255) return const [];
        nums.add(v);
      }
      return nums.length == 3 ? nums : const [];
    }
    var s = raw.toString().trim();
    if (s.startsWith('[') && s.endsWith(']')) {
      s = s.substring(1, s.length - 1).trim();
    }
    if (s.isEmpty) return const [];
    if (s.contains(',') || RegExp(r'^\d+(\s+\d+)*$').hasMatch(s)) {
      final parts = s
          .split(RegExp(r'[,\s]+'))
          .map((e) => int.tryParse(e.trim()))
          .toList();
      if (parts.length == 3 &&
          parts.every((v) => v != null && v >= 0 && v <= 255)) {
        return parts.cast<int>();
      }
      return const [];
    }
    try {
      var normalized = s.replaceAll('-', '+').replaceAll('_', '/');
      final rem = normalized.length % 4;
      if (rem > 0) {
        normalized = normalized.padRight(normalized.length + (4 - rem), '=');
      }
      final bytes = base64.decode(normalized);
      if (bytes.length == 3) {
        return List<int>.from(bytes);
      }
    } catch (_) {}
    return const [];
  }
}
