import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../l10n/app_i18n.dart';

/// Diagnosis outcome comparing Direct domestic DNS vs Proxy remote DoH resolution.
enum DnsCompareVerdict {
  consistent,
  geoSplit,
  poisonedOrFakeIp,
  directOnly,
  failed;

  String get displayName => switch (this) {
        DnsCompareVerdict.consistent => tr('Consistent'),
        DnsCompareVerdict.geoSplit => tr('Geo Split'),
        DnsCompareVerdict.poisonedOrFakeIp => tr('Suspected Pollution'),
        DnsCompareVerdict.directOnly => tr('Direct Only'),
        DnsCompareVerdict.failed => tr('Lookup Failed'),
      };
}

/// Decoded RFC 1035 DNS wire response message.
class DnsWireMessage {
  const DnsWireMessage({
    required this.id,
    required this.rcode,
    this.ipv4Addresses = const <String>[],
    this.ipv6Addresses = const <String>[],
    this.cnames = const <String>[],
    this.minTtl,
  });

  final int id;
  final int rcode;
  final List<String> ipv4Addresses;
  final List<String> ipv6Addresses;
  final List<String> cnames;
  final int? minTtl;

  List<String> get allIps {
    final seen = <String>{};
    final out = <String>[];
    for (final ip in ipv4Addresses) {
      if (seen.add(ip)) out.add(ip);
    }
    for (final ip in ipv6Addresses) {
      if (seen.add(ip)) out.add(ip);
    }
    return out;
  }

  String get cnameChain => cnames.join(' → ');
}

/// Resolution result for a single DNS probe leg (Direct or Proxy).
class DnsPathProbeResult {
  const DnsPathProbeResult({
    required this.serverLabel,
    this.ips = const <String>[],
    this.cnames = const <String>[],
    this.rcode,
    this.minTtl,
    this.elapsedMs,
    this.error,
    this.skippedNotConnected = false,
  });

  final String serverLabel;
  final List<String> ips;
  final List<String> cnames;
  final int? rcode;
  final int? minTtl;
  final int? elapsedMs;
  final String? error;
  final bool skippedNotConnected;

  String? get cname => cnames.isEmpty ? null : cnames.join(' → ');

  String get cnameChain => cnames.join(' → ');

  bool get hasError => error != null && error!.isNotEmpty;
}

/// Combined side-by-side DNS comparison report.
class DualDnsComparisonReport {
  const DualDnsComparisonReport({
    required this.domain,
    required this.direct,
    required this.proxy,
    required this.verdict,
  });

  final String domain;
  final DnsPathProbeResult direct;
  final DnsPathProbeResult proxy;
  final DnsCompareVerdict verdict;
}

/// Dependency-free RFC 1035 / RFC 8484 DNS wire-format prober comparing
/// true Direct domestic DNS (`223.5.5.5` DoH + UDP fallback) against
/// Proxy remote DoH (`cloudflare-dns.com` / `1.1.1.1` via local mixed proxy).
class DualDnsProber {
  DualDnsProber._();

  static const int qtypeA = 1;
  static const int qtypeCname = 5;
  static const int qtypeAaaa = 28;
  static const int qclassIn = 1;

  static final Uri _aliDohUri = Uri.parse('https://223.5.5.5/dns-query');
  static final Uri _cloudflareDohUri =
      Uri.parse('https://cloudflare-dns.com/dns-query');
  static final Uri _cloudflareIpDohUri =
      Uri.parse('https://1.1.1.1/dns-query');

  /// Well-known DNS tampering / sinkhole IPv4 addresses forged by upstream poisoners.
  static const Set<String> _knownSinkholeIpv4 = <String>{
    '8.7.198.45',
    '37.61.54.158',
    '46.82.174.68',
    '59.24.3.173',
    '64.33.88.161',
    '64.33.99.47',
    '64.66.163.251',
    '65.104.202.252',
    '65.160.219.113',
    '66.45.252.237',
    '72.14.205.99',
    '72.14.205.104',
    '78.16.49.15',
    '93.46.8.89',
    '128.121.126.139',
    '159.106.121.75',
    '169.132.13.103',
    '192.67.198.6',
    '202.106.1.2',
    '202.181.7.85',
    '203.98.7.65',
    '203.161.230.171',
    '207.12.88.98',
    '208.56.31.43',
    '209.36.73.33',
    '209.145.54.50',
    '209.220.30.174',
    '211.94.66.147',
    '213.169.251.35',
    '216.221.188.182',
    '216.234.179.13',
    '243.185.187.39',
    '243.185.187.30',
  };

  /// Normalizes URLs or host:port inputs (e.g. `https://chatgpt.com/foo` -> `chatgpt.com`).
  static String normalizeDomain(String rawInput) {
    var s = rawInput.trim();
    if (s.isEmpty) return '';

    if (s.contains('://')) {
      final uri = Uri.tryParse(s);
      if (uri != null && uri.host.isNotEmpty) {
        s = uri.host;
      }
    } else {
      final cutIdx = s.indexOf(RegExp(r'[/\?#]'));
      if (cutIdx >= 0) {
        s = s.substring(0, cutIdx);
      }
      final atIdx = s.lastIndexOf('@');
      if (atIdx >= 0) {
        s = s.substring(atIdx + 1);
      }
      if (s.startsWith('[') && s.contains(']')) {
        s = s.substring(1, s.indexOf(']'));
      } else {
        final firstColon = s.indexOf(':');
        final lastColon = s.lastIndexOf(':');
        if (firstColon > 0 && firstColon == lastColon) {
          s = s.substring(0, firstColon);
        }
      }
    }

    while (s.startsWith('.')) {
      s = s.substring(1);
    }
    while (s.endsWith('.')) {
      s = s.substring(0, s.length - 1);
    }
    return s.trim().toLowerCase();
  }

  /// Encodes a standard RFC 1035 DNS wire query packet (12-byte header + QNAME + QTYPE + QCLASS=IN).
  static Uint8List encodeDnsQuery(
    String domain, {
    int qtype = qtypeA,
    int id = 0,
  }) {
    final host = normalizeDomain(domain);
    if (host.isEmpty) {
      throw const FormatException('Empty DNS query domain');
    }
    final labels = host.split('.');
    final qnameBuilder = BytesBuilder(copy: false);
    int totalLen = 0;

    for (final label in labels) {
      final bytes = utf8.encode(label);
      if (bytes.isEmpty || bytes.length > 63) {
        throw FormatException('Invalid DNS label length: $label');
      }
      totalLen += 1 + bytes.length;
      if (totalLen > 253) {
        throw const FormatException('DNS name exceeds 253 bytes');
      }
      qnameBuilder
        ..addByte(bytes.length)
        ..add(bytes);
    }
    qnameBuilder.addByte(0x00);
    final qnameBytes = qnameBuilder.takeBytes();

    final packet = Uint8List(12 + qnameBytes.length + 4);
    final bd = ByteData.sublistView(packet);
    bd.setUint16(0, id & 0xFFFF, Endian.big);
    bd.setUint16(2, 0x0100, Endian.big); // Standard query, RD = 1
    bd.setUint16(4, 1, Endian.big); // QDCOUNT = 1
    bd.setUint16(6, 0, Endian.big); // ANCOUNT = 0
    bd.setUint16(8, 0, Endian.big); // NSCOUNT = 0
    bd.setUint16(10, 0, Endian.big); // ARCOUNT = 0

    packet.setRange(12, 12 + qnameBytes.length, qnameBytes);
    final tailOffset = 12 + qnameBytes.length;
    bd.setUint16(tailOffset, qtype & 0xFFFF, Endian.big);
    bd.setUint16(tailOffset + 2, qclassIn, Endian.big);
    return packet;
  }

  /// Parses an RFC 1035 DNS wire response, handling `0xC0` compression pointers
  /// with loop and bounds checks. Returns `null` if the packet is malformed.
  static DnsWireMessage? parseDnsResponse(
    Uint8List packet, {
    int? expectedId,
  }) {
    if (packet.length < 12) return null;
    final bd = ByteData.sublistView(packet);
    final id = bd.getUint16(0, Endian.big);
    if (expectedId != null && id != (expectedId & 0xFFFF)) {
      return null;
    }
    final flags = bd.getUint16(2, Endian.big);
    final qr = (flags >> 15) & 0x01;
    if (qr != 1) return null; // Must be a DNS response
    final rcode = flags & 0x0F;

    final qdCount = bd.getUint16(4, Endian.big);
    final anCount = bd.getUint16(6, Endian.big);

    int offset = 12;
    for (int q = 0; q < qdCount; q++) {
      final qName = _decodeDnsName(packet, offset);
      if (qName == null) return null;
      offset = qName.nextOffset;
      if (offset + 4 > packet.length) return null;
      offset += 4; // Skip QTYPE + QCLASS
    }

    final ipv4s = <String>[];
    final ipv6s = <String>[];
    final cnames = <String>[];
    int? minTtl;

    for (int a = 0; a < anCount; a++) {
      final rrName = _decodeDnsName(packet, offset);
      if (rrName == null) return null;
      offset = rrName.nextOffset;
      if (offset + 10 > packet.length) return null;

      final rtype = bd.getUint16(offset, Endian.big);
      final rclass = bd.getUint16(offset + 2, Endian.big);
      final ttl = bd.getUint32(offset + 4, Endian.big);
      final rdLength = bd.getUint16(offset + 8, Endian.big);
      final rdataStart = offset + 10;
      final rdataEnd = rdataStart + rdLength;
      if (rdataEnd > packet.length) return null;

      if (rclass == qclassIn) {
        if (rtype == qtypeA && rdLength == 4) {
          final ip = '${packet[rdataStart]}.${packet[rdataStart + 1]}.'
              '${packet[rdataStart + 2]}.${packet[rdataStart + 3]}';
          if (!ipv4s.contains(ip)) ipv4s.add(ip);
          minTtl = minTtl == null ? ttl : min(minTtl, ttl);
        } else if (rtype == qtypeAaaa && rdLength == 16) {
          final rawAddr = Uint8List.sublistView(packet, rdataStart, rdataEnd);
          final ip = InternetAddress.fromRawAddress(
            rawAddr,
            type: InternetAddressType.IPv6,
          ).address;
          if (!ipv6s.contains(ip)) ipv6s.add(ip);
          minTtl = minTtl == null ? ttl : min(minTtl, ttl);
        } else if (rtype == qtypeCname && rdLength > 0) {
          final cnameRes = _decodeDnsName(packet, rdataStart);
          if (cnameRes != null &&
              cnameRes.name.isNotEmpty &&
              !cnames.contains(cnameRes.name)) {
            cnames.add(cnameRes.name);
            minTtl = minTtl == null ? ttl : min(minTtl, ttl);
          }
        }
      }
      offset = rdataEnd;
    }

    return DnsWireMessage(
      id: id,
      rcode: rcode,
      ipv4Addresses: ipv4s,
      ipv6Addresses: ipv6s,
      cnames: cnames,
      minTtl: minTtl,
    );
  }

  static ({String name, int nextOffset})? _decodeDnsName(
    Uint8List packet,
    int startOffset,
  ) {
    if (startOffset < 0 || startOffset >= packet.length) return null;

    final labels = <String>[];
    final visitedPointers = <int>{};
    int cursor = startOffset;
    int? postJumpOffset;
    int totalChars = 0;
    int jumps = 0;

    while (true) {
      if (cursor < 0 || cursor >= packet.length) return null;
      final b = packet[cursor];

      if (b == 0) {
        final next = postJumpOffset ?? (cursor + 1);
        return (name: labels.join('.').toLowerCase(), nextOffset: next);
      }

      final flag = b & 0xC0;
      if (flag == 0xC0) {
        // RFC 1035 §4.1.4 name compression pointer
        if (cursor + 1 >= packet.length) return null;
        final ptr = ((b & 0x3F) << 8) | packet[cursor + 1];
        if (ptr >= packet.length || !visitedPointers.add(ptr)) {
          return null; // Out-of-bounds or pointer cycle
        }
        jumps++;
        if (jumps > 32) return null;
        postJumpOffset ??= cursor + 2;
        cursor = ptr;
        continue;
      }

      if (flag != 0x00) {
        // Extended/reserved label types are invalid in standard DNS responses
        return null;
      }

      final labelLen = b;
      if (cursor + 1 + labelLen > packet.length) return null;
      totalChars += labelLen + 1;
      if (totalChars > 255) return null;

      final labelBytes =
          Uint8List.sublistView(packet, cursor + 1, cursor + 1 + labelLen);
      labels.add(utf8.decode(labelBytes, allowMalformed: true));
      cursor += 1 + labelLen;
    }
  }

  /// Returns `true` when [ip] falls inside bogon, loopback, unspecified,
  /// reserved, Fake-IP (`198.18.0.0/15`, `fc00::/7`), or known DNS poison sinkhole ranges.
  static bool isSuspectedPoisonOrFakeIp(String ip) {
    final parsed = InternetAddress.tryParse(ip.trim());
    if (parsed == null) return false;

    if (parsed.type == InternetAddressType.IPv4) {
      final canonical = parsed.address;
      if (_knownSinkholeIpv4.contains(canonical)) return true;
      final b = parsed.rawAddress;
      final o0 = b[0];
      final o1 = b[1];
      final o2 = b[2];

      if (o0 == 0) return true; // 0.0.0.0/8 (unspecified / blackhole)
      if (o0 == 127) return true; // 127.0.0.0/8 (loopback)
      if (o0 == 198 && (o1 == 18 || o1 == 19)) {
        return true; // 198.18.0.0/15 (Clash / sing-box Fake-IP & benchmark)
      }
      if (o0 >= 224) return true; // 224.0.0.0/4 multicast + 240.0.0.0/4 reserved
      if (o0 == 169 && o1 == 254) return true; // 169.254.0.0/16 link-local
      if (o0 == 100 && o1 >= 64 && o1 <= 127) {
        return true; // 100.64.0.0/10 CGNAT shared address space
      }
      if (o0 == 192 && o1 == 0 && o2 == 2) return true; // 192.0.2.0/24 TEST-NET-1
      if (o0 == 198 && o1 == 51 && o2 == 100) {
        return true; // 198.51.100.0/24 TEST-NET-2
      }
      if (o0 == 203 && o1 == 0 && o2 == 113) {
        return true; // 203.0.113.0/24 TEST-NET-3
      }
      return false;
    }

    if (parsed.type == InternetAddressType.IPv6) {
      final b = parsed.rawAddress;
      bool allZeroPrefix = true;
      for (int i = 0; i < 15; i++) {
        if (b[i] != 0) {
          allZeroPrefix = false;
          break;
        }
      }
      if (allZeroPrefix && (b[15] == 0 || b[15] == 1)) {
        return true; // :: (unspecified) or ::1 (loopback)
      }
      if ((b[0] & 0xFE) == 0xFC) {
        return true; // fc00::/7 ULA & sing-box IPv6 Fake-IP (fc00::/18)
      }
      if (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) {
        return true; // fe80::/10 link-local
      }
      if (b[0] == 0xFF) return true; // ff00::/8 multicast
      if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0D && b[3] == 0xB8) {
        return true; // 2001:db8::/32 documentation
      }
      if (b[0] == 0x01 &&
          b[1] == 0x00 &&
          b[2] == 0x00 &&
          b[3] == 0x00 &&
          b[4] == 0x00 &&
          b[5] == 0x00 &&
          b[6] == 0x00 &&
          b[7] == 0x00) {
        return true; // 100::/64 discard prefix (RFC 6666)
      }
    }
    return false;
  }

  static bool _isRfc1918PrivateIpv4(InternetAddress addr) {
    if (addr.type != InternetAddressType.IPv4) return false;
    final b = addr.rawAddress;
    if (b[0] == 10) return true;
    if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
    if (b[0] == 192 && b[1] == 168) return true;
    return false;
  }

  /// Returns `true` if [ip] is a routable global unicast public IPv4 or IPv6 address.
  static bool isValidPublicIp(String ip) {
    final parsed = InternetAddress.tryParse(ip.trim());
    if (parsed == null) return false;
    if (isSuspectedPoisonOrFakeIp(ip)) return false;
    if (_isRfc1918PrivateIpv4(parsed)) return false;
    return true;
  }

  static String _canonicalIp(String ip) =>
      InternetAddress.tryParse(ip.trim())?.address.toLowerCase() ??
      ip.trim().toLowerCase();

  /// Classifies the comparison verdict between [direct] and [proxy] resolution legs.
  static DnsCompareVerdict classifyVerdict({
    required DnsPathProbeResult direct,
    required DnsPathProbeResult proxy,
  }) {
    if (direct.ips.any(isSuspectedPoisonOrFakeIp)) {
      return DnsCompareVerdict.poisonedOrFakeIp;
    }

    if (proxy.skippedNotConnected) {
      if (!direct.hasError && direct.ips.isNotEmpty) {
        return DnsCompareVerdict.directOnly;
      }
      return DnsCompareVerdict.failed;
    }

    final proxyPublic = <String>{
      for (final ip in proxy.ips)
        if (isValidPublicIp(ip)) _canonicalIp(ip),
    };
    final directPublic = <String>{
      for (final ip in direct.ips)
        if (isValidPublicIp(ip)) _canonicalIp(ip),
    };

    // Direct DNS failed/reset/empty or returned private hijack IP while Proxy DNS resolved valid public IPs
    if (proxyPublic.isNotEmpty) {
      final directHasRfc1918 = direct.ips.any((ip) {
        final addr = InternetAddress.tryParse(ip);
        return addr != null && _isRfc1918PrivateIpv4(addr);
      });
      if (direct.hasError || direct.ips.isEmpty || directHasRfc1918) {
        return DnsCompareVerdict.poisonedOrFakeIp;
      }
      if (directPublic.intersection(proxyPublic).isNotEmpty) {
        return DnsCompareVerdict.consistent;
      }
      if (directPublic.isNotEmpty) {
        return DnsCompareVerdict.geoSplit;
      }
    }

    if (direct.ips.isEmpty || proxy.ips.isEmpty) {
      return DnsCompareVerdict.failed;
    }

    final directAll = direct.ips.map(_canonicalIp).toSet();
    final proxyAll = proxy.ips.map(_canonicalIp).toSet();
    if (directAll.intersection(proxyAll).isNotEmpty) {
      return DnsCompareVerdict.consistent;
    }
    return DnsCompareVerdict.failed;
  }

  /// Executes concurrent Direct (`223.5.5.5` DoH -> UDP fallback) and
  /// Proxy (`cloudflare-dns.com` / `1.1.1.1` DoH via `127.0.0.1:$mixedPort`) lookups.
  static Future<DualDnsComparisonReport> probe(
    String rawDomain, {
    required bool isConnected,
    int mixedPort = 10808,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final domain = normalizeDomain(rawDomain);
    if (domain.isEmpty) {
      const emptyErr = 'Invalid domain';
      const direct = DnsPathProbeResult(
        serverLabel: '223.5.5.5 (DoH)',
        error: emptyErr,
      );
      final proxy = DnsPathProbeResult(
        serverLabel: 'Cloudflare DoH (Proxy)',
        skippedNotConnected: !isConnected || mixedPort <= 0,
        error: isConnected && mixedPort > 0 ? emptyErr : null,
      );
      return DualDnsComparisonReport(
        domain: rawDomain.trim(),
        direct: direct,
        proxy: proxy,
        verdict: DnsCompareVerdict.failed,
      );
    }

    final results = await Future.wait<DnsPathProbeResult>([
      _probeDirectPath(domain, timeout: timeout),
      _probeProxyPath(
        domain,
        isConnected: isConnected,
        mixedPort: mixedPort,
        timeout: timeout,
      ),
    ]);

    final direct = results[0];
    final proxy = results[1];
    final verdict = classifyVerdict(direct: direct, proxy: proxy);
    return DualDnsComparisonReport(
      domain: domain,
      direct: direct,
      proxy: proxy,
      verdict: verdict,
    );
  }

  static Future<DnsPathProbeResult> _probeDirectPath(
    String domain, {
    required Duration timeout,
  }) async {
    final dohAttempt = await _queryDohEndpoint(
      uri: _aliDohUri,
      domain: domain,
      findProxy: (_) => 'DIRECT',
      serverLabel: '223.5.5.5 (DoH)',
      timeout: timeout,
    );
    if (!dohAttempt.transportFailed) {
      return dohAttempt.result;
    }

    // Fallback to raw UDP 223.5.5.5:53 when DoH fails
    final udpResult = await _queryDirectUdp(
      serverIp: '223.5.5.5',
      port: 53,
      domain: domain,
      serverLabel: '223.5.5.5 (UDP)',
      timeout: timeout,
    );
    return udpResult;
  }

  static Future<DnsPathProbeResult> _probeProxyPath(
    String domain, {
    required bool isConnected,
    required int mixedPort,
    required Duration timeout,
  }) async {
    const label = 'Cloudflare DoH (Proxy)';
    if (!isConnected || mixedPort <= 0) {
      return const DnsPathProbeResult(
        serverLabel: label,
        skippedNotConnected: true,
      );
    }

    final proxyDirective = 'PROXY 127.0.0.1:$mixedPort';
    final primary = await _queryDohEndpoint(
      uri: _cloudflareDohUri,
      domain: domain,
      findProxy: (_) => proxyDirective,
      serverLabel: label,
      timeout: timeout,
    );
    if (!primary.transportFailed) {
      return primary.result;
    }

    final fallback = await _queryDohEndpoint(
      uri: _cloudflareIpDohUri,
      domain: domain,
      findProxy: (_) => proxyDirective,
      serverLabel: label,
      timeout: timeout,
    );
    return fallback.result;
  }

  static Future<({DnsPathProbeResult result, bool transportFailed})>
      _queryDohEndpoint({
    required Uri uri,
    required String domain,
    required String Function(Uri) findProxy,
    required String serverLabel,
    required Duration timeout,
  }) async {
    final sw = Stopwatch()..start();
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 2)
      ..findProxy = findProxy;

    try {
      final queryA = encodeDnsQuery(domain, qtype: qtypeA, id: 0);
      final queryAaaa = encodeDnsQuery(domain, qtype: qtypeAaaa, id: 0);

      final responses = await Future.wait<DnsWireMessage?>([
        _postSingleDohWire(client, uri, queryA, timeout),
        _postSingleDohWire(client, uri, queryAaaa, timeout),
      ]);
      sw.stop();

      final msgA = responses[0];
      final msgAaaa = responses[1];
      if (msgA == null && msgAaaa == null) {
        return (
          result: DnsPathProbeResult(
            serverLabel: serverLabel,
            elapsedMs: sw.elapsedMilliseconds,
            error: tr('Lookup Failed'),
          ),
          transportFailed: true,
        );
      }

      return (
        result: _mergePairMessages(
          serverLabel: serverLabel,
          msgA: msgA,
          msgAaaa: msgAaaa,
          elapsedMs: sw.elapsedMilliseconds,
        ),
        transportFailed: false,
      );
    } catch (e) {
      sw.stop();
      return (
        result: DnsPathProbeResult(
          serverLabel: serverLabel,
          elapsedMs: sw.elapsedMilliseconds,
          error: _compactError(e),
        ),
        transportFailed: true,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<DnsWireMessage?> _postSingleDohWire(
    HttpClient client,
    Uri uri,
    Uint8List wireQuery,
    Duration timeout,
  ) async {
    try {
      final req = await client.postUrl(uri).timeout(timeout);
      req.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/dns-message')
        ..set(HttpHeaders.acceptHeader, 'application/dns-message')
        ..contentLength = wireQuery.length;
      req.add(wireQuery);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>().timeout(timeout);
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(timeout)) {
        builder.add(chunk);
        if (builder.length > 65535) return null;
      }
      return parseDnsResponse(builder.takeBytes());
    } catch (_) {
      return null;
    }
  }

  static Future<DnsPathProbeResult> _queryDirectUdp({
    required String serverIp,
    required int port,
    required String domain,
    required String serverLabel,
    required Duration timeout,
  }) async {
    final sw = Stopwatch()..start();
    RawDatagramSocket? socket;
    StreamSubscription<RawSocketEvent>? sub;
    try {
      final rng = Random.secure();
      final idA = 1 + rng.nextInt(30000);
      final idAaaa = idA + 1;
      final pktA = encodeDnsQuery(domain, qtype: qtypeA, id: idA);
      final pktAaaa = encodeDnsQuery(domain, qtype: qtypeAaaa, id: idAaaa);

      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)
          .timeout(timeout);
      final targetAddr = InternetAddress(serverIp);
      final completer = Completer<void>();
      DnsWireMessage? msgA;
      DnsWireMessage? msgAaaa;

      sub = socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          Datagram? dg;
          while ((dg = socket?.receive()) != null) {
            final parsed = parseDnsResponse(dg!.data);
            if (parsed == null) continue;
            if (parsed.id == idA) {
              msgA = parsed;
            } else if (parsed.id == idAaaa) {
              msgAaaa = parsed;
            }
            if (msgA != null && msgAaaa != null && !completer.isCompleted) {
              completer.complete();
            }
          }
        },
        onError: (Object err) {
          if (!completer.isCompleted) completer.complete();
        },
      );

      socket.send(pktA, targetAddr, port);
      socket.send(pktAaaa, targetAddr, port);

      await completer.future.timeout(
        timeout,
        onTimeout: () {},
      );
      sw.stop();

      if (msgA == null && msgAaaa == null) {
        return DnsPathProbeResult(
          serverLabel: serverLabel,
          elapsedMs: sw.elapsedMilliseconds,
          error: tr('Timeout'),
        );
      }

      return _mergePairMessages(
        serverLabel: serverLabel,
        msgA: msgA,
        msgAaaa: msgAaaa,
        elapsedMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return DnsPathProbeResult(
        serverLabel: serverLabel,
        elapsedMs: sw.elapsedMilliseconds,
        error: _compactError(e),
      );
    } finally {
      await sub?.cancel();
      socket?.close();
    }
  }

  static DnsPathProbeResult _mergePairMessages({
    required String serverLabel,
    required DnsWireMessage? msgA,
    required DnsWireMessage? msgAaaa,
    required int elapsedMs,
  }) {
    final ips = <String>[];
    final cnames = <String>[];
    int? minTtl;

    for (final msg in [msgA, msgAaaa]) {
      if (msg == null) continue;
      for (final ip in msg.allIps) {
        if (!ips.contains(ip)) ips.add(ip);
      }
      for (final c in msg.cnames) {
        if (!cnames.contains(c)) cnames.add(c);
      }
      if (msg.minTtl != null) {
        minTtl = minTtl == null ? msg.minTtl : min(minTtl, msg.minTtl!);
      }
    }

    final primaryRcode = msgA?.rcode ?? msgAaaa?.rcode ?? 0;
    String? rcodeErr;
    if (ips.isEmpty && primaryRcode != 0) {
      rcodeErr = switch (primaryRcode) {
        2 => 'SERVFAIL',
        3 => 'NXDOMAIN',
        5 => 'REFUSED',
        _ => 'RCODE $primaryRcode',
      };
    }

    return DnsPathProbeResult(
      serverLabel: serverLabel,
      ips: ips,
      cnames: cnames,
      rcode: primaryRcode,
      minTtl: minTtl,
      elapsedMs: elapsedMs,
      error: rcodeErr,
    );
  }

  static String _compactError(Object error) {
    if (error is TimeoutException) return tr('Timeout');
    if (error is HandshakeException) return tr('TLS Error');
    if (error is SocketException) {
      final msg = error.osError?.message.trim() ?? error.message.trim();
      return msg.isEmpty ? tr('Unreachable') : msg;
    }
    return tr('Lookup Failed');
  }
}
