import 'package:flutter/material.dart';

import '../core/clash_api/service_unlock_prober.dart';
import '../core/l10n/app_i18n.dart';
import 'tailscale_config.dart';

export '../core/l10n/app_i18n.dart' show AppLanguage;
export 'tailscale_config.dart';

enum CoreEngineType {
  singBox,
  xray,
  mihomo;

  String get displayName => switch (this) {
        CoreEngineType.singBox => tr('sing-box (Universal Core)'),
        CoreEngineType.xray => tr('Xray-core (Desktop Add-on)'),
        CoreEngineType.mihomo => tr('Mihomo / Clash Meta (Desktop Add-on)'),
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
        NodeSelectionMode.manual => tr('Manual'),
        NodeSelectionMode.auto => tr('Auto'),
        NodeSelectionMode.smart => tr('Smart'),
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
        NodeListLayout.standard => tr('Compact'),
        NodeListLayout.spacious => tr('Spacious'),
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
        InboundTakeoverMode.tun => tr('VPN / TUN Virtual Adapter'),
        InboundTakeoverMode.systemProxy => tr('System Proxy (HTTP/SOCKS)'),
        InboundTakeoverMode.proxyOnly => tr('Local Proxy Port Only'),
      };

  String get shortLabel => switch (this) {
        InboundTakeoverMode.tun => tr('TUN Adapter'),
        InboundTakeoverMode.systemProxy => tr('System Proxy'),
        InboundTakeoverMode.proxyOnly => tr('Port Only'),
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
        ThemePreference.system => tr('Follow System'),
        ThemePreference.light => tr('Light'),
        ThemePreference.dark => tr('Dark'),
      };

  static ThemePreference fromString(String? value) {
    return ThemePreference.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ThemePreference.system,
    );
  }
}

/// 4-style color seeding (`vivid` / `tinted` / `soft` / `monochrome`).
enum ThemeColorStyle {
  vivid,
  tinted,
  soft,
  monochrome;

  String get displayName => switch (this) {
        ThemeColorStyle.vivid => tr('Vivid'),
        ThemeColorStyle.tinted => tr('Tinted'),
        ThemeColorStyle.soft => tr('Soft'),
        ThemeColorStyle.monochrome => tr('Mono'),
      };

  String get description => switch (this) {
        ThemeColorStyle.vivid =>
          tr('Pure accent color paired with crisp neutral surfaces'),
        ThemeColorStyle.tinted =>
          tr('Subtle accent wash blended across pages and cards'),
        ThemeColorStyle.soft =>
          tr('Muted tonal saturation for calm long-session comfort'),
        ThemeColorStyle.monochrome =>
          tr('Minimalist grayscale palette focused on hierarchy'),
      };

  static ThemeColorStyle fromString(String? value) {
    return ThemeColorStyle.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ThemeColorStyle.vivid,
    );
  }
}

/// 3-tier Liquid Glass shader rendering quality.
enum LiquidGlassMode {
  none,
  standard,
  ultra;

  String get displayName => switch (this) {
        LiquidGlassMode.none => tr('Off'),
        LiquidGlassMode.standard => tr('Standard'),
        LiquidGlassMode.ultra => tr('Ultra'),
      };

  String get description => switch (this) {
        LiquidGlassMode.none =>
          tr('Solid elevated surfaces with zero GPU shader overhead'),
        LiquidGlassMode.standard =>
          tr('Optical edge refraction and frosted blur with balanced power'),
        LiquidGlassMode.ultra =>
          tr('Dual-pass optical refraction, chromatic dispersion, and adaptive contrast'),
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
    this.language = AppLanguage.en,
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
    this.autoCheckUpdates = false,
    this.ignoredUpdateVersion,
    this.selectedGroupId = 'default',
    this.connectionGroupId,
    this.selectedNodeId,
    this.nodeSelectionMode = NodeSelectionMode.manual,
    this.dashboardNodesCollapsed = false,
    this.nodeListLayout = NodeListLayout.standard,
    this.logLevel = 'info',
    this.unlockCheckServices = kDefaultUnlockServices,
    this.webdavUrl = '',
    this.webdavUsername = '',
    this.webdavPassword = '',
    this.webdavRemotePath = 'AXIOM/axiom_sync.json',
    this.webdavAutoSync = false,
    this.webdavLastSyncAt,
    this.tailscale = const TailscaleConfig(),
    this.smartAutoStopEnabled = false,
    this.smartAutoStopRules = '',
    this.smartAutoStopOnCellular = false,
    this.mcpEnabled = false,
    this.mcpPort = 31415,
    this.mcpAllowWrite = false,
    this.mcpBearerToken = '',
  }) : _legacyLiquidGlassOverride = liquidGlassEnabled;

  final AppLanguage language;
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
  final bool autoCheckUpdates;
  final String? ignoredUpdateVersion;
  final String selectedGroupId;
  final String? connectionGroupId;
  final String? selectedNodeId;
  final NodeSelectionMode nodeSelectionMode;
  final bool dashboardNodesCollapsed;
  final NodeListLayout nodeListLayout;
  final String logLevel;
  final List<String> unlockCheckServices;
  final String webdavUrl;
  final String webdavUsername;
  final String webdavPassword;
  final String webdavRemotePath;
  final bool webdavAutoSync;
  final DateTime? webdavLastSyncAt;
  final TailscaleConfig tailscale;
  final bool smartAutoStopEnabled;
  final String smartAutoStopRules;
  final bool smartAutoStopOnCellular;
  final bool mcpEnabled;
  final int mcpPort;
  final bool mcpAllowWrite;
  final String mcpBearerToken;

  bool get hasWebDavConfigured => webdavUrl.trim().isNotEmpty;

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
    AppLanguage? language,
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
    bool? autoCheckUpdates,
    String? ignoredUpdateVersion,
    bool clearIgnoredUpdateVersion = false,
    String? selectedGroupId,
    String? connectionGroupId,
    bool clearConnectionGroup = false,
    String? selectedNodeId,
    bool clearSelectedNode = false,
    NodeSelectionMode? nodeSelectionMode,
    bool? dashboardNodesCollapsed,
    NodeListLayout? nodeListLayout,
    String? logLevel,
    List<String>? unlockCheckServices,
    String? webdavUrl,
    String? webdavUsername,
    String? webdavPassword,
    String? webdavRemotePath,
    bool? webdavAutoSync,
    DateTime? webdavLastSyncAt,
    TailscaleConfig? tailscale,
    bool? smartAutoStopEnabled,
    String? smartAutoStopRules,
    bool? smartAutoStopOnCellular,
    bool? mcpEnabled,
    int? mcpPort,
    bool? mcpAllowWrite,
    String? mcpBearerToken,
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
      language: language ?? this.language,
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
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
      ignoredUpdateVersion: clearIgnoredUpdateVersion
          ? null
          : (ignoredUpdateVersion ?? this.ignoredUpdateVersion),
      selectedGroupId: selectedGroupId ?? this.selectedGroupId,
      connectionGroupId: clearConnectionGroup
          ? null
          : (connectionGroupId ?? this.connectionGroupId),
      selectedNodeId:
          clearSelectedNode ? null : (selectedNodeId ?? this.selectedNodeId),
      nodeSelectionMode: nodeSelectionMode ?? this.nodeSelectionMode,
      dashboardNodesCollapsed:
          dashboardNodesCollapsed ?? this.dashboardNodesCollapsed,
      nodeListLayout: nodeListLayout ?? this.nodeListLayout,
      logLevel: logLevel ?? this.logLevel,
      unlockCheckServices: unlockCheckServices ?? this.unlockCheckServices,
      webdavUrl: webdavUrl ?? this.webdavUrl,
      webdavUsername: webdavUsername ?? this.webdavUsername,
      webdavPassword: webdavPassword ?? this.webdavPassword,
      webdavRemotePath: webdavRemotePath ?? this.webdavRemotePath,
      webdavAutoSync: webdavAutoSync ?? this.webdavAutoSync,
      webdavLastSyncAt: webdavLastSyncAt ?? this.webdavLastSyncAt,
      tailscale: tailscale ?? this.tailscale,
      smartAutoStopEnabled: smartAutoStopEnabled ?? this.smartAutoStopEnabled,
      smartAutoStopRules: smartAutoStopRules ?? this.smartAutoStopRules,
      smartAutoStopOnCellular:
          smartAutoStopOnCellular ?? this.smartAutoStopOnCellular,
      mcpEnabled: mcpEnabled ?? this.mcpEnabled,
      mcpPort: (mcpPort ?? this.mcpPort).clamp(1024, 65535),
      mcpAllowWrite: mcpAllowWrite ?? this.mcpAllowWrite,
      mcpBearerToken: mcpBearerToken ?? this.mcpBearerToken,
    );
  }

  Map<String, dynamic> toJson() => {
        'language': language.name,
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
        'autoCheckUpdates': autoCheckUpdates,
        'ignoredUpdateVersion': ignoredUpdateVersion,
        'selectedGroupId': selectedGroupId,
        if (connectionGroupId != null) 'connectionGroupId': connectionGroupId,
        'selectedNodeId': selectedNodeId,
        'nodeSelectionMode': nodeSelectionMode.name,
        'dashboardNodesCollapsed': dashboardNodesCollapsed,
        'nodeListLayout': nodeListLayout.name,
        'logLevel': logLevel,
        'unlockCheckServices': unlockCheckServices,
        if (webdavUrl.isNotEmpty) 'webdavUrl': webdavUrl,
        if (webdavUsername.isNotEmpty) 'webdavUsername': webdavUsername,
        if (webdavPassword.isNotEmpty) 'webdavPassword': webdavPassword,
        if (webdavRemotePath != 'AXIOM/axiom_sync.json')
          'webdavRemotePath': webdavRemotePath,
        if (webdavAutoSync) 'webdavAutoSync': true,
        if (webdavLastSyncAt != null)
          'webdavLastSyncAt': webdavLastSyncAt!.toIso8601String(),
        if (!tailscale.isDefault) 'tailscale': tailscale.toJson(),
        if (smartAutoStopEnabled) 'smartAutoStopEnabled': true,
        if (smartAutoStopRules.isNotEmpty)
          'smartAutoStopRules': smartAutoStopRules,
        if (smartAutoStopOnCellular) 'smartAutoStopOnCellular': true,
        if (mcpEnabled) 'mcpEnabled': true,
        if (mcpPort != 31415) 'mcpPort': mcpPort,
        if (mcpAllowWrite) 'mcpAllowWrite': true,
        if (mcpBearerToken.isNotEmpty) 'mcpBearerToken': mcpBearerToken,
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
      language: AppLanguage.fromString(json['language']?.toString()),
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
      autoCheckUpdates: json['autoCheckUpdates'] == true,
      ignoredUpdateVersion: json['ignoredUpdateVersion']?.toString(),
      selectedGroupId: json['selectedGroupId']?.toString() ?? 'default',
      connectionGroupId: json['connectionGroupId']?.toString(),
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
      unlockCheckServices: json['unlockCheckServices'] is List
          ? (json['unlockCheckServices'] as List)
              .map((e) => e.toString().trim())
              .where((s) => UnlockServiceId.tryFromName(s) != null)
              .toList(growable: false)
          : kDefaultUnlockServices,
      webdavUrl: json['webdavUrl']?.toString() ?? '',
      webdavUsername: json['webdavUsername']?.toString() ?? '',
      webdavPassword: json['webdavPassword']?.toString() ?? '',
      webdavRemotePath:
          (json['webdavRemotePath']?.toString().trim().isNotEmpty == true)
              ? json['webdavRemotePath'].toString().trim()
              : 'AXIOM/axiom_sync.json',
      webdavAutoSync: json['webdavAutoSync'] == true,
      webdavLastSyncAt: json['webdavLastSyncAt'] != null
          ? DateTime.tryParse(json['webdavLastSyncAt'].toString())
          : null,
      tailscale: json['tailscale'] is Map
          ? TailscaleConfig.fromJson(
              Map<String, dynamic>.from(json['tailscale'] as Map),
            )
          : const TailscaleConfig(),
      smartAutoStopEnabled: json['smartAutoStopEnabled'] == true,
      smartAutoStopRules: json['smartAutoStopRules']?.toString() ?? '',
      smartAutoStopOnCellular: json['smartAutoStopOnCellular'] == true,
      mcpEnabled: json['mcpEnabled'] == true,
      mcpPort: ((json['mcpPort'] as num?)?.toInt() ?? 31415).clamp(1024, 65535),
      mcpAllowWrite: json['mcpAllowWrite'] == true,
      mcpBearerToken: json['mcpBearerToken']?.toString() ?? '',
    );
  }
}
