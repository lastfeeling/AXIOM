import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/core/parser/clash_provider_resolver.dart';
import 'package:mifan/core/parser/subscription_parser.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/subscription_group.dart';

void main() {
  group('Subscription User-Agent defaults and legacy migration', () {
    test('defaults SubscriptionGroup and SubscriptionSource to clash.meta/v1.19.36', () {
      const group = SubscriptionGroup(id: 'g1', name: 'Primary');
      const source = SubscriptionSource(
        id: 's1',
        name: 'Source A',
        url: 'https://example.com/sub',
      );
      expect(group.userAgent, kDefaultSubscriptionUserAgent);
      expect(group.userAgent, 'clash.meta/v1.19.36');
      expect(source.userAgent, kDefaultSubscriptionUserAgent);
    });

    test('migrates null, empty, and legacy clash.meta/v1.18.0 to clash.meta/v1.19.36', () {
      final legacyGroup = SubscriptionGroup.fromJson({
        'id': 'g_legacy',
        'name': 'Legacy Group',
        'userAgent': kLegacyClashMetaUserAgent,
        'sources': [
          {
            'id': 's_legacy',
            'name': 'Legacy Source',
            'url': 'https://example.com/a',
            'userAgent': 'clash.meta/v1.18.0',
          },
          {
            'id': 's_empty',
            'name': 'Empty UA Source',
            'url': 'https://example.com/b',
            'userAgent': '   ',
          },
          {
            'id': 's_null',
            'name': 'Null UA Source',
            'url': 'https://example.com/c',
          },
        ],
      });

      expect(legacyGroup.userAgent, kDefaultSubscriptionUserAgent);
      expect(legacyGroup.sources, hasLength(3));
      for (final src in legacyGroup.sources) {
        expect(src.userAgent, kDefaultSubscriptionUserAgent);
      }

      final emptyGroup = SubscriptionGroup.fromJson({
        'id': 'g_empty',
        'name': 'Empty Group',
        'userAgent': '',
      });
      expect(emptyGroup.userAgent, kDefaultSubscriptionUserAgent);

      final nullGroup = SubscriptionGroup.fromJson({
        'id': 'g_null',
        'name': 'Null Group',
      });
      expect(nullGroup.userAgent, kDefaultSubscriptionUserAgent);
    });

    test('preserves explicit custom and modern preset User-Agents', () {
      final customGroup = SubscriptionGroup.fromJson({
        'id': 'g_custom',
        'name': 'Custom Group',
        'userAgent': 'sing-box 1.14.6',
        'sources': [
          {
            'id': 's_custom',
            'name': 'Custom Source',
            'url': 'https://example.com/sub',
            'userAgent': 'MyCustomAgent/3.1',
          },
        ],
      });

      expect(customGroup.userAgent, 'sing-box 1.14.6');
      expect(customGroup.sources.single.userAgent, 'MyCustomAgent/3.1');
    });
  });

  group('SubscriptionParser & ClashProviderResolver HTTP 422/403 fallback', () {
    const hybridRealityClashYaml = '''
proxies:
  - name: "HK Hybrid REALITY 01"
    type: vless
    server: hk.example.com
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: www.microsoft.com
    client-fingerprint: chrome
    reality-opts:
      public-key: abc
      short-id: '6928'
      support-x25519mlkem768: true
proxy-groups:
  - name: PROXY
    type: select
    proxies:
      - "HK Hybrid REALITY 01"
rules:
  - MATCH,PROXY
''';

    test('retries HTTP 422 with mihomo/1.19.36 fallback and parses hybrid REALITY VLESS node', () async {
      final seenUserAgents = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
        seenUserAgents.add(ua);
        if (ua == 'mihomo/1.19.36' || ua == 'clash.meta/v1.19.36') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType('text', 'yaml', charset: 'utf-8')
            ..headers.set(
              'subscription-userinfo',
              'upload=1024; download=2048; total=1048576; expire=1999999999',
            )
            ..write(hybridRealityClashYaml);
        } else {
          req.response
            ..statusCode = HttpStatus.unprocessableEntity
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'code': 'NO_COMPATIBLE_NODES',
                'message': 'Hybrid REALITY required',
              }),
            );
        }
        await req.response.close();
      });

      final url = 'http://127.0.0.1:${server.port}/api/v1/client/subscribe';
      final fetched = await SubscriptionParser.fetchRemote(
        url: url,
        groupId: 'test_group',
        userAgent: 'v2rayN/7.0',
      );

      expect(seenUserAgents, ['v2rayN/7.0', 'mihomo/1.19.36']);
      expect(fetched.effectiveUserAgent, 'mihomo/1.19.36');
      expect(fetched.trafficInfo?.totalBytes, 1048576);
      expect(fetched.parsed.nodes, hasLength(1));

      final node = fetched.parsed.nodes.single;
      expect(node.name, 'HK Hybrid REALITY 01');
      expect(node.protocol, ProxyProtocol.vless);
      expect(node.tls, TlsSecurityType.reality);
      expect(node.realityPublicKey, 'abc');
      expect(node.realityShortId, '6928');
      expect(node.flow, 'xtls-rprx-vision');
    });

    test('falls back from clash.meta/v1.19.36 to mihomo/1.19.36 on HTTP 403 without duplicate retry', () async {
      final seenUserAgents = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
        seenUserAgents.add(ua);
        if (ua == 'mihomo/1.19.36') {
          req.response
            ..statusCode = HttpStatus.ok
            ..write(hybridRealityClashYaml);
        } else {
          req.response
            ..statusCode = HttpStatus.forbidden
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'message': 'Mihomo client required'}));
        }
        await req.response.close();
      });

      final url = 'http://127.0.0.1:${server.port}/sub';
      final fetched = await SubscriptionParser.fetchRemote(
        url: url,
        groupId: 'g_403',
      );

      expect(seenUserAgents, ['clash.meta/v1.19.36', 'mihomo/1.19.36']);
      expect(fetched.effectiveUserAgent, 'mihomo/1.19.36');
      expect(fetched.parsed.nodes, hasLength(1));
    });

    test('extracts JSON message into HttpException when all fallback UAs return HTTP 422', () async {
      final seenUserAgents = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
        seenUserAgents.add(ua);
        req.response
          ..statusCode = HttpStatus.unprocessableEntity
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'message': 'Account expired'}));
        await req.response.close();
      });

      final url = 'http://127.0.0.1:${server.port}/expired';
      await expectLater(
        () => SubscriptionParser.fetchRemote(
          url: url,
          groupId: 'g_exp',
          userAgent: 'clash.meta/v1.18.0',
        ),
        throwsA(
          isA<HttpException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('HTTP 422'),
              contains('127.0.0.1'),
              contains('Account expired'),
            ),
          ),
        ),
      );

      expect(
        seenUserAgents,
        ['clash.meta/v1.18.0', 'mihomo/1.19.36', 'clash.meta/v1.19.36'],
      );
    });

    test('ClashProviderResolver retries HTTP 422 external proxy-providers with mihomo/1.19.36', () async {
      final seenProviderUas = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
        seenProviderUas.add(ua);
        if (ua == 'mihomo/1.19.36') {
          req.response
            ..statusCode = HttpStatus.ok
            ..write(hybridRealityClashYaml);
        } else {
          req.response
            ..statusCode = HttpStatus.unprocessableEntity
            ..write(jsonEncode({'message': 'Hybrid REALITY required'}));
        }
        await req.response.close();
      });

      final parentYaml = '''
proxy-providers:
  edge:
    type: http
    url: "http://127.0.0.1:${server.port}/provider.yaml"
    path: ./providers/edge.yaml
proxy-groups:
  - name: PROXY
    type: select
    use:
      - edge
rules:
  - MATCH,PROXY
''';

      final resolved = await ClashProviderResolver.resolveYamlProviders(
        parentYaml,
        userAgent: 'v2rayN/7.0',
      );
      final parsed = SubscriptionParser.parseContent(resolved, groupId: 'g_prov');

      expect(seenProviderUas, ['v2rayN/7.0', 'mihomo/1.19.36']);
      expect(parsed.nodes, hasLength(1));
      expect(parsed.nodes.single.name, 'HK Hybrid REALITY 01');
      expect(parsed.nodes.single.realityPublicKey, 'abc');
    });
  });
}
