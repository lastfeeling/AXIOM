import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/app/theme.dart';
import 'package:mifan/core/adapter/proxy_core_adapter.dart';
import 'package:mifan/core/clash_api/chain_diagnostics.dart';
import 'package:mifan/core/clash_api/clash_api_client.dart';
import 'package:mifan/core/clash_api/exit_ip_prober.dart';
import 'package:mifan/core/clash_api/smart_node_switcher.dart';
import 'package:mifan/core/compiler/full_clash_compiler.dart';
import 'package:mifan/core/compiler/singbox_config_compiler.dart';
import 'package:mifan/core/l10n/app_i18n.dart';
import 'package:mifan/core/parser/deep_link_parser.dart';
import 'package:mifan/core/parser/node_display_cleaner.dart';
import 'package:mifan/core/parser/node_rename_engine.dart';
import 'package:mifan/core/parser/profile_structure_parser.dart';
import 'package:mifan/core/parser/subscription_parser.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/core/storage/ruleset_manager.dart';
import 'package:mifan/features/chain_proxy/chain_proxy_screen.dart';
import 'package:mifan/features/dashboard/dashboard_screen.dart';
import 'package:mifan/features/routing_dns/routing_dns_screen.dart';
import 'package:mifan/features/settings/settings_subscreens.dart';
import 'package:mifan/features/subscriptions/subscriptions_screen.dart';
import 'package:mifan/main.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';
import 'package:mifan/models/telemetry.dart';
import 'package:mifan/ui/axiom_launch_actuator.dart';
import 'package:mifan/ui/icons/country_flag_icon.dart';
import 'package:mifan/ui/icons/service_brand_icons.dart';
import 'package:mifan/ui/liquid_glass/droplet_nav_bar.dart';
import 'package:mifan/ui/local_profile_import.dart';

const _sampleClashYaml = '''
proxies:
  - name: "JP-01"
    type: trojan
    server: jp.example.com
    port: 443
    password: secret
    sni: jp.example.com
  - name: "US-01"
    type: ss
    server: us.example.com
    port: 8388
    cipher: aes-256-gcm
    password: sspw
proxy-groups:
  - name: "Node Select"
    type: select
    proxies:
      - JP-01
      - US-01
  - name: "AI Dedicated"
    type: select
    proxies:
      - US-01
      - JP-01
rules:
  - DOMAIN-SUFFIX,openai.com,AI Dedicated
  - GEOIP,CN,DIRECT
  - MATCH,Node Select
''';

class _TestAppStateNotifier extends AppStateNotifier {
  _TestAppStateNotifier([this._customSnapshot]);

  final AppDataSnapshot? _customSnapshot;

  @override
  AppUiState build() {
    if (_customSnapshot != null) {
      return AppUiState(
        data: _customSnapshot,
        initialized: true,
      );
    }
    const sampleNode = ProxyNode(
      id: 'demo1',
      groupId: 'default',
      name: 'JP-Tokyo-REALITY',
      protocol: ProxyProtocol.vless,
      server: 'jp.example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
      tls: TlsSecurityType.reality,
      latencyMs: 68,
    );
    const fullGroup = SubscriptionGroup(
      id: 'clash_full',
      name: 'Enterprise Profile',
      profileMode: ProfileMode.fullProfile,
      rawFormat: RawProfileFormat.clashYaml,
      rawContent: _sampleClashYaml,
    );
    final init = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(id: 'default', name: 'Default Group'),
        fullGroup,
      ],
      nodes: const [sampleNode],
      settings: const AppSettings(
        selectedGroupId: 'default',
        selectedNodeId: 'demo1',
        liquidGlassEnabled: true,
      ),
    );
    return AppUiState(
      data: init,
      initialized: true,
    );
  }

  @override
  Future<void> initialize() async {}
}

void main() {
  setUp(() {
    AppI18n.setLanguage(AppLanguage.en);
  });

  testWidgets(
      'renders Liquid Glass droplet bar, offline Full Profile groups/rules, and Liquid Glass toggle',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(_TestAppStateNotifier.new),
        ],
        child: const MifanApp(),
      ),
    );
    await tester.pumpAndSettle();

    // 1. AXIOM branding + Liquid Glass Droplet Nav Bar + Unified Grid
    expect(find.text('AXIOM'), findsOneWidget);
    expect(find.byType(DropletLiquidGlassNavBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('JP-Tokyo-REALITY'), findsAtLeastNWidgets(1));

    // 2. While active group is Node List ('Default Group'), Routing tab shows built-in rules
    final routeTabCenter = tester.getCenter(find.text('Routing'));
    final gesture = await tester.startGesture(routeTabCenter);
    await tester.pump(const Duration(milliseconds: 80));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('Custom Rules'), findsOneWidget);
    expect(find.text('DNS & Sniffing'), findsOneWidget);
    expect(find.text('Rule Sets'), findsOneWidget);
    final routingScroll = find
        .descendant(
          of: find.byType(RoutingDnsScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Ad & Tracker Block'),
      220,
      scrollable: routingScroll,
    );
    expect(find.text('Ad & Tracker Block'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('AI Services'),
      220,
      scrollable: routingScroll,
    );
    expect(find.text('AI Services'), findsOneWidget);

    // 3. Return to Nodes -> open compact GroupPickerSheet -> switch to Full Profile ('Enterprise Profile')
    await tester.tap(find.text('Nodes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default Group'));
    await tester.pumpAndSettle();
    expect(find.text('Switch Group (2)'), findsOneWidget);
    await tester.tap(find.text('Enterprise Profile').last);
    await tester.pumpAndSettle();
    expect(find.text('Node Select'), findsOneWidget);
    expect(find.text('AI Dedicated'), findsOneWidget);

    // Pre-select US-01 offline inside Node Select
    await tester.tap(find.text('US-01').first);
    await tester.pumpAndSettle();

    // 4. Mode-aware Routing tab now automatically shows Full Profile rules!
    await tester.tap(find.text('Routing'));
    await tester.pumpAndSettle();
    expect(find.text('openai.com'), findsOneWidget);

    // 5. Switch to Profiles tab
    await tester.tap(find.text('Profiles'));
    await tester.pumpAndSettle();
    expect(find.text('Add Profile'), findsOneWidget);

    // 6. Switch to Settings and verify FlClash deduplicated grouped rows + Resources
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Monitor'), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Network & Inbound'), findsOneWidget);
    expect(find.text('Core & Rules'), findsOneWidget);
    expect(find.text('Resources'), findsOneWidget);
    expect(find.text('Backup & Restore'), findsOneWidget);
    expect(find.text('About'), findsOneWidget);
    expect(find.text('Liquid Glass UI'), findsNothing);
  });

  test('FullClashProfileCompiler & SingBoxConfigCompiler enforce Telegram CIDRs, auto_detect_interface, gvisor, local DNS and safe Android MTU', () {
    const clashWithRuleSet = '''
proxies:
  - name: "HK-01"
    type: trojan
    server: hk.example.com
    port: 443
    password: pw
proxy-groups:
  - name: "Proxy"
    type: select
    proxies: [HK-01]
  - name: "Telegram"
    type: select
    proxies: [HK-01]
rules:
  - RULE-SET,telegramcidr,Telegram
  - MATCH,DIRECT
''';
    final compiled = FullClashProfileCompiler.compile(
      yamlText: clashWithRuleSet,
      routing: const RoutingAndDnsConfig(ipv6Enabled: false),
      settings: const AppSettings(tunMtu: 9000),
      rulesetPaths: const RulesetPaths(),
      clashSecret: 'sec',
      includeTun: true,
      isAndroid: true,
    );
    final inbounds = compiled.configMap['inbounds'] as List<dynamic>;
    final tun = inbounds.firstWhere(
      (e) => (e as Map<String, dynamic>)['type'] == 'tun',
    ) as Map<String, dynamic>;
    // Legacy 9000 MTU must be clamped to 1400 on Android, gvisor stack, and IPv4-only TUN when ipv6Enabled=false
    // (avoiding fake IPv6 routes on IPv4-only Wi-Fi that break HTTPDNS CDN apps like Douyin).
    expect(tun['mtu'], 1400);
    expect(tun['stack'], 'gvisor');
    expect((tun['address'] as List<dynamic>), equals(['172.19.0.1/30']));

    final compiledV6 = FullClashProfileCompiler.compile(
      yamlText: clashWithRuleSet,
      routing: const RoutingAndDnsConfig(ipv6Enabled: true),
      settings: const AppSettings(tunMtu: 1400),
      rulesetPaths: const RulesetPaths(),
      clashSecret: 'sec',
      includeTun: true,
      isAndroid: true,
    );
    final tunV6 = (compiledV6.configMap['inbounds'] as List<dynamic>)
        .firstWhere((e) => (e as Map<String, dynamic>)['type'] == 'tun')
        as Map<String, dynamic>;
    expect(
      (tunV6['address'] as List<dynamic>),
      contains('fdfe:dcba:9876::1/126'),
    );

    final route = compiled.configMap['route'] as Map<String, dynamic>;
    expect(route['auto_detect_interface'], isTrue);

    final dnsServers =
        (compiled.configMap['dns'] as Map<String, dynamic>)['servers']
            as List<dynamic>;
    expect(
      (dnsServers.first as Map<String, dynamic>)['type'],
      'local',
    );

    final rules = route['rules'] as List<dynamic>;
    final tgRule = rules.whereType<Map<String, dynamic>>().firstWhere(
      (r) =>
          r['ip_cidr'] != null &&
          (r['ip_cidr'] as List<dynamic>).contains('149.154.160.0/20'),
    );
    expect(tgRule['outbound'], 'Telegram');
  });

  testWidgets('adapts to Desktop Glass Sidebar on wide screens', (tester) async {
    tester.view.physicalSize = const Size(1180, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(_TestAppStateNotifier.new),
        ],
        child: const MifanApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DropletLiquidGlassNavBar), findsNothing);
    expect(find.byType(AxiomLaunchActuator), findsOneWidget);
    expect(find.text('Connect'), findsNothing);
    expect(find.text('Disconnect'), findsNothing);
    expect(find.text('System'), findsAtLeastNWidgets(1));
    expect(find.text('TUN'), findsAtLeastNWidgets(1));
    expect(find.text('Port'), findsAtLeastNWidgets(1));
    expect(find.text('127.0.0.1:10808'), findsOneWidget);
  });

  testWidgets(
      'AxiomLaunchActuator renders zero-text 52dp desktop / 58dp mobile and animates connect/disconnect cleanly',
      (tester) async {
    var connected = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: MifanTheme.light(),
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AxiomLaunchActuator(
                    isConnected: connected,
                    isBusy: false,
                    isMobile: false,
                    onToggle: () => setState(() => connected = !connected),
                  ),
                  const SizedBox(height: 16),
                  AxiomLaunchActuator(
                    isConnected: connected,
                    isBusy: false,
                    isMobile: true,
                    onToggle: () => setState(() => connected = !connected),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final actuators = find.byType(AxiomLaunchActuator);
    expect(actuators, findsNWidgets(2));
    expect(find.descendant(of: actuators.first, matching: find.byType(Text)), findsNothing);
    expect(tester.getSize(actuators.first), const Size(52, 52));
    expect(tester.getSize(actuators.last), const Size(58, 58));

    // Tap to connect and pump through mid-morph + active sonar frames
    await tester.tap(actuators.first);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 420));
    await tester.pump(const Duration(milliseconds: 800));
    expect(connected, isTrue);

    // Tap again to disconnect and verify clean settle with zero lingering tickers
    await tester.tap(actuators.last);
    await tester.pumpAndSettle();
    expect(connected, isFalse);
  });

  test('AppRepository persists liquidGlassEnabled, selectedGroupOverrides, and per-group update policies', () async {
    final tmp = Directory.systemTemp.createTempSync('mifan_repo_test_');
    try {
      final repo = AppRepository(storageDir: tmp);
      final snap = AppDataSnapshot.initial().copyWith(
        groups: const [
          SubscriptionGroup(
            id: 'g1',
            name: 'Full',
            url: 'https://example.com/sub',
            profileMode: ProfileMode.fullProfile,
            selectedGroupOverrides: {'AI': 'US-01'},
            autoUpdateEnabled: true,
            customAutoUpdateHours: 6,
            updateOnlyWhenConnected: true,
          ),
        ],
        settings: const AppSettings(
          liquidGlassEnabled: false,
          updateSubOnlyWhenConnected: true,
          autoUpdateSubscriptions: true,
          autoUpdateIntervalHours: 12,
        ),
      );
      await repo.save(snap);
      final restored = await repo.load();
      expect(restored.settings.liquidGlassEnabled, isFalse);
      expect(restored.settings.updateSubOnlyWhenConnected, isTrue);
      expect(restored.settings.autoUpdateSubscriptions, isTrue);
      expect(restored.settings.autoUpdateIntervalHours, 12);
      expect(restored.groups.first.selectedGroupOverrides['AI'], 'US-01');
      expect(restored.groups.first.autoUpdateEnabled, isTrue);
      expect(restored.groups.first.customAutoUpdateHours, 6);
      expect(restored.groups.first.updateOnlyWhenConnected, isTrue);
      expect(
        restored.groups.first.effectiveAutoUpdateHours(
          globalDefaultHours: restored.settings.autoUpdateIntervalHours,
        ),
        6,
      );
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('Per-group NodeSortMode sorts non-destructively by latency, name, and restores default order', () {
    const nodes = [
      ProxyNode(
        id: 'n1',
        groupId: 'g1',
        name: 'Charlie-Timeout',
        protocol: ProxyProtocol.vless,
        server: 'c.example.com',
        port: 443,
        latencyMs: -1,
      ),
      ProxyNode(
        id: 'n2',
        groupId: 'g1',
        name: 'Alpha-Slow',
        protocol: ProxyProtocol.vless,
        server: 'a.example.com',
        port: 443,
        latencyMs: 210,
      ),
      ProxyNode(
        id: 'n3',
        groupId: 'g1',
        name: 'Bravo-Fast',
        protocol: ProxyProtocol.vless,
        server: 'b.example.com',
        port: 443,
        latencyMs: 58,
      ),
      ProxyNode(
        id: 'n4',
        groupId: 'g1',
        name: 'Delta-Untested',
        protocol: ProxyProtocol.vless,
        server: 'd.example.com',
        port: 443,
      ),
    ];

    AppUiState buildState(NodeSortMode mode) => AppUiState(
          data: AppDataSnapshot.initial().copyWith(
            groups: [
              SubscriptionGroup(id: 'g1', name: 'TestGroup', sortMode: mode),
            ],
            nodes: nodes,
          ),
        );

    // 1. Latency sort: 58ms -> 210ms -> untested -> timeout (-1)
    final byLatency =
        buildState(NodeSortMode.latency).nodesForGroup('g1').map((n) => n.id).toList();
    expect(byLatency, ['n3', 'n2', 'n4', 'n1']);

    // 2. Name sort: Alpha -> Bravo -> Charlie -> Delta
    final byName =
        buildState(NodeSortMode.name).nodesForGroup('g1').map((n) => n.id).toList();
    expect(byName, ['n2', 'n3', 'n1', 'n4']);

    // 3. Default sort: exact original order n1 -> n2 -> n3 -> n4 preserved!
    final st = buildState(NodeSortMode.defaultOrder);
    final byDefault = st.nodesForGroup('g1');
    expect(byDefault.map((n) => n.id).toList(), ['n1', 'n2', 'n3', 'n4']);
    // Repeated calls on the same snapshot return the exact memoized list instance
    expect(identical(byDefault, st.nodesForGroup('g1')), isTrue);
  });

  test('ProfileStructureParser memoizes parsed YAML and AppRepository recovers from .bak on corruption', () async {
    const grp = SubscriptionGroup(
      id: 'memo_grp',
      name: 'Memo',
      profileMode: ProfileMode.fullProfile,
      rawFormat: RawProfileFormat.clashYaml,
      rawContent: _sampleClashYaml,
    );
    final firstParse = ProfileStructureParser.parse(grp);
    final secondParse = ProfileStructureParser.parse(grp);
    expect(identical(firstParse, secondParse), isTrue);

    final tmp = Directory.systemTemp.createTempSync('mifan_bak_test_');
    try {
      final repo = AppRepository(storageDir: tmp);
      final snap1 = AppDataSnapshot.initial().copyWith(
        groups: const [SubscriptionGroup(id: 'saved_g', name: 'SavedGroup')],
      );
      await repo.save(snap1);
      // Save a second time so .bak holds a valid backup copy
      final snap2 = snap1.copyWith(
        settings: const AppSettings(mixedPort: 17890),
      );
      await repo.save(snap2);

      // Simulate mid-crash truncated primary store file -> must recover from .bak without losing data!
      final primaryFile =
          File('${tmp.path}${Platform.pathSeparator}mifan_store.json');
      await primaryFile.writeAsString('{corrupt_json');

      final recovered = await repo.load();
      expect(recovered.groups.first.id, 'saved_g');
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  testWidgets('Full Profile policy group renders uniform 2-column grid tiles with zero overflow', (tester) async {
    tester.view.physicalSize = const Size(392, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const shortName = 'JP-Edge-02';
    const longName =
        'HK-A10-Global-Transit-Ultra-Long-Enterprise-Backbone-Test-Node-01';
    const yamlWithLongNode = '''
proxies:
  - name: "$shortName"
    type: vless
    server: jp.example.com
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
  - name: "$longName"
    type: anytls
    server: hk.example.com
    port: 443
    password: secret
proxy-groups:
  - name: "Manual Select"
    type: select
    proxies:
      - $shortName
      - $longName
rules:
  - MATCH,Manual Select
''';

    final snap = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(
          id: 'g_long',
          name: 'LongSub',
          profileMode: ProfileMode.fullProfile,
          rawFormat: RawProfileFormat.clashYaml,
          rawContent: yamlWithLongNode,
        ),
      ],
      nodes: const [
        ProxyNode(
          id: 'n_short',
          groupId: 'g_long',
          name: shortName,
          protocol: ProxyProtocol.vless,
          server: 'jp.example.com',
          port: 443,
          uuid: '11111111-2222-3333-4444-555555555555',
          latencyMs: 132,
        ),
        ProxyNode(
          id: 'n_long',
          groupId: 'g_long',
          name: longName,
          protocol: ProxyProtocol.anytls,
          server: 'hk.example.com',
          port: 443,
          password: 'secret',
          latencyMs: 148,
        ),
      ],
      settings: const AppSettings(
        selectedGroupId: 'g_long',
        selectedNodeId: 'n_short',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => _TestAppStateNotifier(snap)),
        ],
        child: const MifanApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final shortDelay = find.text('132ms');
    final longDelay = find.text('148ms');
    expect(shortDelay, findsOneWidget);
    expect(longDelay, findsOneWidget);

    final shortTile = find.ancestor(
      of: shortDelay,
      matching: find.byType(InkWell),
    );
    final longTile = find.ancestor(
      of: longDelay,
      matching: find.byType(InkWell),
    );
    final shortRect = tester.getRect(shortTile.first);
    final longRect = tester.getRect(longTile.first);
    final longDelayRect = tester.getRect(longDelay);

    // Uniform 2-column grid: identical width, identical height, same row Y, latency strictly inside tile!
    expect(shortRect.width, closeTo(longRect.width, 0.5));
    expect(shortRect.height, closeTo(longRect.height, 0.5));
    expect(shortRect.top, closeTo(longRect.top, 0.5));
    expect(longDelayRect.right, lessThanOrEqualTo(longRect.right));
  });

  testWidgets(
      'FlClash-style ThemeScreen switches styles, Pure Black OLED, 3-tier Liquid Glass, docked nav bar, and opens 3-tab palette',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(_TestAppStateNotifier.new),
        ],
        child: const MifanApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Navigate to Settings -> Appearance
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    // Open Network & Inbound sub-screen & verify minimalist grouped rows
    await tester.tap(find.text('Network & Inbound'));
    await tester.pumpAndSettle();
    expect(find.text('Traffic Takeover'), findsOneWidget);
    expect(find.text('Mixed Port'), findsOneWidget);
    expect(find.text('Stack'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    // Open Appearance screen
    expect(find.text('Appearance'), findsOneWidget);
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    // Verify ThemeScreen sections render cleanly
    expect(find.text('Theme Mode'), findsOneWidget);

    // Toggle Pure Black
    final pureBlack = find.text('Pure Black');
    await tester.scrollUntilVisible(pureBlack, 240);
    await tester.tap(pureBlack);
    await tester.pumpAndSettle();

    // Open 3-tab Custom Color Picker sheet via '+' tooltip button
    final addColorBtn = find.byTooltip('Custom Accent Color');
    await tester.scrollUntilVisible(addColorBtn, 240);
    await tester.tap(addColorBtn);
    await tester.pumpAndSettle();
    expect(find.text('Custom Color'), findsOneWidget);
    expect(find.text('Grid'), findsOneWidget);
    expect(find.text('Spectrum'), findsOneWidget);
    expect(find.text('Sliders'), findsOneWidget);

    await tester.tap(find.text('Spectrum'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sliders'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    // Switch color style to Tinted
    final tinted = find.text('Tinted');
    await tester.scrollUntilVisible(tinted, 240);
    await tester.tap(tinted);
    await tester.pumpAndSettle();

    // Switch Liquid Glass to Standard and Navigation bar to Docked
    final standardGlass = find.text('Standard').last;
    await tester.scrollUntilVisible(standardGlass, 240);
    await tester.tap(standardGlass);
    await tester.pumpAndSettle();

    final dockedBar = find.text('Docked');
    await tester.scrollUntilVisible(dockedBar, 240);
    await tester.tap(dockedBar);
    await tester.pumpAndSettle();

    // Navigate back to shell -> docked bar renders cleanly without errors
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('AppSettings JSON persists full FlClash theme customization fields', () {
    const custom = AppSettings(
      themePreference: ThemePreference.dark,
      pureBlack: true,
      primaryColorValue: 0xFFFF2D55,
      customPrimaryColors: [0xFF007AFF, 0xFFFF2D55],
      colorStyle: ThemeColorStyle.tinted,
      liquidGlassMode: LiquidGlassMode.standard,
      floatingNavBar: false,
      customTextScaleEnabled: true,
      textScaleFactor: 1.15,
    );
    final restored = AppSettings.fromJson(custom.toJson());
    expect(restored.themePreference, ThemePreference.dark);
    expect(restored.pureBlack, isTrue);
    expect(restored.primaryColorValue, 0xFFFF2D55);
    expect(restored.customPrimaryColors, [0xFF007AFF, 0xFFFF2D55]);
    expect(restored.colorStyle, ThemeColorStyle.tinted);
    expect(restored.effectiveLiquidGlassMode, LiquidGlassMode.standard);
    expect(restored.liquidGlassEnabled, isTrue);
    expect(restored.floatingNavBar, isFalse);
    expect(restored.customTextScaleEnabled, isTrue);
    expect(restored.textScaleFactor, closeTo(1.15, 0.0001));

    // Verify exact picked accent color (e.g. #FA7299) is preserved in vivid & tinted styles!
    const sakuraPink = Color(0xFFFA7299);
    expect(
      MifanTheme.buildColorScheme(
        seedColor: sakuraPink,
        brightness: Brightness.light,
        style: ThemeColorStyle.vivid,
      ).primary,
      sakuraPink,
    );
    expect(
      MifanTheme.buildColorScheme(
        seedColor: sakuraPink,
        brightness: Brightness.dark,
        style: ThemeColorStyle.tinted,
      ).primary,
      sakuraPink,
    );
  });

  testWidgets(
      'ChainProxyScreen creates new standalone chained node in chosen target group (auto & custom named) without mutating sources',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final snap = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(id: 'default', name: 'Default Group'),
        SubscriptionGroup(
          id: 'clash_full',
          name: 'Enterprise Profile',
          profileMode: ProfileMode.fullProfile,
          rawFormat: RawProfileFormat.clashYaml,
          rawContent: _sampleClashYaml,
        ),
      ],
      nodes: const [
        ProxyNode(
          id: 'relay_1',
          groupId: 'default',
          name: 'HK-Relay-01',
          protocol: ProxyProtocol.vless,
          server: 'hk.example.com',
          port: 443,
          uuid: '11111111-2222-3333-4444-555555555555',
        ),
        ProxyNode(
          id: 'land_1',
          groupId: 'default',
          name: 'US-Exit-01',
          protocol: ProxyProtocol.socks,
          server: 'us.example.com',
          port: 1080,
        ),
      ],
      settings: const AppSettings(
        selectedGroupId: 'default',
        selectedNodeId: 'relay_1',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => _TestAppStateNotifier(snap)),
        ],
        child: const MifanApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Open Routing -> Chain Proxy (allows picking target group!)
    await tester.tap(find.text('Routing'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chain Proxy'));
    await tester.pumpAndSettle();

    expect(find.text('Target Group'), findsOneWidget);

    // Choose target group = Enterprise Profile
    await tester.tap(find.text('Default Group'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enterprise Profile').last);
    await tester.pumpAndSettle();

    // Pick relay = HK-Relay-01
    await tester.tap(find.text('Relay Node'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('HK-Relay-01').last);
    await tester.pumpAndSettle();

    // Pick landing = US-Exit-01
    await tester.tap(find.text('Exit Node'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('US-Exit-01').last);
    await tester.pumpAndSettle();

    // Enter custom name & add new chained node
    await tester.enterText(find.byType(TextField), 'HK-to-US-Chain');
    await tester.tap(find.text('Add Chained Node'));
    await tester.pumpAndSettle();

    // Verify chained node created in Enterprise Profile and click Select
    expect(find.text('HK-to-US-Chain'), findsOneWidget);
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();

    // Navigate back to Nodes tab -> HK-to-US-Chain is visible right inside the Full Profile policy group!
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nodes'));
    await tester.pumpAndSettle();

    expect(find.text('HK-to-US-Chain'), findsAtLeastNWidgets(1));
  });

  testWidgets(
      'Hides empty default group, shows unified 2-column grid with Auto Fastest, and supports pinning in Subscriptions',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final snap = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(id: 'default', name: 'Default Group'),
        SubscriptionGroup(
          id: 'sub_a',
          name: 'Secondary Edge',
          url: 'https://example.com/sub-a',
        ),
        SubscriptionGroup(
          id: 'sub_b',
          name: 'Primary Cluster',
          url: 'https://example.com/sub-b',
          isPinned: true,
        ),
      ],
      nodes: const [
        ProxyNode(
          id: 'n1',
          groupId: 'sub_b',
          name: 'Hong Kong 01',
          protocol: ProxyProtocol.vless,
          server: 'hk1.example.com',
          port: 443,
          uuid: '11111111-2222-3333-4444-555555555555',
          latencyMs: 65,
        ),
        ProxyNode(
          id: 'n2',
          groupId: 'sub_b',
          name: 'Japan 01',
          protocol: ProxyProtocol.anytls,
          server: 'jp1.example.com',
          port: 443,
          password: 'pw',
          latencyMs: 92,
        ),
      ],
      // Deliberately starts pointed at empty 'default' -> must auto-fallback to pinned 'Primary Cluster'!
      settings: const AppSettings(selectedGroupId: 'default'),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => _TestAppStateNotifier(snap)),
        ],
        child: const MifanApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Empty 'Default Group' is hidden; pinned 'Primary Cluster' is active with regional sections + top Mode bar!
    expect(find.text('Default Group'), findsNothing);
    expect(find.text('Primary Cluster'), findsAtLeastNWidgets(1));
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('Hong Kong 01'), findsAtLeastNWidgets(1));
    expect(find.text('Japan 01'), findsOneWidget);

    // Tap Auto in top Selection Mode bar -> Hero card reflects Auto (Lowest Latency)
    await tester.tap(find.text('Auto'));
    await tester.pumpAndSettle();
    expect(find.text('Auto (Lowest Latency)'), findsOneWidget);
  });

  test('Default mixed proxy port is 10808 and legacy 7890 JSON flags one-time migration', () {
    const fresh = AppSettings();
    expect(fresh.mixedPort, 10808);
    expect(fresh.portMigrated10808, isTrue);

    final legacyJson = <String, dynamic>{
      'mixedPort': 7890,
      'allowLan': false,
    };
    final legacyLoaded = AppSettings.fromJson(legacyJson);
    expect(legacyLoaded.mixedPort, 7890);
    expect(legacyLoaded.portMigrated10808, isFalse);

    final modernJson = fresh.toJson();
    final modernLoaded = AppSettings.fromJson(modernJson);
    expect(modernLoaded.mixedPort, 10808);
    expect(modernLoaded.portMigrated10808, isTrue);
  });

  testWidgets(
      'Windows desktop wide shell renders 5-tab sidebar, mixed:10808 local/LAN readout, and 2-column subscriptions without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(1180, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final snap = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(
          id: 'sub_1',
          name: 'Primary Profile',
          url: 'https://example.com/1',
          isPinned: true,
        ),
        SubscriptionGroup(
          id: 'sub_2',
          name: 'Backup Profile',
          url: 'https://example.com/2',
        ),
      ],
      nodes: const [
        ProxyNode(
          id: 'n1',
          groupId: 'sub_1',
          name: 'Hong Kong 01',
          protocol: ProxyProtocol.vless,
          server: 'hk1.example.com',
          port: 443,
          uuid: '11111111-2222-3333-4444-555555555555',
          latencyMs: 52,
        ),
        ProxyNode(
          id: 'n2',
          groupId: 'sub_1',
          name: 'Japan 01',
          protocol: ProxyProtocol.anytls,
          server: 'jp1.example.com',
          port: 443,
          password: 'pw',
          latencyMs: 88,
        ),
      ],
      settings: const AppSettings(
        selectedGroupId: 'sub_1',
        allowLan: false,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => _TestAppStateNotifier(snap)),
        ],
        child: const MifanApp(),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Desktop sidebar displays compact `127.0.0.1:10808` and `Local` pill + zero-text launch actuator
    expect(find.text('127.0.0.1:10808'), findsOneWidget);
    expect(find.text('Local'), findsOneWidget);
    expect(find.text('Monitor'), findsOneWidget);
    expect(find.byType(AxiomLaunchActuator), findsOneWidget);

    // 2. Clicking `Local` pill toggles allowLan on -> displays `LAN` and `0.0.0.0:10808`
    await tester.tap(find.text('Local'));
    await tester.pumpAndSettle();
    expect(find.text('LAN'), findsOneWidget);
    expect(find.text('0.0.0.0:10808'), findsOneWidget);

    // 3. Switch to Profiles, Monitor (direct desktop tab), and Settings
    await tester.tap(find.text('Profiles').first);
    await tester.pumpAndSettle();
    expect(find.text('Primary Profile'), findsAtLeastNWidgets(1));
    expect(find.text('Backup Profile'), findsOneWidget);

    await tester.tap(find.text('Monitor').first);
    await tester.pumpAndSettle();
    expect(find.text('Connections (0)'), findsOneWidget);
    expect(find.text('Logs (0)'), findsOneWidget);

    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsAtLeastNWidgets(1));
    expect(find.text('Network & Inbound'), findsOneWidget);
    // Desktop sidebar already exposes Monitor -> Settings has only the sidebar instance
    expect(find.text('Monitor'), findsOneWidget);

    // 4. Desktop Settings uses native Master-Detail: Appearance pane is live inline,
    //    hides mobile `Navigation Bar` (Floating/Docked), and exposes `Window Backdrop`!
    expect(find.text('Theme Mode'), findsOneWidget);
    expect(find.text('Navigation Bar'), findsNothing);
    expect(find.text('Docked'), findsNothing);
    final backdropLabel = find.text('Window Backdrop');
    await tester.scrollUntilVisible(
      backdropLabel,
      260,
      scrollable: find.byType(Scrollable).last,
    );
    expect(backdropLabel, findsOneWidget);

    // 5. Clicking Network & Inbound switches right pane inline while keeping sidebar visible!
    await tester.tap(find.text('Network & Inbound'));
    await tester.pumpAndSettle();
    expect(find.text('Mixed Port'), findsOneWidget);
    expect(find.text('10808'), findsOneWidget);
    expect(find.text('0.0.0.0:10808'), findsOneWidget);
  });

  test('ServiceBrandIcon bundles all built-in SVGs and prevents substring false matches', () {
    for (final cat in BuiltInRuleCategory.values) {
      final slug = ServiceBrandIcon.slugForCategory(cat);
      if (slug != null) {
        final file = File('assets/icons/services/$slug.svg');
        expect(
          file.existsSync(),
          isTrue,
          reason: 'Missing official SVG asset for $cat: ${file.path}',
        );
      }
    }

    // Strict domain-boundary verification (netflix.com != x.com, microsoft.com != t.co)
    expect(ServiceBrandIcon.slugForRule('DOMAIN-SUFFIX', 'netflix.com', 'PROXY'), 'netflix');
    expect(ServiceBrandIcon.slugForRule('DOMAIN-SUFFIX', 'microsoft.com', 'DIRECT'), 'microsoft');
    expect(ServiceBrandIcon.slugForRule('DOMAIN-SUFFIX', 'reddit.com', 'PROXY'), 'reddit');
    expect(ServiceBrandIcon.slugForRule('DOMAIN-SUFFIX', 'x.com', 'PROXY'), 'x');
    expect(ServiceBrandIcon.slugForRule('DOMAIN-SUFFIX', 'api.x.com', 'PROXY'), 'x');
    expect(ServiceBrandIcon.slugForRule('DOMAIN-SUFFIX', 't.co', 'PROXY'), 'x');
    expect(ServiceBrandIcon.slugForRule('DOMAIN-SUFFIX', 'chatgpt.com', 'PROXY'), 'openai');
    expect(ServiceBrandIcon.slugForRule('DOMAIN-SUFFIX', 'online.example.com', 'DIRECT'), isNull);
  });

  test('NodeRenameEngine filters info nodes non-destructively, expands regex groups, and auto-numbers duplicates', () {
    const srcA = SubscriptionSource(
      id: 'src_a',
      name: 'Upstream A',
      url: 'https://a.example.com/sub',
      trafficInfo: SubscriptionTrafficInfo(
        uploadBytes: 10 * 1024 * 1024 * 1024,
        downloadBytes: 50 * 1024 * 1024 * 1024,
        totalBytes: 200 * 1024 * 1024 * 1024,
      ),
    );
    const srcB = SubscriptionSource(
      id: 'src_b',
      name: 'Upstream B',
      url: 'https://b.example.com/sub',
      trafficInfo: SubscriptionTrafficInfo(
        uploadBytes: 20 * 1024 * 1024 * 1024,
        downloadBytes: 60 * 1024 * 1024 * 1024,
        totalBytes: 400 * 1024 * 1024 * 1024,
      ),
    );
    final config = GroupNamingConfig(
      filterInfoNodes: true,
      stripEmoji: true,
      autoNumberDuplicates: true,
      rules: GroupNamingConfig.standardRegionPresets(),
    );

    const rawHkName = '\u{1F1ED}\u{1F1F0} [VIP] Hong Kong IEPL 01 [1.5x]';
    const rawJpName = '\u{1F1EF}\u{1F1F5} Tokyo High-Speed Node';
    const rawInfoName = 'Official site: a.example.com | Remaining Traffic: 140GB';

    const rawNodes = [
      ProxyNode(
        id: 'info1',
        groupId: 'agg1',
        sourceId: 'src_a',
        name: rawInfoName,
        protocol: ProxyProtocol.vless,
        server: '1.1.1.1',
        port: 443,
      ),
      ProxyNode(
        id: 'hk1',
        groupId: 'agg1',
        sourceId: 'src_a',
        name: rawHkName,
        protocol: ProxyProtocol.vless,
        server: 'hk1.example.com',
        port: 443,
      ),
      ProxyNode(
        id: 'hk2',
        groupId: 'agg1',
        sourceId: 'src_b',
        name: 'HK-BGP-Node-03',
        protocol: ProxyProtocol.trojan,
        server: 'hk2.example.com',
        port: 443,
      ),
      ProxyNode(
        id: 'jp1',
        groupId: 'agg1',
        sourceId: 'src_b',
        name: rawJpName,
        protocol: ProxyProtocol.anytls,
        server: 'jp1.example.com',
        port: 443,
      ),
    ];

    final transformed = NodeRenameEngine.applyToNodes(
      nodes: rawNodes,
      config: config,
      sourcesById: {'src_a': srcA, 'src_b': srcB},
    );

    expect(transformed[0].hiddenByFilter, isTrue);
    expect(transformed[0].originalName, rawInfoName);
    expect(transformed[1].hiddenByFilter, isFalse);
    expect(transformed[1].name, 'Hong Kong 01');
    expect(transformed[1].originalName, rawHkName);
    expect(transformed[2].name, 'Hong Kong 02');
    expect(transformed[3].name, 'Japan');

    // Turning off filter restores filtered node offline from preserved rawName!
    final restored = NodeRenameEngine.applyToNodes(
      nodes: transformed,
      config: const GroupNamingConfig(),
      sourcesById: {'src_a': srcA, 'src_b': srcB},
    );
    expect(restored[0].hiddenByFilter, isFalse);
    expect(restored[1].name, rawHkName);

    // JSON round-trip + aggregated traffic summation
    final group = SubscriptionGroup(
      id: 'agg1',
      name: 'Core Cluster',
      isAggregated: true,
      sources: const [srcA, srcB],
      namingConfig: config,
    );
    final reloaded = SubscriptionGroup.fromJson(group.toJson());
    expect(reloaded.isAggregated, isTrue);
    expect(reloaded.sources.length, 2);
    expect(reloaded.namingConfig.rules.length, config.rules.length);
    expect(
      reloaded.aggregatedTrafficInfo!.usedBytes,
      140 * 1024 * 1024 * 1024,
    );
    expect(
      reloaded.aggregatedTrafficInfo!.totalBytes,
      600 * 1024 * 1024 * 1024,
    );
  });

  testWidgets(
      'Aggregated subscription card renders 1-per-row sources cleanly and tucks management into overflow menu',
      (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    const srcA = SubscriptionSource(
      id: 'src_a',
      name: 'Upstream A',
      url: 'https://a.example.com/sub',
      trafficInfo: SubscriptionTrafficInfo(
        downloadBytes: 62 * 1024 * 1024 * 1024,
        totalBytes: 200 * 1024 * 1024 * 1024,
        expireTimestamp: 1893456000,
      ),
    );
    const srcB = SubscriptionSource(
      id: 'src_b',
      name: 'Upstream B',
      url: 'https://b.example.com/sub',
      trafficInfo: SubscriptionTrafficInfo(
        downloadBytes: 80 * 1024 * 1024 * 1024,
        totalBytes: 400 * 1024 * 1024 * 1024,
        expireTimestamp: 1896134400,
      ),
    );
    final aggGroup = SubscriptionGroup(
      id: 'agg_main',
      name: 'Primary Cluster',
      isAggregated: true,
      sources: const [srcA, srcB],
      namingConfig: GroupNamingConfig(
        filterInfoNodes: true,
        stripEmoji: true,
        autoNumberDuplicates: true,
        rules: GroupNamingConfig.standardRegionPresets(),
      ),
    );
    const singleGroup = SubscriptionGroup(
      id: 'sub_backup',
      name: 'Backup Profile',
      url: 'https://c.example.com/sub',
    );

    final snap = AppDataSnapshot.initial().copyWith(
      groups: [
        const SubscriptionGroup(id: 'default', name: 'Default Group'),
        aggGroup,
        singleGroup,
      ],
      nodes: const [
        ProxyNode(
          id: 'n1',
          groupId: 'agg_main',
          sourceId: 'src_a',
          rawName: '\u{1F1ED}\u{1F1F0} Hong Kong IEPL 01',
          name: 'Hong Kong 01',
          protocol: ProxyProtocol.vless,
          server: 'hk1.example.com',
          port: 443,
        ),
        ProxyNode(
          id: 'n2',
          groupId: 'agg_main',
          sourceId: 'src_b',
          rawName: 'HK-BGP-02',
          name: 'Hong Kong 02',
          protocol: ProxyProtocol.trojan,
          server: 'hk2.example.com',
          port: 443,
        ),
      ],
      settings: const AppSettings(selectedGroupId: 'agg_main'),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => _TestAppStateNotifier(snap)),
        ],
        child: MaterialApp(
          theme: MifanTheme.light(settings: const AppSettings()),
          home: const SubscriptionsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Main card shows aggregated group & nested 1-per-row sources, WITHOUT bottom button clutter
    expect(find.text('Primary Cluster'), findsOneWidget);
    expect(find.text('Upstream A'), findsOneWidget);
    expect(find.text('Upstream B'), findsOneWidget);
    expect(find.text('Backup Profile'), findsOneWidget);
    expect(find.text('Node Naming'), findsNothing);
    expect(find.text('Manage Profiles'), findsNothing);

    // 2. Tapping `...` opens clean modal menu with `Manage Profiles`, `Node Naming`, and `Ungroup`
    await tester.tap(find.byTooltip('More Actions').first);
    await tester.pumpAndSettle();
    expect(find.text('Manage Profiles'), findsOneWidget);
    expect(find.text('Node Naming'), findsOneWidget);
    expect(find.text('Ungroup'), findsOneWidget);

    // 3. Entering `Node Naming` shows live preview of renamed nodes
    await tester.tap(find.text('Node Naming'));
    await tester.pumpAndSettle();
    expect(find.text('Filter Info Nodes'), findsOneWidget);
    expect(find.text('Auto-Number Duplicates'), findsOneWidget);
  });

  testWidgets(
      'Supports ungrouping back to standalone subscriptions, source reorder, showNodeSource toggle, and Final Fallback override',
      (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    const srcA = SubscriptionSource(
      id: 'src_a',
      name: 'Upstream A',
      url: 'https://a.example.com/sub',
    );
    const srcB = SubscriptionSource(
      id: 'src_b',
      name: 'Upstream B',
      url: 'https://b.example.com/sub',
    );
    final aggGroup = SubscriptionGroup(
      id: 'agg_main',
      name: 'Primary Cluster',
      isAggregated: true,
      sources: const [srcA, srcB],
      namingConfig: GroupNamingConfig(
        filterInfoNodes: true,
        stripEmoji: true,
        autoNumberDuplicates: true,
        rules: GroupNamingConfig.standardRegionPresets(),
      ),
    );
    const nA = ProxyNode(
      id: 'n_a',
      groupId: 'agg_main',
      sourceId: 'src_a',
      rawName: 'Hong Kong A Raw',
      name: 'Hong Kong 01',
      protocol: ProxyProtocol.vless,
      server: 'hka.example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
    );
    const nB = ProxyNode(
      id: 'n_b',
      groupId: 'agg_main',
      sourceId: 'src_b',
      rawName: 'HK B Raw',
      name: 'Hong Kong 02',
      protocol: ProxyProtocol.trojan,
      server: 'hkb.example.com',
      port: 443,
      password: 'pw',
    );

    final snap = AppDataSnapshot.initial().copyWith(
      groups: [
        const SubscriptionGroup(id: 'default', name: 'Default Group'),
        aggGroup,
      ],
      nodes: const [nA, nB],
      settings: const AppSettings(
        selectedGroupId: 'agg_main',
        showNodeSource: true,
      ),
    );

    final container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(() => _TestAppStateNotifier(snap)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: const AppSettings()),
          home: const DashboardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. `showNodeSource: true` displays `Upstream A · VLESS` on Dashboard node tiles
    expect(find.text('Upstream A · VLESS'), findsOneWidget);
    expect(find.text('Upstream B · Trojan'), findsOneWidget);

    // Turning `showNodeSource` off hides source prefix cleanly
    final notifier = container.read(appStateProvider.notifier);
    await notifier.updateSettings(
      container.read(appStateProvider).data.settings.copyWith(showNodeSource: false),
    );
    await tester.pumpAndSettle();
    expect(find.text('Upstream A · VLESS'), findsNothing);
    expect(find.text('VLESS'), findsOneWidget);

    // 2. Reordering sources swaps `01 / 02` numbering offline (`n_b` becomes `Hong Kong 01`)
    await notifier.reorderAggregatedSource('agg_main', 1, 0);
    final reorderedNodes = container.read(appStateProvider).nodesForGroup('agg_main');
    expect(reorderedNodes.first.id, 'n_b');
    expect(reorderedNodes.first.name, 'Hong Kong 01');
    expect(reorderedNodes.last.id, 'n_a');
    expect(reorderedNodes.last.name, 'Hong Kong 02');

    // 3. `Final Fallback` (`finalActionOverride`) compiles `route.final` & renders on RoutingDnsScreen
    final compiledDefault = SingBoxConfigCompiler.compileNodeMode(
      activeNode: nA,
      allNodes: const [nA, nB],
      groupNodes: const [nA, nB],
      routing: const RoutingAndDnsConfig(preset: RoutingPreset.bypassLanAndCn),
      settings: const AppSettings(),
      rulesetPaths: const RulesetPaths(
        pathsByTag: <String, String>{},
        cacheDbPath: 'cache.db',
      ),
      clashSecret: 'sec',
      includeTun: false,
      isAndroid: false,
    );
    expect((compiledDefault.configMap['route'] as Map)['final'], 'proxy');

    final compiledDirectFinal = SingBoxConfigCompiler.compileNodeMode(
      activeNode: nA,
      allNodes: const [nA, nB],
      groupNodes: const [nA, nB],
      routing: const RoutingAndDnsConfig(
        preset: RoutingPreset.bypassLanAndCn,
        finalActionOverride: RuleActionType.direct,
      ),
      settings: const AppSettings(),
      rulesetPaths: const RulesetPaths(
        pathsByTag: <String, String>{},
        cacheDbPath: 'cache.db',
      ),
      clashSecret: 'sec',
      includeTun: false,
      isAndroid: false,
    );
    expect((compiledDirectFinal.configMap['route'] as Map)['final'], 'direct');

    // 4. `Ungroup` splits all sources back into standalone groups with original names restored
    final restoredCount = await notifier.ungroupAggregatedGroup('agg_main');
    expect(restoredCount, 2);
    final afterGroups = container.read(appStateProvider).visibleGroups;
    expect(afterGroups.any((g) => g.isAggregated), isFalse);
    expect(afterGroups.map((g) => g.name), containsAll(['Upstream A', 'Upstream B']));
    final allNodesAfter = container.read(appStateProvider).data.nodes;
    expect(allNodesAfter.map((n) => n.name), containsAll(['Hong Kong A Raw', 'HK B Raw']));
  });

  testWidgets('RoutingDnsScreen renders Final Fallback at the bottom of Built-in Rules and supports search filtering', (tester) async {
    tester.view.physicalSize = const Size(430, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final snap = AppDataSnapshot.initial();
    final container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(() => _TestAppStateNotifier(snap)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: const AppSettings()),
          home: const RoutingDnsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // `Final Fallback` sits after all built-in rule groups.
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Final Fallback'),
      300,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    final lastGroupY = tester.getTopLeft(find.text('Finance & Regional')).dy;
    final finalCardY = tester.getTopLeft(find.text('Final Fallback')).dy;
    expect(finalCardY, greaterThan(lastGroupY));

    // Duplicate `Routing Mode` must NOT appear in RoutingDnsScreen (now lives on Dashboard).
    expect(find.text('Routing Mode'), findsNothing);

    // Searching `Fallback` inside `Search rules` surfaces `Final Fallback` directly.
    await tester.scrollUntilVisible(
      find.text('Built-in Rules'),
      -400,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Fallback');
    await tester.pumpAndSettle();
    expect(find.text('Final Fallback'), findsOneWidget);
    expect(find.text('No matching rules'), findsNothing);
  });

  testWidgets('Preloaded custom theme color renders immediately on Frame 1 without blue flash', (tester) async {
    const customPink = 0xFFFA7299;
    late final Directory tempDir;
    late final AppRepository repo;
    late final AppDataSnapshot loaded;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('axiom_theme_boot_');
      repo = AppRepository(storageDir: tempDir);
      await repo.save(
        AppDataSnapshot.initial().copyWith(
          settings: const AppSettings(
            primaryColorValue: customPink,
            customPrimaryColors: [...kDefaultPrimaryColors, customPink],
            themePreference: ThemePreference.dark,
            pureBlack: true,
            colorStyle: ThemeColorStyle.vivid,
          ),
        ),
      );
      loaded = await repo.load();
    });
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    // Subclass keeps real build() reading preloadedBootstrapProvider while deferring initialize()
    // so we can assert the exact Frame 1 theme BEFORE async engine init completes.
    final container = ProviderContainer(
      overrides: [
        preloadedBootstrapProvider.overrideWithValue(
          PreloadedAppBootstrap(repository: repo, snapshot: loaded),
        ),
        appStateProvider.overrideWith(_DeferredInitAppStateNotifier.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AxiomApp(),
      ),
    );
    // Single frame pump (no settling): verifies exact Frame 1!
    await tester.pump();

    expect(container.read(appStateProvider).initialized, isFalse);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeAnimationDuration, Duration.zero);
    expect(app.themeMode, ThemeMode.dark);
    expect(app.darkTheme?.colorScheme.primary, const Color(customPink));
    expect(app.darkTheme?.colorScheme.surface, Colors.black);
    expect(app.theme?.colorScheme.primary, const Color(customPink));

    // Verify rendered scaffold context on Frame 1 already uses customPink (never default blue).
    final ctx = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(ctx).colorScheme.primary, const Color(customPink));
    expect(
      Theme.of(ctx).colorScheme.primary,
      isNot(const Color(kDefaultPrimaryColorValue)),
    );
  });

  test('Cross-group finalTargetNodeId compiles target outbound & detour, and DeepLinkParser parses & redacts tokens', () {
    const activeHk = ProxyNode(
      id: 'hk_main',
      groupId: 'grp_a',
      name: 'HK-Core-01',
      protocol: ProxyProtocol.vless,
      server: 'hk.example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
    );
    const otherGroupRelay = ProxyNode(
      id: 'sg_relay',
      groupId: 'grp_b',
      name: 'SG-Relay-01',
      protocol: ProxyProtocol.trojan,
      server: 'sg.example.com',
      port: 443,
      password: 'pw',
    );
    const otherGroupFinal = ProxyNode(
      id: 'us_home',
      groupId: 'grp_b',
      name: 'US-Exit-01',
      protocol: ProxyProtocol.shadowsocks,
      server: 'us.example.com',
      port: 8388,
      method: 'aes-256-gcm',
      password: 'pw',
      detourNodeId: 'sg_relay',
    );

    final compiled = SingBoxConfigCompiler.compileNodeMode(
      activeNode: activeHk,
      allNodes: const [activeHk, otherGroupRelay, otherGroupFinal],
      groupNodes: const [activeHk], // only grp_a in current group!
      routing: const RoutingAndDnsConfig(
        preset: RoutingPreset.bypassLanAndCn,
        finalActionOverride: RuleActionType.specificNode,
        finalTargetNodeId: 'us_home',
      ),
      settings: const AppSettings(),
      rulesetPaths: const RulesetPaths(
        pathsByTag: <String, String>{},
        cacheDbPath: 'cache.db',
      ),
      clashSecret: 'sec',
      includeTun: false,
      isAndroid: false,
    );

    final finalTag = (compiled.configMap['route'] as Map)['final'] as String;
    final outboundTags = (compiled.configMap['outbounds'] as List)
        .map((o) => (o as Map)['tag'] as String)
        .toSet();
    expect(finalTag, contains('us_home'));
    expect(outboundTags, contains(finalTag));
    expect(outboundTags.any((t) => t.contains('sg_relay')), isTrue);

    // Deep-link parsing (clash://, double-encoded URL, sing-box://#fragment) & URL token redaction
    final clashLink = SubscriptionDeepLinkParser.parse(
      'clash://install-config?url=https%253A%252F%252Fsub.example.com%252Fapi%253Ftoken%253Dsecret123&name=Primary%20Cluster',
    );
    expect(clashLink, isNotNull);
    expect(clashLink!.subscriptionUrl, 'https://sub.example.com/api?token=secret123');
    expect(clashLink.name, 'Primary Cluster');

    final sbLink = SubscriptionDeepLinkParser.parse(
      'sing-box://import-remote-profile?url=https%3A%2F%2Fsb.example.org%2Fprofile#Backup%20Edge',
    );
    expect(sbLink, isNotNull);
    expect(sbLink!.subscriptionUrl, 'https://sb.example.org/profile');
    expect(sbLink.name, 'Backup Edge');

    final redacted = SubscriptionDeepLinkParser.sanitizeErrorText(
      'HttpException: Failed, uri = https://sub.example.com/v1/subscribe?token=SUPER_SECRET_TOKEN',
    );
    expect(redacted, isNot(contains('SUPER_SECRET_TOKEN')));
    expect(redacted, contains('https://sub.example.com/***'));
  });

  testWidgets('DesktopSettingsScreen toggles hotkey & updates trigger key, BackupRestoreScreen exposes JSON file backup, and CoreSettingsScreen hides Xray/Mihomo', (tester) async {
    tester.view.physicalSize = const Size(960, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(_TestAppStateNotifier.new),
      ],
    );
    addTearDown(container.dispose);

    // 1. CoreSettingsScreen shows sing-box & Log Level, hides broken Xray / Mihomo
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: const AppSettings()),
          home: const CoreSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('sing-box'), findsOneWidget);
    expect(find.text('Log Level'), findsOneWidget);
    expect(find.text('Xray-core'), findsNothing);
    expect(find.text('Mihomo'), findsNothing);

    // 2. BackupRestoreScreen exposes `.json` file export/import + clipboard
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: const AppSettings()),
          home: const BackupRestoreScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Export Backup File'), findsOneWidget);
    expect(find.text('Restore from File'), findsOneWidget);
    expect(find.text('Copy to Clipboard'), findsOneWidget);

    // 3. DesktopSettingsScreen allows disabling or changing Ctrl+Alt+A shortcut
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: const AppSettings()),
          home: const DesktopSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Global Hotkey'), findsOneWidget);
    expect(find.text('Trigger Key'), findsOneWidget);
    expect(find.text('Ctrl+Alt+A'), findsOneWidget);

    await tester.tap(find.text('Trigger Key'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ctrl+Shift+A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final updated = container.read(appStateProvider).data.settings;
    expect(updated.hotkeyLabel, 'Ctrl+Shift+A');
    expect(updated.hotkeyModifiers, kWinModCtrl | kWinModShift);
    expect(updated.hotkeyVk, 0x41);

    // Roundtrip JSON persistence for hotkey fields
    final roundtrip = AppSettings.fromJson(updated.toJson());
    expect(roundtrip.hotkeyLabel, 'Ctrl+Shift+A');
    expect(roundtrip.hotkeyModifiers, kWinModCtrl | kWinModShift);

    // Toggle hotkey off -> hides `Trigger Key`
    await tester.tap(find.text('Global Hotkey'));
    await tester.pumpAndSettle();
    expect(container.read(appStateProvider).data.settings.hotkeyEnabled, isFalse);
    expect(find.text('Trigger Key'), findsNothing);
  });

  test('ExitIpProber parses all 4 GeoIP sources and rejects error payloads', () {
    final ipSb = ExitIpProber.parseResponse(
      'ip.sb',
      '{"ip":"103.21.45.8","country_code":"jp","city":"Tokyo","isp":"SoftBank"}',
    );
    expect(ipSb, isNotNull);
    expect(ipSb!.ip, '103.21.45.8');
    expect(ipSb.normalizedCountryCode, 'JP');
    expect(ipSb.regionDisplayName, 'Japan');

    final ipWho = ExitIpProber.parseResponse(
      'ipwho.is',
      '{"success":true,"ip":"45.76.12.3","country_code":"SG","city":"Singapore","connection":{"isp":"Vultr"}}',
    );
    expect(ipWho, isNotNull);
    expect(ipWho!.normalizedCountryCode, 'SG');
    expect(ipWho.isp, 'Vultr');

    final ipInfo = ExitIpProber.parseResponse(
      'ipinfo.io',
      '{"ip":"203.0.113.9","country":"US","city":"Los Angeles","org":"AS15169 Google"}',
    );
    expect(ipInfo, isNotNull);
    expect(ipInfo!.normalizedCountryCode, 'US');

    final ipApi = ExitIpProber.parseResponse(
      'ipapi.co',
      '{"ip":"198.51.100.2","country_code":"HK","org":"Cloudflare"}',
    );
    expect(ipApi, isNotNull);
    expect(ipApi!.regionDisplayName, 'Hong Kong');

    expect(
      ExitIpProber.parseResponse('ipwho.is', '{"success":false,"message":"rate"}'),
      isNull,
    );
    expect(
      ExitIpProber.parseResponse('ipapi.co', '{"error":true,"reason":"RateLimited"}'),
      isNull,
    );
    expect(
      ExitIpProber.parseResponse('ip.sb', '{"ip":"not_an_ip","country_code":"US"}'),
      isNull,
    );
  });

  test('SmartFailoverTracker performs immediate dead-exit recovery, escalating ejection, and healthy dwell hysteresis', () async {
    var clockNow = DateTime(2026, 12, 1, 12, 0, 0);
    final tracker = SmartFailoverTracker(clock: () => clockNow);

    const n1 = ProxyNode(
      id: 'n1',
      groupId: 'g1',
      name: 'HK-Edge-01',
      protocol: ProxyProtocol.vless,
      server: 'hk1.example.com',
      port: 443,
      latencyMs: 60,
    );
    const n2 = ProxyNode(
      id: 'n2',
      groupId: 'g1',
      name: 'JP-Edge-01',
      protocol: ProxyProtocol.vless,
      server: 'jp1.example.com',
      port: 443,
      latencyMs: 90,
    );
    const n3 = ProxyNode(
      id: 'n3',
      groupId: 'g1',
      name: 'SG-Edge-01',
      protocol: ProxyProtocol.vless,
      server: 'sg1.example.com',
      port: 443,
      latencyMs: 110,
    );
    const groupNodes = [n1, n2, n3];

    // Even inside dwell window, dead exit (-1) must fail over immediately to fastest verified peer!
    tracker.markSwitched();
    final failover = await tracker.evaluateTick(
      currentNode: n1,
      groupNodes: groupNodes,
      tcpPingNode: (n) async => n.id == 'n2' ? 40 : 80,
      urlTestNode: (n) async => switch (n.id) {
        'n1' => -1,
        'n2' => 78,
        'n3' => 115,
        _ => -1,
      },
    );
    expect(failover.switched, isTrue);
    expect(failover.targetNode?.id, 'n2');
    expect(failover.targetLatencyMs, 78);
    expect(tracker.isEjected('n1'), isTrue);
    expect(tracker.strikesFor('n1'), 1);

    // Escalating cooldown: 2nd failure -> 180s, 3rd failure -> 600s
    expect(tracker.recordFailure('n1'), const Duration(seconds: 180));
    expect(tracker.recordFailure('n1'), const Duration(seconds: 600));

    // Within 120s dwell, healthy node should NOT switch even if peer is faster
    clockNow = clockNow.add(const Duration(seconds: 30));
    expect(
      tracker.shouldSwitchForBetterLatency(currentMs: 200, candidateMs: 50),
      isFalse,
    );

    // After 10m + past dwell, 50ms tolerance prevents flapping (120ms vs 90ms -> diff 30 < 50 -> stay)
    clockNow = clockNow.add(const Duration(minutes: 11));
    expect(
      tracker.shouldSwitchForBetterLatency(currentMs: 120, candidateMs: 90),
      isFalse,
    );
    expect(
      tracker.shouldSwitchForBetterLatency(currentMs: 150, candidateMs: 80),
      isTrue,
    );
  });

  test('SingBoxConfigCompiler.compileChainDiagnosticsConfig emits per-hop mixed inbounds and route rules', () {
    const relay = ProxyNode(
      id: 'relay_hk',
      groupId: 'g1',
      name: 'HK-Relay-01',
      protocol: ProxyProtocol.vless,
      server: 'hk.example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
    );
    const landing = ProxyNode(
      id: 'land_us',
      groupId: 'g1',
      name: 'US-Exit-01',
      protocol: ProxyProtocol.socks,
      server: 'us.example.com',
      port: 1080,
      detourNodeId: 'relay_hk',
    );
    final compiled = SingBoxConfigCompiler.compileChainDiagnosticsConfig(
      chain: const [relay, landing],
      allNodes: const [relay, landing],
      clashApiPort: 19090,
      clashSecret: 'diag_sec',
      hopMixedPorts: const [19101, 19102],
      isAndroid: true,
    );

    final inbounds = compiled.configMap['inbounds'] as List<dynamic>;
    expect(inbounds.length, 2);
    expect((inbounds[0] as Map)['listen_port'], 19101);
    expect((inbounds[1] as Map)['listen_port'], 19102);

    final rules =
        (compiled.configMap['route'] as Map)['rules'] as List<dynamic>;
    expect(rules.length, 2);
    expect((rules[0] as Map)['outbound'], relay.tag);
    expect((rules[1] as Map)['outbound'], landing.tag);

    final outbounds = compiled.configMap['outbounds'] as List<dynamic>;
    final landingOutbound = outbounds
        .whereType<Map<String, dynamic>>()
        .firstWhere((o) => o['tag'] == landing.tag);
    expect(landingOutbound['detour'], relay.tag);
  });

  test('AppSettings persists nodeSelectionMode & dashboardNodesCollapsed and infers legacy auto fastest', () {
    const custom = AppSettings(
      nodeSelectionMode: NodeSelectionMode.smart,
      dashboardNodesCollapsed: true,
    );
    final restored = AppSettings.fromJson(custom.toJson());
    expect(restored.nodeSelectionMode, NodeSelectionMode.smart);
    expect(restored.dashboardNodesCollapsed, isTrue);

    final legacyAuto = AppSettings.fromJson(const {
      'selectedNodeId': '__auto_fastest__',
    });
    expect(legacyAuto.nodeSelectionMode, NodeSelectionMode.auto);
    expect(legacyAuto.dashboardNodesCollapsed, isFalse);
  });

  testWidgets(
      'Redesigned Dashboard renders Exit IP, routing/selection switches, collapsible node list, and ChainDiagnosisSheet',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const n1 = ProxyNode(
      id: 'n1',
      groupId: 'sub_1',
      name: 'Japan Tokyo 01',
      protocol: ProxyProtocol.vless,
      server: 'jp1.example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
      latencyMs: 56,
    );
    const n2 = ProxyNode(
      id: 'n2',
      groupId: 'sub_1',
      name: 'Singapore Express 02',
      protocol: ProxyProtocol.anytls,
      server: 'sg2.example.com',
      port: 443,
      password: 'pw',
      latencyMs: 82,
    );

    final snap = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(
          id: 'sub_1',
          name: 'Primary Cluster',
          url: 'https://a.example.com',
        ),
      ],
      nodes: const [n1, n2],
      settings: const AppSettings(
        selectedGroupId: 'sub_1',
        selectedNodeId: 'n1',
        nodeSelectionMode: NodeSelectionMode.smart,
      ),
    );
    final initialConnectedUi = AppUiState(
      data: snap,
      initialized: true,
      connectionState: VpnConnectionState.connected,
      exitIp: ExitIpInfo(
        ip: '103.21.45.8',
        countryCode: 'JP',
        city: 'Tokyo',
        isp: 'SoftBank',
        source: 'ip.sb',
        probedAt: DateTime(2026, 12, 1),
      ),
    );

    final container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(
          () => _CustomUiStateNotifier(initialConnectedUi),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: snap.settings),
          home: const DashboardScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 520));

    // 1. Exit IP + vector CountryFlagIcon + ISO code badge rendered cleanly (zero emojis)
    expect(find.byType(CountryFlagIcon), findsAtLeastNWidgets(1));
    expect(find.text('JP'), findsAtLeastNWidgets(1));
    expect(find.text('103.21.45.8'), findsOneWidget);
    expect(find.text('Failover'), findsOneWidget);

    // 2. Routing Preset & Selection Mode controls live on Dashboard
    expect(find.text('Rule'), findsOneWidget);
    expect(find.text('Abroad'), findsOneWidget);
    expect(find.text('Global'), findsOneWidget);
    expect(find.text('Direct'), findsOneWidget);
    expect(find.text('Manual'), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('Smart'), findsOneWidget);

    await tester.tap(find.text('Abroad'));
    await tester.pump(const Duration(milliseconds: 240));
    expect(container.read(appStateProvider).data.routing.preset, RoutingPreset.gfwOnly);

    await tester.tap(find.text('Manual'));
    await tester.pump(const Duration(milliseconds: 240));
    expect(
      container.read(appStateProvider).data.settings.nodeSelectionMode,
      NodeSelectionMode.manual,
    );

    // 3. Unified regional card collapses/expands per-region cleanly & shows `Active` badge + `Fastest` pill
    expect(find.text('Express 02'), findsOneWidget);
    expect(find.byTooltip('Sort Nodes'), findsOneWidget);
    expect(find.text('Latency ^'), findsNothing);
    await tester.tap(find.text('Singapore'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    // Region collapses cleanly while showing concise `Active` indicator if active
    expect(find.text('Singapore'), findsOneWidget);
    expect(find.text('Express 02'), findsNothing);

    await tester.tap(find.text('Singapore'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Express 02'), findsOneWidget);

    // 4. ChainDiagnosisSheet renders hop-by-hop status cleanly
    final report = ChainDiagnosisReport(
      hops: [
        ChainHopDiagResult(
          hopIndex: 0,
          totalHops: 2,
          nodeId: 'r1',
          nodeName: 'HK-Relay-01',
          protocolLabel: 'VLESS',
          endpoint: 'hk.example.com:443',
          roleLabel: 'Relay Node',
          status: ChainHopDiagStatus.passed,
          delayMs: 38,
          exitIp: ExitIpInfo(
            ip: '43.132.10.2',
            countryCode: 'HK',
            probedAt: DateTime(2026, 12, 1),
          ),
        ),
        const ChainHopDiagResult(
          hopIndex: 1,
          totalHops: 2,
          nodeId: 'l1',
          nodeName: 'US-Exit-01',
          protocolLabel: 'SOCKS5',
          endpoint: 'us.example.com:1080',
          roleLabel: 'Landing Node',
          status: ChainHopDiagStatus.failed,
          delayMs: -1,
          errorMessage: 'Failed to reach landing node via upstream relay',
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: snap.settings),
          home: Scaffold(
            body: ChainDiagnosisSheet(
              chainedNode: n1,
              initialReport: report,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Chain Diagnosis'), findsOneWidget);
    expect(find.text('Relay Node'), findsOneWidget);
    expect(find.text('Landing Node'), findsOneWidget);
    expect(find.text('38ms'), findsOneWidget);
    expect(find.text('Hop 2 (Landing Node) unreachable'), findsOneWidget);
  });

  test('NodeDisplayCleaner decomposes pipe-delimited names, strips emojis, filters fake info nodes, and extracts package summary', () {
    const rawPipeNode = ProxyNode(
      id: 'sg_raw',
      groupId: 'g1',
      name: '\u{1F1F8}\u{1F1EC}Singapore Dedicated 02|BGP|Stream|0.1x',
      protocol: ProxyProtocol.hysteria2,
      server: 'sg.example.com',
      port: 443,
    );
    final cleaned = NodeDisplayCleaner.clean(rawPipeNode);
    expect(cleaned.countryCode, 'SG');
    expect(cleaned.regionName, 'Singapore');
    expect(cleaned.fullCleanTitle, 'Singapore Dedicated 02');
    expect(cleaned.regionalShortTitle, 'Dedicated 02');
    expect(cleaned.tags, containsAll(['BGP', 'Stream', '0.1x']));
    expect(cleaned.buildSubtitle(), 'Hy2 · BGP · Stream');

    const fakeTraffic = ProxyNode(
      id: 'f1',
      groupId: 'g1',
      name: 'Remaining Traffic: 352.87 GB',
      protocol: ProxyProtocol.vless,
      server: '127.0.0.1',
      port: 443,
    );
    const fakeReset = ProxyNode(
      id: 'f2',
      groupId: 'g1',
      name: 'Next reset in: 3 days',
      protocol: ProxyProtocol.vless,
      server: '127.0.0.1',
      port: 443,
    );
    const fakeExpire = ProxyNode(
      id: 'f3',
      groupId: 'g1',
      name: 'Plan expires: 2028-02-03',
      protocol: ProxyProtocol.vless,
      server: '127.0.0.1',
      port: 443,
    );

    expect(NodeDisplayCleaner.isInfoNoticeNode(rawPipeNode), isFalse);
    expect(NodeDisplayCleaner.isInfoNoticeNode(fakeTraffic), isTrue);
    expect(NodeDisplayCleaner.isInfoNoticeNode(fakeReset), isTrue);
    expect(NodeDisplayCleaner.isInfoNoticeNode(fakeExpire), isTrue);

    const group = SubscriptionGroup(
      id: 'g1',
      name: 'Core Edge',
      url: 'https://a.com',
    );
    final allNodes = [rawPipeNode, fakeTraffic, fakeReset, fakeExpire];
    final summary = NodeDisplayCleaner.extractSubscriptionSummary(group, allNodes);
    expect(summary, '353G · Reset in 3d');

    // AppUiState.nodesForGroup automatically excludes fake notice nodes
    final ui = AppUiState(
      data: AppDataSnapshot.initial().copyWith(
        groups: const [group],
        nodes: allNodes,
      ),
    );
    expect(ui.nodesForGroup('g1').map((n) => n.id).toList(), ['sg_raw']);

    // JustMySocks verbose hostnames are simplified cleanly in standard mode
    const jmsNode = ProxyNode(
      id: 'jms1',
      groupId: 'g1',
      name: 'JMS-1373838@c65s4.portablesubmarines.com:12345',
      protocol: ProxyProtocol.vless,
      server: 'c65s4.portablesubmarines.com',
      port: 12345,
    );
    expect(NodeDisplayCleaner.clean(jmsNode).fullCleanTitle, 'JMS c65s4');

    // Long bracketed names strip decorative brackets while keeping inner content
    const bracketNode = ProxyNode(
      id: 'hk_brk',
      groupId: 'g1',
      name: '[ipv6-HK-A-Transit-Dedicated-01]',
      protocol: ProxyProtocol.hysteria2,
      server: 'hk.example.com',
      port: 443,
    );
    expect(
      NodeDisplayCleaner.clean(bracketNode).fullCleanTitle,
      'ipv6-HK-A-Transit-Dedicated-01',
    );

    // Fallback bucket is named `All Nodes` when it is the only bucket, and `Other Nodes` when alongside country buckets
    final singleBuckets = NodeDisplayCleaner.groupByRegion(const [jmsNode]);
    expect(singleBuckets.single.regionName, 'All Nodes');
    final mixedBuckets =
        NodeDisplayCleaner.groupByRegion(const [rawPipeNode, jmsNode]);
    expect(
      mixedBuckets.firstWhere((b) => b.countryCode.isEmpty).regionName,
      'Other Nodes',
    );
  });

  testWidgets(
      'ResourcesSettingsScreen displays Geo sizes & auto-update, and NodeListLayout switches standard 2-col vs spacious 1-col raw names',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 1. Settings JSON roundtrip for autoUpdateRulesets & nodeListLayout
    const customSettings = AppSettings(
      autoUpdateRulesets: true,
      nodeListLayout: NodeListLayout.spacious,
    );
    final roundtrip = AppSettings.fromJson(customSettings.toJson());
    expect(roundtrip.autoUpdateRulesets, isTrue);
    expect(roundtrip.nodeListLayout, NodeListLayout.spacious);

    // 2. ResourcesSettingsScreen renders Auto Update + Geo (GEOIP / GEOSITE / CACHE)
    const rawName1 = '\u{1F1F8}\u{1F1EC}Singapore Dedicated 02|BGP|Stream|0.1x';
    const rawName2 = 'JMS-1373838@c65s4.portablesubmarines.com:12345';
    final snap = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(id: 'sub1', name: 'Core Edge', url: 'https://a.com'),
      ],
      nodes: const [
        ProxyNode(
          id: 'n1',
          groupId: 'sub1',
          name: rawName1,
          protocol: ProxyProtocol.hysteria2,
          server: 'sg.example.com',
          port: 443,
          latencyMs: 160,
        ),
        ProxyNode(
          id: 'n2',
          groupId: 'sub1',
          name: rawName2,
          protocol: ProxyProtocol.vless,
          server: 'c65s4.example.com',
          port: 443,
          latencyMs: 280,
        ),
      ],
      settings: const AppSettings(
        selectedGroupId: 'sub1',
        selectedNodeId: 'n1',
        nodeListLayout: NodeListLayout.standard,
      ),
    );
    final initUi = AppUiState(
      data: snap,
      initialized: true,
      connectionState: VpnConnectionState.connected,
      exitIp: ExitIpInfo(
        ip: '52.220.87.47',
        countryCode: 'SG',
        probedAt: DateTime(2026, 12, 1),
      ),
      rulesetStatus: RulesetStatusInfo(
        installedCount: 75,
        totalCount: 75,
        geoipCount: 7,
        geoipBytes: 420 * 1024,
        geoipUpdatedAt: DateTime.now().subtract(const Duration(days: 1)),
        geositeCount: 68,
        geositeBytes: 1850 * 1024,
        geositeUpdatedAt: DateTime.now().subtract(const Duration(days: 1)),
        cacheDbBytes: 64 * 1024,
      ),
    );

    final container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(() => _CustomUiStateNotifier(initUi)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: snap.settings),
          home: const ResourcesSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Resources'), findsOneWidget);
    expect(find.text('Auto Update'), findsOneWidget);
    expect(find.text('Geo'), findsOneWidget);
    expect(find.text('GEOIP'), findsOneWidget);
    expect(find.text('GEOSITE'), findsOneWidget);
    expect(find.text('CACHE'), findsOneWidget);

    await tester.tap(find.text('Auto Update'));
    await tester.pumpAndSettle();
    expect(
      container.read(appStateProvider).data.settings.autoUpdateRulesets,
      isTrue,
    );

    // 3. Dashboard in standard mode: single flag in Hero (never duplicated!) + cleaned names
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: snap.settings),
          home: const DashboardScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 520));
    expect(find.text('Singapore Dedicated 02'), findsOneWidget);
    expect(find.text('JMS c65s4'), findsOneWidget);

    // 4. Switch to spacious: 1-col raw full untouched names!
    await container.read(appStateProvider.notifier).updateSettings(
          container
              .read(appStateProvider)
              .data
              .settings
              .copyWith(nodeListLayout: NodeListLayout.spacious),
        );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(rawName1), findsAtLeastNWidgets(1));
    expect(find.text(rawName2), findsOneWidget);
  });

  test(
      'Cross-group node switch reloads core, selectProxy rejects HTTP 400, backup/ruleset/subscription guards hold',
      () async {
    // 1. ClashApiClient.selectProxy throws HttpException on HTTP 400
    final mockClash = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => mockClash.close(force: true));
    mockClash.listen((req) async {
      req.response.statusCode = HttpStatus.badRequest;
      req.response.write('{"message":"Proxy not exist"}');
      await req.response.close();
    });
    final apiClient = ClashApiClient(port: mockClash.port, secret: 'sec');
    addTearDown(apiClient.close);
    await expectLater(
      apiClient.selectProxy('proxy', 'missing_outbound'),
      throwsA(isA<HttpException>()),
    );

    // 2. SubscriptionParser.fetchRemote(requireProxy: true) blocks direct connection
    var directHits = 0;
    final mockSub = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => mockSub.close(force: true));
    mockSub.listen((req) async {
      directHits++;
      req.response.statusCode = 200;
      req.response.write('vless://11111111-2222-3333-4444-555555555555@1.1.1.1:443#Node1');
      await req.response.close();
    });
    await expectLater(
      SubscriptionParser.fetchRemote(
        url: 'http://127.0.0.1:${mockSub.port}/sub',
        groupId: 'g1',
        localProxyPort: null,
        requireProxy: true,
      ),
      throwsA(isA<StateError>()),
    );
    expect(directHits, 0);

    // 3. AppRepository.parseBackupJson rejects empty `{}` and foreign JSON, and importBackupJson awaits disk & rolls back on error
    final tempDir = await Directory.systemTemp.createTemp('axiom_guard_test_');
    addTearDown(() => tempDir.delete(recursive: true));
    final repo = AppRepository(storageDir: tempDir);

    expect(() => repo.parseBackupJson('{}'), throwsFormatException);
    expect(
      () => repo.parseBackupJson('{"inbounds":[],"outbounds":[]}'),
      throwsFormatException,
    );
    expect(
      () => repo.parseBackupJson('{"groups":"invalid","nodes":[],"settings":{}}'),
      throwsFormatException,
    );
    expect(
      () => repo.parseBackupJson('{"groups":[{"id":""}],"nodes":[],"settings":{}}'),
      throwsFormatException,
    );

    const validSnap = AppDataSnapshot(
      groups: [SubscriptionGroup(id: 'g_a', name: 'Group A')],
      nodes: [
        ProxyNode(
          id: 'n_a',
          groupId: 'g_a',
          name: 'HK-01',
          protocol: ProxyProtocol.vless,
          server: 'hk.example.com',
          port: 443,
          uuid: '11111111-2222-3333-4444-555555555555',
        ),
      ],
      routing: RoutingAndDnsConfig(),
      settings: AppSettings(selectedGroupId: 'g_a', selectedNodeId: 'n_a'),
    );
    final exported = repo.exportBackupJson(validSnap);
    final reparsed = repo.parseBackupJson(exported);
    expect(reparsed.groups.single.id, 'g_a');
    expect(reparsed.nodes.single.id, 'n_a');

    // Verify synchronous disk write on importBackupJson + rollback on save failure
    final okContainer = ProviderContainer(
      overrides: [
        preloadedBootstrapProvider.overrideWithValue(
          PreloadedAppBootstrap(
            repository: repo,
            snapshot: AppDataSnapshot.initial(),
          ),
        ),
        appStateProvider.overrideWith(_DeferredInitAppStateNotifier.new),
      ],
    );
    addTearDown(okContainer.dispose);
    okContainer.read(appStateProvider);
    await okContainer.read(appStateProvider.notifier).importBackupJson(exported);
    final storeFile =
        File('${tempDir.path}${Platform.pathSeparator}mifan_store.json');
    expect(await storeFile.exists(), isTrue);
    expect(await storeFile.readAsString(), contains('"g_a"'));

    final failingRepo = _FailingSaveRepository(storageDir: tempDir);
    final failContainer = ProviderContainer(
      overrides: [
        preloadedBootstrapProvider.overrideWithValue(
          PreloadedAppBootstrap(
            repository: failingRepo,
            snapshot: AppDataSnapshot.initial(),
          ),
        ),
        appStateProvider.overrideWith(_DeferredInitAppStateNotifier.new),
      ],
    );
    addTearDown(failContainer.dispose);
    failContainer.read(appStateProvider);
    await expectLater(
      failContainer.read(appStateProvider.notifier).importBackupJson(exported),
      throwsA(isA<FileSystemException>()),
    );
    // State must roll back to initial snapshot when disk write fails!
    expect(
      failContainer.read(appStateProvider).data.groups.single.id,
      'default',
    );

    // 4. RulesetManager.isValidSrsBytes & replaceRulesetFileSafely preserve old ruleset on failure
    final realSrsBytes =
        await File('assets/rulesets/geoip-private.srs').readAsBytes();
    expect(RulesetManager.isValidSrsBytes(realSrsBytes), isTrue);
    expect(
      RulesetManager.isValidSrsBytes(
        utf8.encode('<html><body>502 Bad Gateway</body></html>'),
      ),
      isFalse,
    );
    expect(
      RulesetManager.isValidSrsBytes([0x53, 0x52, 0x53, 0x02, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07]),
      isFalse,
    );

    final destSrs = File('${tempDir.path}${Platform.pathSeparator}test.srs');
    await destSrs.writeAsBytes(realSrsBytes, flush: true);
    final missingTmp =
        File('${tempDir.path}${Platform.pathSeparator}missing.srs.tmp');
    await expectLater(
      RulesetManager.replaceRulesetFileSafely(missingTmp, destSrs),
      throwsA(isA<FileSystemException>()),
    );
    expect(await destSrs.exists(), isTrue);
    expect(await destSrs.length(), realSrsBytes.length);

    // 5. Cross-group live switch (`selectGroup` & `selectNode`) + mid-batch disconnect guard
    final fakeAdapter = _FakeLiveCoreAdapter();
    addTearDown(fakeAdapter.dispose);
    final multiGroupSnap = AppDataSnapshot(
      groups: [
        SubscriptionGroup(
          id: 'g1',
          name: 'Group 1',
          url: 'http://127.0.0.1:${mockSub.port}/sub1',
        ),
        SubscriptionGroup(
          id: 'g2',
          name: 'Group 2',
          url: 'http://127.0.0.1:${mockSub.port}/sub2',
        ),
      ],
      nodes: const [
        ProxyNode(
          id: 'n1',
          groupId: 'g1',
          name: 'SG-01',
          protocol: ProxyProtocol.vless,
          server: 'sg.example.com',
          port: 443,
          uuid: '11111111-2222-3333-4444-555555555555',
        ),
        ProxyNode(
          id: 'n2',
          groupId: 'g2',
          name: 'JP-01',
          protocol: ProxyProtocol.vless,
          server: 'jp.example.com',
          port: 443,
          uuid: '22222222-2222-3333-4444-555555555555',
        ),
      ],
      routing: const RoutingAndDnsConfig(),
      settings: const AppSettings(
        selectedGroupId: 'g1',
        selectedNodeId: 'n1',
        updateSubOnlyWhenConnected: true,
      ),
    );
    final liveContainer = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(
          () => _FakeAdapterNotifier(multiGroupSnap, fakeAdapter),
        ),
      ],
    );
    addTearDown(liveContainer.dispose);
    final notifier = liveContainer.read(appStateProvider.notifier);
    await notifier.connect();
    expect(fakeAdapter.startedNodeNames, ['SG-01']);

    // Switching group while connected is preview-only: keeps SG-01 active without interrupting tunnel!
    await notifier.selectGroup('g2');
    expect(fakeAdapter.startedNodeNames, ['SG-01']);
    expect(liveContainer.read(appStateProvider).activeGroup.id, 'g2');
    expect(liveContainer.read(appStateProvider).connectionGroup.id, 'g1');
    expect(liveContainer.read(appStateProvider).isPreviewingOtherGroup, isTrue);
    expect(liveContainer.read(appStateProvider).activeNode?.id, 'n1');

    // Explicitly selecting a node in Group 2 commits Group 2 and reloads core onto JP-01!
    await notifier.selectNode('n2');
    expect(fakeAdapter.startedNodeNames, ['SG-01', 'JP-01']);
    expect(liveContainer.read(appStateProvider).connectionGroup.id, 'g2');
    expect(liveContainer.read(appStateProvider).isPreviewingOtherGroup, isFalse);
    expect(liveContainer.read(appStateProvider).activeNode?.id, 'n2');

    // Selecting a node belonging to Group 1 while running Group 2 reloads core immediately onto SG-01!
    await notifier.selectNode('n1');
    expect(fakeAdapter.startedNodeNames, ['SG-01', 'JP-01', 'SG-01']);
    expect(liveContainer.read(appStateProvider).activeNode?.id, 'n1');

    // Disconnect and verify batch refresh refuses direct HTTP requests
    await notifier.disconnect();
    directHits = 0;
    final batchRes = await notifier.refreshAllSubscriptions();
    expect(batchRes.failed, 2);
    expect(directHits, 0);
  });

  test(
      'Local YAML/JSON/TXT file import from disk creates dedicated group & preserves full-profile switching',
      () async {
    expect(
      AppStateNotifier.suggestGroupNameFromFileName(
        r'C:\Users\me\edge_hk.yaml',
      ),
      'edge_hk',
    );
    expect(
      AppStateNotifier.suggestGroupNameFromFileName(
        '/sdcard/Download/nodes.yml',
      ),
      'nodes',
    );
    expect(AppStateNotifier.suggestGroupNameFromFileName(''), 'Local Profile');

    final tempDir = await Directory.systemTemp.createTemp('axiom_local_yaml_');
    addTearDown(() => tempDir.delete(recursive: true));
    final repo = AppRepository(storageDir: tempDir);
    final container = ProviderContainer(
      overrides: [
        preloadedBootstrapProvider.overrideWithValue(
          PreloadedAppBootstrap(
            repository: repo,
            snapshot: AppDataSnapshot.initial(),
          ),
        ),
        appStateProvider.overrideWith(_DeferredInitAppStateNotifier.new),
      ],
    );
    addTearDown(container.dispose);
    container.read(appStateProvider);
    final notifier = container.read(appStateProvider.notifier);

    // Direct disk-path import (simulates Windows drag-and-drop)
    final yamlFile =
        File('${tempDir.path}${Platform.pathSeparator}my_clash.yaml');
    await yamlFile.writeAsString(_sampleClashYaml, flush: true);
    final dropRes = await notifier.importLocalProfileFromPath(yamlFile.path);
    expect(dropRes.error, isNull);
    expect(dropRes.groupName, 'my_clash');
    expect(dropRes.importedCount, 2);
    expect(dropRes.importedFullProfile, isFalse);

    final importedGrp = container
        .read(appStateProvider)
        .data
        .groups
        .firstWhere((g) => g.name == 'my_clash');
    expect(importedGrp.rawFormat, RawProfileFormat.clashYaml);
    expect(importedGrp.rawContent, isNotNull);
    expect(container.read(appStateProvider).lastNotice, contains('my_clash'));
  });

  testWidgets(
      'Local profile import dialog & Dashboard/Subscriptions entry points work cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(
          () => _CustomUiStateNotifier(
            AppUiState(
              data: AppDataSnapshot.initial(),
              initialized: true,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    // 1. Confirmation dialog flow: import Clash YAML as Full Profile
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: const AppSettings()),
          home: Scaffold(
            body: Consumer(
              builder: (ctx, ref, _) => Center(
                child: FilledButton(
                  onPressed: () => confirmAndImportLocalProfile(
                    ctx,
                    ref,
                    fileName: 'office_rules.yaml',
                    content: _sampleClashYaml,
                  ),
                  child: const Text('OPEN_IMPORT'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_IMPORT'));
    await tester.pumpAndSettle();

    expect(find.text('Import Local File'), findsOneWidget);
    expect(find.text('office_rules.yaml'), findsOneWidget);
    expect(find.text('Clash YAML · 2 nodes'), findsOneWidget);
    expect(find.text('Node List'), findsOneWidget);
    expect(find.text('Full Profile'), findsOneWidget);

    await tester.tap(find.text('Full Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();

    final officeGrp = container
        .read(appStateProvider)
        .data
        .groups
        .firstWhere((g) => g.name == 'office_rules');
    expect(officeGrp.isFullProfile, isTrue);
    expect(officeGrp.rawFormat, RawProfileFormat.clashYaml);

    // 2. Subscriptions AppBar & Dashboard '+' menu both expose local file import
    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: const ValueKey('subscriptions-entry-test'),
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: const AppSettings()),
          home: const SubscriptionsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Import File'), findsOneWidget);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: const ValueKey('dashboard-entry-test'),
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: const AppSettings()),
          home: const DashboardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Import or Create'));
    await tester.pumpAndSettle();
    expect(find.text('Import Local File'), findsOneWidget);
  });

  testWidgets(
      'Dashboard expressive connect morph, 4-tier WCAG latency colors, N/A/Timeout, and expanded Fastest pill',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const grp = SubscriptionGroup(
      id: 'g_opt',
      name: 'Core Edge',
      url: 'https://edge.example.com',
    );
    const nodes = [
      ProxyNode(
        id: 'hk1',
        groupId: 'g_opt',
        name: '[ipv6-HK-A-Transit-Dedicated-01]',
        protocol: ProxyProtocol.hysteria2,
        server: 'hk1.example.com',
        port: 443,
        latencyMs: 605,
      ),
      ProxyNode(
        id: 'hk2',
        groupId: 'g_opt',
        name: 'Hong Kong Dedicated 02',
        protocol: ProxyProtocol.vless,
        server: 'hk2.example.com',
        port: 443,
        latencyMs: 142,
      ),
      ProxyNode(
        id: 'hk3',
        groupId: 'g_opt',
        name: 'Hong Kong Backup 03',
        protocol: ProxyProtocol.trojan,
        server: 'hk3.example.com',
        port: 443,
      ),
      ProxyNode(
        id: 'hk4',
        groupId: 'g_opt',
        name: 'Hong Kong Test 04',
        protocol: ProxyProtocol.shadowsocks,
        server: 'hk4.example.com',
        port: 443,
        latencyMs: -1,
      ),
    ];

    final snap = AppDataSnapshot.initial().copyWith(
      groups: const [grp],
      nodes: nodes,
      settings: const AppSettings(selectedGroupId: 'g_opt', selectedNodeId: 'hk1'),
    );
    final container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(
          () => _CustomUiStateNotifier(AppUiState(data: snap, initialized: true)),
        ),
      ],
    );
    addTearDown(container.dispose);

    late Color fastColor;
    late Color midColor;
    late Color slowColor;
    late Color timeoutColor;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: const ValueKey('dashboard-opt-test'),
        container: container,
        child: MaterialApp(
          theme: MifanTheme.light(settings: snap.settings),
          home: Builder(
            builder: (ctx) {
              fastColor = MifanTheme.latencyColor(142, ctx);
              midColor = MifanTheme.latencyColor(512, ctx);
              slowColor = MifanTheme.latencyColor(605, ctx);
              timeoutColor = MifanTheme.latencyColor(-1, ctx);
              return const DashboardScreen();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 4-tier WCAG AA latency colors distinguish 605ms slow from timeout red
    expect(fastColor, const Color(0xFF15803D));
    expect(midColor, const Color(0xFFB45309));
    expect(slowColor, const Color(0xFFC2410C));
    expect(timeoutColor, const Color(0xFFDC2626));

    // Hero idle zero-text actuator, idle throughput readout, stripped [] title, N/A & Timeout labels, and expanded Fastest button
    expect(find.byType(AxiomLaunchActuator), findsOneWidget);
    expect(find.text('\u2191 0.0 KB/s'), findsOneWidget);
    expect(find.text('ipv6-HK-A-Transit-Dedicated-01'), findsAtLeastNWidgets(1));
    expect(find.text('N/A'), findsOneWidget);
    expect(find.text('Timeout'), findsOneWidget);
    expect(find.text('Fastest 142ms'), findsOneWidget);

    // Tapping Fastest switches active node to hk2 (142ms)
    await tester.tap(find.text('Fastest 142ms'));
    await tester.pumpAndSettle();
    expect(container.read(appStateProvider).data.settings.selectedNodeId, 'hk2');

    // Collapsing Hong Kong reveals concise `Active` badge and static `Best 142ms`
    await tester.tap(find.text('Hong Kong'));
    await tester.pumpAndSettle();
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Best 142ms'), findsOneWidget);
    expect(find.text('Fastest 142ms'), findsNothing);

    // Live morph transition: disconnected -> connecting -> connected -> disconnected settles cleanly
    final notifier =
        container.read(appStateProvider.notifier) as _CustomUiStateNotifier;
    notifier.setConnectionStateForTest(VpnConnectionState.connecting);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.takeException(), isNull);
    notifier.setConnectionStateForTest(VpnConnectionState.connected);
    await tester.pump(const Duration(milliseconds: 560));
    expect(find.text('Connected'), findsOneWidget);
    notifier.setConnectionStateForTest(VpnConnectionState.disconnected);
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'In-app bilingual language switching toggles live between English and Simplified Chinese without losing tab state or overflowing',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      AppI18n.setLanguage(AppLanguage.en);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    AppI18n.ensureLoadedSyncForTests();
    await tester.runAsync(() => AppI18n.ensureLoaded());
    await AppI18n.ensureLoaded();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(_TestAppStateNotifier.new),
        ],
        child: const MifanApp(),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Boots in English by default with all 4 shell tabs visible
    expect(AppI18n.language, AppLanguage.en);
    expect(find.text('Nodes'), findsOneWidget);
    expect(find.text('Profiles'), findsOneWidget);
    expect(find.text('Routing'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 2. Navigate to Settings and switch language to Simplified Chinese
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);

    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    expect(find.text(AppI18n.zhNativeLabel), findsOneWidget);

    await tester.tap(find.text(AppI18n.zhNativeLabel));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 3. Verify live switch to Simplified Chinese while preserving active Settings tab
    expect(AppI18n.language, AppLanguage.zh);
    final zhNodes = AppI18n.translate('Nodes');
    final zhProfiles = AppI18n.translate('Profiles');
    final zhRouting = AppI18n.translate('Routing');
    final zhSettings = AppI18n.translate('Settings');
    final zhAppearance = AppI18n.translate('Appearance');
    final zhLanguage = AppI18n.translate('Language');
    expect(zhSettings, isNot('Settings'));
    expect(find.text(zhNodes), findsOneWidget);
    expect(find.text(zhProfiles), findsOneWidget);
    expect(find.text(zhRouting), findsOneWidget);
    expect(find.text(zhSettings), findsAtLeastNWidgets(1));
    expect(find.text(zhAppearance), findsOneWidget);
    expect(find.text(zhLanguage), findsOneWidget);
    expect(find.text('Appearance'), findsNothing);

    // 4. Switch back to English via ThemeScreen inline language segmented button & verify clean return
    await tester.tap(find.text(zhAppearance));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(AppI18n.language, AppLanguage.en);
    expect(find.text('Theme Mode'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Nodes'), findsOneWidget);
    expect(find.text('Profiles'), findsOneWidget);
    expect(find.text('Routing'), findsOneWidget);
    expect(find.text('Settings'), findsAtLeastNWidgets(1));
  });

  testWidgets(
      'Desktop Command Deck keeps Node Latency and Exit IP X-coordinates fixed when liveTrafficProvider surges',
      (tester) async {
    tester.view.physicalSize = const Size(1180, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    const node = ProxyNode(
      id: 'hk_edge_1',
      groupId: 'sub_1',
      name: 'HK-Edge-01',
      protocol: ProxyProtocol.vless,
      server: 'hk1.example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
      latencyMs: 42,
    );
    final snap = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(
          id: 'sub_1',
          name: 'Core Edge',
          url: 'https://edge.example.com/sub',
        ),
      ],
      nodes: const [node],
      settings: const AppSettings(
        selectedGroupId: 'sub_1',
        selectedNodeId: 'hk_edge_1',
      ),
    );
    final connectedState = AppUiState(
      data: snap,
      initialized: true,
      connectionState: VpnConnectionState.connected,
      traffic: const TrafficSnapshot(upBytesPerSec: 0, downBytesPerSec: 0),
      exitIp: ExitIpInfo(
        ip: '203.0.113.88',
        countryCode: 'HK',
        probedAt: DateTime(2026, 12, 1),
      ),
    );

    final container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(
          () => _CustomUiStateNotifier(connectedState),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MifanApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 520));
    expect(tester.takeException(), isNull);
    expect(container.read(liveTrafficProvider).downBytesPerSec, 0);

    final latencyXBefore = tester.getTopLeft(find.text('Node Latency')).dx;
    final exitIpXBefore = tester.getTopLeft(find.text('Exit IP')).dx;
    final ipValXBefore = tester.getTopLeft(find.text('203.0.113.88')).dx;

    final notifier =
        container.read(appStateProvider.notifier) as _CustomUiStateNotifier;
    notifier.setTrafficForTest(
      const TrafficSnapshot(
        upBytesPerSec: 98765432,
        downBytesPerSec: 98765432,
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(container.read(liveTrafficProvider).downBytesPerSec, 98765432);

    final latencyXAfter = tester.getTopLeft(find.text('Node Latency')).dx;
    final exitIpXAfter = tester.getTopLeft(find.text('Exit IP')).dx;
    final ipValXAfter = tester.getTopLeft(find.text('203.0.113.88')).dx;

    expect(latencyXAfter, latencyXBefore);
    expect(exitIpXAfter, exitIpXBefore);
    expect(ipValXAfter, ipValXBefore);
  });
}

class _CustomUiStateNotifier extends AppStateNotifier {
  _CustomUiStateNotifier(this._initial);

  final AppUiState _initial;

  @override
  AppUiState build() => _initial;

  @override
  Future<void> initialize() async {}

  void setConnectionStateForTest(VpnConnectionState next) {
    state = state.copyWith(connectionState: next);
  }

  void setTrafficForTest(TrafficSnapshot next) {
    state = state.copyWith(traffic: next);
  }
}

class _DeferredInitAppStateNotifier extends AppStateNotifier {
  @override
  Future<void> initialize() async {
    // Intentionally deferred so tests can inspect pre-init Frame 1 state.
  }
}

class _FailingSaveRepository extends AppRepository {
  _FailingSaveRepository({required super.storageDir});

  @override
  Future<void> save(AppDataSnapshot snapshot) async {
    throw const FileSystemException('Simulated disk full');
  }
}

class _FakeLiveCoreAdapter implements ProxyCoreAdapter {
  final _stateCtrl = StreamController<VpnConnectionState>.broadcast();
  final _logCtrl = StreamController<CoreLogEntry>.broadcast();
  final List<String> startedNodeNames = <String>[];
  VpnConnectionState _status = VpnConnectionState.disconnected;

  @override
  CoreEngineType get engineType => CoreEngineType.singBox;

  @override
  String get displayName => 'fake-sing-box';

  @override
  bool get isAvailableOnCurrentPlatform => true;

  @override
  Stream<VpnConnectionState> get stateStream => _stateCtrl.stream;

  @override
  Stream<CoreLogEntry> get bootstrapLogStream => _logCtrl.stream;

  @override
  Future<void> start(CoreStartRequest request) async {
    _status = VpnConnectionState.connecting;
    _stateCtrl.add(_status);
    startedNodeNames.add(request.nodeDisplayName);
    _status = VpnConnectionState.connected;
    _stateCtrl.add(_status);
  }

  @override
  Future<void> stop() async {
    _status = VpnConnectionState.disconnected;
    _stateCtrl.add(_status);
  }

  @override
  Future<VpnConnectionState> queryStatus() async => _status;

  @override
  Future<void> dispose() async {
    await _stateCtrl.close();
    await _logCtrl.close();
  }
}

class _FakeAdapterNotifier extends AppStateNotifier {
  _FakeAdapterNotifier(this._snap, this._adapter);

  final AppDataSnapshot _snap;
  final ProxyCoreAdapter _adapter;

  @override
  AppUiState build() {
    final init = super.build();
    attachTestAdapter(_adapter);
    return init.copyWith(data: _snap, initialized: true);
  }

  @override
  Future<void> initialize() async {}
}
