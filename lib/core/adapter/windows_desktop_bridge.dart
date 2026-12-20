import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../l10n/app_i18n.dart';

class DesktopNativeEvent {
  const DesktopNativeEvent({required this.action, required this.payload});
  final String action;
  final String payload;
}

class InitialDesktopState {
  const InitialDesktopState({
    this.isAdmin = false,
    this.autoStart = false,
    this.autoConnect = false,
    this.nativeAvailable = false,
    this.initialDeepLink,
    this.tunServiceInstalled = false,
    this.tunServiceRunning = false,
  });

  final bool isAdmin;
  final bool autoStart;
  final bool autoConnect;
  final bool nativeAvailable;
  final String? initialDeepLink;
  final bool tunServiceInstalled;
  final bool tunServiceRunning;
}

class WindowsUwpAppInfo {
  const WindowsUwpAppInfo({
    required this.sid,
    required this.displayName,
    required this.packageFamily,
    required this.exempt,
  });

  final String sid;
  final String displayName;
  final String packageFamily;
  final bool exempt;

  WindowsUwpAppInfo copyWith({bool? exempt}) => WindowsUwpAppInfo(
        sid: sid,
        displayName: displayName,
        packageFamily: packageFamily,
        exempt: exempt ?? this.exempt,
      );
}

/// Typed Dart bridge to `windows/runner/desktop_bridge.cpp` (`app.mifan.client/desktop_control`).
/// Gracefully degrades when running inside headless `flutter test` VM without the Win32 runner.
class WindowsDesktopBridge {
  WindowsDesktopBridge._();

  static const _channel = MethodChannel('app.mifan.client/desktop_control');
  static final _eventController =
      StreamController<DesktopNativeEvent>.broadcast();
  static bool _handlerRegistered = false;
  static bool _nativeAvailable = false;

  static bool get isNativeAvailable => _nativeAvailable;

  static Stream<DesktopNativeEvent> get events {
    _ensureHandler();
    return _eventController.stream;
  }

  static void _ensureHandler() {
    if (_handlerRegistered || !Platform.isWindows) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDesktopEvent' && call.arguments is Map) {
        final map = call.arguments as Map<Object?, Object?>;
        final action = map['action']?.toString() ?? '';
        final payload = map['payload']?.toString() ?? '';
        if (action.isNotEmpty && !_eventController.isClosed) {
          _eventController.add(
            DesktopNativeEvent(action: action, payload: payload),
          );
        }
      }
    });
  }

  static Future<InitialDesktopState> getInitialDesktopState() async {
    if (!Platform.isWindows) return const InitialDesktopState();
    _ensureHandler();
    try {
      final res =
          await _channel.invokeMethod<Map<Object?, Object?>>('getInitialDesktopState');
      if (res != null) {
        _nativeAvailable = true;
        final rawLink = res['initialDeepLink']?.toString().trim();
        return InitialDesktopState(
          isAdmin: res['isAdmin'] == true,
          autoStart: res['autoStart'] == true,
          autoConnect: res['autoConnect'] == true,
          nativeAvailable: true,
          initialDeepLink:
              (rawLink != null && rawLink.isNotEmpty) ? rawLink : null,
          tunServiceInstalled: res['tunServiceInstalled'] == true,
          tunServiceRunning: res['tunServiceRunning'] == true,
        );
      }
    } on MissingPluginException {
      _nativeAvailable = false;
    } catch (_) {}
    return const InitialDesktopState();
  }

  static Future<bool> enableSystemProxy({
    required int port,
    String host = '127.0.0.1',
  }) async {
    if (!Platform.isWindows || !_nativeAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('enableSystemProxy', {
            'host': host,
            'port': port,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> disableSystemProxy() async {
    if (!Platform.isWindows || !_nativeAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('disableSystemProxy') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isRunningAsAdmin() async {
    if (!Platform.isWindows || !_nativeAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('isRunningAsAdmin') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> relaunchAsAdmin({
    String args = '--elevated-relaunch --auto-connect',
  }) async {
    if (!Platform.isWindows || !_nativeAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('relaunchAsAdmin', {
            'args': args,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> setAutoStart(bool enabled) async {
    if (!Platform.isWindows || !_nativeAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('setAutoStart', {
            'enabled': enabled,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setCloseToTray(bool enabled) async {
    if (!Platform.isWindows || !_nativeAvailable) return;
    try {
      await _channel.invokeMethod<bool>('setCloseToTray', {
        'enabled': enabled,
      });
    } catch (_) {}
  }

  /// Configures native Windows 11 DWM Acrylic (`DWMSBT_TRANSIENTWINDOW`) / Win10 Acrylic
  /// and synchronizes immersive dark mode (`-1` = system, `0` = light, `1` = dark).
  static Future<void> setWindowAcrylic({
    required bool enabled,
    int darkMode = -1,
  }) async {
    if (!Platform.isWindows || !_nativeAvailable) return;
    try {
      await _channel.invokeMethod<bool>('setWindowAcrylic', {
        'enabled': enabled,
        'darkMode': darkMode,
      });
    } catch (_) {}
  }

  static Future<void> updateTrayStatus({
    required bool connected,
    required String mode,
    required String tooltip,
    String? status,
    int mixedPort = 10808,
    bool allowLan = false,
    String routingPreset = 'bypassLanAndCn',
    bool isFullProfile = false,
    bool tunServiceRunning = false,
    List<Map<String, dynamic>>? trayGroups,
  }) async {
    if (!Platform.isWindows || !_nativeAvailable) return;
    try {
      await _channel.invokeMethod<bool>('updateTrayStatus', {
        'connected': connected,
        'status': status ?? (connected ? 'connected' : 'disconnected'),
        'mode': mode,
        'routingPreset': routingPreset,
        'isFullProfile': isFullProfile,
        'tunServiceRunning': tunServiceRunning,
        'tooltip': tooltip,
        'mixedPort': mixedPort,
        'allowLan': allowLan,
        'trayGroups': ?trayGroups,
        'labelStatusConnected': '${tr('Status: Connected')}  ',
        'labelStatusConnecting': '${tr('Status: Connecting')}  ',
        'labelStatusDisconnected': '${tr('Status: Disconnected')}  ',
        'labelLocal': '${tr('Local')}:[mixed:',
        'labelLan': '  ${tr('LAN')}:[mixed:',
        'labelShow': tr('Show AXIOM'),
        'labelDisconnect': tr('Disconnect Proxy'),
        'labelConnect': tr('Connect Proxy'),
        'labelMenuNodes':
            isFullProfile ? tr('Policy Groups') : tr('Select Node'),
        'labelMenuRouting': tr('Routing Mode'),
        'labelMenuInbound': tr('Inbound Mode'),
        'labelRoutingRule': tr('Rule'),
        'labelRoutingSelective': tr('Selective'),
        'labelRoutingGlobal': tr('Global'),
        'labelRoutingDirect': tr('Direct'),
        'labelModeSystemProxy': tr('System Proxy'),
        'labelModeTun': tr('TUN Adapter'),
        'labelModeTunAdmin': '${tr('TUN Adapter')} (UAC)',
        'labelModeProxyOnly': tr('Port Only'),
        'labelQuit': tr('Disconnect & Quit'),
      });
    } catch (_) {}
  }

  static Future<({bool ok, String error})> startCoreProcess({
    required String exePath,
    required String args,
    String? workingDir,
    String? configPath,
    bool useTunService = false,
    bool ephemeral = false,
  }) async {
    if (!Platform.isWindows || !_nativeAvailable) {
      return (ok: false, error: 'native_unavailable');
    }
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'startCoreProcess',
        {
          'exePath': exePath,
          'args': args,
          'workingDir': workingDir ?? '',
          'configPath': configPath ?? '',
          'useTunService': useTunService,
          'ephemeral': ephemeral,
        },
      );
      return (
        ok: res?['ok'] == true,
        error: res?['error']?.toString() ?? '',
      );
    } catch (e) {
      return (ok: false, error: e.toString());
    }
  }

  static Future<void> stopCoreProcess({bool ephemeral = false}) async {
    if (!Platform.isWindows || !_nativeAvailable) return;
    try {
      await _channel.invokeMethod<bool>('stopCoreProcess', {
        'ephemeral': ephemeral,
      });
    } catch (_) {}
  }

  static Future<({bool ok, bool conflict})> setGlobalHotkey({
    required bool enabled,
    required int modifiers,
    required int vkCode,
    required String label,
  }) async {
    if (!Platform.isWindows || !_nativeAvailable) {
      return (ok: true, conflict: false);
    }
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'setGlobalHotkey',
        {
          'enabled': enabled,
          'modifiers': modifiers,
          'vkCode': vkCode,
          'label': label,
        },
      );
      return (
        ok: res?['ok'] != false,
        conflict: res?['conflict'] == true,
      );
    } catch (_) {
      return (ok: false, conflict: false);
    }
  }

  static Future<bool> exportBackupFile({
    required String suggestedName,
    required String content,
  }) async {
    if (!Platform.isWindows || !_nativeAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('exportBackupFile', {
            'suggestedName': suggestedName,
            'content': content,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> importBackupFile() async {
    if (!Platform.isWindows || !_nativeAvailable) return null;
    try {
      return await _channel.invokeMethod<String>('importBackupFile');
    } catch (_) {
      return null;
    }
  }

  /// Opens native Windows file picker for `.yaml/.yml/.json/.txt/.conf` proxy profiles.
  /// Returns `null` when cancelled.
  static Future<({String name, String content})?> pickProfileFile() async {
    if (!Platform.isWindows || !_nativeAvailable) return null;
    try {
      final res =
          await _channel.invokeMethod<Map<Object?, Object?>>('pickProfileFile');
      if (res == null) return null;
      final content = res['content']?.toString();
      if (content == null) return null;
      final name = res['name']?.toString().trim() ?? 'profile.yaml';
      return (name: name.isEmpty ? 'profile.yaml' : name, content: content);
    } catch (_) {
      return null;
    }
  }

  static Future<void> exitApp() async {
    if (!Platform.isWindows || !_nativeAvailable) {
      exit(0);
    }
    try {
      await _channel.invokeMethod<bool>('exitApp');
    } catch (_) {
      exit(0);
    }
  }

  /// Extracts a 32x32 32-bit RGBA PNG icon for a Windows `.exe` path or process name.
  /// Returns `null` when unavailable or running in headless tests.
  static Future<Uint8List?> getProcessIcon(String processOrPath) async {
    if (!Platform.isWindows || !_nativeAvailable) return null;
    final trimmed = processOrPath.trim();
    if (trimmed.isEmpty) return null;
    try {
      final bytes = await _channel.invokeMethod<Uint8List>('getProcessIcon', {
        'path': trimmed,
      });
      return (bytes != null && bytes.isNotEmpty) ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  static Future<({bool installed, bool running})>
      queryTunServiceStatus() async {
    if (!Platform.isWindows || !_nativeAvailable) {
      return (installed: false, running: false);
    }
    try {
      final res = await _channel
          .invokeMethod<Map<Object?, Object?>>('queryTunServiceStatus');
      return (
        installed: res?['installed'] == true,
        running: res?['running'] == true,
      );
    } catch (_) {
      return (installed: false, running: false);
    }
  }

  static Future<({bool ok, bool installed, bool running})> setTunServiceEnabled(
    bool enabled,
  ) async {
    if (!Platform.isWindows || !_nativeAvailable) {
      return (ok: false, installed: false, running: false);
    }
    try {
      final res = await _channel
          .invokeMethod<Map<Object?, Object?>>('setTunServiceEnabled', {
        'enabled': enabled,
      });
      return (
        ok: res?['ok'] == true,
        installed: res?['installed'] == true,
        running: res?['running'] == true,
      );
    } catch (_) {
      return (ok: false, installed: false, running: false);
    }
  }

  static Future<List<WindowsUwpAppInfo>> listUwpLoopbackApps() async {
    if (!Platform.isWindows || !_nativeAvailable) return const [];
    try {
      final res =
          await _channel.invokeMethod<List<Object?>>('listUwpLoopbackApps');
      if (res == null) return const [];
      final out = <WindowsUwpAppInfo>[];
      for (final raw in res) {
        if (raw is! Map) continue;
        final sid = raw['sid']?.toString().trim() ?? '';
        final disp = raw['displayName']?.toString().trim() ?? '';
        final fam = raw['packageFamily']?.toString().trim() ?? '';
        if (sid.isEmpty || disp.isEmpty) continue;
        out.add(
          WindowsUwpAppInfo(
            sid: sid,
            displayName: disp,
            packageFamily: fam,
            exempt: raw['exempt'] == true,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> setUwpLoopbackExempt({
    required String sid,
    required bool exempt,
  }) async {
    if (!Platform.isWindows || !_nativeAvailable || sid.trim().isEmpty) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('setUwpLoopbackExempt', {
            'sid': sid.trim(),
            'exempt': exempt,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
