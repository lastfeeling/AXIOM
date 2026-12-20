import '../core/l10n/app_i18n.dart';

enum RoutingPreset {
  bypassLanAndCn,
  gfwOnly,
  globalProxy,
  directAll;

  String get displayName => switch (this) {
        RoutingPreset.bypassLanAndCn => tr('Rule Routing (Bypass LAN & Local)'),
        RoutingPreset.gfwOnly => tr('Proxy Selected Global Domains Only'),
        RoutingPreset.globalProxy => tr('Global Proxy'),
        RoutingPreset.directAll => tr('Global Direct'),
      };

  String get shortName => switch (this) {
        RoutingPreset.bypassLanAndCn => tr('Rule'),
        RoutingPreset.gfwOnly => tr('Selective'),
        RoutingPreset.globalProxy => tr('Global'),
        RoutingPreset.directAll => tr('Direct'),
      };

  static RoutingPreset fromString(String? value) {
    return RoutingPreset.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RoutingPreset.bypassLanAndCn,
    );
  }
}

enum DnsMode {
  realIpSplit,
  fakeIp;

  String get displayName => switch (this) {
        DnsMode.realIpSplit => tr('Real-IP Split DNS (Default)'),
        DnsMode.fakeIp => tr('FakeIP Low-Latency Mode'),
      };

  static DnsMode fromString(String? value) {
    return value == 'fakeIp' ? DnsMode.fakeIp : DnsMode.realIpSplit;
  }
}

enum RuleMatchType {
  domainSuffix,
  domainKeyword,
  domainFull,
  domainRegex,
  ipCidr,
  port,
  packageName,
  processName,
  geoSite,
  geoIp;

  String get displayName => switch (this) {
        RuleMatchType.domainSuffix => tr('Domain Suffix'),
        RuleMatchType.domainKeyword => tr('Domain Keyword'),
        RuleMatchType.domainFull => tr('Exact Domain'),
        RuleMatchType.domainRegex => tr('Domain Regex'),
        RuleMatchType.ipCidr => 'IP / CIDR',
        RuleMatchType.port => tr('Destination Port'),
        RuleMatchType.packageName => tr('Package Name'),
        RuleMatchType.processName => tr('Process Name'),
        RuleMatchType.geoSite => 'GeoSite',
        RuleMatchType.geoIp => 'GeoIP',
      };

  static RuleMatchType fromString(String? value) {
    return RuleMatchType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RuleMatchType.domainSuffix,
    );
  }
}

enum RuleActionType {
  proxy,
  direct,
  reject,
  specificNode;

  String get displayName => switch (this) {
        RuleActionType.proxy => tr('Proxy'),
        RuleActionType.direct => tr('Direct'),
        RuleActionType.reject => tr('Block'),
        RuleActionType.specificNode => tr('Target Node'),
      };

  static RuleActionType fromString(String? value) {
    return RuleActionType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RuleActionType.proxy,
    );
  }
}

/// Visual & logical grouping for the 32 granular built-in routing categories.
enum RuleCategoryGroup {
  securityAndNetwork,
  ai,
  socialAndMessaging,
  streamingAndAcg,
  devAndScholar,
  appleAndMicrosoft,
  gaming,
  financeAndDomestic;

  String get title => switch (this) {
        RuleCategoryGroup.securityAndNetwork => tr('Security & Protection'),
        RuleCategoryGroup.ai => tr('AI & Foundation Models'),
        RuleCategoryGroup.socialAndMessaging => tr('Social & Messaging'),
        RuleCategoryGroup.streamingAndAcg => tr('Streaming & Media'),
        RuleCategoryGroup.devAndScholar => tr('Developer & Research'),
        RuleCategoryGroup.appleAndMicrosoft => tr('Apple & Microsoft'),
        RuleCategoryGroup.gaming => tr('Gaming Platforms'),
        RuleCategoryGroup.financeAndDomestic => tr('Finance & Regional'),
      };

  List<BuiltInRuleCategory> get categories => BuiltInRuleCategory.values
      .where((c) => c.group == this)
      .toList(growable: false);
}

/// Comprehensive 32-category built-in routing rules backed by 82 verified
/// MetaCubeX/meta-rules-dat (sing-box binary `.srs`) rule-sets.
///
/// NOTE ON ORDERING: Enum order defines exact sing-box evaluation precedence!
/// Specific `@cn` / CDN download rules MUST appear BEFORE their broader global
/// parent rules (e.g. `googleCn` before `google`, `appleCn` before `appleGlobal`,
/// `microsoftCn` before `microsoftGlobal`, `gameDownloads` before `steamAndGames`).
enum BuiltInRuleCategory {
  // 1. Security & Base Network Protection
  adBlock,
  privateLan,
  btPtDirect,

  // 2. AI Models (Granular per provider so each can bind a dedicated clean IP node!)
  openai,
  anthropic,
  gemini,
  xaiPerplexityCursor,
  aiServices,

  // 3. Messaging & Global Social Media
  telegram,
  discord,
  twitterSocial,
  metaSocial,
  lineAndOtherSocial,

  // 4. International Streaming & ACG (Per-service unlock binding!)
  youtube,
  netflix,
  disneyAndHbo,
  spotifyAndTwitch,
  tiktok,
  acgAndBahamut,

  // 5. Developer, Cloud & Academic
  githubDev,
  googleCn,
  google,
  cloudflareAndScholar,

  // 6. Apple & Microsoft (Domestic CDN vs Global split!)
  appleCn,
  appleGlobal,
  microsoftCn,
  microsoftGlobal,

  // 7. Gaming Platforms (Download CDN direct vs Store/Community proxy!)
  gameDownloads,
  steamAndGames,

  // 8. Cross-Border Finance, E-Commerce, Speedtest & Domestic Media
  financeAndCrypto,
  amazonAndSpeedtest,
  domesticMedia;

  RuleCategoryGroup get group => switch (this) {
        BuiltInRuleCategory.adBlock ||
        BuiltInRuleCategory.privateLan ||
        BuiltInRuleCategory.btPtDirect =>
          RuleCategoryGroup.securityAndNetwork,
        BuiltInRuleCategory.openai ||
        BuiltInRuleCategory.anthropic ||
        BuiltInRuleCategory.gemini ||
        BuiltInRuleCategory.xaiPerplexityCursor ||
        BuiltInRuleCategory.aiServices =>
          RuleCategoryGroup.ai,
        BuiltInRuleCategory.telegram ||
        BuiltInRuleCategory.discord ||
        BuiltInRuleCategory.twitterSocial ||
        BuiltInRuleCategory.metaSocial ||
        BuiltInRuleCategory.lineAndOtherSocial =>
          RuleCategoryGroup.socialAndMessaging,
        BuiltInRuleCategory.youtube ||
        BuiltInRuleCategory.netflix ||
        BuiltInRuleCategory.disneyAndHbo ||
        BuiltInRuleCategory.spotifyAndTwitch ||
        BuiltInRuleCategory.tiktok ||
        BuiltInRuleCategory.acgAndBahamut =>
          RuleCategoryGroup.streamingAndAcg,
        BuiltInRuleCategory.githubDev ||
        BuiltInRuleCategory.googleCn ||
        BuiltInRuleCategory.google ||
        BuiltInRuleCategory.cloudflareAndScholar =>
          RuleCategoryGroup.devAndScholar,
        BuiltInRuleCategory.appleCn ||
        BuiltInRuleCategory.appleGlobal ||
        BuiltInRuleCategory.microsoftCn ||
        BuiltInRuleCategory.microsoftGlobal =>
          RuleCategoryGroup.appleAndMicrosoft,
        BuiltInRuleCategory.gameDownloads ||
        BuiltInRuleCategory.steamAndGames =>
          RuleCategoryGroup.gaming,
        BuiltInRuleCategory.financeAndCrypto ||
        BuiltInRuleCategory.amazonAndSpeedtest ||
        BuiltInRuleCategory.domesticMedia =>
          RuleCategoryGroup.financeAndDomestic,
      };

  String get title => switch (this) {
        BuiltInRuleCategory.adBlock => tr('Ad & Tracker Block'),
        BuiltInRuleCategory.privateLan => tr('Private LAN'),
        BuiltInRuleCategory.btPtDirect => tr('BitTorrent Direct'),
        BuiltInRuleCategory.openai => 'OpenAI',
        BuiltInRuleCategory.anthropic => 'Claude',
        BuiltInRuleCategory.gemini => 'Gemini',
        BuiltInRuleCategory.xaiPerplexityCursor => 'Grok / Cursor',
        BuiltInRuleCategory.aiServices => tr('AI Services'),
        BuiltInRuleCategory.telegram => 'Telegram',
        BuiltInRuleCategory.discord => 'Discord',
        BuiltInRuleCategory.twitterSocial => 'X / Reddit',
        BuiltInRuleCategory.metaSocial => 'Meta / WhatsApp',
        BuiltInRuleCategory.lineAndOtherSocial => tr('LINE / Social'),
        BuiltInRuleCategory.youtube => 'YouTube',
        BuiltInRuleCategory.netflix => 'Netflix',
        BuiltInRuleCategory.disneyAndHbo => 'Disney+ / HBO',
        BuiltInRuleCategory.spotifyAndTwitch => 'Spotify / Twitch',
        BuiltInRuleCategory.tiktok => 'TikTok',
        BuiltInRuleCategory.acgAndBahamut => tr('Pixiv / Anime'),
        BuiltInRuleCategory.githubDev => tr('GitHub / Dev'),
        BuiltInRuleCategory.googleCn => tr('Google Regional CDN'),
        BuiltInRuleCategory.google => 'Google',
        BuiltInRuleCategory.cloudflareAndScholar => tr('Cloudflare / Scholar'),
        BuiltInRuleCategory.appleCn => tr('Apple Regional CDN'),
        BuiltInRuleCategory.appleGlobal => 'Apple',
        BuiltInRuleCategory.microsoftCn => tr('Microsoft Regional CDN'),
        BuiltInRuleCategory.microsoftGlobal => 'Microsoft',
        BuiltInRuleCategory.gameDownloads => tr('Game Download CDN'),
        BuiltInRuleCategory.steamAndGames => tr('Steam / Gaming'),
        BuiltInRuleCategory.financeAndCrypto => tr('PayPal / Finance'),
        BuiltInRuleCategory.amazonAndSpeedtest => tr('Amazon / Speedtest'),
        BuiltInRuleCategory.domesticMedia => tr('Regional Direct Services'),
      };

  String get subtitle => switch (this) {
        BuiltInRuleCategory.adBlock =>
          tr('Blocks web/app advertising, telemetry trackers, and malicious domains'),
        BuiltInRuleCategory.privateLan =>
          tr('Local hostnames, router gateways, mDNS, and RFC1918 private ranges'),
        BuiltInRuleCategory.btPtDirect =>
          tr('Routes BitTorrent and public/private tracker traffic directly'),
        BuiltInRuleCategory.openai =>
          tr('chatgpt.com / openai.com / API endpoints (supports dedicated exit node)'),
        BuiltInRuleCategory.anthropic =>
          tr('claude.ai / anthropic.com API and web endpoints'),
        BuiltInRuleCategory.gemini =>
          tr('gemini.google.com / Google AI Studio / Vertex AI'),
        BuiltInRuleCategory.xaiPerplexityCursor =>
          tr('x.ai / Grok / Perplexity / Cursor AI IDE'),
        BuiltInRuleCategory.aiServices =>
          tr('Apple Intelligence / Poe / Midjourney / HuggingFace'),
        BuiltInRuleCategory.telegram =>
          tr('Telegram domains, official IPv4/IPv6 CIDRs, and client packages'),
        BuiltInRuleCategory.discord =>
          tr('Discord messaging, media CDN, and voice gateways'),
        BuiltInRuleCategory.twitterSocial =>
          tr('X (Twitter) domains, IP ranges, and Reddit'),
        BuiltInRuleCategory.metaSocial =>
          tr('Instagram, Facebook, Messenger, and WhatsApp endpoints'),
        BuiltInRuleCategory.lineAndOtherSocial =>
          tr('LINE, Threads, Tumblr, Pinterest, and global social platforms'),
        BuiltInRuleCategory.youtube =>
          tr('YouTube video streams, Shorts, and YouTube Music'),
        BuiltInRuleCategory.netflix =>
          tr('Netflix domains and official ASN ranges'),
        BuiltInRuleCategory.disneyAndHbo =>
          tr('Disney+, Max (HBO), and Amazon Prime Video'),
        BuiltInRuleCategory.spotifyAndTwitch =>
          tr('Spotify audio streaming and Twitch live video'),
        BuiltInRuleCategory.tiktok =>
          tr('TikTok global routing with optional dedicated exit binding'),
        BuiltInRuleCategory.acgAndBahamut =>
          tr('Pixiv, Bahamut, and Niconico media endpoints'),
        BuiltInRuleCategory.githubDev =>
          tr('GitHub, GitLab, Docker Hub, JetBrains, and developer registries'),
        BuiltInRuleCategory.googleCn =>
          tr('Regional Google Fonts, Chrome update, and local CDN endpoints'),
        BuiltInRuleCategory.google =>
          tr('Google Search, Gmail, Drive, Play Store, and official IP blocks'),
        BuiltInRuleCategory.cloudflareAndScholar =>
          tr('Cloudflare edge and Google Scholar, IEEE, and arXiv repositories'),
        BuiltInRuleCategory.appleCn =>
          tr('Regional App Store, OS software updates, and local iCloud CDN'),
        BuiltInRuleCategory.appleGlobal =>
          tr('Global Apple Store, iCloud services, and Apple TV+'),
        BuiltInRuleCategory.microsoftCn =>
          tr('Windows Update and regional Office CDN endpoints'),
        BuiltInRuleCategory.microsoftGlobal =>
          tr('Bing, Copilot, OneDrive, and global Microsoft cloud services'),
        BuiltInRuleCategory.gameDownloads =>
          tr('High-volume Steam, Epic, Battle.net, and Ubisoft download CDNs'),
        BuiltInRuleCategory.steamAndGames =>
          tr('Steam Store/Community, Epic, PSN, Nintendo, Xbox, EA, and Riot'),
        BuiltInRuleCategory.financeAndCrypto =>
          tr('PayPal, Stripe, Wise, Binance, OKX, and financial endpoints'),
        BuiltInRuleCategory.amazonAndSpeedtest =>
          tr('Amazon global e-commerce and Ookla Speedtest servers'),
        BuiltInRuleCategory.domesticMedia =>
          tr('Regional video, cloud platforms, and academic direct routes'),
      };

  /// Binary `.srs` rule-set tags (matching [RulesetManager] keys) bound to this category.
  List<String> get ruleSetTags => switch (this) {
        BuiltInRuleCategory.adBlock => const ['geosite-category-ads-all'],
        BuiltInRuleCategory.privateLan => const [
            'geosite-private',
            'geoip-private',
          ],
        BuiltInRuleCategory.btPtDirect => const [
            'geosite-category-pt',
            'geosite-category-public-tracker',
          ],
        BuiltInRuleCategory.openai => const ['geosite-openai'],
        BuiltInRuleCategory.anthropic => const ['geosite-anthropic'],
        BuiltInRuleCategory.gemini => const ['geosite-google-gemini'],
        BuiltInRuleCategory.xaiPerplexityCursor => const [
            'geosite-xai',
            'geosite-perplexity',
            'geosite-cursor',
          ],
        BuiltInRuleCategory.aiServices => const [
            'geosite-category-ai-!cn',
            'geosite-apple-intelligence',
          ],
        BuiltInRuleCategory.telegram => const [
            'geosite-telegram',
            'geoip-telegram',
          ],
        BuiltInRuleCategory.discord => const ['geosite-discord'],
        BuiltInRuleCategory.twitterSocial => const [
            'geosite-twitter',
            'geoip-twitter',
            'geosite-reddit',
          ],
        BuiltInRuleCategory.metaSocial => const [
            'geosite-instagram',
            'geosite-facebook',
            'geoip-facebook',
            'geosite-whatsapp',
          ],
        BuiltInRuleCategory.lineAndOtherSocial => const [
            'geosite-line',
            'geosite-category-social-media-!cn',
          ],
        BuiltInRuleCategory.youtube => const ['geosite-youtube'],
        BuiltInRuleCategory.netflix => const [
            'geosite-netflix',
            'geoip-netflix',
          ],
        BuiltInRuleCategory.disneyAndHbo => const [
            'geosite-disney',
            'geosite-hbo',
            'geosite-primevideo',
          ],
        BuiltInRuleCategory.spotifyAndTwitch => const [
            'geosite-spotify',
            'geosite-twitch',
          ],
        BuiltInRuleCategory.tiktok => const ['geosite-tiktok'],
        BuiltInRuleCategory.acgAndBahamut => const [
            'geosite-bahamut',
            'geosite-pixiv',
            'geosite-niconico',
          ],
        BuiltInRuleCategory.githubDev => const [
            'geosite-github',
            'geosite-gitlab',
            'geosite-docker',
            'geosite-jetbrains',
            'geosite-category-dev',
          ],
        BuiltInRuleCategory.googleCn => const ['geosite-google@cn'],
        BuiltInRuleCategory.google => const [
            'geosite-google',
            'geoip-google',
          ],
        BuiltInRuleCategory.cloudflareAndScholar => const [
            'geosite-cloudflare',
            'geoip-cloudflare',
            'geosite-category-scholar-!cn',
          ],
        BuiltInRuleCategory.appleCn => const [
            'geosite-apple-cn',
            'geosite-apple@cn',
          ],
        BuiltInRuleCategory.appleGlobal => const [
            'geosite-apple',
            'geosite-icloud',
          ],
        BuiltInRuleCategory.microsoftCn => const ['geosite-microsoft@cn'],
        BuiltInRuleCategory.microsoftGlobal => const [
            'geosite-bing',
            'geosite-onedrive',
            'geosite-microsoft',
          ],
        BuiltInRuleCategory.gameDownloads => const [
            'geosite-steam@cn',
            'geosite-category-game-platforms-download',
            'geosite-category-games@cn',
          ],
        BuiltInRuleCategory.steamAndGames => const [
            'geosite-steam',
            'geosite-epicgames',
            'geosite-playstation',
            'geosite-nintendo',
            'geosite-xbox',
            'geosite-ea',
            'geosite-ubisoft',
            'geosite-blizzard',
            'geosite-riot',
            'geosite-category-games-!cn',
          ],
        BuiltInRuleCategory.financeAndCrypto => const [
            'geosite-paypal',
            'geosite-stripe',
            'geosite-wise',
            'geosite-category-cryptocurrency',
            'geosite-binance',
            'geosite-okx',
          ],
        BuiltInRuleCategory.amazonAndSpeedtest => const [
            'geosite-amazon',
            'geosite-speedtest',
          ],
        BuiltInRuleCategory.domesticMedia => const [
            'geosite-bilibili',
            'geosite-douyin',
            'geosite-tencent',
            'geosite-alibaba',
            'geosite-netease',
            'geosite-bytedance',
            'geosite-iqiyi',
            'geosite-youku',
            'geosite-category-scholar-cn',
          ],
      };

  /// Subset of tags valid for DNS rule matching (domain-based geosite sets only; excludes geoip).
  List<String> get dnsRuleSetTags =>
      ruleSetTags.where((t) => t.startsWith('geosite-')).toList();

  RuleActionType get defaultAction => switch (this) {
        BuiltInRuleCategory.adBlock => RuleActionType.reject,
        BuiltInRuleCategory.privateLan ||
        BuiltInRuleCategory.btPtDirect ||
        BuiltInRuleCategory.googleCn ||
        BuiltInRuleCategory.appleCn ||
        BuiltInRuleCategory.appleGlobal ||
        BuiltInRuleCategory.microsoftCn ||
        BuiltInRuleCategory.gameDownloads ||
        BuiltInRuleCategory.domesticMedia =>
          RuleActionType.direct,
        _ => RuleActionType.proxy,
      };

  /// Parses current and legacy category names cleanly so older saved configs migrate without loss.
  static BuiltInRuleCategory? tryFromString(String? value) {
    if (value == null) return null;
    for (final c in BuiltInRuleCategory.values) {
      if (c.name == value) return c;
    }
    return switch (value) {
      'messaging' => BuiltInRuleCategory.telegram,
      'streaming' => BuiltInRuleCategory.youtube,
      'developer' => BuiltInRuleCategory.githubDev,
      'appleMicrosoft' => BuiltInRuleCategory.appleCn,
      'gaming' => BuiltInRuleCategory.steamAndGames,
      'bilibiliCn' => BuiltInRuleCategory.domesticMedia,
      _ => null,
    };
  }
}

class BuiltInRulePolicy {
  const BuiltInRulePolicy({
    required this.category,
    required this.action,
    this.enabled = true,
    this.targetNodeId,
  });

  final BuiltInRuleCategory category;
  final bool enabled;
  final RuleActionType action;
  final String? targetNodeId;

  static List<BuiltInRulePolicy> defaults() => [
        for (final cat in BuiltInRuleCategory.values)
          BuiltInRulePolicy(
            category: cat,
            action: cat.defaultAction,
            enabled: true,
          ),
      ];

  BuiltInRulePolicy copyWith({
    bool? enabled,
    RuleActionType? action,
    String? targetNodeId,
    bool clearTargetNode = false,
  }) {
    return BuiltInRulePolicy(
      category: category,
      enabled: enabled ?? this.enabled,
      action: action ?? this.action,
      targetNodeId:
          clearTargetNode ? null : (targetNodeId ?? this.targetNodeId),
    );
  }

  Map<String, dynamic> toJson() => {
        'category': category.name,
        'enabled': enabled,
        'action': action.name,
        'targetNodeId': targetNodeId,
      };

  static BuiltInRulePolicy? fromJson(Map<String, dynamic> json) {
    final cat = BuiltInRuleCategory.tryFromString(json['category']?.toString());
    if (cat == null) return null;
    return BuiltInRulePolicy(
      category: cat,
      enabled: json['enabled'] != false,
      action: RuleActionType.fromString(json['action']?.toString()),
      targetNodeId: json['targetNodeId']?.toString(),
    );
  }
}

/// User-defined external sing-box `.srs` (binary) or `.json` (source) remote rule-set.
class CustomRemoteRuleSet {
  const CustomRemoteRuleSet({
    required this.id,
    required this.tag,
    required this.url,
    required this.action,
    this.format = 'binary',
    this.enabled = true,
    this.downloadViaProxy = true,
    this.targetNodeId,
  });

  final String id;
  final String tag;
  final String url;
  final RuleActionType action;
  final String format; // 'binary' (.srs) or 'source' (.json)
  final bool enabled;
  final bool downloadViaProxy;
  final String? targetNodeId;

  CustomRemoteRuleSet copyWith({
    String? id,
    String? tag,
    String? url,
    RuleActionType? action,
    String? format,
    bool? enabled,
    bool? downloadViaProxy,
    String? targetNodeId,
    bool clearTargetNode = false,
  }) {
    return CustomRemoteRuleSet(
      id: id ?? this.id,
      tag: tag ?? this.tag,
      url: url ?? this.url,
      action: action ?? this.action,
      format: format ?? this.format,
      enabled: enabled ?? this.enabled,
      downloadViaProxy: downloadViaProxy ?? this.downloadViaProxy,
      targetNodeId:
          clearTargetNode ? null : (targetNodeId ?? this.targetNodeId),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tag': tag,
        'url': url,
        'action': action.name,
        'format': format,
        'enabled': enabled,
        'downloadViaProxy': downloadViaProxy,
        'targetNodeId': targetNodeId,
      };

  factory CustomRemoteRuleSet.fromJson(Map<String, dynamic> json) {
    return CustomRemoteRuleSet(
      id: json['id']?.toString() ?? '',
      tag: json['tag']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      action: RuleActionType.fromString(json['action']?.toString()),
      format: json['format']?.toString() == 'source' ? 'source' : 'binary',
      enabled: json['enabled'] != false,
      downloadViaProxy: json['downloadViaProxy'] != false,
      targetNodeId: json['targetNodeId']?.toString(),
    );
  }
}

class CustomRouteRule {
  const CustomRouteRule({
    required this.id,
    required this.matchType,
    required this.value,
    required this.action,
    this.enabled = true,
    this.targetNodeId,
    this.remark = '',
  });

  final String id;
  final bool enabled;
  final RuleMatchType matchType;
  final String value;
  final RuleActionType action;
  final String? targetNodeId;
  final String remark;

  CustomRouteRule copyWith({
    String? id,
    bool? enabled,
    RuleMatchType? matchType,
    String? value,
    RuleActionType? action,
    String? targetNodeId,
    bool clearTargetNode = false,
    String? remark,
  }) {
    return CustomRouteRule(
      id: id ?? this.id,
      enabled: enabled ?? this.enabled,
      matchType: matchType ?? this.matchType,
      value: value ?? this.value,
      action: action ?? this.action,
      targetNodeId:
          clearTargetNode ? null : (targetNodeId ?? this.targetNodeId),
      remark: remark ?? this.remark,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'enabled': enabled,
        'matchType': matchType.name,
        'value': value,
        'action': action.name,
        'targetNodeId': targetNodeId,
        'remark': remark,
      };

  factory CustomRouteRule.fromJson(Map<String, dynamic> json) {
    return CustomRouteRule(
      id: json['id']?.toString() ?? '',
      enabled: json['enabled'] != false,
      matchType: RuleMatchType.fromString(json['matchType']?.toString()),
      value: json['value']?.toString() ?? '',
      action: RuleActionType.fromString(json['action']?.toString()),
      targetNodeId: json['targetNodeId']?.toString(),
      remark: json['remark']?.toString() ?? '',
    );
  }

  /// Parses multi-line Clash rule syntax or plain domains/CIDRs/process names into [CustomRouteRule] items.
  /// Supported formats per line:
  /// - `DOMAIN-SUFFIX,openai.com,PROXY`
  /// - `DOMAIN,api.example.com,DIRECT`
  /// - `DOMAIN-KEYWORD,google,PROXY`
  /// - `DOMAIN-REGEX,^ad\..*,REJECT`
  /// - `IP-CIDR,1.1.1.1/32,PROXY` / `IP-CIDR6,...`
  /// - `DST-PORT,443,PROXY`
  /// - `PROCESS-NAME,qbittorrent.exe,DIRECT`
  /// - `PACKAGE-NAME,com.tencent.mm,DIRECT`
  /// - Plain domain (`example.com`) or IP/CIDR (`1.2.3.4/24`) using [defaultAction].
  static List<CustomRouteRule> parseBatchLines(
    String rawText, {
    RuleActionType defaultAction = RuleActionType.proxy,
    required String Function(int index) idGenerator,
  }) {
    final results = <CustomRouteRule>[];
    final lines = rawText.split(RegExp(r'\r?\n'));
    var seq = 0;

    RuleActionType parseAction(String? raw) {
      final up = (raw ?? '').trim().toUpperCase();
      if (up == 'DIRECT') return RuleActionType.direct;
      if (up == 'REJECT' || up == 'BLOCK' || up == 'DROP') {
        return RuleActionType.reject;
      }
      if (up == 'PROXY') return RuleActionType.proxy;
      return defaultAction;
    }

    for (final rawLine in lines) {
      var line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) {
        continue;
      }
      if (line.startsWith('- ')) {
        line = line.substring(2).trim();
      }
      line = line.replaceAll("'", '').replaceAll('"', '').trim();
      if (line.isEmpty) continue;

      final parts = line.split(',').map((e) => e.trim()).toList();
      if (parts.length >= 2) {
        final type = parts[0].toUpperCase();
        final value = parts[1];
        if (value.isEmpty) continue;
        final action =
            parts.length >= 3 ? parseAction(parts[2]) : defaultAction;
        final matchType = switch (type) {
          'DOMAIN-SUFFIX' || 'HOST-SUFFIX' => RuleMatchType.domainSuffix,
          'DOMAIN' || 'DOMAIN-FULL' || 'HOST' => RuleMatchType.domainFull,
          'DOMAIN-KEYWORD' || 'HOST-KEYWORD' => RuleMatchType.domainKeyword,
          'DOMAIN-REGEX' => RuleMatchType.domainRegex,
          'IP-CIDR' || 'IP-CIDR6' => RuleMatchType.ipCidr,
          'DST-PORT' || 'PORT' => RuleMatchType.port,
          'PROCESS-NAME' => RuleMatchType.processName,
          'PACKAGE-NAME' => RuleMatchType.packageName,
          'GEOSITE' => RuleMatchType.geoSite,
          'GEOIP' => RuleMatchType.geoIp,
          _ => null,
        };
        if (matchType != null) {
          results.add(
            CustomRouteRule(
              id: idGenerator(seq++),
              matchType: matchType,
              value: value,
              action: action,
            ),
          );
          continue;
        }
      }

      // Plain single-token line fallback (domain / IP / CIDR / .exe)
      final token = parts.first;
      if (token.isEmpty || token.contains(' ')) continue;
      final isIpOrCidr = RegExp(r'^[\d\.]+(/\d+)?$').hasMatch(token) ||
          (token.contains(':') && !token.contains('://'));
      final isProcess = token.toLowerCase().endsWith('.exe');
      results.add(
        CustomRouteRule(
          id: idGenerator(seq++),
          matchType: isProcess
              ? RuleMatchType.processName
              : (isIpOrCidr
                  ? RuleMatchType.ipCidr
                  : RuleMatchType.domainSuffix),
          value: isIpOrCidr && !token.contains('/')
              ? (token.contains(':') ? '$token/128' : '$token/32')
              : token,
          action: defaultAction,
        ),
      );
    }
    return results;
  }
}

enum PerAppProxyMode {
  off,
  allowSelected,
  bypassSelected;

  String get displayName => switch (this) {
        PerAppProxyMode.off => tr('Off (Route All Apps)'),
        PerAppProxyMode.allowSelected => tr('Allowlist (Selected Apps Only)'),
        PerAppProxyMode.bypassSelected => tr('Bypass (Exclude Selected Apps)'),
      };

  static PerAppProxyMode fromString(String? value) {
    return PerAppProxyMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PerAppProxyMode.off,
    );
  }
}

class PerAppConfig {
  const PerAppConfig({
    this.mode = PerAppProxyMode.off,
    this.packages = const [],
  });

  final PerAppProxyMode mode;
  final List<String> packages;

  PerAppConfig copyWith({
    PerAppProxyMode? mode,
    List<String>? packages,
  }) {
    return PerAppConfig(
      mode: mode ?? this.mode,
      packages: packages ?? this.packages,
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'packages': packages,
      };

  factory PerAppConfig.fromJson(Map<String, dynamic> json) {
    final pkgs = json['packages'];
    return PerAppConfig(
      mode: PerAppProxyMode.fromString(json['mode']?.toString()),
      packages: pkgs is List ? pkgs.map((e) => e.toString()).toList() : const [],
    );
  }
}

class CustomHostEntry {
  const CustomHostEntry({
    required this.id,
    required this.domain,
    required this.ip,
    this.enabled = true,
  });

  final String id;
  final String domain;

  /// Single IP or comma-separated IPs (e.g. `192.168.1.10` or `127.0.0.1, ::1`).
  final String ip;
  final bool enabled;

  List<String> get ipList => ip
      .split(RegExp(r'[,;\s]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  CustomHostEntry copyWith({
    String? id,
    String? domain,
    String? ip,
    bool? enabled,
  }) {
    return CustomHostEntry(
      id: id ?? this.id,
      domain: domain ?? this.domain,
      ip: ip ?? this.ip,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'domain': domain,
        'ip': ip,
        'enabled': enabled,
      };

  factory CustomHostEntry.fromJson(Map<String, dynamic> json) {
    return CustomHostEntry(
      id: json['id']?.toString() ?? '',
      domain: json['domain']?.toString().trim().toLowerCase() ?? '',
      ip: json['ip']?.toString().trim() ?? '',
      enabled: json['enabled'] != false,
    );
  }

  /// Parses multi-line standard `/etc/hosts` lines (`1.2.3.4 a.com b.com`) or `domain=ip` lines.
  static List<CustomHostEntry> parseBatchText(
    String rawText, {
    required String Function(int index) idGenerator,
  }) {
    final results = <CustomHostEntry>[];
    int seq = 0;
    for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
      var line = rawLine.trim();
      final hashIdx = line.indexOf('#');
      if (hashIdx >= 0) {
        line = line.substring(0, hashIdx).trim();
      }
      if (line.isEmpty) continue;

      if (line.contains('=')) {
        final idx = line.indexOf('=');
        final dom = line.substring(0, idx).trim().toLowerCase();
        final ipVal = line.substring(idx + 1).trim();
        if (dom.isNotEmpty && ipVal.isNotEmpty) {
          results.add(
            CustomHostEntry(id: idGenerator(seq++), domain: dom, ip: ipVal),
          );
        }
        continue;
      }

      final tokens = line
          .split(RegExp(r'\s+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (tokens.length < 2) continue;

      final firstIsIp = RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(tokens[0]) ||
          tokens[0].contains(':');
      if (firstIsIp) {
        final ipVal = tokens[0];
        for (int i = 1; i < tokens.length; i++) {
          final dom = tokens[i].toLowerCase();
          if (dom.isNotEmpty) {
            results.add(
              CustomHostEntry(id: idGenerator(seq++), domain: dom, ip: ipVal),
            );
          }
        }
      } else {
        final dom = tokens[0].toLowerCase();
        final ipVal = tokens.sublist(1).join(', ');
        results.add(
          CustomHostEntry(id: idGenerator(seq++), domain: dom, ip: ipVal),
        );
      }
    }
    return results;
  }
}

class RoutingAndDnsConfig {
  const RoutingAndDnsConfig({
    this.preset = RoutingPreset.bypassLanAndCn,
    this.finalActionOverride,
    this.finalTargetNodeId,
    this.dnsMode = DnsMode.realIpSplit,
    this.adBlockEnabled = true,
    this.blockQuic = false,
    this.applyCustomRulesToFullProfile = true,
    this.remoteDnsServer = '1.1.1.1',
    this.directDnsServer = '223.5.5.5',
    this.fakeIpIpv4Range = '198.18.0.0/15',
    this.fakeIpIpv6Range = 'fc00::/18',
    this.builtInPolicies = const [],
    this.customRules = const [],
    this.customRemoteRuleSets = const [],
    this.customHosts = const [],
    this.perAppConfig = const PerAppConfig(),
    this.ipv6Enabled = false,
    this.sniffEnabled = true,
  });

  final RoutingPreset preset;

  /// User override for `route.final` unmatched fallback action.
  /// When `null`, follows [preset] default (`bypassLanAndCn` -> proxy, `gfwOnly` -> direct).
  final RuleActionType? finalActionOverride;
  final String? finalTargetNodeId;

  final DnsMode dnsMode;
  final bool adBlockEnabled;
  final bool blockQuic;
  final bool applyCustomRulesToFullProfile;
  final String remoteDnsServer;
  final String directDnsServer;
  final String fakeIpIpv4Range;
  final String fakeIpIpv6Range;
  final List<BuiltInRulePolicy> builtInPolicies;
  final List<CustomRouteRule> customRules;
  final List<CustomRemoteRuleSet> customRemoteRuleSets;
  final List<CustomHostEntry> customHosts;
  final PerAppConfig perAppConfig;
  final bool ipv6Enabled;
  final bool sniffEnabled;

  /// Effective fallback action for unmatched traffic (`route.final`).
  RuleActionType get effectiveFinalAction {
    if (preset == RoutingPreset.globalProxy) return RuleActionType.proxy;
    if (preset == RoutingPreset.directAll) return RuleActionType.direct;
    return finalActionOverride ??
        (preset == RoutingPreset.bypassLanAndCn
            ? RuleActionType.proxy
            : RuleActionType.direct);
  }

  /// Always returns the complete ordered list of 32 built-in policies (filling any missing defaults).
  List<BuiltInRulePolicy> get effectiveBuiltInPolicies {
    final byCategory = {for (final p in builtInPolicies) p.category: p};
    return [
      for (final cat in BuiltInRuleCategory.values)
        byCategory[cat] ??
            BuiltInRulePolicy(
              category: cat,
              action: cat.defaultAction,
              enabled: cat == BuiltInRuleCategory.adBlock ? adBlockEnabled : true,
            ),
    ];
  }

  RoutingAndDnsConfig copyWith({
    RoutingPreset? preset,
    RuleActionType? finalActionOverride,
    bool clearFinalActionOverride = false,
    String? finalTargetNodeId,
    bool clearFinalTargetNode = false,
    DnsMode? dnsMode,
    bool? adBlockEnabled,
    bool? blockQuic,
    bool? applyCustomRulesToFullProfile,
    String? remoteDnsServer,
    String? directDnsServer,
    String? fakeIpIpv4Range,
    String? fakeIpIpv6Range,
    List<BuiltInRulePolicy>? builtInPolicies,
    List<CustomRouteRule>? customRules,
    List<CustomRemoteRuleSet>? customRemoteRuleSets,
    List<CustomHostEntry>? customHosts,
    PerAppConfig? perAppConfig,
    bool? ipv6Enabled,
    bool? sniffEnabled,
  }) {
    return RoutingAndDnsConfig(
      preset: preset ?? this.preset,
      finalActionOverride: clearFinalActionOverride
          ? null
          : (finalActionOverride ?? this.finalActionOverride),
      finalTargetNodeId: clearFinalTargetNode
          ? null
          : (finalTargetNodeId ?? this.finalTargetNodeId),
      dnsMode: dnsMode ?? this.dnsMode,
      adBlockEnabled: adBlockEnabled ?? this.adBlockEnabled,
      blockQuic: blockQuic ?? this.blockQuic,
      applyCustomRulesToFullProfile:
          applyCustomRulesToFullProfile ?? this.applyCustomRulesToFullProfile,
      remoteDnsServer: remoteDnsServer ?? this.remoteDnsServer,
      directDnsServer: directDnsServer ?? this.directDnsServer,
      fakeIpIpv4Range: fakeIpIpv4Range ?? this.fakeIpIpv4Range,
      fakeIpIpv6Range: fakeIpIpv6Range ?? this.fakeIpIpv6Range,
      builtInPolicies: builtInPolicies ?? this.builtInPolicies,
      customRules: customRules ?? this.customRules,
      customRemoteRuleSets: customRemoteRuleSets ?? this.customRemoteRuleSets,
      customHosts: customHosts ?? this.customHosts,
      perAppConfig: perAppConfig ?? this.perAppConfig,
      ipv6Enabled: ipv6Enabled ?? this.ipv6Enabled,
      sniffEnabled: sniffEnabled ?? this.sniffEnabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'preset': preset.name,
        if (finalActionOverride != null)
          'finalActionOverride': finalActionOverride!.name,
        if (finalTargetNodeId != null) 'finalTargetNodeId': finalTargetNodeId,
        'dnsMode': dnsMode.name,
        'adBlockEnabled': adBlockEnabled,
        'blockQuic': blockQuic,
        'applyCustomRulesToFullProfile': applyCustomRulesToFullProfile,
        'remoteDnsServer': remoteDnsServer,
        'directDnsServer': directDnsServer,
        'fakeIpIpv4Range': fakeIpIpv4Range,
        'fakeIpIpv6Range': fakeIpIpv6Range,
        'builtInPolicies':
            effectiveBuiltInPolicies.map((e) => e.toJson()).toList(),
        'customRules': customRules.map((e) => e.toJson()).toList(),
        'customRemoteRuleSets':
            customRemoteRuleSets.map((e) => e.toJson()).toList(),
        if (customHosts.isNotEmpty)
          'customHosts': customHosts.map((e) => e.toJson()).toList(),
        'perAppConfig': perAppConfig.toJson(),
        'ipv6Enabled': ipv6Enabled,
        'sniffEnabled': sniffEnabled,
      };

  factory RoutingAndDnsConfig.fromJson(Map<String, dynamic> json) {
    final rawRules = json['customRules'];
    final rawRemoteSets = json['customRemoteRuleSets'];
    final rawHosts = json['customHosts'];
    final rawBuiltIns = json['builtInPolicies'];
    final parsedBuiltIns = <BuiltInRulePolicy>[];
    if (rawBuiltIns is List) {
      for (final item in rawBuiltIns.whereType<Map<dynamic, dynamic>>()) {
        final p = BuiltInRulePolicy.fromJson(Map<String, dynamic>.from(item));
        if (p != null) parsedBuiltIns.add(p);
      }
    }

    return RoutingAndDnsConfig(
      preset: RoutingPreset.fromString(json['preset']?.toString()),
      finalActionOverride: json['finalActionOverride'] != null
          ? RuleActionType.fromString(json['finalActionOverride']?.toString())
          : null,
      finalTargetNodeId: json['finalTargetNodeId']?.toString(),
      dnsMode: DnsMode.fromString(json['dnsMode']?.toString()),
      adBlockEnabled: json['adBlockEnabled'] != false,
      blockQuic: json['blockQuic'] == true,
      applyCustomRulesToFullProfile:
          json['applyCustomRulesToFullProfile'] != false,
      remoteDnsServer: json['remoteDnsServer']?.toString() ?? '1.1.1.1',
      directDnsServer: json['directDnsServer']?.toString() ?? '223.5.5.5',
      fakeIpIpv4Range: json['fakeIpIpv4Range']?.toString() ?? '198.18.0.0/15',
      fakeIpIpv6Range: json['fakeIpIpv6Range']?.toString() ?? 'fc00::/18',
      builtInPolicies:
          parsedBuiltIns.isNotEmpty ? parsedBuiltIns : BuiltInRulePolicy.defaults(),
      customRules: rawRules is List
          ? rawRules
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => CustomRouteRule.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      customRemoteRuleSets: rawRemoteSets is List
          ? rawRemoteSets
              .whereType<Map<dynamic, dynamic>>()
              .map(
                (e) =>
                    CustomRemoteRuleSet.fromJson(Map<String, dynamic>.from(e)),
              )
              .toList()
          : const [],
      customHosts: rawHosts is List
          ? rawHosts
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => CustomHostEntry.fromJson(Map<String, dynamic>.from(e)))
              .where((e) => e.domain.isNotEmpty && e.ip.isNotEmpty)
              .toList()
          : const [],
      perAppConfig: json['perAppConfig'] is Map
          ? PerAppConfig.fromJson(
              Map<String, dynamic>.from(json['perAppConfig'] as Map),
            )
          : const PerAppConfig(),
      ipv6Enabled: json['ipv6Enabled'] == true,
      sniffEnabled: json['sniffEnabled'] != false,
    );
  }
}
