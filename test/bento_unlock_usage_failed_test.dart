import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/app/providers.dart';
import 'package:mifan/app/theme.dart';
import 'package:mifan/core/clash_api/exit_ip_prober.dart';
import 'package:mifan/core/clash_api/failed_connection_parser.dart';
import 'package:mifan/core/clash_api/service_unlock_prober.dart';
import 'package:mifan/core/storage/app_repository.dart';
import 'package:mifan/core/storage/traffic_stats_tracker.dart';
import 'package:mifan/features/connections_logs/connections_logs_screen.dart';
import 'package:mifan/features/dashboard/dashboard_widgets.dart';
import 'package:mifan/models/app_settings.dart';
import 'package:mifan/models/proxy_node.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/subscription_group.dart';
import 'package:mifan/models/telemetry.dart';
import 'package:mifan/ui/icons/service_brand_icons.dart';

void main() {
  group('ServiceUnlockProber & AppSettings customization', () {
    test('parses Cloudflare trace and evaluates split-routed AI services', () {
      const traceBody = 'fl=29f12\nh=chatgpt.com\nip=103.84.216.9\nloc=SG\n';
      final trace = ServiceUnlockProber.parseCloudflareTrace(traceBody);
      expect(trace.loc, 'SG');
      expect(trace.ip, '103.84.216.9');

      final gptSg = ServiceUnlockProber.evaluateChatGpt(
        loc: trace.loc,
        ip: trace.ip,
        apiStatusCode: 200,
      );
      expect(gptSg.status, UnlockStatus.unlocked);
      expect(gptSg.badgeText, 'SG');
      expect(gptSg.detailText, '103.84.216.9');

      final gptHk = ServiceUnlockProber.evaluateChatGpt(
        loc: 'HK',
        ip: '218.190.242.17',
        apiStatusCode: 200,
      );
      expect(gptHk.status, UnlockStatus.restricted);
      expect(gptHk.badgeText, 'Restricted');

      final claudeSg = ServiceUnlockProber.evaluateClaude(
        loc: 'SG',
        ip: '103.84.216.9',
        pageStatusCode: 200,
      );
      expect(claudeSg.status, UnlockStatus.unlocked);

      final claudeHk = ServiceUnlockProber.evaluateClaude(
        loc: 'HK',
        ip: '218.190.242.17',
        pageStatusCode: 200,
      );
      expect(claudeHk.status, UnlockStatus.restricted);
    });

    test('evaluates Gemini, Netflix 2-stage, and YouTube region extraction', () {
      final gemRestricted = ServiceUnlockProber.evaluateGemini(
        statusCode: 200,
        finalUrlOrLocation: 'https://gemini.google.com/faq',
        bodyHead: '<html></html>',
      );
      expect(gemRestricted.status, UnlockStatus.restricted);

      final gemOk = ServiceUnlockProber.evaluateGemini(
        statusCode: 200,
        finalUrlOrLocation: 'https://gemini.google.com/app',
        bodyHead: '[[",2,1,200,"TWN""]]',
      );
      expect(gemOk.status, UnlockStatus.unlocked);
      expect(gemOk.normalizedRegion, 'TW');
      expect(gemOk.statusLabel, 'Available');

      final gemApiOk = ServiceUnlockProber.evaluateGeminiApi(
        apiStatusCode: 400,
        apiBody: '{"error":{"status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}',
        studioStatusCode: 302,
        studioLocation: 'https://aistudio.google.com/welcome',
        regionCode: 'TW',
      );
      expect(gemApiOk.status, UnlockStatus.unlocked);
      expect(gemApiOk.normalizedRegion, 'TW');
      // Split-route safeguard: discards mismatched restricted region when Gemini itself is unlocked
      final gemSplitUnlocked = ServiceUnlockProber.evaluateGeminiApi(
        apiStatusCode: 400,
        apiBody: '{"error":{"details":[{"reason":"API_KEY_INVALID"}]}}',
        regionCode: 'HK',
      );
      expect(gemSplitUnlocked.status, UnlockStatus.unlocked);
      expect(gemSplitUnlocked.normalizedRegion, '');

      final gemApiBlocked = ServiceUnlockProber.evaluateGeminiApi(
        apiStatusCode: 400,
        apiBody: '{"error":{"message":"User location is not supported for the API use.","status":"FAILED_PRECONDITION"}}',
      );
      expect(gemApiBlocked.status, UnlockStatus.restricted);

      final gemFailed = ServiceUnlockResult(
        service: UnlockServiceId.gemini,
        status: UnlockStatus.failed,
        probedAt: DateTime(2026, 12, 19),
      );
      expect(gemFailed.badgeText, 'Timeout');
      expect(gemFailed.detailText, '');

      final nfFull = ServiceUnlockProber.evaluateNetflix(
        licensedStatus: 302,
        licensedLocation: 'https://www.netflix.com/us-en/title/81280792',
      );
      expect(nfFull.status, UnlockStatus.unlocked);
      expect(nfFull.normalizedRegion, 'US');

      final nfOriginals = ServiceUnlockProber.evaluateNetflix(
        licensedStatus: 404,
        originalStatus: 302,
        originalLocation: 'https://www.netflix.com/hk-en/title/80018499',
      );
      expect(nfOriginals.status, UnlockStatus.partial);
      expect(nfOriginals.normalizedRegion, 'HK');
      expect(nfOriginals.badgeText, 'Originals');

      final ytHk = ServiceUnlockProber.evaluateYouTube(
        statusCode: 200,
        finalUrl: 'https://www.youtube.com/premium',
        bodyHead: '{"INNERTUBE_CONTEXT":{"client":{"GL":"HK"}}}',
      );
      expect(ytHk.status, UnlockStatus.unlocked);
      expect(ytHk.normalizedRegion, 'HK');
    });

    test('preserves empty unlockCheckServices list across JSON round-trip', () {
      const emptySettings = AppSettings(unlockCheckServices: <String>[]);
      final restoredEmpty = AppSettings.fromJson(emptySettings.toJson());
      expect(restoredEmpty.unlockCheckServices, isEmpty);

      const customSettings = AppSettings(
        unlockCheckServices: <String>['youtube', 'chatgpt', 'grok'],
      );
      final restoredCustom = AppSettings.fromJson(customSettings.toJson());
      expect(
        UnlockServiceId.resolveSelected(restoredCustom.unlockCheckServices),
        [
          UnlockServiceId.chatgpt,
          UnlockServiceId.grok,
          UnlockServiceId.youtube,
        ],
      );
    });

    testWidgets('all 10 UnlockServiceId brand SVG icons render cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Wrap(
              children: [
                for (final svc in UnlockServiceId.values)
                  ServiceBrandIcon.forUnlockService(service: svc, size: 28),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(ServiceBrandIcon),
        findsNWidgets(UnlockServiceId.values.length),
      );
    });
  });

  group('FailedConnectionParser', () {
    test('extracts unreachable IPv6 dial error, DNS failure, and rejection', () {
      final now = DateTime(2026, 12, 19, 12, 0, 0);
      final unreachable = FailedConnectionParser.tryParse(
        CoreLogEntry(
          timestamp: now,
          level: 'error',
          message:
              'ERROR[0042] [189231 14ms] connection: open connection to sf3-ttcdn-tos.pstatp.com:443 using outbound/vless[HK-05]: dial tcp [240e:978:201::12]:443: connectex: A socket operation was attempted to an unreachable network.',
        ),
      );
      expect(unreachable, isNotNull);
      expect(unreachable!.host, 'sf3-ttcdn-tos.pstatp.com');
      expect(unreachable.destinationPort, '443');
      expect(unreachable.outbound, 'HK-05');
      expect(unreachable.reasonCode, FailedReasonCode.unreachable);

      final dnsFail = FailedConnectionParser.tryParse(
        CoreLogEntry(
          timestamp: now,
          level: 'error',
          message:
              'ERROR[0051] dns: exchange failed for api.openai.com. IN AAAA: i/o timeout',
        ),
      );
      expect(dnsFail, isNotNull);
      expect(dnsFail!.host, 'api.openai.com');
      expect(dnsFail.reasonCode, FailedReasonCode.dns);

      final rejected = FailedConnectionParser.tryParse(
        CoreLogEntry(
          timestamp: now,
          level: 'warn',
          message:
              'WARN[0060] inbound/tun[tun-in]: connection to pagead2.googlesyndication.com:443 rule-set=geosite-category-ads-all reject',
        ),
      );
      expect(rejected, isNotNull);
      expect(rejected!.host, 'pagead2.googlesyndication.com');
      expect(rejected.reasonCode, FailedReasonCode.rejected);

      final normalInfo = FailedConnectionParser.tryParse(
        CoreLogEntry(
          timestamp: now,
          level: 'info',
          message:
              'INFO[0001] inbound/mixed[mixed-in]: inbound connection to www.google.com:443',
        ),
      );
      expect(normalInfo, isNull);
    });
  });

  group('TrafficStatsTracker', () {
    test('computes per-connection byte deltas and Today/7d/30d rankings', () async {
      final tmpDir = await Directory.systemTemp.createTemp('axiom_usage_test_');
      addTearDown(() async {
        try {
          await tmpDir.delete(recursive: true);
        } catch (_) {}
      });

      final tracker = TrafficStatsTracker(storageDir: tmpDir);
      final dayNow = DateTime(2026, 12, 19, 14, 0);
      final tenDaysAgo = dayNow.subtract(const Duration(days: 10));

      // 10 days ago snapshot (included in 30d, excluded from Today & 7d)
      tracker.ingestConnectionsSnapshot(
        [
          ActiveConnection(
            id: 'old_1',
            host: 'cdn.netflix.com',
            destinationIp: '1.1.1.1',
            destinationPort: '443',
            network: 'TCP',
            processOrApp: r'C:\Program Files\Google\Chrome\Application\chrome.exe',
            rule: 'geosite-netflix',
            chains: const ['SG-01', 'proxy'],
            uploadBytes: 1000,
            downloadBytes: 9000,
            startTime: tenDaysAgo,
          ),
        ],
        resolveNodeLabel: (c) => c.chains.first,
        now: tenDaysAgo,
      );
      tracker.resetSessionTracking();

      // Today snapshot #1
      tracker.ingestConnectionsSnapshot(
        [
          ActiveConnection(
            id: 'c_proxy',
            host: 'ab.chatgpt.com',
            destinationIp: '2.2.2.2',
            destinationPort: '443',
            network: 'TCP',
            processOrApp: r'C:\Program Files\Google\Chrome\Application\chrome.exe',
            rule: 'geosite-openai',
            chains: const ['US-03', 'proxy'],
            uploadBytes: 2000,
            downloadBytes: 8000,
            startTime: dayNow,
          ),
          ActiveConnection(
            id: 'c_direct',
            host: 'v6.douyinpic.com',
            destinationIp: '3.3.3.3',
            destinationPort: '443',
            network: 'TCP',
            processOrApp: r'C:\Users\demo\AppData\Local\Douyin\Douyin.exe',
            rule: 'geosite-cn',
            chains: const ['direct'],
            uploadBytes: 500,
            downloadBytes: 1500,
            startTime: dayNow,
          ),
        ],
        resolveNodeLabel: (c) => c.chains.first,
        now: dayNow,
      );

      // Today snapshot #2 (cumulative bytes on c_proxy grew by +3000)
      tracker.ingestConnectionsSnapshot(
        [
          ActiveConnection(
            id: 'c_proxy',
            host: 'ab.chatgpt.com',
            destinationIp: '2.2.2.2',
            destinationPort: '443',
            network: 'TCP',
            processOrApp: r'C:\Program Files\Google\Chrome\Application\chrome.exe',
            rule: 'geosite-openai',
            chains: const ['US-03', 'proxy'],
            uploadBytes: 3000,
            downloadBytes: 10000,
            startTime: dayNow,
          ),
        ],
        resolveNodeLabel: (c) => c.chains.first,
        now: dayNow,
      );

      final todayReport = tracker.buildReport(
        TrafficStatsPeriod.today,
        now: dayNow,
      );
      expect(todayReport.proxyTotalBytes, 13000);
      expect(todayReport.directTotalBytes, 2000);
      expect(todayReport.totalBytes, 15000);
      expect(todayReport.topDomains.first.key, 'chatgpt.com');
      expect(todayReport.topDomains.first.totalBytes, 13000);
      expect(todayReport.topNodes.first.key, 'US-03');

      // Android sing-box duplicated package suffix stripping vs Windows path preservation
      expect(
        ActiveConnection.normalizeProcessOrApp(
          'com.tencent.wetype (com.tencent.wetype)',
        ),
        'com.tencent.wetype',
      );
      expect(
        ActiveConnection.normalizeProcessOrApp(
          r'C:\Program Files (x86)\App\demo.exe',
        ),
        r'C:\Program Files (x86)\App\demo.exe',
      );

      final monthReport = tracker.buildReport(
        TrafficStatsPeriod.month,
        now: dayNow,
      );
      expect(monthReport.totalBytes, 25000);

      await tracker.flush();
      final reloaded = TrafficStatsTracker(storageDir: tmpDir);
      await reloaded.load();
      expect(
        reloaded.buildReport(TrafficStatsPeriod.month, now: dayNow).totalBytes,
        25000,
      );
    });
  });

  group('Bento Twin Tiles & Monitor UI widgets', () {
    testWidgets('renders Bento Exit IP + Service Unlock tiles and Monitor Usage tab', (
      tester,
    ) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const group = SubscriptionGroup(id: 'g1', name: 'Core Sub');
      const node = ProxyNode(
        id: 'n1',
        groupId: 'g1',
        name: 'HK-05 BGP',
        protocol: ProxyProtocol.vless,
        server: '1.2.3.4',
        port: 443,
        latencyMs: 42,
      );
      final snap = AppDataSnapshot(
        groups: const [group],
        nodes: const [node],
        routing: AppDataSnapshot.initial().routing,
        settings: const AppSettings(
          selectedGroupId: 'g1',
          selectedNodeId: 'n1',
          unlockCheckServices: ['chatgpt', 'claude', 'youtube'],
        ),
      );

      final now = DateTime(2026, 12, 19, 12, 0);
      final uiState = AppUiState(
        data: snap,
        initialized: true,
        connectionState: VpnConnectionState.connected,
        exitIp: ExitIpInfo(
          ip: '218.190.242.17',
          countryCode: 'HK',
          probedAt: now,
        ),
        unlockResults: {
          UnlockServiceId.chatgpt: ServiceUnlockResult(
            service: UnlockServiceId.chatgpt,
            status: UnlockStatus.unlocked,
            regionCode: 'SG',
            exitIp: '103.84.216.9',
            probedAt: now,
          ),
          UnlockServiceId.claude: ServiceUnlockResult(
            service: UnlockServiceId.claude,
            status: UnlockStatus.restricted,
            regionCode: 'HK',
            probedAt: now,
          ),
          UnlockServiceId.youtube: ServiceUnlockResult(
            service: UnlockServiceId.youtube,
            status: UnlockStatus.unlocked,
            regionCode: 'HK',
            probedAt: now,
          ),
        },
      );

      // 1. Mobile viewport (390x844)
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: MifanTheme.light(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: HeroConnectionCard(
                  ui: uiState,
                  liquidGlass: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Exit IP'), findsOneWidget);
      expect(find.text('218.190.242.17'), findsOneWidget);
      expect(find.text('Service Unlock'), findsOneWidget);
      expect(find.text('2/3'), findsOneWidget);
      expect(find.text('SG · HK'), findsOneWidget);

      // 2. Narrow Desktop viewport (800x600) — must never overflow
      tester.view.physicalSize = const Size(800, 600);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Exit IP'), findsOneWidget);
      expect(find.text('2/3 · SG · HK'), findsOneWidget);

      // 3. Monitor Screen 3-tab structure (Connections, Usage, Logs)
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: MifanTheme.light(),
            home: const Scaffold(body: ConnectionsLogsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Connections (0)'), findsOneWidget);
      expect(find.text('Usage'), findsOneWidget);
      expect(find.text('Logs (0)'), findsOneWidget);
      expect(find.text('Active (0)'), findsOneWidget);
      expect(find.text('Failed (0)'), findsOneWidget);

      // Switch to Usage tab
      await tester.tap(find.text('Usage'));
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('7 Days'), findsOneWidget);
      expect(find.text('30 Days'), findsOneWidget);
      expect(find.text('Apps'), findsOneWidget);
      expect(find.text('Domains'), findsOneWidget);
      expect(find.text('Nodes'), findsOneWidget);
    });

    testWidgets(
      'shows Checking... instead of 0/N Restricted while all unlock entries are UnlockStatus.probing',
      (tester) async {
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const group = SubscriptionGroup(id: 'g1', name: 'Core Sub');
        const node = ProxyNode(
          id: 'n1',
          groupId: 'g1',
          name: 'US-01 San Jose',
          protocol: ProxyProtocol.vless,
          server: '192.9.231.79',
          port: 443,
        );
        final snap = AppDataSnapshot(
          groups: const [group],
          nodes: const [node],
          routing: AppDataSnapshot.initial().routing,
          settings: const AppSettings(
            selectedGroupId: 'g1',
            selectedNodeId: 'n1',
            unlockCheckServices: ['chatgpt', 'claude', 'gemini', 'youtube'],
          ),
        );
        final now = DateTime(2026, 12, 30, 12, 0);
        final probingState = AppUiState(
          data: snap,
          initialized: true,
          connectionState: VpnConnectionState.connected,
          isProbingExitIp: true,
          isProbingUnlocks: true,
          unlockResults: {
            for (final svc in [
              UnlockServiceId.chatgpt,
              UnlockServiceId.claude,
              UnlockServiceId.gemini,
              UnlockServiceId.youtube,
            ])
              svc: ServiceUnlockResult(
                service: svc,
                status: UnlockStatus.probing,
                nodeName: 'US-01 San Jose',
                probedAt: now,
              ),
          },
        );

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(960, 640);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: MifanTheme.light(),
              home: Scaffold(
                body: HeroConnectionCard(
                  ui: probingState,
                  liquidGlass: false,
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // Both Exit IP and Service Unlock must display Checking... rather than false 0/4 Restricted
        expect(find.text('Checking...'), findsNWidgets(2));
        expect(find.textContaining('0/4'), findsNothing);
        expect(find.textContaining('Restricted'), findsNothing);
      },
    );

    test(
      'background pause resets isProbingExitIp/isProbingUnlocks & user tap self-heals tray hide state',
      () async {
        const group = SubscriptionGroup(id: 'g1', name: 'Core Sub');
        const node = ProxyNode(
          id: 'n1',
          groupId: 'g1',
          name: 'US-01 San Jose',
          protocol: ProxyProtocol.vless,
          server: '192.9.231.79',
          port: 443,
        );
        final snap = AppDataSnapshot(
          groups: const [group],
          nodes: const [node],
          routing: AppDataSnapshot.initial().routing,
          settings: const AppSettings(
            selectedGroupId: 'g1',
            selectedNodeId: 'n1',
            mixedPort: 0,
            unlockCheckServices: ['chatgpt', 'claude'],
          ),
        );

        final container = ProviderContainer(
          overrides: [
            appStateProvider.overrideWith(() => _ProbeLifecycleTestNotifier(snap)),
          ],
        );
        addTearDown(container.dispose);

        final notifier =
            container.read(appStateProvider.notifier) as _ProbeLifecycleTestNotifier;
        final now = DateTime(2026, 12, 30, 12, 0);
        notifier.debugSeedStateForTest(
          container.read(appStateProvider).copyWith(
            connectionState: VpnConnectionState.connected,
            unlockResults: {
              UnlockServiceId.chatgpt: ServiceUnlockResult(
                service: UnlockServiceId.chatgpt,
                status: UnlockStatus.unlocked,
                regionCode: 'US',
                probedAt: now,
              ),
            },
          ),
        );

        // Start delayed Exit IP + Service Unlock probes (simulating connect / node switch)
        notifier.scheduleExitIpRefresh(
          delay: const Duration(seconds: 5),
          includeUnlocks: true,
        );
        var state = container.read(appStateProvider);
        expect(state.isProbingExitIp, isTrue);
        expect(state.isProbingUnlocks, isTrue);
        expect(
          state.unlockResults[UnlockServiceId.claude]?.status,
          UnlockStatus.probing,
        );

        // Minimizing / hiding to tray before timers complete must immediately clear probing flags
        // and strip unfinished UnlockStatus.probing placeholders so resume never deadlocks!
        notifier.debugSimulateWindowForeground(false);
        expect(notifier.debugIsEffectiveForeground, isFalse);
        state = container.read(appStateProvider);
        expect(state.isProbingExitIp, isFalse);
        expect(state.isProbingUnlocks, isFalse);
        expect(state.unlockResults.containsKey(UnlockServiceId.claude), isFalse);

        // Even if Windows tray restore missed a native event, manual user tap self-heals foreground
        await notifier.refreshExitAndUnlocks();
        expect(notifier.debugIsEffectiveForeground, isTrue);
      },
    );
  });
}

class _ProbeLifecycleTestNotifier extends AppStateNotifier {
  _ProbeLifecycleTestNotifier(this._snapshot);

  final AppDataSnapshot _snapshot;

  @override
  AppUiState build() {
    return AppUiState(
      data: _snapshot,
      initialized: true,
    );
  }
}
