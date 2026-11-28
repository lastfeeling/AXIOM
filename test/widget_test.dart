import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/main.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';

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
    final init = AppDataSnapshot.initial().copyWith(
      nodes: const [sampleNode],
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
  testWidgets('MifanApp renders mobile NavigationBar and node card', (tester) async {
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

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('JP-Tokyo-REALITY'), findsAtLeastNWidgets(1));
    expect(find.text('68ms'), findsOneWidget);
    expect(find.text('连接'), findsOneWidget);

    // Switch to Routing & DNS tab
    await tester.tap(find.text('分流'));
    await tester.pumpAndSettle();
    expect(find.text('分流与 DNS'), findsOneWidget);
    expect(find.text('Real-IP 防污染'), findsOneWidget);
    expect(find.text('FakeIP 极速'), findsOneWidget);
  });

  testWidgets('MifanApp adapts to desktop NavigationRail on wide screens', (tester) async {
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
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('JP-Tokyo-REALITY'), findsAtLeastNWidgets(1));
  });

  test('AppRepository saves and restores full snapshot atomically', () async {
    final tmp = Directory.systemTemp.createTempSync('mifan_repo_test_');
    try {
      final repo = AppRepository(storageDir: tmp);
      final snap = AppDataSnapshot.initial().copyWith(
        nodes: const [
          ProxyNode(
            id: 'n1',
            groupId: 'default',
            name: 'SG-HY2',
            protocol: ProxyProtocol.hysteria2,
            server: 'sg.example.com',
            port: 443,
            password: 'pw',
          ),
        ],
      );
      await repo.save(snap);
      final restored = await repo.load();
      expect(restored.nodes.length, 1);
      expect(restored.nodes.first.name, 'SG-HY2');
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
