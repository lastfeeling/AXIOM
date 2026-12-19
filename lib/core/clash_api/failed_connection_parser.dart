import '../../models/telemetry.dart';

/// Extracts structured [FailedConnectionRecord] events from `sing-box` log lines
/// (dial errors, unreachable IPv6/IPv4 networks, timeouts, TLS handshake failures,
/// DNS exchange failures, and rule rejections).
class FailedConnectionParser {
  FailedConnectionParser._();

  // Matches sing-box connection failure lines, e.g.:
  // `connection: open connection to sf3-ttcdn-tos.pstatp.com:443 using outbound/vless[HK-05]: dial tcp ...: network is unreachable`
  // `inbound/tun[tun-in]: process connection from 172.19.0.1:53214 to 1.2.3.4:443: ...`
  // `outbound/hysteria2[node_1]: dial udp 8.8.8.8:443: i/o timeout`
  static final RegExp _openConnRe = RegExp(
    r'open connection to\s+([^\s]+)\s+using\s+outbound/([a-zA-Z0-9_-]+)\[([^\]]+)\]\s*:\s*(.+)$',
    caseSensitive: false,
  );

  static final RegExp _dnsFailRe = RegExp(
    r'dns:\s*(?:exchange failed for|lookup failed for|query)\s+([a-zA-Z0-9._-]+?)\.?(?:\s+IN\s+[A-Z0-9]+)?\s*:\s*(.+)$',
    caseSensitive: false,
  );

  static final RegExp _outboundDialRe = RegExp(
    r'outbound/([a-zA-Z0-9_-]+)\[([^\]]+)\]\s*:\s*(?:dial\s+(?:tcp|udp)[46]?\s+([^\s:]+:\d+)\s*:\s*)?(.+)$',
    caseSensitive: false,
  );

  static final RegExp _rejectConnRe = RegExp(
    r'(?:connection to|to)\s+([a-zA-Z0-9.\[\]:_-]+:\d+)[^\n]*?\b(reject(?:ed)?|rule-set=[^\s:]+)',
    caseSensitive: false,
  );

  static final RegExp _hostPortFallbackRe = RegExp(
    r'\b((?:[a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}|(?:\d{1,3}\.){3}\d{1,3}|\[[0-9a-fA-F:]+\]):(\d{1,5})\b',
  );

  static final RegExp _ansiEscapeRe = RegExp(r'\x1B\[[0-9;]*[a-zA-Z]');
  static final RegExp _singboxPrefixRe = RegExp(
    r'^(?:[+-]\d{4}\s+\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}\s+)?(?:ERROR|WARN|INFO|FATAL|DEBUG)\[\d+\]\s*(?:\[\d+\s+[^\]]+\]\s*)?',
    caseSensitive: false,
  );

  /// Parses a single [CoreLogEntry] into a [FailedConnectionRecord], or `null`
  /// when the log entry is not a connection/DNS/routing failure.
  static FailedConnectionRecord? tryParse(CoreLogEntry entry) {
    final raw = entry.message.replaceAll(_ansiEscapeRe, '').trim();
    if (raw.isEmpty) return null;

    final lvl = entry.level.toLowerCase();
    final low = raw.toLowerCase();

    // Fast pre-filter to avoid regex work on normal `INFO` connection logs.
    final hasFailureSignal = lvl == 'error' ||
        lvl == 'fatal' ||
        (lvl == 'warn' &&
            (low.contains('fail') ||
                low.contains('timeout') ||
                low.contains('unreachable') ||
                low.contains('refused') ||
                low.contains('reset') ||
                low.contains('reject') ||
                low.contains('closed') ||
                low.contains('handshake') ||
                low.contains('eof'))) ||
        low.contains('network is unreachable') ||
        low.contains('unreachable network') ||
        low.contains('i/o timeout') ||
        low.contains('connection refused') ||
        low.contains('exchange failed for') ||
        (low.contains('reject') && low.contains('connection'));

    if (!hasFailureSignal) return null;

    // Ignore internal AXIOM startup/UI log lines that are not network connections.
    if (low.startsWith('starting ') ||
        low.startsWith('auto-update') ||
        low.contains('clash api controller')) {
      return null;
    }

    final body = raw.replaceFirst(_singboxPrefixRe, '').trim();

    // 1. Canonical `open connection to <host:port> using outbound/<type>[<tag>]: <err>`
    final mOpen = _openConnRe.firstMatch(body);
    if (mOpen != null) {
      final target = mOpen.group(1)!.trim();
      final proto = mOpen.group(2)!.trim();
      final outboundTag = mOpen.group(3)!.trim();
      final errDetail = mOpen.group(4)!.trim();
      final (host, ip, port) = _splitTarget(target);
      final network = errDetail.toLowerCase().contains('udp') ? 'UDP' : 'TCP';
      final reason = classifyReason(errDetail);
      return FailedConnectionRecord(
        id: '${entry.timestamp.microsecondsSinceEpoch}_$target',
        host: host,
        destinationIp: ip,
        destinationPort: port,
        network: network,
        outbound: outboundTag.isEmpty ? proto : outboundTag,
        reasonCode: reason,
        rawDetail: _shortenDetail(errDetail),
        timestamp: entry.timestamp,
      );
    }

    // 2. DNS lookup failure: `dns: exchange failed for <domain> IN A/AAAA: <err>`
    final mDns = _dnsFailRe.firstMatch(body);
    if (mDns != null) {
      final domain = mDns.group(1)!.trim();
      final errDetail = mDns.group(2)!.trim();
      return FailedConnectionRecord(
        id: '${entry.timestamp.microsecondsSinceEpoch}_dns_$domain',
        host: domain,
        destinationIp: '',
        destinationPort: '53',
        network: 'DNS',
        outbound: 'dns',
        reasonCode: FailedReasonCode.dns,
        rawDetail: _shortenDetail(errDetail),
        timestamp: entry.timestamp,
      );
    }

    // 3. Rule rejection line containing target host:port
    if (low.contains('reject')) {
      final mRej = _rejectConnRe.firstMatch(body);
      if (mRej != null) {
        final target = mRej.group(1)!.trim();
        final (host, ip, port) = _splitTarget(target);
        final network =
            (port == '443' && low.contains('udp')) || low.contains('quic')
                ? 'UDP'
                : 'TCP';
        return FailedConnectionRecord(
          id: '${entry.timestamp.microsecondsSinceEpoch}_rej_$target',
          host: host,
          destinationIp: ip,
          destinationPort: port,
          network: network,
          outbound: 'reject',
          reasonCode: FailedReasonCode.rejected,
          rawDetail: _shortenDetail(body),
          timestamp: entry.timestamp,
        );
      }
    }

    // 4. Outbound dial / handshake error
    final mOut = _outboundDialRe.firstMatch(body);
    if (mOut != null) {
      final outboundTag = mOut.group(2)!.trim();
      final explicitTarget = mOut.group(3)?.trim() ?? '';
      final errDetail = mOut.group(4)!.trim();
      final fallbackMatch = explicitTarget.isNotEmpty
          ? null
          : _hostPortFallbackRe.firstMatch(body);
      final target = explicitTarget.isNotEmpty
          ? explicitTarget
          : (fallbackMatch != null ? fallbackMatch.group(0)! : '');
      if (target.isNotEmpty) {
        final (host, ip, port) = _splitTarget(target);
        final network = body.toLowerCase().contains('udp') ? 'UDP' : 'TCP';
        return FailedConnectionRecord(
          id: '${entry.timestamp.microsecondsSinceEpoch}_$target',
          host: host,
          destinationIp: ip,
          destinationPort: port,
          network: network,
          outbound: outboundTag,
          reasonCode: classifyReason(errDetail),
          rawDetail: _shortenDetail(errDetail),
          timestamp: entry.timestamp,
        );
      }
    }

    // 5. Generic error line containing a concrete `host:port`
    final mHost = _hostPortFallbackRe.firstMatch(body);
    if (mHost != null && (lvl == 'error' || lvl == 'warn')) {
      final target = mHost.group(0)!;
      final (host, ip, port) = _splitTarget(target);
      // Skip local loopback API noise
      if (host == '127.0.0.1' || ip == '127.0.0.1') return null;
      return FailedConnectionRecord(
        id: '${entry.timestamp.microsecondsSinceEpoch}_$target',
        host: host,
        destinationIp: ip,
        destinationPort: port,
        network: low.contains('udp') ? 'UDP' : 'TCP',
        outbound: '',
        reasonCode: classifyReason(body),
        rawDetail: _shortenDetail(body),
        timestamp: entry.timestamp,
      );
    }

    return null;
  }

  static FailedReasonCode classifyReason(String detail) {
    final low = detail.toLowerCase();
    if (low.contains('reject') || low.contains('blocked')) {
      return FailedReasonCode.rejected;
    }
    if (low.contains('unreachable')) {
      return FailedReasonCode.unreachable;
    }
    if (low.contains('timeout') || low.contains('deadline exceeded')) {
      return FailedReasonCode.timeout;
    }
    if (low.contains('dns') ||
        low.contains('no such host') ||
        low.contains('nxdomain') ||
        low.contains('server misbehaving')) {
      return FailedReasonCode.dns;
    }
    if (low.contains('refused')) {
      return FailedReasonCode.refused;
    }
    if (low.contains('tls') ||
        low.contains('certificate') ||
        low.contains('handshake')) {
      return FailedReasonCode.tls;
    }
    if (low.contains('reset') ||
        low.contains('forcibly closed') ||
        low.contains('broken pipe') ||
        low.contains('eof')) {
      return FailedReasonCode.reset;
    }
    return FailedReasonCode.dialFailed;
  }

  static (String host, String ip, String port) _splitTarget(String rawTarget) {
    final t = rawTarget.trim();
    if (t.startsWith('[')) {
      final closeIdx = t.indexOf(']');
      if (closeIdx > 1) {
        final ipv6 = t.substring(1, closeIdx);
        final rest = t.substring(closeIdx + 1);
        final port = rest.startsWith(':') ? rest.substring(1) : '443';
        return ('', ipv6, port);
      }
    }
    final colonIdx = t.lastIndexOf(':');
    final addr = colonIdx > 0 ? t.substring(0, colonIdx) : t;
    final port = colonIdx > 0 ? t.substring(colonIdx + 1) : '443';
    final isIp = RegExp(r'^(?:\d{1,3}\.){3}\d{1,3}$').hasMatch(addr) ||
        addr.contains(':');
    return isIp ? ('', addr, port) : (addr, '', port);
  }

  static String _shortenDetail(String detail) {
    final single = detail.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (single.length <= 140) return single;
    return '${single.substring(0, 137)}...';
  }
}
