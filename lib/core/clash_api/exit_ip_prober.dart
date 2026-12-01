import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Exit IP & Geo metadata probed through the active proxy outbound.
class ExitIpInfo {
  const ExitIpInfo({
    required this.ip,
    required this.countryCode,
    this.city = '',
    this.isp = '',
    this.source = '',
    required this.probedAt,
  });

  final String ip;
  final String countryCode;
  final String city;
  final String isp;
  final String source;
  final DateTime probedAt;

  String get normalizedCountryCode => countryCode.trim().toUpperCase();

  /// Concise Chinese region name for common proxy exit locations (zero Unicode emojis).
  String get regionDisplayName {
    final code = normalizedCountryCode;
    return _countryNamesZh[code] ?? (code.isNotEmpty ? code : '未知');
  }

  /// Compact badge text, e.g. `JP · 日本` or `HK · 香港`.
  String get shortRegionLabel {
    final code = normalizedCountryCode;
    final zh = _countryNamesZh[code];
    if (code.isEmpty) return '未知';
    return zh != null ? '$code $zh' : code;
  }

  static const Map<String, String> _countryNamesZh = <String, String>{
    'HK': '香港',
    'TW': '台湾',
    'MO': '澳门',
    'JP': '日本',
    'SG': '新加坡',
    'KR': '韩国',
    'US': '美国',
    'GB': '英国',
    'UK': '英国',
    'DE': '德国',
    'FR': '法国',
    'NL': '荷兰',
    'CA': '加拿大',
    'AU': '澳大利亚',
    'IN': '印度',
    'TR': '土耳其',
    'RU': '俄罗斯',
    'BR': '巴西',
    'AR': '阿根廷',
    'MY': '马来西亚',
    'TH': '泰国',
    'VN': '越南',
    'PH': '菲律宾',
    'ID': '印度尼西亚',
    'CH': '瑞士',
    'SE': '瑞典',
    'FI': '芬兰',
    'NO': '挪威',
    'IE': '爱尔兰',
    'IT': '意大利',
    'ES': '西班牙',
    'PL': '波兰',
    'AE': '阿联酋',
    'CN': '中国',
  };

  @override
  bool operator ==(Object other) =>
      other is ExitIpInfo &&
      other.ip == ip &&
      other.countryCode == countryCode &&
      other.city == city &&
      other.isp == isp &&
      other.source == source;

  @override
  int get hashCode => Object.hash(ip, countryCode, city, isp, source);
}

class _ExitIpEndpoint {
  const _ExitIpEndpoint({
    required this.name,
    required this.url,
  });

  final String name;
  final String url;
}

/// Multi-source racing Exit IP & Geo prober.
///
/// Races 4 independent HTTPS GeoIP JSON endpoints through the active local
/// mixed proxy (`127.0.0.1:<proxyPort>`). The first valid response wins and
/// all losing sockets are forcefully closed immediately.
class ExitIpProber {
  static const List<_ExitIpEndpoint> _endpoints = <_ExitIpEndpoint>[
    _ExitIpEndpoint(name: 'ip.sb', url: 'https://api.ip.sb/geoip'),
    _ExitIpEndpoint(name: 'ipwho.is', url: 'https://ipwho.is/'),
    _ExitIpEndpoint(name: 'ipinfo.io', url: 'https://ipinfo.io/json'),
    _ExitIpEndpoint(name: 'ipapi.co', url: 'https://ipapi.co/json/'),
  ];

  /// Races all configured endpoints through `PROXY [proxyHost]:[proxyPort]`.
  /// Returns the fastest valid [ExitIpInfo], or `null` if every endpoint fails/times out.
  static Future<ExitIpInfo?> probeViaProxy({
    required int proxyPort,
    String proxyHost = '127.0.0.1',
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (proxyPort <= 0 || proxyPort > 65535) return null;

    final completer = Completer<ExitIpInfo?>();
    final clients = <HttpClient>[];
    var remaining = _endpoints.length;

    void finish(ExitIpInfo? winner) {
      if (completer.isCompleted) return;
      completer.complete(winner);
      for (final c in clients) {
        try {
          c.close(force: true);
        } catch (_) {}
      }
    }

    for (final ep in _endpoints) {
      final client = HttpClient()
        ..connectionTimeout = timeout
        ..findProxy = ((_) => 'PROXY $proxyHost:$proxyPort')
        ..userAgent = 'AXIOM/1.0';
      clients.add(client);

      unawaited(() async {
        try {
          final req = await client.getUrl(Uri.parse(ep.url)).timeout(timeout);
          req.headers.set(HttpHeaders.acceptHeader, 'application/json');
          final res = await req.close().timeout(timeout);
          if (res.statusCode == 200) {
            final body = await utf8.decodeStream(res).timeout(timeout);
            final parsed = parseResponse(ep.name, body);
            if (parsed != null) {
              finish(parsed);
              return;
            }
          } else {
            await res.drain<void>();
          }
        } catch (_) {
          // Ignore individual endpoint failure; another racing source may succeed.
        } finally {
          remaining--;
          if (remaining <= 0 && !completer.isCompleted) {
            finish(null);
          }
        }
      }());
    }

    try {
      return await completer.future.timeout(timeout, onTimeout: () {
        finish(null);
        return null;
      });
    } finally {
      for (final c in clients) {
        try {
          c.close(force: true);
        } catch (_) {}
      }
    }
  }

  /// Pure JSON parser supporting `ip.sb`, `ipwho.is`, `ipinfo.io`, and `ipapi.co`.
  static ExitIpInfo? parseResponse(
    String source,
    String body, {
    DateTime? now,
  }) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);

      // ipwho.is returns {"success": false, ...} on error
      if (map['success'] == false) return null;
      // ipapi.co returns {"error": true, ...} on rate limit
      if (map['error'] == true) return null;

      final ip = (map['ip'] ?? map['query'] ?? '').toString().trim();
      if (!_looksLikeIp(ip)) return null;

      final rawCountry = (map['country_code'] ??
              map['countryCode'] ??
              map['country'] ??
              '')
          .toString()
          .trim();
      final countryCode = rawCountry.length == 2
          ? rawCountry.toUpperCase()
          : '';

      final city = (map['city'] ?? '').toString().trim();
      String isp = '';
      final conn = map['connection'];
      if (conn is Map) {
        isp = (conn['isp'] ?? conn['org'] ?? '').toString().trim();
      }
      if (isp.isEmpty) {
        isp = (map['isp'] ?? map['organization'] ?? map['org'] ?? '')
            .toString()
            .trim();
      }

      return ExitIpInfo(
        ip: ip,
        countryCode: countryCode,
        city: city,
        isp: isp,
        source: source,
        probedAt: now ?? DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }

  static bool _looksLikeIp(String value) {
    if (value.isEmpty || value.length > 64) return false;
    return InternetAddress.tryParse(value) != null;
  }
}
