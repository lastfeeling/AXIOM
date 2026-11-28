import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/main.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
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

    // 1. Streamlined 4-tab CoolApk-style DropletLiquidGlassNavBar
    expect(find.byType(DropletLiquidGlassNavBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('JP-Tokyo-REALITY'), findsAtLeastNWidgets(1));

    // 2. Switch to Full Profile group BEFORE connecting -> immediately shows policy groups & rules!
    await tester.tap(find.text('机场完整配置'));
    await tester.pumpAndSettle();
    expect(find.text('节点选择'), findsOneWidget);
    expect(find.text('AI 专用'), findsOneWidget);

    // Pre-select US-01 offline inside 节点选择
    await tester.tap(find.text('US-01').first);
    await tester.pumpAndSettle();

    // Inspect rules tab offline
    await tester.tap(find.text('分流规则 (3)'));
    await tester.pumpAndSettle();
    expect(find.text('openai.com'), findsOneWidget);

    // 3. Switch to Built-in Curated Rules tab via droplet bar
    await tester.tap(find.text('分流'));
    await tester.pumpAndSettle();
    expect(find.text('AI 大模型服务'), findsOneWidget);
    expect(find.text('广告与隐私追踪拦截'), findsOneWidget);

    // 4. Switch to Settings and toggle Liquid Glass off
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('液态玻璃界面 (Liquid Glass)'), findsOneWidget);
    await tester.tap(find.text('液态玻璃界面 (Liquid Glass)'));
    await tester.pumpAndSettle();
  });

  testWidgets('adapts to NavigationRail on wide screens', (tester) async {
    tester.view.physicalSize = const Size(1100, 760);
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

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(DropletLiquidGlassNavBar), findsNothing);
  });

  test('AppRepository persists liquidGlassEnabled and selectedGroupOverrides', () async {
    final tmp = Directory.systemTemp.createTempSync('mifan_repo_test_');
    try {
      final repo = AppRepository(storageDir: tmp);
      final snap = AppDataSnapshot.initial().copyWith(
        groups: const [
          SubscriptionGroup(
            id: 'g1',
            name: 'Full',
            profileMode: ProfileMode.fullProfile,
            selectedGroupOverrides: {'AI': 'US-01'},
          ),
        ],
        settings: const AppSettings(liquidGlassEnabled: false),
      );
      await repo.save(snap);
      final restored = await repo.load();
      expect(restored.settings.liquidGlassEnabled, isFalse);
      expect(restored.groups.first.selectedGroupOverrides['AI'], 'US-01');
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
