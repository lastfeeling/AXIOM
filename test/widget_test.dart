import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/core/compiler/full_clash_compiler.dart';
import 'package:mifan/core/compiler/singbox_config_compiler.dart';
import 'package:mifan/core/parser/profile_structure_parser.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/main.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/routing_config.dart';
import 'package:mifan/models/subscription_group.dart';
import 'package:mifan/ui/liquid_glass/droplet_nav_bar.dart';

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
  - name: "节点选择"
    type: select
    proxies:
      - JP-01
      - US-01
  - name: "AI 专用"
    type: select
    proxies:
      - US-01
      - JP-01
rules:
  - DOMAIN-SUFFIX,openai.com,AI 专用
  - GEOIP,CN,DIRECT
  - MATCH,节点选择
''';

class _TestAppStateNotifier extends AppStateNotifier {
  @override
  AppUiState build() {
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
      name: '机场完整配置',
      profileMode: ProfileMode.fullProfile,
      rawFormat: RawProfileFormat.clashYaml,
      rawContent: _sampleClashYaml,
    );
    final init = AppDataSnapshot.initial().copyWith(
      groups: const [
        SubscriptionGroup(id: 'default', name: '默认分组'),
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

    // 1. AXIOM branding + CoolApk-style Crystal Water-Droplet Nav Bar
    expect(find.text('AXIOM'), findsOneWidget);
    expect(find.byType(DropletLiquidGlassNavBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('JP-Tokyo-REALITY'), findsAtLeastNWidgets(1));

    // 2. Switch to Full Profile group BEFORE connecting -> immediately shows policy groups,测真延迟 & rules!
    await tester.tap(find.text('机场完整配置'));
    await tester.pumpAndSettle();
    expect(find.text('节点选择'), findsOneWidget);
    expect(find.text('AI 专用'), findsOneWidget);
    expect(find.text('测真延迟'), findsOneWidget);

    // Pre-select US-01 offline inside 节点选择 -> activeDisplayNodeName updates to US-01!
    await tester.tap(find.text('US-01').first);
    await tester.pumpAndSettle();

    // Inspect rules tab offline
    await tester.tap(find.text('分流规则 (3)'));
    await tester.pumpAndSettle();
    expect(find.text('openai.com'), findsOneWidget);

    // 3. Test press-down swell + spring slide on Crystal Water-Droplet Nav Bar (`订阅` & `分流` tabs)
    await tester.tap(find.text('订阅'));
    await tester.pumpAndSettle();
    expect(find.text('添加订阅'), findsOneWidget);

    final routeTabCenter = tester.getCenter(find.text('分流'));
    final gesture = await tester.startGesture(routeTabCenter);
    await tester.pump(const Duration(milliseconds: 80));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('AI 大模型服务'), findsOneWidget);
    expect(find.text('广告与隐私追踪拦截'), findsOneWidget);

    // 4. Switch to Settings and verify 实时监控与内核日志 + Liquid Glass toggle
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('实时监控与内核日志'), findsOneWidget);
    expect(find.text('液态玻璃界面 (Liquid Glass)'), findsOneWidget);
    await tester.tap(find.text('液态玻璃界面 (Liquid Glass)'));
    await tester.pumpAndSettle();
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
    // Legacy 9000 MTU must be clamped to 1400 on Android, gvisor stack & dual-stack IPv6 TUN address!
    expect(tun['mtu'], 1400);
    expect(tun['stack'], 'gvisor');
    expect((tun['address'] as List<dynamic>), contains('fdfe:dcba:9876::1/126'));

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
    expect(find.text('系统代理'), findsAtLeastNWidgets(1));
    expect(find.text('TUN 网卡'), findsAtLeastNWidgets(1));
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
}
