import '../../core/utils/formatters.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../models/subscription_group.dart';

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

  /// Concise bottom-line subtitle inside node tiles (e.g. `Hy2 · BGP · 流媒` or `VLESS`).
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

  /// Subtitle for Hero Connection Card (e.g. `Hysteria2 · 新加坡 · BGP`).
  String get heroSubtitle {
    final parts = <String>[
      node.protocol.displayName,
      if (regionName.isNotEmpty && regionName != '其他') regionName,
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
  static final Expando<CleanedNodeDisplay> _displayMemo =
      Expando<CleanedNodeDisplay>('cleanedNodeDisplayMemo');

  static final RegExp _infoNodeRegex = RegExp(
    r'(剩余流量|流量剩余|可用流量|套餐到期|到期时间|过期时间|有效期至|距离下次重置|下次重置|流量重置|重置剩余|最新网址|防失联|发布页|官方频道|售后群|请更新订阅|套餐已到期)',
    caseSensitive: false,
  );

  static final RegExp _trafficExtractRegex = RegExp(
    r'(?:剩余流量|流量剩余|可用流量)\s*[:：]?\s*([0-9]+(?:\.[0-9]+)?\s*[TGMK]i?B?)',
    caseSensitive: false,
  );

  static final RegExp _resetDaysExtractRegex = RegExp(
    r'(?:距离下次重置(?:剩余)?|下次重置(?:剩余)?|重置剩余)\s*[:：]?\s*(\d+)\s*天',
    caseSensitive: false,
  );

  static final RegExp _expireDateExtractRegex = RegExp(
    r'(?:套餐到期|到期时间|过期时间|有效期至?)\s*[:：]?\s*(\d{4}[-/.]\d{1,2}[-/.]\d{1,2})',
    caseSensitive: false,
  );

  static final RegExp _emojiStripRegex = RegExp(
    r'[\u{1F1E6}-\u{1F1FF}]{2}|[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}\u{200D}]',
    unicode: true,
  );

  static final RegExp _cjkGluedDigitsRegex = RegExp(
    r'([\u4e00-\u9fff])(\d{1,3})$',
  );

  static final RegExp _jmsNodeRegex = RegExp(
    r'^JMS-\d+@([a-z0-9\-]+)\.',
    caseSensitive: false,
  );

  static const Map<String, String> _regionNames = <String, String>{
    'HK': '香港',
    'TW': '台湾',
    'MO': '澳门',
    'SG': '新加坡',
    'JP': '日本',
    'KR': '韩国',
    'US': '美国',
    'GB': '英国',
    'DE': '德国',
    'FR': '法国',
    'NL': '荷兰',
    'RU': '俄罗斯',
    'CA': '加拿大',
    'AU': '澳大利亚',
    'IN': '印度',
    'TR': '土耳其',
    'BR': '巴西',
    'AR': '阿根廷',
    'MY': '马来西亚',
    'TH': '泰国',
    'VN': '越南',
    'PH': '菲律宾',
    'ID': '印尼',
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
    'LU': '卢森堡',
    'KP': '朝鲜',
    'AQ': '南极洲',
    'AT': '奥地利',
    'BE': '比利时',
    'UA': '乌克兰',
    'CZ': '捷克',
    'HU': '匈牙利',
    'RO': '罗马尼亚',
    'BG': '保加利亚',
    'GR': '希腊',
    'PT': '葡萄牙',
    'DK': '丹麦',
    'IS': '冰岛',
    'IL': '以色列',
    'SA': '沙特',
    'ZA': '南非',
    'EG': '埃及',
    'NG': '尼日利亚',
    'MX': '墨西哥',
    'CL': '智利',
    'CO': '哥伦比亚',
    'PE': '秘鲁',
    'NZ': '新西兰',
    'KH': '柬埔寨',
    'PK': '巴基斯坦',
    'KZ': '哈萨克斯坦',
    'EE': '爱沙尼亚',
    'LV': '拉脱维亚',
    'LT': '立陶宛',
  };

  static final List<(String, RegExp)> _regionMatchers = <(String, RegExp)>[
    ('SG', RegExp(r'新加坡|狮城|\bSGP?\b|Singapore', caseSensitive: false)),
    ('JP', RegExp(r'日本|东京|大阪|名古屋|\bJPN?\b|Japan|Tokyo|Osaka', caseSensitive: false)),
    ('HK', RegExp(r'香港|\bHKG?\b|Hong\s*Kong', caseSensitive: false)),
    ('TW', RegExp(r'台湾|台北|新北|彰化|\bTWN?\b|Taiwan|Taipei', caseSensitive: false)),
    ('MO', RegExp(r'澳门|\bMAC\b|Macao|Macau', caseSensitive: false)),
    ('KR', RegExp(r'韩国|首尔|春川|\bKOR\b|\bKR\b|Korea|Seoul', caseSensitive: false)),
    ('US', RegExp(r'美国|洛杉矶|圣何塞|硅谷|西雅图|纽约|芝加哥|达拉斯|\bUSA?\b|America|Los\s*Angeles|Seattle', caseSensitive: false)),
    ('GB', RegExp(r'英国|伦敦|曼彻斯特|\bGBR?\b|\bUK\b|London|Britain', caseSensitive: false)),
    ('DE', RegExp(r'德国|法兰克福|柏林|\bDEU?\b|Germany|Frankfurt', caseSensitive: false)),
    ('FR', RegExp(r'法国|巴黎|马赛|\bFRA?\b|France|Paris', caseSensitive: false)),
    ('NL', RegExp(r'荷兰|阿姆斯特丹|\bNLD?\b|Netherlands|Amsterdam', caseSensitive: false)),
    ('RU', RegExp(r'俄罗斯|莫斯科|伯力|新西伯利亚|\bRUS?\b|Russia|Moscow', caseSensitive: false)),
    ('CA', RegExp(r'加拿大|多伦多|温哥华|蒙特利尔|\bCAN\b|Canada|Toronto|Vancouver', caseSensitive: false)),
    ('AU', RegExp(r'澳大利亚|澳洲|悉尼|墨尔本|\bAUS?\b|Australia|Sydney', caseSensitive: false)),
    ('IN', RegExp(r'印度|孟买|新德里|\bIND\b|India|Mumbai', caseSensitive: false)),
    ('TR', RegExp(r'土耳其|伊斯坦布尔|\bTUR?\b|Turkey|Istanbul', caseSensitive: false)),
    ('MY', RegExp(r'马来西亚|大马|吉隆坡|\bMYS?\b|Malaysia', caseSensitive: false)),
    ('TH', RegExp(r'泰国|曼谷|\bTHA?\b|Thailand|Bangkok', caseSensitive: false)),
    ('VN', RegExp(r'越南|胡志明|河内|\bVNM?\b|Vietnam', caseSensitive: false)),
    ('PH', RegExp(r'菲律宾|马尼拉|\bPHL?\b|Philippines|Manila', caseSensitive: false)),
    ('ID', RegExp(r'印尼|印度尼西亚|雅加达|\bIDN\b|Indonesia|Jakarta', caseSensitive: false)),
    ('BR', RegExp(r'巴西|圣保罗|\bBRA?\b|Brazil', caseSensitive: false)),
    ('AR', RegExp(r'阿根廷|布宜诺斯|\bARG\b|Argentina', caseSensitive: false)),
    ('CH', RegExp(r'瑞士|苏黎世|\bCHE\b|Switzerland|Zurich', caseSensitive: false)),
    ('SE', RegExp(r'瑞典|斯德哥尔摩|\bSWE\b|Sweden', caseSensitive: false)),
    ('FI', RegExp(r'芬兰|赫尔辛基|\bFIN\b|Finland', caseSensitive: false)),
    ('NO', RegExp(r'挪威|奥斯陆|\bNOR\b|Norway', caseSensitive: false)),
    ('IE', RegExp(r'爱尔兰|都柏林|\bIRL\b|Ireland|Dublin', caseSensitive: false)),
    ('IT', RegExp(r'意大利|米兰|罗马|\bITA\b|Italy|Milan', caseSensitive: false)),
    ('ES', RegExp(r'西班牙|马德里|\bESP\b|Spain|Madrid', caseSensitive: false)),
    ('PL', RegExp(r'波兰|华沙|\bPOL\b|Poland|Warsaw', caseSensitive: false)),
    ('AE', RegExp(r'阿联酋|迪拜|\bARE\b|\bUAE\b|Dubai', caseSensitive: false)),
    ('LU', RegExp(r'卢森堡|\bLUX\b|Luxembourg', caseSensitive: false)),
    ('KP', RegExp(r'朝鲜|\bPRK\b|North\s*Korea', caseSensitive: false)),
    ('AQ', RegExp(r'南极|Antarctica', caseSensitive: false)),
    ('AT', RegExp(r'奥地利|维也纳|\bAUT\b|Austria|Vienna', caseSensitive: false)),
    ('BE', RegExp(r'比利时|布鲁塞尔|\bBEL\b|Belgium', caseSensitive: false)),
    ('UA', RegExp(r'乌克兰|基辅|\bUKR\b|Ukraine', caseSensitive: false)),
    ('CZ', RegExp(r'捷克|布拉格|\bCZE\b|Czech', caseSensitive: false)),
    ('HU', RegExp(r'匈牙利|布达佩斯|\bHUN\b|Hungary', caseSensitive: false)),
    ('RO', RegExp(r'罗马尼亚|\bROU\b|Romania', caseSensitive: false)),
    ('DK', RegExp(r'丹麦|哥本哈根|\bDNK\b|Denmark', caseSensitive: false)),
    ('IS', RegExp(r'冰岛|\bISL\b|Iceland', caseSensitive: false)),
    ('IL', RegExp(r'以色列|\bISR\b|Israel', caseSensitive: false)),
    ('NZ', RegExp(r'新西兰|\bNZL\b|New\s*Zealand', caseSensitive: false)),
    ('MX', RegExp(r'墨西哥|\bMEX\b|Mexico', caseSensitive: false)),
    ('CN', RegExp(r'中国大陆|深圳|上海|北京|广州', caseSensitive: false)),
  ];

  static final Map<String, RegExp> _leadingRegionPrefixStrip = <String, RegExp>{
    'SG': RegExp(r'^(?:新加坡|狮城|Singapore|SG)[\s\-_·]*', caseSensitive: false),
    'JP': RegExp(r'^(?:日本|Japan|JP)[\s\-_·]*', caseSensitive: false),
    'HK': RegExp(r'^(?:香港|Hong\s*Kong|HK)[\s\-_·]*', caseSensitive: false),
    'TW': RegExp(r'^(?:台湾|Taiwan|TW)[\s\-_·]*', caseSensitive: false),
    'MO': RegExp(r'^(?:澳门|Macau|MO)[\s\-_·]*', caseSensitive: false),
    'KR': RegExp(r'^(?:韩国|Korea|KR)[\s\-_·]*', caseSensitive: false),
    'US': RegExp(r'^(?:美国|USA?|America)[\s\-_·]*', caseSensitive: false),
    'GB': RegExp(r'^(?:英国|UK|GB|Britain)[\s\-_·]*', caseSensitive: false),
    'DE': RegExp(r'^(?:德国|Germany|DE)[\s\-_·]*', caseSensitive: false),
    'FR': RegExp(r'^(?:法国|France|FR)[\s\-_·]*', caseSensitive: false),
    'NL': RegExp(r'^(?:荷兰|Netherlands|NL)[\s\-_·]*', caseSensitive: false),
    'RU': RegExp(r'^(?:俄罗斯|Russia|RU)[\s\-_·]*', caseSensitive: false),
    'CA': RegExp(r'^(?:加拿大|Canada|CA)[\s\-_·]*', caseSensitive: false),
    'AU': RegExp(r'^(?:澳大利亚|澳洲|Australia|AU)[\s\-_·]*', caseSensitive: false),
  };

  /// Returns true when [node] is an airport account/traffic/expiry pseudo-node
  /// rather than a real proxy server.
  static bool isInfoNoticeNode(ProxyNode node) {
    if (node.isChained) return false;
    final raw = node.name.trim();
    if (raw.isEmpty) return false;
    return _infoNodeRegex.hasMatch(raw);
  }

  /// Extracts a concise package summary (e.g. `352.9G · 3天重置`) from either
  /// HTTP `SubscriptionTrafficInfo` headers OR airport pseudo-nodes in [allGroupNodes].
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
        expireText = '$days天到期';
      } else {
        expireText =
            '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
      }
    }

    for (final n in allGroupNodes) {
      final name = n.originalName;
      if (remainText == null) {
        final m = _trafficExtractRegex.firstMatch(name);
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
        final m = _resetDaysExtractRegex.firstMatch(name);
        if (m != null) {
          resetText = '${m.group(1)}天重置';
        }
      }
      if (expireText == null) {
        final m = _expireDateExtractRegex.firstMatch(name);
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

  /// Memoized non-destructive display decomposition for [node].
  static CleanedNodeDisplay clean(ProxyNode node) {
    final cached = _displayMemo[node];
    if (cached != null) return cached;

    final raw = node.name.trim();
    final flagCode = _extractUnicodeFlagCountryCode(raw);
    final noEmoji = raw.replaceAll(_emojiStripRegex, '').trim();

    // Split pipe-delimited segments: e.g. `新加坡专线02|BGP|流媒体|0.1x`
    final segments = noEmoji
        .split(RegExp(r'\s*[|｜丨]\s*'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    var primary = segments.isNotEmpty ? segments.first : noEmoji;
    final extraRaw = segments.length > 1 ? segments.sublist(1) : <String>[];

    // Also pull short bracket tags like `[0.1x]` or `[IEPL]` out of primary
    primary = primary.replaceAllMapped(
      RegExp(r'\s*[\[【(（]([^\]】)）]{1,8})[\]】)）]'),
      (m) {
        final inner = m.group(1)!.trim();
        // Keep `(副本)` in title when user duplicated a node
        if (inner == '副本') return ' ($inner)';
        extraRaw.insert(0, inner);
        return '';
      },
    ).trim();

    // Strip decorative outer bracket characters from longer names while preserving content
    // e.g. `【ipv6-香港A-移动联通专用01】` -> `ipv6-香港A-移动联通专用01`
    primary = primary
        .replaceAll(RegExp(r'[【】\[\]]+'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();

    // Simplify verbose JustMySocks hostnames (`JMS-1373838@c65s4.domain:port` -> `JMS c65s4`)
    final jmsMatch = _jmsNodeRegex.firstMatch(primary);
    if (jmsMatch != null) {
      primary = 'JMS ${jmsMatch.group(1)!}';
    }

    // Add breathing space between CJK word and trailing number (`新加坡专线02` -> `新加坡专线 02`)
    primary = primary.replaceFirstMapped(
      _cjkGluedDigitsRegex,
      (m) => '${m.group(1)} ${m.group(2)}',
    );
    if (primary.isEmpty) {
      primary = noEmoji.isNotEmpty ? noEmoji : raw;
    }

    final code = _detectCountryCode(raw, primary, flagCode);
    final regionName = _regionNames[code] ?? '其他';

    // Normalize extra tags (BGP, IEPL, 流媒, 0.1x...)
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
    if (prefixRx != null) {
      final stripped = primary.replaceFirst(prefixRx, '').trim();
      final nonDigitChars =
          stripped.replaceAll(RegExp(r'[\d\s\-_#.]'), '').length;
      if (stripped.isNotEmpty && nonDigitChars >= 2) {
        shortTitle = stripped;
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
    _displayMemo[node] = result;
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
      final name = code.isEmpty
          ? (singleFallbackOnly ? '全部节点' : '其他节点')
          : (_regionNames[code] ?? code);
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
    if (upper.contains('BGP')) return 'BGP';
    if (upper.contains('IEPL')) return 'IEPL';
    if (upper.contains('IPLC')) return 'IPLC';
    if (upper.contains('AIA')) return 'AIA';
    if (upper.contains('CN2')) return 'CN2';
    if (t.contains('流媒体') || t.contains('解锁')) return '流媒';
    if (t.contains('家宽') || t.contains('住宅')) return '家宽';
    if (t.contains('原生')) return '原生';
    if (t.contains('游戏') || upper == 'UDP') return '游戏';
    final rateMatch =
        RegExp(r'(\d+(?:\.\d+)?)\s*[xX倍]').firstMatch(t);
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
