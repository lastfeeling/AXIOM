import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../l10n/app_i18n.dart';

/// Action emitted by [SmartAutoStopDecisionEngine.evaluateTransition].
enum SmartAutoStopAction {
  none,
  pauseTunnel,
  resumeTunnel,
}

/// Zero-permission physical network snapshot (IPv4 / CIDR / Gateway / Cellular).
///
/// Requires ZERO Android location permissions (`ACCESS_FINE_LOCATION` / SSID
/// are never accessed).
class PhysicalNetworkSnapshot {
  const PhysicalNetworkSnapshot({
    this.ips = const <String>[],
    this.cidrs = const <String>[],
    this.gateways = const <String>[],
    this.isCellular = false,
    this.isWifi = false,
    this.hasPhysicalNetwork = false,
    this.interfaceName = '',
    this.networkKey = 'offline',
  });

  const PhysicalNetworkSnapshot.offline()
      : ips = const <String>[],
        cidrs = const <String>[],
        gateways = const <String>[],
        isCellular = false,
        isWifi = false,
        hasPhysicalNetwork = false,
        interfaceName = '',
        networkKey = 'offline';

  final List<String> ips;
  final List<String> cidrs;
  final List<String> gateways;
  final bool isCellular;
  final bool isWifi;
  final bool hasPhysicalNetwork;
  final String interfaceName;
  final String networkKey;

  /// Derives a stable, network-scoped identifier for health scoring and override tracking.
  static String deriveNetworkKey({
    required bool hasPhysicalNetwork,
    required bool isCellular,
    required bool isWifi,
    required List<String> gateways,
    required List<String> cidrs,
    required List<String> ips,
    String interfaceName = '',
  }) {
    if (!hasPhysicalNetwork) return 'offline';
    if (isCellular && !isWifi) return 'cellular';
    if (gateways.isNotEmpty) {
      final gw = gateways.first.trim();
      if (gw.isNotEmpty) return 'gw:$gw';
    }
    final subnet = _computeCanonicalSubnet(cidrs: cidrs, ips: ips);
    if (subnet != null) return 'sub:$subnet';
    if (ips.isNotEmpty) return 'ip:${ips.first.trim()}';
    if (interfaceName.trim().isNotEmpty) return 'if:${interfaceName.trim()}';
    return 'default';
  }

  static String? _computeCanonicalSubnet({
    required List<String> cidrs,
    required List<String> ips,
  }) {
    for (final rawCidr in cidrs) {
      final parsed = SmartNetworkMatcher.parseIpv4OrCidr(rawCidr);
      if (parsed != null) {
        final effectivePrefix =
            (parsed.prefix > 0 && parsed.prefix < 32) ? parsed.prefix : 24;
        final mask = SmartNetworkMatcher.prefixToMask(effectivePrefix);
        final netIp =
            SmartNetworkMatcher.formatIpv4(parsed.ip32 & mask);
        return '$netIp/$effectivePrefix';
      }
    }
    for (final rawIp in ips) {
      final ip32 = SmartNetworkMatcher.parseIpv4(rawIp);
      if (ip32 != null) {
        final mask = SmartNetworkMatcher.prefixToMask(24);
        final netIp = SmartNetworkMatcher.formatIpv4(ip32 & mask);
        return '$netIp/24';
      }
    }
    return null;
  }

  /// Human-readable one-line summary (e.g. `192.168.5.102 · GW 192.168.5.1`,
  /// `Cellular`, or `Offline`).
  String get displaySummary {
    if (!hasPhysicalNetwork) return tr('Offline');
    if (isCellular && !isWifi) return tr('Cellular');
    if (ips.isNotEmpty && gateways.isNotEmpty) {
      return '${ips.first} \u00B7 GW ${gateways.first}';
    }
    if (ips.isNotEmpty) return ips.first;
    if (gateways.isNotEmpty) return 'GW ${gateways.first}';
    if (isCellular) return tr('Cellular');
    if (interfaceName.isNotEmpty) return interfaceName;
    return tr('Offline');
  }

  /// Quick-add rule matching the active physical default gateway (e.g. `gateway:192.168.5.1`).
  String? get suggestedGatewayRule {
    for (final gw in gateways) {
      final trimmed = gw.trim();
      if (SmartNetworkMatcher.parseIpv4(trimmed) != null) {
        return 'gateway:$trimmed';
      }
    }
    return null;
  }

  /// Quick-add rule matching the active IPv4 subnet (e.g. `192.168.5.0/24`).
  String? get suggestedSubnetRule =>
      _computeCanonicalSubnet(cidrs: cidrs, ips: ips);

  factory PhysicalNetworkSnapshot.fromMap(Map<dynamic, dynamic> map) {
    List<String> readStringList(Object? raw) {
      if (raw is List) {
        return raw
            .map((e) => e?.toString().trim() ?? '')
            .where((s) => s.isNotEmpty)
            .toList(growable: false);
      }
      if (raw is String && raw.trim().isNotEmpty) {
        return <String>[raw.trim()];
      }
      return const <String>[];
    }

    final ips = readStringList(map['ips'] ?? map['ip']);
    final cidrs = readStringList(map['cidrs'] ?? map['cidr']);
    final gateways = readStringList(map['gateways'] ?? map['gateway']);
    final isCellular = map['isCellular'] == true;
    final isWifi = map['isWifi'] == true;
    final interfaceName = map['interfaceName']?.toString().trim() ?? '';
    final hasPhysical = map['hasPhysicalNetwork'] == null
        ? (isCellular || isWifi || ips.isNotEmpty || gateways.isNotEmpty)
        : (map['hasPhysicalNetwork'] == true);
    final rawKey = map['networkKey']?.toString().trim() ?? '';
    final key = rawKey.isNotEmpty
        ? rawKey
        : deriveNetworkKey(
            hasPhysicalNetwork: hasPhysical,
            isCellular: isCellular,
            isWifi: isWifi,
            gateways: gateways,
            cidrs: cidrs,
            ips: ips,
            interfaceName: interfaceName,
          );

    return PhysicalNetworkSnapshot(
      ips: ips,
      cidrs: cidrs,
      gateways: gateways,
      isCellular: isCellular,
      isWifi: isWifi,
      hasPhysicalNetwork: hasPhysical,
      interfaceName: interfaceName,
      networkKey: key,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'ips': ips,
        'cidrs': cidrs,
        'gateways': gateways,
        'isCellular': isCellular,
        'isWifi': isWifi,
        'hasPhysicalNetwork': hasPhysicalNetwork,
        'interfaceName': interfaceName,
        'networkKey': networkKey,
      };
}

/// Pure deterministic IPv4 / CIDR / Gateway / Cellular rule matcher.
class SmartNetworkMatcher {
  SmartNetworkMatcher._();

  static final RegExp _splitPattern = RegExp(r'[,;\r\n]+');
  static final RegExp _gatewayPrefixSpacePattern =
      RegExp(r'^gateway\s*:\s*', caseSensitive: false);

  /// Parses an IPv4 address (`a.b.c.d`) into an unsigned 32-bit integer, or `null` if invalid.
  static int? parseIpv4(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    final parts = s.split('.');
    if (parts.length != 4) return null;
    var acc = 0;
    for (final part in parts) {
      if (part.isEmpty || part.length > 3) return null;
      for (var i = 0; i < part.length; i++) {
        final cu = part.codeUnitAt(i);
        if (cu < 0x30 || cu > 0x39) return null;
      }
      if (part.length > 1 && part.codeUnitAt(0) == 0x30) {
        // Reject ambiguous octal-like leading zeros (e.g. "010")
        return null;
      }
      final octet = int.tryParse(part);
      if (octet == null || octet < 0 || octet > 255) return null;
      acc = (acc << 8) | octet;
    }
    return acc & 0xFFFFFFFF;
  }

  /// Formats an unsigned 32-bit IPv4 integer back to `a.b.c.d`.
  static String formatIpv4(int ip32) {
    final a = (ip32 >>> 24) & 0xFF;
    final b = (ip32 >>> 16) & 0xFF;
    final c = (ip32 >>> 8) & 0xFF;
    final d = ip32 & 0xFF;
    return '$a.$b.$c.$d';
  }

  /// Returns a 32-bit subnet mask for [prefix] in `0..32`.
  static int prefixToMask(int prefix) {
    final p = prefix.clamp(0, 32);
    if (p == 0) return 0;
    return (0xFFFFFFFF << (32 - p)) & 0xFFFFFFFF;
  }

  /// Parses `<ipv4>` (as `/32`) or `<ipv4>/<prefix>` (`0..32`).
  static ({int ip32, int prefix, int mask})? parseIpv4OrCidr(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    final slashIdx = s.indexOf('/');
    if (slashIdx < 0) {
      final ip = parseIpv4(s);
      if (ip == null) return null;
      return (ip32: ip, prefix: 32, mask: 0xFFFFFFFF);
    }
    if (s.indexOf('/', slashIdx + 1) >= 0) return null;
    final ipPart = s.substring(0, slashIdx).trim();
    final prefixPart = s.substring(slashIdx + 1).trim();
    if (prefixPart.isEmpty || prefixPart.length > 2) return null;
    for (var i = 0; i < prefixPart.length; i++) {
      final cu = prefixPart.codeUnitAt(i);
      if (cu < 0x30 || cu > 0x39) return null;
    }
    final ip = parseIpv4(ipPart);
    final prefix = int.tryParse(prefixPart);
    if (ip == null || prefix == null || prefix < 0 || prefix > 32) {
      return null;
    }
    return (ip32: ip, prefix: prefix, mask: prefixToMask(prefix));
  }

  static String _canonicalizeToken(String raw) {
    var t = raw.trim().toLowerCase();
    if (t.isEmpty) return '';
    t = t.replaceFirst(_gatewayPrefixSpacePattern, 'gateway:');
    return t;
  }

  /// Splits [raw] on commas, semicolons, and newlines, trims/lowercases,
  /// and deduplicates tokens while preserving insertion order.
  static List<String> normalizeRuleList(
    String raw, {
    bool dropInvalid = false,
  }) {
    if (raw.trim().isEmpty) return const <String>[];
    final seen = <String>{};
    final out = <String>[];
    for (final chunk in raw.split(_splitPattern)) {
      final token = _canonicalizeToken(chunk);
      if (token.isEmpty) continue;
      if (dropInvalid && !isValidRuleToken(token)) continue;
      if (seen.add(token)) {
        out.add(token);
      }
    }
    return out;
  }

  /// Validates a single rule token:
  /// - `cellular`
  /// - `gateway:<ipv4>` or `gateway:<ipv4>/<prefix>`
  /// - `<ipv4>` or `<ipv4>/<prefix>`
  static bool isValidRuleToken(String token) {
    final clean = _canonicalizeToken(token);
    if (clean.isEmpty) return false;
    if (clean == 'cellular') return true;
    if (clean.startsWith('gateway:')) {
      final body = clean.substring('gateway:'.length).trim();
      return parseIpv4OrCidr(body) != null;
    }
    return parseIpv4OrCidr(clean) != null;
  }

  static bool _matchesCidrAgainstList(
    ({int ip32, int prefix, int mask}) rule,
    Iterable<String> candidateIps,
  ) {
    final expected = rule.ip32 & rule.mask;
    for (final candidate in candidateIps) {
      final clean = candidate.contains('/')
          ? candidate.substring(0, candidate.indexOf('/')).trim()
          : candidate.trim();
      final ip = parseIpv4(clean);
      if (ip != null && (ip & rule.mask) == expected) {
        return true;
      }
    }
    return false;
  }

  /// Evaluates [snapshot] against [rulesText] and [stopOnCellular].
  static ({bool matched, String? matchedRule}) evaluate({
    required PhysicalNetworkSnapshot snapshot,
    required String rulesText,
    required bool stopOnCellular,
  }) {
    if (!snapshot.hasPhysicalNetwork) {
      return (matched: false, matchedRule: null);
    }

    final tokens = normalizeRuleList(rulesText);
    final allIps = <String>[
      ...snapshot.ips,
      ...snapshot.cidrs,
    ];

    for (final token in tokens) {
      if (token == 'cellular') {
        if (snapshot.isCellular) {
          return (matched: true, matchedRule: 'cellular');
        }
        continue;
      }
      if (token.startsWith('gateway:')) {
        final body = token.substring('gateway:'.length);
        final parsed = parseIpv4OrCidr(body);
        if (parsed != null &&
            _matchesCidrAgainstList(parsed, snapshot.gateways)) {
          return (matched: true, matchedRule: token);
        }
        continue;
      }
      final parsed = parseIpv4OrCidr(token);
      if (parsed != null && _matchesCidrAgainstList(parsed, allIps)) {
        return (matched: true, matchedRule: token);
      }
    }

    if (stopOnCellular && snapshot.isCellular) {
      return (matched: true, matchedRule: 'cellular');
    }

    return (matched: false, matchedRule: null);
  }
}

/// Stateful coordinator for Smart Auto-Stop pause/resume transitions and
/// network-scoped manual connect overrides.
class SmartAutoStopDecisionEngine {
  bool _isSmartPaused = false;
  String? _manualOverrideNetworkKey;
  String? _lastPausedByRule;

  bool get isSmartPaused => _isSmartPaused;
  String? get manualOverrideNetworkKey => _manualOverrideNetworkKey;
  String? get lastPausedByRule => _lastPausedByRule;

  /// Records that the user manually initiated a VPN connection on [networkKey].
  ///
  /// Prevents Smart Auto-Stop from immediately disconnecting the user while they
  /// remain on [networkKey]; clears automatically as soon as the device moves
  /// to a different physical network.
  void recordManualConnect([String? networkKey]) {
    _isSmartPaused = false;
    _lastPausedByRule = null;
    final clean = networkKey?.trim() ?? '';
    if (clean.isNotEmpty && clean != 'offline') {
      _manualOverrideNetworkKey = clean;
    } else {
      _manualOverrideNetworkKey = null;
    }
  }

  /// Records that the user manually disconnected the VPN tunnel.
  void recordManualDisconnect() {
    _isSmartPaused = false;
    _lastPausedByRule = null;
    _manualOverrideNetworkKey = null;
  }

  void reset() {
    _isSmartPaused = false;
    _lastPausedByRule = null;
    _manualOverrideNetworkKey = null;
  }

  /// Evaluates a physical network transition and returns the required tunnel action.
  ({SmartAutoStopAction action, String? matchedRule}) evaluateTransition({
    required bool enabled,
    required String rulesText,
    required bool stopOnCellular,
    required bool isTunnelActive,
    required PhysicalNetworkSnapshot snapshot,
  }) {
    if (!enabled) {
      _isSmartPaused = false;
      _lastPausedByRule = null;
      _manualOverrideNetworkKey = null;
      return (action: SmartAutoStopAction.none, matchedRule: null);
    }

    // Ignore transient offline gaps during Wi-Fi <-> Cellular handovers so
    // smart-paused state is preserved until a real physical network comes up.
    if (!snapshot.hasPhysicalNetwork) {
      return (action: SmartAutoStopAction.none, matchedRule: null);
    }

    if (_manualOverrideNetworkKey != null &&
        _manualOverrideNetworkKey != snapshot.networkKey) {
      _manualOverrideNetworkKey = null;
    }

    final eval = SmartNetworkMatcher.evaluate(
      snapshot: snapshot,
      rulesText: rulesText,
      stopOnCellular: stopOnCellular,
    );

    if (eval.matched) {
      if (_manualOverrideNetworkKey == snapshot.networkKey) {
        return (
          action: SmartAutoStopAction.none,
          matchedRule: eval.matchedRule,
        );
      }
      if (isTunnelActive) {
        _isSmartPaused = true;
        _lastPausedByRule = eval.matchedRule;
        return (
          action: SmartAutoStopAction.pauseTunnel,
          matchedRule: eval.matchedRule,
        );
      }
      if (_isSmartPaused) {
        _lastPausedByRule = eval.matchedRule;
      }
      return (
        action: SmartAutoStopAction.none,
        matchedRule: eval.matchedRule,
      );
    }

    // Non-matching physical network: auto-resume if SmartAutoStop previously paused it.
    if (_isSmartPaused) {
      _isSmartPaused = false;
      _lastPausedByRule = null;
      if (!isTunnelActive) {
        return (action: SmartAutoStopAction.resumeTunnel, matchedRule: null);
      }
    }

    return (action: SmartAutoStopAction.none, matchedRule: null);
  }
}

/// Cross-platform zero-permission physical network prober.
class PhysicalNetworkProber {
  PhysicalNetworkProber._();

  static const MethodChannel _defaultChannel =
      MethodChannel('app.mifan.client/vpn_control');

  static const List<String> _virtualNameTokens = <String>[
    'wintun',
    'singbox',
    'sing-box',
    'tun',
    'utun',
    'tailscale',
    'mihomo',
    'clash',
    'vethernet',
    'loopback',
    'wireguard',
    'zerotier',
  ];

  static final List<({int net32, int mask32})> _virtualIpv4Ranges = <({
    int net32,
    int mask32,
  })>[
    for (final cidr in const <String>[
      '0.0.0.0/8',
      '127.0.0.0/8',
      '169.254.0.0/16',
      '172.19.0.0/16',
      '198.18.0.0/15',
      '100.64.0.0/10',
    ])
      (
        net32: SmartNetworkMatcher.parseIpv4OrCidr(cidr)!.ip32 &
            SmartNetworkMatcher.parseIpv4OrCidr(cidr)!.mask,
        mask32: SmartNetworkMatcher.parseIpv4OrCidr(cidr)!.mask,
      ),
  ];

  /// Returns `true` if [name] belongs to a virtual TUN / VPN / Hyper-V adapter.
  static bool isVirtualInterfaceName(String name) {
    final lower = name.trim().toLowerCase();
    if (lower.isEmpty) return false;
    for (final token in _virtualNameTokens) {
      if (lower.contains(token)) return true;
    }
    return false;
  }

  /// Returns `true` if [ip] falls inside loopback, link-local, TUN, FakeIP, or CGNAT-TUN ranges.
  static bool isVirtualIpv4(String ip) {
    final ip32 = SmartNetworkMatcher.parseIpv4(ip);
    if (ip32 == null) return true;
    for (final range in _virtualIpv4Ranges) {
      if ((ip32 & range.mask32) == range.net32) return true;
    }
    return false;
  }

  /// Parses active IPv4 default routes (`0.0.0.0 0.0.0.0 <gateway> <interface_ip> <metric>`)
  /// from Windows `route print 0.0.0.0` output (language-independent).
  static List<({String gateway, String interfaceIp, int metric})>
      parseWindowsRoutePrint(String output) {
    final routes = <({String gateway, String interfaceIp, int metric})>[];
    final ws = RegExp(r'\s+');
    for (final rawLine in output.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (!line.startsWith('0.0.0.0')) continue;
      final parts = line.split(ws);
      if (parts.length < 4) continue;
      if (parts[0] != '0.0.0.0' || parts[1] != '0.0.0.0') continue;
      final gw = parts[2].trim();
      final ifaceIp = parts[3].trim();
      if (SmartNetworkMatcher.parseIpv4(gw) == null || isVirtualIpv4(gw)) {
        continue;
      }
      if (SmartNetworkMatcher.parseIpv4(ifaceIp) == null ||
          isVirtualIpv4(ifaceIp)) {
        continue;
      }
      final metric =
          parts.length >= 5 ? (int.tryParse(parts[4].trim()) ?? 9999) : 9999;
      routes.add((gateway: gw, interfaceIp: ifaceIp, metric: metric));
    }
    routes.sort((a, b) => a.metric.compareTo(b.metric));
    return routes;
  }

  /// Captures the current physical network snapshot without requesting location permissions.
  static Future<PhysicalNetworkSnapshot> probe({
    MethodChannel? channel,
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    if (channel == null && Platform.environment.containsKey('FLUTTER_TEST')) {
      return const PhysicalNetworkSnapshot.offline();
    }
    if (Platform.isAndroid) {
      final ch = channel ?? _defaultChannel;
      try {
        final map = await ch
            .invokeMapMethod<String, dynamic>('getPhysicalNetworkSnapshot')
            .timeout(timeout);
        if (map != null) {
          return PhysicalNetworkSnapshot.fromMap(map);
        }
      } catch (_) {
        // Gracefully fall back to NetworkInterface inspection below.
      }
    }

    return _probeViaNetworkInterfaces(timeout: timeout);
  }

  static Future<PhysicalNetworkSnapshot> _probeViaNetworkInterfaces({
    required Duration timeout,
  }) async {
    List<NetworkInterface> interfaces;
    try {
      interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
    } catch (_) {
      return const PhysicalNetworkSnapshot.offline();
    }

    final ipToInterface = <String, String>{};
    final orderedIps = <String>[];

    for (final iface in interfaces) {
      if (isVirtualInterfaceName(iface.name)) continue;
      for (final addr in iface.addresses) {
        final ip = addr.address.trim();
        if (isVirtualIpv4(ip)) continue;
        if (!ipToInterface.containsKey(ip)) {
          ipToInterface[ip] = iface.name;
          orderedIps.add(ip);
        }
      }
    }

    final gateways = <String>[];
    String primaryInterface =
        orderedIps.isNotEmpty ? (ipToInterface[orderedIps.first] ?? '') : '';

    if (Platform.isWindows && orderedIps.isNotEmpty) {
      try {
        final result = await Process.run(
          'route',
          const <String>['print', '0.0.0.0'],
          runInShell: false,
        ).timeout(timeout);
        if (result.exitCode == 0) {
          final parsedRoutes =
              parseWindowsRoutePrint(result.stdout?.toString() ?? '');
          final physicalSet = ipToInterface.keys.toSet();
          for (final r in parsedRoutes) {
            if (physicalSet.contains(r.interfaceIp)) {
              if (!gateways.contains(r.gateway)) {
                gateways.add(r.gateway);
              }
              if (orderedIps.first != r.interfaceIp) {
                orderedIps
                  ..remove(r.interfaceIp)
                  ..insert(0, r.interfaceIp);
                primaryInterface = ipToInterface[r.interfaceIp] ?? primaryInterface;
              }
            }
          }
        }
      } catch (_) {
        // Ignore route table subprocess timeout/failure; interface IPs still work.
      }
    }

    if (orderedIps.isEmpty && gateways.isEmpty) {
      return const PhysicalNetworkSnapshot.offline();
    }

    final lowerIf = primaryInterface.toLowerCase();
    final isCellular = lowerIf.contains('rmnet') ||
        lowerIf.contains('ccmni') ||
        lowerIf.contains('wwan') ||
        lowerIf.contains('cellular') ||
        lowerIf.contains('pdp_ip');
    final isWifi = !isCellular &&
        (lowerIf.contains('wi-fi') ||
            lowerIf.contains('wifi') ||
            lowerIf.contains('wlan') ||
            lowerIf.contains('wireless'));

    final cidrs = <String>[
      for (final ip in orderedIps) '$ip/24',
    ];

    final key = PhysicalNetworkSnapshot.deriveNetworkKey(
      hasPhysicalNetwork: true,
      isCellular: isCellular,
      isWifi: isWifi,
      gateways: gateways,
      cidrs: cidrs,
      ips: orderedIps,
      interfaceName: primaryInterface,
    );

    return PhysicalNetworkSnapshot(
      ips: orderedIps,
      cidrs: cidrs,
      gateways: gateways,
      isCellular: isCellular,
      isWifi: isWifi,
      hasPhysicalNetwork: true,
      interfaceName: primaryInterface,
      networkKey: key,
    );
  }
}
