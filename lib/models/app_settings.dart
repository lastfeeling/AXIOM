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

/// Node selection strategy on Dashboard (Node List mode).
enum NodeSelectionMode {
  manual,
  auto,
  smart;

  String get shortLabel => switch (this) {
        NodeSelectionMode.manual => '手动',
        NodeSelectionMode.auto => '自动',
        NodeSelectionMode.smart => '智能',
      };

  static NodeSelectionMode fromString(String? value) {
    return NodeSelectionMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => NodeSelectionMode.manual,
    );
  }
}

/// Dashboard node list density & naming presentation.
/// - [standard]: 2-column compact grid with cleaned display names.
/// - [spacious]: 1-column full-width list showing raw untouched node names.
enum NodeListLayout {
  standard,
  spacious;

  String get shortLabel => switch (this) {
        NodeListLayout.standard => '标准',
        NodeListLayout.spacious => '宽松',
      };

  static NodeListLayout fromString(String? value) {
    return NodeListLayout.values.firstWhere(
      (e) => e.name == value,
      orElse: () => NodeListLayout.standard,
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
        ThemePreference.light => '浅色',
        ThemePreference.dark => '深色',
      };

  static ThemePreference fromString(String? value) {
    return ThemePreference.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ThemePreference.system,
    );
  }
}

/// FlClash-inspired 4-style color seeding (vivid / tinted / soft / monochrome).
enum ThemeColorStyle {
  vivid,
  tinted,
  soft,
  monochrome;

  String get displayName => switch (this) {
        ThemeColorStyle.vivid => '鲜明',
        ThemeColorStyle.tinted => '浅染',
        ThemeColorStyle.soft => '柔和',
        ThemeColorStyle.monochrome => '单色',
      };

  String get description => switch (this) {
        ThemeColorStyle.vivid => '保留纯正主题色，页面保持通透中性灰白',
        ThemeColorStyle.tinted => '保留纯正主题色，页面与卡片融入柔和同色微染',
        ThemeColorStyle.soft => '柔和色调点缀，降低视觉饱和度更耐看',
        ThemeColorStyle.monochrome => '黑白灰极简单色风格，专注信息层级',
      };

  static ThemeColorStyle fromString(String? value) {
    return ThemeColorStyle.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ThemeColorStyle.vivid,
    );
  }
}

/// FlClash-inspired 3-tier Liquid Glass rendering quality.
enum LiquidGlassMode {
  none,
  standard,
  ultra;

  String get displayName => switch (this) {
        LiquidGlassMode.none => '关闭',
        LiquidGlassMode.standard => '标准',
        LiquidGlassMode.ultra => '极致',
      };

  String get description => switch (this) {
        LiquidGlassMode.none => '纯色悬浮层级，零着色器开销更省电',
        LiquidGlassMode.standard => 'iOS 光学折射边缘与柔和磨砂，兼顾流畅与续航',
        LiquidGlassMode.ultra => '双层光学折射、棱镜边缘色散与自适应对比度',
      };

  static LiquidGlassMode fromString(String? value) {
    return LiquidGlassMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => LiquidGlassMode.ultra,
    );
  }
}

/// Curated iOS / FlClash default accent swatches.
const int kDefaultPrimaryColorValue = 0xFF007AFF;
const int kDefaultMixedPort = 10808;
const int kWinModAlt = 0x0001;
const int kWinModCtrl = 0x0002;
const int kWinModShift = 0x0004;
const int kDefaultHotkeyModifiers = kWinModCtrl | kWinModAlt;
const int kDefaultHotkeyVk = 0x41; // 'A'
const String kDefaultHotkeyLabel = 'Ctrl+Alt+A';
const List<int> kDefaultPrimaryColors = <int>[
  0xFF007AFF, // Classic Blue
  0xFFCB30E0, // Orchid Purple
  0xFFFF2D55, // Berry Pink
  0xFFFF383C, // Coral Red
  0xFFFF8D28, // Vibrant Orange
  0xFFFFCC00, // Amber Gold
  0xFF34C759, // Emerald Green
  0xFF8E8E93, // Graphite Gray
];

class AppSettings {
  const AppSettings({
    this.activeCore = CoreEngineType.singBox,
    this.takeoverMode = InboundTakeoverMode.tun,
    this.mixedPort = kDefaultMixedPort,
    this.portMigrated10808 = true,
    this.clashApiPort = 9090,
    this.allowLan = false,
    this.tunStack = TunStack.gvisor,
    this.tunMtu = 1400,
    this.strictRoute = true,
    this.urlTestUrl = 'https://www.gstatic.com/generate_204',
    this.urlTestTimeoutMs = 5000,
    this.urlTestConcurrency = 12,
    this.themePreference = ThemePreference.system,
    this.pureBlack = false,
    this.primaryColorValue = kDefaultPrimaryColorValue,
    this.customPrimaryColors = kDefaultPrimaryColors,
    this.colorStyle = ThemeColorStyle.vivid,
    this.liquidGlassMode = LiquidGlassMode.ultra,
    this.floatingNavBar = true,
    this.showNodeSource = true,
    this.customTextScaleEnabled = false,
    this.textScaleFactor = 1.0,
    bool? liquidGlassEnabled,
    this.closeToTray = true,
    this.hotkeyEnabled = true,
    this.hotkeyModifiers = kDefaultHotkeyModifiers,
    this.hotkeyVk = kDefaultHotkeyVk,
    this.hotkeyLabel = kDefaultHotkeyLabel,
    this.updateSubOnlyWhenConnected = false,
    this.autoUpdateSubscriptions = false,
    this.autoUpdateIntervalHours = 24,
    this.autoUpdateRulesets = false,
    this.selectedGroupId = 'default',
    this.selectedNodeId,
    this.nodeSelectionMode = NodeSelectionMode.manual,
    this.dashboardNodesCollapsed = false,
    this.nodeListLayout = NodeListLayout.standard,
    this.logLevel = 'info',
  }) : _legacyLiquidGlassOverride = liquidGlassEnabled;

  final CoreEngineType activeCore;
  final InboundTakeoverMode takeoverMode;
  final int mixedPort;
  final bool portMigrated10808;
  final int clashApiPort;
  final bool allowLan;
  final TunStack tunStack;
  final int tunMtu;
  final bool strictRoute;
  final String urlTestUrl;
  final int urlTestTimeoutMs;
  final int urlTestConcurrency;
  final ThemePreference themePreference;
  final bool pureBlack;
  final int primaryColorValue;
  final List<int> customPrimaryColors;
  final ThemeColorStyle colorStyle;
  final LiquidGlassMode liquidGlassMode;
  final bool floatingNavBar;
  final bool showNodeSource;
  final bool customTextScaleEnabled;
  final double textScaleFactor;
  final bool? _legacyLiquidGlassOverride;
  final bool closeToTray;
  final bool hotkeyEnabled;
  final int hotkeyModifiers;
  final int hotkeyVk;
  final String hotkeyLabel;
  final bool updateSubOnlyWhenConnected;
  final bool autoUpdateSubscriptions;
  final int autoUpdateIntervalHours;
  final bool autoUpdateRulesets;
  final String selectedGroupId;
  final String? selectedNodeId;
  final NodeSelectionMode nodeSelectionMode;
  final bool dashboardNodesCollapsed;
  final NodeListLayout nodeListLayout;
  final String logLevel;

  /// Effective Liquid Glass mode (honors legacy bool constructor override if passed).
  LiquidGlassMode get effectiveLiquidGlassMode {
    if (_legacyLiquidGlassOverride != null) {
      return _legacyLiquidGlassOverride
          ? (liquidGlassMode == LiquidGlassMode.none
              ? LiquidGlassMode.ultra
              : liquidGlassMode)
          : LiquidGlassMode.none;
    }
    return liquidGlassMode;
  }

  bool get liquidGlassEnabled =>
      effectiveLiquidGlassMode != LiquidGlassMode.none;

  Color get primaryColor => Color(primaryColorValue);

  AppSettings copyWith({
    CoreEngineType? activeCore,
    InboundTakeoverMode? takeoverMode,
    int? mixedPort,
    bool? portMigrated10808,
    int? clashApiPort,
    bool? allowLan,
    TunStack? tunStack,
    int? tunMtu,
    bool? strictRoute,
    String? urlTestUrl,
    int? urlTestTimeoutMs,
    int? urlTestConcurrency,
    ThemePreference? themePreference,
    bool? pureBlack,
    int? primaryColorValue,
    List<int>? customPrimaryColors,
    ThemeColorStyle? colorStyle,
    LiquidGlassMode? liquidGlassMode,
    bool? floatingNavBar,
    bool? showNodeSource,
    bool? customTextScaleEnabled,
    double? textScaleFactor,
    bool? liquidGlassEnabled,
    bool? closeToTray,
    bool? hotkeyEnabled,
    int? hotkeyModifiers,
    int? hotkeyVk,
    String? hotkeyLabel,
    bool? updateSubOnlyWhenConnected,
    bool? autoUpdateSubscriptions,
    int? autoUpdateIntervalHours,
    bool? autoUpdateRulesets,
    String? selectedGroupId,
    String? selectedNodeId,
    bool clearSelectedNode = false,
    NodeSelectionMode? nodeSelectionMode,
    bool? dashboardNodesCollapsed,
    NodeListLayout? nodeListLayout,
    String? logLevel,
  }) {
    final LiquidGlassMode nextGlassMode;
    if (liquidGlassMode != null) {
      nextGlassMode = liquidGlassMode;
    } else if (liquidGlassEnabled != null) {
      nextGlassMode = liquidGlassEnabled
          ? (effectiveLiquidGlassMode == LiquidGlassMode.none
              ? LiquidGlassMode.ultra
              : effectiveLiquidGlassMode)
          : LiquidGlassMode.none;
    } else {
      nextGlassMode = effectiveLiquidGlassMode;
    }

    return AppSettings(
      activeCore: activeCore ?? this.activeCore,
      takeoverMode: takeoverMode ?? this.takeoverMode,
      mixedPort: mixedPort ?? this.mixedPort,
      portMigrated10808: portMigrated10808 ?? this.portMigrated10808,
      clashApiPort: clashApiPort ?? this.clashApiPort,
      allowLan: allowLan ?? this.allowLan,
      tunStack: tunStack ?? this.tunStack,
      tunMtu: tunMtu ?? this.tunMtu,
      strictRoute: strictRoute ?? this.strictRoute,
      urlTestUrl: urlTestUrl ?? this.urlTestUrl,
      urlTestTimeoutMs: urlTestTimeoutMs ?? this.urlTestTimeoutMs,
      urlTestConcurrency: urlTestConcurrency ?? this.urlTestConcurrency,
      themePreference: themePreference ?? this.themePreference,
      pureBlack: pureBlack ?? this.pureBlack,
      primaryColorValue: primaryColorValue ?? this.primaryColorValue,
      customPrimaryColors: customPrimaryColors ?? this.customPrimaryColors,
      colorStyle: colorStyle ?? this.colorStyle,
      liquidGlassMode: nextGlassMode,
      floatingNavBar: floatingNavBar ?? this.floatingNavBar,
      showNodeSource: showNodeSource ?? this.showNodeSource,
      customTextScaleEnabled:
          customTextScaleEnabled ?? this.customTextScaleEnabled,
      textScaleFactor: (textScaleFactor ?? this.textScaleFactor)
          .clamp(0.8, 1.4)
          .toDouble(),
      closeToTray: closeToTray ?? this.closeToTray,
      hotkeyEnabled: hotkeyEnabled ?? this.hotkeyEnabled,
      hotkeyModifiers: hotkeyModifiers ?? this.hotkeyModifiers,
      hotkeyVk: hotkeyVk ?? this.hotkeyVk,
      hotkeyLabel: hotkeyLabel ?? this.hotkeyLabel,
      updateSubOnlyWhenConnected:
          updateSubOnlyWhenConnected ?? this.updateSubOnlyWhenConnected,
      autoUpdateSubscriptions:
          autoUpdateSubscriptions ?? this.autoUpdateSubscriptions,
      autoUpdateIntervalHours:
          autoUpdateIntervalHours ?? this.autoUpdateIntervalHours,
      autoUpdateRulesets: autoUpdateRulesets ?? this.autoUpdateRulesets,
      selectedGroupId: selectedGroupId ?? this.selectedGroupId,
      selectedNodeId:
          clearSelectedNode ? null : (selectedNodeId ?? this.selectedNodeId),
      nodeSelectionMode: nodeSelectionMode ?? this.nodeSelectionMode,
      dashboardNodesCollapsed:
          dashboardNodesCollapsed ?? this.dashboardNodesCollapsed,
      nodeListLayout: nodeListLayout ?? this.nodeListLayout,
      logLevel: logLevel ?? this.logLevel,
    );
  }

  Map<String, dynamic> toJson() => {
        'activeCore': activeCore.name,
        'takeoverMode': takeoverMode.name,
        'mixedPort': mixedPort,
        'portMigrated10808': portMigrated10808,
        'clashApiPort': clashApiPort,
        'allowLan': allowLan,
        'tunStack': tunStack.name,
        'tunMtu': tunMtu,
        'strictRoute': strictRoute,
        'urlTestUrl': urlTestUrl,
        'urlTestTimeoutMs': urlTestTimeoutMs,
        'urlTestConcurrency': urlTestConcurrency,
        'themePreference': themePreference.name,
        'pureBlack': pureBlack,
        'primaryColorValue': primaryColorValue,
        'customPrimaryColors': customPrimaryColors,
        'colorStyle': colorStyle.name,
        'liquidGlassMode': effectiveLiquidGlassMode.name,
        'liquidGlassEnabled': liquidGlassEnabled,
        'floatingNavBar': floatingNavBar,
        'showNodeSource': showNodeSource,
        'customTextScaleEnabled': customTextScaleEnabled,
        'textScaleFactor': textScaleFactor,
        'closeToTray': closeToTray,
        'hotkeyEnabled': hotkeyEnabled,
        'hotkeyModifiers': hotkeyModifiers,
        'hotkeyVk': hotkeyVk,
        'hotkeyLabel': hotkeyLabel,
        'updateSubOnlyWhenConnected': updateSubOnlyWhenConnected,
        'autoUpdateSubscriptions': autoUpdateSubscriptions,
        'autoUpdateIntervalHours': autoUpdateIntervalHours,
        'autoUpdateRulesets': autoUpdateRulesets,
        'selectedGroupId': selectedGroupId,
        'selectedNodeId': selectedNodeId,
        'nodeSelectionMode': nodeSelectionMode.name,
        'dashboardNodesCollapsed': dashboardNodesCollapsed,
        'nodeListLayout': nodeListLayout.name,
        'logLevel': logLevel,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawColors = json['customPrimaryColors'];
    final parsedColors = rawColors is List
        ? rawColors
            .whereType<num>()
            .map((e) => e.toInt())
            .toList()
        : kDefaultPrimaryColors;

    final LiquidGlassMode glassMode;
    if (json['liquidGlassMode'] != null) {
      glassMode =
          LiquidGlassMode.fromString(json['liquidGlassMode']?.toString());
    } else if (json['liquidGlassEnabled'] == false) {
      glassMode = LiquidGlassMode.none;
    } else {
      glassMode = LiquidGlassMode.ultra;
    }

    return AppSettings(
      activeCore: CoreEngineType.fromString(json['activeCore']?.toString()),
      takeoverMode:
          InboundTakeoverMode.fromString(json['takeoverMode']?.toString()),
      mixedPort: (json['mixedPort'] as num?)?.toInt() ?? kDefaultMixedPort,
      portMigrated10808: json['portMigrated10808'] == true,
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
      pureBlack: json['pureBlack'] == true,
      primaryColorValue: (json['primaryColorValue'] as num?)?.toInt() ??
          kDefaultPrimaryColorValue,
      customPrimaryColors:
          parsedColors.isNotEmpty ? parsedColors : kDefaultPrimaryColors,
      colorStyle: ThemeColorStyle.fromString(json['colorStyle']?.toString()),
      liquidGlassMode: glassMode,
      floatingNavBar: json['floatingNavBar'] != false,
      showNodeSource: json['showNodeSource'] != false,
      customTextScaleEnabled: json['customTextScaleEnabled'] == true,
      textScaleFactor: ((json['textScaleFactor'] as num?)?.toDouble() ?? 1.0)
          .clamp(0.8, 1.4)
          .toDouble(),
      closeToTray: json['closeToTray'] != false,
      hotkeyEnabled: json['hotkeyEnabled'] != false,
      hotkeyModifiers:
          (json['hotkeyModifiers'] as num?)?.toInt() ?? kDefaultHotkeyModifiers,
      hotkeyVk: (json['hotkeyVk'] as num?)?.toInt() ?? kDefaultHotkeyVk,
      hotkeyLabel:
          (json['hotkeyLabel']?.toString().trim().isNotEmpty == true)
              ? json['hotkeyLabel']!.toString().trim()
              : kDefaultHotkeyLabel,
      updateSubOnlyWhenConnected: json['updateSubOnlyWhenConnected'] == true,
      autoUpdateSubscriptions: json['autoUpdateSubscriptions'] == true,
      autoUpdateIntervalHours:
          ((json['autoUpdateIntervalHours'] as num?)?.toInt() ?? 24)
              .clamp(1, 720),
      autoUpdateRulesets: json['autoUpdateRulesets'] == true,
      selectedGroupId: json['selectedGroupId']?.toString() ?? 'default',
      selectedNodeId: json['selectedNodeId']?.toString(),
      nodeSelectionMode: json['nodeSelectionMode'] != null
          ? NodeSelectionMode.fromString(json['nodeSelectionMode']?.toString())
          : (json['selectedNodeId']?.toString() == '__auto_fastest__'
              ? NodeSelectionMode.auto
              : NodeSelectionMode.manual),
      dashboardNodesCollapsed: json['dashboardNodesCollapsed'] == true,
      nodeListLayout:
          NodeListLayout.fromString(json['nodeListLayout']?.toString()),
      logLevel: json['logLevel']?.toString() ?? 'info',
    );
  }
}
