import '../../models/app_settings.dart';
import '../../models/routing_config.dart';
import '../../models/telemetry.dart';

class CoreStartRequest {
  const CoreStartRequest({
    required this.configJson,
    required this.clashApiPort,
    required this.clashSecret,
    required this.mixedPort,
    this.probePort = 0,
    this.groupId = '',
    required this.takeoverMode,
    required this.perAppConfig,
    required this.nodeDisplayName,
  });

  final String configJson;
  final int clashApiPort;
  final String clashSecret;
  final int mixedPort;
  final int probePort;
  final String groupId;
  final InboundTakeoverMode takeoverMode;
  final PerAppConfig perAppConfig;
  final String nodeDisplayName;
}

/// Multi-core abstraction boundary.
/// Phase 1 implements [SingBoxCoreAdapter]; Phase 2 desktop extends with Xray / Mihomo adapters.
abstract class ProxyCoreAdapter {
  CoreEngineType get engineType;
  String get displayName;

  /// Whether this adapter is currently implemented and runnable on the host OS.
  bool get isAvailableOnCurrentPlatform;

  Stream<VpnConnectionState> get stateStream;
  Stream<CoreLogEntry> get bootstrapLogStream;

  Future<void> start(CoreStartRequest request);
  Future<void> stop();
  Future<VpnConnectionState> queryStatus();
  Future<void> dispose();
}
