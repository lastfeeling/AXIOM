import 'package:flutter/material.dart';

enum CoreEngineType {
  singBox,
  xray,
  mihomo;

  String get displayName => switch (this) {
        CoreEngineType.singBox => 'sing-box (主力全协议内核)',
        CoreEngineType.xray => 'Xray-core (桌面扩展内核)',
        CoreEngineType.mihomo => 'Mihomo / Clash Meta (桌面扩展内核)',
      };

  static CoreEngineType fromString(String? value) {
    return CoreEngineType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => CoreEngineType.singBox,
    );
  }
}

enum InboundTakeoverMode {
  tun,
  systemProxy,
  proxyOnly;

  String get displayName => switch (this) {
        InboundTakeoverMode.tun => 'VPN / TUN 虚拟网卡',
        InboundTakeoverMode.systemProxy => '系统代理（HTTP/SOCKS）',
        InboundTakeoverMode.proxyOnly => '仅本地代理端口',
      };

  String get shortLabel => switch (this) {
        InboundTakeoverMode.tun => 'TUN 网卡',
        InboundTakeoverMode.systemProxy => '系统代理',
        InboundTakeoverMode.proxyOnly => '仅本地端口',
      };

  static InboundTakeoverMode fromString(String? value) {
    return InboundTakeoverMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => InboundTakeoverMode.tun,
    );
  }
}

enum TunStack {
  mixed,
  system,
  gvisor;

  String get singBoxValue => name;

  static TunStack fromString(String? value) {
    return TunStack.values.firstWhere(
      (e) => e.name == value,
      orElse: () => TunStack.mixed,
    );
  }
}

enum ThemePreference {
  system,
  light,
  dark;

  ThemeMode get themeMode => switch (this) {
        ThemePreference.system => ThemeMode.system,
        ThemePreference.light => ThemeMode.light,
        ThemePreference.dark => ThemeMode.dark,
      };

  String get displayName => switch (this) {
        ThemePreference.system => '跟随系统',
        ThemePreference.light => '浅色模式',
        ThemePreference.dark => '深色模式',
      };

  static ThemePreference fromString(String? value) {
    return ThemePreference.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ThemePreference.system,
    );
  }
}

class AppSettings {
  const AppSettings({
    this.activeCore = CoreEngineType.singBox,
    this.takeoverMode = InboundTakeoverMode.tun,
    this.mixedPort = 7890,
    this.clashApiPort = 9090,
    this.allowLan = false,
    this.tunStack = TunStack.gvisor,
    this.tunMtu = 1400,
    this.strictRoute = true,
    this.urlTestUrl = 'https://www.gstatic.com/generate_204',
    this.urlTestTimeoutMs = 5000,
    this.urlTestConcurrency = 12,
    this.themePreference = ThemePreference.system,
    this.liquidGlassEnabled = true,
    this.closeToTray = true,
    this.updateSubOnlyWhenConnected = false,
    this.autoUpdateSubscriptions = false,
    this.autoUpdateIntervalHours = 24,
    this.selectedGroupId = 'default',
    this.selectedNodeId,
    this.logLevel = 'info',
  });

  final CoreEngineType activeCore;
  final InboundTakeoverMode takeoverMode;
  final int mixedPort;
  final int clashApiPort;
  final bool allowLan;
  final TunStack tunStack;
  final int tunMtu;
  final bool strictRoute;
  final String urlTestUrl;
  final int urlTestTimeoutMs;
  final int urlTestConcurrency;
  final ThemePreference themePreference;
  final bool liquidGlassEnabled;
  final bool closeToTray;
  final bool updateSubOnlyWhenConnected;
  final bool autoUpdateSubscriptions;
  final int autoUpdateIntervalHours;
  final String selectedGroupId;
  final String? selectedNodeId;
  final String logLevel;

  AppSettings copyWith({
    CoreEngineType? activeCore,
    InboundTakeoverMode? takeoverMode,
    int? mixedPort,
    int? clashApiPort,
    bool? allowLan,
    TunStack? tunStack,
    int? tunMtu,
    bool? strictRoute,
    String? urlTestUrl,
    int? urlTestTimeoutMs,
    int? urlTestConcurrency,
    ThemePreference? themePreference,
    bool? liquidGlassEnabled,
    bool? closeToTray,
    bool? updateSubOnlyWhenConnected,
    bool? autoUpdateSubscriptions,
    int? autoUpdateIntervalHours,
    String? selectedGroupId,
    String? selectedNodeId,
    bool clearSelectedNode = false,
    String? logLevel,
  }) {
    return AppSettings(
      activeCore: activeCore ?? this.activeCore,
      takeoverMode: takeoverMode ?? this.takeoverMode,
      mixedPort: mixedPort ?? this.mixedPort,
      clashApiPort: clashApiPort ?? this.clashApiPort,
      allowLan: allowLan ?? this.allowLan,
      tunStack: tunStack ?? this.tunStack,
      tunMtu: tunMtu ?? this.tunMtu,
      strictRoute: strictRoute ?? this.strictRoute,
      urlTestUrl: urlTestUrl ?? this.urlTestUrl,
      urlTestTimeoutMs: urlTestTimeoutMs ?? this.urlTestTimeoutMs,
      urlTestConcurrency: urlTestConcurrency ?? this.urlTestConcurrency,
      themePreference: themePreference ?? this.themePreference,
      liquidGlassEnabled: liquidGlassEnabled ?? this.liquidGlassEnabled,
      closeToTray: closeToTray ?? this.closeToTray,
      updateSubOnlyWhenConnected:
          updateSubOnlyWhenConnected ?? this.updateSubOnlyWhenConnected,
      autoUpdateSubscriptions:
          autoUpdateSubscriptions ?? this.autoUpdateSubscriptions,
      autoUpdateIntervalHours:
          autoUpdateIntervalHours ?? this.autoUpdateIntervalHours,
      selectedGroupId: selectedGroupId ?? this.selectedGroupId,
      selectedNodeId:
          clearSelectedNode ? null : (selectedNodeId ?? this.selectedNodeId),
      logLevel: logLevel ?? this.logLevel,
    );
  }

  Map<String, dynamic> toJson() => {
        'activeCore': activeCore.name,
        'takeoverMode': takeoverMode.name,
        'mixedPort': mixedPort,
        'clashApiPort': clashApiPort,
        'allowLan': allowLan,
        'tunStack': tunStack.name,
        'tunMtu': tunMtu,
        'strictRoute': strictRoute,
        'urlTestUrl': urlTestUrl,
        'urlTestTimeoutMs': urlTestTimeoutMs,
        'urlTestConcurrency': urlTestConcurrency,
        'themePreference': themePreference.name,
        'liquidGlassEnabled': liquidGlassEnabled,
        'closeToTray': closeToTray,
        'updateSubOnlyWhenConnected': updateSubOnlyWhenConnected,
        'autoUpdateSubscriptions': autoUpdateSubscriptions,
        'autoUpdateIntervalHours': autoUpdateIntervalHours,
        'selectedGroupId': selectedGroupId,
        'selectedNodeId': selectedNodeId,
        'logLevel': logLevel,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      activeCore: CoreEngineType.fromString(json['activeCore']?.toString()),
      takeoverMode:
          InboundTakeoverMode.fromString(json['takeoverMode']?.toString()),
      mixedPort: (json['mixedPort'] as num?)?.toInt() ?? 7890,
      clashApiPort: (json['clashApiPort'] as num?)?.toInt() ?? 9090,
      allowLan: json['allowLan'] == true,
      tunStack: TunStack.fromString(json['tunStack']?.toString()),
      tunMtu: (json['tunMtu'] as num?)?.toInt() ?? 1400,
      strictRoute: json['strictRoute'] != false,
      urlTestUrl: json['urlTestUrl']?.toString() ??
          'https://www.gstatic.com/generate_204',
      urlTestTimeoutMs: (json['urlTestTimeoutMs'] as num?)?.toInt() ?? 5000,
      urlTestConcurrency: (json['urlTestConcurrency'] as num?)?.toInt() ?? 12,
      themePreference:
          ThemePreference.fromString(json['themePreference']?.toString()),
      liquidGlassEnabled: json['liquidGlassEnabled'] != false,
      closeToTray: json['closeToTray'] != false,
      updateSubOnlyWhenConnected: json['updateSubOnlyWhenConnected'] == true,
      autoUpdateSubscriptions: json['autoUpdateSubscriptions'] == true,
      autoUpdateIntervalHours:
          ((json['autoUpdateIntervalHours'] as num?)?.toInt() ?? 24)
              .clamp(1, 720),
      selectedGroupId: json['selectedGroupId']?.toString() ?? 'default',
      selectedNodeId: json['selectedNodeId']?.toString(),
      logLevel: json['logLevel']?.toString() ?? 'info',
    );
  }
}
