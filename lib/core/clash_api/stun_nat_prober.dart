import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../l10n/app_i18n.dart';

enum NatBehaviorType {
  openInternet,
  fullCone,
  endpointIndependent,
  symmetric,
  udpBlocked;

  String get displayName => switch (this) {
        NatBehaviorType.openInternet => tr('Open Internet (Public IP)'),
        NatBehaviorType.fullCone => tr('Full Cone (NAT 1)'),
        NatBehaviorType.endpointIndependent =>
          tr('Cone NAT (Endpoint-Independent)'),
        NatBehaviorType.symmetric => tr('Symmetric NAT (NAT 4)'),
        NatBehaviorType.udpBlocked => tr('UDP Blocked / Unavailable'),
      };

  String get gamingReadiness => switch (this) {
        NatBehaviorType.openInternet ||
        NatBehaviorType.fullCone ||
        NatBehaviorType.endpointIndependent =>
          tr('UDP Gaming & Voice Ready'),
        NatBehaviorType.symmetric => tr('Strict NAT (P2P Restricted)'),
        NatBehaviorType.udpBlocked => tr('UDP Relay Failed'),
      };
}

class StunMappedEndpoint {
  const StunMappedEndpoint({
    required this.ip,
    required this.port,
    this.otherIp,
    this.otherPort,
  });

  final String ip;
  final int port;
  final String? otherIp;
  final int? otherPort;

  String get formatted => '$ip:$port';
}

class StunNatProbeReport {
  const StunNatProbeReport({
    required this.behavior,
    required this.viaProxy,
    this.primaryMapped,
    this.secondaryMapped,
    this.rttMs,
    this.stunServerUsed,
    this.errorDetail,
  });

  final NatBehaviorType behavior;
  final bool viaProxy;
  final StunMappedEndpoint? primaryMapped;
  final StunMappedEndpoint? secondaryMapped;
  final int? rttMs;
  final String? stunServerUsed;
  final String? errorDetail;

  bool get udpReachable => behavior != NatBehaviorType.udpBlocked;
}

/// Pure Dart RFC 5389 / RFC 5780 UDP STUN NAT classifier supporting both
/// SOCKS5 `UDP ASSOCIATE` (RFC 1928) through `sing-box` `mixedPort` and direct UDP.
class StunNatProber {
  static const int _stunMagicCookie = 0x2112A442;

  static const List<(String, int)> defaultStunServers = <(String, int)>[
    ('stun.cloudflare.com', 3478),
    ('stun.l.google.com', 19302),
    ('stun.nextcloud.com', 3478),
    ('stun.miwifi.com', 3478),
  ];

  /// Probes UDP reachability, public mapped IP:Port, and NAT mapping behavior.
  static Future<StunNatProbeReport> probe({
    required bool viaProxy,
    int mixedPort = 10808,
    List<(String, int)> servers = defaultStunServers,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    if (viaProxy) {
      return _probeViaSocks5Udp(
        mixedPort: mixedPort,
        servers: servers,
        timeout: timeout,
      );
    }
    return _probeDirectUdp(servers: servers, timeout: timeout);
  }

  /// Builds a 20-byte (or 28-byte with RFC 5780 `CHANGE-REQUEST`) STUN Binding Request.
  static Uint8List buildBindingRequest(
    Uint8List txId, {
    bool changeIp = false,
    bool changePort = false,
  }) {
    assert(txId.length == 12);
    final hasChangeReq = changeIp || changePort;
    final attrLen = hasChangeReq ? 8 : 0;
    final buf = ByteData(20 + attrLen);
    buf.setUint16(0, 0x0001, Endian.big); // Binding Request
    buf.setUint16(2, attrLen, Endian.big);
    buf.setUint32(4, _stunMagicCookie, Endian.big);
    final bytes = buf.buffer.asUint8List();
    bytes.setRange(8, 20, txId);

    if (hasChangeReq) {
      buf.setUint16(20, 0x0003, Endian.big); // CHANGE-REQUEST
      buf.setUint16(22, 4, Endian.big);
      int flags = 0;
      if (changeIp) flags |= 0x04;
      if (changePort) flags |= 0x02;
      buf.setUint32(24, flags, Endian.big);
    }
    return bytes;
  }

  /// Decodes an RFC 5389 STUN Binding Success Response (`0x0101`).
  static StunMappedEndpoint? parseBindingResponse(
    Uint8List packet,
    Uint8List? expectedTxId,
  ) {
    if (packet.length < 20) return null;
    final bd = ByteData.sublistView(packet);
    final msgType = bd.getUint16(0, Endian.big);
    if (msgType != 0x0101) return null; // Not Binding Success Response
    final msgLen = bd.getUint16(2, Endian.big);
    if (20 + msgLen > packet.length) return null;

    if (expectedTxId != null && expectedTxId.length == 12) {
      for (int i = 0; i < 12; i++) {
        if (packet[8 + i] != expectedTxId[i]) return null;
      }
    }

    String? mappedIp;
    int? mappedPort;
    String? otherIp;
    int? otherPort;

    int offset = 20;
    final end = 20 + msgLen;
    while (offset + 4 <= end) {
      final attrType = bd.getUint16(offset, Endian.big);
      final attrLen = bd.getUint16(offset + 2, Endian.big);
      final valStart = offset + 4;
      if (valStart + attrLen > end) break;

      if (attrType == 0x0020) {
        // XOR-MAPPED-ADDRESS (preferred)
        final ep = _decodeStunAddressAttr(packet, valStart, attrLen, xor: true);
        if (ep != null) {
          mappedIp = ep.$1;
          mappedPort = ep.$2;
        }
      } else if (attrType == 0x0001 && mappedIp == null) {
        // MAPPED-ADDRESS (fallback)
        final ep =
            _decodeStunAddressAttr(packet, valStart, attrLen, xor: false);
        if (ep != null) {
          mappedIp = ep.$1;
          mappedPort = ep.$2;
        }
      } else if (attrType == 0x802C || attrType == 0x0005) {
        // OTHER-ADDRESS (RFC 5780) or CHANGED-ADDRESS (RFC 3489)
        final ep =
            _decodeStunAddressAttr(packet, valStart, attrLen, xor: false);
        if (ep != null) {
          otherIp = ep.$1;
          otherPort = ep.$2;
        }
      }

      final paddedLen = (attrLen + 3) & ~3;
      offset = valStart + paddedLen;
    }

    if (mappedIp == null || mappedPort == null) return null;
    return StunMappedEndpoint(
      ip: mappedIp,
      port: mappedPort,
      otherIp: otherIp,
      otherPort: otherPort,
    );
  }

  static (String, int)? _decodeStunAddressAttr(
    Uint8List packet,
    int offset,
    int len, {
    required bool xor,
  }) {
    if (len < 8) return null;
    final family = packet[offset + 1];
    final bd = ByteData.sublistView(packet);
    var port = bd.getUint16(offset + 2, Endian.big);
    if (xor) {
      port ^= (_stunMagicCookie >> 16) & 0xFFFF;
    }

    if (family == 0x01 && len >= 8) {
      // IPv4
      final addrBytes = Uint8List.fromList(packet.sublist(offset + 4, offset + 8));
      if (xor) {
        addrBytes[0] ^= (_stunMagicCookie >> 24) & 0xFF;
        addrBytes[1] ^= (_stunMagicCookie >> 16) & 0xFF;
        addrBytes[2] ^= (_stunMagicCookie >> 8) & 0xFF;
        addrBytes[3] ^= _stunMagicCookie & 0xFF;
      }
      return ('${addrBytes[0]}.${addrBytes[1]}.${addrBytes[2]}.${addrBytes[3]}', port);
    }
    if (family == 0x02 && len >= 20) {
      // IPv6
      final addrBytes =
          Uint8List.fromList(packet.sublist(offset + 4, offset + 20));
      if (xor) {
        for (int i = 0; i < 16; i++) {
          addrBytes[i] ^= packet[4 + i]; // cookie (4B) + txId (12B)
        }
      }
      return (InternetAddress.fromRawAddress(addrBytes).address, port);
    }
    return null;
  }

  /// Wraps a raw UDP payload inside an RFC 1928 SOCKS5 UDP request header.
  static Uint8List wrapSocks5UdpDatagram({
    required String targetHost,
    required int targetPort,
    required Uint8List payload,
  }) {
    final parsedIp = InternetAddress.tryParse(targetHost);
    final header = BytesBuilder(copy: false)
      ..add(const [0x00, 0x00, 0x00]); // RSV (2B) + FRAG (1B = 0)

    if (parsedIp != null && parsedIp.type == InternetAddressType.IPv4) {
      header
        ..addByte(0x01)
        ..add(parsedIp.rawAddress);
    } else if (parsedIp != null && parsedIp.type == InternetAddressType.IPv6) {
      header
        ..addByte(0x04)
        ..add(parsedIp.rawAddress);
    } else {
      final domBytes = ascii.encode(targetHost);
      header
        ..addByte(0x03)
        ..addByte(domBytes.length)
        ..add(domBytes);
    }

    header
      ..addByte((targetPort >> 8) & 0xFF)
      ..addByte(targetPort & 0xFF)
      ..add(payload);
    return header.takeBytes();
  }

  /// Strips an RFC 1928 SOCKS5 UDP header and returns the inner UDP payload.
  static Uint8List? unwrapSocks5UdpDatagram(Uint8List datagram) {
    if (datagram.length < 10) return null;
    if (datagram[2] != 0x00) return null; // Fragmented packets unsupported
    final atyp = datagram[3];
    int headerLen;
    if (atyp == 0x01) {
      headerLen = 4 + 4 + 2;
    } else if (atyp == 0x04) {
      headerLen = 4 + 16 + 2;
    } else if (atyp == 0x03) {
      if (datagram.length < 5) return null;
      final domLen = datagram[4];
      headerLen = 4 + 1 + domLen + 2;
    } else {
      return null;
    }
    if (datagram.length <= headerLen) return null;
    return Uint8List.sublistView(datagram, headerLen);
  }

  static Uint8List _randomTxId(Random rng) {
    final tx = Uint8List(12);
    for (int i = 0; i < 12; i++) {
      tx[i] = rng.nextInt(256);
    }
    return tx;
  }

  static String _txKey(Uint8List tx) => base64.encode(tx);

  static Future<StunNatProbeReport> _probeViaSocks5Udp({
    required int mixedPort,
    required List<(String, int)> servers,
    required Duration timeout,
  }) async {
    Socket? tcpControl;
    RawDatagramSocket? udpSocket;
    StreamSubscription<RawSocketEvent>? udpSub;

    try {
      tcpControl = await Socket.connect(
        InternetAddress.loopbackIPv4,
        mixedPort,
        timeout: const Duration(seconds: 2),
      );
      final tcpBytes = BytesBuilder(copy: false);
      Completer<void>? dataSignal;
      final tcpSub = tcpControl.listen(
        (chunk) {
          tcpBytes.add(chunk);
          if (dataSignal != null && !dataSignal!.isCompleted) {
            dataSignal!.complete();
          }
        },
        onError: (_) {
          if (dataSignal != null && !dataSignal!.isCompleted) {
            dataSignal!.complete();
          }
        },
        onDone: () {
          if (dataSignal != null && !dataSignal!.isCompleted) {
            dataSignal!.complete();
          }
        },
      );

      Future<Uint8List> readAtLeast(int count) async {
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        while (tcpBytes.length < count) {
          final rem = deadline.difference(DateTime.now());
          if (rem.isNegative) {
            throw TimeoutException('SOCKS5 handshake timed out');
          }
          dataSignal = Completer<void>();
          await dataSignal!.future.timeout(rem);
        }
        final all = tcpBytes.takeBytes();
        final head = Uint8List.sublistView(all, 0, count);
        if (all.length > count) {
          tcpBytes.add(Uint8List.sublistView(all, count));
        }
        return Uint8List.fromList(head);
      }

      // 1. Greeting: SOCKS5 NO AUTH
      tcpControl.add(const [0x05, 0x01, 0x00]);
      final greetResp = await readAtLeast(2);
      if (greetResp[0] != 0x05 || greetResp[1] != 0x00) {
        await tcpSub.cancel();
        return const StunNatProbeReport(
          behavior: NatBehaviorType.udpBlocked,
          viaProxy: true,
          errorDetail: 'SOCKS5 auth rejected',
        );
      }

      // 2. UDP ASSOCIATE (0.0.0.0:0)
      tcpControl.add(
        const [0x05, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
      );
      final assocHead = await readAtLeast(4);
      if (assocHead[0] != 0x05 || assocHead[1] != 0x00) {
        await tcpSub.cancel();
        return StunNatProbeReport(
          behavior: NatBehaviorType.udpBlocked,
          viaProxy: true,
          errorDetail: 'SOCKS5 UDP Associate unsupported (${assocHead[1]})',
        );
      }

      int relayPort;
      InternetAddress relayAddr = InternetAddress.loopbackIPv4;
      final atyp = assocHead[3];
      if (atyp == 0x01) {
        final tail = await readAtLeast(6);
        final rawIp = tail.sublist(0, 4);
        if (rawIp.any((b) => b != 0)) {
          relayAddr = InternetAddress.fromRawAddress(rawIp);
        }
        relayPort = (tail[4] << 8) | tail[5];
      } else if (atyp == 0x04) {
        final tail = await readAtLeast(18);
        relayPort = (tail[16] << 8) | tail[17];
      } else if (atyp == 0x03) {
        final lenB = await readAtLeast(1);
        final tail = await readAtLeast(lenB[0] + 2);
        relayPort = (tail[lenB[0]] << 8) | tail[lenB[0] + 1];
      } else {
        await tcpSub.cancel();
        return const StunNatProbeReport(
          behavior: NatBehaviorType.udpBlocked,
          viaProxy: true,
          errorDetail: 'Invalid SOCKS5 BND.ADDR type',
        );
      }

      if (relayAddr.address == '0.0.0.0' || relayAddr.address == '::') {
        relayAddr = InternetAddress.loopbackIPv4;
      }

      // 3. Bind single local UDP socket so all STUN queries share the exact same NAT mapping!
      udpSocket = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final rng = Random.secure();
      final pending = <String, Completer<(StunMappedEndpoint, int)>>{};
      final sentAt = <String, Stopwatch>{};

      udpSub = udpSocket.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? dg;
        while ((dg = udpSocket?.receive()) != null) {
          final inner = unwrapSocks5UdpDatagram(dg!.data);
          if (inner == null || inner.length < 20) continue;
          final txSlice = Uint8List.sublistView(inner, 8, 20);
          final key = _txKey(txSlice);
          final comp = pending[key];
          if (comp != null && !comp.isCompleted) {
            final ep = parseBindingResponse(inner, txSlice);
            if (ep != null) {
              final rtt = sentAt[key]?.elapsedMilliseconds ?? 0;
              comp.complete((ep, rtt));
            }
          }
        }
      });

      Future<(StunMappedEndpoint, int)?> queryServer(
        String host,
        int port, {
        bool changeIp = false,
        bool changePort = false,
        Duration? perQueryTimeout,
      }) async {
        final tx = _randomTxId(rng);
        final key = _txKey(tx);
        final comp = Completer<(StunMappedEndpoint, int)>();
        pending[key] = comp;
        sentAt[key] = Stopwatch()..start();

        final stunPkt = buildBindingRequest(
          tx,
          changeIp: changeIp,
          changePort: changePort,
        );
        final wrapped = wrapSocks5UdpDatagram(
          targetHost: host,
          targetPort: port,
          payload: stunPkt,
        );
        udpSocket?.send(wrapped, relayAddr, relayPort);

        try {
          return await comp.future.timeout(perQueryTimeout ?? timeout);
        } catch (_) {
          return null;
        } finally {
          pending.remove(key);
          sentAt.remove(key);
        }
      }

      // Race all configured STUN servers concurrently on the same UDP association
      final futures = [
        for (final s in servers)
          queryServer(s.$1, s.$2).then((res) => (server: '${s.$1}:${s.$2}', res: res)),
      ];
      final results = await Future.wait(futures);
      final hits = [
        for (final r in results)
          if (r.res != null) (server: r.server, ep: r.res!.$1, rtt: r.res!.$2),
      ];

      if (hits.isEmpty) {
        await tcpSub.cancel();
        return StunNatProbeReport(
          behavior: NatBehaviorType.udpBlocked,
          viaProxy: true,
          errorDetail: tr('No UDP STUN response received through active node'),
        );
      }

      hits.sort((a, b) => a.rtt.compareTo(b.rtt));
      final primary = hits.first;
      final secondary = hits.length >= 2 ? hits[1] : null;

      // Optional quick RFC 5780 Full Cone check if server advertised OTHER-ADDRESS
      bool confirmedFullCone = false;
      final primaryParts = primary.server.split(':');
      if (primary.ep.otherIp != null && primaryParts.length == 2) {
        final fc = await queryServer(
          primaryParts[0],
          int.parse(primaryParts[1]),
          changeIp: true,
          changePort: true,
          perQueryTimeout: const Duration(milliseconds: 900),
        );
        if (fc != null) confirmedFullCone = true;
      }

      await tcpSub.cancel();

      NatBehaviorType behavior;
      if (confirmedFullCone) {
        behavior = NatBehaviorType.fullCone;
      } else if (secondary != null) {
        if (primary.ep.ip == secondary.ep.ip &&
            primary.ep.port == secondary.ep.port) {
          behavior = NatBehaviorType.endpointIndependent;
        } else if (primary.ep.ip == secondary.ep.ip &&
            primary.ep.port != secondary.ep.port) {
          behavior = NatBehaviorType.symmetric;
        } else {
          // Multi-egress load-balanced proxy but UDP works cleanly
          behavior = NatBehaviorType.endpointIndependent;
        }
      } else {
        behavior = NatBehaviorType.endpointIndependent;
      }

      return StunNatProbeReport(
        behavior: behavior,
        viaProxy: true,
        primaryMapped: primary.ep,
        secondaryMapped: secondary?.ep,
        rttMs: primary.rtt,
        stunServerUsed: primary.server,
      );
    } catch (e) {
      return StunNatProbeReport(
        behavior: NatBehaviorType.udpBlocked,
        viaProxy: true,
        errorDetail: e.toString(),
      );
    } finally {
      await udpSub?.cancel();
      udpSocket?.close();
      tcpControl?.destroy();
    }
  }

  static Future<StunNatProbeReport> _probeDirectUdp({
    required List<(String, int)> servers,
    required Duration timeout,
  }) async {
    RawDatagramSocket? udpSocket;
    StreamSubscription<RawSocketEvent>? udpSub;

    try {
      udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final localPort = udpSocket.port;
      final rng = Random.secure();
      final pending = <String, Completer<(StunMappedEndpoint, int)>>{};
      final sentAt = <String, Stopwatch>{};

      udpSub = udpSocket.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? dg;
        while ((dg = udpSocket?.receive()) != null) {
          final data = dg!.data;
          if (data.length < 20) continue;
          final txSlice = Uint8List.sublistView(data, 8, 20);
          final key = _txKey(txSlice);
          final comp = pending[key];
          if (comp != null && !comp.isCompleted) {
            final ep = parseBindingResponse(data, txSlice);
            if (ep != null) {
              comp.complete((ep, sentAt[key]?.elapsedMilliseconds ?? 0));
            }
          }
        }
      });

      Future<(String, StunMappedEndpoint, int)?> queryDirect(
        String host,
        int port,
      ) async {
        try {
          final addrs = await InternetAddress.lookup(
            host,
            type: InternetAddressType.IPv4,
          ).timeout(const Duration(seconds: 2));
          if (addrs.isEmpty) return null;

          final tx = _randomTxId(rng);
          final key = _txKey(tx);
          final comp = Completer<(StunMappedEndpoint, int)>();
          pending[key] = comp;
          sentAt[key] = Stopwatch()..start();
          udpSocket?.send(buildBindingRequest(tx), addrs.first, port);
          final res = await comp.future.timeout(timeout);
          return ('$host:$port', res.$1, res.$2);
        } catch (_) {
          return null;
        } finally {
          // cleaned up on return
        }
      }

      final rawResults = await Future.wait([
        for (final s in servers) queryDirect(s.$1, s.$2),
      ]);
      final hits = rawResults.whereType<(String, StunMappedEndpoint, int)>().toList();
      if (hits.isEmpty) {
        return StunNatProbeReport(
          behavior: NatBehaviorType.udpBlocked,
          viaProxy: false,
          errorDetail: tr('Direct UDP STUN probe timed out'),
        );
      }

      hits.sort((a, b) => a.$3.compareTo(b.$3));
      final primary = hits.first;
      final secondary = hits.length >= 2 ? hits[1] : null;

      // Detect public IP without NAT
      final localIps = <String>{};
      try {
        final ifaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        );
        for (final iface in ifaces) {
          for (final a in iface.addresses) {
            localIps.add(a.address);
          }
        }
      } catch (_) {}

      NatBehaviorType behavior;
      if (localIps.contains(primary.$2.ip) && primary.$2.port == localPort) {
        behavior = NatBehaviorType.openInternet;
      } else if (secondary != null && primary.$2.port != secondary.$2.port) {
        behavior = NatBehaviorType.symmetric;
      } else {
        behavior = NatBehaviorType.endpointIndependent;
      }

      return StunNatProbeReport(
        behavior: behavior,
        viaProxy: false,
        primaryMapped: primary.$2,
        secondaryMapped: secondary?.$2,
        rttMs: primary.$3,
        stunServerUsed: primary.$1,
      );
    } catch (e) {
      return StunNatProbeReport(
        behavior: NatBehaviorType.udpBlocked,
        viaProxy: false,
        errorDetail: e.toString(),
      );
    } finally {
      await udpSub?.cancel();
      udpSocket?.close();
    }
  }
}
