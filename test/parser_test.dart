import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mifan/core/parser/subscription_parser.dart';
import 'package:mifan/core/parser/uri_parser.dart';
import 'package:mifan/models/proxy_protocol.dart';
import 'package:mifan/models/subscription_group.dart';

void main() {
  group('ShareUriParser round-trip & protocol coverage', () {
    test('parses and serializes VLESS REALITY XTLS-Vision', () {
      const uri =
          'vless://11111111-2222-3333-4444-555555555555@jp.example.com:443'
          '?encryption=none&flow=xtls-rprx-vision&security=reality'
          '&sni=www.microsoft.com&fp=chrome&pbk=AbCdEfGhIjKlMnOpQrStUvWxYz123456'
          '&sid=6ba85179e30d4fc2&type=tcp#JP-REALITY';

      final node = ShareUriParser.parseLine(uri);
      expect(node, isNotNull);
      expect(node!.protocol, ProxyProtocol.vless);
      expect(node.name, 'JP-REALITY');
      expect(node.server, 'jp.example.com');
      expect(node.port, 443);
      expect(node.uuid, '11111111-2222-3333-4444-555555555555');
      expect(node.flow, 'xtls-rprx-vision');
      expect(node.tls, TlsSecurityType.reality);
      expect(node.sni, 'www.microsoft.com');
      expect(node.fingerprint, 'chrome');
      expect(node.realityPublicKey, 'AbCdEfGhIjKlMnOpQrStUvWxYz123456');
      expect(node.realityShortId, '6ba85179e30d4fc2');

      final exported = ShareUriParser.toShareUri(node);
      final reparsed = ShareUriParser.parseLine(exported);
      expect(reparsed, isNotNull);
      expect(reparsed!.uuid, node.uuid);
      expect(reparsed.realityPublicKey, node.realityPublicKey);
      expect(reparsed.flow, node.flow);
    });

    test('parses VMess Base64 JSON link', () {
      final raw = jsonEncode({
        'v': '2',
        'ps': 'HK-VMess-WS',
        'add': 'hk.example.com',
        'port': 8443,
        'id': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
        'aid': 0,
        'scy': 'auto',
        'net': 'ws',
        'host': 'cdn.example.com',
        'path': '/ray',
        'tls': 'tls',
        'sni': 'cdn.example.com',
      });
      final uri = 'vmess://${base64.encode(utf8.encode(raw))}';
      final node = ShareUriParser.parseLine(uri);
      expect(node, isNotNull);
      expect(node!.protocol, ProxyProtocol.vmess);
      expect(node.transport, TransportType.ws);
      expect(node.path, '/ray');
      expect(node.host, 'cdn.example.com');
      expect(node.tls, TlsSecurityType.tls);
    });

    test('parses Trojan, Shadowsocks-2022, Hysteria2, TUIC, and SOCKS5', () {
      final trojan = ShareUriParser.parseLine(
        'trojan://secretpass@tr.example.com:443?sni=tr.example.com&type=grpc&serviceName=tr-grpc#TrojanNode',
      );
      expect(trojan?.protocol, ProxyProtocol.trojan);
      expect(trojan?.transport, TransportType.grpc);
      expect(trojan?.serviceName, 'tr-grpc');

      final ssUser = base64Url
          .encode(utf8.encode('2022-blake3-aes-128-gcm:c2VjcmV0a2V5MTIzNDU2'))
          .replaceAll('=', '');
      final ss = ShareUriParser.parseLine('ss://$ssUser@ss.example.com:8388#SS2022');
      expect(ss?.protocol, ProxyProtocol.shadowsocks);
      expect(ss?.method, '2022-blake3-aes-128-gcm');
      expect(ss?.password, 'c2VjcmV0a2V5MTIzNDU2');

      final hy2 = ShareUriParser.parseLine(
        'hy2://myhy2pass@hy.example.com:443?sni=hy.example.com&obfs=salamander&obfs-password=obfspw&mport=20000-50000&upmbps=50&downmbps=200#HY2',
      );
      expect(hy2?.protocol, ProxyProtocol.hysteria2);
      expect(hy2?.obfsType, 'salamander');
      expect(hy2?.obfsPassword, 'obfspw');
      expect(hy2?.serverPorts, '20000-50000');
      expect(hy2?.upMbps, 50);
      expect(hy2?.downMbps, 200);

      final tuic = ShareUriParser.parseLine(
        'tuic://11111111-1111-1111-1111-111111111111:tuicpass@tuic.example.com:443?congestion_control=bbr&alpn=h3&sni=tuic.example.com#TUICv5',
      );
      expect(tuic?.protocol, ProxyProtocol.tuic);
      expect(tuic?.congestionControl, 'bbr');
      expect(tuic?.alpn, ['h3']);

      final socks = ShareUriParser.parseLine(
        'socks5://resuser:respass@1.2.3.4:1080#US-Residential',
      );
      expect(socks?.protocol, ProxyProtocol.socks);
      expect(socks?.username, 'resuser');
      expect(socks?.password, 'respass');

      final anytls = ShareUriParser.parseLine(
        'anytls://mysecretpw@any.example.com:8443/?sni=cdn.example.com&insecure=1&fp=chrome&alpn=h2,http/1.1&idle_session_check_interval=30s&idle_session_timeout=45s&min_idle_session=2#JP-AnyTLS',
      );
      expect(anytls, isNotNull);
      expect(anytls!.protocol, ProxyProtocol.anytls);
      expect(anytls.name, 'JP-AnyTLS');
      expect(anytls.password, 'mysecretpw');
      expect(anytls.port, 8443);
      expect(anytls.tls, TlsSecurityType.tls);
      expect(anytls.sni, 'cdn.example.com');
      expect(anytls.allowInsecure, isTrue);
      expect(anytls.fingerprint, 'chrome');
      expect(anytls.alpn, ['h2', 'http/1.1']);
      expect(anytls.idleSessionCheckInterval, 30);
      expect(anytls.idleSessionTimeout, 45);
      expect(anytls.minIdleSession, 2);

      final anytlsExport = ShareUriParser.toShareUri(anytls);
      final anytlsReparsed = ShareUriParser.parseLine(anytlsExport);
      expect(anytlsReparsed?.protocol, ProxyProtocol.anytls);
      expect(anytlsReparsed?.password, 'mysecretpw');
      expect(anytlsReparsed?.sni, 'cdn.example.com');
      expect(anytlsReparsed?.idleSessionTimeout, 45);
    });
  });

  group('SubscriptionParser multi-format auto detection', () {
    test('parses Base64 subscription & Subscription-Userinfo header', () {
      const lines =
          'trojan://pw1@a.example.com:443#NodeA\nhy2://pw2@b.example.com:443#NodeB\nanytls://pw3@c.example.com:443?sni=c.example.com#NodeC';
      final b64 = base64.encode(utf8.encode(lines));
      final parsed = SubscriptionParser.parseContent(b64, groupId: 'g1');
      expect(parsed.nodes.length, 3);
      expect(parsed.nodes.first.name, 'NodeA');
      expect(parsed.nodes[1].protocol, ProxyProtocol.hysteria2);
      expect(parsed.nodes.last.protocol, ProxyProtocol.anytls);

      final traffic = SubscriptionTrafficInfo.parseHeader(
        'upload=1073741824; download=2147483648; total=10737418240; expire=1900000000',
      );
      expect(traffic, isNotNull);
      expect(traffic!.usedBytes, 3221225472);
      expect(traffic.usageRatio, closeTo(0.3, 0.001));
    });

    test('parses Clash YAML with AnyTLS, proxy-groups and rules', () {
      const clashYaml = '''
proxies:
  - name: "SG-VLESS"
    type: vless
    server: sg.example.com
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
    tls: true
    servername: www.cloudflare.com
    client-fingerprint: chrome
    reality-opts:
      public-key: pubkey123
      short-id: abcd
  - name: "JP-HY2"
    type: hysteria2
    server: jp.example.com
    port: 443
    password: hy2password
    sni: jp.example.com
    up: 50 Mbps
    down: 200 Mbps
  - name: "HK-AnyTLS"
    type: anytls
    server: hk.example.com
    port: 443
    password: anytlspassword
    servername: ""
    sni: hk.cdn.example.com
    client-fingerprint: none
    skip-cert-verify: true
    alpn:
      - h2
      - http/1.1
    idle-session-check-interval: 30
    idle-session-timeout: 30
    min-idle-session: 2
proxy-groups:
  - name: "PROXY"
    type: select
    proxies:
      - AUTO
      - SG-VLESS
      - JP-HY2
      - HK-AnyTLS
  - name: "AUTO"
    type: url-test
    proxies:
      - SG-VLESS
      - JP-HY2
      - HK-AnyTLS
rules:
  - DOMAIN-SUFFIX,google.com,PROXY
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
''';
      final parsed = SubscriptionParser.parseContent(clashYaml, groupId: 'clash');
      expect(parsed.rawFormat, RawProfileFormat.clashYaml);
      expect(parsed.isFullProfileCapable, isTrue);
      expect(parsed.nodes.length, 3);
      expect(parsed.nodes.first.tls, TlsSecurityType.reality);
      expect(parsed.nodes[1].downMbps, 200);
      final anytlsNode = parsed.nodes.last;
      expect(anytlsNode.protocol, ProxyProtocol.anytls);
      expect(anytlsNode.tls, TlsSecurityType.tls);
      expect(anytlsNode.sni, 'hk.cdn.example.com');
      expect(anytlsNode.fingerprint, isEmpty);
      expect(anytlsNode.allowInsecure, isTrue);
      expect(anytlsNode.idleSessionCheckInterval, 30);
      expect(anytlsNode.idleSessionTimeout, 30);
      expect(anytlsNode.minIdleSession, 2);
    });

    test('parses native sing-box JSON containing anytls outbound', () {
      final rawJson = jsonEncode({
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'proxy',
            'outbounds': ['US-AnyTLS'],
          },
          {
            'type': 'anytls',
            'tag': 'US-AnyTLS',
            'server': 'us.example.com',
            'server_port': 443,
            'password': 'sb-password',
            'idle_session_check_interval': '30s',
            'idle_session_timeout': '60s',
            'min_idle_session': 1,
            'tls': {
              'enabled': true,
              'server_name': 'us.example.com',
              'utls': {'enabled': true, 'fingerprint': 'firefox'},
            },
          },
        ],
      });
      final parsed = SubscriptionParser.parseContent(rawJson, groupId: 'sb');
      expect(parsed.rawFormat, RawProfileFormat.singBoxJson);
      expect(parsed.nodes.length, 1);
      final n = parsed.nodes.first;
      expect(n.protocol, ProxyProtocol.anytls);
      expect(n.password, 'sb-password');
      expect(n.fingerprint, 'firefox');
      expect(n.idleSessionCheckInterval, 30);
      expect(n.idleSessionTimeout, 60);
      expect(n.minIdleSession, 1);
    });
  });
}
