import '../../core/utils/formatters.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/subscription_group.dart';
import '../l10n/app_i18n.dart';

/// Cleaned, non-destructive presentation metadata derived from a [ProxyNode].
///
/// Never mutates the underlying node name or outbound tag; strictly used to
/// keep Dashboard cards crisp, emoji-free, and truncation-free.
class CleanedNodeDisplay {
  const CleanedNodeDisplay({
    required this.node,
    required this.countryCode,
    required this.regionName,
    required this.fullCleanTitle,
    required this.regionalShortTitle,
    required this.tags,
  });

  final ProxyNode node;
  final String countryCode;
  final String regionName;
  final String fullCleanTitle;
  final String regionalShortTitle;
  final List<String> tags;

  /// Concise bottom-line subtitle inside node tiles (e.g. `Hy2 · BGP · Stream` or `VLESS`).
  String buildSubtitle({String? sourceLabel}) {
    final proto = tags.isNotEmpty
        ? _shortProtocolName(node.protocol)
        : node.protocol.displayName;
    final parts = <String>[
      if (sourceLabel != null && sourceLabel.isNotEmpty) sourceLabel,
      proto,
      ...tags.take(2),
    ];
    return parts.join(' · ');
  }

  /// Subtitle for Hero Connection Card (e.g. `Hysteria2 · Singapore · BGP`).
  String get heroSubtitle {
    final parts = <String>[
      node.protocol.displayName,
      if (regionName.isNotEmpty && regionName != tr('Other')) regionName,
      ...tags.take(2),
    ];
    return parts.join(' · ');
  }

  static String _shortProtocolName(ProxyProtocol p) => switch (p) {
        ProxyProtocol.hysteria2 => 'Hy2',
        ProxyProtocol.shadowsocks => 'SS',
        _ => p.displayName,
      };
}

/// A regional bucket of nodes for unified collapsible region rows.
class RegionalNodeBucket {
  const RegionalNodeBucket({
    required this.countryCode,
    required this.regionName,
    required this.items,
    this.fastestLatencyMs,
    this.fastestNode,
  });

  final String countryCode;
  final String regionName;
  final List<CleanedNodeDisplay> items;
  final int? fastestLatencyMs;
  final ProxyNode? fastestNode;

  String get key => countryCode.isNotEmpty ? countryCode : 'OTHER';
}

class NodeDisplayCleaner {
  static final Expando<(AppLanguage, CleanedNodeDisplay)> _displayMemo =
      Expando<(AppLanguage, CleanedNodeDisplay)>('cleanedNodeDisplayMemo');

  static final RegExp _infoNodeRegex = RegExp(
    r'(remaining\s*traffic|traffic\s*left|available\s*traffic|data\s*left|plan\s*expir|expir(?:e|y|ation)|valid\s*until|next\s*reset|traffic\s*reset|reset\s*in|latest\s*url|official\s*(?:site|channel)|support\s*group|update\s*subscription|plan\s*expired)',
    caseSensitive: false,
  );

  static final RegExp _trafficExtractRegex = RegExp(
    r'(?:remaining\s*traffic|traffic\s*left|available\s*traffic|data\s*left)\s*[:]?\s*([0-9]+(?:\.[0-9]+)?\s*[TGMK]i?B?)',
    caseSensitive: false,
  );

  static final RegExp _resetDaysExtractRegex = RegExp(
    r'(?:next\s*reset(?:\s*in)?|traffic\s*reset(?:\s*in)?|reset\s*in)\s*[:]?\s*(\d+)\s*d(?:ays?)?',
    caseSensitive: false,
  );

  static final RegExp _expireDateExtractRegex = RegExp(
    r'(?:plan\s*expir(?:es?|y)|expir(?:es?|y|ation)(?:\s*date)?|valid\s*until)\s*[:]?\s*(\d{4}[-/.]\d{1,2}[-/.]\d{1,2})',
    caseSensitive: false,
  );

  static final RegExp _emojiStripRegex = RegExp(
    r'[\u{1F1E6}-\u{1F1FF}]{2}|[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}\u{200D}]',
    unicode: true,
  );

  static final RegExp _jmsNodeRegex = RegExp(
    r'^JMS-\d+@([a-z0-9\-]+)\.',
    caseSensitive: false,
  );

  static const Map<String, String> _regionNames = <String, String>{
    'HK': 'Hong Kong',
    'TW': 'Taiwan',
    'MO': 'Macao',
    'SG': 'Singapore',
    'JP': 'Japan',
    'KR': 'South Korea',
    'US': 'United States',
    'GB': 'United Kingdom',
    'DE': 'Germany',
    'FR': 'France',
    'NL': 'Netherlands',
    'RU': 'Russia',
    'CA': 'Canada',
    'AU': 'Australia',
    'IN': 'India',
    'TR': 'Turkey',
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

  static final List<(String, RegExp)> _regionMatchers = <(String, RegExp)>[
    ('SG', RegExp(r'\bSGP?\b|\bSIN\b|Singapore', caseSensitive: false)),
    ('JP', RegExp(r'\bJPN?\b|\bNRT\b|\bHND\b|\bKIX\b|Japan|Tokyo|Osaka|Nagoya', caseSensitive: false)),
    ('HK', RegExp(r'\bHKG?\b|Hong\s*Kong', caseSensitive: false)),
    ('TW', RegExp(r'\bTWN?\b|\bTPE\b|Taiwan|Taipei|Taichung|Changhua', caseSensitive: false)),
    ('MO', RegExp(r'\bMAC\b|Macao|Macau', caseSensitive: false)),
    ('KR', RegExp(r'\bKOR\b|\bKR\b|\bICN\b|Korea|Seoul|Chuncheon|Busan', caseSensitive: false)),
    ('US', RegExp(r'\bUSA?\b|\bLAX\b|\bSJC\b|\bSEA\b|\bJFK\b|\bORD\b|\bDFW\b|United\s*States|America|Los\s*Angeles|San\s*Jose|Silicon\s*Valley|Seattle|New\s*York|Chicago|Dallas', caseSensitive: false)),
    ('GB', RegExp(r'\bGBR?\b|\bUK\b|\bLHR\b|United\s*Kingdom|London|Manchester|Britain|Wales|Cardiff|Scotland|Edinburgh', caseSensitive: false)),
    ('DE', RegExp(r'\bDEU?\b|Germany|Frankfurt|Berlin', caseSensitive: false)),
    ('FR', RegExp(r'\bFRA?\b|\bCDG\b|France|Paris|Marseille', caseSensitive: false)),
    ('NL', RegExp(r'\bNLD?\b|\bAMS\b|Netherlands|Amsterdam', caseSensitive: false)),
    ('RU', RegExp(r'\bRUS?\b|Russia|Moscow|Novosibirsk|Khabarovsk', caseSensitive: false)),
    ('CA', RegExp(r'\bCAN\b|\bYYZ\b|\bYVR\b|Canada|Toronto|Vancouver|Montreal', caseSensitive: false)),
    ('AU', RegExp(r'\bAUS?\b|\bSYD\b|\bMEL\b|Australia|Sydney|Melbourne', caseSensitive: false)),
    ('IN', RegExp(r'\bIND\b|\bBOM\b|India|Mumbai|New\s*Delhi', caseSensitive: false)),
    ('TR', RegExp(r'\bTUR?\b|\bIST\b|Turkey|Istanbul', caseSensitive: false)),
    ('MY', RegExp(r'\bMYS?\b|\bKUL\b|Malaysia|Kuala\s*Lumpur', caseSensitive: false)),
    ('TH', RegExp(r'\bTHA?\b|\bBKK\b|Thailand|Bangkok', caseSensitive: false)),
    ('VN', RegExp(r'\bVNM?\b|Vietnam|Ho\s*Chi\s*Minh|Hanoi', caseSensitive: false)),
    ('PH', RegExp(r'\bPHL?\b|\bMNL\b|Philippines|Manila', caseSensitive: false)),
    ('ID', RegExp(r'\bIDN\b|\bCGK\b|Indonesia|Jakarta', caseSensitive: false)),
    ('BR', RegExp(r'\bBRA?\b|\bGRU\b|Brazil|Sao\s*Paulo', caseSensitive: false)),
    ('AR', RegExp(r'\bARG\b|Argentina|Buenos\s*Aires', caseSensitive: false)),
    ('CH', RegExp(r'\bCHE\b|\bZRH\b|Switzerland|Zurich', caseSensitive: false)),
    ('SE', RegExp(r'\bSWE\b|\bARN\b|Sweden|Stockholm', caseSensitive: false)),
    ('FI', RegExp(r'\bFIN\b|\bHEL\b|Finland|Helsinki', caseSensitive: false)),
    ('NO', RegExp(r'\bNOR\b|\bOSL\b|Norway|Oslo', caseSensitive: false)),
    ('IE', RegExp(r'\bIRL\b|\bDUB\b|Ireland|Dublin', caseSensitive: false)),
    ('IT', RegExp(r'\bITA\b|\bMXP\b|Italy|Milan|Rome', caseSensitive: false)),
    ('ES', RegExp(r'\bESP\b|\bMAD\b|Spain|Madrid', caseSensitive: false)),
    ('PL', RegExp(r'\bPOL\b|\bWAW\b|Poland|Warsaw', caseSensitive: false)),
    ('AE', RegExp(r'\bARE\b|\bUAE\b|\bDXB\b|Dubai', caseSensitive: false)),
    ('LU', RegExp(r'\bLUX\b|Luxembourg', caseSensitive: false)),
    ('KP', RegExp(r'\bPRK\b|North\s*Korea', caseSensitive: false)),
    ('AQ', RegExp(r'Antarctica', caseSensitive: false)),
    ('AT', RegExp(r'\bAUT\b|\bVIE\b|Austria|Vienna', caseSensitive: false)),
    ('BE', RegExp(r'\bBEL\b|\bBRU\b|Belgium|Brussels', caseSensitive: false)),
    ('UA', RegExp(r'\bUKR\b|Ukraine|Kyiv', caseSensitive: false)),
    ('CZ', RegExp(r'\bCZE\b|\bPRG\b|Czech(?:ia)?|Prague', caseSensitive: false)),
    ('HU', RegExp(r'\bHUN\b|\bBUD\b|Hungary|Budapest', caseSensitive: false)),
    ('RO', RegExp(r'\bROU\b|Romania|Bucharest', caseSensitive: false)),
    ('BG', RegExp(r'\bBGR\b|Bulgaria|Sofia', caseSensitive: false)),
    ('GR', RegExp(r'\bGRC\b|Greece|Athens', caseSensitive: false)),
    ('PT', RegExp(r'\bPRT\b|Portugal|Lisbon', caseSensitive: false)),
    ('DK', RegExp(r'\bDNK\b|\bCPH\b|Denmark|Copenhagen', caseSensitive: false)),
    ('IS', RegExp(r'\bISL\b|Iceland', caseSensitive: false)),
    ('IL', RegExp(r'\bISR\b|Israel|Tel\s*Aviv', caseSensitive: false)),
    ('SA', RegExp(r'\bSAU\b|Saudi\s*Arabia|Riyadh', caseSensitive: false)),
    ('ZA', RegExp(r'\bZAF\b|South\s*Africa|Johannesburg', caseSensitive: false)),
    ('EG', RegExp(r'\bEGY\b|Egypt|Cairo', caseSensitive: false)),
    ('NG', RegExp(r'\bNGA\b|Nigeria|Lagos', caseSensitive: false)),
    ('CL', RegExp(r'\bCHL\b|Chile|Santiago', caseSensitive: false)),
    ('CO', RegExp(r'\bCOL\b|Colombia|Bogota', caseSensitive: false)),
    ('PE', RegExp(r'\bPER\b|Peru|Lima', caseSensitive: false)),
    ('NZ', RegExp(r'\bNZL\b|\bAKL\b|New\s*Zealand|Auckland', caseSensitive: false)),
    ('KH', RegExp(r'\bKHM\b|Cambodia', caseSensitive: false)),
    ('PK', RegExp(r'\bPAK\b|Pakistan', caseSensitive: false)),
    ('KZ', RegExp(r'\bKAZ\b|Kazakhstan', caseSensitive: false)),
    ('EE', RegExp(r'\bEST\b|Estonia', caseSensitive: false)),
    ('LV', RegExp(r'\bLVA\b|Latvia', caseSensitive: false)),
    ('LT', RegExp(r'\bLTU\b|Lithuania', caseSensitive: false)),
    ('LA', RegExp(r'\bLAO\b|Laos|Vientiane', caseSensitive: false)),
    ('MA', RegExp(r'\bMAR\b|Morocco|Casablanca', caseSensitive: false)),
    ('RS', RegExp(r'\bSRB\b|Serbia|Belgrade', caseSensitive: false)),
    ('HR', RegExp(r'\bHRV\b|Croatia|Zagreb', caseSensitive: false)),
    ('AL', RegExp(r'\bALB\b|Albania|Tirana', caseSensitive: false)),
    ('CR', RegExp(r'\bCRI\b|Costa\s*Rica', caseSensitive: false)),
    ('GE', RegExp(r'\bGEO\b|Georgia|Tbilisi', caseSensitive: false)),
    ('SK', RegExp(r'\bSVK\b|Slovakia|Bratislava', caseSensitive: false)),
    ('SI', RegExp(r'\bSVN\b|Slovenia|Ljubljana', caseSensitive: false)),
    ('CY', RegExp(r'\bCYP\b|Cyprus|Nicosia', caseSensitive: false)),
    ('MD', RegExp(r'\bMDA\b|Moldova|Chisinau', caseSensitive: false)),
    ('AM', RegExp(r'\bARM\b|Armenia|Yerevan', caseSensitive: false)),
    ('AZ', RegExp(r'\bAZE\b|Azerbaijan|Baku', caseSensitive: false)),
    ('BY', RegExp(r'\bBLR\b|Belarus|Minsk', caseSensitive: false)),
    ('UZ', RegExp(r'\bUZB\b|Uzbekistan|Tashkent', caseSensitive: false)),
    ('BD', RegExp(r'\bBGD\b|Bangladesh|Dhaka', caseSensitive: false)),
    ('MM', RegExp(r'\bMMR\b|Myanmar|Yangon', caseSensitive: false)),
    ('MN', RegExp(r'\bMNG\b|Mongolia|Ulaanbaatar', caseSensitive: false)),
    ('NP', RegExp(r'\bNPL\b|Nepal|Kathmandu', caseSensitive: false)),
    ('LK', RegExp(r'\bLKA\b|Sri\s*Lanka|Colombo', caseSensitive: false)),
    ('QA', RegExp(r'\bQAT\b|Qatar|Doha', caseSensitive: false)),
    ('KW', RegExp(r'\bKWT\b|Kuwait', caseSensitive: false)),
    ('BH', RegExp(r'\bBHR\b|Bahrain', caseSensitive: false)),
    ('OM', RegExp(r'\bOMN\b|Oman|Muscat', caseSensitive: false)),
    ('JO', RegExp(r'\bJOR\b|Jordan|Amman', caseSensitive: false)),
    ('PA', RegExp(r'\bPAN\b|Panama', caseSensitive: false)),
    ('UY', RegExp(r'\bURY\b|Uruguay|Montevideo', caseSensitive: false)),
    ('EC', RegExp(r'\bECU\b|Ecuador|Quito', caseSensitive: false)),
    ('VE', RegExp(r'\bVEN\b|Venezuela|Caracas', caseSensitive: false)),
    ('KE', RegExp(r'\bKEN\b|Kenya|Nairobi', caseSensitive: false)),
    ('TN', RegExp(r'\bTUN\b|Tunisia|Tunis', caseSensitive: false)),
    ('DZ', RegExp(r'\bDZA\b|Algeria|Algiers', caseSensitive: false)),
    ('MT', RegExp(r'\bMLT\b|Malta', caseSensitive: false)),
    ('BA', RegExp(r'\bBIH\b|Bosnia|Sarajevo', caseSensitive: false)),
    ('MK', RegExp(r'\bMKD\b|North\s*Macedonia|Macedonia|Skopje', caseSensitive: false)),
    ('ME', RegExp(r'\bMNE\b|Montenegro|Podgorica', caseSensitive: false)),
    ('EU', RegExp(r'\bEUR?\b|Europe', caseSensitive: false)),
    ('MX', RegExp(r'\bMEX\b|Mexico', caseSensitive: false)),
    ('CN', RegExp(r'\bCHN\b|China|Shenzhen|Shanghai|Beijing|Guangzhou', caseSensitive: false)),
  ];

  static final Map<String, RegExp> _leadingRegionPrefixStrip = <String, RegExp>{
    'SG': RegExp(r'^(?:Singapore|SGP?|SIN)[\s\-_·.]*', caseSensitive: false),
    'JP': RegExp(r'^(?:Japan|JPN?)[\s\-_·.]*', caseSensitive: false),
    'HK': RegExp(r'^(?:Hong\s*Kong|HKG?)[\s\-_·.]*', caseSensitive: false),
    'TW': RegExp(r'^(?:Taiwan|TWN?)[\s\-_·.]*', caseSensitive: false),
    'MO': RegExp(r'^(?:Macao|Macau|MAC|MO)[\s\-_·.]*', caseSensitive: false),
    'KR': RegExp(r'^(?:South\s*Korea|Korea|KOR|KR)[\s\-_·.]*', caseSensitive: false),
    'US': RegExp(r'^(?:United\s*States|USA?|America)[\s\-_·.]*', caseSensitive: false),
    'GB': RegExp(r'^(?:United\s*Kingdom|UK|GBR?|Britain)[\s\-_·.]*', caseSensitive: false),
    'DE': RegExp(r'^(?:Germany|DEU?)[\s\-_·.]*', caseSensitive: false),
    'FR': RegExp(r'^(?:France|FRA?)[\s\-_·.]*', caseSensitive: false),
    'NL': RegExp(r'^(?:Netherlands|NLD?)[\s\-_·.]*', caseSensitive: false),
    'RU': RegExp(r'^(?:Russia|RUS?)[\s\-_·.]*', caseSensitive: false),
    'CA': RegExp(r'^(?:Canada|CAN|CA)[\s\-_·.]*', caseSensitive: false),
    'AU': RegExp(r'^(?:Australia|AUS?)[\s\-_·.]*', caseSensitive: false),
  };

  /// Returns true when [node] is an account/traffic/expiry notice pseudo-node
  /// rather than a real proxy server.
  static bool isInfoNoticeNode(ProxyNode node) {
    if (node.isChained) return false;
    final raw = node.name.trim();
    if (raw.isEmpty) return false;
    if (_infoNodeRegex.hasMatch(raw)) return true;
    final localized = AppI18n.nodeMatchers.infoNodeRegex;
    return localized != null && localized.hasMatch(raw);
  }

  /// Extracts a concise quota summary (e.g. `352.9G · Reset in 3d`) from either
  /// HTTP `SubscriptionTrafficInfo` headers OR notice pseudo-nodes in [allGroupNodes].
  static String extractSubscriptionSummary(
    SubscriptionGroup group,
    List<ProxyNode> allGroupNodes,
  ) {
    String? remainText;
    String? resetText;
    String? expireText;

    final t = group.aggregatedTrafficInfo ?? group.trafficInfo;
    if (t != null && t.totalBytes > 0) {
      final rem = (t.totalBytes - t.usedBytes).clamp(0, t.totalBytes);
      remainText = formatBytes(rem).replaceAll(' ', '');
    }
    if (t != null && t.expireTimestamp != null && t.expireTimestamp! > 0) {
      final dt = DateTime.fromMillisecondsSinceEpoch(t.expireTimestamp! * 1000);
      final days = dt.difference(DateTime.now()).inDays;
      if (days >= 0 && days <= 365) {
        expireText = trArgs('Expires in {days}d', {'days': days});
      } else {
        expireText =
            '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
      }
    }

    final matchers = AppI18n.nodeMatchers;
    for (final n in allGroupNodes) {
      final name = n.originalName;
      if (remainText == null) {
        final m = _trafficExtractRegex.firstMatch(name) ??
            matchers.trafficExtractRegex?.firstMatch(name);
        if (m != null) {
          final rawToken = m.group(1)!.replaceAll(' ', '').toUpperCase();
          final numMatch =
              RegExp(r'^([0-9]+(?:\.[0-9]+)?)([TGMK])').firstMatch(rawToken);
          if (numMatch != null) {
            final val = double.tryParse(numMatch.group(1)!);
            final unit = numMatch.group(2)!;
            if (val != null) {
              final numStr = val >= 100 || val == val.roundToDouble()
                  ? val.round().toString()
                  : val.toStringAsFixed(1);
              remainText = '$numStr$unit';
            }
          }
          remainText ??= rawToken
              .replaceAll('GB', 'G')
              .replaceAll('TB', 'T')
              .replaceAll('MB', 'M');
        }
      }
      if (resetText == null) {
        final m = _resetDaysExtractRegex.firstMatch(name) ??
            matchers.resetDaysExtractRegex?.firstMatch(name);
        if (m != null) {
          resetText = trArgs('Reset in {days}d', {'days': m.group(1)});
        }
      }
      if (expireText == null) {
        final m = _expireDateExtractRegex.firstMatch(name) ??
            matchers.expireDateExtractRegex?.firstMatch(name);
        if (m != null) {
          expireText = m.group(1)!;
        }
      }
    }

    final parts = <String>[
      ?remainText,
      ?(resetText ?? expireText),
    ];
    return parts.join(' · ');
  }

  /// Memoized non-destructive display decomposition for [node], invalidated on language switch.
  static CleanedNodeDisplay clean(ProxyNode node) {
    final lang = AppI18n.language;
    final cached = _displayMemo[node];
    if (cached != null && cached.$1 == lang) return cached.$2;

    final raw = node.name.trim();
    final flagCode = _extractUnicodeFlagCountryCode(raw);
    final noEmoji = raw.replaceAll(_emojiStripRegex, '').trim();

    // Split pipe-delimited segments: e.g. `Singapore 02 | BGP | Stream | 0.1x`
    final segments = noEmoji
        .split(RegExp(r'\s*\|\s*'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    var primary = segments.isNotEmpty ? segments.first : noEmoji;
    final extraRaw = segments.length > 1 ? segments.sublist(1) : <String>[];

    // Pull short bracket tags like `[0.1x]` or `[IEPL]` out of primary
    primary = primary.replaceAllMapped(
      RegExp(r'\s*[\[(]([^\])]{1,10})[\])]'),
      (m) {
        final inner = m.group(1)!.trim();
        // Keep `(Copy)` in title when user duplicated a node
        if (inner.toLowerCase() == 'copy' || inner == tr('Copy')) {
          return ' ($inner)';
        }
        extraRaw.insert(0, inner);
        return '';
      },
    ).trim();

    // Strip decorative outer bracket characters from longer names while preserving content
    primary = primary
        .replaceAll(RegExp(r'[\[\]]+'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();

    // Simplify verbose JustMySocks hostnames (`JMS-1373838@c65s4.domain:port` -> `JMS c65s4`)
    final jmsMatch = _jmsNodeRegex.firstMatch(primary);
    if (jmsMatch != null) {
      primary = 'JMS ${jmsMatch.group(1)!}';
    }

    if (primary.isEmpty) {
      primary = noEmoji.isNotEmpty ? noEmoji : raw;
    }

    final code = _detectCountryCode(raw, primary, flagCode);
    final rawRegion = _regionNames[code];
    final regionName = rawRegion != null ? tr(rawRegion) : tr('Other');

    // Normalize extra tags (BGP, IEPL, Stream, 0.1x...)
    final tags = <String>[];
    for (final rawTag in extraRaw) {
      final norm = _normalizeTag(rawTag);
      if (norm != null && !tags.contains(norm)) {
        tags.add(norm);
      }
    }

    // Build regionalShortTitle: strip leading country name ONLY if meaningful descriptor remains
    var shortTitle = primary;
    final prefixRx = _leadingRegionPrefixStrip[code];
    final localizedPrefixRx = AppI18n.nodeMatchers.leadingStripAliases[code];
    for (final rx in [prefixRx, localizedPrefixRx]) {
      if (rx == null) continue;
      final stripped = primary.replaceFirst(rx, '').trim();
      final nonDigitChars =
          stripped.replaceAll(RegExp(r'[\d\s\-_#.]'), '').length;
      if (stripped.isNotEmpty && stripped != primary && nonDigitChars >= 2) {
        shortTitle = stripped;
        break;
      }
    }

    final result = CleanedNodeDisplay(
      node: node,
      countryCode: code,
      regionName: regionName,
      fullCleanTitle: primary,
      regionalShortTitle: shortTitle,
      tags: tags,
    );
    _displayMemo[node] = (lang, result);
    return result;
  }

  /// Groups [nodes] into ordered [RegionalNodeBucket]s, placing the active node's
  /// region first (or preserving first-seen / lowest-latency order) and computing
  /// each region's fastest positive latency.
  static List<RegionalNodeBucket> groupByRegion(
    List<ProxyNode> nodes, {
    String? activeNodeId,
  }) {
    final map = <String, List<CleanedNodeDisplay>>{};
    final order = <String>[];

    for (final n in nodes) {
      final cleaned = clean(n);
      final key = cleaned.countryCode.isNotEmpty ? cleaned.countryCode : 'OTHER';
      if (!map.containsKey(key)) {
        map[key] = <CleanedNodeDisplay>[];
        order.add(key);
      }
      map[key]!.add(cleaned);
    }

    final buckets = <RegionalNodeBucket>[];
    final singleFallbackOnly = order.length == 1 && order.first == 'OTHER';
    for (final key in order) {
      final list = map[key]!;
      int? fastest;
      ProxyNode? fastestNode;
      for (final item in list) {
        final d = item.node.latencyMs ?? item.node.tcpPingMs;
        if (d != null && d > 0 && (fastest == null || d < fastest)) {
          fastest = d;
          fastestNode = item.node;
        }
      }
      final code = key == 'OTHER' ? '' : key;
      final rawRegion = _regionNames[code];
      final name = code.isEmpty
          ? (singleFallbackOnly ? tr('All Nodes') : tr('Other Nodes'))
          : (rawRegion != null ? tr(rawRegion) : code);
      buckets.add(
        RegionalNodeBucket(
          countryCode: code,
          regionName: name,
          items: list,
          fastestLatencyMs: fastest,
          fastestNode: fastestNode,
        ),
      );
    }

    // Put active node's region at the top when present so the user sees their active region immediately!
    if (activeNodeId != null) {
      final activeIdx = buckets.indexWhere(
        (b) => b.items.any((i) => i.node.id == activeNodeId),
      );
      if (activeIdx > 0) {
        final activeBucket = buckets.removeAt(activeIdx);
        buckets.insert(0, activeBucket);
      }
    }

    return buckets;
  }

  /// Infers a 2-letter ISO country code from an arbitrary node name or outbound tag.
  static String inferCountryCode(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) return '';
    return _detectCountryCode(
      trimmed,
      trimmed,
      _extractUnicodeFlagCountryCode(trimmed),
    );
  }

  /// Cleans an arbitrary raw outbound/proxy name (such as Full Clash Profile
  /// leaf proxies) by stripping Unicode emojis, pipe suffixes, and bracket tags.
  static String cleanRawLabel(String rawName) {
    final raw = rawName.trim();
    if (raw.isEmpty) return '';
    final noEmoji = raw.replaceAll(_emojiStripRegex, '').trim();
    final segments = noEmoji
        .split(RegExp(r'\s*\|\s*'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    var primary = segments.isNotEmpty ? segments.first : noEmoji;
    primary = primary
        .replaceAll(RegExp(r'\s*[\[(][^\])]{1,10}[\])]'), '')
        .replaceAll(RegExp(r'[\[\]]+'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    return primary.isNotEmpty ? primary : (noEmoji.isNotEmpty ? noEmoji : raw);
  }

  static String? _extractUnicodeFlagCountryCode(String text) {
    final runes = text.runes.toList();
    for (var i = 0; i + 1 < runes.length; i++) {
      final a = runes[i];
      final b = runes[i + 1];
      if (a >= 0x1F1E6 &&
          a <= 0x1F1FF &&
          b >= 0x1F1E6 &&
          b <= 0x1F1FF) {
        final c1 = String.fromCharCode(0x41 + (a - 0x1F1E6));
        final c2 = String.fromCharCode(0x41 + (b - 0x1F1E6));
        final pair = '$c1$c2';
        return pair == 'UK' ? 'GB' : pair;
      }
    }
    return null;
  }

  static String _detectCountryCode(
    String raw,
    String primary,
    String? flagCode,
  ) {
    if (flagCode != null && _regionNames.containsKey(flagCode)) {
      return flagCode;
    }
    for (final entry in AppI18n.nodeMatchers.regionAliases) {
      if (entry.$2.hasMatch(primary) || entry.$2.hasMatch(raw)) {
        return entry.$1;
      }
    }
    for (final entry in _regionMatchers) {
      if (entry.$2.hasMatch(primary) || entry.$2.hasMatch(raw)) {
        return entry.$1;
      }
    }
    if (flagCode != null && flagCode.length == 2) {
      return flagCode;
    }
    return '';
  }

  static String? _normalizeTag(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    final upper = t.toUpperCase();
    final tagAliases = AppI18n.nodeMatchers.tagAliases;
    if (upper.contains('BGP')) return 'BGP';
    if (upper.contains('IEPL')) return 'IEPL';
    if (upper.contains('IPLC')) return 'IPLC';
    if (upper.contains('AIA')) return 'AIA';
    if (upper.contains('CN2')) return 'CN2';
    if (upper.contains('STREAM') ||
        upper.contains('UNLOCK') ||
        upper.contains('NETFLIX') ||
        upper.contains('MEDIA') ||
        (tagAliases['Stream']?.hasMatch(t) ?? false)) {
      return tr('Stream');
    }
    if (upper.contains('RESIDENTIAL') ||
        upper.contains('ISP') ||
        upper.contains('HOME') ||
        (tagAliases['Residential']?.hasMatch(t) ?? false)) {
      return tr('Residential');
    }
    if (upper.contains('NATIVE') ||
        (tagAliases['Native']?.hasMatch(t) ?? false)) {
      return tr('Native');
    }
    if (upper.contains('GAME') ||
        upper.contains('GAMING') ||
        upper == 'UDP' ||
        (tagAliases['Gaming']?.hasMatch(t) ?? false)) {
      return tr('Gaming');
    }
    final rateMatch = RegExp(r'(\d+(?:\.\d+)?)\s*[xX]').firstMatch(t);
    if (rateMatch != null) {
      return '${rateMatch.group(1)}x';
    }
    // Skip raw carrier codes like CTCU / CMCC when redundant
    if (RegExp(r'^(?:CT|CU|CM|CMCC|CTCU|CMCU)$', caseSensitive: false)
        .hasMatch(t)) {
      return null;
    }
    if (t.length <= 6) return t;
    return null;
  }
}
