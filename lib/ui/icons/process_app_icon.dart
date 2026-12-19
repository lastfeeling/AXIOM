import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../core/adapter/singbox_adapter.dart';
import '../../core/adapter/windows_desktop_bridge.dart';
import '../../models/telemetry.dart';
import 'service_brand_icons.dart';

/// Session-scoped LRU cache and in-flight deduplicator for native Windows `.exe`
/// and Android package PNG icons.
class ProcessIconCache {
  ProcessIconCache._();

  static const int _maxEntries = 256;
  static final LinkedHashMap<String, Uint8List?> _cache =
      LinkedHashMap<String, Uint8List?>();
  static final Map<String, String> _labelCache = <String, String>{};
  static final ValueNotifier<int> _labelRevision = ValueNotifier<int>(0);
  static final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};

  static ValueNotifier<int> get labelRevisionListenable => _labelRevision;

  static String normalizeKey(String rawProcessOrApp) {
    final clean = ActiveConnection.normalizeProcessOrApp(rawProcessOrApp);
    if (clean.isEmpty) return '';
    return Platform.isWindows ? clean.toLowerCase() : clean;
  }

  static String displayBasename(String rawProcessOrApp) {
    final clean = ActiveConnection.normalizeProcessOrApp(rawProcessOrApp);
    if (clean.isEmpty) return '';
    final normalized = clean.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  /// Returns the localized native Android app label when cached, otherwise [displayBasename].
  static String displayName(String rawProcessOrApp) {
    final key = normalizeKey(rawProcessOrApp);
    if (key.isNotEmpty) {
      final cachedLabel = _labelCache[key];
      if (cachedLabel != null && cachedLabel.isNotEmpty) {
        return cachedLabel;
      }
    }
    return displayBasename(rawProcessOrApp);
  }

  static Uint8List? peek(String rawProcessOrApp) {
    final key = normalizeKey(rawProcessOrApp);
    if (key.isEmpty || !_cache.containsKey(key)) return null;
    final val = _cache.remove(key);
    _cache[key] = val;
    return val;
  }

  static bool isResolved(String rawProcessOrApp) {
    final key = normalizeKey(rawProcessOrApp);
    return key.isEmpty || _cache.containsKey(key);
  }

  /// Pre-populates cache from an already-fetched Android [InstalledAppInfo] list.
  static void seedPackageIcon(
    String packageName,
    Uint8List? bytes, {
    String? label,
  }) {
    final key = normalizeKey(packageName);
    if (key.isEmpty) return;
    if (label != null && label.trim().isNotEmpty) {
      _labelCache[key] = label.trim();
    }
    if (bytes != null && bytes.isNotEmpty) {
      _put(key, bytes);
    }
  }

  static Future<Uint8List?> resolve(String rawProcessOrApp) {
    final clean = ActiveConnection.normalizeProcessOrApp(rawProcessOrApp);
    final key = normalizeKey(clean);
    if (key.isEmpty) return Future<Uint8List?>.value(null);
    if (_cache.containsKey(key)) {
      return Future<Uint8List?>.value(peek(clean));
    }
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final fut = _loadNative(clean, key).then((bytes) {
      _inFlight.remove(key);
      _put(key, bytes);
      return bytes;
    });
    _inFlight[key] = fut;
    return fut;
  }

  static Future<Uint8List?> _loadNative(String target, String key) async {
    if (Platform.isWindows) {
      return WindowsDesktopBridge.getProcessIcon(target);
    }
    if (Platform.isAndroid && target.contains('.') && !target.endsWith('.exe')) {
      final info = await SingBoxCoreAdapter.getAndroidAppInfo(target);
      if (info != null) {
        if (info.label != null &&
            info.label!.isNotEmpty &&
            _labelCache[key] != info.label) {
          _labelCache[key] = info.label!;
          _labelRevision.value++;
        }
        return info.iconBytes;
      }
      return SingBoxCoreAdapter.getAndroidAppIcon(target);
    }
    return null;
  }

  static void _put(String key, Uint8List? bytes) {
    _cache.remove(key);
    _cache[key] = bytes;
    while (_cache.length > _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }
}

/// Renders the genuine native Windows `.exe` icon or Android app icon inside a
/// uniform rounded-square container, falling back to official [ServiceBrandIcon]
/// (when the process/host matches a known brand) or a minimalist Material glyph.
class ProcessAppIcon extends StatefulWidget {
  const ProcessAppIcon({
    super.key,
    required this.processOrApp,
    this.fallbackHost = '',
    this.size = 28,
  });

  final String processOrApp;
  final String fallbackHost;
  final double size;

  @override
  State<ProcessAppIcon> createState() => _ProcessAppIconState();
}

class _ProcessAppIconState extends State<ProcessAppIcon> {
  Uint8List? _bytes;
  bool _resolved = false;

  @override
  void initState() {
    super.initState();
    _syncIcon();
  }

  @override
  void didUpdateWidget(covariant ProcessAppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.processOrApp != widget.processOrApp) {
      _syncIcon();
    }
  }

  void _syncIcon() {
    final target = widget.processOrApp.trim();
    if (target.isEmpty) {
      _bytes = null;
      _resolved = true;
      return;
    }
    if (ProcessIconCache.isResolved(target)) {
      _bytes = ProcessIconCache.peek(target);
      _resolved = true;
      return;
    }
    _bytes = null;
    _resolved = false;
    ProcessIconCache.resolve(target).then((res) {
      if (!mounted || widget.processOrApp.trim() != target) return;
      setState(() {
        _bytes = res;
        _resolved = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final radius = size * 0.28;
    final scheme = Theme.of(context).colorScheme;

    if (_bytes != null && _bytes!.isNotEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: MifanSurfaceLevel.block.colorOf(scheme),
          borderRadius: BorderRadius.circular(radius),
        ),
        padding: EdgeInsets.all(size * 0.12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius * 0.7),
          child: Image.memory(
            _bytes!,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => _buildFallback(scheme, size, radius),
          ),
        ),
      );
    }

    // Try matching known brand SVG by process basename or destination host
    final base = ProcessIconCache.displayBasename(widget.processOrApp);
    if (base.isNotEmpty) {
      final slug = ServiceBrandIcon.slugForRule('PROCESS-NAME', base, '');
      if (slug != null) {
        return ServiceBrandIcon.fromRule(
          type: 'PROCESS-NAME',
          payload: base,
          target: '',
          size: size,
        );
      }
    }
    if (widget.fallbackHost.isNotEmpty) {
      final slug = ServiceBrandIcon.slugForRule(
        'DOMAIN-SUFFIX',
        widget.fallbackHost,
        '',
      );
      if (slug != null) {
        return ServiceBrandIcon.fromRule(
          type: 'DOMAIN-SUFFIX',
          payload: widget.fallbackHost,
          target: '',
          size: size,
        );
      }
    }

    return _buildFallback(scheme, size, radius);
  }

  Widget _buildFallback(ColorScheme scheme, double size, double radius) {
    final hasProc = widget.processOrApp.trim().isNotEmpty;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: MifanSurfaceLevel.block.colorOf(scheme),
        borderRadius: BorderRadius.circular(radius),
      ),
      alignment: Alignment.center,
      child: Icon(
        !_resolved && hasProc
            ? Icons.apps_rounded
            : (hasProc ? Icons.terminal_rounded : Icons.language_rounded),
        size: size * 0.56,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}
