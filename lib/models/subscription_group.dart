import '../core/l10n/app_i18n.dart';

const String kDefaultSubscriptionUserAgent = 'clash.meta/v1.19.36';
const String kLegacyClashMetaUserAgent = 'clash.meta/v1.18.0';

String _resolveStoredUserAgent(Object? raw) {
  final trimmed = raw?.toString().trim() ?? '';
  if (trimmed.isEmpty || trimmed == kLegacyClashMetaUserAgent) {
    return kDefaultSubscriptionUserAgent;
  }
  return trimmed;
}

enum ProfileMode {
  nodeList,
  fullProfile;

  String get displayName => switch (this) {
        ProfileMode.nodeList => tr('Node List Mode'),
        ProfileMode.fullProfile => tr('Full Profile Mode'),
      };

  static ProfileMode fromString(String? value) {
    return value == 'fullProfile'
        ? ProfileMode.fullProfile
        : ProfileMode.nodeList;
  }
}

enum NodeSortMode {
  defaultOrder,
  latency,
  name;

  String get displayName => switch (this) {
        NodeSortMode.defaultOrder => tr('Default Order'),
        NodeSortMode.latency => tr('Sort by Latency'),
        NodeSortMode.name => tr('Sort by Name'),
      };

  String get shortLabel => switch (this) {
        NodeSortMode.defaultOrder => tr('Default'),
        NodeSortMode.latency => tr('Latency'),
        NodeSortMode.name => tr('Name'),
      };

  static NodeSortMode fromString(String? value) => switch (value) {
        'latency' => NodeSortMode.latency,
        'name' => NodeSortMode.name,
        _ => NodeSortMode.defaultOrder,
      };
}

enum RawProfileFormat {
  none,
  singBoxJson,
  clashYaml;

  String get displayName => switch (this) {
        RawProfileFormat.none => tr('None'),
        RawProfileFormat.singBoxJson => 'sing-box JSON',
        RawProfileFormat.clashYaml => 'Clash YAML',
      };

  static RawProfileFormat fromString(String? value) => switch (value) {
        'singBoxJson' => RawProfileFormat.singBoxJson,
        'clashYaml' => RawProfileFormat.clashYaml,
        _ => RawProfileFormat.none,
      };
}

class SubscriptionTrafficInfo {
  const SubscriptionTrafficInfo({
    this.uploadBytes = 0,
    this.downloadBytes = 0,
    this.totalBytes = 0,
    this.expireTimestamp,
  });

  final int uploadBytes;
  final int downloadBytes;
  final int totalBytes;

  /// Unix timestamp in seconds, null means unlimited / not provided.
  final int? expireTimestamp;

  int get usedBytes => uploadBytes + downloadBytes;
  int get remainingBytes => (totalBytes - usedBytes).clamp(0, totalBytes);

  double get usageRatio {
    if (totalBytes <= 0) return 0;
    return (usedBytes / totalBytes).clamp(0.0, 1.0);
  }

  DateTime? get expireDate => expireTimestamp != null && expireTimestamp! > 0
      ? DateTime.fromMillisecondsSinceEpoch(expireTimestamp! * 1000)
      : null;

  bool get isExpired {
    final exp = expireDate;
    if (exp == null) return false;
    return DateTime.now().isAfter(exp);
  }

  int? get remainingDays {
    final exp = expireDate;
    if (exp == null) return null;
    return exp.difference(DateTime.now()).inDays;
  }

  /// Parses `Subscription-Userinfo: upload=123; download=456; total=789; expire=1700000000`
  static SubscriptionTrafficInfo? parseHeader(String? header) {
    if (header == null || header.trim().isEmpty) return null;
    int upload = 0;
    int download = 0;
    int total = 0;
    int? expire;

    for (final part in header.split(';')) {
      final kv = part.trim().split('=');
      if (kv.length != 2) continue;
      final key = kv[0].trim().toLowerCase();
      final val = int.tryParse(kv[1].trim());
      if (val == null) continue;
      switch (key) {
        case 'upload':
          upload = val;
        case 'download':
          download = val;
        case 'total':
          total = val;
        case 'expire':
          expire = val;
      }
    }

    if (upload == 0 && download == 0 && total == 0 && expire == null) {
      return null;
    }
    return SubscriptionTrafficInfo(
      uploadBytes: upload,
      downloadBytes: download,
      totalBytes: total,
      expireTimestamp: expire,
    );
  }

  Map<String, dynamic> toJson() => {
        'uploadBytes': uploadBytes,
        'downloadBytes': downloadBytes,
        'totalBytes': totalBytes,
        'expireTimestamp': expireTimestamp,
      };

  factory SubscriptionTrafficInfo.fromJson(Map<String, dynamic> json) {
    return SubscriptionTrafficInfo(
      uploadBytes: (json['uploadBytes'] as num?)?.toInt() ?? 0,
      downloadBytes: (json['downloadBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      expireTimestamp: (json['expireTimestamp'] as num?)?.toInt(),
    );
  }
}

/// One remote subscription source inside an aggregated [SubscriptionGroup].
class SubscriptionSource {
  const SubscriptionSource({
    required this.id,
    required this.name,
    required this.url,
    this.userAgent = kDefaultSubscriptionUserAgent,
    this.prefix = '',
    this.enabled = true,
    this.lastUpdatedAt,
    this.trafficInfo,
    this.lastError,
  });

  final String id;
  final String name;
  final String url;
  final String userAgent;

  /// Optional short prefix prepended to nodes from this source (e.g. `Core · `).
  final String prefix;
  final bool enabled;
  final DateTime? lastUpdatedAt;
  final SubscriptionTrafficInfo? trafficInfo;
  final String? lastError;

  SubscriptionSource copyWith({
    String? id,
    String? name,
    String? url,
    String? userAgent,
    String? prefix,
    bool? enabled,
    DateTime? lastUpdatedAt,
    SubscriptionTrafficInfo? trafficInfo,
    bool clearTrafficInfo = false,
    String? lastError,
    bool clearLastError = false,
  }) {
    return SubscriptionSource(
      id: id ?? this.id,
      name: name ?? this.name,
      url: url ?? this.url,
      userAgent: userAgent ?? this.userAgent,
      prefix: prefix ?? this.prefix,
      enabled: enabled ?? this.enabled,
      lastUpdatedAt: lastUpdatedAt ?? this.lastUpdatedAt,
      trafficInfo: clearTrafficInfo ? null : (trafficInfo ?? this.trafficInfo),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'userAgent': userAgent,
        if (prefix.isNotEmpty) 'prefix': prefix,
        'enabled': enabled,
        if (lastUpdatedAt != null)
          'lastUpdatedAt': lastUpdatedAt!.toIso8601String(),
        if (trafficInfo != null) 'trafficInfo': trafficInfo!.toJson(),
        if (lastError != null) 'lastError': lastError,
      };

  factory SubscriptionSource.fromJson(Map<String, dynamic> json) {
    return SubscriptionSource(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Source',
      url: json['url']?.toString() ?? '',
      userAgent: _resolveStoredUserAgent(json['userAgent']),
      prefix: json['prefix']?.toString() ?? '',
      enabled: json['enabled'] != false,
      lastUpdatedAt: json['lastUpdatedAt'] != null
          ? DateTime.tryParse(json['lastUpdatedAt'].toString())
          : null,
      trafficInfo: json['trafficInfo'] is Map
          ? SubscriptionTrafficInfo.fromJson(
              Map<String, dynamic>.from(json['trafficInfo'] as Map),
            )
          : null,
      lastError: json['lastError']?.toString(),
    );
  }
}

/// Ordered regex replacement rule (`pattern` -> `replacement`, supporting `$0..$9` and `{sub}`).
class NodeRenameRule {
  const NodeRenameRule({
    required this.id,
    required this.pattern,
    required this.replacement,
    this.enabled = true,
  });

  final String id;
  final String pattern;
  final String replacement;
  final bool enabled;

  NodeRenameRule copyWith({
    String? id,
    String? pattern,
    String? replacement,
    bool? enabled,
  }) {
    return NodeRenameRule(
      id: id ?? this.id,
      pattern: pattern ?? this.pattern,
      replacement: replacement ?? this.replacement,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'pattern': pattern,
        'replacement': replacement,
        'enabled': enabled,
      };

  factory NodeRenameRule.fromJson(Map<String, dynamic> json) {
    return NodeRenameRule(
      id: json['id']?.toString() ?? '',
      pattern: json['pattern']?.toString() ?? '',
      replacement: json['replacement']?.toString() ?? '',
      enabled: json['enabled'] != false,
    );
  }
}

/// Group-level node filtering, cleaning, regex renaming, and duplicate numbering configuration.
class GroupNamingConfig {
  const GroupNamingConfig({
    this.filterInfoNodes = false,
    this.stripEmoji = false,
    this.autoNumberDuplicates = false,
    this.includePattern = '',
    this.excludePattern = '',
    this.rules = const [],
  });

  /// Recommended defaults when creating a new aggregated group.
  const GroupNamingConfig.aggregatedDefaults()
      : filterInfoNodes = true,
        stripEmoji = true,
        autoNumberDuplicates = true,
        includePattern = '',
        excludePattern = '',
        rules = const [];

  final bool filterInfoNodes;
  final bool stripEmoji;
  final bool autoNumberDuplicates;
  final String includePattern;
  final String excludePattern;
  final List<NodeRenameRule> rules;

  bool get isActive =>
      filterInfoNodes ||
      stripEmoji ||
      autoNumberDuplicates ||
      includePattern.trim().isNotEmpty ||
      excludePattern.trim().isNotEmpty ||
      rules.any((r) => r.enabled && r.pattern.trim().isNotEmpty);

  /// Standard region normalization preset rules (combine with `autoNumberDuplicates: true`
  /// to turn heterogeneous multi-source names into crisp `Hong Kong 01`, `Japan 01`, `US 01`...).
  static List<NodeRenameRule> standardRegionPresets() => [
        NodeRenameRule(
          id: 'preset_hk',
          pattern: r'^.*(\bHKG?\b|Hong\s*Kong).*$',
          replacement: tr('Hong Kong'),
        ),
        NodeRenameRule(
          id: 'preset_tw',
          pattern: r'^.*(\bTWN?\b|Taiwan|Taipei).*$',
          replacement: tr('Taiwan'),
        ),
        NodeRenameRule(
          id: 'preset_jp',
          pattern: r'^.*(\bJPN?\b|Japan|Tokyo|Osaka).*$',
          replacement: tr('Japan'),
        ),
        NodeRenameRule(
          id: 'preset_sg',
          pattern: r'^.*(\bSGP?\b|Singapore).*$',
          replacement: tr('Singapore'),
        ),
        NodeRenameRule(
          id: 'preset_us',
          pattern:
              r'^.*(\bUSA?\b|United\s*States|Los\s*Angeles|San\s*Jose|Seattle).*$',
          replacement: tr('United States'),
        ),
        NodeRenameRule(
          id: 'preset_kr',
          pattern: r'^.*(\bKOR\b|\bKR\b|Korea|Seoul).*$',
          replacement: tr('South Korea'),
        ),
        NodeRenameRule(
          id: 'preset_uk',
          pattern: r'^.*(\bUK\b|\bGBR?\b|London|United\s*Kingdom).*$',
          replacement: tr('United Kingdom'),
        ),
        NodeRenameRule(
          id: 'preset_de',
          pattern: r'^.*(\bDEU?\b|Germany|Frankfurt).*$',
          replacement: tr('Germany'),
        ),
        NodeRenameRule(
          id: 'preset_fr',
          pattern: r'^.*(\bFRA?\b|France|Paris).*$',
          replacement: tr('France'),
        ),
        NodeRenameRule(
          id: 'preset_ca',
          pattern: r'^.*(\bCAN?\b|Canada|Toronto|Vancouver).*$',
          replacement: tr('Canada'),
        ),
        NodeRenameRule(
          id: 'preset_au',
          pattern: r'^.*(\bAUS?\b|Australia|Sydney).*$',
          replacement: tr('Australia'),
        ),
      ];

  GroupNamingConfig copyWith({
    bool? filterInfoNodes,
    bool? stripEmoji,
    bool? autoNumberDuplicates,
    String? includePattern,
    String? excludePattern,
    List<NodeRenameRule>? rules,
  }) {
    return GroupNamingConfig(
      filterInfoNodes: filterInfoNodes ?? this.filterInfoNodes,
      stripEmoji: stripEmoji ?? this.stripEmoji,
      autoNumberDuplicates: autoNumberDuplicates ?? this.autoNumberDuplicates,
      includePattern: includePattern ?? this.includePattern,
      excludePattern: excludePattern ?? this.excludePattern,
      rules: rules ?? this.rules,
    );
  }

  Map<String, dynamic> toJson() => {
        'filterInfoNodes': filterInfoNodes,
        'stripEmoji': stripEmoji,
        'autoNumberDuplicates': autoNumberDuplicates,
        if (includePattern.isNotEmpty) 'includePattern': includePattern,
        if (excludePattern.isNotEmpty) 'excludePattern': excludePattern,
        if (rules.isNotEmpty) 'rules': [for (final r in rules) r.toJson()],
      };

  factory GroupNamingConfig.fromJson(Map<String, dynamic> json) {
    final rawRules = json['rules'];
    final parsedRules = rawRules is List
        ? [
            for (final e in rawRules)
              if (e is Map)
                NodeRenameRule.fromJson(Map<String, dynamic>.from(e)),
          ]
        : const <NodeRenameRule>[];
    return GroupNamingConfig(
      filterInfoNodes: json['filterInfoNodes'] == true,
      stripEmoji: json['stripEmoji'] == true,
      autoNumberDuplicates: json['autoNumberDuplicates'] == true,
      includePattern: json['includePattern']?.toString() ?? '',
      excludePattern: json['excludePattern']?.toString() ?? '',
      rules: parsedRules,
    );
  }
}

class SubscriptionGroup {
  const SubscriptionGroup({
    required this.id,
    required this.name,
    this.url,
    this.userAgent = kDefaultSubscriptionUserAgent,
    this.profileMode = ProfileMode.nodeList,
    this.sortMode = NodeSortMode.defaultOrder,
    this.rawFormat = RawProfileFormat.none,
    this.rawContent,
    this.selectedGroupOverrides = const {},
    this.isAggregated = false,
    this.sources = const [],
    this.namingConfig = const GroupNamingConfig(),
    this.autoUpdateEnabled,
    this.autoUpdateHours = 24,
    this.customAutoUpdateHours,
    this.updateOnlyWhenConnected,
    this.lastUpdatedAt,
    this.trafficInfo,
    this.isPinned = false,
    this.orderIndex = 0,
  });

  final String id;
  final String name;
  final String? url;
  final String userAgent;
  final ProfileMode profileMode;
  final NodeSortMode sortMode;
  final RawProfileFormat rawFormat;
  final String? rawContent;

  /// Persisted user pre-selections for policy groups in Full Profile Mode.
  final Map<String, String> selectedGroupOverrides;

  /// True when this group aggregates multiple [sources] into a unified node pool.
  final bool isAggregated;
  final List<SubscriptionSource> sources;
  final GroupNamingConfig namingConfig;

  /// Per-group override for automatic subscription updates (`null` = follow global setting).
  final bool? autoUpdateEnabled;

  /// Legacy interval field kept in sync with [customAutoUpdateHours] for JSON compatibility.
  final int autoUpdateHours;

  /// Per-group custom update interval in hours (`null` = follow global default interval).
  final int? customAutoUpdateHours;

  /// Per-group override for "only update while connected (prevent IP leak)" (`null` = follow global).
  final bool? updateOnlyWhenConnected;

  final DateTime? lastUpdatedAt;
  final SubscriptionTrafficInfo? trafficInfo;
  final bool isPinned;
  final int orderIndex;

  bool get isRemote => isAggregated
      ? sources.any((s) => s.enabled && s.url.trim().isNotEmpty)
      : (url != null && url!.trim().isNotEmpty);

  bool get isFullProfile =>
      !isAggregated && profileMode == ProfileMode.fullProfile;

  /// Sums reported traffic across enabled sub-sources for the aggregated group header.
  SubscriptionTrafficInfo? get aggregatedTrafficInfo {
    if (!isAggregated) return trafficInfo;
    int up = 0;
    int down = 0;
    int total = 0;
    int? earliestExpire;
    bool hasAny = false;
    for (final s in sources) {
      if (!s.enabled) continue;
      final t = s.trafficInfo;
      if (t == null || t.totalBytes <= 0) continue;
      hasAny = true;
      up += t.uploadBytes;
      down += t.downloadBytes;
      total += t.totalBytes;
      if (t.expireTimestamp != null && t.expireTimestamp! > 0) {
        if (earliestExpire == null || t.expireTimestamp! < earliestExpire) {
          earliestExpire = t.expireTimestamp;
        }
      }
    }
    if (!hasAny) return null;
    return SubscriptionTrafficInfo(
      uploadBytes: up,
      downloadBytes: down,
      totalBytes: total,
      expireTimestamp: earliestExpire,
    );
  }

  bool get hasCustomUpdatePolicy =>
      autoUpdateEnabled != null ||
      customAutoUpdateHours != null ||
      updateOnlyWhenConnected != null;

  bool effectiveAutoUpdateEnabled({required bool globalDefault}) =>
      autoUpdateEnabled ?? globalDefault;

  int effectiveAutoUpdateHours({required int globalDefaultHours}) =>
      (customAutoUpdateHours ?? globalDefaultHours).clamp(1, 720);

  bool effectiveUpdateOnlyWhenConnected({required bool globalDefault}) =>
      updateOnlyWhenConnected ?? globalDefault;

  SubscriptionGroup copyWith({
    String? id,
    String? name,
    String? url,
    bool clearUrl = false,
    String? userAgent,
    ProfileMode? profileMode,
    NodeSortMode? sortMode,
    RawProfileFormat? rawFormat,
    String? rawContent,
    bool clearRawContent = false,
    Map<String, String>? selectedGroupOverrides,
    bool? isAggregated,
    List<SubscriptionSource>? sources,
    GroupNamingConfig? namingConfig,
    bool? autoUpdateEnabled,
    bool clearAutoUpdateEnabled = false,
    int? autoUpdateHours,
    int? customAutoUpdateHours,
    bool clearCustomAutoUpdateHours = false,
    bool? updateOnlyWhenConnected,
    bool clearUpdateOnlyWhenConnected = false,
    DateTime? lastUpdatedAt,
    SubscriptionTrafficInfo? trafficInfo,
    bool clearTrafficInfo = false,
    bool? isPinned,
    int? orderIndex,
  }) {
    final nextCustomHours = clearCustomAutoUpdateHours
        ? null
        : (customAutoUpdateHours ?? this.customAutoUpdateHours);
    return SubscriptionGroup(
      id: id ?? this.id,
      name: name ?? this.name,
      url: clearUrl ? null : (url ?? this.url),
      userAgent: userAgent ?? this.userAgent,
      profileMode: profileMode ?? this.profileMode,
      sortMode: sortMode ?? this.sortMode,
      rawFormat: rawFormat ?? this.rawFormat,
      rawContent: clearRawContent ? null : (rawContent ?? this.rawContent),
      selectedGroupOverrides:
          selectedGroupOverrides ?? this.selectedGroupOverrides,
      isAggregated: isAggregated ?? this.isAggregated,
      sources: sources ?? this.sources,
      namingConfig: namingConfig ?? this.namingConfig,
      autoUpdateEnabled: clearAutoUpdateEnabled
          ? null
          : (autoUpdateEnabled ?? this.autoUpdateEnabled),
      autoUpdateHours:
          nextCustomHours ?? (autoUpdateHours ?? this.autoUpdateHours),
      customAutoUpdateHours: nextCustomHours,
      updateOnlyWhenConnected: clearUpdateOnlyWhenConnected
          ? null
          : (updateOnlyWhenConnected ?? this.updateOnlyWhenConnected),
      lastUpdatedAt: lastUpdatedAt ?? this.lastUpdatedAt,
      trafficInfo: clearTrafficInfo ? null : (trafficInfo ?? this.trafficInfo),
      isPinned: isPinned ?? this.isPinned,
      orderIndex: orderIndex ?? this.orderIndex,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'userAgent': userAgent,
        'profileMode': profileMode.name,
        'sortMode': sortMode.name,
        'rawFormat': rawFormat.name,
        'rawContent': rawContent,
        'selectedGroupOverrides': selectedGroupOverrides,
        if (isAggregated) 'isAggregated': true,
        if (sources.isNotEmpty)
          'sources': [for (final s in sources) s.toJson()],
        if (isAggregated || namingConfig.isActive)
          'namingConfig': namingConfig.toJson(),
        'autoUpdateEnabled': autoUpdateEnabled,
        'autoUpdateHours': autoUpdateHours,
        'customAutoUpdateHours': customAutoUpdateHours,
        'updateOnlyWhenConnected': updateOnlyWhenConnected,
        'lastUpdatedAt': lastUpdatedAt?.toIso8601String(),
        'trafficInfo': trafficInfo?.toJson(),
        'isPinned': isPinned,
        'orderIndex': orderIndex,
      };

  factory SubscriptionGroup.fromJson(Map<String, dynamic> json) {
    final overridesRaw = json['selectedGroupOverrides'];
    final overrides = <String, String>{};
    if (overridesRaw is Map) {
      for (final entry in overridesRaw.entries) {
        overrides[entry.key.toString()] = entry.value.toString();
      }
    }
    final rawSources = json['sources'];
    final parsedSources = rawSources is List
        ? [
            for (final e in rawSources)
              if (e is Map)
                SubscriptionSource.fromJson(Map<String, dynamic>.from(e)),
          ]
        : const <SubscriptionSource>[];
    final customHours = (json['customAutoUpdateHours'] as num?)?.toInt();
    final isAgg = json['isAggregated'] == true || parsedSources.isNotEmpty;
    return SubscriptionGroup(
      id: json['id']?.toString() ?? 'default',
      name: json['name']?.toString() ?? 'Default Group',
      url: json['url']?.toString(),
      userAgent: _resolveStoredUserAgent(json['userAgent']),
      profileMode: ProfileMode.fromString(json['profileMode']?.toString()),
      sortMode: NodeSortMode.fromString(json['sortMode']?.toString()),
      rawFormat: RawProfileFormat.fromString(json['rawFormat']?.toString()),
      rawContent: json['rawContent']?.toString(),
      selectedGroupOverrides: overrides,
      isAggregated: isAgg,
      sources: parsedSources,
      namingConfig: json['namingConfig'] is Map
          ? GroupNamingConfig.fromJson(
              Map<String, dynamic>.from(json['namingConfig'] as Map),
            )
          : (isAgg
              ? const GroupNamingConfig.aggregatedDefaults()
              : const GroupNamingConfig()),
      autoUpdateEnabled: json['autoUpdateEnabled'] is bool
          ? json['autoUpdateEnabled'] as bool
          : null,
      autoUpdateHours:
          customHours ?? ((json['autoUpdateHours'] as num?)?.toInt() ?? 24),
      customAutoUpdateHours: customHours?.clamp(1, 720),
      updateOnlyWhenConnected: json['updateOnlyWhenConnected'] is bool
          ? json['updateOnlyWhenConnected'] as bool
          : null,
      lastUpdatedAt: json['lastUpdatedAt'] != null
          ? DateTime.tryParse(json['lastUpdatedAt'].toString())
          : null,
      trafficInfo: json['trafficInfo'] is Map
          ? SubscriptionTrafficInfo.fromJson(
              Map<String, dynamic>.from(json['trafficInfo'] as Map),
            )
          : null,
      isPinned: json['isPinned'] == true,
      orderIndex: (json['orderIndex'] as num?)?.toInt() ?? 0,
    );
  }
}
