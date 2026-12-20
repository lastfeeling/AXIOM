import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../models/app_settings.dart';
import '../../models/proxy_node.dart';
import '../../models/routing_config.dart';
import '../../models/subscription_group.dart';
import '../l10n/app_i18n.dart';

class AppDataSnapshot {
  const AppDataSnapshot({
    required this.groups,
    required this.nodes,
    required this.routing,
    required this.settings,
  });

  final List<SubscriptionGroup> groups;
  final List<ProxyNode> nodes;
  final RoutingAndDnsConfig routing;
  final AppSettings settings;

  static AppDataSnapshot initial() {
    const defaultGroup = SubscriptionGroup(
      id: 'default',
      name: 'Default Group',
      orderIndex: 0,
    );
    return AppDataSnapshot(
      groups: const [defaultGroup],
      nodes: const [],
      routing: const RoutingAndDnsConfig(),
      settings: AppSettings(
        selectedGroupId: 'default',
        takeoverMode: Platform.isWindows
            ? InboundTakeoverMode.systemProxy
            : InboundTakeoverMode.tun,
      ),
    );
  }

  AppDataSnapshot copyWith({
    List<SubscriptionGroup>? groups,
    List<ProxyNode>? nodes,
    RoutingAndDnsConfig? routing,
    AppSettings? settings,
  }) {
    return AppDataSnapshot(
      groups: groups ?? this.groups,
      nodes: nodes ?? this.nodes,
      routing: routing ?? this.routing,
      settings: settings ?? this.settings,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'groups': groups.map((e) => e.toJson()).toList(),
        'nodes': nodes.map((e) => e.toJson()).toList(),
        'routing': routing.toJson(),
        'settings': settings.toJson(),
      };

  factory AppDataSnapshot.fromJson(Map<String, dynamic> json) {
    final rawGroups = json['groups'];
    final groups = rawGroups is List
        ? rawGroups
            .whereType<Map<dynamic, dynamic>>()
            .map((e) => SubscriptionGroup.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <SubscriptionGroup>[];

    if (groups.isEmpty) {
      groups.add(const SubscriptionGroup(id: 'default', name: 'Default Group'));
    }

    final rawNodes = json['nodes'];
    final nodes = rawNodes is List
        ? rawNodes
            .whereType<Map<dynamic, dynamic>>()
            .map((e) => ProxyNode.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <ProxyNode>[];

    final routing = json['routing'] is Map
        ? RoutingAndDnsConfig.fromJson(
            Map<String, dynamic>.from(json['routing'] as Map),
          )
        : const RoutingAndDnsConfig();

    final settings = json['settings'] is Map
        ? AppSettings.fromJson(Map<String, dynamic>.from(json['settings'] as Map))
        : const AppSettings();

    return AppDataSnapshot(
      groups: groups,
      nodes: nodes,
      routing: routing,
      settings: settings,
    );
  }
}

/// Cross-platform crash-safe, serialized, debounced JSON repository.
/// Protects user subscriptions/nodes against mid-write power loss, overlapping concurrent saves,
/// and corrupt-read overwrites using `.tmp` + `.bak` recovery.
class AppRepository {
  AppRepository({required Directory storageDir}) : _storageDir = storageDir;

  final Directory _storageDir;
  Directory get storageDir => _storageDir;

  Future<void> _writeChain = Future<void>.value();
  Timer? _debounceTimer;
  AppDataSnapshot? _pendingSnapshot;
  Completer<void>? _debounceCompleter;

  File get _dataFile =>
      File('${_storageDir.path}${Platform.pathSeparator}mifan_store.json');
  File get _tmpFile => File('${_dataFile.path}.tmp');
  File get _bakFile => File('${_dataFile.path}.bak');

  Future<AppDataSnapshot?> _tryDecodeFile(File file) async {
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = raw.length > 65536
          ? await Isolate.run(() => jsonDecode(raw))
          : jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AppDataSnapshot.fromJson(decoded);
      }
      if (decoded is Map) {
        return AppDataSnapshot.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  Future<AppDataSnapshot> load() async {
    await flush();

    // 1. Primary store file
    final primary = await _tryDecodeFile(_dataFile);
    if (primary != null) return primary;

    // 2. Interrupted atomic-write recovery (.tmp -> .bak)
    final fromTmp = await _tryDecodeFile(_tmpFile);
    if (fromTmp != null) {
      await _replaceTargetSafely(_tmpFile, _dataFile);
      return fromTmp;
    }

    final fromBak = await _tryDecodeFile(_bakFile);
    if (fromBak != null) {
      try {
        await _bakFile.copy(_dataFile.path);
      } catch (_) {}
      return fromBak;
    }

    // 3. If primary existed with non-empty corrupt content, preserve it rather than silently clobbering
    if (await _dataFile.exists()) {
      try {
        final len = await _dataFile.length();
        if (len > 0) {
          final ts = DateTime.now().millisecondsSinceEpoch;
          await _dataFile.copy('${_dataFile.path}.corrupt-$ts');
        }
      } catch (_) {}
      return AppDataSnapshot.initial();
    }

    // 4. Support seamless one-time Android signature migration seed if staged in external app dir
    if (Platform.isAndroid) {
      try {
        final seedFile = File(
          '/storage/emulated/0/Android/data/app.mifan.client/files/mifan_migration.json',
        );
        final migrated = await _tryDecodeFile(seedFile);
        if (migrated != null) {
          await save(migrated);
          try {
            await seedFile.delete();
          } catch (_) {}
          return migrated;
        }
      } catch (_) {}
    }

    final init = AppDataSnapshot.initial();
    await save(init);
    return init;
  }

  /// Coalesces rapid consecutive state saves (e.g. toggling switches, selecting nodes) within [delay]
  /// into a single serialized background write.
  Future<void> saveDebounced(
    AppDataSnapshot snapshot, {
    Duration delay = const Duration(milliseconds: 300),
  }) {
    _pendingSnapshot = snapshot;
    _debounceTimer?.cancel();
    final completer = _debounceCompleter ??= Completer<void>();
    _debounceTimer = Timer(delay, () {
      final toWrite = _pendingSnapshot;
      _pendingSnapshot = null;
      _debounceTimer = null;
      final activeCompleter = _debounceCompleter;
      _debounceCompleter = null;
      if (toWrite != null) {
        save(toWrite).then(
          (_) => activeCompleter?.complete(),
          onError: (Object e, StackTrace st) =>
              activeCompleter?.completeError(e, st),
        );
      } else {
        activeCompleter?.complete();
      }
    });
    return completer.future;
  }

  /// Flushes any pending debounced snapshot immediately and awaits active serialized writes.
  Future<void> flush() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final pending = _pendingSnapshot;
    _pendingSnapshot = null;
    final completer = _debounceCompleter;
    _debounceCompleter = null;
    if (pending != null) {
      try {
        await save(pending);
        completer?.complete();
      } catch (e, st) {
        completer?.completeError(e, st);
        rethrow;
      }
    } else {
      completer?.complete();
    }
    await _writeChain;
  }

  /// Serialized, crash-safe atomic write (`write .tmp -> backup .bak -> replace target`).
  Future<void> save(AppDataSnapshot snapshot) {
    // Supersede any queued debounced snapshot since caller provided a newer explicit save
    _pendingSnapshot = null;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final pendingCompleter = _debounceCompleter;
    _debounceCompleter = null;

    final next = _writeChain.then((_) async {
      await _writeSnapshotSerialized(snapshot);
    });
    _writeChain = next.catchError((_) {});
    if (pendingCompleter != null && !pendingCompleter.isCompleted) {
      next.then(
        (_) => pendingCompleter.complete(),
        onError: (Object e, StackTrace st) =>
            pendingCompleter.completeError(e, st),
      );
    }
    return next;
  }

  Future<void> _writeSnapshotSerialized(AppDataSnapshot snapshot) async {
    if (!await _storageDir.exists()) {
      await _storageDir.create(recursive: true);
    }
    final map = snapshot.toJson();
    // Compact single-line JSON (35-45% smaller & faster than pretty-indent; offloaded to worker isolate when large)
    final encoded = (snapshot.nodes.length > 80 ||
            snapshot.groups.any((g) => (g.rawContent?.length ?? 0) > 32768))
        ? await Isolate.run(() => jsonEncode(map))
        : jsonEncode(map);

    await _tmpFile.writeAsString(encoded, flush: true);

    // Preserve previous valid store as .bak BEFORE touching primary file so power loss NEVER leaves zero valid files!
    if (await _dataFile.exists()) {
      try {
        await _dataFile.copy(_bakFile.path);
      } catch (_) {}
    }

    await _replaceTargetSafely(_tmpFile, _dataFile);
  }

  Future<void> _replaceTargetSafely(File src, File dst) async {
    try {
      await src.rename(dst.path);
      return;
    } on FileSystemException {
      // Fallback on Windows if anti-virus or file indexer momentarily blocks direct overwrite rename
      if (await dst.exists()) {
        await dst.delete();
      }
      await src.rename(dst.path);
    }
  }

  String exportBackupJson(AppDataSnapshot snapshot) {
    final map = snapshot.toJson();
    if (map['settings'] is Map) {
      final sanitizedSettings =
          Map<String, dynamic>.from(map['settings'] as Map)
            ..remove('webdavPassword');
      map['settings'] = sanitizedSettings;
    }
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  AppDataSnapshot parseBackupJson(String jsonText) {
    final Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (_) {
      throw FormatException(tr('Backup file is not valid JSON'));
    }
    if (decoded is! Map) {
      throw FormatException(tr('Invalid backup file format'));
    }
    final map = Map<String, dynamic>.from(decoded);

    final version = map['schemaVersion'];
    if (version != null && (version is! int || version < 1 || version > 2)) {
      throw FormatException(tr('Unsupported backup schema version'));
    }

    // Reject empty `{}` or unrelated JSON files (e.g. raw sing-box / Clash / package.json)
    final rawGroups = map['groups'];
    final rawNodes = map['nodes'];
    final rawRouting = map['routing'];
    final rawSettings = map['settings'];
    if (rawGroups is! List ||
        rawNodes is! List ||
        (rawRouting == null && rawSettings == null)) {
      throw FormatException(
        tr('Not a valid AXIOM backup file (missing groups or config fields)'),
      );
    }
    if (rawRouting != null && rawRouting is! Map) {
      throw FormatException(tr('Invalid routing configuration in backup file'));
    }
    if (rawSettings != null && rawSettings is! Map) {
      throw FormatException(tr('Invalid settings field in backup file'));
    }

    for (final g in rawGroups) {
      if (g is! Map ||
          (g['id']?.toString().trim().isEmpty ?? true) ||
          (g['name']?.toString().trim().isEmpty ?? true)) {
        throw FormatException(
          tr('Invalid subscription group entry in backup file'),
        );
      }
    }
    for (final n in rawNodes) {
      if (n is! Map ||
          (n['id']?.toString().trim().isEmpty ?? true) ||
          (n['groupId']?.toString().trim().isEmpty ?? true)) {
        throw FormatException(tr('Invalid proxy node entry in backup file'));
      }
    }

    return AppDataSnapshot.fromJson(map);
  }
}
