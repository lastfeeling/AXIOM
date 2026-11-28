import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../models/app_settings.dart';
import '../../models/telemetry.dart';
import 'proxy_core_adapter.dart';

/// Bridges Flutter to `sing-box` across platforms:
/// - Android: MethodChannel/EventChannel -> `MifanVpnService` + `libbox.aar`
/// - Windows/macOS/Linux: Local `sing-box` process manager (Phase 2 adds WinINet system proxy + UAC TUN)
class SingBoxCoreAdapter implements ProxyCoreAdapter {
  SingBoxCoreAdapter({this.desktopBinaryPath});

  static const _methodChannel = MethodChannel('app.mifan.client/vpn_control');
  static const _statusChannel = EventChannel('app.mifan.client/vpn_status');

  final String? desktopBinaryPath;

  final _stateController = StreamController<VpnConnectionState>.broadcast();
  final _logController = StreamController<CoreLogEntry>.broadcast();

  VpnConnectionState _currentState = VpnConnectionState.disconnected;
  StreamSubscription<dynamic>? _androidEventSub;
  Process? _desktopProcess;

  @override
  CoreEngineType get engineType => CoreEngineType.singBox;

  @override
  String get displayName => 'sing-box';

  @override
  bool get isAvailableOnCurrentPlatform =>
      Platform.isAndroid || Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  @override
  Stream<VpnConnectionState> get stateStream => _stateController.stream;

  @override
  Stream<CoreLogEntry> get bootstrapLogStream => _logController.stream;

  void _emitState(VpnConnectionState state) {
    _currentState = state;
    if (!_stateController.isClosed) {
      _stateController.add(state);
    }
  }

  void _emitLog(String level, String message) {
    if (!_logController.isClosed) {
      _logController.add(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: level,
          message: message,
        ),
      );
    }
  }

  @override
  Future<void> start(CoreStartRequest request) async {
    _emitState(VpnConnectionState.connecting);
    if (Platform.isAndroid) {
      await _startAndroid(request);
    } else {
      await _startDesktopProcess(request);
    }
  }

  Future<void> _startAndroid(CoreStartRequest request) async {
    _androidEventSub ??= _statusChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is Map) {
          final status = event['state']?.toString();
          final msg = event['message']?.toString();
          if (msg != null && msg.isNotEmpty) {
            _emitLog(status == 'error' ? 'error' : 'info', msg);
          }
          switch (status) {
            case 'connected':
              _emitState(VpnConnectionState.connected);
            case 'connecting':
              _emitState(VpnConnectionState.connecting);
            case 'disconnecting':
              _emitState(VpnConnectionState.disconnecting);
            case 'error':
              _emitState(VpnConnectionState.error);
            case 'disconnected':
              _emitState(VpnConnectionState.disconnected);
          }
        }
      },
      onError: (Object err) {
        _emitLog('error', 'Android VPN 状态流异常: $err');
      },
    );

    try {
      final result = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
        'startVpn',
        {
          'configJson': request.configJson,
          'clashApiPort': request.clashApiPort,
          'clashSecret': request.clashSecret,
          'mixedPort': request.mixedPort,
          'takeoverMode': request.takeoverMode.name,
          'perAppMode': request.perAppConfig.mode.name,
          'perAppPackages': request.perAppConfig.packages,
          'nodeDisplayName': request.nodeDisplayName,
        },
      );

      final ok = result?['ok'] == true;
      final msg = result?['message']?.toString() ?? '';
      if (msg.isNotEmpty) {
        _emitLog(ok ? 'info' : 'error', msg);
      }
      if (ok) {
        _emitState(VpnConnectionState.connected);
      } else {
        _emitState(VpnConnectionState.error);
        throw StateError(msg.isNotEmpty ? msg : '启动 Android VPN 失败');
      }
    } on PlatformException catch (e) {
      _emitLog('error', 'Android 原生通道异常: ${e.message}');
      _emitState(VpnConnectionState.error);
      rethrow;
    }
  }

  Future<void> _startDesktopProcess(CoreStartRequest request) async {
    await stop();
    final exe = _resolveDesktopSingBoxBinary();
    if (exe == null) {
      _emitState(VpnConnectionState.error);
      throw StateError(
        '未找到 sing-box 可执行文件，请运行 scripts/fetch_assets.ps1 下载',
      );
    }

    final tmpDir = Directory.systemTemp.createTempSync('mifan_core_');
    final cfgFile = File('${tmpDir.path}${Platform.pathSeparator}config.json');
    await cfgFile.writeAsString(request.configJson, flush: true);

    _emitLog('info', '启动桌面 sing-box 内核: $exe');
    final proc = await Process.start(exe, ['run', '-c', cfgFile.path]);
    _desktopProcess = proc;

    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => _emitLog('info', line));
    proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => _emitLog('warn', line));

    proc.exitCode.then((code) {
      _emitLog(code == 0 ? 'info' : 'error', 'sing-box 进程已退出 (code=$code)');
      if (_desktopProcess == proc) {
        _desktopProcess = null;
        _emitState(VpnConnectionState.disconnected);
      }
    });

    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (_desktopProcess != null) {
      _emitState(VpnConnectionState.connected);
    }
  }

  String? _resolveDesktopSingBoxBinary() {
    final candidates = <String>[
      ?desktopBinaryPath,
      '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}sing-box${Platform.isWindows ? '.exe' : ''}',
      'tools${Platform.pathSeparator}sing-box${Platform.pathSeparator}sing-box${Platform.isWindows ? '.exe' : ''}',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  @override
  Future<void> stop() async {
    _emitState(VpnConnectionState.disconnecting);
    if (Platform.isAndroid) {
      try {
        await _methodChannel.invokeMethod<void>('stopVpn');
      } catch (e) {
        _emitLog('warn', '停止 VPN 通道提示: $e');
      }
    } else {
      final proc = _desktopProcess;
      _desktopProcess = null;
      if (proc != null) {
        proc.kill(ProcessSignal.sigterm);
        await proc.exitCode.timeout(
          const Duration(seconds: 3),
          onTimeout: () {
            proc.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
      }
    }
    _emitState(VpnConnectionState.disconnected);
  }

  @override
  Future<VpnConnectionState> queryStatus() async {
    if (Platform.isAndroid) {
      try {
        final stateStr =
            await _methodChannel.invokeMethod<String>('getVpnState');
        if (stateStr == 'connected') {
          _currentState = VpnConnectionState.connected;
        } else if (stateStr == 'connecting') {
          _currentState = VpnConnectionState.connecting;
        } else {
          _currentState = VpnConnectionState.disconnected;
        }
      } catch (_) {}
    }
    return _currentState;
  }

  /// Android-only helper: queries installed applications for Per-App Proxy UI.
  static Future<List<InstalledAppInfo>> queryAndroidInstalledApps({
    bool includeSystemApps = true,
  }) async {
    if (!Platform.isAndroid) return const [];
    final raw = await _methodChannel.invokeMethod<List<Object?>>(
      'getInstalledApps',
      {'includeSystemApps': includeSystemApps},
    );
    if (raw == null) return const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(InstalledAppInfo.fromChannelMap)
        .toList();
  }

  /// Android-only helper: updates live speed text & node name in the persistent VPN notification.
  static Future<void> updateAndroidNotificationTraffic({
    required String speedText,
    required String totalText,
    String? nodeDisplayName,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod<void>('updateNotificationTraffic', {
        'speedText': speedText,
        'totalText': totalText,
        'nodeDisplayName': ?nodeDisplayName,
      });
    } catch (_) {}
  }

  /// Android-only helper: updates the active node name in the persistent notification immediately.
  static Future<void> updateAndroidActiveNodeName(String nodeDisplayName) async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod<void>('updateActiveNodeName', {
        'nodeDisplayName': nodeDisplayName,
      });
    } catch (_) {}
  }

  /// Android-only helper: runs a TUN-free user-space sing-box instance for disconnected HTTP 204 URLTest.
  static Future<bool> startAndroidEphemeralCore(String configJson) async {
    if (!Platform.isAndroid) return false;
    try {
      final res = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
        'startEphemeralCore',
        {'configJson': configJson},
      );
      return res?['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stopAndroidEphemeralCore() async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod<void>('stopEphemeralCore');
    } catch (_) {}
  }

  /// Android-only helper: checks if `libbox.aar` native library is embedded in the APK.
  static Future<bool> isAndroidLibboxAvailable() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('isLibboxAvailable') ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> dispose() async {
    await _androidEventSub?.cancel();
    await _stateController.close();
    await _logController.close();
  }
}

/// Phase 2 Desktop placeholder adapter demonstrating multi-core pluggability.
class FutureDesktopCoreAdapter implements ProxyCoreAdapter {
  FutureDesktopCoreAdapter(this.engineType);

  @override
  final CoreEngineType engineType;

  @override
  String get displayName => engineType.displayName;

  @override
  bool get isAvailableOnCurrentPlatform => false;

  @override
  Stream<VpnConnectionState> get stateStream => const Stream.empty();

  @override
  Stream<CoreLogEntry> get bootstrapLogStream => const Stream.empty();

  @override
  Future<void> start(CoreStartRequest request) {
    throw UnsupportedError('$displayName 将在 Phase 2 Windows 桌面端阶段接入，请先使用 sing-box 内核');
  }

  @override
  Future<void> stop() async {}

  @override
  Future<VpnConnectionState> queryStatus() async =>
      VpnConnectionState.disconnected;

  @override
  Future<void> dispose() async {}
}
