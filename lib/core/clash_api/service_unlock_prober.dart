import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../l10n/app_i18n.dart';

/// Default enabled AI & streaming unlock probe targets.
const List<String> kDefaultUnlockServices = <String>[
  'chatgpt',
  'claude',
  'gemini',
  'netflix',
  'youtube',
];

/// Supported AI & streaming platforms for split-route-aware unlock quick checks.
enum UnlockServiceId {
  chatgpt(
    displayName: 'ChatGPT',
    shortName: 'GPT',
    isAi: true,
    brandSlug: 'openai',
  ),
  claude(
    displayName: 'Claude',
    shortName: 'Claude',
    isAi: true,
    brandSlug: 'claude',
  ),
  gemini(
    displayName: 'Gemini',
    shortName: 'Gemini',
    isAi: true,
    brandSlug: 'googlegemini',
  ),
  grok(
    displayName: 'Grok',
    shortName: 'Grok',
    isAi: true,
    brandSlug: 'x',
  ),
  perplexity(
    displayName: 'Perplexity',
    shortName: 'PPLX',
    isAi: true,
    brandSlug: 'perplexity',
  ),
  netflix(
    displayName: 'Netflix',
    shortName: 'NF',
    isAi: false,
    brandSlug: 'netflix',
  ),
  youtube(
    displayName: 'YouTube',
    shortName: 'YT',
    isAi: false,
    brandSlug: 'youtube',
  ),
  tiktok(
    displayName: 'TikTok',
    shortName: 'TikTok',
    isAi: false,
    brandSlug: 'tiktok',
  ),
  maxHbo(
    displayName: 'Max',
    shortName: 'Max',
    isAi: false,
    brandSlug: 'hbo',
  ),
  spotify(
    displayName: 'Spotify',
    shortName: 'Spotify',
    isAi: false,
    brandSlug: 'spotify',
  );

  const UnlockServiceId({
    required this.displayName,
    required this.shortName,
    required this.isAi,
    required this.brandSlug,
  });

  final String displayName;
  final String shortName;
  final bool isAi;
  final String brandSlug;

  static UnlockServiceId? tryFromName(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final v in UnlockServiceId.values) {
      if (v.name == raw) return v;
    }
    return null;
  }

  /// Normalizes persisted service keys in catalog order while deduplicating.
  static List<UnlockServiceId> resolveSelected(List<String> keys) {
    final wanted = keys.toSet();
    return [
      for (final svc in UnlockServiceId.values)
        if (wanted.contains(svc.name)) svc,
    ];
  }

  /// Primary domain probed for split-routing simulation and live socket attribution.
  String get canonicalProbeHost => switch (this) {
        UnlockServiceId.chatgpt => 'chatgpt.com',
        UnlockServiceId.claude => 'claude.ai',
        UnlockServiceId.gemini => 'generativelanguage.googleapis.com',
        UnlockServiceId.grok => 'grok.com',
        UnlockServiceId.perplexity => 'www.perplexity.ai',
        UnlockServiceId.netflix => 'www.netflix.com',
        UnlockServiceId.youtube => 'www.youtube.com',
        UnlockServiceId.tiktok => 'www.tiktok.com',
        UnlockServiceId.maxHbo => 'www.max.com',
        UnlockServiceId.spotify => 'open.spotify.com',
      };

  /// Matches live Clash API connection hostnames created by this service's probe.
  bool matchesProbedHost(String rawHost) {
    final h = rawHost.trim().toLowerCase();
    if (h.isEmpty) return false;
    return switch (this) {
      UnlockServiceId.chatgpt =>
        h == 'chatgpt.com' ||
            h.endsWith('.chatgpt.com') ||
            h == 'ios.chat.openai.com',
      UnlockServiceId.claude =>
        h == 'claude.ai' || h.endsWith('.claude.ai'),
      UnlockServiceId.gemini =>
        h == 'generativelanguage.googleapis.com' ||
            h == 'aistudio.google.com' ||
            h == 'gemini.google.com',
      UnlockServiceId.grok => h == 'grok.com' || h.endsWith('.grok.com'),
      UnlockServiceId.perplexity =>
        h == 'perplexity.ai' || h.endsWith('.perplexity.ai'),
      UnlockServiceId.netflix =>
        h == 'netflix.com' || h.endsWith('.netflix.com'),
      UnlockServiceId.youtube =>
        h == 'youtube.com' || h.endsWith('.youtube.com'),
      UnlockServiceId.tiktok =>
        h == 'tiktok.com' || h.endsWith('.tiktok.com'),
      UnlockServiceId.maxHbo => h == 'max.com' || h.endsWith('.max.com'),
      UnlockServiceId.spotify =>
        h == 'open.spotify.com' || h.endsWith('.spotify.com'),
    };
  }
}

enum UnlockStatus {
  probing,
  unlocked,
  partial,
  restricted,
  failed;

  bool get isAvailable =>
      this == UnlockStatus.unlocked || this == UnlockStatus.partial;
}

class ServiceUnlockResult {
  const ServiceUnlockResult({
    required this.service,
    required this.status,
    this.regionCode = '',
    this.exitIp = '',
    this.nodeName = '',
    required this.probedAt,
  });

  final UnlockServiceId service;
  final UnlockStatus status;
  final String regionCode;
  final String exitIp;
  final String nodeName;
  final DateTime probedAt;

  ServiceUnlockResult copyWith({
    UnlockServiceId? service,
    UnlockStatus? status,
    String? regionCode,
    String? exitIp,
    String? nodeName,
    DateTime? probedAt,
  }) {
    return ServiceUnlockResult(
      service: service ?? this.service,
      status: status ?? this.status,
      regionCode: regionCode ?? this.regionCode,
      exitIp: exitIp ?? this.exitIp,
      nodeName: nodeName ?? this.nodeName,
      probedAt: probedAt ?? this.probedAt,
    );
  }

  String get normalizedRegion => regionCode.trim().toUpperCase();

  /// Compact 2-6 character status / region tag for Bento pills.
  String get badgeText {
    final reg = normalizedRegion;
    return switch (status) {
      UnlockStatus.probing => '···',
      UnlockStatus.unlocked => reg.isNotEmpty ? reg : tr('Available'),
      UnlockStatus.partial => tr('Originals'),
      UnlockStatus.restricted => tr('Restricted'),
      UnlockStatus.failed => tr('Timeout'),
    };
  }

  /// Uniform semantic status label for the Service Unlock modal badge (`Available`, `Originals`, `Restricted`, `Timeout`).
  String get statusLabel {
    return switch (status) {
      UnlockStatus.probing => tr('Checking...'),
      UnlockStatus.unlocked => tr('Available'),
      UnlockStatus.partial => tr('Originals'),
      UnlockStatus.restricted => tr('Restricted'),
      UnlockStatus.failed => tr('Timeout'),
    };
  }

  /// Concise single-line detail readout for the adaptive modal row (never duplicates [badgeText]).
  String get detailText {
    final reg = normalizedRegion;
    switch (status) {
      case UnlockStatus.probing:
        return tr('Checking...');
      case UnlockStatus.unlocked:
        if (exitIp.isNotEmpty) {
          return exitIp;
        }
        return reg.isNotEmpty ? tr('Available') : '';
      case UnlockStatus.partial:
        return reg;
      case UnlockStatus.restricted:
        return reg;
      case UnlockStatus.failed:
        return '';
    }
  }
}

/// Probes AI & streaming availability through `sing-box`'s local `mixedPort`
/// so all user split-routing rules, custom domain rules, and policy groups are
/// faithfully exercised per service.
class ServiceUnlockProber {
  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const Set<String> _openAiRestrictedCountries = <String>{
    'CN',
    'HK',
    'MO',
    'RU',
    'BY',
    'IR',
    'KP',
    'CU',
    'SY',
    'VE',
  };

  static const Set<String> _claudeRestrictedCountries = <String>{
    'CN',
    'HK',
    'MO',
    'RU',
    'BY',
    'IR',
    'KP',
    'CU',
    'SY',
  };

  static const Set<String> _geminiRestrictedCountries = <String>{
    'CN',
    'HK',
    'MO',
    'RU',
    'BY',
    'IR',
    'KP',
    'CU',
    'SY',
  };

  static const Set<String> _grokRestrictedCountries = <String>{
    'CN',
    'RU',
    'BY',
    'IR',
    'KP',
    'CU',
    'SY',
  };

  static const Set<String> _tiktokRestrictedCountries = <String>{
    'CN',
    'HK',
    'IN',
    'RU',
  };

  /// Parses Cloudflare `/cdn-cgi/trace` key=value text into `(loc, ip)`.
  static ({String loc, String ip}) parseCloudflareTrace(String body) {
    String loc = '';
    String ip = '';
    for (final rawLine in body.split('\n')) {
      final line = rawLine.trim();
      if (line.startsWith('loc=')) {
        final v = line.substring(4).trim().toUpperCase();
        if (v.length == 2) loc = v;
      } else if (line.startsWith('ip=')) {
        final v = line.substring(3).trim();
        if (InternetAddress.tryParse(v) != null) ip = v;
      }
    }
    return (loc: loc, ip: ip);
  }

  /// Evaluates ChatGPT availability from trace metadata and optional API status.
  static ServiceUnlockResult evaluateChatGpt({
    required String loc,
    required String ip,
    int? apiStatusCode,
    String apiBody = '',
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final code = loc.trim().toUpperCase();
    final low = apiBody.toLowerCase();
    if (low.contains('unsupported_country') ||
        low.contains('unable to load site') ||
        (code.isNotEmpty && _openAiRestrictedCountries.contains(code))) {
      return ServiceUnlockResult(
        service: UnlockServiceId.chatgpt,
        status: UnlockStatus.restricted,
        regionCode: code,
        exitIp: ip,
        probedAt: ts,
      );
    }
    if (code.isEmpty && (apiStatusCode == null || apiStatusCode >= 500)) {
      return ServiceUnlockResult(
        service: UnlockServiceId.chatgpt,
        status: UnlockStatus.failed,
        probedAt: ts,
      );
    }
    if (apiStatusCode == 403 && code.isEmpty) {
      return ServiceUnlockResult(
        service: UnlockServiceId.chatgpt,
        status: UnlockStatus.restricted,
        exitIp: ip,
        probedAt: ts,
      );
    }
    return ServiceUnlockResult(
      service: UnlockServiceId.chatgpt,
      status: UnlockStatus.unlocked,
      regionCode: code,
      exitIp: ip,
      probedAt: ts,
    );
  }

  /// Evaluates Claude availability from Cloudflare trace + landing status.
  static ServiceUnlockResult evaluateClaude({
    required String loc,
    required String ip,
    int? pageStatusCode,
    String locationHeader = '',
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final code = loc.trim().toUpperCase();
    final redir = locationHeader.toLowerCase();
    if (redir.contains('unavailable') ||
        redir.contains('app-unavailable') ||
        (code.isNotEmpty && _claudeRestrictedCountries.contains(code))) {
      return ServiceUnlockResult(
        service: UnlockServiceId.claude,
        status: UnlockStatus.restricted,
        regionCode: code,
        exitIp: ip,
        probedAt: ts,
      );
    }
    if (code.isEmpty && pageStatusCode == null) {
      return ServiceUnlockResult(
        service: UnlockServiceId.claude,
        status: UnlockStatus.failed,
        probedAt: ts,
      );
    }
    return ServiceUnlockResult(
      service: UnlockServiceId.claude,
      status: UnlockStatus.unlocked,
      regionCode: code,
      exitIp: ip,
      probedAt: ts,
    );
  }

  /// Evaluates Gemini availability from Google's fast HTTP/1.1 Generative Language API
  /// & AI Studio redirect probes (avoids the 28KB-header HTTP/1.1 stall on gemini.google.com).
  static ServiceUnlockResult evaluateGeminiApi({
    int? apiStatusCode,
    String apiBody = '',
    int? studioStatusCode,
    String studioLocation = '',
    String regionCode = '',
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final bodyLow = apiBody.toLowerCase();
    final studioLocLow = studioLocation.toLowerCase();
    var reg = regionCode.trim().toUpperCase();

    if (bodyLow.contains('location is not supported') ||
        bodyLow.contains('failed_precondition') ||
        studioLocLow.contains('available_regions') ||
        studioLocLow.contains('unavailable') ||
        studioLocLow.contains('unsupported') ||
        studioLocLow.contains('google.com/sorry')) {
      if (reg.isNotEmpty && !_geminiRestrictedCountries.contains(reg)) {
        // General Google took a different route than geosite-google-gemini
        reg = '';
      }
      return ServiceUnlockResult(
        service: UnlockServiceId.gemini,
        status: UnlockStatus.restricted,
        regionCode: reg,
        probedAt: ts,
      );
    }

    if (bodyLow.contains('api_key_invalid') ||
        bodyLow.contains('api key not valid') ||
        (apiStatusCode != null && apiStatusCode >= 200 && apiStatusCode < 300) ||
        studioLocLow.contains('/welcome') ||
        studioLocLow.contains('/app') ||
        (studioStatusCode != null &&
            studioStatusCode >= 200 &&
            studioStatusCode < 400 &&
            !studioLocLow.contains('sorry'))) {
      if (reg.isNotEmpty && _geminiRestrictedCountries.contains(reg)) {
        // General Google exited in a restricted country while Gemini itself is split-routed & unlocked
        reg = '';
      }
      return ServiceUnlockResult(
        service: UnlockServiceId.gemini,
        status: UnlockStatus.unlocked,
        regionCode: reg,
        probedAt: ts,
      );
    }

    if (apiStatusCode == 403 || apiStatusCode == 451) {
      return ServiceUnlockResult(
        service: UnlockServiceId.gemini,
        status: UnlockStatus.restricted,
        regionCode: reg,
        probedAt: ts,
      );
    }

    return ServiceUnlockResult(
      service: UnlockServiceId.gemini,
      status: UnlockStatus.failed,
      regionCode: reg,
      probedAt: ts,
    );
  }

  /// Evaluates Google Gemini availability from HTTP status, redirect URL, and HTML head.
  static ServiceUnlockResult evaluateGemini({
    required int statusCode,
    required String finalUrlOrLocation,
    required String bodyHead,
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final locLow = finalUrlOrLocation.toLowerCase();
    final bodyLow = bodyHead.toLowerCase();
    final region = _extractGoogleRegionCode(bodyHead);

    if (locLow.contains('/faq') ||
        locLow.contains('unsupported') ||
        locLow.contains('google.com/sorry') ||
        bodyLow.contains('isn\'t currently supported') ||
        bodyLow.contains('is not currently supported') ||
        (region.isNotEmpty && _geminiRestrictedCountries.contains(region))) {
      return ServiceUnlockResult(
        service: UnlockServiceId.gemini,
        status: UnlockStatus.restricted,
        regionCode: region,
        probedAt: ts,
      );
    }
    if (statusCode >= 200 && statusCode < 400) {
      return ServiceUnlockResult(
        service: UnlockServiceId.gemini,
        status: UnlockStatus.unlocked,
        regionCode: region,
        probedAt: ts,
      );
    }
    if (statusCode == 403 || statusCode == 451) {
      return ServiceUnlockResult(
        service: UnlockServiceId.gemini,
        status: UnlockStatus.restricted,
        regionCode: region,
        probedAt: ts,
      );
    }
    return ServiceUnlockResult(
      service: UnlockServiceId.gemini,
      status: UnlockStatus.failed,
      probedAt: ts,
    );
  }

  /// Evaluates Netflix 2-stage probe (licensed title + Netflix original fallback).
  static ServiceUnlockResult evaluateNetflix({
    required int? licensedStatus,
    String licensedLocation = '',
    String licensedOrigUrl = '',
    int? originalStatus,
    String originalLocation = '',
    String originalOrigUrl = '',
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final reg1 = _extractNetflixRegion(licensedLocation, licensedOrigUrl);
    if (licensedStatus == 200 ||
        ((licensedStatus == 301 || licensedStatus == 302) &&
            !licensedLocation.toLowerCase().contains('notavailable'))) {
      return ServiceUnlockResult(
        service: UnlockServiceId.netflix,
        status: UnlockStatus.unlocked,
        regionCode: reg1,
        probedAt: ts,
      );
    }

    final reg2 = reg1.isNotEmpty
        ? reg1
        : _extractNetflixRegion(originalLocation, originalOrigUrl);
    if (originalStatus == 200 ||
        ((originalStatus == 301 || originalStatus == 302) &&
            !originalLocation.toLowerCase().contains('notavailable'))) {
      return ServiceUnlockResult(
        service: UnlockServiceId.netflix,
        status: UnlockStatus.partial,
        regionCode: reg2,
        probedAt: ts,
      );
    }

    if (licensedStatus == 403 ||
        licensedStatus == 404 ||
        originalStatus == 403 ||
        originalStatus == 404) {
      return ServiceUnlockResult(
        service: UnlockServiceId.netflix,
        status: UnlockStatus.restricted,
        regionCode: reg2,
        probedAt: ts,
      );
    }

    return ServiceUnlockResult(
      service: UnlockServiceId.netflix,
      status: UnlockStatus.failed,
      probedAt: ts,
    );
  }

  /// Evaluates YouTube / YouTube Premium region & reachability.
  static ServiceUnlockResult evaluateYouTube({
    required int statusCode,
    required String finalUrl,
    required String bodyHead,
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    if (finalUrl.toLowerCase().contains('google.com/sorry') ||
        statusCode == 403 ||
        statusCode == 451) {
      return ServiceUnlockResult(
        service: UnlockServiceId.youtube,
        status: UnlockStatus.restricted,
        probedAt: ts,
      );
    }
    final region = _extractYouTubeRegion(bodyHead);
    if (region == 'CN') {
      return ServiceUnlockResult(
        service: UnlockServiceId.youtube,
        status: UnlockStatus.restricted,
        regionCode: 'CN',
        probedAt: ts,
      );
    }
    if (statusCode >= 200 && statusCode < 400) {
      return ServiceUnlockResult(
        service: UnlockServiceId.youtube,
        status: UnlockStatus.unlocked,
        regionCode: region,
        probedAt: ts,
      );
    }
    return ServiceUnlockResult(
      service: UnlockServiceId.youtube,
      status: UnlockStatus.failed,
      probedAt: ts,
    );
  }

  static final RegExp _netflixLocaleRe =
      RegExp(r'netflix\.com/([a-zA-Z]{2})(?:-[a-zA-Z]+)?/', caseSensitive: false);
  static final RegExp _netflixPathLocaleRe =
      RegExp(r'^/([a-zA-Z]{2})(?:-[a-zA-Z]+)?/title', caseSensitive: false);
  static final RegExp _ytCountryCodeRe =
      RegExp(r'"(?:countryCode|GL)"\s*:\s*"([A-Z]{2})"');
  static final RegExp _geminiIso3Re =
      RegExp(r',2,1,200,"([A-Z]{2,3})"');
  static final RegExp _tiktokRegionRe =
      RegExp(r'"region"\s*:\s*"([A-Za-z]{2})"');
  static final RegExp _spotifyCountryRe =
      RegExp(r'(?:"country"|"userCountry")\s*:\s*"([A-Za-z]{2})"');
  static final RegExp _spotifyPathLocaleRe =
      RegExp(r'/([a-zA-Z]{2})-[a-zA-Z]{2,3}/');

  static const Map<String, String> _iso3ToIso2 = <String, String>{
    'USA': 'US', 'TWN': 'TW', 'HKG': 'HK', 'MAC': 'MO', 'SGP': 'SG',
    'JPN': 'JP', 'KOR': 'KR', 'GBR': 'GB', 'DEU': 'DE', 'FRA': 'FR',
    'NLD': 'NL', 'CAN': 'CA', 'AUS': 'AU', 'IND': 'IN', 'MYS': 'MY',
    'THA': 'TH', 'VNM': 'VN', 'PHL': 'PH', 'IDN': 'ID', 'TUR': 'TR',
    'RUS': 'RU', 'BRA': 'BR', 'ARG': 'AR', 'MEX': 'MX', 'CHL': 'CL',
    'COL': 'CO', 'PER': 'PE', 'ZAF': 'ZA', 'ARE': 'AE', 'ISR': 'IL',
    'SAU': 'SA', 'QAT': 'QA', 'CHE': 'CH', 'SWE': 'SE', 'NOR': 'NO',
    'FIN': 'FI', 'DNK': 'DK', 'POL': 'PL', 'ITA': 'IT', 'ESP': 'ES',
    'PRT': 'PT', 'AUT': 'AT', 'BEL': 'BE', 'IRL': 'IE', 'LUX': 'LU',
    'ISL': 'IS', 'NZL': 'NZ', 'UKR': 'UA', 'ROU': 'RO', 'BGR': 'BG',
    'CZE': 'CZ', 'HUN': 'HU', 'GRC': 'GR', 'HRV': 'HR', 'SRB': 'RS',
    'SVK': 'SK', 'SVN': 'SI', 'EST': 'EE', 'LVA': 'LV', 'LTU': 'LT',
    'CHN': 'CN', 'PAK': 'PK', 'BGD': 'BD', 'LKA': 'LK', 'NPL': 'NP',
    'KAZ': 'KZ', 'UZB': 'UZ', 'NGA': 'NG', 'EGY': 'EG', 'KEN': 'KE',
    'MAR': 'MA', 'CYP': 'CY', 'MLT': 'MT', 'PAN': 'PA', 'CRI': 'CR',
  };

  static String _normalizeIsoRegion(String raw) {
    final code = raw.trim().toUpperCase();
    if (code.length == 2) return code;
    if (code.length == 3) return _iso3ToIso2[code] ?? '';
    return '';
  }

  static String _extractNetflixRegion(String location, String origUrl) {
    for (final s in [location, origUrl]) {
      if (s.isEmpty) continue;
      final m1 = _netflixLocaleRe.firstMatch(s);
      if (m1 != null) return m1.group(1)!.toUpperCase();
      final m2 = _netflixPathLocaleRe.firstMatch(s);
      if (m2 != null) return m2.group(1)!.toUpperCase();
    }
    return '';
  }

  static String _extractYouTubeRegion(String bodyHead) {
    final m = _ytCountryCodeRe.firstMatch(bodyHead);
    if (m != null) return m.group(1)!.toUpperCase();
    return '';
  }

  static String _extractGoogleRegionCode(String bodyHead) {
    final iso3 = _geminiIso3Re.firstMatch(bodyHead);
    if (iso3 != null) {
      final mapped = _normalizeIsoRegion(iso3.group(1)!);
      if (mapped.isNotEmpty) return mapped;
    }
    final yt = _ytCountryCodeRe.firstMatch(bodyHead);
    if (yt != null) return yt.group(1)!.toUpperCase();
    final glMatch =
        RegExp(r'"gl"\s*:\s*"([A-Za-z]{2})"').firstMatch(bodyHead);
    if (glMatch != null) return glMatch.group(1)!.toUpperCase();
    return '';
  }

  /// Probes all [services] concurrently via `127.0.0.1:[proxyPort]`.
  /// Streams incremental updates via [onEachResult] as each platform finishes.
  static Future<Map<UnlockServiceId, ServiceUnlockResult>> probeServices({
    required List<UnlockServiceId> services,
    required int proxyPort,
    String proxyHost = '127.0.0.1',
    Duration timeout = const Duration(seconds: 8),
    Future<void> Function(UnlockServiceId service, String host)?
        onSocketConnected,
    Future<String> Function(UnlockServiceId service)? resolveNodeName,
    void Function(ServiceUnlockResult result)? onEachResult,
  }) async {
    if (services.isEmpty || proxyPort <= 0 || proxyPort > 65535) {
      return const <UnlockServiceId, ServiceUnlockResult>{};
    }

    final results = <UnlockServiceId, ServiceUnlockResult>{};
    const maxConcurrency = 3;
    int cursor = 0;

    Future<void> worker() async {
      while (true) {
        if (cursor >= services.length) return;
        final svc = services[cursor++];
        final res = await probeSingle(
          service: svc,
          proxyPort: proxyPort,
          proxyHost: proxyHost,
          timeout: timeout,
          onSocketConnected: onSocketConnected,
          resolveNodeName: resolveNodeName,
        );
        results[svc] = res;
        onEachResult?.call(res);
      }
    }

    final workerCount =
        services.length < maxConcurrency ? services.length : maxConcurrency;
    await Future.wait([for (int i = 0; i < workerCount; i++) worker()]);
    return results;
  }

  static Future<ServiceUnlockResult> probeSingle({
    required UnlockServiceId service,
    required int proxyPort,
    String proxyHost = '127.0.0.1',
    Duration timeout = const Duration(seconds: 8),
    Future<void> Function(UnlockServiceId service, String host)?
        onSocketConnected,
    Future<String> Function(UnlockServiceId service)? resolveNodeName,
  }) async {
    Future<ServiceUnlockResult> attemptOnce() async {
      final client = HttpClient()
        ..connectionTimeout = timeout
        ..idleTimeout = const Duration(seconds: 2)
        ..findProxy = ((_) => 'PROXY $proxyHost:$proxyPort')
        ..userAgent = _browserUa;

      try {
        final rawRes = await _dispatchProbe(
          client,
          service,
          timeout,
          onSocketOpen: onSocketConnected == null
              ? null
              : (host) => onSocketConnected(service, host),
        ).timeout(
          timeout + const Duration(seconds: 2),
          onTimeout: () => ServiceUnlockResult(
            service: service,
            status: UnlockStatus.failed,
            probedAt: DateTime.now(),
          ),
        );
        if (rawRes.nodeName.isEmpty && resolveNodeName != null) {
          try {
            final resolved = (await resolveNodeName(service)).trim();
            if (resolved.isNotEmpty) {
              return rawRes.copyWith(nodeName: resolved);
            }
          } catch (_) {}
        }
        return rawRes;
      } catch (_) {
        String fallbackNode = '';
        if (resolveNodeName != null) {
          try {
            fallbackNode = (await resolveNodeName(service)).trim();
          } catch (_) {}
        }
        return ServiceUnlockResult(
          service: service,
          status: UnlockStatus.failed,
          nodeName: fallbackNode,
          probedAt: DateTime.now(),
        );
      } finally {
        try {
          client.close(force: true);
        } catch (_) {}
      }
    }

    final sw = Stopwatch()..start();
    final first = await attemptOnce();
    if (first.status == UnlockStatus.failed &&
        sw.elapsed < const Duration(seconds: 4)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      return attemptOnce();
    }
    return first;
  }

  static Future<ServiceUnlockResult> _dispatchProbe(
    HttpClient client,
    UnlockServiceId service,
    Duration timeout, {
    Future<void> Function(String host)? onSocketOpen,
  }) async {
    Future<
        ({
          int statusCode,
          String location,
          String origUrlHeader,
          String finalUrl,
          String body,
        })?> fetch(
      String url, {
      Duration? customTimeout,
      bool followRedirects = true,
      int maxBytes = 16384,
      bool Function(String partialBody)? stopWhenBodyMatches,
    }) {
      return _fetchHead(
        client,
        url,
        timeout: customTimeout ?? timeout,
        followRedirects: followRedirects,
        maxBytes: maxBytes,
        stopWhenBodyMatches: stopWhenBodyMatches,
        onSocketOpen: onSocketOpen,
      );
    }

    switch (service) {
      case UnlockServiceId.chatgpt:
        final traceSnap = await fetch(
          'https://chatgpt.com/cdn-cgi/trace',
          maxBytes: 4096,
        );
        final trace = parseCloudflareTrace(traceSnap?.body ?? '');
        final apiSnap = await fetch(
          'https://ios.chat.openai.com/public-api/mobile/server_status/v1',
          maxBytes: 4096,
        );
        return evaluateChatGpt(
          loc: trace.loc,
          ip: trace.ip,
          apiStatusCode: apiSnap?.statusCode ?? traceSnap?.statusCode,
          apiBody: apiSnap?.body ?? '',
        );

      case UnlockServiceId.claude:
        final traceSnap = await fetch(
          'https://claude.ai/cdn-cgi/trace',
          maxBytes: 4096,
        );
        if (traceSnap == null) {
          return ServiceUnlockResult(
            service: service,
            status: UnlockStatus.failed,
            probedAt: DateTime.now(),
          );
        }
        final trace = parseCloudflareTrace(traceSnap.body);
        return evaluateClaude(
          loc: trace.loc,
          ip: trace.ip,
          pageStatusCode: traceSnap.statusCode,
        );

      case UnlockServiceId.gemini:
        // Probe Google's lightweight Generative Language API + AI Studio redirect
        // for authoritative geosite-google-gemini availability, paired with
        // policies.google.com (~0.8s, captcha-free `,200,"XXX"`) for ISO region code.
        final regionScanTimeout = timeout > const Duration(seconds: 4)
            ? const Duration(seconds: 4)
            : timeout;
        final geminiFutures = await Future.wait([
          fetch(
            'https://generativelanguage.googleapis.com/v1beta/models?key=AIzaSyAxiomProbeCheck000000000000000000',
            followRedirects: false,
            maxBytes: 4096,
          ),
          fetch(
            'https://aistudio.google.com/',
            followRedirects: false,
            maxBytes: 4096,
          ),
          _fetchHead(
            client,
            'https://policies.google.com/?hl=en',
            timeout: regionScanTimeout,
            followRedirects: true,
            maxBytes: 589824,
            stopWhenBodyMatches: (partial) =>
                _geminiIso3Re.hasMatch(partial),
          ),
        ]);
        final apiSnap = geminiFutures[0];
        final studioSnap = geminiFutures[1];
        final regionSnap = geminiFutures[2];
        final googleRegion =
            regionSnap != null ? _extractGoogleRegionCode(regionSnap.body) : '';

        if (apiSnap != null || studioSnap != null) {
          return evaluateGeminiApi(
            apiStatusCode: apiSnap?.statusCode,
            apiBody: apiSnap?.body ?? '',
            studioStatusCode: studioSnap?.statusCode,
            studioLocation: studioSnap?.location ?? '',
            regionCode: googleRegion,
          );
        }
        return ServiceUnlockResult(
          service: service,
          status: UnlockStatus.failed,
          probedAt: DateTime.now(),
        );

      case UnlockServiceId.grok:
        final traceSnap = await fetch(
          'https://grok.com/cdn-cgi/trace',
          maxBytes: 4096,
        );
        if (traceSnap == null) {
          return ServiceUnlockResult(
            service: service,
            status: UnlockStatus.failed,
            probedAt: DateTime.now(),
          );
        }
        final trace = parseCloudflareTrace(traceSnap.body);
        if (trace.loc.isNotEmpty &&
            _grokRestrictedCountries.contains(trace.loc)) {
          return ServiceUnlockResult(
            service: service,
            status: UnlockStatus.restricted,
            regionCode: trace.loc,
            exitIp: trace.ip,
            probedAt: DateTime.now(),
          );
        }
        return ServiceUnlockResult(
          service: service,
          status: traceSnap.statusCode == 451
              ? UnlockStatus.restricted
              : UnlockStatus.unlocked,
          regionCode: trace.loc,
          exitIp: trace.ip,
          probedAt: DateTime.now(),
        );

      case UnlockServiceId.perplexity:
        final traceSnap = await fetch(
          'https://www.perplexity.ai/cdn-cgi/trace',
          maxBytes: 4096,
        );
        if (traceSnap == null) {
          return ServiceUnlockResult(
            service: service,
            status: UnlockStatus.failed,
            probedAt: DateTime.now(),
          );
        }
        final trace = parseCloudflareTrace(traceSnap.body);
        final blocked = trace.loc == 'CN' || traceSnap.statusCode == 451;
        return ServiceUnlockResult(
          service: service,
          status: blocked ? UnlockStatus.restricted : UnlockStatus.unlocked,
          regionCode: trace.loc,
          exitIp: trace.ip,
          probedAt: DateTime.now(),
        );

      case UnlockServiceId.netflix:
        final lic = await fetch(
          'https://www.netflix.com/title/81280792',
          followRedirects: false,
          maxBytes: 4096,
        );
        if (lic != null &&
            (lic.statusCode == 200 ||
                ((lic.statusCode == 301 || lic.statusCode == 302) &&
                    !lic.location.toLowerCase().contains('notavailable')))) {
          return evaluateNetflix(
            licensedStatus: lic.statusCode,
            licensedLocation: lic.location,
            licensedOrigUrl: lic.origUrlHeader,
          );
        }
        final orig = await fetch(
          'https://www.netflix.com/title/80018499',
          followRedirects: false,
          maxBytes: 4096,
        );
        return evaluateNetflix(
          licensedStatus: lic?.statusCode,
          licensedLocation: lic?.location ?? '',
          licensedOrigUrl: lic?.origUrlHeader ?? '',
          originalStatus: orig?.statusCode,
          originalLocation: orig?.location ?? '',
          originalOrigUrl: orig?.origUrlHeader ?? '',
        );

      case UnlockServiceId.youtube:
        final yt = await fetch(
          'https://www.youtube.com/premium',
          followRedirects: true,
          maxBytes: 81920,
          stopWhenBodyMatches: (partial) =>
              _extractYouTubeRegion(partial).isNotEmpty,
        );
        if (yt == null) {
          return ServiceUnlockResult(
            service: service,
            status: UnlockStatus.failed,
            probedAt: DateTime.now(),
          );
        }
        return evaluateYouTube(
          statusCode: yt.statusCode,
          finalUrl: yt.finalUrl,
          bodyHead: yt.body,
        );

      case UnlockServiceId.tiktok:
        final traceSnap = await fetch(
          'https://www.tiktok.com/cdn-cgi/trace',
          maxBytes: 4096,
        );
        if (traceSnap != null && traceSnap.body.contains('loc=')) {
          final trace = parseCloudflareTrace(traceSnap.body);
          final blocked = _tiktokRestrictedCountries.contains(trace.loc);
          return ServiceUnlockResult(
            service: service,
            status: blocked ? UnlockStatus.restricted : UnlockStatus.unlocked,
            regionCode: trace.loc,
            exitIp: trace.ip,
            probedAt: DateTime.now(),
          );
        }
        final page = await fetch(
          'https://www.tiktok.com/explore',
          followRedirects: true,
          maxBytes: 49152,
        );
        if (page == null) {
          return ServiceUnlockResult(
            service: service,
            status: UnlockStatus.failed,
            probedAt: DateTime.now(),
          );
        }
        final regMatch = _tiktokRegionRe.firstMatch(page.body);
        final reg = regMatch != null ? regMatch.group(1)!.toUpperCase() : '';
        final blocked = page.statusCode == 403 ||
            page.statusCode == 451 ||
            (reg.isNotEmpty && _tiktokRestrictedCountries.contains(reg));
        return ServiceUnlockResult(
          service: service,
          status: blocked ? UnlockStatus.restricted : UnlockStatus.unlocked,
          regionCode: reg,
          probedAt: DateTime.now(),
        );

      case UnlockServiceId.maxHbo:
        final snap = await fetch(
          'https://www.max.com/',
          followRedirects: false,
          maxBytes: 8192,
        );
        if (snap == null) {
          return ServiceUnlockResult(
            service: service,
            status: UnlockStatus.failed,
            probedAt: DateTime.now(),
          );
        }
        final locLow = snap.location.toLowerCase();
        final blocked = snap.statusCode == 403 ||
            snap.statusCode == 451 ||
            locLow.contains('geo-availability') ||
            locLow.contains('not-available');
        final pathReg = RegExp(r'/([a-zA-Z]{2})/[a-zA-Z]{2}').firstMatch(snap.location);
        final reg = pathReg != null ? pathReg.group(1)!.toUpperCase() : '';
        return ServiceUnlockResult(
          service: service,
          status: blocked ? UnlockStatus.restricted : UnlockStatus.unlocked,
          regionCode: reg,
          probedAt: DateTime.now(),
        );

      case UnlockServiceId.spotify:
        final snap = await fetch(
          'https://open.spotify.com/',
          followRedirects: true,
          maxBytes: 49152,
        );
        if (snap == null) {
          return ServiceUnlockResult(
            service: service,
            status: UnlockStatus.failed,
            probedAt: DateTime.now(),
          );
        }
        String reg = '';
        final m1 = _spotifyCountryRe.firstMatch(snap.body);
        if (m1 != null) {
          reg = m1.group(1)!.toUpperCase();
        } else {
          final m2 = _spotifyPathLocaleRe.firstMatch(snap.finalUrl);
          if (m2 != null) reg = m2.group(1)!.toUpperCase();
        }
        final blocked = snap.statusCode == 403 ||
            snap.statusCode == 451 ||
            snap.finalUrl.toLowerCase().contains('unavailable');
        return ServiceUnlockResult(
          service: service,
          status: blocked ? UnlockStatus.restricted : UnlockStatus.unlocked,
          regionCode: reg,
          probedAt: DateTime.now(),
        );
    }
  }

  static Future<
      ({
        int statusCode,
        String location,
        String origUrlHeader,
        String finalUrl,
        String body,
      })?> _fetchHead(
    HttpClient client,
    String url, {
    required Duration timeout,
    bool followRedirects = true,
    int maxBytes = 16384,
    bool browserNavigateHeaders = false,
    bool Function(String partialBody)? stopWhenBodyMatches,
    Future<void> Function(String host)? onSocketOpen,
  }) async {
    try {
      final uri = Uri.parse(url);
      final req = await client.getUrl(uri).timeout(timeout);
      req.followRedirects = followRedirects;
      req.maxRedirects = 5;
      req.headers.set(HttpHeaders.acceptLanguageHeader, 'en-US,en;q=0.9');
      req.headers.set(
        HttpHeaders.acceptHeader,
        'text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8',
      );
      if (browserNavigateHeaders) {
        req.headers.set('Sec-Fetch-Dest', 'document');
        req.headers.set('Sec-Fetch-Mode', 'navigate');
        req.headers.set('Sec-Fetch-Site', 'none');
        req.headers.set('Upgrade-Insecure-Requests', '1');
      }
      final res = await req.close().timeout(timeout);
      final socketSnapFuture = onSocketOpen?.call(uri.host);
      final location = res.headers.value(HttpHeaders.locationHeader) ?? '';
      final origUrl = res.headers.value('x-originating-url') ?? '';
      final finalUrl = res.redirects.isNotEmpty
          ? res.redirects.last.location.toString()
          : url;

      final builder = BytesBuilder(copy: false);
      int lastCheckedBytes = 0;
      final subCompleter = Completer<void>();
      StreamSubscription<List<int>>? sub;
      sub = res.listen(
        (chunk) {
          final remaining = maxBytes - builder.length;
          if (remaining > 0) {
            builder.add(
              chunk.length <= remaining ? chunk : chunk.sublist(0, remaining),
            );
          }
          bool matchedEarly = false;
          if (stopWhenBodyMatches != null &&
              builder.length - lastCheckedBytes >= 8192) {
            lastCheckedBytes = builder.length;
            final partial = utf8.decode(builder.toBytes(), allowMalformed: true);
            matchedEarly = stopWhenBodyMatches(partial);
          }
          if ((matchedEarly || builder.length >= maxBytes) &&
              !subCompleter.isCompleted) {
            subCompleter.complete();
            unawaited(sub?.cancel());
          }
        },
        onDone: () {
          if (!subCompleter.isCompleted) subCompleter.complete();
        },
        onError: (_) {
          if (!subCompleter.isCompleted) subCompleter.complete();
        },
        cancelOnError: true,
      );
      await subCompleter.future.timeout(timeout, onTimeout: () {
        unawaited(sub?.cancel());
      });
      if (socketSnapFuture != null) {
        try {
          await socketSnapFuture.timeout(const Duration(milliseconds: 500));
        } catch (_) {}
      }

      final body = utf8.decode(builder.takeBytes(), allowMalformed: true);
      return (
        statusCode: res.statusCode,
        location: location,
        origUrlHeader: origUrl,
        finalUrl: finalUrl,
        body: body,
      );
    } catch (_) {
      return null;
    }
  }
}
