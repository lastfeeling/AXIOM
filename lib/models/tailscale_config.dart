import 'dart:io';

/// Configuration model for AXIOM's embedded `sing-box` Tailscale (`tsnet`)
/// mesh endpoint, supporting both official Tailscale and self-hosted Headscale.
class TailscaleConfig {
  const TailscaleConfig({
    this.enabled = false,
    this.controlUrl = '',
    this.authKey = '',
    this.hostname = '',
    this.magicDnsSuffix = 'ts.net',
    this.ephemeral = false,
    this.advertiseTagsRaw = '',
    this.detourViaProxy = true,
    this.acceptRoutes = true,
    this.extraSubnetCidrsRaw = '',
    this.advertiseRoutesRaw = '',
    this.exitNode = '',
    this.exitNodeAllowLanAccess = true,
    this.advertiseExitNode = false,
  });

  static const String kEndpointTag = 'ts-ep';
  static const String kDnsServerTag = 'dns_tailscale';
  static const String kDefaultStateDirectory = 'tailscale';

  /// Official Tailscale CGNAT IPv4 (`100.64.0.0/10`) and ULA IPv6 (`fd7a:115c:a1e0::/48`) mesh ranges.
  static const List<String> kMeshIpv4Cidrs = <String>['100.64.0.0/10'];
  static const List<String> kMeshIpv6Cidrs = <String>['fd7a:115c:a1e0::/48'];
  static const String kMagicDnsQuad100 = '100.100.100.100';

  final bool enabled;

  /// Self-hosted Headscale URL (e.g. `https://hs.example.com`). Empty uses official Tailscale.
  final String controlUrl;

  /// Optional Pre-Auth Key (`tskey-auth-...` / Headscale preauthkey) or OAuth Client Secret (`tskey-client-...`).
  /// Empty triggers interactive browser authentication URL emission.
  final String authKey;

  /// Custom device hostname inside the tailnet. Empty uses platform default (`axiom-android` / `axiom-windows`).
  final String hostname;

  /// MagicDNS domain suffix(es), comma-separated (e.g. `ts.net` or Headscale `tailnet.example.com`).
  final String magicDnsSuffix;

  /// Registers the node as ephemeral so the control server removes it automatically when offline.
  final bool ephemeral;

  /// Comma-separated ACL tags (e.g. `tag:axiom`). Required when authenticating with an OAuth client secret.
  final String advertiseTagsRaw;

  /// Routes Tailscale control-plane & DERP handshakes through the active proxy outbound.
  final bool detourViaProxy;

  /// Accepts subnet routes advertised by other nodes in the tailnet (`accept_routes`).
  final bool acceptRoutes;

  /// Remote LAN subnet CIDRs (e.g. `192.168.50.0/24`) routed into `ts-ep` ahead of local `ip_is_private -> direct`.
  final String extraSubnetCidrsRaw;

  /// Local LAN subnet CIDRs advertised by this device to the tailnet (`advertise_routes`).
  final String advertiseRoutesRaw;

  /// Optional Exit Node IP or hostname inside the tailnet.
  final String exitNode;

  /// Keeps local physical LAN accessible directly while an [exitNode] is active.
  final bool exitNodeAllowLanAccess;

  /// Advertises this device as an Exit Node to the tailnet (mutually exclusive with [exitNode]).
  final bool advertiseExitNode;

  bool get isSelfHostedControl => normalizedControlUrl.isNotEmpty;

  bool get usesInteractiveLogin => authKey.trim().isEmpty;

  String get normalizedControlUrl {
    var raw = controlUrl.trim();
    while (raw.endsWith('/')) {
      raw = raw.substring(0, raw.length - 1);
    }
    return raw;
  }

  String get normalizedExitNode => exitNode.trim();

  /// `sing-box` forbids setting `advertise_exit_node` and `exit_node` simultaneously.
  bool get effectiveAdvertiseExitNode =>
      advertiseExitNode && normalizedExitNode.isEmpty;

  List<String> get normalizedAdvertiseTags => normalizeTags(advertiseTagsRaw);

  List<String> get normalizedExtraSubnetCidrs =>
      normalizeCidrs(extraSubnetCidrsRaw, disallowDefaultRoute: true);

  List<String> get normalizedAdvertiseRoutes =>
      normalizeCidrs(advertiseRoutesRaw, disallowDefaultRoute: true);

  List<String> get normalizedMagicDnsSuffixes =>
      normalizeMagicDnsSuffixes(magicDnsSuffix);

  String effectiveHostname({required bool isAndroid}) {
    final trimmed = sanitizeHostname(hostname);
    if (trimmed.isNotEmpty) return trimmed;
    if (isAndroid) return 'axiom-android';
    try {
      final osHost = sanitizeHostname(Platform.localHostname);
      if (osHost.isNotEmpty) return 'axiom-$osHost';
    } catch (_) {}
    return 'axiom-windows';
  }

  TailscaleConfig copyWith({
    bool? enabled,
    String? controlUrl,
    String? authKey,
    String? hostname,
    String? magicDnsSuffix,
    bool? ephemeral,
    String? advertiseTagsRaw,
    bool? detourViaProxy,
    bool? acceptRoutes,
    String? extraSubnetCidrsRaw,
    String? advertiseRoutesRaw,
    String? exitNode,
    bool? exitNodeAllowLanAccess,
    bool? advertiseExitNode,
  }) {
    return TailscaleConfig(
      enabled: enabled ?? this.enabled,
      controlUrl: controlUrl ?? this.controlUrl,
      authKey: authKey ?? this.authKey,
      hostname: hostname ?? this.hostname,
      magicDnsSuffix: magicDnsSuffix ?? this.magicDnsSuffix,
      ephemeral: ephemeral ?? this.ephemeral,
      advertiseTagsRaw: advertiseTagsRaw ?? this.advertiseTagsRaw,
      detourViaProxy: detourViaProxy ?? this.detourViaProxy,
      acceptRoutes: acceptRoutes ?? this.acceptRoutes,
      extraSubnetCidrsRaw: extraSubnetCidrsRaw ?? this.extraSubnetCidrsRaw,
      advertiseRoutesRaw: advertiseRoutesRaw ?? this.advertiseRoutesRaw,
      exitNode: exitNode ?? this.exitNode,
      exitNodeAllowLanAccess:
          exitNodeAllowLanAccess ?? this.exitNodeAllowLanAccess,
      advertiseExitNode: advertiseExitNode ?? this.advertiseExitNode,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        if (controlUrl.trim().isNotEmpty) 'controlUrl': controlUrl.trim(),
        if (authKey.trim().isNotEmpty) 'authKey': authKey.trim(),
        if (hostname.trim().isNotEmpty) 'hostname': hostname.trim(),
        if (magicDnsSuffix.trim().isNotEmpty &&
            magicDnsSuffix.trim() != 'ts.net')
          'magicDnsSuffix': magicDnsSuffix.trim(),
        if (ephemeral) 'ephemeral': true,
        if (advertiseTagsRaw.trim().isNotEmpty)
          'advertiseTagsRaw': advertiseTagsRaw.trim(),
        'detourViaProxy': detourViaProxy,
        'acceptRoutes': acceptRoutes,
        if (extraSubnetCidrsRaw.trim().isNotEmpty)
          'extraSubnetCidrsRaw': extraSubnetCidrsRaw.trim(),
        if (advertiseRoutesRaw.trim().isNotEmpty)
          'advertiseRoutesRaw': advertiseRoutesRaw.trim(),
        if (exitNode.trim().isNotEmpty) 'exitNode': exitNode.trim(),
        'exitNodeAllowLanAccess': exitNodeAllowLanAccess,
        if (advertiseExitNode) 'advertiseExitNode': true,
      };

  factory TailscaleConfig.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const TailscaleConfig();
    final rawSuffix = json['magicDnsSuffix']?.toString().trim() ?? '';
    return TailscaleConfig(
      enabled: json['enabled'] == true,
      controlUrl: json['controlUrl']?.toString().trim() ?? '',
      authKey: json['authKey']?.toString().trim() ?? '',
      hostname: json['hostname']?.toString().trim() ?? '',
      magicDnsSuffix: rawSuffix.isEmpty ? 'ts.net' : rawSuffix,
      ephemeral: json['ephemeral'] == true,
      advertiseTagsRaw: json['advertiseTagsRaw']?.toString().trim() ?? '',
      detourViaProxy: json['detourViaProxy'] != false,
      acceptRoutes: json['acceptRoutes'] != false,
      extraSubnetCidrsRaw:
          json['extraSubnetCidrsRaw']?.toString().trim() ?? '',
      advertiseRoutesRaw: json['advertiseRoutesRaw']?.toString().trim() ?? '',
      exitNode: json['exitNode']?.toString().trim() ?? '',
      exitNodeAllowLanAccess: json['exitNodeAllowLanAccess'] != false,
      advertiseExitNode: json['advertiseExitNode'] == true,
    );
  }

  bool get isDefault =>
      !enabled &&
      controlUrl.trim().isEmpty &&
      authKey.trim().isEmpty &&
      hostname.trim().isEmpty &&
      (magicDnsSuffix.trim().isEmpty || magicDnsSuffix.trim() == 'ts.net') &&
      !ephemeral &&
      advertiseTagsRaw.trim().isEmpty &&
      detourViaProxy &&
      acceptRoutes &&
      extraSubnetCidrsRaw.trim().isEmpty &&
      advertiseRoutesRaw.trim().isEmpty &&
      exitNode.trim().isEmpty &&
      exitNodeAllowLanAccess &&
      !advertiseExitNode;

  @override
  bool operator ==(Object other) =>
      other is TailscaleConfig &&
      other.enabled == enabled &&
      other.controlUrl == controlUrl &&
      other.authKey == authKey &&
      other.hostname == hostname &&
      other.magicDnsSuffix == magicDnsSuffix &&
      other.ephemeral == ephemeral &&
      other.advertiseTagsRaw == advertiseTagsRaw &&
      other.detourViaProxy == detourViaProxy &&
      other.acceptRoutes == acceptRoutes &&
      other.extraSubnetCidrsRaw == extraSubnetCidrsRaw &&
      other.advertiseRoutesRaw == advertiseRoutesRaw &&
      other.exitNode == exitNode &&
      other.exitNodeAllowLanAccess == exitNodeAllowLanAccess &&
      other.advertiseExitNode == advertiseExitNode;

  @override
  int get hashCode => Object.hash(
        enabled,
        controlUrl,
        authKey,
        hostname,
        magicDnsSuffix,
        ephemeral,
        advertiseTagsRaw,
        detourViaProxy,
        acceptRoutes,
        extraSubnetCidrsRaw,
        advertiseRoutesRaw,
        exitNode,
        exitNodeAllowLanAccess,
        advertiseExitNode,
      );

  // ==================== Parsers & Log Helpers ====================

  static String sanitizeHostname(String raw) {
    final cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9-]+'), '-')
        .replaceAll(RegExp(r'-{2,}'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (cleaned.length > 48) {
      return cleaned.substring(0, 48).replaceAll(RegExp(r'-+$'), '');
    }
    return cleaned;
  }

  static List<String> normalizeTags(String raw) {
    if (raw.trim().isEmpty) return const <String>[];
    final result = <String>[];
    for (final part in raw.split(RegExp(r'[,;\n]+'))) {
      var token = part.trim();
      if (token.isEmpty) continue;
      if (!token.startsWith('tag:')) {
        token = 'tag:$token';
      }
      final name = token.substring(4);
      if (RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]*$').hasMatch(name)) {
        if (!result.contains(token)) {
          result.add(token);
        }
      }
    }
    return result;
  }

  static List<String> normalizeMagicDnsSuffixes(String raw) {
    final suffixes = <String>['ts.net'];
    for (final part in raw.split(RegExp(r'[,\s;]+'))) {
      var s = part.trim().toLowerCase();
      while (s.startsWith('*.') || s.startsWith('.')) {
        s = s.startsWith('*.') ? s.substring(2) : s.substring(1);
      }
      while (s.endsWith('.')) {
        s = s.substring(0, s.length - 1);
      }
      if (s.isNotEmpty &&
          s.contains('.') &&
          RegExp(r'^[a-z0-9.-]+$').hasMatch(s) &&
          !suffixes.contains(s)) {
        suffixes.add(s);
      }
    }
    return suffixes;
  }

  static List<String> normalizeCidrs(
    String raw, {
    bool disallowDefaultRoute = false,
  }) {
    if (raw.trim().isEmpty) return const <String>[];
    final out = <String>[];
    for (final part in raw.split(RegExp(r'[,\n;]+'))) {
      final token = part.trim();
      if (token.isEmpty) continue;
      final normalized = _tryNormalizeSingleCidr(
        token,
        disallowDefaultRoute: disallowDefaultRoute,
      );
      if (normalized != null && !out.contains(normalized)) {
        out.add(normalized);
      }
    }
    return out;
  }

  static String? _tryNormalizeSingleCidr(
    String token, {
    required bool disallowDefaultRoute,
  }) {
    final slashIdx = token.indexOf('/');
    final addrPart =
        slashIdx >= 0 ? token.substring(0, slashIdx).trim() : token.trim();
    final parsedAddr = InternetAddress.tryParse(addrPart);
    if (parsedAddr == null) return null;

    final maxBits =
        parsedAddr.type == InternetAddressType.IPv6 ? 128 : 32;
    final int bits;
    if (slashIdx < 0) {
      bits = maxBits;
    } else {
      final parsedBits = int.tryParse(token.substring(slashIdx + 1).trim());
      if (parsedBits == null || parsedBits < 0 || parsedBits > maxBits) {
        return null;
      }
      bits = parsedBits;
    }
    if (disallowDefaultRoute && bits == 0) {
      return null;
    }
    return '${parsedAddr.address}/$bits';
  }

  static final RegExp _authUrlPattern = RegExp(
    r'Waiting for authentication:\s*(https?://\S+)',
    caseSensitive: false,
  );

  /// Extracts the interactive Tailscale / Headscale login URL from a `sing-box` log line.
  static String? extractAuthUrlFromLog(String message) {
    final match = _authUrlPattern.firstMatch(message);
    if (match == null) return null;
    final url = match.group(1)?.trim() ?? '';
    if (url.isEmpty) return null;
    return url.replaceAll(RegExp(r'[\]\)",.;]+$'), '');
  }

  /// Detects `sing-box` Tailscale log lines emitted right after authentication succeeds
  /// and the tailnet peer/DNS map becomes active.
  static bool isTailscaleAuthenticatedLog(String message) {
    final low = message.toLowerCase();
    if (!low.contains('tailscale')) return false;
    return (low.contains('updated ') &&
            low.contains(' routes') &&
            low.contains(' hosts')) ||
        low.contains('outbound connection to ') ||
        low.contains('outbound packet connection to ');
  }
}
