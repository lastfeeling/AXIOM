enum RoutingPreset {
  bypassLanAndCn,
  gfwOnly,
  globalProxy,
  directAll;

  String get displayName => switch (this) {
        RoutingPreset.bypassLanAndCn => '规则分流（绕过局域网与大陆）',
        RoutingPreset.gfwOnly => '仅代理海外常见域名',
        RoutingPreset.globalProxy => '全局代理',
        RoutingPreset.directAll => '全局直连',
      };

  String get shortName => switch (this) {
        RoutingPreset.bypassLanAndCn => '规则分流',
        RoutingPreset.gfwOnly => '仅海外',
        RoutingPreset.globalProxy => '全局代理',
        RoutingPreset.directAll => '全局直连',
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
        DnsMode.realIpSplit => 'Real-IP 防污染分流（默认）',
        DnsMode.fakeIp => 'FakeIP 极速响应模式',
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
        RuleMatchType.domainSuffix => '域名后缀',
        RuleMatchType.domainKeyword => '域名关键字',
        RuleMatchType.domainFull => '完整域名',
        RuleMatchType.domainRegex => '域名正则',
        RuleMatchType.ipCidr => 'IP / CIDR',
        RuleMatchType.port => '目标端口',
        RuleMatchType.packageName => 'Android 应用包名',
        RuleMatchType.processName => '桌面进程名 (.exe)',
        RuleMatchType.geoSite => 'GeoSite 规则集',
        RuleMatchType.geoIp => 'GeoIP 规则集',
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
        RuleActionType.proxy => '代理',
        RuleActionType.direct => '直连',
        RuleActionType.reject => '拦截',
        RuleActionType.specificNode => '指定节点',
      };

  static RuleActionType fromString(String? value) {
    return RuleActionType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RuleActionType.proxy,
    );
  }
}

/// Visual & logical grouping for the 32 ultra-granular built-in routing categories.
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
        RuleCategoryGroup.securityAndNetwork => '安全与保护',
        RuleCategoryGroup.ai => 'AI 大模型',
        RuleCategoryGroup.socialAndMessaging => '社媒与通讯',
        RuleCategoryGroup.streamingAndAcg => '影音与流媒体',
        RuleCategoryGroup.devAndScholar => '开发与学术',
        RuleCategoryGroup.appleAndMicrosoft => 'Apple 与 Microsoft',
        RuleCategoryGroup.gaming => '游戏平台',
        RuleCategoryGroup.financeAndDomestic => '金融与国内服务',
      };

  String get emoji => switch (this) {
        RuleCategoryGroup.securityAndNetwork => '🛡️',
        RuleCategoryGroup.ai => '🤖',
        RuleCategoryGroup.socialAndMessaging => '💬',
        RuleCategoryGroup.streamingAndAcg => '🎬',
        RuleCategoryGroup.devAndScholar => '💻',
        RuleCategoryGroup.appleAndMicrosoft => '🍎',
        RuleCategoryGroup.gaming => '🎮',
        RuleCategoryGroup.financeAndDomestic => '💳',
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
        BuiltInRuleCategory.adBlock => '广告拦截',
        BuiltInRuleCategory.privateLan => '局域网直连',
        BuiltInRuleCategory.btPtDirect => 'BT / PT 下载',
        BuiltInRuleCategory.openai => 'OpenAI',
        BuiltInRuleCategory.anthropic => 'Claude',
        BuiltInRuleCategory.gemini => 'Gemini',
        BuiltInRuleCategory.xaiPerplexityCursor => 'Grok / Cursor',
        BuiltInRuleCategory.aiServices => 'AI 大模型服务',
        BuiltInRuleCategory.telegram => 'Telegram',
        BuiltInRuleCategory.discord => 'Discord',
        BuiltInRuleCategory.twitterSocial => 'X / Reddit',
        BuiltInRuleCategory.metaSocial => 'Meta / WhatsApp',
        BuiltInRuleCategory.lineAndOtherSocial => 'LINE / 社媒',
        BuiltInRuleCategory.youtube => 'YouTube',
        BuiltInRuleCategory.netflix => 'Netflix',
        BuiltInRuleCategory.disneyAndHbo => 'Disney+ / HBO',
        BuiltInRuleCategory.spotifyAndTwitch => 'Spotify / Twitch',
        BuiltInRuleCategory.tiktok => 'TikTok',
        BuiltInRuleCategory.acgAndBahamut => 'Pixiv / 巴哈姆特',
        BuiltInRuleCategory.githubDev => 'GitHub / 开发',
        BuiltInRuleCategory.googleCn => 'Google 国内',
        BuiltInRuleCategory.google => 'Google',
        BuiltInRuleCategory.cloudflareAndScholar => 'Cloudflare / 学术',
        BuiltInRuleCategory.appleCn => 'Apple 国内',
        BuiltInRuleCategory.appleGlobal => 'Apple',
        BuiltInRuleCategory.microsoftCn => 'Microsoft 国内',
        BuiltInRuleCategory.microsoftGlobal => 'Microsoft',
        BuiltInRuleCategory.gameDownloads => '游戏下载 CDN',
        BuiltInRuleCategory.steamAndGames => 'Steam / 游戏',
        BuiltInRuleCategory.financeAndCrypto => 'PayPal / 金融',
        BuiltInRuleCategory.amazonAndSpeedtest => 'Amazon / 测速',
        BuiltInRuleCategory.domesticMedia => '国内影音与大厂',
      };

  String get subtitle => switch (this) {
        BuiltInRuleCategory.adBlock => '屏蔽网页/App 广告、统计埋点与恶意追踪域名',
        BuiltInRuleCategory.privateLan => '内网主机名、路由器管理页、mDNS 与保留 IP 段',
        BuiltInRuleCategory.btPtDirect => 'BitTorrent 协议与 PT/公网 Tracker 强制直连，防耗流量与封号',
        BuiltInRuleCategory.openai => 'chatgpt.com / openai.com / API（支持单独绑干净落地）',
        BuiltInRuleCategory.anthropic => 'claude.ai / anthropic.com（防风控可绑专属节点）',
        BuiltInRuleCategory.gemini => 'gemini.google.com / aistudio / Vertex AI',
        BuiltInRuleCategory.xaiPerplexityCursor => 'x.ai / Grok / Perplexity / Cursor AI IDE',
        BuiltInRuleCategory.aiServices => 'Apple Intelligence / Poe / Midjourney / HuggingFace 等',
        BuiltInRuleCategory.telegram => 'Telegram 全量域名、官方 IPv4/IPv6 CIDR 与安卓客户端包名',
        BuiltInRuleCategory.discord => 'Discord 文本、图片 CDN 与语音频道',
        BuiltInRuleCategory.twitterSocial => 'X (Twitter) 全量域名与 IP 段、Reddit 社区',
        BuiltInRuleCategory.metaSocial => 'Meta 系社交与通讯全量域名及 IP 段',
        BuiltInRuleCategory.lineAndOtherSocial => 'LINE / Threads / Tumblr / Pinterest 等国际社媒',
        BuiltInRuleCategory.youtube => 'YouTube 视频流、Shorts 与 YouTube Music',
        BuiltInRuleCategory.netflix => 'Netflix 域名与官方 IP 段（可单独绑解锁节点）',
        BuiltInRuleCategory.disneyAndHbo => 'Disney+ / Max (HBO) / Amazon Prime Video',
        BuiltInRuleCategory.spotifyAndTwitch => 'Spotify 音乐流媒体与 Twitch 直播',
        BuiltInRuleCategory.tiktok => 'TikTok 全球节点分流（可绑特定地区落地节点）',
        BuiltInRuleCategory.acgAndBahamut => '巴哈姆特动画疯（可绑台湾节点）、Pixiv、Niconico',
        BuiltInRuleCategory.githubDev => 'GitHub / GitLab / Docker Hub / JetBrains / 开发文档',
        BuiltInRuleCategory.googleCn => 'Google 字体、Chrome 更新、国内可直连 CDN（优先匹配）',
        BuiltInRuleCategory.google => 'Google 搜索、Gmail、Drive、Play 商店及官方 IP 段',
        BuiltInRuleCategory.cloudflareAndScholar => 'Cloudflare 节点与 Google Scholar / IEEE / arXiv 等学术库',
        BuiltInRuleCategory.appleCn => '国内 App Store、系统更新、iCloud 云上贵州与 CDN',
        BuiltInRuleCategory.appleGlobal => 'Apple 国际商店、iCloud 国际版与 Apple TV+',
        BuiltInRuleCategory.microsoftCn => 'Windows Update、国内商店与 Office 国内 CDN',
        BuiltInRuleCategory.microsoftGlobal => 'Bing / Copilot / OneDrive / Microsoft 国际服务',
        BuiltInRuleCategory.gameDownloads => 'Steam / Epic / 战网 / 育碧等游戏下载 CDN 走直连省流量',
        BuiltInRuleCategory.steamAndGames => 'Steam 社区商店、Epic、PSN、Nintendo、Xbox、EA、暴雪、Riot',
        BuiltInRuleCategory.financeAndCrypto => 'PayPal / Stripe / Wise / Binance / OKX 等风控敏感金融服务',
        BuiltInRuleCategory.amazonAndSpeedtest => 'Amazon 跨境购物与 Ookla Speedtest 测速',
        BuiltInRuleCategory.domesticMedia => 'B站、抖音、爱奇艺、优酷、腾讯、阿里、网易、字节与国内学术直连',
      };

  String get emoji => switch (this) {
        BuiltInRuleCategory.adBlock => '🛡️',
        BuiltInRuleCategory.privateLan => '🏠',
        BuiltInRuleCategory.btPtDirect => '🧲',
        BuiltInRuleCategory.openai => '✨',
        BuiltInRuleCategory.anthropic => '🧠',
        BuiltInRuleCategory.gemini => '💎',
        BuiltInRuleCategory.xaiPerplexityCursor => '⚡',
        BuiltInRuleCategory.aiServices => '🤖',
        BuiltInRuleCategory.telegram => '✈️',
        BuiltInRuleCategory.discord => '🎧',
        BuiltInRuleCategory.twitterSocial => '🐦',
        BuiltInRuleCategory.metaSocial => '📸',
        BuiltInRuleCategory.lineAndOtherSocial => '💬',
        BuiltInRuleCategory.youtube => '▶️',
        BuiltInRuleCategory.netflix => '🍿',
        BuiltInRuleCategory.disneyAndHbo => '🏰',
        BuiltInRuleCategory.spotifyAndTwitch => '🎵',
        BuiltInRuleCategory.tiktok => '🎶',
        BuiltInRuleCategory.acgAndBahamut => '🎨',
        BuiltInRuleCategory.githubDev => '💻',
        BuiltInRuleCategory.googleCn => '🌐',
        BuiltInRuleCategory.google => '🔍',
        BuiltInRuleCategory.cloudflareAndScholar => '🎓',
        BuiltInRuleCategory.appleCn => '🍏',
        BuiltInRuleCategory.appleGlobal => '🍎',
        BuiltInRuleCategory.microsoftCn => '🪟',
        BuiltInRuleCategory.microsoftGlobal => '☁️',
        BuiltInRuleCategory.gameDownloads => '⬇️',
        BuiltInRuleCategory.steamAndGames => '🎮',
        BuiltInRuleCategory.financeAndCrypto => '💳',
        BuiltInRuleCategory.amazonAndSpeedtest => '📦',
        BuiltInRuleCategory.domesticMedia => '📺',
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
      if (up == 'DIRECT' || up == '直连') return RuleActionType.direct;
      if (up == 'REJECT' || up == 'BLOCK' || up == 'DROP' || up == '拦截') {
        return RuleActionType.reject;
      }
      if (up == 'PROXY' || up == '代理') return RuleActionType.proxy;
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
        PerAppProxyMode.off => '关闭（接管全部应用）',
        PerAppProxyMode.allowSelected => '白名单（仅代理选中应用）',
        PerAppProxyMode.bypassSelected => '黑名单（绕过选中应用）',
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
    this.perAppConfig = const PerAppConfig(),
    this.ipv6Enabled = false,
    this.sniffEnabled = true,
  });

  final RoutingPreset preset;

  /// User override for `漏网之鱼` (`route.final` unmatched fallback).
  /// When `null`, follows [preset] default (`规则` -> proxy, `海外` -> direct).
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
  final PerAppConfig perAppConfig;
  final bool ipv6Enabled;
  final bool sniffEnabled;

  /// Effective fallback action for unmatched traffic (`漏网之鱼`).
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
        'perAppConfig': perAppConfig.toJson(),
        'ipv6Enabled': ipv6Enabled,
        'sniffEnabled': sniffEnabled,
      };

  factory RoutingAndDnsConfig.fromJson(Map<String, dynamic> json) {
    final rawRules = json['customRules'];
    final rawRemoteSets = json['customRemoteRuleSets'];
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
