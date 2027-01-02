import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/app_settings.dart';
import '../../models/telemetry.dart';
import '../clash_api/clash_api_client.dart';
import '../l10n/app_i18n.dart';
import 'proxy_core_adapter.dart';
import 'windows_desktop_bridge.dart';

/// Thrown on Windows when TUN takeover mode is requested while running without Administrator privileges.
class WindowsUacRequiredException implements Exception {
  const WindowsUacRequiredException();
  @override
  String toString() =>
      tr('Windows TUN adapter mode requires Administrator privileges (UAC)');
}

/// Bridges Flutter to `sing-box` across platforms:
/// - Android: MethodChannel/EventChannel -> `MifanVpnService` + `libbox.aar`
/// - Windows: Native Win32 `DesktopBridge` (`CREATE_NO_WINDOW` + `JobObject` + WinINet System Proxy + UAC TUN)
/// - macOS/Linux/Test fallback: Dart `Process.start`
class SingBoxCoreAdapter implements ProxyCoreAdapter {
  SingBoxCoreAdapter({
    this.desktopBinaryPath,
    this.ephemeralInstance = false,
    this.startupTimeout = const Duration(milliseconds: 5200),
    this.probeTcpPortOverride,
    this.probeClashApiOverride,
    this.enableSystemProxyOverride,
    this.disableSystemProxyOverride,
    this.stopNativeProcessOverride,
  });

  static const _methodChannel = MethodChannel('app.mifan.client/vpn_control');
  static const _statusChannel = EventChannel('app.mifan.client/vpn_status');
  static final _deepLinkController = StreamController<String>.broadcast();
  static final _tailscaleAuthUrlController =
      StreamController<String?>.broadcast();
  static final _androidPhysicalNetworkController =
      StreamController<Map<dynamic, dynamic>>.broadcast();

  static Stream<String> get androidDeepLinkStream => _deepLinkController.stream;
  static Stream<String?> get androidTailscaleAuthUrlStream =>
      _tailscaleAuthUrlController.stream;
  static Stream<Map<dynamic, dynamic>> get androidPhysicalNetworkStream =>
      _androidPhysicalNetworkController.stream;

  static Future<String?> consumeAndroidInitialDeepLink() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw =
          await _methodChannel.invokeMethod<String>('consumeInitialDeepLink');
      final trimmed = raw?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> exportAndroidBackupFile({
    required String suggestedName,
    required String content,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('exportBackupFile', {
            'suggestedName': suggestedName,
            'content': content,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> importAndroidBackupFile() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _methodChannel.invokeMethod<String>('importBackupFile');
    } catch (_) {
      return null;
    }
  }

  /// Opens Android SAF document picker (`*/*` so `.yaml`/`.yml` files stay selectable).
  /// Returns `null` when cancelled.
  static Future<({String name, String content})?> pickAndroidProfileFile() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _methodChannel
          .invokeMethod<Map<Object?, Object?>>('pickProfileFile');
      if (res == null) return null;
      final content = res['content']?.toString();
      if (content == null) return null;
      final name = res['name']?.toString().trim() ?? 'profile.yaml';
      return (name: name.isEmpty ? 'profile.yaml' : name, content: content);
    } catch (_) {
      return null;
    }
  }

  final String? desktopBinaryPath;
  final bool ephemeralInstance;
  final Duration startupTimeout;
  final Future<bool> Function(int port, Duration timeout)? probeTcpPortOverride;
  final Future<bool> Function(int port, String secret, Duration timeout)?
      probeClashApiOverride;
  final Future<bool> Function(int port)? enableSystemProxyOverride;
  final Future<void> Function()? disableSystemProxyOverride;
  final Future<void> Function(bool ephemeral)? stopNativeProcessOverride;

  /// True when the latest `start()` verified the Clash control API endpoint during startup.
  /// False when local tunnel port was verified ready while telemetry API remained degraded.
  bool lastStartControlApiReady = true;

  final _stateController = StreamController<VpnConnectionState>.broadcast();
  final _logController = StreamController<CoreLogEntry>.broadcast();

  VpnConnectionState _currentState = VpnConnectionState.disconnected;
  StreamSubscription<dynamic>? _androidEventSub;
  StreamSubscription<DesktopNativeEvent>? _windowsEventSub;
  Process? _desktopProcess;
  bool _usingNativeWindowsRunner = false;
  bool _suppressNativeExitEvent = false;
  int _startGeneration = 0;

  static Future<bool> _defaultProbeTcpPort(int port, Duration timeout) async {
    Socket? sock;
    try {
      sock = await Socket.connect('127.0.0.1', port, timeout: timeout);
      return true;
    } catch (_) {
      return false;
    } finally {
      sock?.destroy();
    }
  }

  /// Bounded readiness verifier shared by Windows native runner and desktop fallback.
  /// Enforces a strict wall-clock [startupTimeout], bounds every single probe to the
  /// remaining time budget, always closes temporary HTTP clients, and distinguishes
  /// required inbound takeover readiness from optional telemetry API degradation.
  Future<({bool tunnelReady, bool apiReady})> _verifyDesktopStartupReadiness({
    required CoreStartRequest request,
    required bool Function() isProcessAlive,
  }) async {
    final requireInboundPort = !ephemeralInstance && request.mixedPort > 0;
    final hasApiPort = request.clashApiPort > 0;
    if (!requireInboundPort && !hasApiPort) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      return (tunnelReady: isProcessAlive(), apiReady: true);
    }

    final sw = Stopwatch()..start();
    final probe = (hasApiPort && probeClashApiOverride == null)
        ? ClashApiClient(
            port: request.clashApiPort,
            secret: request.clashSecret,
          )
        : null;

    bool inboundReady = !requireInboundPort;
    bool apiReady = !hasApiPort;
    Duration? inboundReadySince;

    try {
      while (sw.elapsed < startupTimeout) {
        if (!isProcessAlive()) {
          throw StateError(
            tr('sing-box core exited unexpectedly after startup; check live logs'),
          );
        }

        final remaining = startupTimeout - sw.elapsed;
        if (remaining <= Duration.zero) break;
        final singleBudget = remaining < const Duration(milliseconds: 650)
            ? remaining
            : const Duration(milliseconds: 650);

        if (!inboundReady) {
          final tcpProbe = probeTcpPortOverride ?? _defaultProbeTcpPort;
          inboundReady = await tcpProbe(request.mixedPort, singleBudget);
          if (inboundReady) {
            inboundReadySince = sw.elapsed;
          }
        }

        if (!apiReady && sw.elapsed < startupTimeout) {
          final remForApi = startupTimeout - sw.elapsed;
          if (remForApi > Duration.zero) {
            final apiBudget = remForApi < const Duration(milliseconds: 800)
                ? remForApi
                : const Duration(milliseconds: 800);
            if (probeClashApiOverride != null) {
              apiReady = await probeClashApiOverride!(
                request.clashApiPort,
                request.clashSecret,
                apiBudget,
              );
            } else if (probe != null) {
              apiReady = await probe.ping(timeout: apiBudget);
            }
          }
        }

        // Fast exit as soon as both tunnel inbound and control API are healthy.
        if (inboundReady && apiReady) {
          return (tunnelReady: true, apiReady: true);
        }

        // In System Proxy / Local Port mode, if the local proxy inbound port is already
        // confirmed listening and only the telemetry API is slow/degraded past 1.5s grace,
        // allow tunnel startup to succeed and let telemetry retry in background.
        if (requireInboundPort &&
            inboundReady &&
            request.takeoverMode != InboundTakeoverMode.tun &&
            inboundReadySince != null &&
            (sw.elapsed - inboundReadySince) >=
                const Duration(milliseconds: 1500)) {
          return (tunnelReady: true, apiReady: false);
        }

        final remAfter = startupTimeout - sw.elapsed;
        if (remAfter <= Duration.zero) break;
        final sleepDur = remAfter < const Duration(milliseconds: 120)
            ? remAfter
            : const Duration(milliseconds: 120);
        await Future<void>.delayed(sleepDur);
      }
    } finally {
      probe?.close();
    }

    if (!isProcessAlive()) {
      throw StateError(
        tr('sing-box core exited unexpectedly after startup; check live logs'),
      );
    }

    // At deadline: in non-TUN proxy mode, verified inbound port alone qualifies as degraded-telemetry ready;
    // in TUN or ephemeral-URLTest mode, control API readiness is mandatory.
    final tunnelOk = requireInboundPort &&
            request.takeoverMode != InboundTakeoverMode.tun
        ? inboundReady
        : (inboundReady && apiReady);
    return (tunnelReady: tunnelOk, apiReady: apiReady);
  }

  @override
  CoreEngineType get engineType => CoreEngineType.singBox;

  @override
  String get displayName => 'sing-box';

  @override
  bool get isAvailableOnCurrentPlatform =>
      Platform.isAndroid ||
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux;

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

  void ensureAndroidEventStreamAttached() {
    if (!Platform.isAndroid || ephemeralInstance) return;
    _androidEventSub ??= _statusChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is Map) {
          final status = event['state']?.toString();
          final msg = event['message']?.toString();
          if (status == 'deep_link') {
            if (msg != null && msg.trim().isNotEmpty) {
              _deepLinkController.add(msg.trim());
            }
            return;
          }
          if (status == 'tailscale_auth') {
            final cleaned = msg?.trim() ?? '';
            _tailscaleAuthUrlController.add(
              cleaned.isNotEmpty ? cleaned : null,
            );
            return;
          }
          if (status == 'network_changed') {
            final snap = event['snapshot'];
            if (snap is Map) {
              _androidPhysicalNetworkController.add(snap);
            }
            return;
          }
          if (msg != null && msg.isNotEmpty) {
            _emitLog(status == 'error' ? 'error' : 'info', tr(msg));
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
        _emitLog(
          'error',
          trArgs('Android VPN status stream error: {err}', {'err': err}),
        );
      },
    );
  }

  Future<void> _startAndroid(CoreStartRequest request) async {
    ensureAndroidEventStreamAttached();

    try {
      final result = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
        'startVpn',
        {
          'configJson': request.configJson,
          'clashApiPort': request.clashApiPort,
          'clashSecret': request.clashSecret,
          'mixedPort': request.mixedPort,
          'probePort': request.probePort,
          'groupId': request.groupId,
          'takeoverMode': request.takeoverMode.name,
          'perAppMode': request.perAppConfig.mode.name,
          'perAppPackages': request.perAppConfig.packages,
          'nodeDisplayName': request.nodeDisplayName,
        },
      );

      final ok = result?['ok'] == true;
      final msg = result?['message']?.toString() ?? '';
      final localizedMsg = msg.isNotEmpty ? tr(msg) : '';
      if (localizedMsg.isNotEmpty) {
        _emitLog(ok ? 'info' : 'error', localizedMsg);
      }
      if (ok) {
        _emitState(VpnConnectionState.connected);
      } else {
        _emitState(VpnConnectionState.error);
        throw StateError(
          localizedMsg.isNotEmpty
              ? localizedMsg
              : tr('Failed to start Android VPN'),
        );
      }
    } on PlatformException catch (e) {
      _emitLog(
        'error',
        trArgs('Android native channel error: {msg}', {'msg': e.message}),
      );
      _emitState(VpnConnectionState.error);
      rethrow;
    }
  }

  Future<void> _startDesktopProcess(CoreStartRequest request) async {
    await _stopDesktopInternal(
      clearSystemProxy: request.takeoverMode != InboundTakeoverMode.systemProxy,
    );

    // On Windows with native runner, TUN mode requires either AXIOMTunService or Administrator token
    bool useWindowsTunService = false;
    if (!ephemeralInstance &&
        Platform.isWindows &&
        WindowsDesktopBridge.isNativeAvailable &&
        request.takeoverMode == InboundTakeoverMode.tun) {
      final svc = await WindowsDesktopBridge.queryTunServiceStatus();
      if (svc.running) {
        useWindowsTunService = true;
      } else {
        final isAdmin = await WindowsDesktopBridge.isRunningAsAdmin();
        if (!isAdmin) {
          _emitState(VpnConnectionState.disconnected);
          throw const WindowsUacRequiredException();
        }
      }
    }

    final exe = resolveDesktopBinary('sing-box', customPath: desktopBinaryPath);
    if (exe == null) {
      _emitState(VpnConnectionState.error);
      throw StateError(
        tr('sing-box binary not found; place sing-box.exe in the app folder or run scripts/fetch_assets.ps1'),
      );
    }

    Directory runtimeDir;
    try {
      final support = await getApplicationSupportDirectory();
      runtimeDir = Directory(
        '${support.path}${Platform.pathSeparator}${ephemeralInstance ? 'ephemeral_test' : 'runtime'}',
      )..createSync(recursive: true);
    } catch (_) {
      runtimeDir = Directory.systemTemp.createTempSync('axiom_core_');
    }

    final cfgFile =
        File('${runtimeDir.path}${Platform.pathSeparator}config.json');
    await cfgFile.writeAsString(request.configJson, flush: true);

    // Prefer native Win32 hidden JobObject process runner when available (ZERO console flash!)
    if (Platform.isWindows && WindowsDesktopBridge.isNativeAvailable) {
      final sessionGen = ++_startGeneration;
      if (!ephemeralInstance) {
        _windowsEventSub ??= WindowsDesktopBridge.events.listen((ev) {
          if (ev.action == 'coreLog' && ev.payload.isNotEmpty) {
            final low = ev.payload.toLowerCase();
            final lv = low.contains('error') || low.contains('fatal')
                ? 'error'
                : (low.contains('warn') ? 'warn' : 'info');
            _emitLog(lv, ev.payload);
          } else if (ev.action == 'coreExited') {
            if (_suppressNativeExitEvent) return;
            _usingNativeWindowsRunner = false;
            _emitLog(
              'warn',
              trArgs('sing-box core exited (code={code})', {'code': ev.payload}),
            );
            _emitState(VpnConnectionState.disconnected);
          }
        });
      }

      _emitLog(
        'info',
        trArgs(
          'Starting Windows sing-box core: {exe} ({mode})',
          {'exe': exe, 'mode': request.takeoverMode.shortLabel},
        ),
      );
      final res = await WindowsDesktopBridge.startCoreProcess(
        exePath: exe,
        args: 'run -c "${cfgFile.path}" -D "${runtimeDir.path}"',
        workingDir: runtimeDir.path,
        configPath: cfgFile.path,
        useTunService: useWindowsTunService,
        ephemeral: ephemeralInstance,
      );
      if (!res.ok) {
        _emitState(VpnConnectionState.error);
        throw StateError(
          trArgs('Failed to start sing-box.exe: {err}', {'err': res.error}),
        );
      }
      _usingNativeWindowsRunner = true;

      return completeWindowsNativePostSpawn(
        request: request,
        sessionGen: sessionGen,
      );
    }

    // Fallback for macOS / Linux / headless VM tests
    final sessionGen = ++_startGeneration;
    _emitLog(
      'info',
      trArgs('Starting desktop sing-box core: {exe}', {'exe': exe}),
    );
    final proc = await Process.start(
      exe,
      ['run', '-c', cfgFile.path, '-D', runtimeDir.path],
    );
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
      _emitLog(
        code == 0 ? 'info' : 'error',
        trArgs('sing-box process exited (code={code})', {'code': code}),
      );
      if (_desktopProcess == proc && sessionGen == _startGeneration) {
        _desktopProcess = null;
        _emitState(VpnConnectionState.disconnected);
      }
    });

    late final ({bool tunnelReady, bool apiReady}) readiness;
    try {
      readiness = await _verifyDesktopStartupReadiness(
        request: request,
        isProcessAlive: () =>
            _desktopProcess == proc && sessionGen == _startGeneration,
      );
    } catch (_) {
      await _stopDesktopInternal(clearSystemProxy: false);
      _emitState(VpnConnectionState.error);
      rethrow;
    }

    if (!readiness.tunnelReady || sessionGen != _startGeneration) {
      await _stopDesktopInternal(clearSystemProxy: false);
      _emitState(
        sessionGen != _startGeneration
            ? VpnConnectionState.disconnected
            : VpnConnectionState.error,
      );
      if (sessionGen != _startGeneration) return;
      throw StateError(
        tr('Core startup timed out before local proxy ports became ready; check live logs or port conflict'),
      );
    }

    lastStartControlApiReady = readiness.apiReady;
    if (!readiness.apiReady && !ephemeralInstance) {
      _emitLog(
        'warn',
        tr('Local proxy tunnel is ready, but control API is temporarily unavailable; retrying telemetry in background'),
      );
    }
    _emitState(VpnConnectionState.connected);
  }

  /// Verifies readiness and applies Windows system proxy after native child spawn.
  /// Exposed for deterministic unit testing of timeout, cancellation, and proxy-write failure rollbacks.
  Future<void> completeWindowsNativePostSpawn({
    required CoreStartRequest request,
    int? sessionGen,
  }) async {
    final activeGen = sessionGen ?? (++_startGeneration);
    _usingNativeWindowsRunner = true;

    late final ({bool tunnelReady, bool apiReady}) readiness;
    try {
      readiness = await _verifyDesktopStartupReadiness(
        request: request,
        isProcessAlive: () =>
            _usingNativeWindowsRunner && activeGen == _startGeneration,
      );
    } catch (_) {
      await _stopNativeRunnerOnly();
      _emitState(VpnConnectionState.error);
      rethrow;
    }

    if (activeGen != _startGeneration) {
      await _stopNativeRunnerOnly();
      _emitState(VpnConnectionState.disconnected);
      return;
    }

    if (!readiness.tunnelReady) {
      await _stopNativeRunnerOnly();
      _emitState(VpnConnectionState.error);
      throw StateError(
        tr('Core startup timed out before local proxy ports became ready; check live logs or port conflict'),
      );
    }

    lastStartControlApiReady = readiness.apiReady;
    if (!ephemeralInstance) {
      if (request.takeoverMode == InboundTakeoverMode.systemProxy) {
        final enableFn = enableSystemProxyOverride ??
            ((int port) => WindowsDesktopBridge.enableSystemProxy(port: port));
        final proxyOk = await enableFn(request.mixedPort);
        if (!proxyOk) {
          await _stopNativeRunnerOnly();
          _emitState(VpnConnectionState.error);
          throw StateError(
            tr('Failed to configure Windows system proxy; check system permissions'),
          );
        }
        _emitLog(
          'info',
          trArgs(
            'Windows system proxy enabled -> 127.0.0.1:{port}',
            {'port': request.mixedPort},
          ),
        );
      } else {
        final disableFn =
            disableSystemProxyOverride ?? WindowsDesktopBridge.disableSystemProxy;
        await disableFn();
      }
    }

    if (!readiness.apiReady && !ephemeralInstance) {
      _emitLog(
        'warn',
        tr('Local proxy tunnel is ready, but control API is temporarily unavailable; retrying telemetry in background'),
      );
    }
    _emitState(VpnConnectionState.connected);
  }

  Future<void> _stopNativeRunnerOnly() async {
    if (!_usingNativeWindowsRunner && stopNativeProcessOverride == null) return;
    _usingNativeWindowsRunner = false;
    _suppressNativeExitEvent = true;
    try {
      final stopFn = stopNativeProcessOverride ??
          ((bool eph) => WindowsDesktopBridge.stopCoreProcess(ephemeral: eph));
      await stopFn(ephemeralInstance);
      await Future<void>.delayed(Duration.zero);
    } finally {
      _suppressNativeExitEvent = false;
    }
  }

  static String? resolveDesktopBinary(String baseName, {String? customPath}) {
    final ext = Platform.isWindows ? '.exe' : '';
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final sep = Platform.pathSeparator;
    final candidates = <String>[
      ?customPath,
      '$exeDir$sep$baseName$ext',
      '$exeDir${sep}cores$sep$baseName$ext',
      'tools$sep$baseName$sep$baseName$ext',
      'tools${sep}cores$sep$baseName$ext',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  Future<void> _stopDesktopInternal({required bool clearSystemProxy}) async {
    ++_startGeneration;
    if (clearSystemProxy && !ephemeralInstance) {
      if (disableSystemProxyOverride != null) {
        await disableSystemProxyOverride!();
      } else if (Platform.isWindows) {
        await WindowsDesktopBridge.disableSystemProxy();
      }
    }
    if (_usingNativeWindowsRunner || stopNativeProcessOverride != null) {
      await _stopNativeRunnerOnly();
    }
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

  @override
  Future<void> stop() async {
    _emitState(VpnConnectionState.disconnecting);
    if (Platform.isAndroid) {
      try {
        await _methodChannel.invokeMethod<void>('stopVpn');
      } catch (e) {
        _emitLog('warn', trArgs('Stop VPN channel notice: {err}', {'err': e}));
      }
    } else {
      await _stopDesktopInternal(clearSystemProxy: true);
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

  static Future<void> updateAndroidActiveNodeName(String nodeDisplayName) async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod<void>('updateActiveNodeName', {
        'nodeDisplayName': nodeDisplayName,
      });
    } catch (_) {}
  }

  static Future<void> syncAndroidNativeLabels() async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod<void>('updateNativeL10n', {
        'vpnActive': tr('VPN Active'),
        'disconnect': tr('Disconnect'),
        'connecting': tr('Establishing encrypted tunnel...'),
        'totalPrefix': tr('Total'),
        'channelName': tr('AXIOM Tunnel Status'),
        'channelDesc': tr('Displays active proxy node and live throughput'),
        'tileLabel': 'AXIOM',
        'tileDisconnected': tr('Disconnected'),
        'tileConnecting': tr('Connecting...'),
        'tileConnected': tr('VPN Connected'),
      });
    } catch (_) {}
  }

  static Future<({bool ok, String? error})> startAndroidEphemeralCore(
    String configJson,
  ) async {
    if (!Platform.isAndroid) {
      return (ok: false, error: tr('Not running on Android'));
    }
    try {
      final res = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
        'startEphemeralCore',
        {'configJson': configJson},
      );
      final ok = res?['ok'] == true;
      final msg = res?['message']?.toString();
      return (ok: ok, error: (msg != null && msg.isNotEmpty) ? msg : null);
    } catch (e) {
      return (ok: false, error: e.toString());
    }
  }

  static Future<void> stopAndroidEphemeralCore() async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod<void>('stopEphemeralCore');
    } catch (_) {}
  }

  static Future<bool> isAndroidLibboxAvailable() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('isLibboxAvailable') ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<String> getAndroidPrimaryAbi() async {
    if (!Platform.isAndroid) return 'arm64-v8a';
    try {
      final abi =
          await _methodChannel.invokeMethod<String>('getDevicePrimaryAbi');
      if (abi != null && abi.trim().isNotEmpty) return abi.trim();
    } catch (_) {}
    return 'arm64-v8a';
  }

  static Future<({bool ok, bool needsPermission, String? message})>
      installAndroidApk({
    required String filePath,
    String? expectedSha256,
  }) async {
    if (!Platform.isAndroid) {
      return (ok: false, needsPermission: false, message: tr('Not running on Android'));
    }
    try {
      final res = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
        'installApk',
        {
          'filePath': filePath,
          'expectedSha256': ?expectedSha256,
        },
      );
      return (
        ok: res?['ok'] == true,
        needsPermission: res?['needsPermission'] == true,
        message: res?['message']?.toString(),
      );
    } catch (e) {
      return (ok: false, needsPermission: false, message: e.toString());
    }
  }

  static Future<bool> openAndroidExternalUrl(String url) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _methodChannel.invokeMethod<bool>(
            'openExternalUrl',
            {'url': url},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Opens an `http://` or `https://` URL in the system default browser across Android & Windows.
  static Future<bool> openExternalUrl(String url) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    if (Platform.isAndroid) {
      return openAndroidExternalUrl(trimmed);
    }
    try {
      if (Platform.isWindows) {
        final res = await Process.run(
          'rundll32',
          ['url.dll,FileProtocolHandler', trimmed],
        );
        return res.exitCode == 0;
      }
      if (Platform.isMacOS) {
        final res = await Process.run('open', [trimmed]);
        return res.exitCode == 0;
      }
      if (Platform.isLinux) {
        final res = await Process.run('xdg-open', [trimmed]);
        return res.exitCode == 0;
      }
    } catch (_) {}
    return false;
  }

  static Future<String?> getAndroidTailscaleAuthUrl() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _methodChannel.invokeMethod<String>(
        'getTailscaleAuthUrl',
      );
      final trimmed = raw?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } catch (_) {
      return null;
    }
  }

  /// Deletes persisted `tsnet` node keys (`tailscale/` directory) on Android or Desktop.
  static Future<bool> clearTailscaleStateDirectory() async {
    if (Platform.isAndroid) {
      try {
        return await _methodChannel.invokeMethod<bool>('clearTailscaleState') ??
            false;
      } catch (_) {
        return false;
      }
    }
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory(
        '${support.path}${Platform.pathSeparator}runtime${Platform.pathSeparator}tailscale',
      );
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Extracts a compact PNG icon for an Android package name on demand.
  static Future<Uint8List?> getAndroidAppIcon(String packageName) async {
    if (!Platform.isAndroid) return null;
    final pkg = packageName.trim();
    if (pkg.isEmpty) return null;
    try {
      final bytes = await _methodChannel.invokeMethod<Uint8List>(
        'getAppIcon',
        {'packageName': pkg},
      );
      return (bytes != null && bytes.isNotEmpty) ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  /// Resolves both localized app display label and compact PNG icon for an Android package.
  static Future<({String? label, Uint8List? iconBytes})?> getAndroidAppInfo(
    String packageName,
  ) async {
    if (!Platform.isAndroid) return null;
    final pkg = packageName.trim();
    if (pkg.isEmpty) return null;
    try {
      final raw = await _methodChannel.invokeMethod<dynamic>(
        'getAppInfo',
        {'packageName': pkg},
      );
      if (raw is! Map) return null;
      final label = raw['label']?.toString().trim();
      final bytes = raw['iconBytes'] is Uint8List
          ? raw['iconBytes'] as Uint8List
          : null;
      return (
        label: (label != null && label.isNotEmpty) ? label : null,
        iconBytes: (bytes != null && bytes.isNotEmpty) ? bytes : null,
      );
    } catch (_) {
      return null;
    }
  }

  /// Queries verified cross-process `:vpn` runtime metadata so a newly recreated
  /// `MainActivity` UI process can seamlessly re-attach `ClashApiClient` without
  /// restarting the active VPN tunnel.
  static Future<
      ({
        String state,
        int clashApiPort,
        String clashSecret,
        int mixedPort,
        int probePort,
        String groupId,
        String nodeName,
      })?> getAndroidActiveVpnSession() async {
    if (!Platform.isAndroid) return null;
    try {
      final res =
          await _methodChannel.invokeMethod<Map<Object?, Object?>>('getVpnSession');
      if (res == null) return null;
      return (
        state: res['state']?.toString() ?? 'disconnected',
        clashApiPort: (res['clashApiPort'] as num?)?.toInt() ?? 0,
        clashSecret: res['clashSecret']?.toString() ?? '',
        mixedPort: (res['mixedPort'] as num?)?.toInt() ?? 0,
        probePort: (res['probePort'] as num?)?.toInt() ?? 0,
        groupId: res['groupId']?.toString() ?? '',
        nodeName: res['nodeName']?.toString() ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  /// Reads recent `:vpn` warning/error/failure log lines captured while UI was closed.
  static Future<List<CoreLogEntry>> getAndroidRecentVpnLogs() async {
    if (!Platform.isAndroid) return const [];
    try {
      final raw = await _methodChannel.invokeMethod<List<Object?>>('getRecentVpnLogs');
      if (raw == null || raw.isEmpty) return const [];
      final out = <CoreLogEntry>[];
      for (final item in raw) {
        if (item is Map) {
          final tsMs = (item['ts'] as num?)?.toInt();
          final level = item['level']?.toString() ?? 'warn';
          final msg = item['message']?.toString() ?? '';
          if (msg.isNotEmpty) {
            out.add(
              CoreLogEntry(
                timestamp: tsMs != null
                    ? DateTime.fromMillisecondsSinceEpoch(tsMs)
                    : DateTime.now(),
                level: level,
                message: msg,
              ),
            );
          }
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> dispose() async {
    await _androidEventSub?.cancel();
    await _windowsEventSub?.cancel();
    await _stateController.close();
    await _logController.close();
  }
}

/// Phase 2 Desktop pluggable external core adapter (`mihomo.exe` / `xray.exe`).
/// Demonstrates multi-core architecture: users can drop `mihomo.exe` or `xray.exe` into `cores/`.
class DesktopExternalCoreAdapter implements ProxyCoreAdapter {
  DesktopExternalCoreAdapter(this.engineType);

  @override
  final CoreEngineType engineType;

  final _stateController = StreamController<VpnConnectionState>.broadcast();
  final _logController = StreamController<CoreLogEntry>.broadcast();
  VpnConnectionState _state = VpnConnectionState.disconnected;

  String get _binaryBaseName =>
      engineType == CoreEngineType.mihomo ? 'mihomo' : 'xray';

  @override
  String get displayName => engineType.displayName;

  @override
  bool get isAvailableOnCurrentPlatform =>
      !Platform.isAndroid &&
      !Platform.isIOS &&
      SingBoxCoreAdapter.resolveDesktopBinary(_binaryBaseName) != null;

  @override
  Stream<VpnConnectionState> get stateStream => _stateController.stream;

  @override
  Stream<CoreLogEntry> get bootstrapLogStream => _logController.stream;

  @override
  Future<void> start(CoreStartRequest request) async {
    final exe = SingBoxCoreAdapter.resolveDesktopBinary(_binaryBaseName);
    if (exe == null) {
      throw StateError(
        trArgs(
          '{bin}.exe not found; place it in cores/ or switch back to built-in sing-box',
          {'bin': _binaryBaseName},
        ),
      );
    }
    _state = VpnConnectionState.connecting;
    _stateController.add(_state);

    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}ext_core')
      ..createSync(recursive: true);
    final cfgPath = '${dir.path}${Platform.pathSeparator}config.json';
    await File(cfgPath).writeAsString(request.configJson, flush: true);

    final args = engineType == CoreEngineType.mihomo
        ? '-d "${dir.path}" -f "$cfgPath"'
        : 'run -c "$cfgPath"';
    final res = await WindowsDesktopBridge.startCoreProcess(
      exePath: exe,
      args: args,
      workingDir: dir.path,
    );
    if (!res.ok) {
      _state = VpnConnectionState.error;
      _stateController.add(_state);
      throw StateError(
        trArgs(
          'Failed to start {bin}: {err}',
          {'bin': _binaryBaseName, 'err': res.error},
        ),
      );
    }
    if (request.takeoverMode == InboundTakeoverMode.systemProxy) {
      await WindowsDesktopBridge.enableSystemProxy(port: request.mixedPort);
    }
    _state = VpnConnectionState.connected;
    _stateController.add(_state);
  }

  @override
  Future<void> stop() async {
    await WindowsDesktopBridge.disableSystemProxy();
    await WindowsDesktopBridge.stopCoreProcess();
    _state = VpnConnectionState.disconnected;
    if (!_stateController.isClosed) _stateController.add(_state);
  }

  @override
  Future<VpnConnectionState> queryStatus() async => _state;

  @override
  Future<void> dispose() async {
    await _stateController.close();
    await _logController.close();
  }
}
