import 'package:flutter/material.dart';

enum ProxyProtocol {
  vless,
  vmess,
  trojan,
  shadowsocks,
  hysteria2,
  tuic,
  anytls,
  tsubasa,
  wireguard,
  socks,
  http;

  String get displayName => switch (this) {
        ProxyProtocol.vless => 'VLESS',
        ProxyProtocol.vmess => 'VMess',
        ProxyProtocol.trojan => 'Trojan',
        ProxyProtocol.shadowsocks => 'SS',
        ProxyProtocol.hysteria2 => 'Hysteria2',
        ProxyProtocol.tuic => 'TUIC',
        ProxyProtocol.anytls => 'AnyTLS',
        ProxyProtocol.tsubasa => 'Tsubasa',
        ProxyProtocol.wireguard => 'WireGuard',
        ProxyProtocol.socks => 'SOCKS5',
        ProxyProtocol.http => 'HTTP',
      };

  String get singBoxType => switch (this) {
        ProxyProtocol.vless => 'vless',
        ProxyProtocol.vmess => 'vmess',
        ProxyProtocol.trojan => 'trojan',
        ProxyProtocol.shadowsocks => 'shadowsocks',
        ProxyProtocol.hysteria2 => 'hysteria2',
        ProxyProtocol.tuic => 'tuic',
        ProxyProtocol.anytls => 'anytls',
        ProxyProtocol.tsubasa => 'tsubasa',
        ProxyProtocol.wireguard => 'wireguard',
        ProxyProtocol.socks => 'socks',
        ProxyProtocol.http => 'http',
      };

  int get defaultPort => switch (this) {
        ProxyProtocol.vless => 443,
        ProxyProtocol.vmess => 443,
        ProxyProtocol.trojan => 443,
        ProxyProtocol.shadowsocks => 8388,
        ProxyProtocol.hysteria2 => 443,
        ProxyProtocol.tuic => 443,
        ProxyProtocol.anytls => 443,
        ProxyProtocol.tsubasa => 15300,
        ProxyProtocol.wireguard => 51820,
        ProxyProtocol.socks => 1080,
        ProxyProtocol.http => 8080,
      };

  Color get badgeColor => switch (this) {
        ProxyProtocol.vless => const Color(0xFF00897B),
        ProxyProtocol.vmess => const Color(0xFF1E88E5),
        ProxyProtocol.trojan => const Color(0xFF8E24AA),
        ProxyProtocol.shadowsocks => const Color(0xFF3949AB),
        ProxyProtocol.hysteria2 => const Color(0xFFE65100),
        ProxyProtocol.tuic => const Color(0xFFC2185B),
        ProxyProtocol.anytls => const Color(0xFF0097A7),
        ProxyProtocol.tsubasa => const Color(0xFF0277BD),
        ProxyProtocol.wireguard => const Color(0xFFC62828),
        ProxyProtocol.socks => const Color(0xFF546E7A),
        ProxyProtocol.http => const Color(0xFF6D4C41),
      };

  static ProxyProtocol fromString(String value) {
    final normalized = value.toLowerCase().trim();
    return switch (normalized) {
      'vless' => ProxyProtocol.vless,
      'vmess' => ProxyProtocol.vmess,
      'trojan' => ProxyProtocol.trojan,
      'ss' || 'shadowsocks' => ProxyProtocol.shadowsocks,
      'hy2' || 'hysteria2' => ProxyProtocol.hysteria2,
      'tuic' => ProxyProtocol.tuic,
      'anytls' || 'any_tls' => ProxyProtocol.anytls,
      'tsubasa' || 'tsubasa-tun' || 'tsubasa_tun' => ProxyProtocol.tsubasa,
      'wg' || 'wireguard' => ProxyProtocol.wireguard,
      'socks' || 'socks5' => ProxyProtocol.socks,
      'http' || 'https' => ProxyProtocol.http,
      _ => ProxyProtocol.vless,
    };
  }
}

enum TransportType {
  tcp,
  ws,
  grpc,
  httpUpgrade,
  http;

  String get displayName => switch (this) {
        TransportType.tcp => 'TCP',
        TransportType.ws => 'WebSocket',
        TransportType.grpc => 'gRPC',
        TransportType.httpUpgrade => 'HTTPUpgrade',
        TransportType.http => 'HTTP/H2',
      };

  static TransportType fromString(String? value) {
    final normalized = (value ?? 'tcp').toLowerCase().trim();
    return switch (normalized) {
      'ws' || 'websocket' => TransportType.ws,
      'grpc' => TransportType.grpc,
      'httpupgrade' || 'http_upgrade' => TransportType.httpUpgrade,
      'http' || 'h2' => TransportType.http,
      _ => TransportType.tcp,
    };
  }
}

enum TlsSecurityType {
  none,
  tls,
  reality;

  String get displayName => switch (this) {
        TlsSecurityType.none => 'None',
        TlsSecurityType.tls => 'TLS',
        TlsSecurityType.reality => 'REALITY',
      };

  static TlsSecurityType fromString(String? value) {
    final normalized = (value ?? 'none').toLowerCase().trim();
    return switch (normalized) {
      'tls' => TlsSecurityType.tls,
      'reality' => TlsSecurityType.reality,
      _ => TlsSecurityType.none,
    };
  }
}
