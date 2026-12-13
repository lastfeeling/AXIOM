import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../l10n/app_i18n.dart';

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

  /// Concise localized region name for common proxy exit locations (zero Unicode emojis).
  String get regionDisplayName {
    final code = normalizedCountryCode;
    final en = _countryNamesEn[code];
    if (en != null) return tr(en);
    return code.isNotEmpty ? code : tr('Unknown');
  }

  /// Compact badge text, e.g. `JP Japan` or `HK Hong Kong`.
  String get shortRegionLabel {
    final code = normalizedCountryCode;
    if (code.isEmpty) return tr('Unknown');
    final en = _countryNamesEn[code];
    return en != null ? '$code ${tr(en)}' : code;
  }

  static const Map<String, String> _countryNamesEn = <String, String>{
    'HK': 'Hong Kong',
    'TW': 'Taiwan',
    'MO': 'Macao',
    'JP': 'Japan',
    'SG': 'Singapore',
    'KR': 'South Korea',
    'US': 'United States',
    'GB': 'United Kingdom',
    'UK': 'United Kingdom',
    'DE': 'Germany',
    'FR': 'France',
    'NL': 'Netherlands',
    'CA': 'Canada',
    'AU': 'Australia',
    'IN': 'India',
    'TR': 'Turkey',
    'RU': 'Russia',
    'BR': 'Brazil',
    'AR': 'Argentina',
    'MY': 'Malaysia',
    'TH': 'Thailand',
    'VN': 'Vietnam',
    'PH': 'Philippines',
    'ID': 'Indonesia',
    'CH': 'Switzerland',
    'SE': 'Sweden',
    'FI': 'Finland',
    'NO': 'Norway',
    'IE': 'Ireland',
    'IT': 'Italy',
    'ES': 'Spain',
    'PL': 'Poland',
    'AE': 'UAE',
    'CN': 'China',
    'LU': 'Luxembourg',
    'KP': 'North Korea',
    'AQ': 'Antarctica',
    'AT': 'Austria',
    'BE': 'Belgium',
    'UA': 'Ukraine',
    'CZ': 'Czechia',
    'HU': 'Hungary',
    'RO': 'Romania',
    'BG': 'Bulgaria',
    'GR': 'Greece',
    'PT': 'Portugal',
    'DK': 'Denmark',
    'IS': 'Iceland',
    'IL': 'Israel',
    'SA': 'Saudi Arabia',
    'ZA': 'South Africa',
    'EG': 'Egypt',
    'NG': 'Nigeria',
    'MX': 'Mexico',
    'CL': 'Chile',
    'CO': 'Colombia',
    'PE': 'Peru',
    'NZ': 'New Zealand',
    'KH': 'Cambodia',
    'PK': 'Pakistan',
    'KZ': 'Kazakhstan',
    'EE': 'Estonia',
    'LV': 'Latvia',
    'LT': 'Lithuania',
    'LA': 'Laos',
    'MA': 'Morocco',
    'RS': 'Serbia',
    'HR': 'Croatia',
    'AL': 'Albania',
    'CR': 'Costa Rica',
    'GE': 'Georgia',
    'SK': 'Slovakia',
    'SI': 'Slovenia',
    'CY': 'Cyprus',
    'MD': 'Moldova',
    'AM': 'Armenia',
    'AZ': 'Azerbaijan',
    'BY': 'Belarus',
    'UZ': 'Uzbekistan',
    'BD': 'Bangladesh',
    'MM': 'Myanmar',
    'MN': 'Mongolia',
    'NP': 'Nepal',
    'LK': 'Sri Lanka',
    'QA': 'Qatar',
    'KW': 'Kuwait',
    'BH': 'Bahrain',
    'OM': 'Oman',
    'JO': 'Jordan',
    'IQ': 'Iraq',
    'PA': 'Panama',
    'UY': 'Uruguay',
    'EC': 'Ecuador',
    'VE': 'Venezuela',
    'KE': 'Kenya',
    'TN': 'Tunisia',
    'DZ': 'Algeria',
    'MT': 'Malta',
    'BA': 'Bosnia and Herzegovina',
    'MK': 'North Macedonia',
    'ME': 'Montenegro',
    'EU': 'Europe',
    'PR': 'Puerto Rico',
    'DO': 'Dominican Republic',
    'GT': 'Guatemala',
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
