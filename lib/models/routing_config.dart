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
        RoutingPreset.bypassLanAndCn => '绕过大陆',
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
  ipCidr,
  packageName,
  processName,
  geoSite,
  geoIp;

  String get displayName => switch (this) {
        RuleMatchType.domainSuffix => '域名后缀',
        RuleMatchType.domainKeyword => '域名关键字',
        RuleMatchType.domainFull => '完整域名',
        RuleMatchType.ipCidr => 'IP / CIDR',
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
        RuleActionType.proxy => '走主代理',
        RuleActionType.direct => '直连',
        RuleActionType.reject => '拦截',
        RuleActionType.specificNode => '指定节点/链路',
      };

  static RuleActionType fromString(String? value) {
    return RuleActionType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RuleActionType.proxy,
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
      targetNodeId: clearTargetNode ? null : (targetNodeId ?? this.targetNodeId),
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
    this.dnsMode = DnsMode.realIpSplit,
    this.adBlockEnabled = true,
    this.remoteDnsServer = '1.1.1.1',
    this.directDnsServer = '223.5.5.5',
    this.fakeIpIpv4Range = '198.18.0.0/15',
    this.fakeIpIpv6Range = 'fc00::/18',
    this.customRules = const [],
    this.perAppConfig = const PerAppConfig(),
    this.ipv6Enabled = false,
    this.sniffEnabled = true,
  });

  final RoutingPreset preset;
  final DnsMode dnsMode;
  final bool adBlockEnabled;
  final String remoteDnsServer;
  final String directDnsServer;
  final String fakeIpIpv4Range;
  final String fakeIpIpv6Range;
  final List<CustomRouteRule> customRules;
  final PerAppConfig perAppConfig;
  final bool ipv6Enabled;
  final bool sniffEnabled;

  RoutingAndDnsConfig copyWith({
    RoutingPreset? preset,
    DnsMode? dnsMode,
    bool? adBlockEnabled,
    String? remoteDnsServer,
    String? directDnsServer,
    String? fakeIpIpv4Range,
    String? fakeIpIpv6Range,
    List<CustomRouteRule>? customRules,
    PerAppConfig? perAppConfig,
    bool? ipv6Enabled,
    bool? sniffEnabled,
  }) {
    return RoutingAndDnsConfig(
      preset: preset ?? this.preset,
      dnsMode: dnsMode ?? this.dnsMode,
      adBlockEnabled: adBlockEnabled ?? this.adBlockEnabled,
      remoteDnsServer: remoteDnsServer ?? this.remoteDnsServer,
      directDnsServer: directDnsServer ?? this.directDnsServer,
      fakeIpIpv4Range: fakeIpIpv4Range ?? this.fakeIpIpv4Range,
      fakeIpIpv6Range: fakeIpIpv6Range ?? this.fakeIpIpv6Range,
      customRules: customRules ?? this.customRules,
      perAppConfig: perAppConfig ?? this.perAppConfig,
      ipv6Enabled: ipv6Enabled ?? this.ipv6Enabled,
      sniffEnabled: sniffEnabled ?? this.sniffEnabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'preset': preset.name,
        'dnsMode': dnsMode.name,
        'adBlockEnabled': adBlockEnabled,
        'remoteDnsServer': remoteDnsServer,
        'directDnsServer': directDnsServer,
        'fakeIpIpv4Range': fakeIpIpv4Range,
        'fakeIpIpv6Range': fakeIpIpv6Range,
        'customRules': customRules.map((e) => e.toJson()).toList(),
        'perAppConfig': perAppConfig.toJson(),
        'ipv6Enabled': ipv6Enabled,
        'sniffEnabled': sniffEnabled,
      };

  factory RoutingAndDnsConfig.fromJson(Map<String, dynamic> json) {
    final rawRules = json['customRules'];
    return RoutingAndDnsConfig(
      preset: RoutingPreset.fromString(json['preset']?.toString()),
      dnsMode: DnsMode.fromString(json['dnsMode']?.toString()),
      adBlockEnabled: json['adBlockEnabled'] != false,
      remoteDnsServer: json['remoteDnsServer']?.toString() ?? '1.1.1.1',
      directDnsServer: json['directDnsServer']?.toString() ?? '223.5.5.5',
      fakeIpIpv4Range: json['fakeIpIpv4Range']?.toString() ?? '198.18.0.0/15',
      fakeIpIpv6Range: json['fakeIpIpv6Range']?.toString() ?? 'fc00::/18',
      customRules: rawRules is List
          ? rawRules
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => CustomRouteRule.fromJson(Map<String, dynamic>.from(e)))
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
