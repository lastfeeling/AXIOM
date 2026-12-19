import 'dart:typed_data';

import '../core/l10n/app_i18n.dart';

enum VpnConnectionState {
  disconnected,
  connecting,
  connected,
  disconnecting,
  error;

  bool get isActive =>
      this == VpnConnectionState.connected ||
      this == VpnConnectionState.connecting;

  String get displayName => switch (this) {
        VpnConnectionState.disconnected => tr('Disconnected'),
        VpnConnectionState.connecting => tr('Connecting...'),
        VpnConnectionState.connected => tr('Connected'),
        VpnConnectionState.disconnecting => tr('Disconnecting...'),
        VpnConnectionState.error => tr('Connection Error'),
      };
}

class TrafficSnapshot {
  const TrafficSnapshot({
    this.upBytesPerSec = 0,
    this.downBytesPerSec = 0,
    this.totalUpBytes = 0,
    this.totalDownBytes = 0,
    this.memoryBytes = 0,
  });

  final int upBytesPerSec;
  final int downBytesPerSec;
  final int totalUpBytes;
  final int totalDownBytes;
  final int memoryBytes;

  TrafficSnapshot copyWith({
    int? upBytesPerSec,
    int? downBytesPerSec,
    int? totalUpBytes,
    int? totalDownBytes,
    int? memoryBytes,
  }) {
    return TrafficSnapshot(
      upBytesPerSec: upBytesPerSec ?? this.upBytesPerSec,
      downBytesPerSec: downBytesPerSec ?? this.downBytesPerSec,
      totalUpBytes: totalUpBytes ?? this.totalUpBytes,
      totalDownBytes: totalDownBytes ?? this.totalDownBytes,
      memoryBytes: memoryBytes ?? this.memoryBytes,
    );
  }
}

class CoreLogEntry {
  const CoreLogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
  });

  final DateTime timestamp;
  final String level;
  final String message;
}

class ActiveConnection {
  const ActiveConnection({
    required this.id,
    required this.host,
    required this.destinationIp,
    required this.destinationPort,
    required this.network,
    required this.processOrApp,
    required this.rule,
    required this.chains,
    required this.uploadBytes,
    required this.downloadBytes,
    required this.startTime,
  });

  final String id;
  final String host;
  final String destinationIp;
  final String destinationPort;
  final String network;
  final String processOrApp;
  final String rule;
  final List<String> chains;
  final int uploadBytes;
  final int downloadBytes;
  final DateTime startTime;

  String get displayTarget =>
      host.isNotEmpty ? '$host:$destinationPort' : '$destinationIp:$destinationPort';

  /// Cleans platform process strings from `sing-box` Clash API, stripping Android's
  /// duplicated trailing package suffix (e.g. `com.tencent.wetype (com.tencent.wetype)`
  /// -> `com.tencent.wetype`) while preserving Windows paths such as `Program Files (x86)`.
  static String normalizeProcessOrApp(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (!trimmed.contains('/') && !trimmed.contains('\\') && trimmed.endsWith(')')) {
      final openIdx = trimmed.indexOf(' (');
      if (openIdx > 0) {
        final head = trimmed.substring(0, openIdx).trim();
        if (head.isNotEmpty) return head;
      }
    }
    return trimmed;
  }

  factory ActiveConnection.fromClashJson(Map<String, dynamic> json) {
    final meta = json['metadata'] is Map
        ? Map<String, dynamic>.from(json['metadata'] as Map)
        : const <String, dynamic>{};
    final chainsRaw = json['chains'];
    final chains = chainsRaw is List
        ? chainsRaw.map((e) => e.toString()).toList()
        : const <String>[];
    final ruleStr = json['rule']?.toString() ?? '';
    final rulePayload = json['rulePayload']?.toString() ?? '';
    final combinedRule = rulePayload.isNotEmpty ? '$ruleStr($rulePayload)' : ruleStr;

    final rawProcess = meta['processPath']?.toString().isNotEmpty == true
        ? meta['processPath'].toString()
        : (meta['process']?.toString() ?? '');
    final process = normalizeProcessOrApp(rawProcess);

    return ActiveConnection(
      id: json['id']?.toString() ?? '',
      host: meta['host']?.toString() ?? '',
      destinationIp: meta['destinationIP']?.toString() ?? '',
      destinationPort: meta['destinationPort']?.toString() ?? '',
      network: (meta['network']?.toString() ?? 'tcp').toUpperCase(),
      processOrApp: process,
      rule: combinedRule.isEmpty ? 'final' : combinedRule,
      chains: chains,
      uploadBytes: (json['upload'] as num?)?.toInt() ?? 0,
      downloadBytes: (json['download'] as num?)?.toInt() ?? 0,
      startTime: DateTime.tryParse(json['start']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class ProxyGroupStatus {
  const ProxyGroupStatus({
    required this.name,
    required this.type,
    required this.now,
    required this.all,
  });

  final String name;
  final String type;
  final String now;
  final List<String> all;
}

class InstalledAppInfo {
  const InstalledAppInfo({
    required this.packageName,
    required this.label,
    required this.isSystemApp,
    this.iconBytes,
  });

  final String packageName;
  final String label;
  final bool isSystemApp;
  final Uint8List? iconBytes;

  factory InstalledAppInfo.fromChannelMap(Map<Object?, Object?> map) {
    return InstalledAppInfo(
      packageName: map['packageName']?.toString() ?? '',
      label: map['label']?.toString() ?? map['packageName']?.toString() ?? '',
      isSystemApp: map['isSystemApp'] == true,
      iconBytes: map['iconBytes'] is Uint8List
          ? map['iconBytes'] as Uint8List
          : null,
    );
  }
}

enum FailedReasonCode {
  unreachable,
  timeout,
  rejected,
  dns,
  refused,
  tls,
  reset,
  dialFailed;

  String get shortLabel => switch (this) {
        FailedReasonCode.unreachable => tr('Unreachable'),
        FailedReasonCode.timeout => tr('Timeout'),
        FailedReasonCode.rejected => tr('Rejected'),
        FailedReasonCode.dns => tr('DNS Failed'),
        FailedReasonCode.refused => tr('Refused'),
        FailedReasonCode.tls => tr('TLS Error'),
        FailedReasonCode.reset => tr('Reset'),
        FailedReasonCode.dialFailed => tr('Dial Failed'),
      };
}

class FailedConnectionRecord {
  const FailedConnectionRecord({
    required this.id,
    required this.host,
    required this.destinationIp,
    required this.destinationPort,
    required this.network,
    required this.outbound,
    required this.reasonCode,
    required this.rawDetail,
    required this.timestamp,
    this.repeatCount = 1,
  });

  final String id;
  final String host;
  final String destinationIp;
  final String destinationPort;
  final String network;
  final String outbound;
  final FailedReasonCode reasonCode;
  final String rawDetail;
  final DateTime timestamp;
  final int repeatCount;

  String get displayTarget => host.isNotEmpty
      ? '$host:$destinationPort'
      : (destinationIp.contains(':')
          ? '[$destinationIp]:$destinationPort'
          : '$destinationIp:$destinationPort');

  String get dedupeKey =>
      '${host.toLowerCase()}|$destinationIp|$destinationPort|$network|${reasonCode.name}';

  FailedConnectionRecord copyWith({
    DateTime? timestamp,
    int? repeatCount,
    String? rawDetail,
  }) {
    return FailedConnectionRecord(
      id: id,
      host: host,
      destinationIp: destinationIp,
      destinationPort: destinationPort,
      network: network,
      outbound: outbound,
      reasonCode: reasonCode,
      rawDetail: rawDetail ?? this.rawDetail,
      timestamp: timestamp ?? this.timestamp,
      repeatCount: repeatCount ?? this.repeatCount,
    );
  }
}
