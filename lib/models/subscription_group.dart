enum ProfileMode {
  nodeList,
  fullProfile;

  String get displayName => switch (this) {
        ProfileMode.nodeList => '节点列表模式',
        ProfileMode.fullProfile => '完整配置档模式',
      };

  static ProfileMode fromString(String? value) {
    return value == 'fullProfile' ? ProfileMode.fullProfile : ProfileMode.nodeList;
  }
}

enum NodeSortMode {
  defaultOrder,
  latency,
  name;

  String get displayName => switch (this) {
        NodeSortMode.defaultOrder => '默认排序',
        NodeSortMode.latency => '按延迟排序',
        NodeSortMode.name => '按名称排序',
      };

  String get shortLabel => switch (this) {
        NodeSortMode.defaultOrder => '默认',
        NodeSortMode.latency => '按延迟',
        NodeSortMode.name => '按名称',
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
        RawProfileFormat.none => '无',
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

class SubscriptionGroup {
  const SubscriptionGroup({
    required this.id,
    required this.name,
    this.url,
    this.userAgent = 'clash.meta/v1.18.0',
    this.profileMode = ProfileMode.nodeList,
    this.sortMode = NodeSortMode.defaultOrder,
    this.rawFormat = RawProfileFormat.none,
    this.rawContent,
    this.selectedGroupOverrides = const {},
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

  /// Persisted user pre-selections for policy groups in Full Profile Mode:
  /// `{ "🤖 AI服务": "美国-01", "🚀 节点选择": "日本-02" }`.
  final Map<String, String> selectedGroupOverrides;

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

  bool get isRemote => url != null && url!.trim().isNotEmpty;
  bool get isFullProfile => profileMode == ProfileMode.fullProfile;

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
      autoUpdateEnabled: clearAutoUpdateEnabled
          ? null
          : (autoUpdateEnabled ?? this.autoUpdateEnabled),
      autoUpdateHours: nextCustomHours ?? (autoUpdateHours ?? this.autoUpdateHours),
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
    final customHours = (json['customAutoUpdateHours'] as num?)?.toInt();
    return SubscriptionGroup(
      id: json['id']?.toString() ?? 'default',
      name: json['name']?.toString() ?? '默认分组',
      url: json['url']?.toString(),
      userAgent: json['userAgent']?.toString() ?? 'clash.meta/v1.18.0',
      profileMode: ProfileMode.fromString(json['profileMode']?.toString()),
      sortMode: NodeSortMode.fromString(json['sortMode']?.toString()),
      rawFormat: RawProfileFormat.fromString(json['rawFormat']?.toString()),
      rawContent: json['rawContent']?.toString(),
      selectedGroupOverrides: overrides,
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
